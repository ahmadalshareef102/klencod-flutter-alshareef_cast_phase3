import 'dart:typed_data';

/// إطار شاشة واحد مرمّز JPEG كما وصل من Kotlin (المرحلة 3).
///
/// هذا ترميز مؤقت لإثبات الالتقاط من الطرف إلى الطرف قبل WebRTC
/// (المرحلة 4): يُبث للمتصفح كـ MJPEG عبر نفس خادم HTTP الموثّق.
class CaptureFrame {
  const CaptureFrame({
    required this.jpeg,
    required this.width,
    required this.height,
    required this.sequence,
    required this.capturedAtMs,
  });

  final Uint8List jpeg;
  final int width;
  final int height;

  /// عدّاد متزايد من جهة Android، يبدأ من 1 لكل جلسة التقاط.
  final int sequence;

  /// وقت الالتقاط على الهاتف (epoch ms).
  final int capturedAtMs;
}
