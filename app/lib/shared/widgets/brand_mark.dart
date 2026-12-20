import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 34});
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: 'Traffic Router',
    image: true,
    child: Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        color: AppColors.ink,
        borderRadius: BorderRadius.circular(size * 0.28),
      ),
      child: CustomPaint(painter: _BrandPainter()),
    ),
  );
}

class _BrandPainter extends CustomPainter {
  @override
  void paint(Canvas canvas, Size size) {
    final path = Path()
      ..moveTo(size.width * 0.27, size.height * 0.74)
      ..lineTo(size.width * 0.27, size.height * 0.42)
      ..quadraticBezierTo(
        size.width * 0.27,
        size.height * 0.29,
        size.width * 0.43,
        size.height * 0.29,
      )
      ..lineTo(size.width * 0.72, size.height * 0.29);
    canvas.drawPath(
      path,
      Paint()
        ..color = Colors.white
        ..style = PaintingStyle.stroke
        ..strokeWidth = size.width * 0.075
        ..strokeCap = StrokeCap.round,
    );
    canvas.drawCircle(
      Offset(size.width * 0.72, size.height * 0.29),
      size.width * 0.085,
      Paint()..color = AppColors.amber,
    );
  }

  @override
  bool shouldRepaint(_BrandPainter oldDelegate) => false;
}
