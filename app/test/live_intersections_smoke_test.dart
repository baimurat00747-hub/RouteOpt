import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
    'live nearby OSM roads without local backend',
    () async {


      final directory = await Directory.systemTemp.createTemp(
        'live-osm-source-',
      );
      final store = RoadPackageStore(
        directory: () async => directory,
        bundle: () async => null,
      );
      final services = HttpMapServices(roadStore: store);
      try {
        await services.saveRoadArea(
          const GeoPoint(lat: 43.23915445, lon: 76.9460637),
          250,
        );
        final items = await services.intersections(
          const GeoPoint(lat: 43.23915445, lon: 76.9460637),
          null,
          250,
        );
        expect(items, isNotEmpty);
        expect(
          items.every(
            (i) =>
                i.location.distanceTo(
                  const GeoPoint(lat: 43.23915445, lon: 76.9460637),
                ) <=
                250,
          ),
          isTrue,
        );
        expect(items.any((i) => i.approach.isNotEmpty), isTrue);
      } on MapFailure catch (e) {
        fail('OSM acquisition failed: ${e.code}');
      } finally {
        services.close();
        store.dispose();
        await directory.delete(recursive: true);
      }
    },
    skip: !const bool.fromEnvironment('LIVE_INTERSECTIONS_SMOKE'),
    timeout: const Timeout(Duration(minutes: 2)),
  );
}
