import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/journey_pages.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/mapgl_screen.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

import 'map_screen_test.dart' as h;

JourneyRecord completion(int minute) => JourneyRecord(
  const SavedPlace('Test destination', h.target),
  DateTime.utc(2026, 11, 5, 10, minute),
  1200,
  180,
);

class RetryFinishStore extends JourneyStore {
  final attempts = <JourneyRecord>[];
  @override
  Future<void> load() async {}
  @override
  Future<void> finish(JourneyRecord record) async {
    attempts.add(record);
    if (attempts.length == 1) {
      storageError =
          'Поездка не сохранена на устройстве. Повторите завершение.';
      throw const JourneyPersistenceException();
    }
    history.add(record);
    storageError = null;
  }
}

void main() {
  test(
    'failed durable finish preserves old file/history; retry is idempotent',
    () async {
      final dir = await Directory.systemTemp.createTemp('ux15-store-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/journeys.json');
      final store = JourneyStore(file: () async => file);
      addTearDown(store.dispose);
      await store.finish(completion(0));
      final previous = await file.readAsString();

      final blocker = await Directory('${file.path}.tmp').create();
      final retry = completion(1);
      await expectLater(
        store.finish(retry),
        throwsA(isA<JourneyPersistenceException>()),
      );
      expect(store.history, hasLength(1));
      expect(store.storageError, contains('Поездка не сохранена'));
      expect(await file.readAsString(), previous);
      final beforeRetry = JourneyStore(file: () async => file);
      addTearDown(beforeRetry.dispose);
      await beforeRetry.load();
      expect(beforeRetry.history, hasLength(1));

      await blocker.delete();
      await Future.wait([store.finish(retry), store.finish(completion(1))]);
      expect(store.storageError, isNull);
      expect(store.history, hasLength(2));
      final reopened = JourneyStore(file: () async => file);
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.history, hasLength(2));
      expect(reopened.history.first.finishedAt, retry.finishedAt);
    },
  );

  test(
    'queued finish and preference writes preserve each other on disk',
    () async {
      final dir = await Directory.systemTemp.createTemp('ux15-queue-');
      addTearDown(() => dir.delete(recursive: true));
      final file = File('${dir.path}/journeys.json');
      final store = JourneyStore(file: () async => file);
      addTearDown(store.dispose);
      await store.load();
      const place = SavedPlace('Home fixture', h.start, kind: 'home');
      await Future.wait([
        store.finish(completion(0)),
        store.preferences(driverName: 'Fixture', circle: false),
        store.savePlace(place),
        store.finish(completion(1)),
      ]);
      final reopened = JourneyStore(file: () async => file);
      addTearDown(reopened.dispose);
      await reopened.load();
      expect(reopened.history, hasLength(2));
      expect(reopened.name, 'Fixture');
      expect(reopened.showSearchCircle, isFalse);
      expect(reopened.special('home')!.name, place.name);
    },
  );

  testWidgets('finish disk error keeps active trip; retry saves exactly once', (
    tester,
  ) async {
    final store = RetryFinishStore();
    final roads = RoadPackageStore.inMemory();
    final services = h.FakeServices(), location = h.FakeLocation();
    final now = DateTime.now();
    MapGLView? map;
    await tester.pumpWidget(
      MaterialApp(
        theme: NavigatorColors.theme,
        home: MapGLScreen(
          store: store,
          roadStore: roads,
          services: services,
          location: location,
          now: () => now,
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
    await tester.tap(find.text('Завершить поездку'));
    await tester.pumpAndSettle();
    expect(store.storageError, contains('Поездка не сохранена'));
    expect(
      tester.widget<Text>(find.byKey(const Key('map-status'))).data,
      'Не удалось сохранить поездку. Повторите завершение.',
    );
    expect(find.text('Завершить поездку'), findsOneWidget);
    expect(map!.geometry, hasLength(2));
    expect(store.history, isEmpty);
    expect(tester.widget<NavigatorTabs>(find.byType(NavigatorTabs)).index, 1);
    await tester.tap(find.text('Завершить поездку'));
    await tester.pumpAndSettle();
    expect(tester.widget<NavigatorTabs>(find.byType(NavigatorTabs)).index, 2);
    expect(store.history, hasLength(1));
    expect(store.history.single.finishedAt, now);
    expect(store.attempts, hasLength(2));
    expect(identical(store.attempts.first, store.attempts.last), isTrue);
    await tester.pumpWidget(const SizedBox.shrink());
    await location.updates.close();
    store.dispose();
    roads.dispose();
  });

  testWidgets('history shows persistence failure without a fictitious record', (
    tester,
  ) async {
    final store = JourneyStore();
    store.storageError =
        'Поездка не сохранена на устройстве. Повторите завершение.';
    await tester.pumpWidget(
      MaterialApp(
        home: Scaffold(
          body: JourneyHistory(
            store: store,
            onOpenPlace: (_) {},
            onNewRoute: () {},
          ),
        ),
      ),
    );
    expect(find.text(store.storageError!), findsOneWidget);
    expect(find.text('Здесь появятся завершённые поездки'), findsOneWidget);
    await tester.pumpWidget(const SizedBox.shrink());
    store.dispose();
  });
}
