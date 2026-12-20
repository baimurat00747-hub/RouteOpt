
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:traffic_router/core/config/env.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/mapgl_view.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'real MapGL style, tiles, A/B bridge and lifecycle',
    (tester) async {
      expect(
        Env.mapglApiKey,
        isNotEmpty,
        reason: 'Pass --dart-define-from-file=config/map.local.json',
      );
      final events = <MapEvent>[];
      final key = GlobalKey<MapGLViewState>();
      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: MapGLView(
              key: key,
              apiKey: Env.mapglApiKey,
              styleId: Env.mapglStyleId,
              onEvent: (event) {
                events.add(event);
                if (event.type != 'metrics') {
                  debugPrint('MapGL event: ${event.type}/${event.code ?? ""}');
                }
              },
              immersive: true,
            ),
          ),
        ),
      );
      for (
        var i = 0;
        i < 40 && !events.any((e) => e.type == 'ready' || e.type == 'error');
        i++
      ) {
        await tester.pump(const Duration(seconds: 1));
      }
      debugPrint('Captured events: ${events.map((e) => e.type).join(",")}');
      debugPrint(
        'Bridge state: ${await key.currentState!.controller!.runJavaScriptReturningResult("JSON.stringify(window.trafficMap.snapshot())")}',
      );
      expect(
        events.where((e) => e.type == 'error').map((e) => e.code),
        isEmpty,
      );
      expect(events.any((e) => e.type == 'style_loaded'), isTrue);
      expect(events.any((e) => e.type == 'ready'), isTrue);
      final controller = key.currentState!.controller!;
      await controller.runJavaScript(
        'window.trafficMap.setPoints({A:{lat:43.23825,lon:76.94550},B:{lat:43.239,lon:76.946}})',
      );
      Object decodeSnapshot(Object value) {
        final decoded = value is String ? jsonDecode(value) : value;
        return decoded is String ? jsonDecode(decoded) : decoded;
      }

      final initial =
          decodeSnapshot(
                await controller.runJavaScriptReturningResult(
                  'JSON.stringify(window.trafficMap.snapshot())',
                ),
              )
              as Map;
      expect(initial['immersiveRoads'], isTrue);
      expect(initial['canvasWidth'], greaterThan(0));
      expect(initial['canvasHeight'], greaterThan(0));
      expect(initial['markerCount'], 2);


      for (final point in [
        const GeoPoint(lat: 43.23825, lon: 76.94550),
        const GeoPoint(lat: 43.21820, lon: 76.92930),
        const GeoPoint(lat: 43.26950, lon: 76.92950),
      ]) {
        final metricsBefore = events.where((e) => e.type == 'metrics').length;
        await controller.runJavaScript(
          'window.trafficMap.setView(${jsonEncode(point.toJson())},18)',
        );
        for (
          var i = 0;
          i < 30 &&
              events.where((e) => e.type == 'metrics').length == metricsBefore;
          i++
        ) {
          await tester.pump(const Duration(seconds: 1));
        }
        expect(
          events.where((e) => e.type == 'metrics').length,
          greaterThan(metricsBefore),
        );

        final snapshot = await controller.runJavaScriptReturningResult(
          'JSON.stringify(window.trafficMap.snapshot())',
        );
        debugPrint('MapGL inspection ${point.label}: $snapshot');
      }
      final stateBeforePause = key.currentState;
      final readyEvents = events.where((e) => e.type == 'ready').length;
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.paused);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.pump();
      expect(key.currentState, same(stateBeforePause));
      expect(key.currentState!.controller, same(controller));
      expect(events.any((e) => e.code == 'paused'), isFalse);
      expect(events.where((e) => e.type == 'ready').length, readyEvents);
      final resumed =
          decodeSnapshot(
                await controller.runJavaScriptReturningResult(
                  'JSON.stringify(window.trafficMap.snapshot())',
                ),
              )
              as Map;
      expect(resumed['markerCount'], initial['markerCount']);
      await tester.pumpWidget(const SizedBox.shrink());
    },
    timeout: const Timeout(Duration(minutes: 4)),
  );
}
