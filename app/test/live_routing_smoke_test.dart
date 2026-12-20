import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';


void main() {
  test(
    'live 2GIS car route and parser',
    () async {
      const origin = GeoPoint(lat: 43.23915445, lon: 76.9460637);
      const destination = GeoPoint(lat: 43.2415, lon: 76.9448);
      final services = HttpMapServices();
      try {
        final route = await services.route(origin, destination);
        expect(route.geometry.length, greaterThan(1));
        expect(route.distanceM, greaterThan(0));
        expect(route.durationS, greaterThan(0));
        expect(route.geometry.first.distanceTo(origin), lessThan(100));
        expect(route.geometry.last.distanceTo(destination), lessThan(100));
      } finally {
        services.close();
      }
    },
    skip: !const bool.fromEnvironment('LIVE_ROUTING_SMOKE'),
  );
}
