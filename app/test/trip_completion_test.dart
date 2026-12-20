import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/mapgl_screen.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';

import 'map_screen_test.dart' as h;

class SlowJourneyStore extends JourneyStore {
  final done = Completer<void>();
  @override
  Future<void> load() async {}
  @override
  Future<void> finish(JourneyRecord record) async {
    await done.future;
    history.insert(0, record);
  }
}

void main() {
  testWidgets(
    'pending trip save blocks replacement and commits the original destination',
    (tester) async {
      final services = h.FakeServices(), location = h.FakeLocation();
      final store = SlowJourneyStore(), roads = RoadPackageStore.inMemory();
      MapGLView? map;
      await tester.pumpWidget(
        MaterialApp(
          home: MapGLScreen(
            services: services,
            location: location,
            store: store,
            roadStore: roads,
            mapBuilder: (view) {
              map = view;
              return const ColoredBox(color: Colors.grey);
            },
          ),
        ),
      );
      map!.onEvent(const MapEvent('ready'));
      await tester.pumpAndSettle();
      map!.onEvent(const MapEvent('tap', point: h.target));
      await tester.pump();
      await h.routeHere(tester);
      services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Поехать'));
      await tester.tap(find.text('Поехать'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Завершить поездку'));
      await tester.tap(find.text('Завершить поездку'));
      await tester.pump();
      const newer = GeoPoint(lat: 43.24, lon: 76.946);
      map!.onEvent(const MapEvent('tap', point: newer));
      await tester.pump();
      await h.routeHere(tester);
      expect(services.routes, hasLength(1));
      expect(find.text('Дождитесь сохранения поездки.'), findsOneWidget);
      expect(find.text('Заменить текущую поездку?'), findsNothing);
      expect(map!.destination, h.target);
      expect(map!.geometry, hasLength(2));
      store.done.complete();
      await tester.pumpAndSettle();
      expect(map!.geometry, isEmpty);
      expect(tester.widget<NavigatorTabs>(find.byType(NavigatorTabs)).index, 2);
      expect(
        store.history.single.destination.point.toJson(),
        h.target.toJson(),
      );
      await tester.pumpWidget(const SizedBox.shrink());
      await location.updates.close();
      store.dispose();
      roads.dispose();
    },
  );
}
