import 'package:flutter/material.dart';
import 'package:flutter_localizations/flutter_localizations.dart';

import 'core/connection/cast_controller.dart';
import 'core/settings/app_settings.dart';
import 'core/theme/app_theme.dart';
import 'features/home/home_screen.dart';

class AlShareefCastApp extends StatefulWidget {
  const AlShareefCastApp({super.key});

  @override
  State<AlShareefCastApp> createState() => _AlShareefCastAppState();
}

class _AlShareefCastAppState extends State<AlShareefCastApp> {
  final AppSettings _settings = AppSettings();
  final CastController _cast = CastController();

  @override
  void dispose() {
    _settings.dispose();
    _cast.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'الشريف كاست',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.dark(),
      themeMode: ThemeMode.dark,
      locale: const Locale('ar'),
      supportedLocales: const [Locale('ar')],
      localizationsDelegates: const [
        GlobalMaterialLocalizations.delegate,
        GlobalWidgetsLocalizations.delegate,
        GlobalCupertinoLocalizations.delegate,
      ],
      home: HomeScreen(cast: _cast, settings: _settings),
    );
  }
}
