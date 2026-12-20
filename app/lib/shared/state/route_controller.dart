import 'package:flutter/widgets.dart';

import '../data/route_repository.dart';
import '../models/route_result.dart';

class RouteController extends ChangeNotifier {
  RouteController({RouteRepository? repository})
    : repository = repository ?? DemoRouteRepository();

  final RouteRepository repository;
  DemoMapData? map;
  Place? origin;
  Place? destination;
  RouteResult? result;
  String? selectedRouteId;
  String? error;
  bool initializing = true;
  bool loading = false;
  TripStatus tripStatus = TripStatus.ready;
  bool _disposed = false;
  int _initialization = 0, _planning = 0;

  RouteOption? get selectedRoute {
    final routes = result?.options;
    if (routes == null || routes.isEmpty) return null;
    return routes.firstWhere(
      (route) => route.id == selectedRouteId,
      orElse: () => routes.first,
    );
  }

  Future<void> initialize() async {
    if (_disposed) return;
    final generation = ++_initialization;
    _planning++;
    loading = false;
    initializing = true;
    error = null;
    notifyListeners();
    try {
      final data = await repository.loadMap();
      if (_disposed || generation != _initialization) return;
      if (data.places.length < 2) throw StateError('Missing sample places');
      map = data;
      origin = data.places.first;
      destination = data.places[2 < data.places.length ? 2 : 1];
    } catch (_) {
      if (_disposed || generation != _initialization) return;
      error = 'The demo map could not load. Try again.';
    }
    initializing = false;
    notifyListeners();
  }

  void choosePlace(String id, {required bool isOrigin}) {
    if (loading) return;
    final place = map!.places.firstWhere((place) => place.id == id);
    if (isOrigin) {
      origin = place;
    } else {
      destination = place;
    }
    _invalidate();
  }

  void swapPlaces() {
    if (loading) return;
    final previous = origin;
    origin = destination;
    destination = previous;
    _invalidate();
  }

  void _invalidate() {
    result = null;
    selectedRouteId = null;
    tripStatus = TripStatus.ready;
    error = null;
    notifyListeners();
  }

  Future<bool> planRoute() async {
    if (_disposed ||
        initializing ||
        loading ||
        origin == null ||
        destination == null) {
      return false;
    }
    final generation = ++_planning;
    if (origin!.id == destination!.id) {
      error = 'Choose two different places.';
      notifyListeners();
      return false;
    }
    loading = true;
    error = null;
    notifyListeners();
    try {
      final routes = await repository.findRoutes(origin!, destination!);
      if (_disposed || generation != _planning) return false;
      if (routes.options.isEmpty) throw StateError('No sample routes');
      result = routes;
      selectedRouteId = routes.options.first.id;
      tripStatus = TripStatus.ready;
    } catch (_) {
      if (_disposed || generation != _planning) return false;
      error = 'Routes could not load. Try again or choose different places.';
    }
    loading = false;
    notifyListeners();
    return error == null;
  }

  void selectRoute(String id) {
    if (tripStatus == TripStatus.active) return;
    if (!(result?.options.any((route) => route.id == id) ?? false)) return;
    selectedRouteId = id;
    tripStatus = TripStatus.ready;
    notifyListeners();
  }

  void startTrip() {
    if (selectedRoute == null) return;
    tripStatus = TripStatus.active;
    notifyListeners();
  }

  void finishTrip() {
    if (tripStatus != TripStatus.active) return;
    tripStatus = TripStatus.arrived;
    notifyListeners();
  }

  void endTrip() {
    tripStatus = TripStatus.ready;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _initialization++;
    _planning++;
    super.dispose();
  }
}

class RouteScope extends InheritedNotifier<RouteController> {
  const RouteScope({
    super.key,
    required RouteController controller,
    required super.child,
  }) : super(notifier: controller);

  static RouteController of(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<RouteScope>()!.notifier!;
}
