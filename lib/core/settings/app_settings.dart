import 'package:flutter/foundation.dart';

import '../models/cast_state.dart';

/// إعدادات التطبيق (في الذاكرة فقط في المرحلة 1؛ لا تخزين دائم
/// لأن البيانات الوحيدة هنا تفضيل الجودة، ولا حاجة لحفظ أي سر).
class AppSettings extends ChangeNotifier {
  QualityPreset _quality = QualityPreset.auto;

  bool _manualHotspot = false;

  /// true: لا ينشئ التطبيق نقطة اتصال؛ يستخدم نقطة اتصال الهاتف التي
  /// شغّلتها أنت يدويًا (اسم وكلمة مرور ثابتان يحفظهما الكمبيوتر مرة واحدة).
  bool get manualHotspot => _manualHotspot;

  set manualHotspot(bool v) {
    if (v == _manualHotspot) return;
    _manualHotspot = v;
    notifyListeners();
  }

  QualityPreset get quality => _quality;

  set quality(QualityPreset value) {
    if (value == _quality) return;
    _quality = value;
    notifyListeners();
  }
}
