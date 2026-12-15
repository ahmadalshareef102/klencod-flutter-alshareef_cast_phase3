import 'dart:typed_data';

import 'package:flutter/services.dart';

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

/// إحصاءات الالتقاط كما تقرؤها الخدمة الأصلية.
class CaptureStats {
  const CaptureStats({
    required this.active,
    this.frames = 0,
    this.width = 0,
    this.height = 0,
    this.error,
    this.stoppedBySystem = false,
  });

  final bool active;
  final int frames;
  final int width;
  final int height;
  final String? error;
  final bool stoppedBySystem;
}

class LocalAddress {
  const LocalAddress(this.interfaceName, this.address);

  final String interfaceName;
  final String address;
}

/// الجسر الوحيد إلى كود Kotlin. لا منطق هنا، فقط تحويل البيانات.
class NativeBridge {
  static const MethodChannel _ch = MethodChannel('alshareef/cast');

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

  /// يعرض نافذة إذن التقاط الشاشة؛ true إن وافق المستخدم وبدأت الخدمة.
  Future<bool> requestCapture() async =>
      await _ch.invokeMethod<bool>('requestCapture') ?? false;

  Future<void> stopCapture() => _ch.invokeMethod<void>('stopCapture');

  Future<CaptureStats> captureStats() async {
    final m = await _ch.invokeMapMethod<String, dynamic>('captureStats');
    if (m == null) return const CaptureStats(active: false);
    return CaptureStats(
      active: m['active'] == true,
      frames: (m['frames'] as num?)?.toInt() ?? 0,
      width: (m['width'] as num?)?.toInt() ?? 0,
      height: (m['height'] as num?)?.toInt() ?? 0,
      error: m['error'] as String?,
      stoppedBySystem: m['stoppedBySystem'] == true,
    );
  }

  /// آخر إطار JPEG، أو null إن لم يصل إطار بعد.
  Future<Uint8List?> captureSnapshot() =>
      _ch.invokeMethod<Uint8List>('captureSnapshot');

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
