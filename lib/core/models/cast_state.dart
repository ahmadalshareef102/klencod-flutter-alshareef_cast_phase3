/// حالات الجلسة. الحالات غير المنفذة بعد تُستخدم في المراحل اللاحقة فقط.
enum CastPhase {
  idle, // لا توجد جلسة
  preparing, // صلاحيات + نقطة اتصال + خادم
  waitingForReceiver, // الخادم يعمل، بانتظار الكمبيوتر
  receiverConnected, // الكمبيوتر وصل فعليًا إلى الخادم (طلب موثّق)
  streaming, // المرحلة 4
  error,
}

enum HotspotState {
  off,
  starting,
  on,
  unsupported, // الجهاز/النظام لا يدعم LocalOnlyHotspot
  failed, // رفض النظام أو فشل لسبب آخر (الرسالة في المتحكم)
}

/// حالة التقاط الشاشة (المرحلة 3). منفصلة عن [CastPhase] لأنها تعمل فوق الجلسة.
enum CaptureStatus {
  off,
  starting,
  on,
  failed,
}

/// خيارات جودة البث. التطبيق الفعلي للجودة يتم في المرحلتين 4 و8.
enum QualityPreset {
  auto('تلقائي'),
  p480('480p'),
  p720('720p'),
  p1080('1080p');

  const QualityPreset(this.label);
  final String label;
}

/// معلومات الاتصال الحقيقية. كل الحقول null حتى تكتشفها الجلسة؛
/// لا توجد قيم افتراضية وهمية.
class ConnectionInfo {
  const ConnectionInfo({
    this.ssid,
    this.password,
    this.ipAddress,
    this.port,
    this.token,
    this.pin,
  });

  final String? ssid;
  final String? password;
  final String? ipAddress;
  final int? port;
  final String? token;

  /// رمز دخول من 4 أرقام يكتبه المستخدم بدل الرابط الطويل.
  final String? pin;

  bool get isEmpty =>
      ssid == null &&
      password == null &&
      ipAddress == null &&
      port == null &&
      token == null &&
      pin == null;

  String? get url =>
      (ipAddress != null && port != null) ? 'http://$ipAddress:$port' : null;

  /// العنوان الكامل مع رمز الاقتران (هو محتوى رمز QR).
  String? get pairingUrl =>
      (url != null && token != null) ? '$url/?t=$token' : null;

  /// نص جاهز للمشاركة (واتساب/تيليجرام...) يحوي كل ما يحتاجه الكمبيوتر.
  String? get shareText {
    final link = pairingUrl;
    if (link == null) return null;
    final b = StringBuffer('الشريف كاست – بيانات الاتصال\n');
    if (ssid != null) b.writeln('الشبكة: $ssid');
    if (password != null) b.writeln('كلمة المرور: $password');
    b.writeln('الرابط: $link');
    if (pin != null) b.writeln('أو افتح $url واكتب الرمز: $pin');
    return b.toString().trim();
  }
}
