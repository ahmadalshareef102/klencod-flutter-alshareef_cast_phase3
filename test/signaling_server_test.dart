import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alshareef_cast/core/signaling/signaling_server.dart';
import 'package:flutter_test/flutter_test.dart';

Future<MapEntry<int, String>> _req(int port, String path,
    {String method = 'GET'}) async {
  final c = HttpClient();
  try {
    final r = await c.openUrl(method, Uri.parse('http://127.0.0.1:$port$path'));
    final res = await r.close();
    final body = await res.transform(utf8.decoder).join();
    return MapEntry(res.statusCode, body);
  } finally {
    c.close(force: true);
  }
}

void main() {
  late SignalingServer server;
  late int port;
  final states = <bool>[];

  setUp(() async {
    states.clear();
    server = SignalingServer(
      token: 'abc123',
      pin: '4821',
      onReceiverStateChanged: states.add,
    );
    port = await server.start(preferredPort: 0);
  });

  tearDown(() => server.stop());

  test('يُختار منفذ فعلي ولا يُقبل طلب بلا رمز', () async {
    expect(port, greaterThan(0));
    expect((await _req(port, '/api/ping')).key, 403);
    expect((await _req(port, '/?t=wrong1')).key, 200); // صفحة الاقتران فقط
    expect((await _req(port, '/nope')).key, 403);
    expect((await _req(port, '/api/hello')).key, 403);
    expect(states, isEmpty);
  });

  test('طلب موثّق يسجل اتصال المستقبل', () async {
    final page = await _req(port, '/?t=abc123');
    expect(page.key, 200);
    expect(page.value, contains('الشريف كاست'));

    final hello = await _req(port, '/api/hello?t=abc123', method: 'POST');
    expect(hello.key, 200);
    expect(jsonDecode(hello.value), {'ok': true});
    expect(states, [true]);
  });

  test('مسار غير معروف يعيد 404 والرمز الصحيح', () async {
    expect((await _req(port, '/nope?t=abc123')).key, 404);
  });

  test('الرمز عشوائي بطول 32 خانة', () {
    final a = SignalingServer.generateToken();
    final b = SignalingServer.generateToken();
    expect(a.length, 32);
    expect(a, isNot(b));
  });

  test('صفحة الاقتران تظهر بدون رمز ولا تكشف الرمز', () async {
    final r = await _req(port, '/');
    expect(r.key, 200);
    expect(r.value, contains('رمز الدخول'));
    expect(r.value, isNot(contains('abc123')));
  });

  test('PIN صحيح يعيد الرمز، وخاطئ يُرفض مع عدّاد', () async {
    final bad = await _req(port, '/api/pair?pin=0000', method: 'POST');
    expect(bad.key, 403);
    expect(jsonDecode(bad.value)['remaining'], 4);
    final ok = await _req(port, '/api/pair?pin=4821', method: 'POST');
    expect(ok.key, 200);
    expect(jsonDecode(ok.value)['token'], 'abc123');
  });

  test('بعد 5 محاولات خاطئة يُقفل الاقتران حتى مع PIN صحيح', () async {
    for (var i = 0; i < 5; i++) {
      await _req(port, '/api/pair?pin=1111', method: 'POST');
    }
    expect(server.pairingLocked, isTrue);
    final r = await _req(port, '/api/pair?pin=4821', method: 'POST');
    expect(r.key, 429);
  });

  test('PIN من 4 أرقام', () {
    expect(RegExp(r'^\d{4}$').hasMatch(SignalingServer.generatePin()), isTrue);
  });

  group('لقطة الشاشة /api/snapshot', () {
    late SignalingServer snapServer;
    late int snapPort;
    Uint8List? frame;

    setUp(() async {
      frame = null;
      snapServer = SignalingServer(
        token: 'abc123',
        pin: '4821',
        snapshotProvider: () async => frame,
      );
      snapPort = await snapServer.start(preferredPort: 0);
    });

    tearDown(() => snapServer.stop());

    Future<MapEntry<int, List<int>>> getBytes(String path) async {
      final c = HttpClient();
      try {
        final r = await c.getUrl(Uri.parse('http://127.0.0.1:$snapPort$path'));
        final res = await r.close();
        final b = await res.fold<List<int>>([], (a, e) => a..addAll(e));
        return MapEntry(res.statusCode, b);
      } finally {
        c.close(force: true);
      }
    }

    test('بلا رمز يُرفض', () async {
      expect((await getBytes('/api/snapshot')).key, 403);
    });

    test('بلا إطار يعيد 503', () async {
      expect((await getBytes('/api/snapshot?t=abc123')).key, 503);
    });

    test('مع إطار يعيد البايتات نفسها', () async {
      frame = Uint8List.fromList([0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9]);
      final r = await getBytes('/api/snapshot?t=abc123');
      expect(r.key, 200);
      expect(r.value, frame);
    });
  });
}
