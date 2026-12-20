class MapPoint {
  const MapPoint(this.x, this.y);

  final double x;
  final double y;

  factory MapPoint.fromJson(List<dynamic> json) =>
      MapPoint((json[0] as num).toDouble(), (json[1] as num).toDouble());
}

class Place {
  const Place({
    required this.id,
    required this.name,
    required this.detail,
    required this.point,
  });

  final String id;
  final String name;
  final String detail;
  final MapPoint point;

  factory Place.fromJson(Map<String, dynamic> json) => Place(
    id: json['id'] as String,
    name: json['name'] as String,
    detail: json['detail'] as String,
    point: MapPoint(
      (json['x'] as num).toDouble(),
      (json['y'] as num).toDouble(),
    ),
  );
}

class MapLabel {
  const MapLabel(this.text, this.point);
  final String text;
  final MapPoint point;
}

class DemoMapData {
  const DemoMapData({
    required this.places,
    required this.roads,
    required this.labels,
  });
  final List<Place> places;
  final List<List<MapPoint>> roads;
  final List<MapLabel> labels;

  factory DemoMapData.fromJson(Map<String, dynamic> json) => DemoMapData(
    places: (json['places'] as List<dynamic>)
        .map((item) => Place.fromJson(item as Map<String, dynamic>))
        .toList(),
    roads: (json['roads'] as List<dynamic>)
        .map(
          (road) => (road as List<dynamic>)
              .map((point) => MapPoint.fromJson(point as List<dynamic>))
              .toList(),
        )
        .toList(),
    labels: (json['labels'] as List<dynamic>).map((item) {
      final value = item as Map<String, dynamic>;
      return MapLabel(
        value['text'] as String,
        MapPoint(
          (value['x'] as num).toDouble(),
          (value['y'] as num).toDouble(),
        ),
      );
    }).toList(),
  );
}

class RouteOption {
  const RouteOption({
    required this.id,
    required this.name,
    required this.description,
    required this.minutes,
    required this.distanceKm,
    required this.path,
    this.recommended = false,
  });

  final String id;
  final String name;
  final String description;
  final int minutes;
  final double distanceKm;
  final List<MapPoint> path;
  final bool recommended;
}

class RouteResult {
  const RouteResult({
    required this.origin,
    required this.destination,
    required this.options,
  });
  final Place origin;
  final Place destination;
  final List<RouteOption> options;
}

enum TripStatus { ready, active, arrived }
