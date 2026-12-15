import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'dart:typed_data';

/// خادم HTTP محلي على الهاتف. كل طلب يجب أن يحمل رمز الاقتران `t`،
/// وإلا يُرفض بـ 403. المنفذ يُختار تلقائيًا (لا منفذ ثابت).
///
/// المرحلة 2: صفحة اختبار + نقاط فحص فقط. بروتوكول WebRTC يُضاف في المرحلة 4
/// وصفحة الاستقبال الكاملة في المرحلة 5.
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
    this.snapshotProvider,
    this.receiverTimeout = const Duration(seconds: 8),
    this.maxPinAttempts = 5,
  });

  final String token;
  final String pin;
  final int maxPinAttempts;
  final void Function(bool connected)? onReceiverStateChanged;

  /// يعيد آخر إطار JPEG من الهاتف، أو null إن لم يبدأ الالتقاط (المرحلة 3).
  final Future<Uint8List?> Function()? snapshotProvider;
  final Duration receiverTimeout;

  HttpServer? _server;
  Timer? _watchdog;
  DateTime? _lastSeen;
  bool _connected = false;
  int _failedPins = 0;

  bool get pairingLocked => _failedPins >= maxPinAttempts;

  int? get port => _server?.port;

  static String generateToken() {
    final r = Random.secure();
    return List.generate(16, (_) => r.nextInt(256).toRadixString(16).padLeft(2, '0'))
        .join();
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
      } else if (req.uri.path == '/api/snapshot' && req.method == 'GET') {
        _lastSeen = DateTime.now();
        _setConnected(true);
        Uint8List? frame;
        try {
          frame = await snapshotProvider?.call();
        } catch (_) {
          frame = null;
        }
        if (frame == null || frame.isEmpty) {
          res.statusCode = HttpStatus.serviceUnavailable;
          res.headers.contentType = ContentType.text;
          res.write('no frame');
        } else {
          res.headers.contentType = ContentType('image', 'jpeg');
          res.add(frame);
        }
      } else if (req.uri.path == '/api/hello' || req.uri.path == '/api/ping') {
        _lastSeen = DateTime.now();
        _setConnected(true);
        res.headers.contentType = ContentType.json;
        res.write(jsonEncode({'ok': true}));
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
}

const String _testPage = '''<!doctype html>
<html lang="ar" dir="rtl"><head><meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<title>الشريف كاست – اختبار الاتصال</title>
<style>body{margin:0;min-height:100vh;display:grid;place-items:center;background:#060c20;color:#eaf0ff;font-family:Tahoma,Arial,sans-serif}
.c{text-align:center;padding:24px;border:1px solid #2e7bff55;border-radius:20px;background:#111c44}
#s{font-size:22px;font-weight:700;margin-top:8px}.ok{color:#2ecc8f}.bad{color:#ff5c6c}</style></head>
<body><div class="c"><div>الشريف كاست</div><div id="s">جارٍ الاتصال بالهاتف…</div>
<p id="i" style="color:#93a1c8">بانتظار بدء التقاط الشاشة من الهاتف</p>
<img id="v" alt="" style="display:none;max-width:90vw;max-height:70vh;border-radius:12px"></div>
<script>
const t=new URLSearchParams(location.search).get('t')||'';
const s=document.getElementById('s');
async function ping(p){
  try{const r=await fetch(p+'?t='+encodeURIComponent(t),{method:'POST',cache:'no-store'});
    if(!r.ok)throw new Error(r.status);
    s.textContent='تم الاتصال بالهاتف بنجاح';s.className='ok';
  }catch(e){s.textContent='انقطع الاتصال بالهاتف';s.className='bad';}
}
ping('/api/hello');setInterval(()=>ping('/api/ping'),3000);
const v=document.getElementById('v'),inf=document.getElementById('i');
let busy=false;
async function snap(){
  if(busy)return;busy=true;
  try{
    const r=await fetch('/api/snapshot?t='+encodeURIComponent(t)+'&_='+Date.now(),{cache:'no-store'});
    if(r.status===200){
      const u=URL.createObjectURL(await r.blob());const old=v.src;
      v.src=u;v.style.display='block';inf.style.display='none';
      if(old.startsWith('blob:'))URL.revokeObjectURL(old);
    }else{v.style.display='none';inf.style.display='block';}
  }catch(e){}
  busy=false;
}
setInterval(snap,250);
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
