import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../models/route_result.dart';


class SchematicMap extends StatefulWidget {
  const SchematicMap({
    super.key,
    required this.data,
    this.routes = const [],
    this.selectedId,
    this.origin,
    this.destination,
    this.arrived = false,
    this.height = 310,
  });
  final DemoMapData data;
  final List<RouteOption> routes;
  final String? selectedId;
  final Place? origin;
  final Place? destination;
  final bool arrived;
  final double height;

  @override
  State<SchematicMap> createState() => _SchematicMapState();
}

class _SchematicMapState extends State<SchematicMap> {
  final transform = TransformationController();

  @override
  void dispose() {
    transform.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => ClipRRect(
    borderRadius: BorderRadius.circular(22),
    child: SizedBox(
      height: widget.height,
      child: Stack(
        children: [
          Positioned.fill(
            child: Semantics(
              label:
                  'Illustrative Almaty map. Sample routes only. '
                  'From ${widget.origin?.name ?? 'point A'} to ${widget.destination?.name ?? 'point B'}.',
              image: true,
              child: InteractiveViewer(
                transformationController: transform,
                minScale: 1,
                maxScale: 3,
                child: SizedBox.expand(
                  child: CustomPaint(
                    painter: _MapPainter(
                      data: widget.data,
                      routes: widget.routes,
                      selectedId: widget.selectedId,
                      origin: widget.origin,
                      destination: widget.destination,
                      arrived: widget.arrived,
                    ),
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 16,
            top: 16,
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
              decoration: BoxDecoration(
                color: Colors.white.withValues(alpha: 0.94),
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'SCHEMATIC MAP',
                style: TextStyle(
                  fontSize: 9,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 1.4,
                  color: AppColors.muted,
                ),
              ),
            ),
          ),
          const Positioned(
            right: 18,
            top: 18,
            child: Column(
              children: [
                Text(
                  'N',
                  style: TextStyle(fontSize: 10, fontWeight: FontWeight.w700),
                ),
                Icon(Icons.navigation, size: 18, color: AppColors.ink),
              ],
            ),
          ),
          Positioned(
            right: 12,
            bottom: 12,
            child: IconButton.filledTonal(
              tooltip: 'Reset map view',
              onPressed: () => transform.value = Matrix4.identity(),
              icon: const Icon(Icons.center_focus_strong, size: 20),
              style: IconButton.styleFrom(
                backgroundColor: Colors.white,
                foregroundColor: AppColors.ink,
              ),
            ),
          ),
          if (widget.routes.isNotEmpty)
            Positioned(
              left: 16,
              bottom: 16,
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 8,
                ),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.95),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(width: 18, height: 4, color: AppColors.teal),
                    const SizedBox(width: 6),
                    const Text('Selected', style: TextStyle(fontSize: 10)),
                    if (widget.routes.length > 1) ...[
                      const SizedBox(width: 12),
                      Container(width: 18, height: 4, color: AppColors.amber),
                      const SizedBox(width: 6),
                      const Text('Other', style: TextStyle(fontSize: 10)),
                    ],
                  ],
                ),
              ),
            ),
        ],
      ),
    ),
  );
}

class _MapPainter extends CustomPainter {
  _MapPainter({
    required this.data,
    required this.routes,
    required this.selectedId,
    required this.origin,
    required this.destination,
    required this.arrived,
  });
  final DemoMapData data;
  final List<RouteOption> routes;
  final String? selectedId;
  final Place? origin;
  final Place? destination;
  final bool arrived;

  Offset _at(MapPoint point, Size size) =>
      Offset(point.x * size.width, point.y * size.height);

  Path _path(List<MapPoint> points, Size size) {
    final path = Path()
      ..moveTo(points.first.x * size.width, points.first.y * size.height);
    for (final point in points.skip(1)) {
      path.lineTo(point.x * size.width, point.y * size.height);
    }
    return path;
  }

  @override
  void paint(Canvas canvas, Size size) {
    canvas.drawRect(
      Offset.zero & size,
      Paint()..color = const Color(0xFFE7EEF0),
    );
    final parkPaint = Paint()..color = const Color(0xFFD4E5DC);
    for (final rect in [
      const Rect.fromLTWH(0.05, 0.68, 0.23, 0.15),
      const Rect.fromLTWH(0.54, 0.24, 0.16, 0.16),
      const Rect.fromLTWH(0.86, 0.46, 0.16, 0.14),
    ]) {
      canvas.drawRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(
            rect.left * size.width,
            rect.top * size.height,
            rect.width * size.width,
            rect.height * size.height,
          ),
          const Radius.circular(8),
        ),
        parkPaint,
      );
    }
    for (final road in data.roads) {
      final path = _path(road, size);
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFFD5DFE3)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 9,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFFF9FBFC)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 6,
      );
    }

    for (var line = 0; line < 4; line++) {
      final path = Path()..moveTo(-20, size.height * (0.91 + line * 0.035));
      path.cubicTo(
        size.width * 0.25,
        size.height * (0.72 + line * 0.035),
        size.width * 0.45,
        size.height * (1.05 + line * 0.035),
        size.width * 1.1,
        size.height * (0.81 + line * 0.035),
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = const Color(0xFFBCD3CF)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 1,
      );
    }
    for (final label in data.labels) {
      final text = TextPainter(
        text: TextSpan(
          text: label.text,
          style: TextStyle(
            fontFamily: 'RouteBody',
            color: const Color(0xFF7C939F),
            fontSize: label.text == 'ALMATY' ? 14 : 9,
            fontWeight: label.text == 'ALMATY'
                ? FontWeight.w700
                : FontWeight.w500,
            letterSpacing: label.text == 'ALMATY' ? 4 : 0.5,
          ),
        ),
        textDirection: TextDirection.ltr,
      )..layout(maxWidth: size.width);
      text.paint(canvas, _at(label.point, size));
    }
    final ordered = [...routes]
      ..sort(
        (a, b) =>
            (a.id == selectedId ? 1 : 0).compareTo(b.id == selectedId ? 1 : 0),
      );
    for (final route in ordered) {
      final selected = route.id == selectedId;
      final path = _path(route.path, size);
      canvas.drawPath(
        path,
        Paint()
          ..color = Colors.white.withValues(alpha: 0.9)
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 10 : 8
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
      canvas.drawPath(
        path,
        Paint()
          ..color = selected ? AppColors.teal : AppColors.amber
          ..style = PaintingStyle.stroke
          ..strokeWidth = selected ? 5 : 3.5
          ..strokeJoin = StrokeJoin.round
          ..strokeCap = StrokeCap.round,
      );
    }
    if (origin != null) {
      _pin(canvas, _at(origin!.point, size), 'A', AppColors.teal);
    }
    if (destination != null) {
      _pin(
        canvas,
        _at(destination!.point, size),
        arrived ? '✓' : 'B',
        AppColors.ink,
      );
    }
  }

  void _pin(Canvas canvas, Offset point, String label, Color color) {
    canvas.drawCircle(point, 16, Paint()..color = Colors.white);
    canvas.drawCircle(point, 12, Paint()..color = color);
    final text = TextPainter(
      text: TextSpan(
        text: label,
        style: const TextStyle(
          fontFamily: 'RouteBody',
          fontSize: 12,
          fontWeight: FontWeight.w700,
          color: Colors.white,
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout();
    text.paint(canvas, point - Offset(text.width / 2, text.height / 2));
  }

  @override
  bool shouldRepaint(_MapPainter old) =>
      old.data != data ||
      old.routes != routes ||
      old.selectedId != selectedId ||
      old.origin != origin ||
      old.destination != destination ||
      old.arrived != arrived;
}
