

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_dashboard.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/mapgl_screen.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';

import 'map_screen_test.dart' as h;
import 'ux07_active_trip_test.dart' show activeTrip, expectPreserved;

const other = GeoPoint(lat: 43.2401, lon: 76.9472);
const manualStart = GeoPoint(lat: 43.2352, lon: 76.9391);
const denied = LocationFailure('denied_forever');

Finder get card => find.byKey(const Key('place-card'));

Set<String?> cardTexts(WidgetTester tester) => tester
    .widgetList<Text>(find.descendant(of: card, matching: find.byType(Text)))
    .map((t) => t.data)
    .toSet();

class SavingStore extends h.MemoryJourneyStore {
  @override
  Future<void> savePlace(SavedPlace place) async {
    favorites.insert(0, place);
    storageError = null;
    notifyListeners();
  }
}

void main() {
  group('UX03 a map tap selects a place', () {
    testWidgets('A01 without GPS: marker, closable card and no route request', (
      tester,
    ) async {
      final harness = await h.launch(tester, failure: denied);
      await tester.pumpAndSettle();
      harness.tap(h.target);
      await tester.pump();
      expect(card, findsOneWidget);
      expect(harness.map!.selected, h.target);
      expect(harness.map!.destination, isNull);

      expect(cardTexts(tester), {
        'Точка на карте',
        '43.23900, 76.94500',
        'Источник: выбор на карте',
        'Маршрут сюда',
        'Отсюда',
        'Сохранить',
      });
      final close = find.byTooltip('Закрыть карточку');
      expect(close.hitTestable(), findsOneWidget);
      expect(tester.getSize(close).width, greaterThanOrEqualTo(48));
      expect(tester.getSize(close).height, greaterThanOrEqualTo(48));

      harness.tap(other);
      await tester.pump();
      expect(card, findsOneWidget);
      expect(harness.map!.selected, other);
      expect(find.text('43.24010, 76.94720'), findsOneWidget);
      await tester.tap(close);
      await tester.pump();
      expect(card, findsNothing);
      expect(harness.map!.selected, isNull);
      expect(harness.services.routes, isEmpty);
    });

    testWidgets('X removes only the selection; the route stays', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      harness.tap(other);
      await tester.pump();
      expect(card, findsOneWidget);

      expect(find.text('Поехать'), findsNothing);
      expect(harness.map!.geometry, [h.start, h.target]);
      await tester.tap(find.byTooltip('Закрыть карточку'));
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(harness.map!.selected, isNull);
      expect(harness.map!.destination, h.target);
      expect(harness.map!.geometry, [h.start, h.target]);
      expect(find.text('Поехать'), findsOneWidget);
      expect(harness.services.routes, hasLength(1));
    });

    testWidgets('A03 pan, zoom and GPS keep the selection; pan stops follow', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      harness.tap(h.target);
      await tester.pump();
      await tester.tap(find.byTooltip('Следовать за GPS'));
      await tester.pump();
      expect(find.byIcon(Icons.navigation), findsWidgets);
      harness.map!.onEvent(const MapEvent('user_pan'));
      await tester.pump();
      expect(find.byIcon(Icons.navigation_outlined), findsOneWidget);
      await tester.tap(find.byTooltip('Приблизить карту'));
      await tester.tap(find.byTooltip('Отдалить карту'));
      harness.location.updates.add(h.fix());
      await tester.pump();
      expect(card, findsOneWidget);
      expect(find.text('43.23900, 76.94500'), findsOneWidget);
      expect(harness.map!.selected, h.target);
      expect(harness.map!.destination, isNull);
      expect(harness.services.routes, isEmpty);
    });

    testWidgets('system Back closes the card before leaving the map', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      harness.tap(h.target);
      await tester.pump();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byType(MapGLScreen), findsOneWidget);
      expect(card, findsNothing);
      expect(harness.map!.selected, isNull);
    });

    testWidgets('«Сохранить» stores the point and keeps the card', (
      tester,
    ) async {
      final store = SavingStore(), location = h.FakeLocation();
      final services = h.FakeServices();
      addTearDown(store.dispose);
      addTearDown(location.updates.close);
      MapGLView? map;
      await tester.pumpWidget(
        MaterialApp(
          theme: NavigatorColors.theme,
          home: MapGLScreen(
            store: store,
            services: services,
            location: location,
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
      await h.placeAction(tester, 'Сохранить');
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Офис');
      await tester.pump();
      await tester.tap(find.byKey(const Key('name-dialog-save')));
      await tester.pumpAndSettle();
      expect(store.favorites.single.name, 'Офис');
      expect(store.favorites.single.point, h.target);
      expect(find.text('«Офис» сохранено в избранном.'), findsOneWidget);
      expect(card, findsOneWidget);
      expect(services.routes, isEmpty);
      await tester.pumpWidget(const SizedBox());
    });
  });

  group('UX03/UX06 other tap targets keep their contract', () {
    testWidgets('destination pick mode still sets B and routes directly', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();


      await tester.tap(find.byKey(const Key('navigator-tab-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Выберите место'));
      await tester.pumpAndSettle();
      expect(find.text('Куда поедем?'), findsOneWidget);
      await tester.tap(find.text('Выбрать на карте'));
      await tester.pumpAndSettle();
      harness.tap(h.target);
      await tester.pump();
      expect(card, findsNothing);
      expect(harness.map!.selected, isNull);
      expect(harness.services.destinations, [h.target]);
    });

    testWidgets('intersection marker opens only the inspector', (tester) async {
      final harness = await h.launch(tester);
      await h.gps(tester);
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      harness.services.finds.single.complete([h.junction]);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Закрыть схемы'));
      await tester.pumpAndSettle();
      harness.map!.onEvent(
        MapEvent(
          'intersection_tap',
          intersectionId: h.junction.id,
          generation: harness.map!.intersectionGeneration,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.text('Полосы · Synthetic junction'), findsOneWidget);
      expect(
        find.byKey(const Key('place-card'), skipOffstage: false),
        findsNothing,
      );
      expect(harness.map!.selected, isNull);
      expect(harness.map!.destination, isNull);
      expect(harness.services.routes, isEmpty);
    });
  });

  group('UX05 start of the route', () {
    testWidgets(
      '«Маршрут сюда» without GPS keeps B and offers a manual start',
      (tester) async {
        final harness = await h.launch(tester, failure: denied);
        await tester.pumpAndSettle();
        await harness.routeTo(tester, h.target);
        await tester.pumpAndSettle();
        expect(card, findsNothing);
        expect(harness.map!.destination, h.target);
        expect(harness.map!.origin, isNull);
        expect(harness.services.routes, isEmpty);
        expect(find.text('Начало маршрута: ожидаем GPS'), findsOneWidget);
        expect(find.text('Выбрать начало на карте'), findsOneWidget);
        expect(find.text('Выбрать начало поиском'), findsOneWidget);

        expect(find.byKey(const Key('location-note')), findsOneWidget);
        expect(find.text('Настройки GPS'), findsOneWidget);

        await tester.tap(find.text('Выбрать начало на карте'));
        await tester.pumpAndSettle();
        expect(
          find.text('Нажмите на карту, чтобы выбрать начало маршрута.'),
          findsOneWidget,
        );
        harness.tap(manualStart);
        await tester.pump();
        expect(harness.services.origins, [manualStart]);
        expect(harness.services.destinations, [h.target]);
        harness.services.routes.single.complete(
          const CarRoute([manualStart, h.target], 900, 150),
        );
        await tester.pumpAndSettle();
        expect(find.text('Предпросмотр маршрута'), findsOneWidget);
        expect(find.textContaining('оценка 2GIS'), findsOneWidget);
        expect(harness.map!.origin, manualStart);
        expect(find.text('Начало маршрута: ожидаем GPS'), findsNothing);
      },
    );

    testWidgets('manual start by search uses the chosen place', (tester) async {
      final harness = await h.launch(tester, failure: denied);
      harness.store.favorites.add(const SavedPlace('Офис', manualStart));
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Выбрать начало поиском'));
      await tester.tap(find.text('Выбрать начало поиском'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Офис'));

      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(harness.services.origins, [manualStart]);
      expect(harness.services.destinations, [h.target]);
      expect(find.text('Офис'), findsOneWidget);
    });

    testWidgets('a later usable fix resumes the requested route', (
      tester,
    ) async {
      final harness = await h.launch(
        tester,
        failure: const LocationFailure('unavailable'),
      );
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      await tester.pumpAndSettle();
      expect(harness.services.routes, isEmpty);
      expect(find.text('Начало маршрута: ожидаем GPS'), findsOneWidget);
      harness.location.updates.add(h.fix());
      await tester.pump();
      expect(harness.services.origins, [h.start]);
      expect(harness.services.destinations, [h.target]);
      expect(find.text('Строим автомобильный маршрут…'), findsOneWidget);

      harness.location.updates.add(h.fix());
      await tester.pump();
      expect(harness.services.routes, hasLength(1));
    });

    testWidgets(
      'A09 «Отсюда» + «Маршрут сюда» preview without GPS; start explains',
      (tester) async {
        final harness = await h.launch(tester, failure: denied);
        await tester.pumpAndSettle();
        harness.tap(manualStart);
        await tester.pump();
        await h.placeAction(tester, 'Отсюда');
        await tester.pumpAndSettle();
        expect(harness.map!.origin, manualStart);
        expect(harness.services.routes, isEmpty);
        expect(find.text('Точка на карте'), findsOneWidget);
        expect(find.textContaining('Начало маршрута выбрано'), findsOneWidget);
        await harness.routeTo(tester, h.target);
        expect(harness.services.origins, [manualStart]);
        expect(harness.services.destinations, [h.target]);
        harness.services.routes.single.complete(
          const CarRoute([manualStart, h.target], 900, 150),
        );
        await tester.pumpAndSettle();
        expect(find.textContaining('оценка 2GIS'), findsOneWidget);
        final calls = harness.location.currentCalls;
        await tester.ensureVisible(find.text('Начать поездку'));
        await tester.tap(find.text('Начать поездку'));
        await tester.pumpAndSettle();
        expect(harness.location.currentCalls, calls + 1);
        expect(find.text('Завершить поездку'), findsNothing);
        expect(
          find.textContaining('Чтобы начать поездку, нужна точная геопозиция'),
          findsOneWidget,
        );

        expect(harness.map!.geometry, [manualStart, h.target]);
      },
    );

    testWidgets('«Отсюда» with an existing B builds a new preview', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      harness.tap(manualStart);
      await tester.pump();
      await h.placeAction(tester, 'Отсюда');
      expect(harness.services.routes, hasLength(2));
      expect(harness.services.origins.last, manualStart);
      expect(harness.services.destinations.last, h.target);
    });

    testWidgets('«Отсюда» during an active trip passes the trip guard', (
      tester,
    ) async {
      final harness = await activeTrip(tester);
      harness.tap(manualStart);
      await tester.pump();
      await h.placeAction(tester, 'Отсюда');
      await tester.pumpAndSettle();
      expect(find.text('Заменить текущую поездку?'), findsOneWidget);
      await tester.tap(find.text('Продолжить поездку'));
      await tester.pumpAndSettle();
      expectPreserved(harness);
      expect(harness.map!.origin, h.start);
      expect(find.text('Завершить поездку'), findsOneWidget);
      await h.placeAction(tester, 'Отсюда');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Заменить поездку'));
      await tester.pump();
      expect(harness.services.routes, hasLength(2));
      expect(harness.services.origins.last, manualStart);
      expect(harness.services.destinations.last, h.target);
      expect(harness.store.history, isEmpty);
    });
  });

  group('UX12 the camera fits the whole route', () {
    test('bounds cover every point, not only the ends', () {
      const curve = [
        GeoPoint(lat: 43.238, lon: 76.944),
        GeoPoint(lat: 43.30, lon: 76.90),
        GeoPoint(lat: 43.31, lon: 77.00),
        GeoPoint(lat: 43.2385, lon: 76.9445),
      ];
      final bounds = boundsOf(curve);
      expect(bounds.first.toJson(), {'lat': 43.238, 'lon': 76.90});
      expect(bounds.last.toJson(), {'lat': 43.31, 'lon': 77.00});
      expect(boundsOf(const []), isEmpty);
    });

    void expectPadding(WidgetTester tester, MapFit fit, {required bool side}) {
      final map = tester.getRect(find.byType(MapDashboard));
      final search = tester.getRect(find.byKey(const Key('map-search-panel')));
      final panel = tester.getRect(find.byKey(const Key('map-journey-panel')));
      final p = fit.padding;
      expect(p.top, greaterThanOrEqualTo(search.bottom - map.top));
      if (side) {
        expect(p.right, greaterThanOrEqualTo(map.right - panel.left));
      } else {
        final controls = tester.getRect(find.byKey(const Key('map-controls')));
        expect(p.bottom, greaterThanOrEqualTo(map.bottom - panel.top));
        expect(p.right, greaterThanOrEqualTo(map.right - controls.left));
      }

      expect(p.top + p.bottom, lessThan(map.height));
      expect(p.left + p.right, lessThan(map.width));
    }

    testWidgets('A12 short, long and curved routes are fitted completely', (
      tester,
    ) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      const far = GeoPoint(lat: 43.36, lon: 76.80);
      const loopEnd = GeoPoint(lat: 43.2385, lon: 76.9445);
      final cases = <(GeoPoint, CarRoute)>[
        (h.target, const CarRoute([h.start, h.target], 150, 30)),
        (
          far,
          const CarRoute(
            [h.start, GeoPoint(lat: 43.30, lon: 76.86), far],
            21000,
            1800,
          ),
        ),
        (
          loopEnd,
          const CarRoute(
            [
              h.start,
              GeoPoint(lat: 43.30, lon: 76.90),
              GeoPoint(lat: 43.31, lon: 77.00),
              loopEnd,
            ],
            26000,
            2400,
          ),
        ),
      ];
      final ids = <int>[];
      for (final (destination, route) in cases) {
        await harness.routeTo(tester, destination);
        expect(harness.map!.fit, isNull, reason: 'no fit before the reply');
        harness.services.routes.last.complete(route);
        await tester.pumpAndSettle();
        final fit = harness.map!.fit!;
        final all = [...route.geometry, h.start, destination];
        double pick(double Function(GeoPoint) f, bool max) => all
            .map(f)
            .reduce((a, b) => max ? (a > b ? a : b) : (a < b ? a : b));
        expect(fit.points.first.lat, pick((p) => p.lat, false));
        expect(fit.points.first.lon, pick((p) => p.lon, false));
        expect(fit.points.last.lat, pick((p) => p.lat, true));
        expect(fit.points.last.lon, pick((p) => p.lon, true));
        expectPadding(tester, fit, side: false);
        expect(find.textContaining('оценка 2GIS'), findsOneWidget);
        ids.add(fit.id);
      }
      expect(ids.toSet(), hasLength(3));

      expect(harness.map!.fit!.points.last.lat, 43.31);
      expect(harness.map!.fit!.points.first.lon, 76.90);
      await tester.ensureVisible(find.text('Убрать маршрут'));
      await tester.tap(find.text('Убрать маршрут'));
      await tester.pumpAndSettle();
      expect(harness.map!.fit, isNull);
    });

    testWidgets('short landscape excludes the side panel; stale replies do '
        'not move the camera', (tester) async {
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      await harness.routeTo(tester, other);
      expect(harness.services.routes, hasLength(2));
      harness.services.routes.first.complete(
        const CarRoute([h.start, h.target], 150, 30),
      );


      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(harness.map!.fit, isNull);
      expect(harness.map!.geometry, isEmpty);
      harness.services.routes.last.complete(
        const CarRoute([h.start, other], 400, 60),
      );
      await tester.pumpAndSettle();
      final fit = harness.map!.fit!;
      expect(fit.points.last.toJson(), other.toJson());
      expectPadding(tester, fit, side: true);
    });
  });
}
