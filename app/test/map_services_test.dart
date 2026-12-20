import 'dart:convert';
import 'dart:async';
import 'dart:io' show Directory, HttpDate;

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/provider_usage.dart';
import 'package:traffic_router/features/mapgl/osm_intersections.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

const origin = GeoPoint(lat: 43.238, lon: 76.944);
const target = GeoPoint(lat: 43.239, lon: 76.945);

class PendingRouteClient extends http.BaseClient {
  final request = Completer<http.BaseRequest>();
  bool closed = false;
  @override
  Future<http.StreamedResponse> send(http.BaseRequest value) {
    request.complete(value);
    return Completer<http.StreamedResponse>().future;
  }

  @override
  void close() => closed = true;
}

Map<String, Object?> routeResponse({String? geometry}) => {
  'status': 'OK',
  'result': [
    {
      'total_distance': 150,
      'total_duration': 30,
      'maneuvers': [
        {
          'outcoming_path': {
            'geometry': [
              {
                'selection':
                    geometry ??
                    'LINESTRING(76.944 43.238 100,76.945 43.239 105)',
              },
            ],
          },
        },
        {'type': 'end'},
      ],
    },
  ],
};
Map<String, Object?> junctionResponse() => {
  'api_version': 1,
  'origin': origin.toJson(),
  'heading_deg': null,
  'radius_m': 250,
  'coverage': 'partial',
  'intersections': [
    {
      'id': 'test',
      'location': target.toJson(),
      'street_names': ['Fixture road'],
      'branches': [
        for (final a in [0, 90, 180, 270])
          {'bearing_deg': a, 'relative_bearing_deg': a},
      ],
      'approach': {
        'distance_m': 150,
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            [76.944, 43.238],
            [76.945, 43.239],
          ],
        },
      },
      'signs': [],
      'signs_status': 'incomplete',
    },
  ],
};

void main() {
  test(
    'invalid or closed route calls neither dispatch nor spend local quota',
    () async {
      var requests = 0;
      final policy = LocalProviderUsagePolicy(maxAttempts: 1);
      final services = HttpMapServices(
        routingKey: 'synthetic-test-key',
        usagePolicy: policy,
        roadStore: RoadPackageStore.inMemory(),
        client: MockClient((_) async {
          requests++;
          return http.Response(jsonEncode(routeResponse()), 200);
        }),
      );
      for (final pair in [
        (const GeoPoint(lat: 100, lon: 76), target),
        (origin, const GeoPoint(lat: double.nan, lon: 76)),
        (origin, origin),
      ]) {
        await expectLater(
          services.route(pair.$1, pair.$2),
          throwsA(
            isA<MapFailure>().having(
              (e) => e.code,
              'code',
              'invalid_route_request',
            ),
          ),
        );
      }
      expect(requests, 0);
      await services.route(origin, target);
      expect(requests, 1);
      services.close();
      final closedPolicy = LocalProviderUsagePolicy(maxAttempts: 1);
      final closed = HttpMapServices(
        routingKey: 'synthetic-test-key',
        usagePolicy: closedPolicy,
      );
      closed.close();
      await expectLater(
        closed.route(origin, target),
        throwsA(isA<MapFailure>()),
      );
      expect(closedPolicy.tryAcquire(ProviderCapability.routing), isTrue);
    },
  );
  test(
    'first scan persists automatically; restart and rescan require no HTTP',
    () async {
      final directory = await Directory.systemTemp.createTemp(
        'automatic-roads-',
      );
      addTearDown(() => directory.delete(recursive: true));
      RoadPackageStore store() => RoadPackageStore(
        directory: () async => directory,
        bundle: () async => null,
      );
      final firstStore = store();
      var requests = 0;
      final first = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: firstStore,
        client: MockClient((r) async {
          requests++;
          expect(r.url.path, '/osm/tools/overpass/api/interpreter');
          return http.Response(jsonEncode(osmFixture()), 200);
        }),
      );
      final found = await first.intersections(origin, null, 250);
      expect(found, hasLength(1));
      expect(firstStore.packages.single.persisted, isTrue);
      expect(requests, 1);
      first.close();
      firstStore.dispose();

      final restartedStore = store();
      final restarted = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: restartedStore,
        now: () => DateTime.utc(2030),
        client: MockClient((_) async {
          requests++;
          throw StateError('Covered scans must not use the network');
        }),
      );
      addTearDown(restarted.close);
      addTearDown(restartedStore.dispose);
      for (final radius in [250.0, 50.0, 200.0]) {
        final result = await restarted.intersections(origin, null, radius);
        if (radius >= 200) expect(result.single.id, found.single.id);
      }
      final PreviewMapServices diagnostics = restarted;
      final preview = await diagnostics.runPreview(origin, null, 250);
      expect(preview.snapStatus, PreviewSnapStatus.snapped);
      expect(preview.junctions.single.id, found.single.id);
      expect(preview.sourceLimitation, 'bounded_osm_coverage_unknown');
      expect(requests, 1);
    },
  );

  test(
    'new-area source timeouts explain that local data remains available',
    () async {
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        client: MockClient((_) async => throw TimeoutException('synthetic')),
      );
      addTearDown(services.close);
      await expectLater(
        services.intersections(origin, null, 250),
        throwsA(
          isA<MapFailure>()
              .having((e) => e.code, 'code', 'roads_timeout')
              .having((e) => e.message, 'message', contains('новой области')),
        ),
      );
    },
  );

  test(
    '2GIS route sends geographic numbers and parses 3D WKT without inventing signs',
    () async {
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        routingKey: 'fixture-key',
        client: MockClient((r) async {
          expect(r.url.host, 'routing.api.2gis.com');
          expect(r.url.path, '/routing/7.0.0/global');
          final body = jsonDecode(r.body);
          expect(body['points'][0], {
            'type': 'stop',
            'lat': 43.238,
            'lon': 76.944,
          });
          expect(body['transport'], 'driving');
          expect(body['route_mode'], 'fastest');
          expect(body['alternative'], 0);
          return http.Response(jsonEncode(routeResponse()), 200);
        }),
      );
      final route = await services.route(origin, target);
      expect(route.geometry.first.toJson(), origin.toJson());
      expect(route.geometry.last.toJson(), target.toJson());
      expect(route.distanceM, 150);
      expect(route.durationS, 30);
      services.close();
    },
  );
  test(
    'broken/discontinuous geometry rejected; public provider errors sanitized',
    () async {
      for (final wkt in [
        'LINESTRING(500 43,76 44)',
        'POLYGON((1 2,3 4))',
        'LINESTRING(NaN 43,76 44)',
      ]) {
        expect(
          () => CarRoute.parse(routeResponse(geometry: wkt)),
          throwsA(isA<MapFailure>()),
        );
      }
      final data = routeResponse();
      final route = (data['result'] as List).first as Map;
      (route['maneuvers'] as List).insert(1, {
        'outcoming_path': {
          'geometry': [
            {'selection': 'LINESTRING(77 44,78 45)'},
          ],
        },
      });
      expect(() => CarRoute.parse(data), throwsA(isA<MapFailure>()));
      for (final (status, code) in [
        (403, 'access'),
        (429, 'quota'),
        (500, 'network'),
      ]) {
        final services = HttpMapServices(
          usagePolicy: LocalProviderUsagePolicy(),
          roadStore: RoadPackageStore.inMemory(),
          routingKey: 'fixture',
          client: MockClient(
            (_) async =>
                http.Response('{"message":"private URL key=secret"}', status),
          ),
        );
        await expectLater(
          services.route(origin, target),
          throwsA(
            isA<MapFailure>()
                .having((e) => e.code, 'code', code)
                .having(
                  (e) => e.message.contains('secret'),
                  'sanitized',
                  false,
                ),
          ),
        );
        services.close();
      }
    },
  );
  test(
    'no route and local five-request budget are explicit without retries',
    () async {
      var calls = 0;
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        routingKey: 'fixture',
        client: MockClient((_) async {
          calls++;
          return http.Response('{"status":"ROUTE_NOT_FOUND"}', 200);
        }),
      );
      for (var i = 0; i < 5; i++) {
        await expectLater(
          services.route(origin, target),
          throwsA(isA<MapFailure>().having((e) => e.code, 'code', 'no_route')),
        );
      }
      await expectLater(
        services.route(origin, target),
        throwsA(isA<MapFailure>().having((e) => e.code, 'code', 'quota')),
      );
      expect(calls, 5);
      services.close();
    },
  );
  test(
    'route enforces response cap and closes active request locally',
    () async {
      final large = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        routingKey: 'fixture',
        client: MockClient(
          (_) async => http.Response('x' * (2 * 1024 * 1024 + 1), 200),
        ),
      );
      await expectLater(
        large.route(origin, target),
        throwsA(
          isA<MapFailure>().having((e) => e.code, 'code', 'invalid_response'),
        ),
      );
      large.close();

      final client = PendingRouteClient();
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        routingKey: 'fixture',
        client: client,
      );
      final pending = services.route(origin, target);
      final request = await client.request.future as http.AbortableRequest;
      services.close();
      await expectLater(pending, throwsA(isA<MapFailure>()));
      await request.abortTrigger;
      expect(client.closed, isFalse);
    },
  );
  test(
    'first area scan uses bounded HTTPS; later scans reuse it without expiry',
    () async {
      var calls = 0;
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        client: MockClient((r) async {
          calls++;
          expect(r.url.host, 'maps.mail.ru');
          expect(r.url.scheme, 'https');
          expect(r.method, 'POST');
          expect(r.url.queryParameters, isEmpty);
          final query = Uri.splitQueryString(r.body)['data']!;
          expect(query, isNot(contains('43.238')));
          expect(query, contains('[maxsize:67108864]'));
          expect(query, contains('way(r.restrictions)'));
          expect(query, contains('node(r.restrictions)'));
          expect(query, contains('^restriction(:.*)?\$'));
          expect(query, contains('(43.23,76.933,43.246,76.955)'));
          return http.Response(jsonEncode(osmFixture()), 200);
        }),
      );
      final items = await services.intersections(origin, null, 250);
      expect(items.length, 1);
      expect(items.single.distanceM, isNotNull);
      expect(items.single.withLaneDetails().laneApproaches, hasLength(4));
      expect(items.single.lanesToJson()['approaches'], hasLength(4));
      expect(await services.intersections(origin, null, 50), isEmpty);
      expect(await services.intersections(origin, null, 200), hasLength(1));
      expect(calls, 1);
      services.close();
    },
  );
  test(
    'overpass partial/error replies are not presented as empty results',
    () async {
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        client: MockClient(
          (_) async => http.Response('{"elements":[],"remark":"timeout"}', 200),
        ),
      );
      await expectLater(
        services.saveRoadArea(origin, 250),
        throwsA(isA<MapFailure>()),
      );
      services.close();
    },
  );
  test(
    'one failed source falls back in the same search and caches the successful result',
    () async {
      final hosts = <String>[];
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        client: MockClient((r) async {
          hosts.add(r.url.host);
          return hosts.length == 1
              ? http.Response('', 503)
              : http.Response(jsonEncode(osmFixture()), 200);
        }),
      );
      addTearDown(services.close);
      await services.saveRoadArea(origin, 250);
      expect(await services.intersections(origin, null, 250), hasLength(1));
      expect(hosts, ['maps.mail.ru', 'overpass.private.coffee']);
      expect(await services.intersections(origin, null, 200), hasLength(1));
      expect(hosts, hasLength(2));
    },
  );

  test(
    'rate limit pauses only that source; healthy mirror remains usable',
    () async {
      var now = DateTime.utc(2026, 10, 15);
      final hosts = <String>[];
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        now: () => now,
        client: MockClient((r) async {
          hosts.add(r.url.host);
          if (r.url.host == 'maps.mail.ru') {
            return http.Response('', 429, headers: {'retry-after': '120'});
          }
          return hosts.length == 2
              ? http.Response('', 503)
              : http.Response(jsonEncode(osmFixture()), 200);
        }),
      );
      addTearDown(services.close);
      await expectLater(
        services.saveRoadArea(origin, 250),
        throwsA(isA<MapFailure>().having((e) => e.code, 'code', 'busy')),
      );
      now = now.add(const Duration(seconds: 5));
      await expectLater(
        services.saveRoadArea(origin, 250),
        throwsA(
          isA<MapFailure>()
              .having((e) => e.code, 'code', 'cooldown')
              .having((e) => e.retryAfterS, 'seconds', 5),
        ),
      );
      expect(hosts, hasLength(2));
      now = now.add(const Duration(seconds: 6));
      await services.saveRoadArea(origin, 250);
      expect(await services.intersections(origin, null, 250), hasLength(1));
      expect(hosts, [
        'maps.mail.ru',
        'overpass.private.coffee',
        'overpass.private.coffee',
      ]);
    },
  );

  test(
    'Retry-After date and seconds are respected without polling cooling sources',
    () async {
      var now = DateTime.utc(2026, 10, 15);
      final deadline = now.add(const Duration(seconds: 90));
      final hosts = <String>[];
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        now: () => now,
        client: MockClient((r) async {
          hosts.add(r.url.host);
          if (now.isAfter(deadline)) {
            return http.Response(jsonEncode(osmFixture()), 200);
          }
          return http.Response(
            '',
            429,
            headers: {
              'retry-after': r.url.host == 'maps.mail.ru'
                  ? '120'
                  : HttpDate.format(deadline),
            },
          );
        }),
      );
      addTearDown(services.close);
      await expectLater(
        services.saveRoadArea(origin, 250),
        throwsA(isA<MapFailure>()),
      );
      now = now.add(const Duration(seconds: 11));
      await expectLater(
        services.saveRoadArea(origin, 250),
        throwsA(
          isA<MapFailure>()
              .having((e) => e.code, 'code', 'cooldown')
              .having((e) => e.retryAfterS, 'seconds', 79),
        ),
      );
      expect(hosts, hasLength(2));
      now = deadline.add(const Duration(seconds: 1));
      await services.saveRoadArea(origin, 250);
      expect(await services.intersections(origin, null, 250), hasLength(1));
      expect(hosts.last, 'overpass.private.coffee');
    },
  );

  test(
    'concurrent searches share one source request; disposal stops failover',
    () async {
      final reply = Completer<http.Response>();
      var calls = 0;
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        client: MockClient((r) async {
          calls++;
          return reply.future;
        }),
      );
      final one = services.intersections(origin, null, 250);
      final two = services.intersections(origin, 90, 200);
      await Future<void>.delayed(Duration.zero);
      reply.complete(http.Response(jsonEncode(osmFixture()), 200));
      await one;
      await two;
      expect(await services.intersections(origin, null, 250), hasLength(1));
      expect(calls, 1);
      services.close();

      final stoppedReply = Completer<http.Response>();
      var stoppedCalls = 0;
      final stopped = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        client: MockClient((r) async {
          stoppedCalls++;
          return stoppedReply.future;
        }),
      );
      final pending = stopped.saveRoadArea(origin, 250);
      final assertion = expectLater(pending, throwsA(isA<MapFailure>()));
      await Future<void>.delayed(Duration.zero);
      stopped.close();
      stoppedReply.complete(http.Response('', 503));
      await assertion;
      expect(stoppedCalls, 1);
    },
  );
  test(
    'malformed Retry-After retains the minimum per-source rate-limit pause',
    () async {
      var now = DateTime.utc(2026, 10, 15);
      final hosts = <String>[];
      final services = HttpMapServices(
        usagePolicy: LocalProviderUsagePolicy(),
        roadStore: RoadPackageStore.inMemory(),
        now: () => now,
        client: MockClient((request) async {
          hosts.add(request.url.host);
          return request.url.host == 'maps.mail.ru'
              ? http.Response('', 429, headers: {'retry-after': 'not a date'})
              : http.Response('', 503);
        }),
      );
      addTearDown(services.close);
      await expectLater(
        services.saveRoadArea(origin, 250),
        throwsA(isA<MapFailure>()),
      );
      now = now.add(const Duration(seconds: 11));
      await expectLater(
        services.saveRoadArea(origin, 250),
        throwsA(isA<MapFailure>()),
      );
      expect(hosts, [
        'maps.mail.ru',
        'overpass.private.coffee',
        'overpass.private.coffee',
      ]);
    },
  );
}

Map<String, Object?> osmFixture() => {
  'elements': [
    for (final (id, lat, lon) in [
      (1, 43.238, 76.944),
      (2, 43.238, 76.945),
      (3, 43.238, 76.946),
      (4, 43.239, 76.945),
      (5, 43.237, 76.945),
    ])
      {'type': 'node', 'id': id, 'lat': lat, 'lon': lon},
    for (final (id, nodes) in [
      (10, [1, 2, 3]),
      (20, [2, 4]),
      (30, [2, 5]),
    ])
      {
        'type': 'way',
        'id': id,
        'nodes': nodes,
        'tags': {'highway': 'residential', 'name': 'Synthetic road'},
      },
  ],
};
