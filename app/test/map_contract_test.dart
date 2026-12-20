import 'dart:convert';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/app.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';

void main() {
  test('accepts versioned user pan events', () {
    expect(MapEvent.parse('{"version":1,"type":"user_pan"}')?.type, 'user_pan');
    expect(MapEvent.parse('{"type":"user_pan"}'), isNull);
  });
  test('intersection events require stable ID and nonnegative generation', () {
    final event = MapEvent.parse(
      '{"version":1,"type":"intersection_tap","id":"123-456","generation":4}',
    )!;
    expect(event.intersectionId, '123-456');
    expect(event.generation, 4);
    for (final data in [
      {'id': '', 'generation': 0},
      {'id': '<html>', 'generation': 0},
      {'id': '123', 'generation': -1},
      {'id': '123', 'generation': '1'},
    ]) {
      expect(
        MapEvent.parse(
          jsonEncode({'version': 1, 'type': 'intersection_tap', ...data}),
        ),
        isNull,
      );
    }
  });
  test(
    'bridge accepts geographic points and rejects invalid or unversioned messages',
    () {
      final event = MapEvent.parse(
        jsonEncode({
          'version': 1,
          'type': 'tap',
          'point': {'lat': 43.24, 'lon': 76.94},
        }),
      )!;
      expect(event.point!.toJson(), {'lat': 43.24, 'lon': 76.94});
      for (final message in [
        'not json',
        '[]',
        '{"type":"ready"}',
        '{"version":2,"type":"ready"}',
        '{"version":1,"type":"tap","point":{"lat":91,"lon":76}}',
        '{"version":1,"type":"tap","point":{"lat":"43","lon":76}}',
        '{"version":1,"type":"unknown"}',
      ]) {
        expect(MapEvent.parse(message), isNull);
      }
      expect(GeoPoint.parse({'lat': double.nan, 'lon': 76}), isNull);
    },
  );

  test('provider errors cannot leak arbitrary remote text to UI', () {
    final event = MapEvent.parse(
      '{"version":1,"type":"error","code":"https://provider/?key=private"}',
    )!;
    expect(event.code, 'network');
    expect(
      MapEvent.parse(
        '{"version":1,"type":"metrics","resources":-2,"tiles":"3"}',
      )!.tiles,
      0,
    );
  });

  testWidgets(
    'unconfigured launch offers one map without manual save or demo routes',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 2;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      const channel = MethodChannel('flutter.baseflow.com/geolocator');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        channel,
        (call) async =>
            call.method == 'isLocationServiceEnabled' ? false : null,
      );
      addTearDown(
        () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        ),
      );
      await tester.pumpWidget(const TrafficRouterApp());
      await tester.pumpAndSettle();
      expect(find.textContaining('Офлайн · OSM'), findsNothing);
      expect(find.text('Сохранённые перекрёстки'), findsNothing);
      expect(find.textContaining('ключ 2GIS'), findsOneWidget);
      expect(find.text('Find routes'), findsNothing);
      expect(tester.takeException(), isNull);
    },
  );
}
