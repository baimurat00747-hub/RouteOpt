import 'dart:async';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/journey_pages.dart';
import 'package:traffic_router/features/mapgl/journey_store.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';

import 'map_screen_test.dart' as h;

const replacement = GeoPoint(lat: 43.24, lon: 76.946);

Future<h.Harness> activeTrip(WidgetTester tester) async {
  final harness = await h.launch(tester);
  await tester.pumpAndSettle();
  await harness.routeTo(tester, h.target);
  harness.services.routes.single.complete(
    const CarRoute([h.start, h.target], 1200, 180),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Поехать'));
  await tester.pumpAndSettle();
  expect(find.text('Завершить поездку'), findsOneWidget);
  return harness;
}

void expectPreserved(h.Harness harness) {
  expect(harness.services.routes, hasLength(1));
  expect(harness.map!.destination, h.target);
  expect(harness.map!.geometry, [h.start, h.target]);
}

void main() {
  testWidgets(
    'map origin picker and replacement cancellation preserve active trip',
    (tester) async {
      final harness = await activeTrip(tester);
      await tester.tap(find.text('Моя геопозиция'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Выбрать на карте'));
      await tester.pumpAndSettle();
      harness.tap(replacement);
      await tester.pumpAndSettle();
      expect(find.text('Заменить текущую поездку?'), findsOneWidget);
      await tester.tap(find.text('Продолжить поездку'));
      await tester.pumpAndSettle();
      expectPreserved(harness);
      expect(find.byKey(const Key('cancel-map-pick')), findsOneWidget);
      await tester.tap(find.byKey(const Key('cancel-map-pick')));
      await tester.pumpAndSettle();
      expectPreserved(harness);
      expect(find.text('Завершить поездку'), findsOneWidget);
      expect(harness.map!.origin, h.start);
      expect(harness.store.history, isEmpty);
    },
  );

  testWidgets('map tap cancellation retains trip, endpoints and history', (
    tester,
  ) async {
    final harness = await activeTrip(tester);
    harness.tap(replacement);
    await tester.pumpAndSettle();

    expect(find.text('Заменить текущую поездку?'), findsNothing);
    expectPreserved(harness);
    await h.routeHere(tester);
    await tester.pumpAndSettle();
    expect(find.text('Заменить текущую поездку?'), findsOneWidget);
    expectPreserved(harness);
    await tester.tap(find.text('Продолжить поездку'));
    await tester.pumpAndSettle();
    expectPreserved(harness);
    expect(find.text('Завершить поездку'), findsOneWidget);
    expect(harness.store.history, isEmpty);
  });

  testWidgets('system back dismisses replacement without replacing trip', (
    tester,
  ) async {
    final harness = await activeTrip(tester);
    await harness.routeTo(tester, replacement);
    await tester.pumpAndSettle();
    expect(find.text('Заменить текущую поездку?'), findsOneWidget);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expectPreserved(harness);
    expect(find.text('Завершить поездку'), findsOneWidget);
  });

  testWidgets(
    'one explicit confirmation admits only the first pending route command',
    (tester) async {
      final harness = await activeTrip(tester);
      harness.tap(replacement);
      await tester.pump();


      final routeHere = tester
          .widget<FilledButton>(find.byKey(const Key('place-route-here')))
          .onPressed!;
      final originHere = tester
          .widget<OutlinedButton>(find.byKey(const Key('place-origin-here')))
          .onPressed!;
      routeHere();
      routeHere();
      originHere();
      await tester.pumpAndSettle();
      expect(find.byType(AlertDialog), findsOneWidget);
      expectPreserved(harness);
      await tester.tap(find.text('Заменить поездку'));
      await tester.pump();
      expect(harness.services.routes, hasLength(2));
      expect(harness.services.destinations.last, replacement);

      expect(harness.services.origins.last, h.start);
      harness.services.routes.last.complete(
        const CarRoute([h.start, replacement], 1500, 200),
      );
      await tester.pumpAndSettle();
      expect(harness.map!.destination, replacement);
      expect(find.text('Завершить поездку'), findsNothing);
      expect(harness.store.history, isEmpty);
    },
  );

  testWidgets(
    'clear requires explicit confirmation and cancellation keeps trip',
    (tester) async {
      final harness = await activeTrip(tester);
      await tester.ensureVisible(find.text('Убрать маршрут'));
      await tester.tap(find.text('Убрать маршрут'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Продолжить поездку'));
      await tester.pumpAndSettle();
      expectPreserved(harness);
      await tester.ensureVisible(find.text('Убрать маршрут'));
      await tester.tap(find.text('Убрать маршрут'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Заменить поездку'));
      await tester.pumpAndSettle();
      expect(harness.map!.destination, isNull);
      expect(harness.map!.geometry, isEmpty);
      expect(harness.store.history, isEmpty);
    },
  );

  testWidgets('swap does not mutate route endpoints before confirmation', (
    tester,
  ) async {
    final harness = await activeTrip(tester);
    await tester.ensureVisible(find.byTooltip('Поменять местами'));
    await tester.tap(find.byTooltip('Поменять местами'));
    await tester.pumpAndSettle();
    expectPreserved(harness);
    await tester.tap(find.text('Продолжить поездку'));
    await tester.pumpAndSettle();
    expectPreserved(harness);
  });

  testWidgets('swap awaiting GPS cannot edit a trip that finished meanwhile', (
    tester,
  ) async {
    final harness = await activeTrip(tester);
    harness.location.updates.addError(StateError('GPS unavailable'));
    await tester.pumpAndSettle();
    harness.location.pending = Completer();
    await tester.ensureVisible(find.byTooltip('Поменять местами'));
    await tester.tap(find.byTooltip('Поменять местами'));
    await tester.pumpAndSettle();
    await tester.tap(find.text('Заменить поездку'));
    await tester.pump();
    expect(harness.services.routes, hasLength(1));
    final finish = tester.widget<FilledButton>(
      find.widgetWithText(FilledButton, 'Завершить поездку'),
    );
    finish.onPressed!();
    await tester.pumpAndSettle();
    harness.location.pending!.complete(h.fix());
    await tester.pumpAndSettle();
    expect(harness.services.routes, hasLength(1));
    expect(harness.map!.destination, isNull);
    expect(harness.store.history, hasLength(1));
  });

  for (final source in ['favorites', 'history']) {
    testWidgets('$source route command preserves active trip on cancellation', (
      tester,
    ) async {
      final harness = await activeTrip(tester);

      if (source == 'favorites') {
        tester
            .widget<JourneyProfile>(
              find.byType(JourneyProfile, skipOffstage: false),
            )
            .onOpenPlace(const SavedPlace('Other destination', replacement));
      } else {
        tester
            .widget<JourneyHistory>(
              find.byType(JourneyHistory, skipOffstage: false),
            )
            .onOpenPlace(const SavedPlace('Other destination', replacement));
      }
      await tester.pumpAndSettle();


      expect(find.byKey(const Key('place-card')), findsOneWidget);
      expect(find.text('Заменить текущую поездку?'), findsNothing);
      expectPreserved(harness);
      await h.routeHere(tester);
      await tester.pumpAndSettle();
      expect(find.text('Заменить текущую поездку?'), findsOneWidget);
      expectPreserved(harness);
      await tester.tap(find.text('Продолжить поездку'));
      await tester.pumpAndSettle();
      expectPreserved(harness);
      expect(find.text('Завершить поездку'), findsOneWidget);
    });
  }
}
