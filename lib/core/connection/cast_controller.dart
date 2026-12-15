import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import '../capture/capture_frame.dart';
import '../models/cast_state.dart';
import '../platform/native_bridge.dart';
import '../signaling/signaling_server.dart';
import 'address_picker.dart';

/// منسّق الجلسة: صلاحيات ← نقطة اتصال ← اكتشاف IP ← خادم الإشارة
/// ← إذن التقاط الشاشة (المرحلة 3) ← إطارات JPEG إلى الخادم.
class CastController extends ChangeNotifier {
  CastController({NativeBridge? bridge}) : _bridge = bridge ?? NativeBridge() {
    _bridge.onCaptureStopped = _onCaptureStopped;
  }

  final NativeBridge _bridge;
  SignalingServer? _server;
  StreamSubscription<CaptureFrame>? _frameSub;
  bool _disposed = false;
  bool _stopping = false;

  CastPhase _phase = CastPhase.idle;
  HotspotState _hotspot = HotspotState.off;
  CaptureState _capture = CaptureState.off;
  CaptureInfo _captureInfo = const CaptureInfo();
  ConnectionInfo _info = const ConnectionInfo();
  QualityPreset _quality = QualityPreset.auto;
  String? _message;

  // قياس FPS من وصول الإطارات الفعلي إلى Dart.
  DateTime? _fpsWindowStart;
  int _fpsWindowFrames = 0;
  double _fps = 0;
  DateTime? _lastCaptureUiUpdate;

  CastPhase get phase => _phase;
  HotspotState get hotspot => _hotspot;
  CaptureState get capture => _capture;
  CaptureInfo get captureInfo => _captureInfo;
  ConnectionInfo get info => _info;

  /// رسالة توضيحية للمستخدم (سبب فشل أو تنبيه). null إن لم توجد.
  String? get message => _message;

  bool get isActive => _phase != CastPhase.idle;
  bool get canStart => _phase == CastPhase.idle || _phase == CastPhase.error;

  /// الجلسة تعمل لكن الالتقاط متوقف/مرفوض: يمكن إعادة طلب الإذن
  /// دون قطع الاتصال بالكمبيوتر.
  bool get canRetryCapture =>
      isActive &&
      _phase != CastPhase.preparing &&
      (_capture == CaptureState.off ||
          _capture == CaptureState.denied ||
          _capture == CaptureState.failed);

  Future<void> start({
    bool manualHotspot = false,
    QualityPreset quality = QualityPreset.auto,
  }) async {
    if (!canStart) return;
    if (!Platform.isAndroid) {
      _update(
        phase: CastPhase.error,
        message: 'بث الشاشة يعمل على Android فقط.',
      );
      return;
    }
    _quality = quality;
    _update(
      phase: CastPhase.preparing,
      hotspot: HotspotState.starting,
      capture: CaptureState.off,
      captureInfo: const CaptureInfo(),
      info: const ConnectionInfo(),
      message: null,
    );
    try {
      String? ssid;
      String? password;
      String? note;
      var hotspotOn = false;
      if (manualHotspot) {
        _update(hotspot: HotspotState.off);
        note = 'الوضع اليدوي: شغّل نقطة اتصال الهاتف من إعدادات أندرويد '
            'وصل الكمبيوتر بها.';
      } else {
        if (!await _bridge.ensureNetworkPermissions()) {
          _update(
            phase: CastPhase.error,
            hotspot: HotspotState.off,
            message:
                'لم تُمنح صلاحية الشبكة المحلية. امنحها من إعدادات التطبيق ثم أعد المحاولة.',
          );
          return;
        }

        final hs = await _bridge.startHotspot();
        if (hs.ok) {
          hotspotOn = true;
          ssid = hs.ssid;
          password = hs.password;
          _update(hotspot: HotspotState.on);
        } else {
          _update(
            hotspot:
                hs.unsupported ? HotspotState.unsupported : HotspotState.failed,
          );
          note = '${hs.message ?? 'تعذر إنشاء نقطة الاتصال.'} '
              'يمكنك تشغيل نقطة اتصال الهاتف يدويًا أو الاتصال بنفس شبكة Wi-Fi مع الكمبيوتر.';
        }
      }

      final addr = await _discoverAddress();
      if (addr == null) {
        await _teardown();
        _update(
          phase: CastPhase.error,
          hotspot: hotspotOn ? HotspotState.off : _hotspot,
          capture: CaptureState.off,
          info: const ConnectionInfo(),
          message: note ??
              'لم يُعثر على عنوان شبكة محلي. تأكد من اتصال الهاتف بشبكة أو تشغيل نقطة اتصال.',
        );
        return;
      }

      final token = SignalingServer.generateToken();
      final pin = SignalingServer.generatePin();
      final server = SignalingServer(
        token: token,
        pin: pin,
        onReceiverStateChanged: _onReceiverState,
      );
      final port = await server.start();
      _server = server;

      _update(
        phase: CastPhase.waitingForReceiver,
        info: ConnectionInfo(
          ssid: ssid,
          password: password,
          ipAddress: addr.address,
          port: port,
          token: token,
          pin: pin,
        ),
        message: note,
      );

      // إذن الشاشة بعد قيام الخادم: إن رفضه المستخدم تبقى الجلسة
      // قائمة ويمكنه إعادة الطلب دون إعادة الاقتران.
      await _startCapture();
    } catch (e) {
      await _teardown();
      _update(
        phase: CastPhase.error,
        hotspot: HotspotState.off,
        capture: CaptureState.off,
        info: const ConnectionInfo(),
        message: 'حدث خطأ أثناء بدء الجلسة: $e',
      );
    }
  }

  /// إعادة طلب إذن التقاط الشاشة أثناء جلسة قائمة.
  Future<void> retryCapture() async {
    if (!canRetryCapture) return;
    await _startCapture();
  }

  Future<void> _startCapture() async {
    if (_capture == CaptureState.on || _capture == CaptureState.requesting) {
      return;
    }
    _update(capture: CaptureState.requesting);
    _frameSub ??= _bridge.frames.listen(
      _onFrame,
      onError: (Object _) {},
    );
    try {
      final r =
          await _bridge.startCapture(maxShortSide: _quality.captureShortSide);
      if (_disposed || !isActive) {
        // أوقف المستخدم الجلسة أثناء حوار الإذن.
        try {
          await _bridge.stopCapture();
        } catch (_) {}
        return;
      }
      if (r.ok) {
        _update(
          capture: CaptureState.on,
          phase: _phase == CastPhase.receiverConnected
              ? CastPhase.streaming
              : _phase,
        );
        await _applyCaptureFps();
      } else if (r.denied) {
        _update(
          capture: CaptureState.denied,
          message: 'لم يُمنح إذن التقاط الشاشة، فلن تصل صورة إلى الكمبيوتر. '
              'اضغط «إعادة طلب إذن الشاشة» ووافق على حوار النظام.',
        );
      } else {
        _update(
          capture: CaptureState.failed,
          message: r.message ?? 'تعذر بدء التقاط الشاشة.',
        );
      }
    } catch (e) {
      if (_disposed || !isActive) return;
      _update(
        capture: CaptureState.failed,
        message: 'تعذر بدء التقاط الشاشة: $e',
      );
    }
  }

  void _onFrame(CaptureFrame f) {
    _server?.addFrame(f);

    final now = DateTime.now();
    _fpsWindowStart ??= now;
    _fpsWindowFrames++;
    final elapsedMs = now.difference(_fpsWindowStart!).inMilliseconds;
    if (elapsedMs >= 1000) {
      _fps = _fpsWindowFrames * 1000 / elapsedMs;
      _fpsWindowStart = now;
      _fpsWindowFrames = 0;
    }

    final last = _lastCaptureUiUpdate;
    if (last == null || now.difference(last).inMilliseconds >= 500) {
      _lastCaptureUiUpdate = now;
      _update(
        capture:
            _capture == CaptureState.requesting ? CaptureState.on : _capture,
        captureInfo: CaptureInfo(
          width: f.width,
          height: f.height,
          frameCount: f.sequence,
          fps: _fps,
        ),
        phase: _phase == CastPhase.receiverConnected
            ? CastPhase.streaming
            : _phase,
      );
    }
  }

  /// معدل الإطارات: 3 بانتظار الكمبيوتر (إثبات حياة وتوفير بطارية)،
  /// و12 أثناء المشاهدة. WebRTC في المرحلة 4 يرفع هذا كثيرًا.
  Future<void> _applyCaptureFps() async {
    final watching =
        _phase == CastPhase.receiverConnected || _phase == CastPhase.streaming;
    try {
      await _bridge.setCaptureFps(watching ? 12 : 3);
    } catch (_) {}
  }

  void _onCaptureStopped(String? reason) {
    if (_stopping || _disposed || !isActive) return;
    if (_capture == CaptureState.off) return;
    _update(
      capture: CaptureState.off,
      phase:
          _phase == CastPhase.streaming ? CastPhase.receiverConnected : _phase,
      message: reason ??
          'أوقف النظام التقاط الشاشة. اضغط «إعادة طلب إذن الشاشة» للمتابعة.',
    );
  }

  /// يفتح قائمة المشاركة في أندرويد ببيانات الاتصال الحالية.
  Future<void> shareInfo() async {
    final t = _info.shareText;
    if (t == null) return;
    try {
      await _bridge.shareText(t);
    } catch (_) {}
  }

  Future<void> stop() async {
    _stopping = true;
    await _teardown();
    _update(
      phase: CastPhase.idle,
      hotspot: HotspotState.off,
      capture: CaptureState.off,
      captureInfo: const CaptureInfo(),
      info: const ConnectionInfo(),
      message: null,
    );
    _stopping = false;
  }

  Future<LocalAddress?> _discoverAddress() async {
    // الواجهة قد تتأخر لحظات بعد تشغيل نقطة الاتصال.
    for (var i = 0; i < 10; i++) {
      final a = pickAddress(await _bridge.localAddresses());
      if (a != null) return a;
      await Future<void>.delayed(const Duration(milliseconds: 500));
    }
    return null;
  }

  void _onReceiverState(bool connected) {
    if (connected &&
        (_phase == CastPhase.waitingForReceiver ||
            _phase == CastPhase.receiverConnected)) {
      _update(
        phase: _capture == CaptureState.on
            ? CastPhase.streaming
            : CastPhase.receiverConnected,
      );
      unawaited(_applyCaptureFps());
    } else if (!connected &&
        (_phase == CastPhase.receiverConnected ||
            _phase == CastPhase.streaming)) {
      _update(phase: CastPhase.waitingForReceiver);
      unawaited(_applyCaptureFps());
    }
  }

  Future<void> _teardown() async {
    final sub = _frameSub;
    _frameSub = null;
    try {
      await sub?.cancel();
    } catch (_) {}
    try {
      await _bridge.stopCapture();
    } catch (_) {}
    final s = _server;
    _server = null;
    try {
      await s?.stop();
    } catch (_) {}
    try {
      await _bridge.stopHotspot();
    } catch (_) {}
  }

  void _update({
    CastPhase? phase,
    HotspotState? hotspot,
    CaptureState? capture,
    CaptureInfo? captureInfo,
    ConnectionInfo? info,
    Object? message = _keep,
  }) {
    if (_disposed) return;
    if (phase != null) _phase = phase;
    if (hotspot != null) _hotspot = hotspot;
    if (capture != null) _capture = capture;
    if (captureInfo != null) _captureInfo = captureInfo;
    if (info != null) _info = info;
    if (!identical(message, _keep)) _message = message as String?;
    notifyListeners();
  }

  static const Object _keep = Object();

  @override
  void dispose() {
    _disposed = true;
    unawaited(_teardown());
    super.dispose();
  }
}
