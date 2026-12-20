import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/cupertino.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/mapgl_screen.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart';
import 'package:traffic_router/features/mapgl/osm_intersections.dart';
import 'package:traffic_router/features/mapgl/optimizer_route_client.dart';
import 'package:traffic_router/features/mapgl/lane_panel.dart';
import 'lane_guidance_test.dart' show cross;
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';

const start = GeoPoint(lat: 43.238, lon: 76.944);
const target = GeoPoint(lat: 43.239, lon: 76.945);
GeoFix fix({GeoPoint point = start}) =>
    GeoFix(point: point, accuracyM: 5, timestamp: DateTime.now());
final junction = Junction(
  id: 'test',
  location: target,
  names: 'Synthetic junction',
  distanceM: 150,
  approach: [start, target],
  angles: [0, 90, 180, 270],
  signs: [],
);

class FakeServices implements MapServices {
  final routes = <Completer<CarRoute>>[];
  final radii = <double>[];
  final finds = <Completer<List<Junction>>>[];
  final destinations = <GeoPoint>[];
  final origins = <GeoPoint>[];
  bool closed = false;
  @override
  Future<CarRoute> route(GeoPoint origin, GeoPoint destination) {
    origins.add(origin);
    destinations.add(destination);
    final c = Completer<CarRoute>();
    routes.add(c);
    return c.future;
  }

  @override
  Future<List<Junction>> intersections(
    GeoPoint origin,
    double? heading,
    double radiusM,
  ) {
    radii.add(radiusM);
    final c = Completer<List<Junction>>();
    finds.add(c);
    return c.future;
  }

  @override
  void close() => closed = true;
}

class DiagnosticServices extends FakeServices implements PreviewMapServices {
  final previews = <Completer<PreviewResult>>[];
  @override
  Future<PreviewResult> runPreview(
    GeoPoint origin,
    double? heading,
    double radiusM,
  ) {
    final pending = Completer<PreviewResult>();
    previews.add(pending);
    return pending.future;
  }
}

class FakeLocation implements DeviceLocation {
  int currentCalls = 0;
  int watchCalls = 0;
  final updates = StreamController<GeoFix>.broadcast(sync: true);
  LocationFailure? failure;
  Completer<GeoFix>? pending;
  LocationSettingsTarget? settingsOpened;
  @override
  Future<GeoFix> current() async {
    currentCalls++;
    if (pending != null) return pending!.future;
    if (failure != null) throw failure!;
    return fix();
  }

  @override
  Stream<GeoFix> watch() {
    watchCalls++;
    return updates.stream;
  }

  @override
  Future<bool> openSettings(LocationSettingsTarget target) async {
    settingsOpened = target;
    return true;
  }
}

class Harness {
  Harness({this.optimizerRouteClient});

  final OptimizerRouteClient? optimizerRouteClient;
  final services = FakeServices();
  final location = FakeLocation();
  final store = MemoryJourneyStore();
  MapGLView? map;
  DateTime now = DateTime.now();
  Widget get widget => MaterialApp(
    debugShowCheckedModeBanner: false,
    theme: NavigatorColors.theme,
    home: MapGLScreen(
      store: store,
      services: services,
      optimizerRouteClient: optimizerRouteClient,
      location: location,
      now: () => now,
      mapBuilder: (view) {
        map = view;
        return const ColoredBox(color: Colors.grey);
      },
    ),
  );



  void tap(GeoPoint point) => map!.onEvent(MapEvent('tap', point: point));


  Future<void> routeTo(WidgetTester tester, GeoPoint point) async {
    tap(point);
    await tester.pump();
    await routeHere(tester);
  }
}


Future<void> routeHere(WidgetTester tester) =>
    placeAction(tester, 'Маршрут сюда');


Future<void> placeAction(WidgetTester tester, String label) async {
  final action = find.descendant(
    of: find.byKey(const Key('place-card')),
    matching: find.text(label),
  );
  await tester.ensureVisible(action);
  await tester.tap(action);
  await tester.pump();
}

class MemoryJourneyStore extends JourneyStore {
  @override
  Future<void> load() async {}
  @override
  Future<void> finish(JourneyRecord record) async {
    history.insert(0, record);
    notifyListeners();
  }
}

Future<Harness> launch(
  WidgetTester tester, {
  LocationFailure? failure,
  OptimizerRouteClient? optimizerRouteClient,
}) async {
  final h = Harness(optimizerRouteClient: optimizerRouteClient);
  h.location.failure = failure;
  await tester.pumpWidget(h.widget);
  h.map!.onEvent(const MapEvent('ready'));
  await tester.pump();
  addTearDown(h.location.updates.close);
  addTearDown(h.store.dispose);
  return h;
}

Future<void> gps(WidgetTester tester) async {
  await tester.tap(find.byTooltip('Моя геопозиция'));
  await tester.runAsync(() => Future<void>.delayed(Duration.zero));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'scan shows snap and rule uncertainty without claiming reachability',
    (tester) async {
      final service = DiagnosticServices();
      final location = FakeLocation();
      final store = MemoryJourneyStore();
      MapGLView? map;
      await tester.pumpWidget(
        MaterialApp(
          home: MapGLScreen(
            services: service,
            location: location,
            store: store,
            mapBuilder: (view) {
              map = view;
              return const SizedBox();
            },
          ),
        ),
      );
      map!.onEvent(const MapEvent('ready'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      service.previews.single.complete(
        PreviewResult(
          snapStatus: PreviewSnapStatus.headingMismatch,
          junctions: [
            Junction(
              id: 'uncertain',
              location: target,
              names: 'Uncertain',
              distanceM: null,
              approach: const [],
              angles: const [],
              signs: const [],
              approachStatus: JunctionApproachStatus.snapUnavailable,
              ruleWarnings: const ['incomplete_way_references'],
            ),
          ],
          ruleWarnings: const ['incomplete_way_references'],
          sourceFetchedAt: DateTime.utc(2026),
          sourceTimestamp: null,
        ),
      );
      await tester.pumpAndSettle();
      expect(find.textContaining('Направление не совпало'), findsWidgets);
      expect(
        find.textContaining('неполные или неподдерживаемые'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Подъезд неизвестен: позиция'),
        findsOneWidget,
      );
      expect(
        find.textContaining('Дорожные ограничения известны не полностью'),
        findsOneWidget,
      );
      await tester.pumpWidget(const SizedBox());
      await location.updates.close();
      store.dispose();
    },
  );

  testWidgets('far fixed origin remains a preview and swap freezes GPS label', (
    tester,
  ) async {
    final h = await launch(tester);
    await h.routeTo(tester, target);
    h.services.routes.single.complete(const CarRoute([start, target], 150, 30));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('navigator-tab-1')));
    await tester.pumpAndSettle();
    await tester.tap(find.byTooltip('Поменять местами'));
    await tester.pump();
    h.services.routes.last.complete(const CarRoute([target, start], 150, 30));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Точка GPS (43.23800, 76.94400)'),
      findsOneWidget,
    );
    await tester.ensureVisible(find.text('Начать поездку'));
    await tester.tap(find.text('Начать поездку'));
    await tester.pumpAndSettle();
    expect(find.text('Завершить поездку'), findsNothing);
    expect(find.text('Перестроить от текущей геопозиции'), findsOneWidget);
    expect(h.services.routes, hasLength(2));
    await tester.ensureVisible(find.text('Перестроить от текущей геопозиции'));
    await tester.tap(find.text('Перестроить от текущей геопозиции'));
    await tester.pump();
    expect(h.services.routes, hasLength(3));
  });

  testWidgets('stale preview requires explicit replan', (tester) async {
    final h = await launch(tester);
    await h.routeTo(tester, target);
    h.services.routes.single.complete(const CarRoute([start, target], 150, 30));
    await tester.pumpAndSettle();
    h.now = h.now.add(const Duration(minutes: 11));
    await tester.tap(find.text('Поехать'));
    await tester.pumpAndSettle();
    expect(find.text('Перестроить от текущей геопозиции'), findsOneWidget);
    expect(h.services.routes, hasLength(1));
  });

  testWidgets('route changed during GPS refresh does not start new preview', (
    tester,
  ) async {
    final h = await launch(tester);
    await h.routeTo(tester, target);
    h.services.routes.single.complete(const CarRoute([start, target], 150, 30));
    await tester.pumpAndSettle();
    h.location.updates.add(
      GeoFix(
        point: start,
        accuracyM: 5,
        timestamp: DateTime.now().subtract(const Duration(minutes: 5)),
      ),
    );
    await tester.pump();
    h.location.pending = Completer<GeoFix>();
    await tester.tap(find.text('Поехать'));
    await tester.pump();
    const newer = GeoPoint(lat: 43.24, lon: 76.946);
    await h.routeTo(tester, newer);
    h.location.pending!.complete(fix());
    await tester.pumpAndSettle();
    expect(h.map!.destination?.toJson(), newer.toJson());
    expect(find.text('Завершить поездку'), findsNothing);
    expect(h.map!.geometry, isEmpty);
  });
  testWidgets('poor fix invalidates an in-flight GPS route', (tester) async {
    final h = await launch(tester);
    await h.routeTo(tester, target);
    h.location.updates.add(
      GeoFix(point: start, accuracyM: 300, timestamp: DateTime.now()),
    );
    await tester.pump();
    h.services.routes.single.complete(
      const CarRoute([start, target], 1200, 180),
    );
    await tester.pumpAndSettle();
    expect(h.map!.geometry, isEmpty);
    expect(find.textContaining('Геопозиция приблизительная'), findsOneWidget);
    await h.routeTo(tester, target);
    expect(h.services.routes, hasLength(1));

    expect(find.text('Начало маршрута: ожидаем GPS'), findsOneWidget);
  });

  testWidgets(
    'poor GPS shows approximate marker and recovers without restarting stream',
    (tester) async {
      final h = await launch(tester);
      await h.routeTo(tester, target);
      h.services.routes.single.complete(
        const CarRoute([start, target], 1200, 180),
      );
      await tester.pumpAndSettle();
      h.location.updates.add(
        GeoFix(point: start, accuracyM: 500, timestamp: DateTime.now()),
      );
      await tester.pump();
      expect(h.map!.location?.toJson(), start.toJson());
      expect(find.textContaining('Геопозиция приблизительная'), findsOneWidget);
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      expect(h.services.finds, isEmpty);
      await tester.ensureVisible(find.text('Поехать'));
      await tester.tap(find.text('Поехать'));
      await tester.pump();
      expect(find.text('Завершить поездку'), findsNothing);

      expect(
        find.textContaining('Чтобы начать поездку, нужна точная геопозиция'),
        findsOneWidget,
      );
      expect(h.location.watchCalls, 1);
      h.location.updates.add(fix());
      await tester.pump();
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      expect(h.services.finds, hasLength(1));
      expect(h.location.watchCalls, 1);
    },
  );

  testWidgets(
    'GPS starts on launch and recovers when an initial fix is unavailable',
    (tester) async {
      final h = await launch(
        tester,
        failure: const LocationFailure('unavailable'),
      );
      await tester.pumpAndSettle();
      expect(h.location.currentCalls, 1);
      expect(h.location.updates.hasListener, isTrue);
      expect(h.map!.location, isNull);
      h.location.updates.add(fix());
      await tester.pump();
      expect(h.map!.location?.toJson(), start.toJson());
      await gps(tester);
      expect(
        h.location.watchCalls,
        1,
        reason: 'GPS button reuses continuous tracking',
      );
      expect(h.location.currentCalls, 1);
    },
  );

  testWidgets(
    'Navigator tabs and populated trip fit a narrow phone with large text',
    (tester) async {
      tester.view.physicalSize = const Size(320, 640);
      tester.view.devicePixelRatio = 1;
      tester.platformDispatcher.textScaleFactorTestValue = 1.8;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      addTearDown(tester.platformDispatcher.clearTextScaleFactorTestValue);
      final h = await launch(tester);
      await h.routeTo(tester, target);
      await tester.pumpAndSettle();
      h.services.routes.single.complete(
        const CarRoute([start, target], 1200, 180),
      );
      await tester.pumpAndSettle();
      for (final tab in [1, 2, 3, 0]) {
        await tester.tap(find.byKey(Key('navigator-tab-$tab')));
        await tester.pumpAndSettle();
        expect(tester.takeException(), isNull);
      }
    },
  );
  testWidgets(
    'tabs retain map and route; completing a trip records actual plan and replay replans',
    (tester) async {
      final h = await launch(tester);
      await gps(tester);
      await h.routeTo(tester, target);
      h.services.routes.single.complete(
        const CarRoute([start, target], 1200, 180),
      );
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-2')));
      await tester.pumpAndSettle();
      expect(find.text('Здесь появятся завершённые поездки'), findsOneWidget);
      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      expect(find.text('Избранные места'), findsOneWidget);
      await tester.tap(find.byKey(const Key('navigator-tab-1')));
      await tester.pumpAndSettle();
      expect(h.map!.geometry, hasLength(2));
      expect(h.services.routes, hasLength(1));
      await tester.ensureVisible(find.text('Начать поездку'));
      await tester.tap(find.text('Начать поездку'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Завершить поездку'));
      await tester.tap(find.text('Завершить поездку'));
      await tester.pumpAndSettle();
      expect(h.store.history.single.estimateS, 180);
      await tester.tap(find.byTooltip('Снова сюда'));
      await tester.pumpAndSettle();

      expect(find.byKey(const Key('place-card')), findsOneWidget);
      expect(h.services.routes, hasLength(1));
      await routeHere(tester);
      expect(h.services.routes, hasLength(2));
      expect(h.map!.geometry, isEmpty);
    },
  );

  testWidgets(
    'marker opens matching details once, makes no request and ignores expired generations',
    (tester) async {
      final h = await launch(tester);
      await gps(tester);
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      h.services.finds.single.complete([junction]);
      await tester.pumpAndSettle();

      Navigator.of(tester.element(find.text('Перекрёстки рядом'))).pop();
      await tester.pumpAndSettle();
      final generation = h.map!.intersectionGeneration;
      final event = MapEvent(
        'intersection_tap',
        intersectionId: junction.id,
        generation: generation,
      );
      h.map!.onEvent(event);
      h.map!.onEvent(event);
      await tester.pumpAndSettle();
      expect(find.text('Полосы · Synthetic junction'), findsOneWidget);
      await tester.scrollUntilVisible(
        find.text('Нет данных о подъездах'),
        160,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .last,
      );
      expect(find.text('Нет данных о подъездах'), findsOneWidget);
      expect(h.services.routes, isEmpty);
      expect(h.services.finds, hasLength(1));


      final details = find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .last;
      await tester.scrollUntilVisible(
        find.text('Технические данные'),
        160,
        scrollable: details,
      );
      await tester.tap(find.text('Технические данные'));
      await tester.pumpAndSettle();
      expect(find.text('Скопировать JSON'), findsOneWidget);
      h.location.updates.add(
        fix(point: const GeoPoint(lat: 43.239, lon: 76.944)),
      );
      await tester.pumpAndSettle();
      expect(find.text('Скопировать JSON'), findsNothing);
      expect(find.byKey(const Key('lane-diagnostics')), findsNothing);
      expect(
        find.text('Позиция изменилась или устарела. Обновите поиск.'),
        findsOneWidget,
      );
      Navigator.of(
        tester.element(find.text('Полосы · Synthetic junction')),
      ).pop();
      await tester.pumpAndSettle();
      h.map!.onEvent(event);
      await tester.pumpAndSettle();
      expect(find.text('Полосы · Synthetic junction'), findsNothing);
    },
  );
  testWidgets('«Маршрут сюда» routes from live GPS; latest destination wins', (
    tester,
  ) async {
    final h = await launch(tester);
    await gps(tester);
    expect(h.map!.location?.toJson(), start.toJson());
    await h.routeTo(tester, target);
    final newer = const GeoPoint(lat: 43.24, lon: 76.946);
    await h.routeTo(tester, newer);
    expect(h.services.destinations.length, 2);
    expect(h.services.origins.map((p) => p.toJson()), [
      start.toJson(),
      start.toJson(),
    ]);
    h.services.routes[0].complete(const CarRoute([start, target], 100, 30));
    await tester.pump();
    expect(h.map!.geometry, isEmpty);
    h.services.routes[1].complete(CarRoute([start, newer], 200, 60));
    await tester.pump();
    expect(h.map!.geometry.last.toJson(), newer.toJson());
    expect(find.textContaining('оценка 2GIS'), findsOneWidget);
    await tester.tap(find.byTooltip('Перекрёстки рядом'));
    await tester.pump();
    h.services.finds.single.completeError(const MapFailure('busy'));
    await tester.pumpAndSettle();
    expect(
      find.textContaining('Источники дорожных данных временно недоступны'),
      findsOneWidget,
    );
    expect(h.map!.geometry, hasLength(2));
    await tester.pumpWidget(const SizedBox());
    expect(h.services.closed, isTrue);
  });
  testWidgets(
    'nearby displays every scheme with unknown signs and previews approach',
    (tester) async {
      final h = await launch(tester);
      await gps(tester);
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      h.services.finds.single.complete([junction, junction]);
      await tester.pumpAndSettle();
      expect(find.text('Знаки не подтверждены'), findsWidgets);
      final list = find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .last;
      await tester.scrollUntilVisible(
        find.text('2. Synthetic junction'),
        200,
        scrollable: list,
      );
      expect(find.text('Знаки не подтверждены'), findsWidgets);
      await tester.scrollUntilVisible(
        find.text('1. Synthetic junction'),
        -200,
        scrollable: list,
      );
      expect(find.byType(CustomPaint), findsWidgets);
      await tester.tap(find.text('1. Synthetic junction'));
      await tester.pumpAndSettle();
      expect(h.map!.geometry.length, 2);
      expect(h.map!.intersections.length, 2);

      expect(find.text('Вернуться к маршруту'), findsNothing);
      expect(find.text('Закрыть схему'), findsOneWidget);
      expect(find.text('Скрыть перекрёстки'), findsOneWidget);
    },
  );
  testWidgets(
    'lane details show all approaches, copy JSON and expire with GPS',
    (tester) async {
      String? copiedJson;
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(SystemChannels.platform, (call) async {
            if (call.method == 'Clipboard.setData') {
              copiedJson = (call.arguments as Map)['text'] as String;
            }
            return null;
          });
      addTearDown(
        () => TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
            .setMockMethodCallHandler(SystemChannels.platform, null),
      );
      final h = await launch(tester);
      await gps(tester);
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      final j = OsmRoadIndex({
        'elements': cross(),
      }).nearby(const GeoPoint(lat: 43, lon: 76), 90, 250).single;

      final deferred = Junction(
        id: j.id,
        location: j.location,
        names: j.names,
        distanceM: j.distanceM,
        approach: j.approach,
        angles: j.angles,
        signs: [],
        laneApproaches: j.laneApproaches,
      );
      h.services.finds.single.complete([deferred]);
      await tester.pumpAndSettle();
      await tester.drag(
        find.byType(DraggableScrollableSheet),
        const Offset(0, -400),
      );
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Полосы').hitTestable(),
        180,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .last,
      );
      await tester.tap(find.text('Полосы'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.textContaining('Ваш подъезд · с запада'),
        160,
        scrollable: find
            .byWidgetPredicate(
              (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
            )
            .last,
      );
      expect(find.byType(LanePanel), findsWidgets);
      expect(find.textContaining('Ваш подъезд · с запада'), findsOneWidget);
      expect(h.services.finds, hasLength(1));
      expect(h.services.routes, isEmpty);

      expect(find.text('Скопировать JSON'), findsNothing);
      final lanes = find
          .byWidgetPredicate(
            (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
          )
          .last;
      await tester.scrollUntilVisible(
        find.text('Технические данные'),
        180,
        scrollable: lanes,
      );
      await tester.tap(find.text('Технические данные'));
      await tester.pumpAndSettle();
      await tester.scrollUntilVisible(
        find.text('Скопировать JSON').hitTestable(),
        180,
        scrollable: lanes,
      );
      await tester.tap(find.text('Скопировать JSON').hitTestable());
      await tester.pump();
      await tester.pumpAndSettle();
      expect(jsonDecode(copiedJson!)['approaches'], hasLength(4));
      expect(find.text('JSON скопирован'), findsOneWidget);
      h.location.updates.add(
        fix(point: const GeoPoint(lat: 43.239, lon: 76.944)),
      );
      await tester.pumpAndSettle();
      expect(find.text('JSON скопирован'), findsNothing);
      expect(find.byType(LanePanel), findsNothing);
      expect(
        find.text('Позиция изменилась или устарела. Обновите поиск.'),
        findsWidgets,
      );
      expect(tester.takeException(), isNull);
    },
  );
  testWidgets('denied GPS does not route or invent a start', (tester) async {
    final h = await launch(
      tester,
      failure: const LocationFailure('denied_forever'),
    );
    await h.routeTo(tester, target);
    await tester.pumpAndSettle();
    expect(h.services.routes, isEmpty);

    expect(h.map!.destination, target);
    expect(h.map!.origin, isNull);
    expect(find.text('Начало маршрута: ожидаем GPS'), findsOneWidget);
    expect(find.text('Настройки GPS'), findsOneWidget);
    await tester.ensureVisible(find.text('Настройки GPS'));
    await tester.tap(find.text('Настройки GPS'));
    await tester.pump();
    expect(h.location.settingsOpened, LocationSettingsTarget.appPermission);
  });
  testWidgets('disabled GPS opens device settings and resumes tracking', (
    tester,
  ) async {
    final h = await launch(tester, failure: const LocationFailure('disabled'));
    expect(h.location.watchCalls, 0);
    await tester.tap(find.text('Настройки GPS'));
    await tester.pump();
    expect(h.location.settingsOpened, LocationSettingsTarget.deviceLocation);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    h.location.failure = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    expect(h.location.currentCalls, 2);
    expect(h.location.watchCalls, 1);
    expect(h.location.updates.hasListener, isTrue);
    expect(h.map!.location?.toJson(), start.toJson());
  });
  testWidgets('resume refreshes a stale GPS stream', (tester) async {
    final h = await launch(tester);
    await gps(tester);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump(const Duration(seconds: 121));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pump();
    expect(h.location.currentCalls, 2);
    expect(h.location.watchCalls, 2);
    expect(h.location.updates.hasListener, isTrue);
  });
  testWidgets('cumulative GPS movement invalidates pending schemes', (
    tester,
  ) async {
    final h = await launch(tester);
    await gps(tester);
    await tester.tap(find.byTooltip('Перекрёстки рядом'));
    await tester.pump();
    for (var i = 1; i <= 4; i++) {
      h.location.updates.add(
        fix(
          point: GeoPoint(lat: start.lat + i * .00005, lon: start.lon),
        ),
      );
      await tester.pump();
    }
    h.services.finds.single.complete([junction]);
    await tester.pumpAndSettle();
    expect(h.map!.intersections, isEmpty);
    expect(find.text('Указать курс'), findsNothing);
    expect(find.text('Схемы'), findsNothing);
  });
  testWidgets('GPS expires stale replies but keeps tracking across background', (
    tester,
  ) async {
    final h = await launch(tester);
    await gps(tester);
    await h.routeTo(tester, target);
    await tester.pump(const Duration(seconds: 121));
    expect(h.map!.location, isNull);
    h.services.routes.single.complete(const CarRoute([start, target], 150, 30));
    await tester.pump();
    expect(h.map!.geometry, isEmpty);
    await gps(tester);

    await tester.runAsync(() async {
      await Future<void>.delayed(Duration.zero);
    });
    await tester.pumpAndSettle();
    expect(
      h.location.currentCalls,
      2,
      reason: 'refresh must request another fix',
    );
    expect(
      h.location.watchCalls,
      2,
      reason: 'refresh must restore the location stream',
    );
    expect(h.location.updates.hasListener, isTrue);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
    await tester.pump();
    expect(h.location.updates.hasListener, isTrue);
    final updated = GeoPoint(lat: start.lat + .001, lon: start.lon);
    h.location.updates.add(fix(point: updated));
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester
        .pump();
    expect(h.map!.location?.toJson(), updated.toJson());
    expect(
      h.location.watchCalls,
      2,
      reason: 'resume reuses the healthy stream',
    );
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(h.location.updates.hasListener, isFalse);
  });
  testWidgets(
    'radius wheel changes visible circle in 25 m steps and queries matching radius',
    (tester) async {
      final h = await launch(tester);
      await gps(tester);
      expect(h.map!.searchRadiusM, 250);
      expect(h.map!.searchCenter?.toJson(), start.toJson());
      await tester.tap(find.byKey(const Key('search-radius')));
      await tester.pumpAndSettle();
      final picker = tester.widget<CupertinoPicker>(
        find.byKey(const Key('radius-wheel')),
      );
      picker.onSelectedItemChanged!(9);
      await tester.pump();
      expect(h.map!.searchRadiusM, 275);
      await tester.tap(find.text('Готово'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Перекрёстки рядом'));
      await tester.pump();
      expect(h.services.radii.single, 275);
      await tester.tap(find.byKey(const Key('search-radius')));
      await tester.pumpAndSettle();
      tester
          .widget<CupertinoPicker>(find.byKey(const Key('radius-wheel')))
          .onSelectedItemChanged!(10);
      await tester.pump();
      h.services.finds.single.complete([junction]);
      await tester.pump();
      expect(h.map!.intersections, isEmpty);
      expect(h.map!.searchRadiusM, 300);
      await tester.tap(find.text('Готово'));
      await tester.pumpAndSettle();
      expect(find.text('Указать курс'), findsNothing);
      expect(find.textContaining('mock GPS'), findsNothing);
    },
  );
}
