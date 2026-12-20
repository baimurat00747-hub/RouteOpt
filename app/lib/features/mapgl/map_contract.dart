import 'dart:convert';
import 'dart:math' as math;


class GeoPoint {
  const GeoPoint({required this.lat, required this.lon});
  final double lat;
  final double lon;

  static GeoPoint? parse(Object? value) {
    if (value is! Map) return null;
    final lat = value['lat'];
    final lon = value['lon'];
    if (lat is! num ||
        lon is! num ||
        !lat.isFinite ||
        !lon.isFinite ||
        lat.abs() > 90 ||
        lon.abs() > 180) {
      return null;
    }
    return GeoPoint(lat: lat.toDouble(), lon: lon.toDouble());
  }

  Map<String, double> toJson() => {'lat': lat, 'lon': lon};
  String get label => '${lat.toStringAsFixed(5)}, ${lon.toStringAsFixed(5)}';

  double distanceTo(GeoPoint other) {
    final a = lat * math.pi / 180;
    final b = other.lat * math.pi / 180;
    final h =
        math.pow(math.sin((b - a) / 2), 2) +
        math.cos(a) *
            math.cos(b) *
            math.pow(math.sin((other.lon - lon) * math.pi / 360), 2);
    return 2 * 6371008.8 * math.asin(math.sqrt(h.clamp(0, 1)));
  }

  double bearingTo(GeoPoint other) {
    final a = lat * math.pi / 180;
    final b = other.lat * math.pi / 180;
    final delta = (other.lon - lon) * math.pi / 180;
    return (math.atan2(
                  math.sin(delta) * math.cos(b),
                  math.cos(a) * math.sin(b) -
                      math.sin(a) * math.cos(b) * math.cos(delta),
                ) *
                180 /
                math.pi +
            360) %
        360;
  }
}




class MapCamera {
  const MapCamera(this.center, this.zoom, [this.bounds = const []]);
  final GeoPoint center;
  final double zoom;


  final List<GeoPoint> bounds;
}

class MapEvent {
  const MapEvent(
    this.type, {
    this.point,
    this.code,
    this.intersectionId,
    this.generation,
    this.resources = 0,
    this.tiles = 0,
    this.camera,
    this.user = false,
    this.index,
  });
  final String type;
  final GeoPoint? point;
  final String? code;
  final String? intersectionId;
  final int? generation;
  final int resources;
  final int tiles;


  final MapCamera? camera;


  final bool user;


  final int? index;

  static List<GeoPoint> _bounds(Object? value) {
    if (value is! Map) return const [];
    final sw = GeoPoint.parse(value['sw']), ne = GeoPoint.parse(value['ne']);
    if (sw == null ||
        ne == null ||
        sw.lat >= ne.lat ||
        sw.lon >= ne.lon ||
        ne.lat - sw.lat > 5 ||
        ne.lon - sw.lon > 5) {
      return const [];
    }
    return [sw, ne];
  }

  static MapCamera? _camera(Map<dynamic, dynamic> data) {
    final center = GeoPoint.parse(data['center']);
    final zoom = data['zoom'];
    if (center == null || zoom is! num || !zoom.isFinite) return null;
    if (zoom < 0 || zoom > 24) return null;
    return MapCamera(center, zoom.toDouble(), _bounds(data['bounds']));
  }

  static MapEvent? parse(String message) {
    if (message.length > 2048) return null;
    try {
      final data = jsonDecode(message);
      if (data is! Map || data['version'] != 1) return null;
      final type = data['type'];
      if (!const {
        'sdk_loaded',
        'style_loaded',
        'ready',
        'tap',
        'intersection_tap',
        'user_pan',
        'error',
        'metrics',
        'camera',
        'result_tap',
      }.contains(type)) {
        return null;
      }
      final point = GeoPoint.parse(data['point']);
      if (type == 'tap' && point == null) return null;
      final camera = type == 'camera' ? _camera(data) : null;
      if (type == 'camera' && camera == null) return null;
      if (type == 'result_tap' &&
          (data['index'] is! int ||
              data['index'] < 0 ||
              data['index'] >= 500 ||
              data['generation'] is! int ||
              data['generation'] < 0)) {
        return null;
      }
      if (type == 'intersection_tap' &&
          (data['id'] is! String ||
              !RegExp(r'^[A-Za-z0-9_:.-]{1,512}$').hasMatch(data['id']) ||
              data['generation'] is! int ||
              data['generation'] < 0)) {
        return null;
      }
      const codes = {
        'unsupported',
        'missing_key',
        'timeout',
        'style',
        'initialization',
        'offline',
        'network',
        'access',
        'quota',
        'paused',
      };
      final code = codes.contains(data['code'])
          ? data['code'] as String
          : 'network';
      int count(String name) =>
          data[name] is int && data[name] >= 0 ? data[name] as int : 0;
      return MapEvent(
        type as String,
        point: point,
        intersectionId: type == 'intersection_tap'
            ? data['id'] as String
            : null,
        generation: type == 'intersection_tap' || type == 'result_tap'
            ? data['generation'] as int
            : null,
        code: type == 'error' ? code : null,
        resources: count('resources'),
        tiles: count('tiles'),
        camera: camera,
        user: type == 'camera' && data['user'] == true,
        index: type == 'result_tap' ? data['index'] as int : null,
      );
    } on FormatException {
      return null;
    }
  }
}

const almatyCenter = GeoPoint(lat: 43.23825, lon: 76.94550);



List<GeoPoint> boundsOf(Iterable<GeoPoint> points) {
  if (points.isEmpty) return const [];
  var south = 90.0, north = -90.0, west = 180.0, east = -180.0;
  for (final p in points) {
    south = math.min(south, p.lat);
    north = math.max(north, p.lat);
    west = math.min(west, p.lon);
    east = math.max(east, p.lon);
  }
  return [GeoPoint(lat: south, lon: west), GeoPoint(lat: north, lon: east)];
}
