import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/journey_pages.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'map_screen_test.dart' show launch, fix, routeHere, start, target;

Future<void> mapChoice(WidgetTester tester) async {
  await tester.pumpAndSettle();
  await tester.tap(find.text('Выбрать на карте'));
  await tester.pumpAndSettle();
}

void main() {
  testWidgets(
    'origin pick cancellation restores editor and existing endpoints',
    (tester) async {
      final h = await launch(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-1')));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Моя геопозиция'));
      await mapChoice(tester);
      expect(
        find.text('Нажмите на карту, чтобы выбрать начало маршрута.'),
        findsOneWidget,
      );
      await tester.tap(find.byKey(const Key('cancel-map-pick')));
      await tester.pumpAndSettle();
      expect(find.text('Откуда'), findsOneWidget);
      expect(h.map!.origin, isNull);
      expect(h.services.routes, isEmpty);
      await tester.tap(find.byKey(const Key('navigator-tab-0')));
      h.tap(target);
      await tester.pump();

      expect(h.map!.origin, isNull);
      expect(h.map!.selected, target);
      expect(h.services.routes, isEmpty);
      await routeHere(tester);
      expect(h.services.destinations, [target]);
      expect(h.map!.origin, isNull);
      await tester.pumpWidget(const SizedBox());
    },
  );

  for (final kind in ['home', 'work', 'place']) {
    testWidgets('$kind pick cancels to initiating profile without saving', (
      tester,
    ) async {
      final h = await launch(tester);
      await tester.pumpAndSettle();
      await tester.tap(find.byKey(const Key('navigator-tab-3')));
      await tester.pumpAndSettle();
      tester
          .widget<JourneyProfile>(find.byType(JourneyProfile))
          .onAddPlace(kind);
      await mapChoice(tester);
      expect(find.byKey(const Key('cancel-map-pick')), findsOneWidget);
      await tester.tap(find.byKey(const Key('cancel-map-pick')));
      await tester.pumpAndSettle();
      expect(find.byType(JourneyProfile).hitTestable(), findsOneWidget);
      expect(h.store.favorites, isEmpty);
      expect(h.map!.destination, isNull);
      await tester.pumpWidget(const SizedBox());
    });
  }

  testWidgets('GPS updates preserve instruction and tab change cancels pick', (
    tester,
  ) async {
    final h = await launch(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.text('Дом'));
    await mapChoice(tester);
    h.location.updates.add(fix(point: start));
    await tester.pump();
    expect(
      find.text('Нажмите на карту, чтобы выбрать адрес дома.'),
      findsOneWidget,
    );
    await tester.tap(find.byKey(const Key('navigator-tab-2')));
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('navigator-tab-0')));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cancel-map-pick')), findsNothing);
    h.tap(target);
    await tester.pump();

    expect(find.text('Адрес дома'), findsNothing);
    expect(find.byKey(const Key('place-card')), findsOneWidget);
    await routeHere(tester);
    expect(h.services.destinations, [target]);
    expect(h.store.favorites, isEmpty);
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('opening and cancelling map picker preserves existing route', (
    tester,
  ) async {
    final h = await launch(tester);
    await tester.pumpAndSettle();
    await h.routeTo(tester, target);
    h.services.routes.single.complete(const CarRoute([start, target], 150, 30));
    await tester.pumpAndSettle();
    final geometry = h.map!.geometry;
    await tester.tap(find.text('Дом'));
    await mapChoice(tester);
    expect(h.map!.geometry, geometry);
    expect(h.map!.destination, target);
    expect(find.text('Поехать'), findsNothing);
    await tester.tap(find.byKey(const Key('cancel-map-pick')));
    await tester.pumpAndSettle();
    expect(h.map!.geometry, geometry);
    expect(h.map!.destination, target);
    expect(find.text('Поехать'), findsOneWidget);
    expect(h.services.routes, hasLength(1));
    await tester.pumpWidget(const SizedBox());
  });

  testWidgets('system back exits pick instead of leaving app', (tester) async {
    await launch(tester);
    await tester.pumpAndSettle();
    await tester.tap(find.byKey(const Key('map-search-panel')));
    await mapChoice(tester);
    await tester.binding.handlePopRoute();
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('cancel-map-pick')), findsNothing);
    expect(find.byKey(const Key('navigator-tab-0')), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
  });
}
