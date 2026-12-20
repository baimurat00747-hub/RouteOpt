import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:traffic_router/shared/data/route_repository.dart';
import 'package:traffic_router/shared/models/route_result.dart';
import 'package:traffic_router/shared/state/route_controller.dart';

class UnavailableRouteRepository extends DemoRouteRepository {
  @override
  Future<RouteResult> findRoutes(Place origin, Place destination) async =>
      throw StateError('Fixture failure');
}

class DelayedRouteRepository extends DemoRouteRepository {
  final maps = <Completer<DemoMapData>>[];
  final route = Completer<RouteResult>();
  @override
  Future<DemoMapData> loadMap() {
    final result = Completer<DemoMapData>();
    maps.add(result);
    return result.future;
  }

  @override
  Future<RouteResult> findRoutes(Place origin, Place destination) =>
      route.future;
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  test(
    'late demo initialization is ignored after dispose or a newer load',
    () async {
      final data = await DemoRouteRepository().loadMap();
      final repository = DelayedRouteRepository();
      final controller = RouteController(repository: repository);
      final old = controller.initialize(), current = controller.initialize();
      repository.maps[1].complete(data);
      await current;
      repository.maps[0].completeError(StateError('old fixture failure'));
      await old;
      expect(controller.error, isNull);
      final pending = controller.initialize();
      controller.dispose();
      repository.maps.last.complete(data);
      await pending;
    },
  );

  test('late demo planning is ignored after dispose', () async {
    final data = await DemoRouteRepository().loadMap();
    final repository = DelayedRouteRepository();
    final controller = RouteController(repository: repository);
    final initialized = controller.initialize();
    repository.maps.single.complete(data);
    await initialized;
    final planning = controller.planRoute();
    controller.dispose();
    repository.route.completeError(StateError('fixture failure after dispose'));
    expect(await planning, isFalse);
  });

  test('same-place validation prevents creating a journey', () async {
    final controller = RouteController();
    addTearDown(controller.dispose);
    await controller.initialize();
    controller.choosePlace(controller.origin!.id, isOrigin: false);
    expect(await controller.planRoute(), isFalse);
    expect(controller.result, isNull);
    expect(controller.error, 'Choose two different places.');
  });

  test(
    'route failure clears loading and lets the user edit and retry',
    () async {
      final controller = RouteController(
        repository: UnavailableRouteRepository(),
      );
      addTearDown(controller.dispose);
      await controller.initialize();
      expect(await controller.planRoute(), isFalse);
      expect(controller.loading, isFalse);
      expect(controller.error, contains('Try again'));
      controller.swapPlaces();
      expect(controller.error, isNull);
      expect(await controller.planRoute(), isFalse);
      expect(controller.loading, isFalse);
    },
  );

  test(
    'changing places invalidates old routes and active demo state',
    () async {
      final controller = RouteController();
      addTearDown(controller.dispose);
      await controller.initialize();
      await controller.planRoute();
      controller.startTrip();
      final origin = controller.origin;
      final destination = controller.destination;
      controller.swapPlaces();
      expect(controller.origin, destination);
      expect(controller.destination, origin);
      expect(controller.result, isNull);
      expect(controller.tripStatus, TripStatus.ready);
    },
  );
}
