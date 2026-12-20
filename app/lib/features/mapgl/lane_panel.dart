import 'dart:math' as math;
import 'package:flutter/material.dart';

import 'lane_guidance.dart';

class LanePanel extends StatelessWidget {
  const LanePanel(this.guidance, {super.key});
  final LaneGuidance guidance;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      if (guidance.lanes.isNotEmpty)
        SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              for (final lane in guidance.lanes)
                SizedBox(
                  width: 88,
                  child: Column(
                    children: [
                      Semantics(
                        label: 'Полоса ${lane.index}: ${lane.description}',
                        child: Container(
                          height: 104,
                          margin: const EdgeInsets.only(right: 4),
                          decoration: BoxDecoration(
                            color: const Color(0xFF245B85),
                            borderRadius: BorderRadius.circular(8),
                          ),
                          child: Stack(
                            fit: StackFit.expand,
                            children: [
                              CustomPaint(
                                painter: LaneArrowPainter(lane.indications),
                              ),
                              if (lane.indications.isEmpty)
                                const Center(
                                  child: Text(
                                    '?',
                                    style: TextStyle(
                                      fontSize: 34,
                                      color: Colors.white,
                                    ),
                                  ),
                                ),
                              if (!lane.complete && lane.indications.isNotEmpty)
                                const Align(
                                  alignment: Alignment.topRight,
                                  child: Text(
                                    '?',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 22,
                                    ),
                                  ),
                                ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 8),
                      Text(
                        '${lane.index}',
                        style: const TextStyle(fontWeight: FontWeight.w500),
                      ),
                      Text(
                        lane.description,
                        textAlign: TextAlign.center,
                        style: const TextStyle(fontSize: 12),
                      ),
                      if (lane.access == 'public_transport')
                        const Text(
                          'Общ. транспорт',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12),
                        ),
                      if (lane.access == 'restricted')
                        const Text(
                          'Доступ ограничен',
                          textAlign: TextAlign.center,
                          style: TextStyle(fontSize: 12),
                        ),
                    ],
                  ),
                ),
            ],
          ),
        ),
      const SizedBox(height: 12),
      Text(guidance.reason, style: Theme.of(context).textTheme.bodySmall),
    ],
  );
}

class LaneArrowPainter extends CustomPainter {
  LaneArrowPainter(this.indications);
  final List<String> indications;
  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width, size.height);
    final paint = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = .055
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final indication in indications) {
      final path = Path()..moveTo(.5, .83);
      Offset tip, before;
      if (indication == 'reverse') {
        path.lineTo(.5, .4);
        path.cubicTo(.5, .15, .16, .15, .16, .4);
        tip = const Offset(.16, .6);
        before = const Offset(.16, .4);
      } else if (indication == 'through') {
        before = const Offset(.5, .55);
        tip = const Offset(.5, .17);
        path.lineTo(before.dx, before.dy);
      } else {
        final left = indication.contains('left');
        final x = left ? .17 : .83;
        if (indication.startsWith('slight') || indication.startsWith('merge')) {
          before = const Offset(.5, .55);
          tip = Offset(x, .18);
        } else if (indication.startsWith('sharp')) {
          before = Offset(left ? .32 : .68, .35);
          tip = Offset(x, .5);
        } else {
          before = const Offset(.5, .4);
          tip = Offset(x, .4);
        }
        path.lineTo(.5, .55);
        path.lineTo(before.dx, before.dy);
      }
      path.lineTo(tip.dx, tip.dy);
      canvas.drawPath(path, paint);
      final angle = math.atan2(tip.dy - before.dy, tip.dx - before.dx);
      final head = Path()
        ..moveTo(
          tip.dx - .13 * math.cos(angle - .6),
          tip.dy - .13 * math.sin(angle - .6),
        );
      head.lineTo(tip.dx, tip.dy);
      head.lineTo(
        tip.dx - .13 * math.cos(angle + .6),
        tip.dy - .13 * math.sin(angle + .6),
      );
      canvas.drawPath(head, paint);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(LaneArrowPainter oldDelegate) =>
      oldDelegate.indications != indications;
}
