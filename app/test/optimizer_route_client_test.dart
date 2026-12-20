import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/optimizer_route_client.dart';
import 'package:traffic_router/features/mapgl/route_plan.dart';

import 'map_screen_test.dart' as screen;

const origin = GeoPoint(lat: 43, lon: 76);
const destination = GeoPoint(lat: 43.1, lon: 76.1);
Map<String, Object> fixture() => {
  'api_version': 1,
  'provider': 'local_graph',
  'strategy': 'static_fastest',
  'graph_version': 'synthetic-v1',
  'graph_source': 'fixture',
  'graph_source_timestamp': '2026-01-01T06:00:00+06:00',
  'graph_attribution': 'Synthetic fixture',
  'generated_at': '2026-01-01T01:00:00Z',
  'geometry': {
    'type': 'LineString',
    'coordinates': [
      [76, 43],
      [76.1, 43.1],
    ],
  },
  'distance_m': 100,
  'duration_s': 12,
  'duration_basis': 'static_profile',
  'edge_ids': ['edge-1'],
  'snapped_origin': {
    'location': {'lat': 43, 'lon': 76},
    'distance_m': 2,
  },
  'snapped_destination': {
    'location': {'lat': 43.1, 'lon': 76.1},
    'distance_m': 3,
  },
  'traffic_status': 'not_connected',
  'forecast_status': 'not_requested',
  'warnings': ['Static estimate'],
};
void main() {
  test('backend WGS84, provenance, units, UTC and immutable lists', () {
    final plan = RoutePlan.fromBackendV1(
      fixture(),
      origin: origin,
      destination: destination,
    );
    expect(plan.source, RoutePlanSource.localGraph);
    expect(plan.durationBasis, RouteDurationBasis.staticProfile);
    expect(plan.geometry.first.lat, 43);
    expect(plan.geometry.first.lon, 76);
    expect(plan.distanceM, 100);
    expect(plan.durationS, 12);
    expect(plan.graph!.sourceTimestamp, DateTime.utc(2026));
    expect(plan.graph!.attribution, 'Synthetic fixture');
    expect(plan.edgeIds, ['edge-1']);
    expect(plan.snappedOrigin!.distanceM, 2);
    expect(() => plan.edgeIds.add('x'), throwsUnsupportedError);
  });
  test('provider is an estimate and copies geometry', () {
    final geometry = [origin, destination];
    final plan = RoutePlan.fromProvider(
      CarRoute(geometry, 2, 3),
      origin: origin,
      destination: destination,
      receivedAt: DateTime.utc(2026),
    );
    geometry.clear();
    expect(plan.geometry.length, 2);
    expect(plan.durationBasis, RouteDurationBasis.providerEstimate);
    expect(plan.graph, isNull);
    expect(plan.snappedOrigin, isNull);
  });
  test('rejects incompatible or malformed v1', () {
    for (final update in <Map<String, Object>>[
      {'api_version': 2},
      {'generated_at': '2026-01-01T00:00:00'},
      {
        'geometry': {
          'type': 'LineString',
          'coordinates': [
            [200, 43],
            [76, 43],
          ],
        },
      },
      {'duration_s': -1},
      {'extra': true},
      {'duration_basis': 'live'},
    ]) {
      expect(
        () => RoutePlan.fromBackendV1(
          fixture()..addAll(update),
          origin: origin,
          destination: destination,
        ),
        throwsFormatException,
      );
    }
  });
  test('posts v1 and propagates typed graph unavailable', () async {
    final client = OptimizerRouteClient(
      baseUri: Uri.parse('https://example.test/proxy'),
      client: MockClient((request) async {
        expect(request.url.path, '/proxy/api/v1/routes');
        expect(jsonDecode(request.body)['origin'], {'lat': 43, 'lon': 76});
        return http.Response(
          jsonEncode({
            'api_version': 1,
            'error': {'code': 'graph_unavailable', 'message': 'No graph'},
          }),
          503,
        );
      }),
    );
    await expectLater(
      client.route(origin, destination),
      throwsA(
        isA<OptimizerRouteException>().having(
          (e) => e.code,
          'code',
          'graph_unavailable',
        ),
      ),
    );
    client.close();
  });
  test('rejects incompatible server response and bounds payload', () async {
    final client = OptimizerRouteClient(
      baseUri: Uri.parse('https://example.test/'),
      maxBytes: 20,
      client: MockClient(
        (_) async => http.Response(jsonEncode(fixture()), 200),
      ),
    );
    await expectLater(
      client.route(origin, destination),
      throwsA(
        isA<OptimizerRouteException>().having(
          (e) => e.code,
          'code',
          'invalid_response',
        ),
      ),
    );
    client.close();
  });

  testWidgets('map renders geometry and estimates returned by RouteOpt', (
    tester,
  ) async {
    const bend = GeoPoint(lat: 43.2385, lon: 76.944);
    final optimizer = OptimizerRouteClient(
      baseUri: Uri.parse('https://example.test'),
      client: MockClient((request) async {
        expect(request.method, 'POST');
        expect(request.url.path, '/api/v1/routes');
        expect(jsonDecode(request.body), {
          'origin': screen.start.toJson(),
          'destination': screen.target.toJson(),
          'strategy': 'static_fastest',
        });
        return http.Response(
          jsonEncode({
            ...fixture(),
            'graph_source': 'osm',
            'graph_attribution': '© OpenStreetMap contributors',
            'geometry': {
              'type': 'LineString',
              'coordinates': [
                for (final point in [screen.start, bend, screen.target])
                  [point.lon, point.lat],
              ],
            },
            'distance_m': 1200,
            'duration_s': 180,
          }),
          200,
          headers: {'content-type': 'application/json; charset=utf-8'},
        );
      }),
    );
    addTearDown(optimizer.close);
    final harness = await screen.launch(
      tester,
      optimizerRouteClient: optimizer,
    );
    await harness.routeTo(tester, screen.target);
    await tester.pumpAndSettle();

    expect(harness.map!.geometry.map((point) => point.toJson()), [
      screen.start.toJson(),
      bend.toJson(),
      screen.target.toJson(),
    ]);
    expect(find.textContaining('3 мин'), findsOneWidget);
    expect(find.textContaining('1.2 км · расчёт RouteOpt'), findsOneWidget);
    expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
    expect(harness.services.routes, isEmpty);
  });

  testWidgets('unavailable local graph stays a retryable map error', (
    tester,
  ) async {
    final optimizer = OptimizerRouteClient(
      baseUri: Uri.parse('https://example.test'),
      client: MockClient(
        (_) async => http.Response(
          jsonEncode({
            'api_version': 1,
            'error': {'code': 'graph_unavailable', 'message': 'No graph'},
          }),
          503,
        ),
      ),
    );
    addTearDown(optimizer.close);
    final harness = await screen.launch(
      tester,
      optimizerRouteClient: optimizer,
    );
    await harness.routeTo(tester, screen.target);
    await tester.pumpAndSettle();

    expect(
      find.textContaining('Дорожный граф RouteOpt не загружен'),
      findsOneWidget,
    );
    expect(harness.map!.geometry, isEmpty);
    expect(harness.services.routes, isEmpty);
  });
  testWidgets(
    'server trip retries start with the same key and saves history once',
    (tester) async {
      String? key;
      var starts = 0;
      var finishes = 0;
      http.Response reply(Object data, int status) => http.Response(
        jsonEncode(data),
        status,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
      final optimizer = OptimizerRouteClient(
        baseUri: Uri.parse('http://routeopt.test'),
        client: MockClient((request) async {
          final route = fixture();
          if (request.url.path == '/api/v1/routes') return reply(route, 200);
          if (request.url.path == '/api/v1/trips') {
            final attempt = request.headers['idempotency-key'];
            expect(attempt, isNotNull);
            key ??= attempt;
            expect(attempt, key);
            if (++starts == 1) {
              return reply({
                'api_version': 1,
                'error': {
                  'code': 'storage_unavailable',
                  'message': 'temporary error',
                },
              }, 503);
            }
            return reply({'id': key, 'status': 'active', 'route': route}, 201);
          }
          expect(request.url.path, '/api/v1/trips/$key/finish');
          finishes++;
          return reply({
            'id': key,
            'status': 'finished',
            'finished_at': '2026-12-10T08:00:00Z',
          }, 200);
        }),
      );
      addTearDown(optimizer.close);
      final harness = await screen.launch(
        tester,
        optimizerRouteClient: optimizer,
      );
      await harness.routeTo(tester, screen.target);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Поехать'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Хранилище поездок недоступно'),
        findsOneWidget,
      );
      await tester.tap(find.text('Поехать'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Завершить поездку'));
      await tester.tap(find.text('Завершить поездку'));
      await tester.pumpAndSettle();
      expect(starts, 2);
      expect(finishes, 1);
      expect(harness.store.history, hasLength(1));
    },
  );
}
