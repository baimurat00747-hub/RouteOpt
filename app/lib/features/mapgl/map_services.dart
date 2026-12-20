import 'dart:async';
import 'dart:convert';
import 'dart:io' show HttpDate;
import 'dart:math' as math;

import 'package:http/http.dart' as http;
import 'package:flutter/foundation.dart';

import '../../core/config/env.dart';
import 'bounded_http.dart';
import 'map_contract.dart';
import 'junction.dart';
import 'osm_intersections.dart';
import 'provider_usage.dart';
import 'road_package_store.dart';
export 'junction.dart';

RoadPackage _buildAcquiredRoadPackage(
  (List<int>, RoadBounds, DateTime, String) request,
) => buildDownloadedRoadPackage(
  (request.$1, request.$2, request.$3),
  sourceId: 'osm_overpass',
  endpointId: request.$4,
  acquisitionProfile: 'bounded_roads_restrictions_v2',
  normalizerVersion: 'mobile_preview_v2',
);

class MapFailure implements Exception {
  const MapFailure(this.code, {this.retryAfterS});
  final String code;
  final int? retryAfterS;
  String get message => switch (code) {
    'search_key' => 'Не настроен ключ поиска 2GIS. Выберите точку на карте.',
    'search_access' => 'Нет доступа к поиску 2GIS. Выберите точку на карте.',
    'pilot_search_query' => 'Введите от 2 до 100 символов для поиска.',
    'pilot_search_unavailable' => 'Локальный поиск RouteOpt не настроен.',
    'search_query' => 'Введите адрес или название места.',
    'offline' =>
      'Нет подключения к сети: онлайн-каталог 2GIS недоступен. Сохранённые места доступны на устройстве.',
    'key' => 'Не настроен ключ 2GIS Routing.',
    'access' => 'Нет доступа к 2GIS Routing. Проверьте права ключа.',
    'quota' => 'Лимит запросов 2GIS исчерпан. Попробуйте позже.',
    'no_route' => 'Автомобильный маршрут не найден.',
    'busy' =>
      'Источники дорожных данных временно недоступны. Повторите поиск позже.',
    'cooldown' => 'Повторный поиск доступен через ${retryAfterS ?? 10} сек.',
    'invalid_request' => 'Выберите радиус от 50 до 1000 м с шагом 25 м.',
    'invalid_route_request' =>
      'Выберите две разные точки маршрута с корректными координатами.',
    'backend_config' => 'Проверьте адрес сервера RouteOpt в настройках сборки.',
    'backend_network' =>
      'Нет связи с сервером RouteOpt. Проверьте адрес и подключение.',
    'graph_unavailable' =>
      'Дорожный граф RouteOpt не загружен. Проверьте настройки сервера.',
    'area_missing' =>
      'Область не удалось сохранить. Повторите сканирование с интернетом.',
    'storage_full' =>
      'Память перекрёстков заполнена. Откройте Профиль → Настройки → Данные на устройстве.',
    'roads_source_rollback' =>
      'Источник вернул более старые данные. Сохранённая область не изменена.',
    'roads_source_not_comparable' =>
      'Данные источника нельзя сравнить с сохранённой областью. Управление данными доступно в настройках.',
    'storage' =>
      'Не удалось сохранить область. Проверьте свободное место на устройстве.',
    'point_not_on_network' => 'Точка вне доступного дорожного участка.',
    'heading_not_on_network' =>
      'Курс не совпадает с дорогой. Уточните направление.',
    'invalid_response' => 'Сервис вернул неподдерживаемые данные.',
    'timeout' => 'Сервис не ответил вовремя. Повторите запрос.',
    'roads_timeout' =>
      'Не удалось загрузить дороги новой области: сервер OSM не ответил вовремя. Уже загруженные данные доступны без сети. Повторите поиск позже.',
    _ => 'Нет связи с сервисом. Проверьте подключение.',
  };
}

double number(Object? value) {
  if (value is! num || !value.isFinite) {
    throw const MapFailure('invalid_response');
  }
  return value.toDouble();
}

GeoPoint geo(Object? value) =>
    GeoPoint.parse(value) ?? (throw const MapFailure('invalid_response'));

List<GeoPoint> line(Object? value) {
  if (value is! Map ||
      value['type'] != 'LineString' ||
      value['coordinates'] is! List) {
    throw const MapFailure('invalid_response');
  }
  final coordinates = value['coordinates'] as List;
  if (coordinates.length < 2 || coordinates.length > 4096) {
    throw const MapFailure('invalid_response');
  }
  return coordinates.map((p) {
    if (p is! List || p.length != 2) throw const MapFailure('invalid_response');
    return geo({'lat': p[1], 'lon': p[0]});
  }).toList();
}

class CarRoute {
  const CarRoute(this.geometry, this.distanceM, this.durationS);
  final List<GeoPoint> geometry;
  final double distanceM;
  final double durationS;
  factory CarRoute.parse(Object? value) {
    if (value is! Map ||
        value['status'] != 'OK' ||
        value['result'] is! List ||
        (value['result'] as List).isEmpty) {
      throw const MapFailure('invalid_response');
    }
    final route = value['result'][0];
    if (route is! Map || route['maneuvers'] is! List) {
      throw const MapFailure('invalid_response');
    }
    final distance = number(route['total_distance']);
    final duration = number(route['total_duration']);
    if (distance < 0 || duration < 0) {
      throw const MapFailure('invalid_response');
    }
    final points = <GeoPoint>[];
    for (final maneuver in route['maneuvers']) {
      if (maneuver is! Map) throw const MapFailure('invalid_response');
      final path = maneuver['outcoming_path'];
      if (path == null) continue;
      if (path is! Map || path['geometry'] is! List) {
        throw const MapFailure('invalid_response');
      }
      for (final segment in path['geometry']) {
        final wkt = segment is Map ? segment['selection'] : null;
        if (wkt is! String || wkt.length > 512 * 1024) {
          throw const MapFailure('invalid_response');
        }
        final match = RegExp(
          r'^LINESTRING\s*(?:Z\s*)?\((.+)\)$',
          caseSensitive: false,
        ).firstMatch(wkt.trim());
        if (match == null) throw const MapFailure('invalid_response');
        for (final (index, pair) in match.group(1)!.split(',').indexed) {
          final parts = pair.trim().split(RegExp(r'\s+'));
          if (parts.length < 2 || parts.length > 3) {
            throw const MapFailure('invalid_response');
          }
          final point = geo({
            'lon': double.tryParse(parts[0]),
            'lat': double.tryParse(parts[1]),
          });
          if (points.isNotEmpty && points.last.distanceTo(point) < .01) {
            continue;
          }

          if (index == 0 &&
              points.isNotEmpty &&
              points.last.distanceTo(point) > 5) {
            throw const MapFailure('invalid_response');
          }
          points.add(point);
          if (points.length > 4096) throw const MapFailure('invalid_response');
        }
      }
    }
    if (points.length < 2) throw const MapFailure('invalid_response');
    return CarRoute(points, distance, duration);
  }
}

abstract class MapServices {
  Future<CarRoute> route(GeoPoint origin, GeoPoint destination);
  Future<List<Junction>> intersections(
    GeoPoint origin,
    double? heading,
    double radiusM,
  );
  void close();
}


abstract class PreviewMapServices {
  Future<PreviewResult> runPreview(
    GeoPoint origin,
    double? heading,
    double radiusM,
  );
}

class HttpMapServices implements MapServices, PreviewMapServices {
  HttpMapServices({
    http.Client? client,
    String? routingKey,
    DateTime Function()? now,
    RoadPackageStore? roadStore,
    ProviderUsagePolicy? usagePolicy,
  }) : _client = client ?? http.Client(),
       _routeTransport = BoundedHttp(client),
       _ownsClient = client == null,
       _now = now ?? DateTime.now,
       _usagePolicy = usagePolicy ?? defaultProviderUsagePolicy,
       _key = routingKey ?? Env.routingApiKey,
       roadStore = roadStore ?? RoadPackageStore(),
       _ownsRoadStore = roadStore == null;
  final RoadPackageStore roadStore;
  final bool _ownsRoadStore;
  final http.Client _client;
  final BoundedHttp _routeTransport;
  final String _key;
  final DateTime Function() _now;
  final ProviderUsagePolicy _usagePolicy;
  final bool _ownsClient;
  http.Client? _activeRoadClient;
  bool _closed = false;


  static const _roadHosts = ['maps.mail.ru', 'overpass.private.coffee'];
  int _roadHost = 0;
  final Map<String, DateTime> _sourceRetryAfter = {};
  Future<void>? _loadingRoads;
  DateTime? _lastRoadRequest;
  Future<Object?> _post(Uri uri, Map<String, Object?> body) async {
    try {
      final response = await _routeTransport.send(
        method: 'POST',
        uri: uri,
        headers: {'Content-Type': 'application/json'},
        body: jsonEncode(body),
        maxBytes: 2 * 1024 * 1024,
        timeout: const Duration(seconds: 15),
        shouldReadBody: (status) =>
            status != 401 && status != 403 && status != 429,
      );
      if (response.statusCode == 401 || response.statusCode == 403) {
        throw const MapFailure('access');
      }
      if (response.statusCode == 429) throw const MapFailure('quota');
      final data = jsonDecode(utf8.decode(response.bodyBytes));
      if (response.statusCode != 200) {
        final code = data is Map && data['error'] is Map
            ? data['error']['code']
            : null;
        throw MapFailure(
          const {
                'inspection_unavailable',
                'point_not_on_network',
                'heading_not_on_network',
              }.contains(code)
              ? code as String
              : 'network',
        );
      }
      return data;
    } on MapFailure {
      rethrow;
    } on TimeoutException {
      throw const MapFailure('timeout');
    } on BoundedHttpTooLarge {
      throw const MapFailure('invalid_response');
    } on FormatException {
      throw const MapFailure('invalid_response');
    } catch (_) {
      throw const MapFailure('network');
    }
  }

  @override
  Future<CarRoute> route(GeoPoint origin, GeoPoint destination) async {
    if (_closed) throw const MapFailure('network');
    if (GeoPoint.parse(origin.toJson()) == null ||
        GeoPoint.parse(destination.toJson()) == null ||
        (origin.lat == destination.lat && origin.lon == destination.lon)) {
      throw const MapFailure('invalid_route_request');
    }
    if (_key.isEmpty) throw const MapFailure('key');
    if (!_usagePolicy.tryAcquire(ProviderCapability.routing)) {
      throw const MapFailure('quota');
    }
    final data = await _post(
      Uri.https('routing.api.2gis.com', '/routing/7.0.0/global', {'key': _key}),
      {
        'points': [
          for (final p in [origin, destination])
            {'type': 'stop', ...p.toJson()},
        ],
        'transport': 'driving',
        'route_mode': 'fastest',
        'traffic_mode': 'jam',
        'output': 'detailed',
        'alternative': 0,
        'locale': 'ru',
      },
    );
    if (data is Map &&
        const {
          'ROUTE_NOT_FOUND',
          'ROUTE_DOES_NOT_EXISTS',
          'ATTRACT_FAIL',
          'POINT_EXCLUDED',
        }.contains(data['status'])) {
      throw const MapFailure('no_route');
    }
    return CarRoute.parse(data);
  }

  @override
  Future<List<Junction>> intersections(
    GeoPoint origin,
    double? heading,
    double radiusM,
  ) async => (await runPreview(origin, heading, radiusM)).junctions;

  @override
  Future<PreviewResult> runPreview(
    GeoPoint origin,
    double? heading,
    double radiusM,
  ) async {
    if (GeoPoint.parse(origin.toJson()) == null ||
        origin.lat.abs() > 85 ||
        (heading != null &&
            (!heading.isFinite || heading < 0 || heading >= 360)) ||
        radiusM < 50 ||
        radiusM > 1000 ||
        radiusM % 25 != 0) {
      throw const MapFailure('invalid_request');
    }
    try {
      await roadStore.load();
      if (_closed) throw const MapFailure('network');
      var package = roadStore.covering(origin, radiusM);
      if (package == null) {


        await saveRoadArea(origin, radiusM);
        package = roadStore.covering(origin, radiusM);
      }
      if (package == null) throw const MapFailure('area_missing');
      return await compute(findOsmJunctionPreview, (
        package.index,
        origin,
        heading,
        radiusM,
      ));
    } on MapFailure {
      rethrow;
    } on TimeoutException {
      throw const MapFailure('timeout');
    } on FormatException {
      throw const MapFailure('invalid_response');
    } catch (_) {
      throw const MapFailure('network');
    }
  }


  Future<void> saveRoadArea(GeoPoint origin, double radiusM) async {
    if (GeoPoint.parse(origin.toJson()) == null ||
        origin.lat.abs() > 85 ||
        !radiusM.isFinite ||
        radiusM < 50 ||
        radiusM > 1000 ||
        radiusM % 25 != 0) {
      throw const MapFailure('invalid_request');
    }
    await roadStore.load();
    if (_closed) throw const MapFailure('network');
    if (_loadingRoads != null) {
      await _loadingRoads;
      if (roadStore.covering(origin, radiusM) != null) return;
    }
    if (_lastRoadRequest != null &&
        _now().difference(_lastRoadRequest!) < const Duration(seconds: 10)) {
      throw MapFailure(
        'cooldown',
        retryAfterS:
            ((10000 - _now().difference(_lastRoadRequest!).inMilliseconds) /
                    1000)
                .ceil(),
      );
    }
    _lastRoadRequest = _now();
    final loading = _fetchRoads(origin, radiusM);
    _loadingRoads = loading;
    try {
      await loading;
    } finally {
      if (identical(_loadingRoads, loading)) _loadingRoads = null;
    }
  }

  Future<void> _fetchRoads(GeoPoint origin, double radiusM) async {

    final padding = (radiusM + 600) / 111195;
    final lonPadding = padding / math.cos(origin.lat * math.pi / 180);


    double down(double n) => (n * 1000).floor() / 1000;
    double up(double n) => (n * 1000).ceil() / 1000;
    final bounds = (
      down(origin.lat - padding),
      down(origin.lon - lonPadding),
      up(origin.lat + padding),
      up(origin.lon + lonPadding),
    );
    final bbox = [bounds.$1, bounds.$2, bounds.$3, bounds.$4].join(',');

    final query =
        '[out:json][timeout:15][maxsize:67108864];way["highway"~"^(motorway|trunk|primary|secondary|tertiary)(_link)?\$|^(unclassified|residential|living_street|road)\$"]($bbox)->.roads;rel(bw.roads)["type"~"^restriction(:.*)?\$"]->.restrictions;(.roads;.restrictions;way(r.restrictions);)->.allways;(.allways;.restrictions;node(w.allways);node(r.restrictions););out body;';
    final hosts = [
      for (var i = 0; i < _roadHosts.length; i++)
        _roadHosts[(_roadHost + i) % _roadHosts.length],
    ];
    MapFailure? failure;
    var attempted = false;
    for (final host in hosts) {
      if (_closed) throw const MapFailure('network');
      final retryAfter = _sourceRetryAfter[host];
      if (retryAfter != null && _now().isBefore(retryAfter)) continue;
      _sourceRetryAfter.remove(host);
      attempted = true;
      try {
        final bytes = await _downloadRoads(host, query);
        final package = await compute(_buildAcquiredRoadPackage, (
          bytes,
          RoadBounds(bounds.$1, bounds.$2, bounds.$3, bounds.$4),
          _now(),
          host == 'maps.mail.ru' ? 'maps_mail_ru' : 'overpass_private_coffee',
        ));
        if (_closed) throw const MapFailure('network');
        try {
          await roadStore.install(package);
        } on RoadSourceRollback {
          throw const MapFailure('roads_source_rollback');
        } on RoadSourceNotComparable {
          throw const MapFailure('roads_source_not_comparable');
        } on RoadStorageFull {
          throw const MapFailure('storage_full');
        } catch (_) {
          throw const MapFailure('storage');
        }
        _sourceRetryAfter.remove(host);
        _roadHost = _roadHosts.indexOf(host);
        return;
      } on TimeoutException {
        failure = const MapFailure('roads_timeout');
      } on MapFailure catch (e) {
        if (const {
          'storage',
          'storage_full',
          'roads_source_rollback',
          'roads_source_not_comparable',
        }.contains(e.code)) {
          rethrow;
        }
        failure = e;
      } on FormatException {
        failure = const MapFailure('invalid_response');
      } catch (_) {
        failure = const MapFailure('network');
      }

      _sourceRetryAfter.putIfAbsent(
        host,
        () => _now().add(const Duration(seconds: 10)),
      );
    }
    if (!attempted) {
      final earliest = _sourceRetryAfter.values.reduce(
        (a, b) => a.isBefore(b) ? a : b,
      );
      throw MapFailure(
        'cooldown',
        retryAfterS: (earliest.difference(_now()).inMilliseconds / 1000).ceil(),
      );
    }
    throw failure ?? const MapFailure('busy');
  }

  Future<List<int>> _downloadRoads(String host, String query) async {

    final client = _ownsClient ? http.Client() : _client;
    if (_ownsClient) _activeRoadClient = client;
    Future<List<int>> download() async {
      final path = host == 'maps.mail.ru'
          ? '/osm/tools/overpass/api/interpreter'
          : '/api/interpreter';
      final request = http.Request('POST', Uri.https(host, path))
        ..headers.addAll({
          'Accept': 'application/json',
          'User-Agent': 'RouteOpt/0.1',
        })
        ..bodyFields = {'data': query};
      final response = await client.send(request);
      if (response.statusCode != 200) {
        await response.stream.listen((_) {}).cancel();
        if (const {406, 429}.contains(response.statusCode)) {
          final minimum = _now().add(const Duration(seconds: 30));
          final raw = response.headers['retry-after'] ?? '';
          final seconds = int.tryParse(raw);
          DateTime? requested;
          if (seconds != null && seconds >= 0 && seconds < 2147483647) {
            requested = _now().add(Duration(seconds: seconds));
          } else {
            try {
              requested = HttpDate.parse(raw);
            } catch (_) {

            }
          }
          _sourceRetryAfter[host] =
              requested != null && requested.isAfter(minimum)
              ? requested
              : minimum;
        } else {
          _sourceRetryAfter[host] = _now().add(const Duration(seconds: 10));
        }
        throw MapFailure(
          const {406, 429, 500, 502, 503, 504}.contains(response.statusCode)
              ? 'busy'
              : 'network',
        );
      }
      final bytes = <int>[];
      await for (final chunk in response.stream) {
        bytes.addAll(chunk);
        if (bytes.length > 16 * 1024 * 1024) {
          throw const MapFailure('invalid_response');
        }
      }
      return bytes;
    }

    try {
      return await download().timeout(const Duration(seconds: 20));
    } finally {
      if (_ownsClient) client.close();
      if (identical(_activeRoadClient, client)) _activeRoadClient = null;
    }
  }

  @override
  void close() {
    _closed = true;
    _routeTransport.close();
    if (_ownsClient) {
      _activeRoadClient?.close();
      _client.close();
    }
    if (_ownsRoadStore) roadStore.dispose();
  }
}
