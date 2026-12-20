

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/mapgl_screen.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';
import 'package:traffic_router/features/mapgl/place_search.dart';
import 'package:traffic_router/features/mapgl/provider_usage.dart';

import 'map_screen_test.dart' as h;

const denied = LocationFailure('denied_forever');
const moved = GeoPoint(lat: 43.2612, lon: 76.9311);


const movedCamera = MapCamera(moved, 14, [
  GeoPoint(lat: 43.2462, lon: 76.9211),
  GeoPoint(lat: 43.2762, lon: 76.9411),
]);

SavedPlace synthetic(int i) => SavedPlace(
  'Синтетика $i · тест',
  GeoPoint(lat: 43.238 + i * .001, lon: 76.944 + i * .001),
);


class FakeCatalog extends PlaceSearch {
  FakeCatalog() : super(key: 'fixture');
  final queries = <String>[];
  final areas = <SearchArea?>[];
  final answers = <Completer<List<SavedPlace>>>[];
  @override
  Future<List<SavedPlace>> search(String text, {SearchArea? area}) {
    queries.add(text);
    areas.add(area);
    final answer = Completer<List<SavedPlace>>();
    answers.add(answer);
    return answer.future;
  }
}


class PlacesStore extends h.MemoryJourneyStore {
  @override
  Future<void> savePlace(SavedPlace place) async {
    favorites.removeWhere(
      (p) =>
          (place.kind != 'place' && p.kind == place.kind) ||
          (p.name == place.name && p.point.distanceTo(place.point) < 1),
    );
    favorites.insert(0, place);
    storageError = null;
    notifyListeners();
  }
}

class SearchHarness {
  SearchHarness(this.store);
  final services = h.FakeServices();
  final location = h.FakeLocation();
  final catalog = FakeCatalog();
  final JourneyStore store;
  MapGLView? map;

  Widget get widget => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: NavigatorColors.theme,
    home: MapGLScreen(
      store: store,
      services: services,
      location: location,
      placeSearch: catalog,
      mapBuilder: (view) {
        map = view;
        return const ColoredBox(key: Key('test-map'), color: Colors.grey);
      },
    ),
  );

  void tap(GeoPoint point) => map!.onEvent(MapEvent('tap', point: point));
  void camera(MapCamera camera, {bool user = true}) =>
      map!.onEvent(MapEvent('camera', camera: camera, user: user));
}

Future<SearchHarness> launch(
  WidgetTester tester, {
  LocationFailure? failure,
  JourneyStore? store,
  Size size = const Size(390, 844),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  final harness = SearchHarness(store ?? PlacesStore());
  harness.location.failure = failure;
  addTearDown(harness.location.updates.close);
  addTearDown(harness.store.dispose);
  await tester.pumpWidget(harness.widget);
  harness.map!.onEvent(const MapEvent('ready'));
  await tester.pumpAndSettle();
  return harness;
}

Finder shortcut(String label) => find.descendant(
  of: find.byKey(const Key('map-search-panel')),
  matching: find.text(label),
);

Finder get panel => find.byKey(const Key('category-results'));
Finder get card => find.byKey(const Key('place-card'));

String textOf(WidgetTester tester, String key) =>
    tester.widget<Text>(find.byKey(Key(key))).data!;

Set<String?> cardTexts(WidgetTester tester) => tester
    .widgetList<Text>(find.descendant(of: card, matching: find.byType(Text)))
    .map((t) => t.data)
    .toSet();



Future<void> category(WidgetTester tester, String label) async {

  await tester.ensureVisible(shortcut(label));
  await tester.tap(shortcut(label));
  await tester.pump();
}

Future<void> answer(
  WidgetTester tester,
  SearchHarness harness,
  List<SavedPlace> places,
) async {
  harness.catalog.answers.last.complete(places);
  await tester.pumpAndSettle();
}

Future<void> tapKey(WidgetTester tester, String key) async {
  await tester.ensureVisible(find.byKey(Key(key)));
  await tester.tap(find.byKey(Key(key)));
  await tester.pump();
}


String sheetTitle(WidgetTester tester) => tester
    .widget<Text>(
      find.descendant(
        of: find.byType(NavigatorSheetHeader),
        matching: find.byType(Text),
      ),
    )
    .data!;

Future<void> closeSheet(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Закрыть поиск'));
  await tester.pumpAndSettle();
}


Future<void> submit(WidgetTester tester, String text) async {
  await tester.enterText(
    find.descendant(
      of: find.byType(PlaceSearchSheet),
      matching: find.byType(TextField),
    ),
    text,
  );
  await tester.tap(find.byTooltip('Найти'));
  await tester.pump();
}

Future<void> chooseResult(WidgetTester tester, String name) async {
  await tester.pumpAndSettle();
  await tester.tap(find.text(name));
  await tester.pumpAndSettle();
}

void main() {
  group('UX02 bridge contract and area rules', () {
    String msg(Map<String, Object?> data) =>
        jsonEncode({'version': 1, ...data});

    test('camera events are validated numbers; result taps carry their '
        'generation', () {
      final event = MapEvent.parse(
        msg({
          'type': 'camera',
          'center': {'lat': 43.25, 'lon': 76.93},
          'zoom': 14.5,
          'bounds': {
            'sw': {'lat': 43.24, 'lon': 76.92},
            'ne': {'lat': 43.26, 'lon': 76.94},
          },
          'user': true,

          'url': 'https://catalog.api.2gis.com/?key=private',
          'key': 'private',
        }),
      )!;
      expect(event.camera!.center.lat, 43.25);
      expect(event.camera!.zoom, 14.5);
      expect(event.camera!.bounds.map((p) => p.toJson()), [
        {'lat': 43.24, 'lon': 76.92},
        {'lat': 43.26, 'lon': 76.94},
      ]);
      expect(event.user, isTrue);
      expect(event.point, isNull);
      expect(event.code, isNull);

      for (final user in [null, 'true', 1]) {
        expect(
          MapEvent.parse(
            msg({
              'type': 'camera',
              'center': {'lat': 43.25, 'lon': 76.93},
              'zoom': 14,
              'user': user,
            }),
          )!.user,
          isFalse,
        );
      }

      for (final bounds in [
        {
          'sw': {'lat': 43.26, 'lon': 76.94},
          'ne': {'lat': 43.24, 'lon': 76.92},
        },
        {
          'sw': {'lat': 43.0, 'lon': 76.0},
          'ne': {'lat': 49.0, 'lon': 77.0},
        },
        {'sw': 'x'},
        'x',
      ]) {
        expect(
          MapEvent.parse(
            msg({
              'type': 'camera',
              'center': {'lat': 43.25, 'lon': 76.93},
              'zoom': 14,
              'bounds': bounds,
            }),
          )!.camera!.bounds,
          isEmpty,
        );
      }
      for (final bad in <Map<String, Object?>>[
        {'center': null, 'zoom': 14},
        {
          'center': {'lat': 91, 'lon': 76.9},
          'zoom': 14,
        },
        {
          'center': {'lat': 43.2, 'lon': 76.9},
          'zoom': 'x',
        },
        {
          'center': {'lat': 43.2, 'lon': 76.9},
          'zoom': 30,
        },
      ]) {
        expect(MapEvent.parse(msg({'type': 'camera', ...bad})), isNull);
      }
      final tapped = MapEvent.parse(
        msg({'type': 'result_tap', 'index': 2, 'generation': 7}),
      )!;
      expect((tapped.index, tapped.generation), (2, 7));
      for (final bad in <Map<String, Object?>>[
        {'index': -1, 'generation': 1},
        {'index': 500, 'generation': 1},
        {'index': 1},
        {'index': '1', 'generation': 1},
        {'index': 1, 'generation': -1},
      ]) {
        expect(MapEvent.parse(msg({'type': 'result_tap', ...bad})), isNull);
      }
    });

    test('area order: moved map, then GPS, then the labelled city fallback; '
        'the junction radius is not involved', () {
      final visible = categoryArea(
        camera: movedCamera,
        mapMoved: true,
        gps: h.start,
      );
      expect(visible.basis, SearchAreaBasis.visibleMap);
      expect(visible.center.toJson(), {'lat': 43.2612, 'lon': 76.9311});

      final halfWidth =
          const GeoPoint(
            lat: 43.2612,
            lon: 76.9211,
          ).distanceTo(const GeoPoint(lat: 43.2612, lon: 76.9411)) /
          2;
      expect(visible.radiusM, closeTo(halfWidth, 50));
      expect(visible.label, startsWith('В этой области · радиус '));

      for (final area in [
        categoryArea(camera: movedCamera, gps: h.start),
        categoryArea(mapMoved: true, gps: h.start),
      ]) {
        expect(area.basis, SearchAreaBasis.nearYou);
        expect(area.radiusM, categoryNearRadiusM);
        expect(area.label, 'Рядом с вами · радиус 3 км');
      }

      final rounded = SearchArea.nearYou(
        const GeoPoint(lat: 43.238449, lon: 76.944551),
        3000,
      );
      expect(rounded.center.toJson(), {'lat': 43.238, 'lon': 76.945});
      final fallback = categoryArea(camera: movedCamera);
      expect(fallback.basis, SearchAreaBasis.almaty);
      expect(fallback.label, 'Алматы, без геопозиции · радиус 30 км');
      expect(textSearchArea().label, 'Алматы, без геопозиции · радиус 30 км');
      expect(textSearchArea(gps: h.start).label, 'Рядом с вами · радиус 30 км');

      final estimated = SearchArea.visible(
        const MapCamera(moved, 15),
        shortSidePx: 400,
      );

      expect(estimated.radiusM, 700);
      expect(SearchArea.visible(const MapCamera(moved, 20)).radiusM, 300);
      expect(
        SearchArea.visible(const MapCamera(moved, 20)).label,
        'В этой области · радиус 300 м',
      );
    });

    test('the catalog request carries the area; no area keeps the city '
        'fallback; no connection is reported as offline', () async {
      final requests = <Uri>[];
      final service = PlaceSearch(
        key: 'fixture',
        usagePolicy: LocalProviderUsagePolicy(maxAttempts: 10),
        client: MockClient((request) async {
          requests.add(request.url);
          return http.Response(
            jsonEncode({
              'meta': {'code': 200},
              'result': {'items': <Object>[]},
            }),
            200,
          );
        }),
      );
      addTearDown(service.close);
      await service.search('АЗС', area: SearchArea.visible(movedCamera));
      await service.search(
        'АЗС',
        area: SearchArea.nearYou(
          const GeoPoint(lat: 43.238449, lon: 76.944551),
          3000,
        ),
      );
      await service.search('Абая');
      expect(requests[0].queryParameters['point'], '76.9311,43.2612');
      expect(
        int.parse(requests[0].queryParameters['radius']!),
        SearchArea.visible(movedCamera).radiusM.round(),
      );
      expect(requests[1].queryParameters['point'], '76.945,43.238');
      expect(requests[1].queryParameters['radius'], '3000');
      expect(requests[2].queryParameters['point'], '76.9455,43.23825');
      expect(requests[2].queryParameters['radius'], '30000');
      expect(requests.every((u) => u.queryParameters['q'] != 'Кафе'), isTrue);
      final offline = PlaceSearch(
        key: 'fixture',
        usagePolicy: LocalProviderUsagePolicy(),
        client: MockClient((_) async => throw const SocketException('fixture')),
      );
      addTearDown(offline.close);
      await expectLater(
        offline.search('АЗС'),
        throwsA(isA<MapFailure>().having((e) => e.code, 'code', 'offline')),
      );
      expect(
        const MapFailure('offline').message,
        contains('онлайн-каталог 2GIS недоступен'),
      );
    });
  });

  group('UX01/A05 a category is one request with results on the map', () {
    testWidgets('АЗС: one request, panel, markers; row and marker open the '
        'same card; back keeps the list, category and scroll', (tester) async {
      final harness = await launch(tester);
      await category(tester, 'АЗС');

      expect(find.byType(PlaceSearchSheet), findsNothing);
      expect(harness.catalog.queries, ['АЗС']);
      expect(panel, findsOneWidget);
      expect(textOf(tester, 'category-caption'), 'По запросу «АЗС» · ищем…');
      expect(find.byKey(const Key('category-cancel')), findsOneWidget);
      await answer(tester, harness, [
        for (var i = 0; i < 10; i++) synthetic(i),
      ]);
      expect(harness.catalog.queries, ['АЗС']);
      expect(
        textOf(tester, 'category-caption'),
        'По запросу «АЗС» · показаны первые 10',
      );
      expect(textOf(tester, 'category-area'), 'Рядом с вами · радиус 3 км');
      final close = find.byTooltip('Закрыть результаты');
      expect(close.hitTestable(), findsOneWidget);
      expect(tester.getSize(close).width, greaterThanOrEqualTo(48));

      expect(harness.map!.results.map((p) => p.toJson()), [
        for (var i = 0; i < 10; i++) synthetic(i).point.toJson(),
      ]);
      final generation = harness.map!.resultGeneration;

      expect(
        find
            .byKey(const Key('test-map'))
            .hitTestable(at: const Alignment(-.4, -.3)),
        findsOneWidget,
      );
      expect(
        tester
            .widget<Semantics>(find.byKey(const Key('shortcut-АЗС')))
            .properties
            .selected,
        isTrue,
      );

      final scroll = find.descendant(
        of: find.byKey(const Key('map-journey-panel')),
        matching: find.byType(Scrollable),
      );
      await tester.drag(scroll.first, const Offset(0, -200));
      await tester.pumpAndSettle();
      final offset = tester
          .state<ScrollableState>(scroll.first)
          .position
          .pixels;
      expect(offset, greaterThan(0));

      expect(close.hitTestable(), findsOneWidget);
      await tester.tap(find.byKey(const Key('category-result-6')));
      await tester.pumpAndSettle();
      final fromRow = cardTexts(tester);
      expect(
        fromRow,
        containsAll(<String>{
          'Синтетика 6 · тест',
          'Источник: каталог 2GIS · по запросу «АЗС»',
          'Маршрут сюда',
          'Отсюда',
          'Сохранить',
        }),
      );
      expect(
        fromRow.any((t) => t!.contains('по прямой от вашей геопозиции')),
        isTrue,
      );

      expect(harness.map!.selectedResult, 6);
      expect(harness.map!.selected, isNull);
      expect(harness.services.routes, isEmpty);
      await tester.tap(find.byTooltip('К результатам'));
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(panel, findsOneWidget);
      expect(
        textOf(tester, 'category-caption'),
        'По запросу «АЗС» · показаны первые 10',
      );
      expect(
        tester.state<ScrollableState>(scroll.first).position.pixels,
        offset,
      );

      harness.map!.onEvent(
        MapEvent('result_tap', index: 6, generation: generation),
      );
      await tester.pumpAndSettle();
      expect(cardTexts(tester), fromRow);
      expect(harness.map!.selectedResult, 6);

      await tester.tap(find.byTooltip('Закрыть карточку'));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(harness.map!.results, hasLength(10));

      harness.map!.onEvent(
        MapEvent('result_tap', index: 1, generation: generation - 1),
      );
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(harness.catalog.queries, ['АЗС']);
      expect(harness.services.routes, isEmpty);
      expect(tester.takeException(), isNull);

      await tester.tap(close);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(harness.map!.results, isEmpty);
    });

    testWidgets('«Еда» and «Парковки» send their own text, shown verbatim', (
      tester,
    ) async {
      final harness = await launch(tester);
      await category(tester, 'Еда');
      await answer(tester, harness, [synthetic(1)]);
      expect(
        textOf(tester, 'category-caption'),
        'По запросу «Еда» · показано 1 место',
      );
      await category(tester, 'Парковки');
      await answer(tester, harness, [synthetic(1), synthetic(2)]);
      expect(
        textOf(tester, 'category-caption'),
        'По запросу «Парковки» · показаны первые 2',
      );
      expect(harness.catalog.queries, ['Еда', 'Парковки']);
      expect(find.textContaining('Кафе'), findsNothing);
    });

    testWidgets('«Маршрут сюда» from a result uses its name and closes the '
        'results; «Поехать» returns only after the list closes', (
      tester,
    ) async {
      final harness = await launch(tester);
      await h.gps(tester);
      await category(tester, 'АЗС');
      await answer(tester, harness, [synthetic(1), synthetic(2)]);
      await tester.tap(find.byKey(const Key('category-result-1')));
      await tester.pumpAndSettle();
      await h.routeHere(tester);
      final b = harness.services.destinations.single;
      expect(b.toJson(), synthetic(2).point.toJson());
      expect(panel, findsNothing);
      expect(harness.map!.results, isEmpty);
      harness.services.routes.single.complete(CarRoute([h.start, b], 900, 120));
      await tester.pumpAndSettle();
      expect(find.text('Поехать'), findsOneWidget);
      await tester.tap(find.byKey(const Key('navigator-tab-1')));
      await tester.pumpAndSettle();
      expect(find.text('Синтетика 2 · тест'), findsOneWidget);
      await tester.tap(find.byKey(const Key('navigator-tab-0')));
      await tester.pumpAndSettle();

      await category(tester, 'Еда');
      expect(find.text('Поехать'), findsNothing);
      expect(harness.map!.geometry, [h.start, b]);
      await tapKey(tester, 'close-category');
      await tester.pumpAndSettle();
      expect(find.text('Поехать'), findsOneWidget);
      expect(harness.services.routes, hasLength(1));
    });

    testWidgets('system Back: card → list → closed results → app', (
      tester,
    ) async {
      final harness = await launch(tester);
      await category(tester, 'АЗС');
      await answer(tester, harness, [synthetic(1)]);
      await tester.tap(find.byKey(const Key('category-result-0')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(card, findsNothing);
      expect(panel, findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(harness.map!.results, isEmpty);
      expect(find.byType(MapGLScreen), findsOneWidget);
    });
  });

  group('C0 on small screens and with large text (UX10/UX22 rules)', () {
    for (final c in [
      (const Size(320, 568), 1.8),
      (const Size(320, 568), 2.0),
      (const Size(568, 320), 1.0),
      (const Size(844, 390), 1.0),
    ]) {
      testWidgets(
        '${c.$1} text ${c.$2}: no overflow, pinned X, rows reachable',
        (tester) async {
          tester.platformDispatcher.textScaleFactorTestValue = c.$2;
          addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
          final harness = await launch(tester, size: c.$1);
          await category(tester, 'Парковки');
          await answer(tester, harness, [
            for (var i = 0; i < 10; i++) synthetic(i),
          ]);
          expect(tester.takeException(), isNull);
          final close = find.byTooltip('Закрыть результаты');
          expect(close.hitTestable(), findsOneWidget);
          await tester.ensureVisible(
            find.byKey(const Key('category-result-9')),
          );
          await tester.pumpAndSettle();
          expect(close.hitTestable(), findsOneWidget);
          await tester.tap(find.byKey(const Key('category-result-9')));
          await tester.pumpAndSettle();
          expect(card, findsOneWidget);
          expect(tester.takeException(), isNull);
          await tester.tap(find.byTooltip('К результатам'));
          await tester.pumpAndSettle();
          await tester.tap(close);
          await tester.pumpAndSettle();
          expect(panel, findsNothing);
          expect(tester.takeException(), isNull);
        },
      );
    }
  });

  testWidgets('an active trip keeps «Завершить поездку» under a category', (
    tester,
  ) async {
    final harness = await launch(tester);
    await h.gps(tester);
    harness.tap(h.target);
    await tester.pump();
    await h.routeHere(tester);
    harness.services.routes.single.complete(
      const CarRoute([h.start, h.target], 300, 60),
    );
    await tester.pumpAndSettle();
    await tester.tap(find.text('Поехать'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('navigator-tab-0')));
    await tester.pumpAndSettle();
    await category(tester, 'АЗС');
    await answer(tester, harness, [synthetic(1)]);
    expect(find.text('Завершить поездку'), findsOneWidget);
    expect(harness.map!.geometry, [h.start, h.target]);

    await tester.tap(find.byKey(const Key('category-result-0')));
    await tester.pumpAndSettle();
    expect(find.text('Заменить текущую поездку?'), findsNothing);
    await h.routeHere(tester);
    await tester.pumpAndSettle();
    expect(find.text('Заменить текущую поездку?'), findsOneWidget);
    await tester.tap(find.text('Продолжить поездку'));
    await tester.pumpAndSettle();
    expect(harness.services.routes, hasLength(1));
    expect(find.text('Завершить поездку'), findsOneWidget);
  });

  group('UX02/A06 moving the map offers «Искать здесь» without a request', () {
    testWidgets('a user move shows «Искать здесь»; the next request uses the '
        'visible area', (tester) async {
      final harness = await launch(tester);
      await category(tester, 'АЗС');
      await answer(tester, harness, [synthetic(1)]);
      expect(harness.map!.fit, isNotNull);

      harness.camera(movedCamera, user: false);
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('category-search-here')), findsNothing);
      harness.camera(movedCamera);
      await tester.pumpAndSettle();
      expect(find.text('Искать здесь'), findsOneWidget);
      expect(harness.catalog.queries, hasLength(1));
      await tapKey(tester, 'category-search-here');
      expect(harness.catalog.queries, ['АЗС', 'АЗС']);
      final area = harness.catalog.areas.last!;
      expect(area.basis, SearchAreaBasis.visibleMap);
      expect(area.center.toJson(), moved.toJson());
      expect(textOf(tester, 'category-area'), area.label);
      expect(find.byKey(const Key('category-search-here')), findsNothing);
      final fit = harness.map!.fit;
      await answer(tester, harness, [synthetic(3)]);

      expect(harness.map!.fit, same(fit));
      expect(harness.catalog.queries, hasLength(2));
    });

    testWidgets('a zoom button is a deliberate move too', (tester) async {
      final harness = await launch(tester);
      await category(tester, 'Еда');
      await answer(tester, harness, [synthetic(1)]);
      await tester.tap(find.byTooltip('Отдалить карту'));
      await tester.pump();

      harness.camera(movedCamera, user: false);
      await tester.pumpAndSettle();
      expect(find.text('Искать здесь'), findsOneWidget);
      expect(harness.catalog.queries, ['Еда']);
    });

    testWidgets('area order on the screen: GPS, moved map, «Моя геопозиция»; '
        'the junction radius is untouched', (tester) async {
      final harness = await launch(tester);
      await category(tester, 'АЗС');
      expect(harness.catalog.areas.last!.basis, SearchAreaBasis.nearYou);
      expect(harness.catalog.areas.last!.center.toJson(), {
        'lat': 43.238,
        'lon': 76.944,
      });
      await answer(tester, harness, const []);
      await tapKey(tester, 'close-category');
      harness.camera(movedCamera);
      await tester.pump();
      await category(tester, 'АЗС');
      expect(harness.catalog.areas.last!.basis, SearchAreaBasis.visibleMap);
      expect(textOf(tester, 'category-area'), startsWith('В этой области'));
      await answer(tester, harness, const []);
      await tapKey(tester, 'close-category');
      await tester.tap(find.byTooltip('Моя геопозиция'));
      await tester.pumpAndSettle();
      await category(tester, 'АЗС');
      expect(harness.catalog.areas.last!.basis, SearchAreaBasis.nearYou);
      await answer(tester, harness, const []);
      expect(harness.map!.searchRadiusM, 250);
      expect(find.text('Радиус: 250 м'), findsNothing);
      await tapKey(tester, 'close-category');
      await tester.pumpAndSettle();
      expect(find.text('Радиус: 250 м'), findsOneWidget);
      expect(harness.services.radii, isEmpty);
    });

    testWidgets('denied GPS does not block the catalog: labelled city area', (
      tester,
    ) async {
      final harness = await launch(tester, failure: denied);
      await category(tester, 'АЗС');
      expect(harness.catalog.queries, ['АЗС']);
      expect(harness.catalog.areas.single!.basis, SearchAreaBasis.almaty);
      expect(
        textOf(tester, 'category-area'),
        'Алматы, без геопозиции · радиус 30 км',
      );
      await answer(tester, harness, [synthetic(1)]);
      await tester.tap(find.byKey(const Key('category-result-0')));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('place-card-distance')), findsNothing);
    });
  });

  group('UX01/A07 result states have an exit and no endless retry', () {
    testWidgets('loading can be cancelled; a late answer does not reopen', (
      tester,
    ) async {
      final harness = await launch(tester);
      await category(tester, 'АЗС');
      expect(find.byType(LinearProgressIndicator), findsWidgets);
      await tapKey(tester, 'category-cancel');
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      harness.catalog.answers.single.complete([synthetic(1)]);
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(harness.map!.results, isEmpty);
    });

    testWidgets('empty: «Изменить область» explains it and offers the city', (
      tester,
    ) async {
      final harness = await launch(tester);
      await category(tester, 'Парковки');
      await answer(tester, harness, const []);
      expect(
        textOf(tester, 'category-caption'),
        'По запросу «Парковки» · ничего не найдено',
      );
      expect(find.textContaining('Ничего не найдено'), findsOneWidget);
      await tapKey(tester, 'category-change-area');
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('category-area-hint')), findsOneWidget);
      expect(harness.catalog.queries, hasLength(1));
      await tapKey(tester, 'category-search-city');
      expect(harness.catalog.queries, ['Парковки', 'Парковки']);
      expect(harness.catalog.areas.last, same(SearchArea.almaty));
    });

    for (final code in ['network', 'timeout', 'invalid_response']) {
      testWidgets('$code: message and one retry with the same query and area', (
        tester,
      ) async {
        final harness = await launch(tester);
        await category(tester, 'АЗС');
        harness.catalog.answers.single.completeError(MapFailure(code));
        await tester.pumpAndSettle();
        expect(find.text(MapFailure(code).message), findsOneWidget);
        await tapKey(tester, 'category-retry');
        expect(harness.catalog.queries, ['АЗС', 'АЗС']);
        expect(
          harness.catalog.areas.last!.center.toJson(),
          harness.catalog.areas.first!.center.toJson(),
        );
        await answer(tester, harness, [synthetic(1)]);
        expect(panel, findsOneWidget);
        expect(harness.map!.results, hasLength(1));
      });
    }

    for (final code in ['search_access', 'search_key']) {
      testWidgets('$code: no retry is offered', (tester) async {
        final harness = await launch(tester);
        await category(tester, 'АЗС');
        harness.catalog.answers.single.completeError(MapFailure(code));
        await tester.pumpAndSettle();
        expect(find.text(MapFailure(code).message), findsOneWidget);
        expect(find.byKey(const Key('category-retry')), findsNothing);
        expect(
          find.byTooltip('Закрыть результаты').hitTestable(),
          findsOneWidget,
        );
        expect(harness.catalog.queries, hasLength(1));
      });
    }

    testWidgets('quota: the retry waits for the local minute', (tester) async {
      final harness = await launch(tester, failure: denied);
      await category(tester, 'АЗС');
      harness.catalog.answers.single.completeError(const MapFailure('quota'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('Повторить можно через минуту.'),
        findsOneWidget,
      );
      TextButton retry() => tester.widget<TextButton>(
        find.ancestor(
          of: find.text('Повторить'),
          matching: find.byWidgetPredicate((w) => w is TextButton),
        ),
      );
      expect(retry().onPressed, isNull);
      await tester.pump(const Duration(seconds: 61));
      expect(retry().onPressed, isNotNull);
      expect(find.textContaining('через минуту'), findsNothing);
      await tapKey(tester, 'category-retry');
      expect(harness.catalog.queries, ['АЗС', 'АЗС']);
    });

    testWidgets('offline: the catalog is unavailable, saved places stay', (
      tester,
    ) async {
      final store = PlacesStore();
      store.favorites.add(const SavedPlace('Офис · тест', h.target));
      final harness = await launch(tester, store: store);
      await category(tester, 'Еда');
      harness.catalog.answers.single.completeError(const MapFailure('offline'));
      await tester.pumpAndSettle();
      expect(
        find.textContaining('онлайн-каталог 2GIS недоступен'),
        findsOneWidget,
      );
      expect(find.byKey(const Key('category-retry')), findsOneWidget);
      await tapKey(tester, 'category-saved-0');
      await tester.pumpAndSettle();
      expect(
        cardTexts(tester),
        containsAll(<String>{
          'Офис · тест',
          'Источник: избранное на устройстве',
        }),
      );
      await tester.tap(find.byTooltip('Закрыть карточку'));
      await tester.pumpAndSettle();
      expect(panel, findsOneWidget);
      expect(harness.catalog.queries, ['Еда']);
    });

    testWidgets('A08 an older answer never replaces a newer request', (
      tester,
    ) async {
      final harness = await launch(tester);
      await category(tester, 'АЗС');
      await category(tester, 'Еда');
      expect(harness.catalog.queries, ['АЗС', 'Еда']);
      harness.catalog.answers.first.complete([synthetic(1), synthetic(2)]);
      await tester.pump();
      expect(textOf(tester, 'category-caption'), 'По запросу «Еда» · ищем…');
      expect(harness.map!.results, isEmpty);
      harness.catalog.answers.last.complete([synthetic(3)]);
      await tester.pumpAndSettle();
      expect(
        textOf(tester, 'category-caption'),
        'По запросу «Еда» · показано 1 место',
      );
      expect(harness.map!.results.single.toJson(), synthetic(3).point.toJson());

      await category(tester, 'АЗС');
      await tapKey(tester, 'close-category');
      await tester.pumpAndSettle();
      harness.catalog.answers.last.completeError(const MapFailure('network'));
      await tester.pumpAndSettle();
      expect(panel, findsNothing);
      expect(find.text(const MapFailure('network').message), findsNothing);
    });

    testWidgets('A08 a closed search sheet keeps no late answer; a new sheet '
        'shows only its own query and area', (tester) async {
      final harness = await launch(tester);
      await tester.tap(find.text('Куда едем?'));
      await tester.pumpAndSettle();
      await submit(tester, 'Абая');
      await closeSheet(tester);
      await tester.tap(find.text('Куда едем?'));
      await tester.pumpAndSettle();
      await submit(tester, 'Достык');
      harness.catalog.answers.first.complete([synthetic(1)]);
      await tester.pump();
      expect(find.text('Синтетика 1 · тест'), findsNothing);
      harness.catalog.answers.last.complete([synthetic(2)]);
      await tester.pumpAndSettle();
      expect(find.text('Результаты по запросу «Достык»'), findsOneWidget);
      expect(find.text('Синтетика 2 · тест'), findsOneWidget);

      expect(
        textOf(tester, 'place-results-area'),
        'Рядом с вами · радиус 30 км',
      );
      expect(harness.catalog.areas.last!.basis, SearchAreaBasis.nearYou);
      expect(panel, findsNothing);
    });
  });

  group('UX16 the search sheet knows why it was opened', () {
    testWidgets('titles follow the operation (spec §5.2)', (tester) async {
      await launch(tester);
      Future<void> expectTitle(
        Future<void> Function() open,
        String title,
      ) async {
        await open();
        await tester.pumpAndSettle();
        expect(sheetTitle(tester), title);
        await closeSheet(tester);
      }

      await expectTitle(
        () => tester.tap(find.text('Куда едем?')),
        'Поиск места',
      );
      await expectTitle(() => tester.tap(shortcut('Дом')), 'Адрес дома');
      await expectTitle(() => tester.tap(shortcut('Работа')), 'Адрес работы');
      await tester.tap(find.byKey(const Key('navigator-tab-1')));
      await tester.pumpAndSettle();
      await expectTitle(
        () => tester.tap(find.text('Моя геопозиция')),
        'Откуда поедем?',
      );
      await expectTitle(
        () => tester.tap(find.text('Выберите место')),
        'Куда поедем?',
      );
      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Избранные места'));
      await tester.pumpAndSettle();
      await expectTitle(() async {
        await tester.ensureVisible(find.text('Добавить адрес'));
        await tester.tap(find.text('Добавить адрес'));
      }, 'Добавить место');
      await tester.tap(find.byKey(const Key('navigator-tab-2')));
      await tester.pumpAndSettle();
      await expectTitle(() async {
        await tester.ensureVisible(find.text('Создать новый маршрут'));
        await tester.tap(find.text('Создать новый маршрут'));
      }, 'Куда поедем?');
    });

    testWidgets('a general search result opens card P0, without a route', (
      tester,
    ) async {
      final harness = await launch(tester);
      await tester.tap(find.text('Куда едем?'));
      await tester.pumpAndSettle();
      await submit(tester, 'Абая');
      harness.catalog.answers.single.complete([synthetic(4)]);
      await chooseResult(tester, 'Синтетика 4 · тест');
      expect(
        cardTexts(tester),
        containsAll(<String>{'Синтетика 4 · тест', 'Источник: поиск 2GIS'}),
      );
      expect(harness.map!.selected!.toJson(), synthetic(4).point.toJson());
      expect(harness.map!.destination, isNull);
      expect(harness.services.routes, isEmpty);

      await tester.tap(find.text('Куда едем?'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Выбрать на карте'));
      await tester.pumpAndSettle();
      expect(
        find.text('Нажмите на карту, чтобы выбрать место.'),
        findsOneWidget,
      );
      harness.tap(h.target);
      await tester.pumpAndSettle();
      expect(cardTexts(tester), contains('Точка на карте'));
      expect(harness.map!.selected, h.target);
      expect(harness.services.routes, isEmpty);

      await tester.tap(find.byTooltip('Закрыть карточку'));
      await tester.pumpAndSettle();
      await harness.store.savePlace(const SavedPlace('Офис · тест', h.target));
      await tester.tap(find.text('Куда едем?'));
      await tester.pumpAndSettle();
      await chooseResult(tester, 'Офис · тест');
      expect(cardTexts(tester), contains('Источник: избранное на устройстве'));
      expect(harness.services.routes, isEmpty);
    });

    testWidgets('home: the new address is confirmed; «Изменить» shows the '
        'current one and never adds a second home', (tester) async {
      final harness = await launch(tester);
      await tester.tap(shortcut('Дом'));
      await tester.pumpAndSettle();
      await submit(tester, 'Абая 1');
      harness.catalog.answers.single.complete([synthetic(1)]);
      await chooseResult(tester, 'Синтетика 1 · тест');
      expect(find.byKey(const Key('address-confirmation')), findsOneWidget);
      expect(textOf(tester, 'address-new'), 'Синтетика 1 · тест');
      expect(find.byKey(const Key('address-current')), findsNothing);

      expect(harness.store.favorites, isEmpty);
      await tester.tap(find.byKey(const Key('confirm-address')));
      await tester.pumpAndSettle();
      expect(harness.store.special('home')!.name, 'Синтетика 1 · тест');
      expect(find.text('Адрес дома сохранён.'), findsOneWidget);

      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Избранные места'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Изменить дом'));
      await tester.tap(find.text('Изменить дом'));
      await tester.pumpAndSettle();
      expect(sheetTitle(tester), 'Адрес дома');
      await submit(tester, 'Абая 2');
      harness.catalog.answers.last.complete([synthetic(2)]);
      await chooseResult(tester, 'Синтетика 2 · тест');
      expect(textOf(tester, 'address-new'), 'Синтетика 2 · тест');
      expect(textOf(tester, 'address-current'), 'Синтетика 1 · тест');
      expect(find.text('Текущий адрес будет заменён.'), findsOneWidget);
      expect(find.text('Заменить'), findsOneWidget);
      await tester.tap(find.text('Отмена'));
      await tester.pumpAndSettle();
      expect(harness.store.special('home')!.name, 'Синтетика 1 · тест');

      await tester.tap(find.byTooltip('Действия с адресом'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Изменить адрес'));
      await tester.pumpAndSettle();
      expect(sheetTitle(tester), 'Адрес дома');
      await submit(tester, 'Абая 2');
      harness.catalog.answers.last.complete([synthetic(2)]);
      await chooseResult(tester, 'Синтетика 2 · тест');
      await tester.tap(find.byKey(const Key('confirm-address')));
      await tester.pumpAndSettle();
      final homes = harness.store.favorites.where((p) => p.kind == 'home');
      expect(homes, hasLength(1));
      expect(homes.single.point.toJson(), synthetic(2).point.toJson());
      expect(harness.services.routes, isEmpty);
    });

    testWidgets('work from the map: confirmation, then one work address', (
      tester,
    ) async {
      final harness = await launch(tester);
      await tester.tap(shortcut('Работа'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Выбрать на карте'));
      await tester.pumpAndSettle();
      expect(
        find.text('Нажмите на карту, чтобы выбрать адрес работы.'),
        findsOneWidget,
      );
      harness.tap(h.target);
      await tester.pumpAndSettle();
      expect(find.text('Адрес работы'), findsOneWidget);
      expect(textOf(tester, 'address-new'), 'Точка на карте');
      expect(find.text(h.target.label), findsOneWidget);
      expect(harness.store.favorites, isEmpty);
      await tester.tap(find.byKey(const Key('confirm-address')));
      await tester.pumpAndSettle();
      expect(harness.store.special('work')!.point, h.target);
      expect(find.text('Адрес работы сохранён.'), findsOneWidget);
      expect(harness.services.routes, isEmpty);
    });

    testWidgets('«Добавить место»: name dialog shows the point, then saves', (
      tester,
    ) async {
      final harness = await launch(tester);
      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Избранные места'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Добавить адрес'));
      await tester.tap(find.text('Добавить адрес'));
      await tester.pumpAndSettle();
      await submit(tester, 'Абая 5');
      harness.catalog.answers.single.complete([synthetic(5)]);
      await chooseResult(tester, 'Синтетика 5 · тест');
      expect(find.text('Сохранить место'), findsOneWidget);
      expect(textOf(tester, 'name-dialog-details'), synthetic(5).point.label);
      await tester.tap(find.byKey(const Key('name-dialog-save')));
      await tester.pumpAndSettle();
      expect(harness.store.favorites.single.name, 'Синтетика 5 · тест');
      expect(
        find.text('«Синтетика 5 · тест» сохранено в избранном.'),
        findsOneWidget,
      );

      expect(find.text('Синтетика 5 · тест'), findsOneWidget);
      expect(tester.widget<NavigatorTabs>(find.byType(NavigatorTabs)).index, 3);
    });

    testWidgets('A11 home → map pick → other tab → Back: nothing saved, the '
        'route kept, the context not reused', (tester) async {
      final harness = await launch(tester);
      await h.gps(tester);
      harness.tap(h.target);
      await tester.pump();
      await h.routeHere(tester);
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 300, 60),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Избранные места'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Указать дом'));
      await tester.tap(find.text('Указать дом'));
      await tester.pumpAndSettle();
      expect(sheetTitle(tester), 'Адрес дома');
      await tester.tap(find.text('Выбрать на карте'));
      await tester.pumpAndSettle();
      expect(
        find.text('Нажмите на карту, чтобы выбрать адрес дома.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('navigator-tab-2')));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(tester.widget<NavigatorTabs>(find.byType(NavigatorTabs)).index, 0);
      expect(find.byKey(const Key('map-pick-instruction')), findsNothing);
      harness.tap(other);
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('address-confirmation')), findsNothing);
      expect(card, findsOneWidget);
      expect(harness.store.favorites, isEmpty);
      expect(harness.map!.destination, h.target);
      expect(harness.map!.geometry, [h.start, h.target]);
      expect(harness.services.routes, hasLength(1));

      await tester.tap(find.byTooltip('Закрыть карточку'));
      await tester.pumpAndSettle();
      await tester.tap(shortcut('Дом'));
      await tester.pumpAndSettle();
      expect(sheetTitle(tester), 'Адрес дома');
      await tester.tap(find.text('Выбрать на карте'));
      await tester.pumpAndSettle();
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('map-pick-instruction')), findsNothing);
      expect(harness.store.favorites, isEmpty);
      expect(harness.map!.geometry, [h.start, h.target]);
    });
  });
}

const other = GeoPoint(lat: 43.2401, lon: 76.9472);
