import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/mapgl_screen.dart';
import 'package:traffic_router/features/mapgl/navigator_theme.dart';

import 'map_screen_test.dart' as h;

Finder get inspectorScroll => find
    .byWidgetPredicate(
      (w) => w is Scrollable && w.axisDirection == AxisDirection.down,
    )
    .last;

Future<h.Harness> openList(WidgetTester tester, {bool route = false}) async {
  final harness = await h.launch(tester);
  await h.gps(tester);
  if (route) {
    await harness.routeTo(tester, h.target);
    harness.services.routes.single.complete(
      const CarRoute([h.start, h.target], 1200, 180),
    );
    await tester.pumpAndSettle();
  }
  await tester.tap(find.byTooltip('Перекрёстки рядом'));
  await tester.pump();
  harness.services.finds.single.complete([h.junction]);
  await tester.pumpAndSettle();
  return harness;
}

Future<void> openLanes(WidgetTester tester) async {
  await tester.scrollUntilVisible(
    find.text('Полосы').hitTestable(),
    160,
    scrollable: inspectorScroll,
  );
  await tester.tap(find.text('Полосы').hitTestable());
  await tester.pumpAndSettle();
}

void main() {
  testWidgets('lanes Back returns list; pinned X closes complete inspector', (
    tester,
  ) async {
    final harness = await openList(tester);
    await openLanes(tester);
    expect(find.byTooltip('Назад к перекрёсткам'), findsOneWidget);

    await tester.scrollUntilVisible(
      find.text('Технические данные'),
      160,
      scrollable: inspectorScroll,
    );
    expect(
      find.byTooltip('Назад к перекрёсткам').hitTestable(),
      findsOneWidget,
    );
    expect(find.byTooltip('Закрыть инспектор').hitTestable(), findsOneWidget);
    await tester.tap(find.byTooltip('Назад к перекрёсткам'));
    await tester.pumpAndSettle();
    expect(find.text('Полосы · Synthetic junction'), findsNothing);
    expect(find.byTooltip('Закрыть схемы').hitTestable(), findsOneWidget);
    await openLanes(tester);
    await tester.tap(find.byTooltip('Закрыть инспектор'));
    await tester.pumpAndSettle();
    expect(find.byType(DraggableScrollableSheet), findsNothing);
    expect(harness.services.finds, hasLength(1));

    await tester.ensureVisible(find.text('Схемы'));
    await tester.tap(find.text('Схемы'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('Закрыть схемы'), findsOneWidget);
  });

  testWidgets(
    'Show approach closes both layers, activates map and keeps route',
    (tester) async {
      final harness = await openList(tester, route: true);
      await openLanes(tester);
      await tester.scrollUntilVisible(
        find.text('Показать подъезд').hitTestable(),
        160,
        scrollable: inspectorScroll,
      );
      await tester.tap(find.text('Показать подъезд').hitTestable());
      await tester.pumpAndSettle();
      expect(find.byType(DraggableScrollableSheet), findsNothing);
      expect(tester.widget<NavigatorTabs>(find.byType(NavigatorTabs)).index, 0);
      expect(harness.map!.geometry, h.junction.approach);

      await tester.ensureVisible(find.text('Вернуться к маршруту'));
      await tester.tap(find.text('Вернуться к маршруту'));
      await tester.pumpAndSettle();
      expect(harness.map!.geometry, [h.start, h.target]);
      expect(harness.services.routes, hasLength(1));
    },
  );

  testWidgets('direct marker lanes has X without fictitious list Back', (
    tester,
  ) async {
    final harness = await openList(tester);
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
    expect(find.byTooltip('Назад к перекрёсткам'), findsNothing);
    expect(find.byTooltip('Закрыть инспектор'), findsOneWidget);
    await tester.tap(find.byTooltip('Закрыть инспектор'));
    await tester.pumpAndSettle();
    expect(find.byType(DraggableScrollableSheet), findsNothing);
  });

  testWidgets('inspector dismissal never pops an unrelated dialog', (
    tester,
  ) async {
    await openList(tester);
    await openLanes(tester);
    final close = tester
        .widget<IconButton>(find.widgetWithIcon(IconButton, Icons.close).last)
        .onPressed!;
    final appContext = tester.element(find.byType(MapGLScreen));
    showDialog<void>(
      context: appContext,
      builder: (_) => const AlertDialog(title: Text('Unrelated dialog')),
    );
    await tester.pumpAndSettle();
    close();
    await tester.pumpAndSettle();
    expect(find.text('Unrelated dialog'), findsOneWidget);
    expect(
      find.byType(DraggableScrollableSheet, skipOffstage: false),
      findsNothing,
    );
    Navigator.of(tester.element(find.text('Unrelated dialog'))).pop();
    await tester.pumpAndSettle();
    expect(find.byType(MapGLScreen), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
