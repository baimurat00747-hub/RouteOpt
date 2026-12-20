import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';

import 'map_screen_test.dart' as harness;

void main() {
  testWidgets('user pan stops GPS follow and follow can be resumed', (
    tester,
  ) async {
    final h = await harness.launch(tester);
    expect(find.byIcon(Icons.navigation), findsOneWidget);
    h.location.updates.add(harness.fix(point: harness.target));
    await tester.pump();
    expect(find.byIcon(Icons.navigation), findsOneWidget);
    h.map!.onEvent(const MapEvent('user_pan'));
    await tester.pump();
    expect(find.byIcon(Icons.navigation_outlined), findsOneWidget);
    h.location.updates.add(harness.fix());
    await tester.pump();
    expect(find.byIcon(Icons.navigation_outlined), findsOneWidget);
    await tester.tap(find.byIcon(Icons.navigation_outlined));
    await tester.pump();
    expect(find.byIcon(Icons.navigation), findsOneWidget);
  });
}
