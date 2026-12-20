import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/device_location.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';

import 'map_screen_test.dart' as h;

Future<h.Harness> waitingForGps(WidgetTester tester) async {
  final harness = h.Harness();
  harness.location.pending = Completer<GeoFix>();
  await tester.pumpWidget(harness.widget);
  harness.map!.onEvent(const MapEvent('ready'));
  await tester.pump();
  addTearDown(harness.location.updates.close);
  addTearDown(harness.store.dispose);
  return harness;
}

Future<void> openRadius(WidgetTester tester) async {
  await tester.ensureVisible(find.byKey(const Key('search-radius')));
  await tester.tap(find.byKey(const Key('search-radius')));


  await tester.pump();
  await tester.pump(const Duration(milliseconds: 400));
}

CupertinoPicker wheel(WidgetTester tester) =>
    tester.widget<CupertinoPicker>(find.byKey(const Key('radius-wheel')));

void main() {
  testWidgets(
    'pending GPS never blocks radius wheel or starts another request',
    (tester) async {
      final harness = await waitingForGps(tester);
      final calls = harness.location.currentCalls;
      await openRadius(tester);
      expect(find.byKey(const Key('radius-wheel')), findsOneWidget);
      expect(find.byKey(const Key('radius-gps-explanation')), findsOneWidget);
      expect(harness.location.currentCalls, calls);
      expect(harness.map!.searchCenter, isNull);
      expect(harness.services.radii, isEmpty);
      wheel(tester).onSelectedItemChanged!(38);
      await tester.pump();
      expect(harness.map!.searchRadiusM, 1000);
      expect(harness.map!.searchCenter, isNull);
      await tester.tap(find.text('Готово'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 400));
      expect(find.byKey(const Key('radius-wheel')), findsNothing);
      expect(harness.services.radii, isEmpty);
      expect(tester.takeException(), isNull);
    },
  );

  testWidgets(
    'denied GPS allows all 39 values and Back retains live selection',
    (tester) async {
      final harness = await h.launch(
        tester,
        failure: const LocationFailure('denied'),
      );
      await tester.pumpAndSettle();
      final calls = harness.location.currentCalls;
      await openRadius(tester);
      final picker = wheel(tester);
      final children =
          (picker.childDelegate as ListWheelChildListDelegate).children;
      expect(children, hasLength(39));
      expect(children.map((child) => ((child as Center).child! as Text).data), [
        for (var radius = 50; radius <= 1000; radius += 25) '$radius м',
      ]);
      picker.onSelectedItemChanged!(0);
      await tester.pump();
      expect(harness.map!.searchRadiusM, 50);
      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(find.byKey(const Key('radius-wheel')), findsNothing);
      expect(harness.map!.searchRadiusM, 50);
      await openRadius(tester);
      expect(wheel(tester).scrollController!.selectedItem, 0);
      expect(harness.location.currentCalls, calls);
      expect(harness.services.radii, isEmpty);
      await tester.tap(find.text('Готово'));
      await tester.pumpAndSettle();
    },
  );

  testWidgets('GPS arriving while wheel is open enables the true circle only', (
    tester,
  ) async {
    final harness = await waitingForGps(tester);
    await openRadius(tester);
    wheel(tester).onSelectedItemChanged!(9);
    await tester.pump();
    expect(harness.map!.searchCenter, isNull);
    harness.location.pending!.complete(h.fix());
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('radius-gps-explanation')), findsNothing);
    expect(harness.map!.searchCenter?.toJson(), h.start.toJson());
    expect(harness.map!.searchRadiusM, 275);
    expect(harness.services.radii, isEmpty);
    harness.location.updates.addError(StateError('GPS lost'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('radius-gps-explanation')), findsOneWidget);
    expect(harness.map!.searchCenter, isNull);
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();
  });

  testWidgets('short landscape with large text keeps Done and wheel usable', (
    tester,
  ) async {
    await tester.binding.setSurfaceSize(const Size(844, 320));
    tester.platformDispatcher.textScaleFactorTestValue = 2;
    addTearDown(() async {
      tester.platformDispatcher.clearTextScaleFactorTestValue();
      await tester.binding.setSurfaceSize(null);
    });
    final harness = await h.launch(
      tester,
      failure: const LocationFailure('denied'),
    );
    await tester.pumpAndSettle();
    await openRadius(tester);
    expect(tester.takeException(), isNull);
    expect(
      tester.getSize(find.byKey(const Key('radius-wheel'))).height,
      greaterThanOrEqualTo(36),
    );
    wheel(tester).onSelectedItemChanged!(2);
    await tester.pump();
    expect(harness.map!.searchRadiusM, 100);
    await tester.tap(find.text('Готово'));
    await tester.pumpAndSettle();
    expect(find.byKey(const Key('radius-wheel')), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'degraded GPS shows no search circle and radius is still editable',
    (tester) async {
      final harness = await h.launch(tester);
      await tester.pumpAndSettle();
      harness.location.updates.add(
        GeoFix(point: h.start, accuracyM: 500, timestamp: DateTime.now()),
      );
      await tester.pumpAndSettle();
      await openRadius(tester);
      expect(find.byKey(const Key('radius-gps-explanation')), findsOneWidget);
      expect(harness.map!.searchCenter, isNull);
      wheel(tester).onSelectedItemChanged!(1);
      await tester.pump();
      expect(harness.map!.searchRadiusM, 75);
      expect(harness.services.radii, isEmpty);
      await tester.tap(find.text('Готово'));
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
    },
  );
}
