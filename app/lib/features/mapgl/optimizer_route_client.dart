import 'dart:async';
import 'dart:convert';
import 'dart:math';

import 'package:http/http.dart' as http;

import 'bounded_http.dart';
import 'map_contract.dart';
import 'route_plan.dart';

class OptimizerRouteException implements Exception {
  const OptimizerRouteException(this.code, {this.statusCode, this.message});
  final String code;
  final int? statusCode;
  final String? message;
}


class OptimizerRouteClient {
  OptimizerRouteClient({
    required Uri baseUri,
    http.Client? client,
    this.timeout = const Duration(seconds: 10),
    this.maxBytes = 1024 * 1024,
  }) : _uri = _routeUri(baseUri),
       _http = BoundedHttp(client);
  final Uri _uri;
  final BoundedHttp _http;
  final Duration timeout;
  final int maxBytes;

  static Uri _routeUri(Uri baseUri) {
    if (!const {'http', 'https'}.contains(baseUri.scheme) ||
        baseUri.host.isEmpty ||
        baseUri.userInfo.isNotEmpty ||
        baseUri.hasQuery ||
        baseUri.hasFragment) {
      throw const OptimizerRouteException('backend_config');
    }
    final prefix = baseUri.path.endsWith('/')
        ? baseUri.path
        : '${baseUri.path}/';
    return baseUri.replace(path: '${prefix}api/v1/routes');
  }

  static String newTripKey() {
    final random = Random.secure();
    final bytes = List.generate(16, (_) => random.nextInt(256));
    bytes[6] = (bytes[6] & 15) | 64;
    bytes[8] = (bytes[8] & 63) | 128;
    final hex = bytes
        .map((byte) => byte.toRadixString(16).padLeft(2, '0'))
        .join();
    return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-${hex.substring(16, 20)}-${hex.substring(20)}';
  }

  Map<String, Object> _points(GeoPoint origin, GeoPoint destination) {
    if (GeoPoint.parse(origin.toJson()) == null ||
        GeoPoint.parse(destination.toJson()) == null ||
        (origin.lat == destination.lat && origin.lon == destination.lon)) {
      throw const OptimizerRouteException('invalid_request');
    }
    return {
      'origin': origin.toJson(),
      'destination': destination.toJson(),
      'strategy': 'static_fastest',
    };
  }

  RoutePlan _parseRoute(Object? data, GeoPoint origin, GeoPoint destination) {
    try {
      return RoutePlan.fromBackendV1(
        data,
        origin: origin,
        destination: destination,
      );
    } on FormatException {
      throw const OptimizerRouteException('invalid_response');
    }
  }

  Future<RoutePlan> route(GeoPoint origin, GeoPoint destination) async {
    final data = await _post(_uri, 200, body: _points(origin, destination));
    return _parseRoute(data, origin, destination);
  }

  Future<RoutePlan> startTrip(String key, RoutePlan preview) async {
    final origin = preview.requestedOrigin;
    final destination = preview.requestedDestination;
    final data = await _post(
      _uri.resolve('trips'),
      201,
      body: _points(origin, destination),
      tripKey: key,
    );
    if (data is! Map || data['id'] != key || data['status'] != 'active') {
      throw const OptimizerRouteException('invalid_response');
    }
    return _parseRoute(data['route'], origin, destination);
  }

  Future<DateTime> finishTrip(String key) async {
    final data = await _post(_uri.resolve('trips/$key/finish'), 200);
    if (data is! Map ||
        data['id'] != key ||
        data['status'] != 'finished' ||
        data['finished_at'] is! String) {
      throw const OptimizerRouteException('invalid_response');
    }
    final timestamp = DateTime.tryParse(data['finished_at'] as String);
    if (timestamp == null || !timestamp.isUtc) {
      throw const OptimizerRouteException('invalid_response');
    }
    return timestamp;
  }

  Future<Object?> _post(
    Uri uri,
    int expectedStatus, {
    Map<String, Object>? body,
    String? tripKey,
  }) async {
    try {
      final response = await _http.send(
        method: 'POST',
        uri: uri,
        headers: {
          if (body != null) 'content-type': 'application/json',
          'accept': 'application/json',
          'Idempotency-Key': ?tripKey,
        },
        body: body == null ? null : jsonEncode(body),
        maxBytes: maxBytes,
        timeout: timeout,
      );
      final Object? decoded = jsonDecode(utf8.decode(response.bodyBytes));
      if (response.statusCode == expectedStatus) return decoded;
      if (decoded is! Map ||
          decoded.length != 2 ||
          decoded['api_version'] is! int ||
          decoded['api_version'] != 1 ||
          decoded['error'] is! Map) {
        throw const FormatException('Invalid error');
      }
      final error = decoded['error'] as Map;
      if (error.length != 2 ||
          error['code'] is! String ||
          (error['code'] as String).isEmpty ||
          error['message'] is! String) {
        throw const FormatException('Invalid error');
      }
      final code = error['code'] as String;
      const statuses = {
        'invalid_request': 422,
        'point_not_on_network': 422,
        'no_route': 404,
        'graph_unavailable': 503,
        'trip_not_found': 404,
        'storage_unavailable': 503,
      };
      if (statuses[code] != response.statusCode) {
        throw const FormatException('Unexpected error');
      }
      throw OptimizerRouteException(
        code,
        statusCode: response.statusCode,
        message: error['message'] as String,
      );
    } on OptimizerRouteException {
      rethrow;
    } on TimeoutException {
      throw const OptimizerRouteException('timeout');
    } on BoundedHttpTooLarge {
      throw const OptimizerRouteException('invalid_response');
    } on FormatException {
      throw const OptimizerRouteException('invalid_response');
    } on Exception {
      throw const OptimizerRouteException('network');
    }
  }

  void close() => _http.close();
}
