import 'package:alshareef_cast/app.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('الصفحة الرئيسية تعرض الاسم وزر البدء وحالة الاتصال', (t) async {
    await t.pumpWidget(const AlShareefCastApp());
    await t.pumpAndSettle();

    expect(find.text('الشريف كاست'), findsWidgets);
    expect(find.text('بدء البث'), findsOneWidget);
    expect(find.text('غير متصل'), findsOneWidget);
    expect(find.text('معلومات الاتصال'), findsOneWidget);
  });

  testWidgets('تغيير جودة البث من الإعدادات ينعكس على الرئيسية', (t) async {
    await t.pumpWidget(const AlShareefCastApp());
    await t.tap(find.byTooltip('الإعدادات'));
    await t.pumpAndSettle();
    await t.tap(find.text('720p'));
    await t.pumpAndSettle();
    await t.pageBack();
    await t.pumpAndSettle();

    expect(find.text('720p'), findsOneWidget);
  });
}
