import 'dart:async';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';

import '../models/cast_state.dart';
import '../platform/native_bridge.dart';
import '../signaling/signaling_server.dart';
import 'address_picker.dart';

/// منسّق الجلسة: صلاحيات ← نقطة اتصال ← اكتشاف IP ← خادم الإشارة.
class CastController extends ChangeNotifier {
  CastController({NativeBridge? bridge}) : _bridge = bridge ?? NativeBridge();

  final NativeBridge _bridge;
  SignalingServer? _server;
  bool _disposed = false;

  CastPhase _phase = CastPhase.idle;
  HotspotState _hotspot = HotspotState.off;
  ConnectionInfo _info = const ConnectionInfo();
  String? _message;

  // ---- التقاط الشاشة (المرحلة 3)
  CaptureStatus _capture = CaptureStatus.off;
  CaptureStats _stats = const CaptureStats(active: false);
  double _fps = 0;
  Timer? _statsTimer;
  int _lastFrames = 0;
  DateTime? _lastStatsAt;

  CaptureStatus get capture => _capture;
  CaptureStats get captureStats => _stats;

  /// إطارات في الثانية كما قيست من عدّاد الإطارات (قد تكون 0 والشاشة ساكنة).
  double get captureFps => _fps;

  bool get canCapture =>
      (_phase == CastPhase.waitingForReceiver ||
          _phase == CastPhase.receiverConnected) &&
      (_capture == CaptureStatus.off || _capture == CaptureStatus.failed);
  bool get isCapturing =>
      _capture == CaptureStatus.on || _capture == CaptureStatus.starting;

  CastPhase get phase => _phase;
  HotspotState get hotspot => _hotspot;
  ConnectionInfo get info => _info;

  /// رسالة توضيحية للمستخدم (سبب فشل أو تنبيه). null إن لم توجد.
  String? get message => _message;

  bool get isActive => _phase != CastPhase.idle;
  bool get canStart =>
      _phase == CastPhase.idle || _phase == CastPhase.error;

  Future<void> start({bool manualHotspot = false}) async {
    if (!canStart) return;
    if (!Platform.isAndroid) {
      _update(
        phase: CastPhase.error,
        message: 'بث الشاشة يعمل على Android فقط.',
      );
      return;
    }
    _update(
      phase: CastPhase.preparing,
      hotspot: HotspotState.starting,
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
            message: 'لم تُمنح صلاحية الشبكة المحلية. امنحها من إعدادات التطبيق ثم أعد المحاولة.',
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
        snapshotProvider: () async =>
            _capture == CaptureStatus.on ? _bridge.captureSnapshot() : null,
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
    } catch (e) {
      await _teardown();
      _update(
        phase: CastPhase.error,
        hotspot: HotspotState.off,
        info: const ConnectionInfo(),
        message: 'حدث خطأ أثناء بدء الجلسة: $e',
      );
    }
  }

  /// يفتح قائمة المشاركة في أندرويد ببيانات الاتصال الحالية.
  Future<void> shareInfo() async {
    final t = _info.shareText;
    if (t == null) return;
    try {
      await _bridge.shareText(t);
    } catch (_) {}
  }

  /// يطلب إذن التقاط الشاشة ثم يبدأ الخدمة الأمامية ويراقب الإحصاءات.
  Future<void> startCapture() async {
    if (!canCapture) return;
    _update(captureStatus: CaptureStatus.starting, message: null);
    try {
      final granted = await _bridge.requestCapture();
      if (!granted) {
        _update(
          captureStatus: CaptureStatus.failed,
          message: 'لم تُمنح صلاحية التقاط الشاشة.',
        );
        return;
      }
      // الخدمة تبدأ بشكل غير متزامن؛ ننتظر حتى 4 ثوانٍ لتأكيد التشغيل الفعلي.
      CaptureStats s = const CaptureStats(active: false);
      for (var i = 0; i < 20; i++) {
        s = await _bridge.captureStats();
        if (s.active || s.error != null) break;
        await Future<void>.delayed(const Duration(milliseconds: 200));
      }
      if (!s.active) {
        await _bridge.stopCapture();
        _update(
          captureStatus: CaptureStatus.failed,
          message: s.error != null
              ? 'تعذر بدء التقاط الشاشة: ${s.error}'
              : 'لم تبدأ خدمة الالتقاط خلال المهلة.',
        );
        return;
      }
      _stats = s;
      _fps = 0;
      _lastFrames = s.frames;
      _lastStatsAt = DateTime.now();
      _update(captureStatus: CaptureStatus.on, message: null);
      _statsTimer?.cancel();
      _statsTimer =
          Timer.periodic(const Duration(seconds: 1), (_) => _pollStats());
    } catch (e) {
      _update(
        captureStatus: CaptureStatus.failed,
        message: 'تعذر بدء التقاط الشاشة: $e',
      );
    }
  }

  Future<void> stopCapture() async {
    _statsTimer?.cancel();
    _statsTimer = null;
    try {
      await _bridge.stopCapture();
    } catch (_) {}
    _fps = 0;
    _stats = const CaptureStats(active: false);
    _update(captureStatus: CaptureStatus.off);
  }

  Future<void> _pollStats() async {
    if (_capture != CaptureStatus.on) return;
    try {
      final s = await _bridge.captureStats();
      final now = DateTime.now();
      final dt = _lastStatsAt == null
          ? 1.0
          : now.difference(_lastStatsAt!).inMilliseconds / 1000.0;
      if (dt > 0) _fps = (s.frames - _lastFrames) / dt;
      _lastFrames = s.frames;
      _lastStatsAt = now;
      _stats = s;
      if (!s.active) {
        // أوقفه المستخدم من شريط النظام أو أنهاه أندرويد.
        _statsTimer?.cancel();
        _statsTimer = null;
        _fps = 0;
        _update(
          captureStatus: CaptureStatus.off,
          message: s.stoppedBySystem
              ? 'توقف التقاط الشاشة (أوقفه المستخدم أو النظام).'
              : (s.error ?? 'توقف التقاط الشاشة.'),
        );
      } else {
        notifyListeners();
      }
    } catch (_) {}
  }

  Future<void> stop() async {
    await _teardown();
    _update(
      phase: CastPhase.idle,
      hotspot: HotspotState.off,
      info: const ConnectionInfo(),
      captureStatus: CaptureStatus.off,
      message: null,
    );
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
    if (_phase == CastPhase.waitingForReceiver && connected) {
      _update(phase: CastPhase.receiverConnected);
    } else if (_phase == CastPhase.receiverConnected && !connected) {
      _update(phase: CastPhase.waitingForReceiver);
    }
  }

  Future<void> _teardown() async {
    _statsTimer?.cancel();
    _statsTimer = null;
    _fps = 0;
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
    ConnectionInfo? info,
    CaptureStatus? captureStatus,
    Object? message = _keep,
  }) {
    if (_disposed) return;
    if (captureStatus != null) _capture = captureStatus;
    if (phase != null) _phase = phase;
    if (hotspot != null) _hotspot = hotspot;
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
