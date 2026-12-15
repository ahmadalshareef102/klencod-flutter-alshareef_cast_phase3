import 'package:flutter/material.dart';

import '../../core/connection/cast_controller.dart';
import '../../core/models/cast_state.dart';
import '../../core/settings/app_settings.dart';
import '../../core/theme/app_colors.dart';
import '../settings/settings_screen.dart';
import 'widgets/brand_header.dart';
import 'widgets/connection_info_card.dart';
import 'widgets/start_button.dart';
import 'widgets/status_tile.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({super.key, required this.cast, required this.settings});

  final CastController cast;
  final AppSettings settings;

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(
        title: const Text('الشريف كاست'),
        actions: [
          IconButton(
            tooltip: 'الإعدادات',
            icon: const Icon(Icons.settings_rounded),
            onPressed: () => Navigator.of(context).push(
              MaterialPageRoute<void>(
                builder: (_) => SettingsScreen(settings: settings),
              ),
            ),
          ),
        ],
      ),
      body: SafeArea(
        child: AnimatedBuilder(
          animation: Listenable.merge([cast, settings]),
          builder: (context, _) {
            return LayoutBuilder(
              builder: (context, constraints) {
                final wide = constraints.maxWidth >= 600;
                return Center(
                  child: ConstrainedBox(
                    constraints: const BoxConstraints(maxWidth: 560),
                    child: ListView(
                      padding: EdgeInsets.symmetric(
                        horizontal: wide ? 0 : 20,
                        vertical: 12,
                      ),
                      children: [
                        const BrandHeader(),
                        const SizedBox(height: 28),
                        StartButton(
                          onPressed: cast.canStart
                              ? () {
                                  cast.start(
                                    manualHotspot: settings.manualHotspot,
                                  );
                                }
                              : null,
                          disabledHint: cast.phase == CastPhase.preparing
                              ? 'جارٍ التجهيز…'
                              : null,
                        ),
                        if (cast.message != null) ...[
                          const SizedBox(height: 12),
                          Text(
                            cast.message!,
                            textAlign: TextAlign.center,
                            style: TextStyle(
                              color: cast.phase == CastPhase.error
                                  ? AppColors.danger
                                  : AppColors.warning,
                            ),
                          ),
                        ],
                        const SizedBox(height: 24),
                        StatusTile(
                          icon: Icons.link_rounded,
                          title: 'حالة الاتصال',
                          value: _phaseLabel(cast.phase),
                          color: _phaseColor(cast.phase),
                        ),
                        const SizedBox(height: 12),
                        StatusTile(
                          icon: Icons.wifi_tethering_rounded,
                          title: 'نقطة الاتصال',
                          value: _hotspotLabel(cast.hotspot),
                          color: _hotspotColor(cast.hotspot),
                        ),
                        const SizedBox(height: 12),
                        StatusTile(
                          icon: Icons.screen_share_rounded,
                          title: 'التقاط الشاشة',
                          value: _captureLabel(cast),
                          color: _captureColor(cast.capture),
                        ),
                        const SizedBox(height: 12),
                        StatusTile(
                          icon: Icons.high_quality_rounded,
                          title: 'جودة البث',
                          value: settings.quality.label,
                          color: AppColors.electricGlow,
                        ),
                        const SizedBox(height: 12),
                        ConnectionInfoCard(info: cast.info, onShare: cast.shareInfo),
                        const SizedBox(height: 16),
                        if (cast.isCapturing)
                          OutlinedButton.icon(
                            onPressed: cast.capture == CaptureStatus.starting
                                ? null
                                : cast.stopCapture,
                            icon: const Icon(Icons.videocam_off_rounded),
                            label: const Text('إيقاف التقاط الشاشة'),
                            style: OutlinedButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                            ),
                          )
                        else
                          FilledButton.icon(
                            onPressed: cast.canCapture ? cast.startCapture : null,
                            icon: const Icon(Icons.videocam_rounded),
                            label: const Text('بدء التقاط الشاشة'),
                            style: FilledButton.styleFrom(
                              minimumSize: const Size.fromHeight(52),
                            ),
                          ),
                        const SizedBox(height: 24),
                        OutlinedButton.icon(
                          onPressed: cast.isActive ? cast.stop : null,
                          icon: const Icon(Icons.stop_circle_outlined),
                          label: const Text('إيقاف البث'),
                          style: OutlinedButton.styleFrom(
                            foregroundColor: AppColors.danger,
                            minimumSize: const Size.fromHeight(52),
                            side: BorderSide(
                              color: cast.isActive
                                  ? AppColors.danger
                                  : AppColors.textMuted.withAlpha(60),
                            ),
                          ),
                        ),
                        const SizedBox(height: 16),
                      ],
                    ),
                  ),
                );
              },
            );
          },
        ),
      ),
    );
  }

  static String _phaseLabel(CastPhase p) => switch (p) {
        CastPhase.idle => 'غير متصل',
        CastPhase.preparing => 'جارٍ التجهيز…',
        CastPhase.waitingForReceiver => 'بانتظار الكمبيوتر',
        CastPhase.receiverConnected => 'الكمبيوتر متصل',
        CastPhase.streaming => 'البث يعمل',
        CastPhase.error => 'حدث خطأ',
      };

  static Color _phaseColor(CastPhase p) => switch (p) {
        CastPhase.idle => AppColors.textMuted,
        CastPhase.preparing => AppColors.warning,
        CastPhase.waitingForReceiver => AppColors.warning,
        CastPhase.receiverConnected => AppColors.success,
        CastPhase.streaming => AppColors.success,
        CastPhase.error => AppColors.danger,
      };

  static String _captureLabel(CastController c) => switch (c.capture) {
        CaptureStatus.off => 'متوقف',
        CaptureStatus.starting => 'بانتظار الإذن…',
        CaptureStatus.on =>
          '${c.captureStats.width}×${c.captureStats.height} · '
              '${c.captureFps.toStringAsFixed(0)} إطار/ث',
        CaptureStatus.failed => 'تعذر البدء',
      };

  static Color _captureColor(CaptureStatus s) => switch (s) {
        CaptureStatus.off => AppColors.textMuted,
        CaptureStatus.starting => AppColors.warning,
        CaptureStatus.on => AppColors.success,
        CaptureStatus.failed => AppColors.danger,
      };

  static String _hotspotLabel(HotspotState s) => switch (s) {
        HotspotState.off => 'متوقفة',
        HotspotState.starting => 'جارٍ التشغيل…',
        HotspotState.on => 'تعمل',
        HotspotState.unsupported => 'غير مدعومة على هذا الجهاز',
        HotspotState.failed => 'تعذر تشغيلها',
      };

  static Color _hotspotColor(HotspotState s) => switch (s) {
        HotspotState.off => AppColors.textMuted,
        HotspotState.starting => AppColors.warning,
        HotspotState.on => AppColors.success,
        HotspotState.unsupported => AppColors.danger,
        HotspotState.failed => AppColors.danger,
      };
}
