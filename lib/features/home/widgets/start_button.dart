import 'package:flutter/material.dart';

import '../../../core/theme/app_colors.dart';

class StartButton extends StatelessWidget {
  const StartButton({super.key, required this.onPressed, this.disabledHint});

  final VoidCallback? onPressed;
  final String? disabledHint;

  @override
  Widget build(BuildContext context) {
    final enabled = onPressed != null;
    return Column(
      children: [
        AnimatedContainer(
          duration: const Duration(milliseconds: 250),
          height: 72,
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(24),
            gradient: enabled
                ? const LinearGradient(
                    colors: [AppColors.electricBlue, AppColors.electricGlow],
                  )
                : null,
            color: enabled ? null : AppColors.navySurface,
            boxShadow: enabled
                ? [
                    BoxShadow(
                      color: AppColors.electricBlue.withAlpha(100),
                      blurRadius: 24,
                    ),
                  ]
                : null,
          ),
          child: Material(
            color: Colors.transparent,
            child: InkWell(
              borderRadius: BorderRadius.circular(24),
              onTap: onPressed,
              child: Center(
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.play_arrow_rounded,
                      size: 34,
                      color: enabled ? Colors.white : AppColors.textMuted,
                    ),
                    const SizedBox(width: 8),
                    Text(
                      'بدء البث',
                      style: TextStyle(
                        fontSize: 22,
                        fontWeight: FontWeight.w800,
                        color: enabled ? Colors.white : AppColors.textMuted,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (!enabled && disabledHint != null) ...[
          const SizedBox(height: 8),
          Text(disabledHint!, style: Theme.of(context).textTheme.bodyMedium),
        ],
      ],
    );
  }
}
