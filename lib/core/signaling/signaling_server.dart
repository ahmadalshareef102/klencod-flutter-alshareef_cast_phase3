import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import '../capture/capture_frame.dart';

/// خادم HTTP محلي على الهاتف. كل طلب يجب أن يحمل رمز الاقتران `t`،
/// وإلا يُرفض بـ 403. المنفذ يُختار تلقائيًا (لا منفذ ثابت).
///
/// المرحلة 3: تُبث إطارات الشاشة JPEG كـ MJPEG على `/api/stream`
/// (وإطار مفرد على `/api/frame.jpg`) لإثبات الالتقاط قبل WebRTC.
/// بروتوكول WebRTC يُضاف في المرحلة 4 وصفحة الاستقبال الكاملة في 5.
///
/// الاقتران بطريقتين: الرابط الكامل `/?t=<token>` (رمز QR أو رابط مُشارك)،
/// أو فتح العنوان القصير وكتابة رمز من 4 أرقام (PIN) في صفحة الاقتران.
/// الـ PIN قصير لذلك تُقفل المحاولات بعد [maxPinAttempts] خاطئة،
/// ولا يُفتح القفل إلا بإعادة تشغيل الجلسة (PIN جديد).
class SignalingServer {
  SignalingServer({
    required this.token,
    required this.pin,
    this.onReceiverStateChanged,
    this.receiverTimeout = const Duration(seconds: 8),
    this.maxPinAttempts = 5,
  });

  final String token;
  final String pin;
  final int maxPinAttempts;
  final void Function(bool connected)? onReceiverStateChanged;
  final Duration receiverTimeout;

  HttpServer? _server;
  Timer? _watchdog;
  DateTime? _lastSeen;
  bool _connected = false;
  int _failedPins = 0;

  CaptureFrame? _latestFrame;
  final StreamController<CaptureFrame> _frameBus =
      StreamController<CaptureFrame>.broadcast();
  int _streamViewers = 0;

  CaptureFrame? get latestFrame => _latestFrame;
  int get streamViewers => _streamViewers;

  /// يستقبل إطارًا من متحكم الجلسة ويوزّعه على مشاهدي MJPEG.
  void addFrame(CaptureFrame frame) {
    _latestFrame = frame;
    if (!_frameBus.isClosed) _frameBus.add(frame);
  }

  bool get pairingLocked => _failedPins >= maxPinAttempts;

  int? get port => _server?.port;

  static String generateToken() {
    final r = Random.secure();
    return List.generate(
        16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0')).join();
  }

  /// رمز دخول من 4 أرقام.
  static String generatePin() {
    final r = Random.secure();
    return List.generate(4, (_) => r.nextInt(10)).join();
  }

  /// يحاول المنفذ [preferredPort] (ثابت ليسهل حفظ العنوان في المتصفح)،
  /// وإن كان مشغولًا يختار منفذًا حرًّا تلقائيًا.
  Future<int> start({int preferredPort = 8080}) async {
    HttpServer s;
    try {
      s = await HttpServer.bind(InternetAddress.anyIPv4, preferredPort);
    } on SocketException {
      s = await HttpServer.bind(InternetAddress.anyIPv4, 0);
    }
    _server = s;
    s.listen(_handle, onError: (Object _) {});
    _watchdog = Timer.periodic(const Duration(seconds: 2), (_) {
      final seen = _lastSeen;
      if (_connected &&
          (seen == null || DateTime.now().difference(seen) > receiverTimeout)) {
        _setConnected(false);
      }
    });
    return s.port;
  }

  Future<void> stop() async {
    _watchdog?.cancel();
    _watchdog = null;
    final s = _server;
    _server = null;
    _connected = false;
    await s?.close(force: true);
    await _frameBus.close();
  }

  void _setConnected(bool v) {
    if (_connected == v) return;
    _connected = v;
    onReceiverStateChanged?.call(v);
  }

  static bool _constEq(String given, String expected) {
    if (given.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < expected.length; i++) {
      diff |= given.codeUnitAt(i) ^ expected.codeUnitAt(i);
    }
    return diff == 0;
  }

  bool _authorized(HttpRequest r) =>
      _constEq(r.uri.queryParameters['t'] ?? '', token);

  void _pair(HttpRequest req, HttpResponse res) {
    res.headers.contentType = ContentType.json;
    if (pairingLocked) {
      res.statusCode = 429;
      res.write(jsonEncode({'ok': false, 'error': 'locked', 'remaining': 0}));
      return;
    }
    if (_constEq(req.uri.queryParameters['pin'] ?? '', pin)) {
      _failedPins = 0;
      res.write(jsonEncode({'ok': true, 'token': token}));
      return;
    }
    _failedPins++;
    res.statusCode = HttpStatus.forbidden;
    res.write(jsonEncode({
      'ok': false,
      'error': pairingLocked ? 'locked' : 'wrong',
      'remaining': max(0, maxPinAttempts - _failedPins),
    }));
  }

  Future<void> _handle(HttpRequest req) async {
    final res = req.response;
    try {
      res.headers.set('Cache-Control', 'no-store');
      if (req.uri.path == '/api/pair' && req.method == 'POST') {
        _pair(req, res);
      } else if (!_authorized(req)) {
        if (req.uri.path == '/' && req.method == 'GET') {
          res.headers.contentType = ContentType.html;
          res.write(_pairPage);
        } else {
          res.statusCode = HttpStatus.forbidden;
          res.headers.contentType = ContentType.text;
          res.write('forbidden');
        }
      } else if (req.uri.path == '/') {
        res.headers.contentType = ContentType.html;
        res.write(_testPage);
      } else if (req.uri.path == '/api/hello' || req.uri.path == '/api/ping') {
        _lastSeen = DateTime.now();
        _setConnected(true);
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'ok': true}));
      } else if (req.uri.path == '/api/capture-status') {
        final f = _latestFrame;
        final fresh = f != null &&
            DateTime.now().millisecondsSinceEpoch - f.capturedAtMs < 3000;
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({
          'ok': true,
          'capturing': fresh,
          'width': f?.width,
          'height': f?.height,
          'sequence': f?.sequence ?? 0,
          'viewers': _streamViewers,
        }));
      } else if (req.uri.path == '/api/frame.jpg') {
        final f = _latestFrame;
        if (f == null) {
          res.statusCode = HttpStatus.serviceUnavailable;
          res.headers.contentType = ContentType.json;
          res.write(jsonEncode({'ok': false, 'error': 'no_frame'}));
        } else {
          _lastSeen = DateTime.now();
          _setConnected(true);
          res.headers.contentType = ContentType('image', 'jpeg');
          res.headers.contentLength = f.jpeg.length;
          res.add(f.jpeg);
        }
      } else if (req.uri.path == '/api/stream') {
        await _streamMjpeg(res);
      } else {
        res.statusCode = HttpStatus.notFound;
        res.headers.contentType = ContentType.text;
        res.write('not found');
      }
    } catch (_) {
      // لا نُسقط الخادم بسبب طلب واحد معطوب.
    } finally {
      try {
        await res.close();
      } catch (_) {}
    }
  }

  /// بث MJPEG: كل جزء إطار JPEG كامل. بسيط ويعمل في أي متصفح،
  /// لكنه أثقل من WebRTC؛ لذلك هو وسيلة إثبات المرحلة 3 فقط.
  Future<void> _streamMjpeg(HttpResponse res) async {
    _streamViewers++;
    _lastSeen = DateTime.now();
    _setConnected(true);
    res.bufferOutput = false;
    res.statusCode = HttpStatus.ok;
    res.headers.set(
      'Content-Type',
      'multipart/x-mixed-replace; boundary=alshareef-frame',
    );
    res.headers.set('X-Accel-Buffering', 'no');

    var closed = false;
    unawaited(res.done
        .then((_) => closed = true, onError: (Object _) => closed = true));

    CaptureFrame? pending = _latestFrame;
    Completer<void>? waiter;
    final sub = _frameBus.stream.listen((f) {
      pending = f;
      final w = waiter;
      waiter = null;
      w?.complete();
    });

    var lastSeq = -1;
    try {
      while (!closed) {
        final f = pending;
        if (f == null || f.sequence == lastSeq) {
          waiter = Completer<void>();
          await waiter!.future.timeout(
            const Duration(seconds: 5),
            onTimeout: () {},
          );
          continue;
        }
        lastSeq = f.sequence;
        _lastSeen = DateTime.now();
        _setConnected(true);
        res.add(utf8.encode(
          '--alshareef-frame\r\n'
          'Content-Type: image/jpeg\r\n'
          'Content-Length: ${f.jpeg.length}\r\n\r\n',
        ));
        res.add(f.jpeg);
        res.add(const [13, 10]);
        await res.flush();
      }
    } catch (_) {
      // انقطع المتصفح أو أُغلق الخادم؛ ينتهي البث بهدوء.
    } finally {
      await sub.cancel();
      _streamViewers--;
    }
  }
}

const String _testPage = '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>الشريف كاست – شاشة الهاتف</title>
<style>html,body{margin:0;height:100%;background:#000;color:#eaf0ff;font-family:Tahoma,Arial,sans-serif}
#v{width:100%;height:100%;object-fit:contain;display:block}
#bar{position:fixed;top:0;right:0;left:0;display:flex;gap:12px;align-items:center;
padding:10px 14px;background:rgba(6,12,32,.85);font-size:15px}
#s{font-weight:700}.ok{color:#2ecc8f}.bad{color:#ff5c6c}
button{margin-inline-start:auto;font-size:15px;padding:6px 16px;border:0;border-radius:10px;
background:#2e7bff;color:#fff;cursor:pointer}
#wait{position:fixed;inset:0;display:grid;place-items:center;color:#93a1c8;font-size:19px;
pointer-events:none}</style></head>
<body>
<div id="bar"><span>الشريف كاست</span><span id="s">جارٍ الاتصال بالهاتف…</span>
<button id="fs">ملء الشاشة</button></div>
<div id="wait">بانتظار إطارات الشاشة من الهاتف…</div>
<img id="v" alt="شاشة الهاتف">
<script>
const t=new URLSearchParams(location.search).get('t')||'';
const s=document.getElementById('s'),v=document.getElementById('v'),
      wait=document.getElementById('wait');
function stream(){v.src='/api/stream?t='+encodeURIComponent(t)+'&r='+Date.now();}
v.onload=()=>{wait.style.display='none';};
v.onerror=()=>{wait.style.display='grid';setTimeout(stream,2000);};
stream();
async function ping(p){
  try{const r=await fetch(p+'?t='+encodeURIComponent(t),{method:'POST',cache:'no-store'});
    if(!r.ok)throw new Error(r.status);
    s.textContent='متصل بالهاتف';s.className='ok';
  }catch(e){s.textContent='انقطع الاتصال بالهاتف';s.className='bad';}
}
ping('/api/hello');setInterval(()=>ping('/api/ping'),3000);
document.getElementById('fs').onclick=()=>{
  if(document.fullscreenElement)document.exitFullscreen();
  else document.documentElement.requestFullscreen();
};
</script></body></html>''';

const String _pairPage = '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>الشريف كاست – الاقتران</title>
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#060c20;color:#eaf0ff;font-family:Tahoma,Arial,sans-serif}
.c{text-align:center;padding:28px;border:1px solid #2e7bff55;border-radius:20px;background:#111c44;min-width:280px}
input{font-size:34px;letter-spacing:12px;text-align:center;width:180px;padding:8px;border-radius:12px;border:1px solid #2e7bff;background:#060c20;color:#eaf0ff}
button{margin-top:14px;font-size:18px;padding:10px 28px;border:0;border-radius:12px;background:#2e7bff;color:#fff}
#m{margin-top:12px;min-height:24px;color:#ff5c6c}</style></head>
<body><div class="c"><div style="font-size:22px;font-weight:700">الشريف كاست</div>
<p style="color:#93a1c8">اكتب رمز الدخول الظاهر على شاشة الهاتف</p>
<input id="p" inputmode="numeric" maxlength="4" autocomplete="off" autofocus>
<div><button id="b">اتصال</button></div><div id="m"></div></div>
<script>
const p=document.getElementById('p'),m=document.getElementById('m');
async function go(){
  m.textContent='';
  try{
    const r=await fetch('/api/pair?pin='+encodeURIComponent(p.value.trim()),{method:'POST',cache:'no-store'});
    const j=await r.json();
    if(r.ok&&j.ok){location.replace('/?t='+encodeURIComponent(j.token));return;}
    m.textContent=j.error==='locked'
      ?'قُفل الاقتران بعد محاولات خاطئة. أعد تشغيل البث من الهاتف.'
      :'الرمز غير صحيح. المحاولات المتبقية: '+j.remaining;
  }catch(e){m.textContent='تعذر الوصول إلى الهاتف.';}
}
document.getElementById('b').onclick=go;
p.oninput=()=>{p.value=p.value.replace(/[^0-9]/g,'');if(p.value.length===4)go();};
</script></body></html>''';
