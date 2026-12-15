import 'package:alshareef_cast/app.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  // شاشة أطول من الافتراضية حتى تُبنى كل البطاقات في القائمة.
  void useTallSurface(WidgetTester t) {
    t.view.physicalSize = const Size(800, 1800);
    t.view.devicePixelRatio = 1;
    addTearDown(t.view.reset);
  }

  testWidgets('الصفحة الرئيسية تعرض الاسم وزر البدء وحالة الاتصال', (t) async {
    useTallSurface(t);
    await t.pumpWidget(const AlShareefCastApp());
    await t.pumpAndSettle();

    expect(find.text('الشريف كاست'), findsWidgets);
    expect(find.text('بدء البث'), findsOneWidget);
    expect(find.text('غير متصل'), findsOneWidget);
    expect(find.text('التقاط الشاشة'), findsOneWidget);
    expect(find.text('معلومات الاتصال'), findsOneWidget);
  });

  testWidgets('تغيير جودة البث من الإعدادات ينعكس على الرئيسية', (t) async {
    useTallSurface(t);
    await t.pumpWidget(const AlShareefCastApp());
    await t.tap(find.byTooltip('الإعدادات'));
    await t.pumpAndSettle();
    await t.tap(find.text('720p'));
    await t.pumpAndSettle();
    t.state<NavigatorState>(find.byType(Navigator)).pop();
    await t.pumpAndSettle();

    expect(find.text('720p'), findsOneWidget);
  });
}
