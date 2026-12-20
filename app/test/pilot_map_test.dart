import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/pilot_map.dart';

void main() {
  testWidgets('pilot draws local roads and reports geographic map taps', (
    tester,
  ) async {
    final events = <MapEvent>[];
    final client = MockClient((request) async {
      expect(request.url.toString(), 'http://routeopt.test/api/v1/pilot/map');
      return http.Response(
        jsonEncode({
          'type': 'FeatureCollection',
          'bounds': {
            'south': 43.23,
            'north': 43.25,
            'west': 76.93,
            'east': 76.97,
          },
          'attribution': 'OpenStreetMap contributors',
          'features': [
            {
              'geometry': {
                'type': 'MultiLineString',
                'coordinates': [
                  [
                    [76.94, 43.235],
                    [76.96, 43.245],
                  ],
                ],
              },
            },
          ],
        }),
        200,
        headers: {'content-type': 'application/json; charset=utf-8'},
      );
    });
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: PilotMap(
            baseUrl: 'http://routeopt.test',
            onEvent: events.add,
            markers: const [],
            route: const [],
            client: client,
          ),
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(find.textContaining('OpenStreetMap contributors'), findsOneWidget);
    expect(events.single.type, 'ready');
    await tester.tapAt(tester.getCenter(find.byType(InteractiveViewer)));
    await tester.pump();
    final tap = events.last;
    expect(tap.type, 'tap');
    expect(tap.point!.lat, closeTo(43.24, .00001));
    expect(tap.point!.lon, closeTo(76.95, .00001));
  });

  testWidgets('missing pilot shows a typed map error', (tester) async {
    final events = <MapEvent>[];
    final client = MockClient((_) async => http.Response('{}', 503));
    addTearDown(client.close);
    await tester.pumpWidget(
      MaterialApp(
        home: PilotMap(
          baseUrl: 'http://routeopt.test',
          onEvent: events.add,
          markers: const [],
          route: const [],
          client: client,
        ),
      ),
    );
    await tester.pumpAndSettle();
    expect(events.single.code, 'pilot_unavailable');
  });
}
