import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';

import '../../../core/models/cast_state.dart';

/// يعرض بيانات الاتصال الحقيقية فقط. عند عدم وجودها يعرض رسالة
/// توضيحية بدل أي قيم افتراضية.
class ConnectionInfoCard extends StatelessWidget {
  const ConnectionInfoCard({super.key, required this.info, this.onShare});

  final ConnectionInfo info;

  /// يفتح قائمة المشاركة (واتساب وغيره) ببيانات الاتصال.
  final VoidCallback? onShare;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Card(
      margin: EdgeInsets.zero,
      child: Padding(
        padding: const EdgeInsets.all(16),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('معلومات الاتصال', style: text.titleMedium),
            const SizedBox(height: 10),
            if (info.isEmpty)
              Text(
                'ستظهر هنا بيانات الشبكة وعنوان المستقبل ورمز QR '
                'بعد بدء البث.',
                style: text.bodyMedium,
              )
            else ...[
              _Row(
                'اسم الشبكة',
                info.ssid ?? 'الشبكة المتصل بها الهاتف حاليًا',
              ),
              if (info.password != null) _Row('كلمة المرور', info.password),
              _Row('عنوان المستقبل', info.url),
              if (info.pin != null) _Row('رمز الدخول', info.pin),
              if (info.pairingUrl != null) ...[
                const SizedBox(height: 12),
                Center(
                  child: Container(
                    padding: const EdgeInsets.all(10),
                    decoration: BoxDecoration(
                      color: Colors.white,
                      borderRadius: BorderRadius.circular(14),
                    ),
                    child: QrImageView(
                      data: info.pairingUrl!,
                      size: 170,
                      backgroundColor: Colors.white,
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: () => _copy(context, info.pairingUrl!),
                        icon: const Icon(Icons.link_rounded),
                        label: const Text('نسخ الرابط الكامل'),
                      ),
                    ),
                    const SizedBox(width: 10),
                    Expanded(
                      child: OutlinedButton.icon(
                        onPressed: onShare,
                        icon: const Icon(Icons.share_rounded),
                        label: const Text('مشاركة'),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                Text(
                  '1) صل الكمبيوتر بالشبكة أعلاه.\n'
                  '2) في Chrome افتح عنوان المستقبل واكتب رمز الدخول، '
                  'أو افتح الرابط الكامل مباشرة.',
                  style: text.bodyMedium,
                ),
              ],
            ],
          ],
        ),
      ),
    );
  }
}

void _copy(BuildContext context, String value) {
  Clipboard.setData(ClipboardData(text: value));
  ScaffoldMessenger.of(context)
    ..hideCurrentSnackBar()
    ..showSnackBar(const SnackBar(content: Text('تم النسخ')));
}

class _Row extends StatelessWidget {
  const _Row(this.label, this.value);

  final String label;
  final String? value;

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 4),
      child: Row(
        children: [
          Text(label, style: Theme.of(context).textTheme.bodyMedium),
          const SizedBox(width: 12),
          Expanded(
            child: SelectableText(
              value ?? 'غير متاح',
              textDirection: TextDirection.ltr,
              textAlign: TextAlign.end,
            ),
          ),
          if (value != null)
            IconButton(
              tooltip: 'نسخ',
              visualDensity: VisualDensity.compact,
              icon: const Icon(Icons.copy_rounded, size: 18),
              onPressed: () => _copy(context, value!),
            ),
        ],
      ),
    );
  }
}
