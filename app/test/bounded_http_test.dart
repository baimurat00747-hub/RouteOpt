import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:traffic_router/features/mapgl/bounded_http.dart';

class ControlledClient extends http.BaseClient {
  final requests = <http.BaseRequest>[];
  final replies = <Completer<http.StreamedResponse>>[];
  bool closed = false;

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) {
    requests.add(request);
    final reply = Completer<http.StreamedResponse>();
    replies.add(reply);
    return reply.future;
  }

  @override
  void close() => closed = true;
}

void main() {
  test('rejects declared length before reading and aborts request', () async {
    final client = ControlledClient();
    final transport = BoundedHttp(client);
    final pending = transport.send(
      method: 'GET',
      uri: Uri.https('example.test'),
      maxBytes: 3,
      timeout: const Duration(seconds: 1),
    );
    await Future<void>.delayed(Duration.zero);
    final abort =
        (client.requests.single as http.AbortableRequest).abortTrigger!;
    client.replies.single.complete(
      http.StreamedResponse(const Stream.empty(), 200, contentLength: 4),
    );
    await expectLater(pending, throwsA(isA<BoundedHttpTooLarge>()));
    await abort;
    expect(client.closed, isFalse);
    transport.close();
    expect(client.closed, isFalse);
  });

  test('stops a chunked response at the actual byte limit', () async {
    final client = ControlledClient();
    final transport = BoundedHttp(client);
    var cancelled = false;
    final stream = StreamController<List<int>>(
      onCancel: () {
        cancelled = true;
      },
    );
    final pending = transport.send(
      method: 'GET',
      uri: Uri.https('example.test'),
      maxBytes: 3,
      timeout: const Duration(seconds: 1),
    );
    await Future<void>.delayed(Duration.zero);
    client.replies.single.complete(http.StreamedResponse(stream.stream, 200));
    await Future<void>.delayed(Duration.zero);
    stream.add([1, 2]);
    stream.add([3, 4]);
    await expectLater(pending, throwsA(isA<BoundedHttpTooLarge>()));
    expect(cancelled, isTrue);
    transport.close();
  });

  test('header and body stalls abort at the total deadline', () async {
    for (final stallBody in [false, true]) {
      final client = ControlledClient();
      final transport = BoundedHttp(client);
      var cancelled = false;
      final stream = StreamController<List<int>>(
        onCancel: () {
          cancelled = true;
        },
      );
      final pending = transport.send(
        method: 'GET',
        uri: Uri.https('example.test'),
        maxBytes: 3,
        timeout: const Duration(milliseconds: 40),
      );
      await Future<void>.delayed(Duration.zero);
      final abort =
          (client.requests.single as http.AbortableRequest).abortTrigger!;
      if (stallBody) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        client.replies.single.complete(
          http.StreamedResponse(stream.stream, 200),
        );
      }
      await expectLater(pending, throwsA(isA<TimeoutException>()));
      await abort;
      if (stallBody) expect(cancelled, isTrue);
      expect(client.closed, isFalse);
      transport.close();
    }
  });

  test(
    'closing aborts active requests but leaves injected client open',
    () async {
      final client = ControlledClient();
      final transport = BoundedHttp(client);
      final pending = transport.send(
        method: 'GET',
        uri: Uri.https('example.test'),
        maxBytes: 3,
        timeout: const Duration(seconds: 1),
      );
      await Future<void>.delayed(Duration.zero);
      final abort =
          (client.requests.single as http.AbortableRequest).abortTrigger!;
      transport.close();
      await expectLater(pending, throwsA(isA<StateError>()));
      await abort;
      expect(client.closed, isFalse);
    },
  );
}
