import 'dart:async';
import 'dart:typed_data';

import 'package:http/http.dart' as http;

class BoundedHttpTooLarge implements Exception {
  const BoundedHttpTooLarge();
}

class BoundedHttpResponse {
  const BoundedHttpResponse(this.statusCode, this.bodyBytes);
  final int statusCode;
  final Uint8List bodyBytes;
}




class BoundedHttp {
  BoundedHttp([this._client]);
  final http.Client? _client;
  final Set<void Function()> _active = {};
  bool _closed = false;

  Future<BoundedHttpResponse> send({
    required String method,
    required Uri uri,
    Map<String, String>? headers,
    String? body,
    required int maxBytes,
    required Duration timeout,
    bool Function(int statusCode)? shouldReadBody,
  }) async {
    if (_closed) throw StateError('Transport is closed');
    final client = _client ?? http.Client();
    final abort = Completer<void>();
    final result = Completer<BoundedHttpResponse>();
    StreamSubscription<List<int>>? subscription;
    var stopped = false;

    void stop() {
      if (stopped) return;
      stopped = true;
      if (!abort.isCompleted) abort.complete();
      unawaited(subscription?.cancel());
      if (_client == null) client.close();
    }

    void fail(Object error, [StackTrace? stack]) {
      if (result.isCompleted) return;
      result.completeError(error, stack);
      stop();
    }

    void cancel() => fail(StateError('Transport is closed'));
    _active.add(cancel);
    final timer = Timer(timeout, () => fail(TimeoutException('HTTP deadline')));
    final request = http.AbortableRequest(
      method,
      uri,
      abortTrigger: abort.future,
    );
    if (headers != null) request.headers.addAll(headers);
    if (body != null) request.body = body;

    Future.sync(() => client.send(request)).then((response) {
      if (result.isCompleted) {
        unawaited(response.stream.listen(null).cancel());
        return;
      }
      if (shouldReadBody != null && !shouldReadBody(response.statusCode)) {
        result.complete(BoundedHttpResponse(response.statusCode, Uint8List(0)));
        stop();
        return;
      }
      if (response.contentLength != null &&
          response.contentLength! > maxBytes) {
        fail(const BoundedHttpTooLarge());
        return;
      }
      final bytes = BytesBuilder(copy: false);
      subscription = response.stream.listen(
        (chunk) {
          if (bytes.length + chunk.length > maxBytes) {
            fail(const BoundedHttpTooLarge());
          } else {
            bytes.add(chunk);
          }
        },
        onError: (Object error, StackTrace stack) => fail(error, stack),
        onDone: () {
          if (!result.isCompleted) {
            result.complete(
              BoundedHttpResponse(response.statusCode, bytes.takeBytes()),
            );
          }
        },
        cancelOnError: true,
      );

      if (stopped) unawaited(subscription?.cancel());
    }, onError: (Object error, StackTrace stack) => fail(error, stack));
    try {
      return await result.future;
    } finally {
      timer.cancel();
      _active.remove(cancel);
      stop();
    }
  }

  void close() {
    if (_closed) return;
    _closed = true;
    for (final cancel in _active.toList()) {
      cancel();
    }
  }
}
