/// حالات الجلسة. الحالات غير المنفذة بعد تُستخدم في المراحل اللاحقة فقط.
enum CastPhase {
  idle, // لا توجد جلسة
  preparing, // صلاحيات + نقطة اتصال + خادم
  waitingForReceiver, // الخادم يعمل، بانتظار الكمبيوتر
  receiverConnected, // الكمبيوتر وصل فعليًا إلى الخادم (طلب موثّق)
  streaming, // التقاط الشاشة يعمل والكمبيوتر متصل (المرحلة 3)
  error,
}

enum HotspotState {
  off,
  starting,
  on,
  unsupported, // الجهاز/النظام لا يدعم LocalOnlyHotspot
  failed, // رفض النظام أو فشل لسبب آخر (الرسالة في المتحكم)
}

/// حالة التقاط الشاشة (المرحلة 3، MediaProjection).
enum CaptureState {
  off,
  requesting, // بانتظار موافقة المستخدم على حوار النظام
  on,
  denied, // رفض المستخدم حوار النظام
  failed, // فشل تقني (الرسالة في المتحكم)
}

/// أرقام التقاط حقيقية من آخر إطار وصل فعلًا. لا قيم وهمية.
class CaptureInfo {
  const CaptureInfo({
    this.width,
    this.height,
    this.frameCount = 0,
    this.fps = 0,
  });

  final int? width;
  final int? height;
  final int frameCount;

  /// إطارات في الثانية مقاسة في Dart من وصول الإطارات الفعلي.
  final double fps;

  bool get hasFrame => width != null && height != null && frameCount > 0;

  String get resolutionLabel => hasFrame ? '$width×$height' : '—';
}

/// خيارات جودة البث. في المرحلة 3 تحدد دقة التقاط الشاشة،
/// وفي المرحلتين 4 و8 تحدد ترميز WebRTC والتكيّف.
enum QualityPreset {
  auto('تلقائي'),
  p480('480p'),
  p720('720p'),
  p1080('1080p');

  const QualityPreset(this.label);
  final String label;

  /// طول الضلع الأقصر المستهدف عند الالتقاط. «تلقائي» = 720 في المرحلة 3
  /// (توازن بين الوضوح وحجم إطارات JPEG)، ويصبح تكيّفيًا في المرحلة 8.
  /// لا تُكبَّر الشاشة أبدًا فوق دقتها الأصلية.
  int get captureShortSide => switch (this) {
        QualityPreset.auto => 720,
        QualityPreset.p480 => 480,
        QualityPreset.p720 => 720,
        QualityPreset.p1080 => 1080,
      };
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
