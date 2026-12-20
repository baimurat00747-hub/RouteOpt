import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/mapgl_screen.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';

import 'map_screen_test.dart' show FakeLocation, MemoryJourneyStore;

class PilotLocation extends FakeLocation {
  @override
  Future<GeoFix> current() async => GeoFix(
    point: const GeoPoint(lat: 43.23830, lon: 76.9456),
    accuracyM: 5,
    timestamp: DateTime.now(),
  );
}

void main() {
  testWidgets(
    'one provider map stays mounted; saved intersections use no HTTP or map selector',
    (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final saved = RoadPackageStore(
        directory: () async =>
            Directory('/private/tmp/saved-intersections-test-no-downloads'),
        bundle: () =>
            File('assets/offline/almaty-pilot.roads.json').readAsBytes(),
      );
      await tester.runAsync(saved.load);
      addTearDown(saved.dispose);
      var requests = 0;
      final services = HttpMapServices(
        roadStore: saved,
        client: MockClient((_) async {
          requests++;
          throw StateError('Unexpected network');
        }),
      );
      final location = PilotLocation();
      final journeys = MemoryJourneyStore();
      addTearDown(location.updates.close);
      addTearDown(journeys.dispose);
      MapGLView? map;
      await tester.pumpWidget(
        MaterialApp(
          theme: NavigatorColors.theme,
          home: MapGLScreen(
            roadStore: saved,
            services: services,
            location: location,
            store: journeys,
            mapBuilder: (view) {
              map = view;
              return const SizedBox(key: Key('provider-map-stub'));
            },
          ),
        ),
      );
      await tester.pumpAndSettle();
      map!.onEvent(const MapEvent('ready'));
      await tester.pump();
      final mapElement = tester.element(
        find.byKey(const Key('provider-map-stub')),
      );
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      for (
        var i = 0;
        i < 50 && find.text('Схемы перекрёстков').evaluate().isEmpty;
        i++
      ) {
        await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)),
        );
        await tester.pump();
      }
      expect(map!.intersections, isNotEmpty);
      expect(requests, 0);
      await tester.tapAt(const Offset(5, 140));
      await tester.pumpAndSettle();
      expect(find.text('Сохранённые перекрёстки'), findsNothing);
      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Данные на устройстве'));
      await tester.pumpAndSettle();
      expect(find.byType(ChoiceChip), findsNothing);
      expect(find.textContaining('14.10.2026'), findsOneWidget);
      await tester.tap(find.text('Показать область'));
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-0')));
      await tester.pumpAndSettle();
      expect(
        tester.element(find.byKey(const Key('provider-map-stub'))),
        same(mapElement),
      );
      expect(find.text('Офлайн · OSM'), findsNothing);
      expect(requests, 0);
      expect(tester.takeException(), isNull);
    },
  );
}
