import 'dart:io';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/journey_pages.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';
import 'package:traffic_router/features/mapgl/place_search.dart';
import 'map_screen_test.dart' as h;
import 'lane_guidance_test.dart' show cross;
import 'package:traffic_router/features/mapgl/osm_intersections.dart';
import 'package:traffic_router/features/mapgl/offline_areas_sheet.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

const capture = bool.fromEnvironment('CAPTURE_PREVIEWS');
Finder get verticalScroll => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .last;

const captureKey = Key('navigator-preview');

void main() {
  setUpAll(() async {
    final body = FontLoader('RouteBody')
      ..addFont(rootBundle.load('assets/fonts/Roboto-Regular.ttf'));
    final icons = FontLoader('MaterialIcons')
      ..addFont(rootBundle.load('fonts/MaterialIcons-Regular.otf'));
    await body.load();
    await icons.load();
  });

  testWidgets(
    'small phone and keyboard keep search and map selection accessible at large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.view.viewInsets = const FakeViewPadding(bottom: 260);
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      var requests = 0;
      final search = PlaceSearch(
        client: MockClient((_) async {
          requests++;
          throw StateError('No live calls');
        }),
      );
      addTearDown(search.close);
      await tester.pumpWidget(
        MaterialApp(
          theme: NavigatorColors.theme,
          home: Scaffold(
            body: Align(
              alignment: Alignment.bottomCenter,
              child: PlaceSearchSheet(
                search: search,
                favorites: const [],
                initialQuery: 'Алматы',
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.byTooltip('Найти').hitTestable(),
        100,
        scrollable: verticalScroll,
      );
      expect(find.byTooltip('Найти').hitTestable(), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Выбрать на карте').hitTestable(),
        100,
        scrollable: verticalScroll,
      );
      expect(find.text('Выбрать на карте').hitTestable(), findsOneWidget);
      expect(requests, 0);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'history and favorites render user records and preserve route actions with large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final store = h.MemoryJourneyStore();
      addTearDown(store.dispose);
      const place = SavedPlace(
        'Синтетический адрес для проверки длинной строки',
        h.target,
      );
      store.history.add(
        JourneyRecord(place, DateTime.utc(2026, 11, 5), 1200, 180),
      );
      store.favorites.add(place);
      SavedPlace? selected;
      await tester.pumpWidget(
        MaterialApp(
          theme: NavigatorColors.theme,
          home: Scaffold(
            body: JourneyHistory(
              store: store,
              onOpenPlace: (v) => selected = v,
              onNewRoute: () {},
            ),
          ),
        ),
      );
      await tester.scrollUntilVisible(
        find.byTooltip('Снова сюда').hitTestable(),
        160,
        scrollable: verticalScroll,
      );
      await tester.tap(find.byTooltip('Снова сюда'));
      expect(selected, same(place));
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(
        MaterialApp(
          theme: NavigatorColors.theme,
          home: Scaffold(
            body: JourneyProfile(
              store: store,
              onOpenPlace: (v) => selected = v,
              onAddPlace: (_) {},
            ),
          ),
        ),
      );
      await tester.scrollUntilVisible(
        find.text('Избранные места').hitTestable(),
        160,
        scrollable: verticalScroll,
      );
      await tester.tap(find.text('Избранные места'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text(place.name).hitTestable(),
        120,
        scrollable: verticalScroll,
      );
      selected = null;
      await tester.tap(find.text(place.name));
      expect(selected, same(place));
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'large text keeps the search, GPS and trip action reachable without overlay collisions',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.view.reset);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final harness = await h.launch(tester);
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-1')));
      await tester.pumpAndSettle();
      expect(find.text('Начать поездку').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Моя геопозиция').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomLeft(find.byKey(const Key('map-search-panel'))).dy,
        lessThanOrEqualTo(
          tester.getTopLeft(find.byKey(const Key('map-controls'))).dy,
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'short landscape keeps map controls and the trip action separate',
    (tester) async {
      tester.view.physicalSize = const Size(568, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final harness = await h.launch(tester);
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      expect(find.text('Поехать').hitTestable(), findsOneWidget);
      expect(find.byTooltip('Моя геопозиция').hitTestable(), findsOneWidget);
      expect(
        tester.getBottomRight(find.byKey(const Key('map-controls'))).dx,
        lessThan(
          tester.getTopLeft(find.byKey(const Key('map-journey-panel'))).dx,
        ),
      );
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'native widget visual review covers map, trip, history, profile, settings and search',
    (tester) async {
      tester.view.physicalSize = const Size(390, 844);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final harness = h.Harness();
      addTearDown(harness.location.updates.close);
      addTearDown(harness.store.dispose);
      await tester.pumpWidget(
        RepaintBoundary(key: captureKey, child: harness.widget),
      );
      harness.map!.onEvent(const MapEvent('ready'));
      await tester.pumpAndSettle();
      await snapshot(tester, 'map');
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-1')));
      await tester.pumpAndSettle();
      expect(find.text('Начать поездку').hitTestable(), findsOneWidget);
      await snapshot(tester, 'trip');
      await tester.tap(find.byKey(const Key('navigator-tab-2')));
      await tester.pumpAndSettle();
      await snapshot(tester, 'history-empty');
      harness.store.history.add(
        JourneyRecord(
          const SavedPlace('Синтетическая поездка · тест', h.target),
          DateTime.utc(2026, 11, 5),
          1200,
          180,
        ),
      );
      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      await snapshot(tester, 'profile');
      harness.store.favorites.add(
        const SavedPlace('Синтетический адрес · тест', h.target),
      );
      await tester.tap(find.text('Избранные места'));
      await tester.pumpAndSettle();
      await snapshot(tester, 'favorites');
      await tester.tap(find.byTooltip('Назад в профиль'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      await snapshot(tester, 'settings');
      await tester.tap(find.byKey(const Key('navigator-tab-2')));
      await tester.pumpAndSettle();
      await snapshot(tester, 'history-record');
      await tester.tap(find.byKey(const Key('navigator-tab-0')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Куда едем?'));
      await tester.pumpAndSettle();
      await snapshot(tester, 'search');
      Navigator.of(tester.element(find.text('Выбрать на карте'))).pop();
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      final fixture = OsmRoadIndex({
        'elements': cross(),
      }).nearby(const GeoPoint(lat: 43, lon: 76), 90, 250).single;
      harness.services.finds.single.complete([fixture]);
      await tester.pumpAndSettle();
      await snapshot(tester, 'junctions');
      await tester.scrollUntilVisible(
        find.text('Полосы').hitTestable(),
        160,
        scrollable: verticalScroll,
      );
      await snapshot(tester, 'junction-card');
      await tester.tap(find.text('Полосы'));
      await tester.pumpAndSettle();
      await snapshot(tester, 'lane-sheet');
      await tester.scrollUntilVisible(
        find.textContaining('Ваш подъезд ·').hitTestable(),
        160,
        scrollable: verticalScroll,
      );
      await snapshot(tester, 'lanes');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
      final roads = RoadPackageStore.inMemory();
      addTearDown(roads.dispose);
      await tester.pumpWidget(
        RepaintBoundary(
          key: captureKey,
          child: MaterialApp(
            debugShowCheckedModeBanner: false,
            theme: NavigatorColors.theme,
            home: Scaffold(
              body: OfflineAreasSheet(
                store: roads,
                onShow: (_) {},
                onSave: () async {},
                radiusM: 250,
              ),
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();
      await snapshot(tester, 'storage');
      expect(tester.takeException(), isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );
}

Future<void> snapshot(WidgetTester tester, String name) async {
  if (!capture) return;
  await tester.pumpAndSettle();
  await tester.runAsync(() async {
    final boundary = tester.renderObject<RenderRepaintBoundary>(
      find.byKey(captureKey),
    );
    final image = await boundary.toImage(pixelRatio: 2);
    final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
    final directory = await Directory(
      '${Directory.systemTemp.path}/unslop-native-preview',
    ).create(recursive: true);
    await File(
      '${directory.path}/$name.png',
    ).writeAsBytes(bytes!.buffer.asUint8List());
    image.dispose();
  });
}
