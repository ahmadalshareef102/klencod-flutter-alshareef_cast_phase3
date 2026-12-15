import 'package:flutter/services.dart';

import '../capture/capture_frame.dart';

/// نتيجة محاولة تشغيل نقطة الاتصال المحلية كما أعادها Android.
class HotspotResult {
  const HotspotResult({
    required this.ok,
    this.ssid,
    this.password,
    this.code,
    this.message,
  });

  final bool ok;
  final String? ssid;
  final String? password;
  final String? code;
  final String? message;

  bool get unsupported => code == 'unsupported';
}

class LocalAddress {
  const LocalAddress(this.interfaceName, this.address);

  final String interfaceName;
  final String address;
}

/// نتيجة محاولة بدء التقاط الشاشة كما أعادها Android.
class CaptureResult {
  const CaptureResult({required this.ok, this.code, this.message});

  final bool ok;
  final String? code;
  final String? message;

  bool get denied => code == 'denied';
}

/// الجسر الوحيد إلى كود Kotlin. لا منطق هنا، فقط تحويل البيانات.
class NativeBridge {
  NativeBridge() {
    _ch.setMethodCallHandler((call) async {
      if (call.method == 'captureStopped') {
        onCaptureStopped?.call(call.arguments as String?);
      }
      return null;
    });
  }

  static const MethodChannel _ch = MethodChannel('alshareef/cast');
  static const EventChannel _framesCh = EventChannel('alshareef/cast_frames');

  /// يُستدعى عندما يوقف النظام الالتقاط من خارج التطبيق
  /// (زر الإيقاف في شريط الحالة/الإشعار، أو إلغاء الإذن).
  void Function(String? reason)? onCaptureStopped;

  /// إطارات الشاشة JPEG القادمة من Android. الاشتراك وحده لا يبدأ
  /// الالتقاط؛ البدء عبر [startCapture] بعد موافقة المستخدم.
  Stream<CaptureFrame> get frames =>
      _framesCh.receiveBroadcastStream().map((dynamic e) {
        final m = Map<Object?, Object?>.from(e as Map);
        return CaptureFrame(
          jpeg: m['jpeg'] as Uint8List,
          width: (m['width'] as num).toInt(),
          height: (m['height'] as num).toInt(),
          sequence: (m['sequence'] as num).toInt(),
          capturedAtMs: (m['capturedAtMs'] as num).toInt(),
        );
      });

  /// يعرض حوار إذن التقاط الشاشة في النظام، وإن وافق المستخدم يبدأ
  /// خدمة أمامية + MediaProjection في Kotlin. لا يكتمل إلا بعد أن
  /// يبدأ الالتقاط فعليًا أو يُرفض/يفشل.
  Future<CaptureResult> startCapture({required int maxShortSide}) async {
    final m = await _ch.invokeMapMethod<String, dynamic>(
      'startCapture',
      {'maxShortSide': maxShortSide},
    );
    if (m == null) {
      return const CaptureResult(
        ok: false,
        code: 'generic',
        message: 'لم يُرجع النظام أي نتيجة.',
      );
    }
    return CaptureResult(
      ok: m['ok'] == true,
      code: m['code'] as String?,
      message: m['message'] as String?,
    );
  }

  Future<void> stopCapture() => _ch.invokeMethod<void>('stopCapture');

  /// معدل ترميز الإطارات: منخفض بانتظار الكمبيوتر، أعلى أثناء المشاهدة.
  Future<void> setCaptureFps(int fps) =>
      _ch.invokeMethod<void>('setCaptureFps', {'fps': fps});

  Future<bool> ensureNetworkPermissions() async =>
      await _ch.invokeMethod<bool>('ensureNetworkPermissions') ?? false;

  Future<HotspotResult> startHotspot() async {
    final m = await _ch.invokeMapMethod<String, dynamic>('startHotspot');
    if (m == null) {
      return const HotspotResult(
        ok: false,
        code: 'generic',
        message: 'لم يُرجع النظام أي نتيجة.',
      );
    }
    return HotspotResult(
      ok: m['ok'] == true,
      ssid: m['ssid'] as String?,
      password: m['password'] as String?,
      code: m['code'] as String?,
      message: m['message'] as String?,
    );
  }

  Future<void> shareText(String text) =>
      _ch.invokeMethod<void>('shareText', {'text': text});

  Future<void> stopHotspot() => _ch.invokeMethod<void>('stopHotspot');

  Future<List<LocalAddress>> localAddresses() async {
    final list = await _ch.invokeListMethod<Map<Object?, Object?>>(
          'localAddresses',
        ) ??
        const [];
    return [
      for (final m in list)
        LocalAddress(m['interface'] as String, m['address'] as String),
    ];
  }
}
