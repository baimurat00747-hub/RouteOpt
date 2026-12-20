
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:integration_test/integration_test.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';

void main() {
  IntegrationTestWidgetsFlutterBinding.ensureInitialized();
  testWidgets(
    'device receives real Almaty intersections and reuses source cache',
    (tester) async {
      await tester.pumpWidget(
        const MaterialApp(
          home: Scaffold(
            body: Center(child: Text('Проверка дорожного источника…')),
          ),
        ),
      );
      final services = HttpMapServices();
      try {
        MapFailure? failure;
        final result = await tester.runAsync(() async {
          try {
            await services.saveRoadArea(
              const GeoPoint(lat: 43.23915445, lon: 76.9460637),
              250,
            );
            return await services.intersections(
              const GeoPoint(lat: 43.23915445, lon: 76.9460637),
              null,
              250,
            );
          } on MapFailure catch (e) {
            failure = e;
            return null;
          }
        });
        if (failure != null) {
          debugPrint('Sanitized source failure: ${failure!.code}');
          throw failure!;
        }
        expect(result, isNotEmpty);
        expect(result!.any((j) => j.approach.isNotEmpty), isTrue);
        final repeated = await tester.runAsync(
          () => services.intersections(
            const GeoPoint(lat: 43.23915445, lon: 76.9460637),
            null,
            250,
          ),
        );
        expect(repeated!.map((j) => j.id), result.map((j) => j.id));
        debugPrint(
          'Real-source junction count: ${result.length}; source cache reused.',
        );
      } on MapFailure catch (e) {
        debugPrint('Sanitized source failure: ${e.code}');
        rethrow;
      } finally {
        services.close();
      }
    },
    skip: !const bool.fromEnvironment('LIVE_INTERSECTIONS_SMOKE'),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
