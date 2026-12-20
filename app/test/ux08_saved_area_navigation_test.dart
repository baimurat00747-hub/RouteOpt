import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/mapgl_screen.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

import 'map_screen_test.dart'
    show FakeLocation, FakeServices, MemoryJourneyStore;

void main() {
  for (final gpsAvailable in [true, false]) {
    testWidgets(
      'settings shows saved bounds on retained map and returns to data; GPS=$gpsAvailable',
      (tester) async {
        tester.view.physicalSize = const Size(430, 932);
        tester.view.devicePixelRatio = 1;
        addTearDown(tester.view.resetPhysicalSize);
        addTearDown(tester.view.resetDevicePixelRatio);
        final directory = Directory.systemTemp.createTempSync('ux08-');
        addTearDown(() => directory.deleteSync(recursive: true));
        final roadStore = RoadPackageStore(
          directory: () async => directory,
          bundle: () =>
              File('assets/offline/almaty-pilot.roads.json').readAsBytes(),
        );
        await tester.runAsync(roadStore.load);
        addTearDown(roadStore.dispose);
        final store = MemoryJourneyStore();
        addTearDown(store.dispose);
        final location = FakeLocation();
        if (!gpsAvailable) location.failure = const LocationFailure('denied');
        addTearDown(location.updates.close);
        final services = FakeServices();
        MapGLView? map;
        await tester.pumpWidget(
          MaterialApp(
            theme: NavigatorColors.theme,
            home: MapGLScreen(
              store: store,
              roadStore: roadStore,
              location: location,
              services: services,
              mapBuilder: (view) {
                map = view;
                return const SizedBox(key: Key('ux08-map'));
              },
            ),
          ),
        );
        await tester.pumpAndSettle();
        map!.onEvent(const MapEvent('ready'));
        await tester.pump();
        final mapElement = tester.element(find.byKey(const Key('ux08-map')));
        final mapKey = map!.key;
        final locationCalls = location.currentCalls;
        await tester.tap(find.byKey(const Key('navigator-tab-3')));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Настройки'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Данные на устройстве'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Показать область'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saved-area-preview')), findsOneWidget);
        expect(find.byKey(const Key('ux08-map')), findsOneWidget);
        expect(
          tester.element(find.byKey(const Key('ux08-map'))),
          same(mapElement),
        );
        expect(map!.key, same(mapKey));
        expect(map!.areaBounds, hasLength(2));
        final bounds = roadStore.packages.single.bounds;
        expect(map!.areaBounds[0].lat, bounds.south);
        expect(map!.areaBounds[0].lon, bounds.west);
        expect(map!.areaBounds[1].lat, bounds.north);
        expect(map!.areaBounds[1].lon, bounds.east);
        expect(find.text('© OpenStreetMap contributors'), findsOneWidget);
        expect(find.textContaining('Исходные данные:'), findsOneWidget);
        expect(find.textContaining('неполные схемы'), findsOneWidget);
        expect(location.currentCalls, locationCalls);
        expect(services.routes, isEmpty);
        expect(services.finds, isEmpty);
        await tester.ensureVisible(find.text('К данным'));
        await tester.tap(find.text('К данным'));
        await tester.pumpAndSettle();
        expect(find.text('Показать область'), findsOneWidget);
        expect(map!.areaBounds, isEmpty);
        await tester.tap(find.text('Показать область'));
        await tester.pumpAndSettle();
        await tester.tap(find.byTooltip('Закрыть просмотр области'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saved-area-preview')), findsNothing);
        expect(find.byKey(const Key('ux08-map')), findsOneWidget);
        expect(map!.areaBounds, isEmpty);
        expect(map!.key, same(mapKey));
        await tester.tap(find.byKey(const Key('navigator-tab-3')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Данные на устройстве'));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Показать область'));
        await tester.pumpAndSettle();
        await tester.tap(find.byKey(const Key('map-search-panel')));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Выбрать на карте'));
        await tester.pumpAndSettle();
        expect(find.byKey(const Key('saved-area-preview')), findsNothing);
        expect(find.byKey(const Key('cancel-map-pick')), findsOneWidget);
        expect(map!.areaBounds, isEmpty);
        await tester.tap(find.byKey(const Key('cancel-map-pick')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      },
    );
  }
}
