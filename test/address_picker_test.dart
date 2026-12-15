import 'package:alshareef_cast/core/connection/address_picker.dart';
import 'package:alshareef_cast/core/platform/native_bridge.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('تفضَّل واجهة نقطة الاتصال على Wi-Fi العادي', () {
    final a = pickAddress(const [
      LocalAddress('wlan0', '192.168.1.20'),
      LocalAddress('ap0', '192.168.43.1'),
    ]);
    expect(a?.address, '192.168.43.1');
  });

  test('تُستبعد واجهة بيانات الجوال', () {
    final a = pickAddress(const [
      LocalAddress('rmnet_data0', '10.20.30.40'),
      LocalAddress('wlan0', '192.168.1.20'),
    ]);
    expect(a?.address, '192.168.1.20');
  });

  test('لا عنوان صالح يعيد null', () {
    expect(pickAddress(const [LocalAddress('rmnet0', '10.0.0.2')]), isNull);
    expect(pickAddress(const []), isNull);
  });
}
