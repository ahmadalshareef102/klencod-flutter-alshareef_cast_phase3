import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:alshareef_cast/core/capture/capture_frame.dart';
import 'package:alshareef_cast/core/models/cast_state.dart';
import 'package:alshareef_cast/core/signaling/signaling_server.dart';
import 'package:flutter_test/flutter_test.dart';

CaptureFrame _frame(int seq) => CaptureFrame(
      jpeg: Uint8List.fromList(utf8.encode('FAKEJPEG-$seq')),
      width: 720,
      height: 1280,
      sequence: seq,
      capturedAtMs: DateTime.now().millisecondsSinceEpoch,
    );

void main() {
  test('جودة الالتقاط: التلقائي 720 والباقي كما هو مكتوب', () {
    expect(QualityPreset.auto.captureShortSide, 720);
    expect(QualityPreset.p480.captureShortSide, 480);
    expect(QualityPreset.p720.captureShortSide, 720);
    expect(QualityPreset.p1080.captureShortSide, 1080);
  });

  group('نقاط إطارات الشاشة في الخادم', () {
    late SignalingServer server;
    late int port;

    setUp(() async {
      server = SignalingServer(token: 'abc123', pin: '4821');
      port = await server.start(preferredPort: 0);
    });

    tearDown(() => server.stop());

    Future<HttpClientResponse> get(String path) async {
      final c = HttpClient();
      final r = await c.getUrl(Uri.parse('http://127.0.0.1:$port$path'));
      return r.close();
    }

    test('بلا رمز تُرفض الإطارات، وبلا إطار بعد يعيد 503', () async {
      expect((await get('/api/frame.jpg')).statusCode, 403);
      expect((await get('/api/stream')).statusCode, 403);
      expect((await get('/api/frame.jpg?t=abc123')).statusCode, 503);
    });

    test('إطار مفرد وحالة الالتقاط بعد وصول إطار', () async {
      server.addFrame(_frame(1));

      final res = await get('/api/frame.jpg?t=abc123');
      expect(res.statusCode, 200);
      expect(res.headers.contentType?.mimeType, 'image/jpeg');
      final body = await res.transform(utf8.decoder).join();
      expect(body, 'FAKEJPEG-1');

      final statusRes = await get('/api/capture-status?t=abc123');
      final status = jsonDecode(await statusRes.transform(utf8.decoder).join())
          as Map<String, dynamic>;
      expect(status['capturing'], isTrue);
      expect(status['width'], 720);
      expect(status['sequence'], 1);
    });

    test('بث MJPEG يرسل الإطارات بحدود multipart', () async {
      server.addFrame(_frame(1));
      final res = await get('/api/stream?t=abc123');
      expect(res.statusCode, 200);
      expect(
        res.headers.value('content-type'),
        contains('multipart/x-mixed-replace'),
      );

      final received = StringBuffer();
      final done = Completer<void>();
      final sub = res.transform(utf8.decoder).listen((chunk) {
        received.write(chunk);
        if (received.toString().contains('FAKEJPEG-2') && !done.isCompleted) {
          done.complete();
        }
      });
      server.addFrame(_frame(2));
      await done.future.timeout(const Duration(seconds: 5));
      await sub.cancel();

      final text = received.toString();
      expect(text, contains('--alshareef-frame'));
      expect(text, contains('Content-Type: image/jpeg'));
      expect(text, contains('FAKEJPEG-1'));
    });
  });
}
