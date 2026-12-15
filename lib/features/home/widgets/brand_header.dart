import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

/// الشعار + الاسم. الشعار مرسوم برمجيًا (أيقونة داخل دائرة متوهجة)
/// إلى أن يُزوَّد ملف شعار رسمي.
class BrandHeader extends StatelessWidget {
  const BrandHeader({super.key});

  @override
  Widget build(BuildContext context) {
    final text = Theme.of(context).textTheme;
    return Column(
      children: [
        Container(
          width: 96,
          height: 96,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            gradient: const LinearGradient(
              begin: Alignment.topRight,
              end: Alignment.bottomLeft,
              colors: [AppColors.electricGlow, AppColors.electricBlue],
            ),
            boxShadow: [
              BoxShadow(
                color: AppColors.electricBlue.withAlpha(110),
                blurRadius: 32,
                spreadRadius: 2,
              ),
            ],
          ),
          child: const Icon(Icons.cast_rounded, size: 48, color: Colors.white),
        ),
        const SizedBox(height: 16),
        Text('الشريف كاست', style: text.headlineMedium),
        const SizedBox(height: 4),
        Text('AlShareef Cast', style: text.bodyMedium),
      ],
    );
  }
}
