import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:traffic_router/features/mapgl/map_contract.dart';
import 'package:traffic_router/features/mapgl/map_services.dart';
import 'package:traffic_router/features/mapgl/place_search.dart';
import 'package:traffic_router/features/mapgl/provider_usage.dart';
import 'package:traffic_router/features/mapgl/road_package_store.dart';

void main() {
  test('window expires at boundary and backward clock does not reset it', () {
    var now = DateTime.utc(2026);
    final policy = LocalProviderUsagePolicy(clock: () => now, maxAttempts: 1);
    expect(policy.tryAcquire(ProviderCapability.routing), isTrue);
    now = now.subtract(const Duration(minutes: 1));
    expect(policy.tryAcquire(ProviderCapability.routing), isFalse);
    now = DateTime.utc(2026).add(const Duration(seconds: 59));
    expect(policy.tryAcquire(ProviderCapability.routing), isFalse);
    now = now.add(const Duration(seconds: 1));
    expect(policy.tryAcquire(ProviderCapability.routing), isTrue);
  });

  test(
    'shared adapters account errors and keep capabilities separate',
    () async {
      var now = DateTime.utc(2026);
      final policy = LocalProviderUsagePolicy(clock: () => now, maxAttempts: 1);
      var calls = 0;
      final client = MockClient((_) async {
        calls++;
        return http.Response('', 503);
      });
      PlaceSearch search() =>
          PlaceSearch(key: 'fixture', client: client, usagePolicy: policy);
      HttpMapServices route() => HttpMapServices(
        routingKey: 'fixture',
        client: client,
        usagePolicy: policy,
        roadStore: RoadPackageStore.inMemory(),
      );
      final first = search();
      final second = search();
      final routing = route();
      addTearDown(first.close);
      addTearDown(second.close);
      addTearDown(routing.close);
      const point = GeoPoint(lat: 43.2, lon: 76.9);
      const destination = GeoPoint(lat: 43.21, lon: 76.91);
      await expectLater(first.search('address'), throwsA(isA<MapFailure>()));
      await expectLater(
        second.search('address'),
        throwsA(isA<MapFailure>().having((e) => e.code, 'code', 'quota')),
      );
      await expectLater(
        routing.route(point, destination),
        throwsA(
          isA<MapFailure>().having((e) => e.code, 'code', isNot('quota')),
        ),
      );
      await expectLater(
        routing.route(point, destination),
        throwsA(isA<MapFailure>().having((e) => e.code, 'code', 'quota')),
      );
      expect(calls, 2);
      now = now.add(const Duration(minutes: 1));
      await expectLater(
        second.search('address'),
        throwsA(
          isA<MapFailure>().having((e) => e.code, 'code', isNot('quota')),
        ),
      );
      expect(calls, 3);
    },
  );

  test('default ledger survives recreation of adapters', () async {
    var calls = 0;
    final client = MockClient((_) async {
      calls++;
      return http.Response('', 503);
    });
    for (var i = 0; i < 6; i++) {
      final service = PlaceSearch(key: 'fixture', client: client);
      await expectLater(
        service.search('address'),
        throwsA(
          isA<MapFailure>().having(
            (e) => e.code,
            'code',
            i == 5 ? 'quota' : 'network',
          ),
        ),
      );
      service.close();
    }
    expect(calls, 5);
  });
}
