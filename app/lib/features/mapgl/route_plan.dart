import 'map_contract.dart';
import 'map_services.dart' show CarRoute;

enum RoutePlanSource { externalProvider, localGraph }

enum RouteDurationBasis { providerEstimate, staticProfile }

class RouteSnap {
  const RouteSnap(this.location, this.distanceM);
  final GeoPoint location;
  final double distanceM;
}

class RouteGraphMetadata {
  const RouteGraphMetadata({
    required this.version,
    required this.source,
    required this.sourceTimestamp,
    required this.attribution,
  });
  final String version;
  final String source;
  final DateTime sourceTimestamp;
  final String attribution;
}


class RoutePlan {
  RoutePlan._({
    required this.source,
    required this.durationBasis,
    required this.generatedAt,
    required this.requestedOrigin,
    required this.requestedDestination,
    required List<GeoPoint> geometry,
    required this.distanceM,
    required this.durationS,
    this.snappedOrigin,
    this.snappedDestination,
    this.graph,
    List<String> edgeIds = const [],
    List<String> warnings = const [],
  }) : geometry = List.unmodifiable(geometry),
       edgeIds = List.unmodifiable(edgeIds),
       warnings = List.unmodifiable(warnings);
  final RoutePlanSource source;
  final RouteDurationBasis durationBasis;


  final DateTime generatedAt;
  final GeoPoint requestedOrigin;
  final GeoPoint requestedDestination;
  final List<GeoPoint> geometry;
  final double distanceM;
  final double durationS;
  final RouteSnap? snappedOrigin;
  final RouteSnap? snappedDestination;
  final RouteGraphMetadata? graph;
  final List<String> edgeIds;
  final List<String> warnings;

  factory RoutePlan.fromProvider(
    CarRoute route, {
    required GeoPoint origin,
    required GeoPoint destination,
    required DateTime receivedAt,
  }) {
    _point(origin);
    _point(destination);
    if (route.geometry.length < 2 || route.geometry.length > 4096) {
      throw const FormatException('Invalid geometry');
    }
    for (final p in route.geometry) {
      _point(p);
    }
    _nonnegative(route.distanceM);
    _nonnegative(route.durationS);
    return RoutePlan._(
      source: RoutePlanSource.externalProvider,
      durationBasis: RouteDurationBasis.providerEstimate,
      generatedAt: receivedAt.toUtc(),
      requestedOrigin: origin,
      requestedDestination: destination,
      geometry: route.geometry,
      distanceM: route.distanceM,
      durationS: route.durationS,
    );
  }

  factory RoutePlan.fromBackendV1(
    Object? value, {
    required GeoPoint origin,
    required GeoPoint destination,
  }) {
    _point(origin);
    _point(destination);
    final m = _map(value, {
      'api_version',
      'provider',
      'strategy',
      'graph_version',
      'graph_source',
      'graph_source_timestamp',
      'graph_attribution',
      'generated_at',
      'geometry',
      'distance_m',
      'duration_s',
      'duration_basis',
      'edge_ids',
      'snapped_origin',
      'snapped_destination',
      'traffic_status',
      'forecast_status',
      'warnings',
    });
    if (m['api_version'] != 1 ||
        m['api_version'] is! int ||
        m['provider'] != 'local_graph' ||
        m['strategy'] != 'static_fastest' ||
        m['duration_basis'] != 'static_profile' ||
        m['traffic_status'] != 'not_connected' ||
        m['forecast_status'] != 'not_requested' ||
        !const ['osm', 'fixture'].contains(m['graph_source'])) {
      throw const FormatException('Unsupported route contract');
    }
    final g = _map(m['geometry'], {'type', 'coordinates'});
    if (g['type'] != 'LineString' || g['coordinates'] is! List) {
      throw const FormatException('Invalid geometry');
    }
    final coords = g['coordinates'] as List;
    if (coords.length < 2 || coords.length > 4096) {
      throw const FormatException('Invalid geometry');
    }
    final geometry = coords.map((v) {
      if (v is! List || v.length != 2) {
        throw const FormatException('Invalid coordinate');
      }
      return _parsePoint({'lat': v[1], 'lon': v[0]});
    }).toList();
    return RoutePlan._(
      source: RoutePlanSource.localGraph,
      durationBasis: RouteDurationBasis.staticProfile,
      generatedAt: _time(m['generated_at']),
      requestedOrigin: origin,
      requestedDestination: destination,
      geometry: geometry,
      distanceM: _number(m['distance_m']),
      durationS: _number(m['duration_s']),
      snappedOrigin: _snap(m['snapped_origin']),
      snappedDestination: _snap(m['snapped_destination']),
      graph: RouteGraphMetadata(
        version: _string(m['graph_version']),
        source: m['graph_source'] as String,
        sourceTimestamp: _time(m['graph_source_timestamp']),
        attribution: _string(m['graph_attribution']),
      ),
      edgeIds: _strings(m['edge_ids']),
      warnings: _strings(m['warnings']),
    );
  }
}

Map _map(Object? v, Set<String> keys) {
  if (v is! Map || v.length != keys.length || !keys.every(v.containsKey)) {
    throw const FormatException('Invalid object');
  }
  return v;
}

String _string(Object? v) {
  if (v is! String || v.trim().isEmpty) {
    throw const FormatException('Invalid string');
  }
  return v;
}

List<String> _strings(Object? v) {
  if (v is! List) throw const FormatException('Invalid list');
  return v.map(_string).toList();
}

double _number(Object? v) {
  if (v is! num || !v.isFinite || v < 0) {
    throw const FormatException('Invalid measurement');
  }
  return v.toDouble();
}

void _nonnegative(double v) {
  _number(v);
}

void _point(GeoPoint p) {
  if (GeoPoint.parse(p.toJson()) == null) {
    throw const FormatException('Invalid coordinate');
  }
}

GeoPoint _parsePoint(Object? v) {
  _map(v, {'lat', 'lon'});
  return GeoPoint.parse(v) ??
      (throw const FormatException('Invalid coordinate'));
}

RouteSnap _snap(Object? v) {
  final m = _map(v, {'location', 'distance_m'});
  return RouteSnap(_parsePoint(m['location']), _number(m['distance_m']));
}

DateTime _time(Object? v) {
  if (v is! String ||
      !RegExp(r'(Z|[+-]\d\d:\d\d)$', caseSensitive: false).hasMatch(v)) {
    throw const FormatException('Timezone required');
  }
  final d = DateTime.tryParse(v);
  if (d == null) throw const FormatException('Invalid timestamp');
  return d.toUtc();
}
