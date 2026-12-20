

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';
import 'package:traffic_router/features/mapgl/place_search.dart';

import 'map_screen_test.dart' as h;
import 'ux01_02_16_search_test.dart' as s;

const home = SavedPlace(
  'Дом · тест',
  GeoPoint(lat: 43.2421, lon: 76.9512),
  kind: 'home',
);
const work = SavedPlace(
  'Работа · тест',
  GeoPoint(lat: 43.2333, lon: 76.9401),
  kind: 'work',
);
const favorite = SavedPlace(
  'Кафе · тест',
  GeoPoint(lat: 43.2450, lon: 76.9300),
);
const tripPlace = SavedPlace(
  'Поездка · тест',
  GeoPoint(lat: 43.2502, lon: 76.9203),
);

Future<s.SearchHarness> withPlaces(
  WidgetTester tester, {
  List<SavedPlace> places = const [home, work, favorite],
  List<SavedPlace> trips = const [],
}) {
  final store = s.PlacesStore();
  store.favorites.addAll(places);
  for (final place in trips) {
    store.history.add(
      JourneyRecord(place, DateTime.utc(2026, 11, 7, 9), 1200, 180),
    );
  }
  return s.launch(tester, store: store);
}

int tabIndex(WidgetTester tester) =>
    tester.widget<NavigatorTabs>(find.byType(NavigatorTabs)).index;

VoidCallback? saveAction(WidgetTester tester) =>
    tester.widget<TextButton>(find.byKey(const Key('place-save'))).onPressed;



void expectCard(
  WidgetTester tester,
  s.SearchHarness harness,
  SavedPlace place,
  String source, {
  int queries = 0,
}) {
  expect(s.card, findsOneWidget);

  expect(find.byKey(const Key('place-route-here')).hitTestable(), findsOne);
  expect(find.byKey(const Key('place-card-close')).hitTestable(), findsOne);
  expect(
    s.cardTexts(tester),
    containsAll(<String>{place.name, place.point.label, source}),
  );
  expect(harness.map!.selected!.toJson(), place.point.toJson());
  expect(harness.map!.fit!.points.map((p) => p.toJson()), [
    place.point.toJson(),
  ]);
  expect(harness.map!.destination, isNull);
  expect(harness.services.routes, isEmpty);
  expect(harness.catalog.queries, hasLength(queries));
}


Future<void> tapShortcut(WidgetTester tester, String label) async {
  await tester.ensureVisible(s.shortcut(label));
  await tester.tap(s.shortcut(label));
  await tester.pumpAndSettle();
}

Future<void> openFavorites(WidgetTester tester) async {
  await tester.tap(find.byKey(const Key('navigator-tab-3')));
  await tester.pumpAndSettle();
  await tester.tap(find.text('Избранные места'));
  await tester.pumpAndSettle();
}

void main() {
  for (final (place, label, source) in const [
    (home, 'Дом', 'Источник: адрес дома на устройстве'),
    (work, 'Работа', 'Источник: адрес работы на устройстве'),
  ]) {
    testWidgets('«$label» with a set address opens card P0; the route waits '
        'for «Маршрут сюда»', (tester) async {
      final harness = await withPlaces(tester);
      await tapShortcut(tester, label);
      expect(find.byType(PlaceSearchSheet), findsNothing);
      expectCard(tester, harness, place, source);

      expect(saveAction(tester), isNull);
      expect(
        find.descendant(of: s.card, matching: find.text('В избранном')),
        findsOneWidget,
      );
      await h.routeHere(tester);
      expect(harness.services.routes, hasLength(1));
      expect(harness.services.origins.single, h.start);
      expect(
        harness.services.destinations.single.toJson(),
        place.point.toJson(),
      );
      expect(s.card, findsNothing);
      await tester.tap(find.byKey(const Key('navigator-tab-1')));
      await tester.pumpAndSettle();

      expect(find.text(place.name), findsOneWidget);
      expect(harness.store.special(place.kind)!.point, place.point);
    });
  }

  testWidgets('an empty home or work address still opens its contextual '
      'search, not a card', (tester) async {
    final harness = await withPlaces(tester, places: const [favorite]);
    for (final (label, title) in const [
      ('Дом', 'Адрес дома'),
      ('Работа', 'Адрес работы'),
    ]) {
      await tapShortcut(tester, label);
      expect(s.sheetTitle(tester), title);
      expect(s.card, findsNothing);
      await s.closeSheet(tester);
    }
    expect(harness.services.routes, isEmpty);
    expect(harness.map!.selected, isNull);
  });

  for (final (place, source) in const [
    (favorite, 'Источник: избранное на устройстве'),
    (home, 'Источник: адрес дома на устройстве'),
  ]) {
    testWidgets('a tap on «${place.name}» in favorites opens card P0 on the '
        'map, without a route', (tester) async {
      final harness = await withPlaces(tester);
      await openFavorites(tester);
      await tester.tap(find.text(place.name));
      await tester.pumpAndSettle();
      expect(tabIndex(tester), 0);
      expectCard(tester, harness, place, source);
      expect(saveAction(tester), isNull);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(s.card, findsNothing);
      expect(tabIndex(tester), 0);
      expect(harness.map!.selected, isNull);
      expect(harness.services.routes, isEmpty);
      expect(harness.store.favorites, hasLength(3));

      await openFavorites(tester);
      await tester.tap(find.text(place.name));
      await tester.pumpAndSettle();
      await h.routeHere(tester);
      expect(harness.services.routes, hasLength(1));
      expect(
        harness.services.destinations.single.toJson(),
        place.point.toJson(),
      );
    });
  }

  testWidgets('«Снова сюда» opens the past destination as card P0; «Маршрут '
      'сюда» plans from the current start', (tester) async {
    final harness = await withPlaces(tester, trips: const [tripPlace]);
    await tester.tap(find.byKey(const Key('navigator-tab-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Снова сюда'));
    await tester.pumpAndSettle();
    expect(tabIndex(tester), 0);
    expectCard(
      tester,
      harness,
      tripPlace,
      'Источник: история поездок на устройстве',
    );

    expect(saveAction(tester), isNotNull);
    await h.routeHere(tester);
    expect(harness.services.routes, hasLength(1));
    expect(harness.services.origins.single, h.start);
    expect(
      harness.services.destinations.single.toJson(),
      tripPlace.point.toJson(),
    );
  });

  testWidgets('a past trip to the saved home keeps the home address: its card '
      'offers no second save', (tester) async {
    final harness = await withPlaces(
      tester,
      trips: const [
        SavedPlace('Дом · тест', GeoPoint(lat: 43.2421, lon: 76.9512)),
      ],
    );
    await tester.tap(find.byKey(const Key('navigator-tab-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Снова сюда'));
    await tester.pumpAndSettle();
    expect(s.card, findsOneWidget);
    expect(saveAction(tester), isNull);
    expect(harness.store.special('home')!.name, home.name);
    expect(harness.store.favorites, hasLength(3));
  });

  testWidgets('an active trip survives the «Дом» card; replacing it needs the '
      'UX07 confirmation', (tester) async {
    final harness = await withPlaces(tester);
    harness.tap(h.target);
    await tester.pump();
    await h.routeHere(tester);
    harness.services.routes.single.complete(
      const CarRoute([h.start, h.target], 1200, 180),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Поехать'));
    await tester.pumpAndSettle();
    expect(find.text('Завершить поездку'), findsOneWidget);
    void expectTrip() {
      expect(harness.services.routes, hasLength(1));
      expect(harness.map!.destination, h.target);
      expect(harness.map!.geometry, [h.start, h.target]);
    }

    await tapShortcut(tester, 'Дом');

    expect(s.card, findsOneWidget);
    expect(find.text('Заменить текущую поездку?'), findsNothing);
    expect(find.text('Завершить поездку'), findsOneWidget);
    expectTrip();
    await h.routeHere(tester);
    await tester.pumpAndSettle();
    expect(find.text('Заменить текущую поездку?'), findsOneWidget);
    await tester.tap(find.text('Продолжить поездку'));
    await tester.pumpAndSettle();
    expectTrip();
    expect(find.text('Завершить поездку'), findsOneWidget);
    expect(harness.store.history, isEmpty);
    await h.routeHere(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заменить поездку'));
    await tester.pump();
    expect(harness.services.routes, hasLength(2));
    expect(harness.services.destinations.last.toJson(), home.point.toJson());
    expect(harness.store.history, isEmpty);
  });

  testWidgets('a saved place replaces an open category list and a pending map '
      'choice', (tester) async {
    final harness = await withPlaces(tester);
    await s.category(tester, 'АЗС');
    await s.answer(tester, harness, [s.synthetic(1)]);
    expect(s.panel, findsOneWidget);
    expect(harness.map!.results, hasLength(1));
    await tapShortcut(tester, 'Работа');
    expect(s.panel, findsNothing);
    expect(harness.map!.results, isEmpty);
    expectCard(
      tester,
      harness,
      work,
      'Источник: адрес работы на устройстве',
      queries: 1,
    );

    await tester.tap(find.byTooltip('Закрыть карточку'));
    await tester.pumpAndSettle();
    expect(s.card, findsNothing);
    expect(s.panel, findsNothing);

    await tester.tap(find.text('Куда едем?'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Выбрать на карте'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('map-pick-instruction')), findsOneWidget);
    await tapShortcut(tester, 'Дом');
    expect(find.byKey(const Key('map-pick-instruction')), findsNothing);
    expectCard(
      tester,
      harness,
      home,
      'Источник: адрес дома на устройстве',
      queries: 1,
    );

    harness.tap(h.target);
    await tester.pump();
    expect(harness.map!.selected, h.target);
    expect(harness.services.routes, isEmpty);
    expect(harness.store.favorites, hasLength(3));
  });
}
