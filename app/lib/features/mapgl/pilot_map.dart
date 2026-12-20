import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:http/http.dart' as http;

import 'bounded_http.dart';
import 'map_contract.dart';

class PilotMap extends StatefulWidget {
  const PilotMap({
    super.key,
    required this.baseUrl,
    required this.onEvent,
    required this.markers,
    required this.route,
    this.client,
  });

  final String baseUrl;
  final ValueChanged<MapEvent> onEvent;
  final List<GeoPoint> markers;
  final List<GeoPoint> route;
  final http.Client? client;

  @override
  State<PilotMap> createState() => PilotMapState();
}

class PilotMapState extends State<PilotMap> {
  late final _http = BoundedHttp(widget.client);
  final _transform = TransformationController();
  _PilotData? _data;
  Size _viewport = Size.zero;

  @override
  void initState() {
    super.initState();
    _load();
  }

  Future<void> _load() async {
    try {
      final base = Uri.parse(widget.baseUrl);
      if (!const {'http', 'https'}.contains(base.scheme) ||
          base.host.isEmpty ||
          base.userInfo.isNotEmpty ||
          base.hasQuery ||
          base.hasFragment) {
        throw const FormatException('Invalid backend URL');
      }
      final prefix = base.path.endsWith('/') ? base.path : '${base.path}/';
      final response = await _http.send(
        method: 'GET',
        uri: base.replace(path: '${prefix}api/v1/pilot/map'),
        maxBytes: 4 * 1024 * 1024,
        timeout: const Duration(seconds: 10),
        shouldReadBody: (status) => status == 200,
      );
      if (!mounted) return;
      if (response.statusCode != 200) {
        widget.onEvent(
          MapEvent(
            'error',
            code: response.statusCode == 503
                ? 'pilot_unavailable'
                : 'pilot_network',
          ),
        );
        return;
      }
      final data = _PilotData.parse(
        jsonDecode(utf8.decode(response.bodyBytes)),
      );
      setState(() => _data = data);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) widget.onEvent(const MapEvent('ready'));
      });
    } on Exception {
      if (mounted) {
        widget.onEvent(const MapEvent('error', code: 'pilot_network'));
      }
    }
  }

  void reset() => _transform.value = Matrix4.identity();

  void focus(GeoPoint point, {double? scale}) {
    final data = _data;
    if (data == null || _viewport.isEmpty || !data.contains(point)) return;
    _center(
      data.project(point, _viewport),
      scale ?? _transform.value.getMaxScaleOnAxis(),
    );
  }

  void zoom(double delta) {
    if (_viewport.isEmpty) return;
    final middle = _viewport.center(Offset.zero);
    _center(
      _transform.toScene(middle),
      _transform.value.getMaxScaleOnAxis() * math.pow(1.5, delta),
    );
  }

  void fit(List<GeoPoint> points, EdgeInsets padding) {
    final data = _data;
    if (data == null || _viewport.isEmpty || points.isEmpty) return;
    final projected = points
        .map((point) => data.project(point, _viewport))
        .toList();
    final rect = Rect.fromLTRB(
      projected.map((p) => p.dx).reduce(math.min),
      projected.map((p) => p.dy).reduce(math.min),
      projected.map((p) => p.dx).reduce(math.max),
      projected.map((p) => p.dy).reduce(math.max),
    );
    final view = padding.deflateRect(Offset.zero & _viewport);
    final scale = math.min(
      math.max(1, view.width - 32) / math.max(1, rect.width),
      math.max(1, view.height - 32) / math.max(1, rect.height),
    );
    if (view.isEmpty) {
      _center(rect.center, scale);
    } else {
      _center(rect.center, scale, target: view.center);
    }
  }

  void _center(Offset point, double scale, {Offset? target}) {
    final zoom = scale.clamp(1.0, 8.0);
    final offset = (target ?? _viewport.center(Offset.zero)) - point * zoom;
    _transform.value = Matrix4.diagonal3Values(zoom, zoom, 1)
      ..setTranslationRaw(offset.dx, offset.dy, 0);
  }

  @override
  void dispose() {
    _http.close();
    _transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final data = _data;
    if (data == null) return const ColoredBox(color: Color(0xffe0ebe3));
    return LayoutBuilder(
      builder: (context, constraints) {
        _viewport = constraints.biggest;
        return Stack(
          children: [
            Positioned.fill(
              child: InteractiveViewer(
                transformationController: _transform,
                minScale: 1,
                maxScale: 8,
                boundaryMargin: const EdgeInsets.all(60),
                onInteractionStart: (_) =>
                    widget.onEvent(const MapEvent('user_pan')),
                child: GestureDetector(
                  onTapUp: (event) {
                    final point = data.unproject(
                      event.localPosition,
                      _viewport,
                    );
                    if (data.contains(point)) {
                      widget.onEvent(MapEvent('tap', point: point));
                    }
                  },
                  child: CustomPaint(
                    painter: _PilotPainter(data, widget.route, widget.markers),
                    child: const SizedBox.expand(),
                  ),
                ),
              ),
            ),
            Positioned(
              right: 8,
              top: 104,
              child: IgnorePointer(
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: const Color(0xeef8fbf8),
                    borderRadius: BorderRadius.circular(4),
                  ),
                  child: Padding(
                    padding: const EdgeInsets.all(4),
                    child: Text(
                      'Пилот Алматы · ${data.attribution.split(';').first}',
                      style: const TextStyle(
                        color: Color(0xff18302a),
                        fontSize: 10,
                      ),
                    ),
                  ),
                ),
              ),
            ),
          ],
        );
      },
    );
  }
}

class _PilotData {
  const _PilotData(this.sw, this.ne, this.roads, this.attribution);
  final GeoPoint sw, ne;
  final List<List<GeoPoint>> roads;
  final String attribution;

  factory _PilotData.parse(dynamic data) {
    if (data is! Map ||
        data['type'] != 'FeatureCollection' ||
        data['bounds'] is! Map ||
        data['features'] is! List ||
        data['attribution'] is! String) {
      throw const FormatException('Invalid pilot envelope');
    }
    final b = data['bounds'] as Map;
    final sw = GeoPoint.parse({'lat': b['south'], 'lon': b['west']});
    final ne = GeoPoint.parse({'lat': b['north'], 'lon': b['east']});
    if (sw == null || ne == null || sw.lat >= ne.lat || sw.lon >= ne.lon) {
      throw const FormatException('Invalid pilot bounds');
    }
    final roads = <List<GeoPoint>>[];
    for (final feature in data['features'] as List) {
      if (feature is! Map || feature['geometry'] is! Map) {
        throw const FormatException('Invalid pilot road');
      }
      final geometry = feature['geometry'] as Map;
      if (geometry['type'] != 'MultiLineString' ||
          geometry['coordinates'] is! List) {
        throw const FormatException('Invalid pilot geometry');
      }
      for (final line in geometry['coordinates'] as List) {
        if (line is! List) throw const FormatException('Invalid line');
        final points = <GeoPoint>[];
        for (final coordinate in line) {
          if (coordinate is! List || coordinate.length != 2) {
            throw const FormatException('Invalid coordinate');
          }
          final point = GeoPoint.parse({
            'lat': coordinate[1],
            'lon': coordinate[0],
          });
          if (point == null) throw const FormatException('Invalid coordinate');
          points.add(point);
        }
        if (points.length > 1) roads.add(points);
      }
    }
    return _PilotData(sw, ne, roads, data['attribution'] as String);
  }

  bool contains(GeoPoint p) =>
      p.lat >= sw.lat && p.lat <= ne.lat && p.lon >= sw.lon && p.lon <= ne.lon;

  Rect _frame(Size size) {
    final ratio =
        (ne.lon - sw.lon) *
        math.cos((ne.lat + sw.lat) * math.pi / 360) /
        (ne.lat - sw.lat);
    final height = math.min(size.height * .94, size.width * .94 / ratio);
    return Rect.fromCenter(
      center: size.center(Offset.zero),
      width: height * ratio,
      height: height,
    );
  }

  Offset project(GeoPoint p, Size size) {
    final frame = _frame(size);
    return Offset(
      frame.left + frame.width * (p.lon - sw.lon) / (ne.lon - sw.lon),
      frame.top + frame.height * (ne.lat - p.lat) / (ne.lat - sw.lat),
    );
  }

  GeoPoint unproject(Offset p, Size size) {
    final frame = _frame(size);
    return GeoPoint(
      lat: ne.lat - (p.dy - frame.top) / frame.height * (ne.lat - sw.lat),
      lon: sw.lon + (p.dx - frame.left) / frame.width * (ne.lon - sw.lon),
    );
  }
}

class _PilotPainter extends CustomPainter {
  _PilotPainter(this.data, this.route, this.markers);
  final _PilotData data;
  final List<GeoPoint> route, markers;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawColor(const Color(0xffe0ebe3), BlendMode.src);
    final roads = Path();
    void add(Path path, List<GeoPoint> points) {
      for (var i = 0; i < points.length; i++) {
        final p = data.project(points[i], size);
        if (i == 0) {
          path.moveTo(p.dx, p.dy);
        } else {
          path.lineTo(p.dx, p.dy);
        }
      }
    }

    for (final road in data.roads) {
      add(roads, road);
    }
    canvas.drawPath(
      roads,
      Paint()
        ..color = const Color(0xfffdfdf9)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2,
    );
    final line = Path();
    add(line, route);
    canvas.drawPath(
      line,
      Paint()
        ..color = const Color(0xff17644f)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    final pin = Paint()..color = const Color(0xff18302a);
    for (final point in markers.where(data.contains)) {
      canvas.drawCircle(data.project(point, size), 5, pin);
    }
  }

  @override
  bool shouldRepaint(_PilotPainter oldDelegate) =>
      oldDelegate.data != data ||
      oldDelegate.route != route ||
      oldDelegate.markers != markers;
}
