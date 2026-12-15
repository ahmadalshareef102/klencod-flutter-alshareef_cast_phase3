import 'package:flutter/material.dart';

import '../../core/models/cast_state.dart';
import '../../core/settings/app_settings.dart';

class SettingsScreen extends StatelessWidget {
  const SettingsScreen({super.key, required this.settings});

  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Scaffold(
      appBar: AppBar(title: const Text('الإعدادات')),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: settings,
          builder: (context, _) => ListView(
            padding: const EdgeInsets.all(20),
            children: [
              Text('جودة البث', style: text.titleMedium),
              const SizedBox(height: 6),
              Text(
                'يحدد دقة التقاط الشاشة عند بدء البث (التلقائي = 720p '
                'في هذه المرحلة). تغييره أثناء البث يسري من الجلسة التالية.',
                style: text.bodyMedium,
              ),
              const SizedBox(height: 14),
              SegmentedButton<QualityPreset>(
                showSelectedIcon: false,
                segments: [
                  for (final q in QualityPreset.values)
                    ButtonSegment(value: q, label: Text(q.label)),
                ],
                selected: {settings.quality},
                onSelectionChanged: (s) => settings.quality = s.first,
              ),
              const SizedBox(height: 28),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: const Text('نقطة اتصال يدوية (ثابتة)'),
                subtitle: const Text(
                  'شغّل نقطة اتصال الهاتف من إعدادات أندرويد بالاسم وكلمة مرور '
                  'قصيرة تختارها. يتصل بها الكمبيوتر مرة واحدة ويحفظها، '
                  'فلا تكتب كلمة المرور بعد ذلك.',
                ),
                value: settings.manualHotspot,
                onChanged: (v) => settings.manualHotspot = v,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
