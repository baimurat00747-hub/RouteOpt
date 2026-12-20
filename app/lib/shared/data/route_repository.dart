import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/services.dart';

import '../models/route_result.dart';


abstract class RouteRepository {
  Future<DemoMapData> loadMap();
  Future<RouteResult> findRoutes(Place origin, Place destination);
}

class DemoRouteRepository implements RouteRepository {
  @override
  Future<DemoMapData> loadMap() async => DemoMapData.fromJson(
    jsonDecode(await rootBundle.loadString('assets/maps/almaty_demo.json'))
        as Map<String, dynamic>,
  );

  @override
  Future<RouteResult> findRoutes(Place origin, Place destination) async {

    await Future<void>.delayed(const Duration(milliseconds: 350));
    final a = origin.point;
    final b = destination.point;
    final span = (a.x - b.x).abs() + (a.y - b.y).abs();
    final minutes = 8 + (span * 15).round();
    final distance = 2.0 + span * 7;
    final viaX = math.min(0.95, math.max(a.x, b.x) + 0.11);
    final viaY = a.y >= 0.5 ? 0.33 : 0.67;
    return RouteResult(
      origin: origin,
      destination: destination,
      options: [
        RouteOption(
          id: 'recommended',
          name: 'Suggested route',
          description: 'A sample route along the main avenues.',
          minutes: minutes,
          distanceKm: distance,
          recommended: true,
          path: [a, MapPoint(a.x, b.y), b],
        ),
        RouteOption(
          id: 'alternative',
          name: 'Alternative route',
          description: 'Another way across the city to compare.',
          minutes: minutes + 5,
          distanceKm: distance + 0.7,
          path: (a.x - b.x).abs() < 0.05
              ? [a, MapPoint(viaX, a.y), MapPoint(viaX, b.y), b]
              : [a, MapPoint(a.x, viaY), MapPoint(b.x, viaY), b],
        ),
      ],
    );
  }
}
