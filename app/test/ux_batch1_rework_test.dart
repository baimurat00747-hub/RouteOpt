


import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/mapgl_screen.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';
import 'package:traffic_router/features/mapgl/offline_areas_sheet.dart';
import 'package:traffic_router/features/mapgl/osm_intersections.dart';
import 'package:traffic_router/features/mapgl/place_search.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

import 'lane_guidance_test.dart' show cross;
import 'map_screen_test.dart' as h;
import 'map_services_test.dart' show osmFixture;
import 'ux_batch1_test.dart' show FakeSearch;

const manualStart = GeoPoint(lat: 43.2352, lon: 76.9391);

Finder get verticalScroll => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .last;


class AppExits {
  AppExits(WidgetTester tester) {
    final messenger = tester.binding.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'SystemNavigator.pop') count++;
      return null;
    });
    addTearDown(
      () => messenger.setMockMethodCallHandler(SystemChannels.platform, null),
    );
  }
  int count = 0;
}

void setScreen(
  WidgetTester tester,
  Size size, {
  double keyboard = 0,
  double scale = 1,
}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  tester.view.viewInsets = FakeViewPadding(bottom: keyboard);
  tester.platformDispatcher.textScaleFactorTestValue = scale;
  addTearDown(tester.view.reset);
  addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
}


Future<List<Object?>> openModal(WidgetTester tester, Widget sheet) async {
  final results = <Object?>[];
  await tester.pumpWidget(
    MaterialApp(
      theme: NavigatorColors.theme,
      home: Builder(
        builder: (context) => Scaffold(
          body: Center(
            child: TextButton(
              onPressed: () async => results.add(
                await showModalBottomSheet<Object>(
                  context: context,
                  isScrollControlled: true,
                  useSafeArea: true,
                  builder: (_) => sheet,
                ),
              ),
              child: const Text('open'),
            ),
          ),
        ),
      ),
    ),
  );
  await tester.tap(find.text('open'));
  await tester.pumpAndSettle();
  return results;
}


RoadPackage syntheticArea() => buildDownloadedRoadPackage(
  (
    utf8.encode(jsonEncode(osmFixture())),
    const RoadBounds(43.22, 76.92, 43.26, 76.97),
    DateTime.utc(2026, 10, 14, 18),
  ),
  sourceId: 'osm',
  endpointId: 'test',
  acquisitionProfile: 'roads-v1',
  normalizerVersion: 'test-v1',
);

Future<RoadPackageStore> areaStore(WidgetTester tester) async {
  final store = RoadPackageStore.inMemory();
  addTearDown(store.dispose);
  await tester.runAsync(() => store.install(syntheticArea()));
  return store;
}


class FailOnceFinishStore extends h.MemoryJourneyStore {
  int attempts = 0;
  @override
  Future<void> finish(JourneyRecord record) async {
    if (++attempts == 1) throw const JourneyPersistenceException();
    await super.finish(record);
  }
}


class GatedPlaceStore extends h.MemoryJourneyStore {
  GatedPlaceStore({this.error});
  final String? error;
  final gate = Completer<void>();
  @override
  Future<void> savePlace(SavedPlace place) async {
    await gate.future;
    favorites.insert(0, place);
    storageError = error;
    notifyListeners();
  }
}

Future<({MapGLView? Function() map, h.FakeServices services})> screen(
  WidgetTester tester,
  JourneyStore store, {
  RoadPackageStore? roads,
}) async {
  final services = h.FakeServices(), location = h.FakeLocation();
  addTearDown(location.updates.close);
  addTearDown(store.dispose);
  MapGLView? map;
  await tester.pumpWidget(
    MaterialApp(
      theme: NavigatorColors.theme,
      home: MapGLScreen(
        store: store,
        roadStore: roads ?? RoadPackageStore.inMemory(),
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
  return (map: () => map, services: services);
}

Future<void> collapse(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Свернуть панель'));
  await tester.pumpAndSettle();
  expect(find.byTooltip('Развернуть панель'), findsOneWidget);
}

Finder note(String text) => find.descendant(
  of: find.byKey(const Key('map-journey-panel')),
  matching: find.textContaining(text),
);

void main() {
  group('F-01 search sheet in a modal sheet with a keyboard', () {
    for (final c in [
      (const Size(844, 390), 200.0, 1.0),
      (const Size(640, 360), 180.0, 1.0),
      (const Size(320, 640), 260.0, 1.8),
    ]) {
      testWidgets('${c.$1} keyboard ${c.$2} text ${c.$3}: no overflow, '
          'X, «Найти» and «Выбрать на карте» reachable', (tester) async {
        setScreen(tester, c.$1, keyboard: c.$2, scale: c.$3);
        final search = FakeSearch();
        final results = await openModal(
          tester,
          PlaceSearchSheet(search: search, favorites: const []),
        );
        expect(tester.takeException(), isNull);
        expect(find.byTooltip('Закрыть поиск').hitTestable(), findsOneWidget);
        expect(find.byTooltip('Найти').hitTestable(), findsOneWidget);
        expect(find.text('Выбрать на карте').hitTestable(), findsOneWidget);
        await tester.enterText(find.byType(TextField), 'АЗС');
        await tester.tap(find.byTooltip('Найти'));
        await tester.pump();
        expect(search.queries, ['АЗС']);
        search.answers.single.complete([
          for (var i = 0; i < 8; i++) SavedPlace('Синтетика $i', h.target),
        ]);
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);

        await tester.drag(verticalScroll, const Offset(0, -400));
        await tester.pumpAndSettle();
        expect(find.byTooltip('Закрыть поиск').hitTestable(), findsOneWidget);
        await tester.drag(verticalScroll, const Offset(0, 800));
        await tester.pumpAndSettle();
        await tester.tap(find.text('Выбрать на карте'));
        await tester.pumpAndSettle();
        expect(results, ['map']);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('F-02 storage sheet with large text on a small phone', () {
    for (final c in [
      (const Size(320, 568), 1.8),
      (const Size(320, 568), 2.0),
      (const Size(568, 320), 2.0),
    ]) {
      testWidgets('${c.$1} text ${c.$2}: no overflow; X and «Показать область» '
          'reachable', (tester) async {
        setScreen(tester, c.$1, scale: c.$2);
        final roads = await areaStore(tester);
        final shown = <RoadPackage>[];
        final results = await openModal(
          tester,
          OfflineAreasSheet(
            store: roads,
            radiusM: 250,
            onShow: shown.add,
            onSave: () async {},
          ),
        );
        expect(tester.takeException(), isNull);
        expect(find.byTooltip('Закрыть данные').hitTestable(), findsOneWidget);
        await tester.scrollUntilVisible(
          find.text('Показать область').hitTestable(),
          120,
          scrollable: verticalScroll,
        );
        await tester.tap(find.text('Показать область'));
        await tester.pump();
        expect(shown, [roads.packages.single]);
        expect(find.byTooltip('Закрыть данные').hitTestable(), findsOneWidget);

        await tester.tap(find.byTooltip('Закрыть данные'));
        await tester.pumpAndSettle();
        expect(find.byType(OfflineAreasSheet), findsNothing);
        expect(results, [null]);
        expect(tester.takeException(), isNull);
      });
    }
  });

  testWidgets('F-07 area removal names the area, defaults to keep, then '
      'removes only after confirmation', (tester) async {
    final roads = await areaStore(tester);
    await openModal(
      tester,
      OfflineAreasSheet(
        store: roads,
        radiusM: 250,
        onShow: (_) {},
        onSave: () async {},
      ),
    );
    final name = roads.packages.single.name;
    await tester.ensureVisible(find.text('Удалить'));
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    expect(find.text('Удалить область?'), findsOneWidget);
    expect(find.textContaining('«$name»'), findsOneWidget);
    expect(
      find.textContaining('перестанут работать без интернета'),
      findsOneWidget,
    );
    await tester.tap(find.text('Оставить'));
    await tester.pumpAndSettle();
    expect(roads.packages, hasLength(1));
    expect(find.byType(OfflineAreasSheet), findsOneWidget);
    await tester.tap(find.text('Удалить'));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('confirm-removal')));


    for (
      var i = 0;
      i < 100 && find.text('Область удалена.').evaluate().isEmpty;
      i++
    ) {
      await tester.runAsync(
        () => Future<void>.delayed(const Duration(milliseconds: 10)),
      );
      await tester.pump(const Duration(milliseconds: 50));
    }
    expect(roads.packages, isEmpty);
    expect(find.text('Область удалена.'), findsOneWidget);
    expect(find.text('Показать область'), findsNothing);
  });

  group('F-04 a collapsed panel keeps errors, warnings and their actions', () {
    testWidgets('a refused stale start shows why and offers the replan', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 150, 30),
      );
      await tester.pumpAndSettle();
      await collapse(tester);
      harness.now = harness.now.add(const Duration(minutes: 11));
      await tester.tap(find.text('Поехать'));
      await tester.pumpAndSettle();
      expect(find.text('Завершить поездку'), findsNothing);
      expect(note('Маршрут устарел').hitTestable(), findsOneWidget);
      final replan = find.text('Перестроить от текущей геопозиции');
      expect(replan.hitTestable(), findsOneWidget);

      expect(find.byTooltip('Развернуть панель'), findsOneWidget);
      await tester.tap(replan);
      await tester.pump();
      expect(harness.services.routes, hasLength(2));
      expect(harness.services.origins.last, h.start);
    });

    testWidgets('a failed route request keeps B and offers a retry', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await collapse(tester);


      await harness.routeTo(tester, h.target);
      final failure = const MapFailure('network').message;
      harness.services.routes.single.completeError(const MapFailure('network'));
      await tester.pumpAndSettle();
      expect(find.byTooltip('Развернуть панель'), findsOneWidget);
      expect(find.text(failure).hitTestable(), findsOneWidget);
      expect(harness.map!.destination, h.target);
      final retry = find.byKey(const Key('retry-route'));
      expect(retry.hitTestable(), findsOneWidget);
      await tester.tap(retry);
      await tester.pump();
      expect(harness.services.destinations, [h.target, h.target]);
      harness.services.routes.last.completeError(const MapFailure('network'));
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Развернуть панель'));
      await tester.pumpAndSettle();
      expect(find.text(failure).hitTestable(), findsOneWidget);
      await tester.ensureVisible(retry);
      await tester.tap(retry);
      await tester.pump();
      expect(harness.services.destinations, hasLength(3));
      harness.services.routes.last.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      expect(retry, findsNothing);
      expect(harness.map!.geometry, [h.start, h.target]);
    });

    testWidgets('a failed trip save is visible and can be retried', (
      tester,
    ) async {
      final store = FailOnceFinishStore();
      final app = await screen(tester, store);
      app.map()!.onEvent(const MapEvent('tap', point: h.target));
      await tester.pump();
      await h.routeHere(tester);
      app.services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.text('Поехать'));
      await tester.pumpAndSettle();
      await collapse(tester);
      await tester.tap(find.text('Завершить поездку'));
      await tester.pumpAndSettle();
      expect(store.attempts, 1);
      expect(
        note('Не удалось сохранить поездку').hitTestable(),
        findsOneWidget,
      );
      expect(find.byTooltip('Развернуть панель'), findsOneWidget);
      expect(find.text('Завершить поездку').hitTestable(), findsOneWidget);
      expect(app.map()!.geometry, [h.start, h.target]);
      await tester.tap(find.text('Завершить поездку'));
      await tester.pumpAndSettle();
      expect(store.attempts, 2);
      expect(store.history, hasLength(1));
    });

    testWidgets('an approximate GPS fix stays noted while collapsed', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      await collapse(tester);
      harness.location.updates.add(
        GeoFix(point: h.start, accuracyM: 80, timestamp: DateTime.now()),
      );
      await tester.pump();
      expect(note('Геопозиция приблизительная').hitTestable(), findsOneWidget);
      expect(
        tester
            .widget<Text>(find.byKey(const Key('journey-panel-summary')))
            .data,
        '3 мин · 1.2 км · оценка 2GIS',
      );
    });

    testWidgets('T-005 GPS wait keeps the manual start actions', (
      tester,
    ) async {
      final harness = await h.launch(
        tester,
        failure: const LocationFailure('denied_forever'),
      );
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      await tester.pumpAndSettle();
      await collapse(tester);
      expect(
        find.text('Начало маршрута: ожидаем GPS').hitTestable(),
        findsOneWidget,
      );
      expect(find.text('Выбрать начало поиском').hitTestable(), findsOneWidget);
      final onMap = find.text('Выбрать начало на карте');
      expect(onMap.hitTestable(), findsOneWidget);

      expect(note('в настройках приложения').evaluate().isNotEmpty, isTrue);
      final settings = find.descendant(
        of: find.byKey(const Key('map-journey-panel')),
        matching: find.text('Настройки GPS'),
      );
      await tester.ensureVisible(settings);
      await tester.tap(settings);
      await tester.pump();
      expect(
        harness.location.settingsOpened,
        LocationSettingsTarget.appPermission,
      );
      await tester.ensureVisible(onMap);
      await tester.tap(onMap);
      await tester.pumpAndSettle();
      expect(
        tester.widget<Text>(find.byKey(const Key('map-pick-instruction'))).data,
        'Нажмите на карту, чтобы выбрать начало маршрута.',
      );
      expect(harness.services.routes, isEmpty);
      expect(harness.map!.destination, h.target);
    });

    testWidgets('a scan result keeps «Схемы» while collapsed', (tester) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      harness.services.finds.single.complete([h.junction]);
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Закрыть схемы'));
      await tester.pumpAndSettle();
      await collapse(tester);
      expect(note('Перекрёстков: 1').hitTestable(), findsOneWidget);
      final schemes = find.descendant(
        of: find.byKey(const Key('map-journey-panel')),
        matching: find.text('Схемы'),
      );
      expect(schemes.hitTestable(), findsOneWidget);
      await tester.tap(schemes);
      await tester.pumpAndSettle();
      expect(find.byType(DraggableScrollableSheet), findsOneWidget);
    });

    testWidgets('a start refusal disappears once the trip starts', (
      tester,
    ) async {
      final harness = await h.launch(
        tester,
        failure: const LocationFailure('unavailable'),
      );
      await tester.pumpAndSettle();
      harness.tap(manualStart);
      await tester.pump();
      await h.placeAction(tester, 'Отсюда');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-0')));
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      harness.services.routes.single.complete(
        const CarRoute([manualStart, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      await collapse(tester);
      await tester.tap(find.text('Поехать'));

      await tester.runAsync(() => Future<void>.delayed(Duration.zero));
      await tester.pumpAndSettle();
      expect(note('нужна точная геопозиция').hitTestable(), findsOneWidget);

      harness.location.updates.add(h.fix(point: manualStart));
      await tester.pump();
      await tester.tap(find.text('Поехать'));
      await tester.pumpAndSettle();
      expect(find.text('Завершить поездку'), findsOneWidget);
      expect(note('нужна точная геопозиция'), findsNothing);
    });
  });

  group('F-03 collapsed panel with large text', () {
    for (final scale in [1.8, 2.0]) {
      testWidgets('text $scale: no overflow and the trip action works', (
        tester,
      ) async {
        setScreen(tester, const Size(320, 640), scale: scale);
        final harness = await h.launch(tester);
        await tester.pumpAndSettle();
        await harness.routeTo(tester, h.target);
        harness.services.routes.single.complete(
          const CarRoute([h.start, h.target], 1200, 180),
        );
        await tester.pumpAndSettle();
        await collapse(tester);
        expect(tester.takeException(), isNull);
        expect(find.text('Поехать').hitTestable(), findsOneWidget);

        harness.now = harness.now.add(const Duration(minutes: 11));
        await tester.tap(find.text('Поехать'));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
        expect(find.text('Поехать').hitTestable(), findsOneWidget);
        final replan = find.descendant(
          of: find.byKey(const Key('map-journey-panel')),
          matching: find.widgetWithText(
            TextButton,
            'Перестроить от текущей геопозиции',
          ),
        );
        await tester.ensureVisible(replan);
        await tester.pumpAndSettle();


        await tester.tapAt(
          tester.getRect(replan).topCenter + const Offset(0, 8),
        );
        await tester.pump();
        expect(harness.services.routes, hasLength(2));
        harness.services.routes.last.complete(
          const CarRoute([h.start, h.target], 1200, 180),
        );
        await tester.pumpAndSettle();
        expect(find.byTooltip('Развернуть панель'), findsOneWidget);
        await tester.tap(find.text('Поехать'));
        await tester.pumpAndSettle();

        expect(find.text('Завершить поездку').hitTestable(), findsOneWidget);
        expect(tester.takeException(), isNull);
      });
    }
  });

  group('F-05 system Back closes map layers before leaving the app', () {
    testWidgets('saved-area preview (M3)', (tester) async {
      tester.view.physicalSize = const Size(430, 932);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final exits = AppExits(tester);
      final directory = Directory.systemTemp.createTempSync('t001r-');
      addTearDown(() => directory.deleteSync(recursive: true));
      final roads = RoadPackageStore(
        directory: () async => directory,
        bundle: () =>
            File('assets/offline/almaty-pilot.roads.json').readAsBytes(),
      );
      await tester.runAsync(roads.load);
      addTearDown(roads.dispose);
      final app = await screen(tester, h.MemoryJourneyStore(), roads: roads);
      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Настройки'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Данные на устройстве'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Показать область'));
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('saved-area-preview')), findsOneWidget);
      expect(app.map()!.areaBounds, hasLength(2));
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits.count, 0);
      expect(find.byKey(const Key('saved-area-preview')), findsNothing);
      expect(app.map()!.areaBounds, isEmpty);
      expect(tester.widget<NavigatorTabs>(find.byType(NavigatorTabs)).index, 0);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(exits.count, 1);
    });

    for (final withRoute in [false, true]) {
      testWidgets('selected approach (M2), route=$withRoute', (tester) async {
        final exits = AppExits(tester);
        final harness = await h.launch(tester);
        await tester.pumpAndSettle();
        if (withRoute) {
          await harness.routeTo(tester, h.target);
          harness.services.routes.single.complete(
            const CarRoute([h.start, h.target, h.start], 1200, 180),
          );
          await tester.pumpAndSettle();
        }
        await tester.tap(find.byTooltip('Перекрёстки рядом'));
        await tester.pump();
        harness.services.finds.single.complete([h.junction]);
        await tester.pumpAndSettle();
        await tester.tap(find.text('1. Synthetic junction'));
        await tester.pumpAndSettle();
        final close = withRoute ? 'Вернуться к маршруту' : 'Закрыть схему';
        expect(find.text(close), findsOneWidget);
        expect(harness.map!.geometry, h.junction.approach);
        await tester.binding.handlePopRoute();
        await tester.pumpAndSettle();
        expect(exits.count, 0);
        expect(find.text(close), findsNothing);

        expect(harness.map!.intersections, hasLength(1));
        expect(
          harness.map!.geometry,
          withRoute ? [h.start, h.target, h.start] : isEmpty,
        );
      });
    }
  });

  testWidgets('F-07 clipboard failure is reported and can be retried', (
    tester,
  ) async {
    var fail = true;
    String? copied;
    tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
      SystemChannels.platform,
      (call) async {
        if (call.method == 'Clipboard.setData') {
          if (fail) throw PlatformException(code: 'denied');
          copied = (call.arguments as Map)['text'] as String;
        }
        return null;
      },
    );
    addTearDown(
      () => tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
        SystemChannels.platform,
        null,
      ),
    );
    final harness = await h.launch(tester);
    await h.gps(tester);
    await tester.tap(find.byTooltip('Перекрёстки рядом'));
    await tester.pump();
    final junction = OsmRoadIndex({
      'elements': cross(),
    }).nearby(const GeoPoint(lat: 43, lon: 76), 90, 250).single;
    harness.services.finds.single.complete([junction]);
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Полосы').hitTestable(),
      120,
      scrollable: verticalScroll,
    );
    await tester.tap(find.text('Полосы').hitTestable());
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Технические данные'),
      180,
      scrollable: verticalScroll,
    );
    await tester.tap(find.text('Технические данные'));
    await tester.pumpAndSettle();
    await tester.scrollUntilVisible(
      find.text('Скопировать JSON').hitTestable(),
      180,
      scrollable: verticalScroll,
    );
    await tester.tap(find.text('Скопировать JSON').hitTestable());
    await tester.pumpAndSettle();
    expect(tester.takeException(), isNull);
    expect(copied, isNull);
    final retry = find.text('Не удалось скопировать. Повторить');
    expect(retry, findsOneWidget);
    expect(find.text('JSON скопирован'), findsNothing);
    fail = false;
    await tester.tap(retry.hitTestable());
    await tester.pumpAndSettle();
    expect(jsonDecode(copied!)['approaches'], hasLength(4));
    expect(find.text('JSON скопирован'), findsOneWidget);
    expect(retry, findsNothing);
  });

  group('F-07 «Сохранить» on the map: name dialog, then the stored result', () {
    for (final error in [null, 'Не удалось сохранить место на устройстве.']) {
      testWidgets('write ${error == null ? 'succeeds' : 'fails'}', (
        tester,
      ) async {
        final store = GatedPlaceStore(error: error);
        final app = await screen(tester, store);
        app.map()!.onEvent(const MapEvent('tap', point: h.target));
        await tester.pump();
        await h.placeAction(tester, 'Сохранить');
        await tester.pumpAndSettle();
        expect(find.text('Сохранить место'), findsOneWidget);
        await tester.enterText(find.byType(TextField), '  Офис ');
        await tester.pump();
        await tester.tap(find.byKey(const Key('name-dialog-save')));
        await tester.pumpAndSettle();

        expect(find.text('Сохранить место'), findsNothing);
        expect(find.byType(SnackBar), findsNothing);
        store.gate.complete();
        await tester.pumpAndSettle();
        expect(store.favorites.single.name, 'Офис');
        expect(store.favorites.single.point, h.target);
        expect(
          find.text(error ?? '«Офис» сохранено в избранном.'),
          findsOneWidget,
        );
        if (error != null) {
          expect(find.text('«Офис» сохранено в избранном.'), findsNothing);
        }
        expect(app.services.routes, isEmpty);
      });
    }
  });

  group('F-08 only a GPS-based request depends on GPS', () {
    testWidgets('a manual start keeps its request when GPS is lost', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      harness.tap(manualStart);
      await tester.pump();
      await h.placeAction(tester, 'Отсюда');
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-0')));
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      expect(harness.services.origins.single, manualStart);
      harness.location.updates.addError(StateError('gps lost'));
      await tester.pump();
      expect(find.textContaining('Расчёт маршрута прерван'), findsNothing);
      harness.services.routes.single.complete(
        const CarRoute([manualStart, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      expect(harness.map!.geometry, [manualStart, h.target]);
      expect(find.textContaining('оценка 2GIS'), findsOneWidget);
    });

    testWidgets('a GPS start is abandoned with the exact reason', (
      tester,
    ) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      await harness.routeTo(tester, h.target);
      await tester.pump();
      harness.location.updates.addError(StateError('gps lost'));
      await tester.pump();
      expect(
        find.text(
          'Расчёт маршрута прерван: геопозиция устарела или недоступна. '
          'Выберите место ещё раз.',
        ),
        findsOneWidget,
      );
      harness.services.routes.single.complete(
        const CarRoute([h.start, h.target], 1200, 180),
      );
      await tester.pumpAndSettle();
      expect(harness.map!.geometry, isEmpty);
    });
  });
}
