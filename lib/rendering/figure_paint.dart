import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 绘制圆柱形躯干：横向明暗 + 仅在朝向相机时绘制端面。
void drawCylinder(
  Canvas canvas,
  Offset start,
  Offset end,
  double startWidth,
  double endWidth,
  Color color, {
  bool drawStartCap = false,
  bool drawEndCap = false,
}) {
  final dx = end.dx - start.dx;
  final dy = end.dy - start.dy;
  final length = math.sqrt(dx * dx + dy * dy);
  if (length < 0.001) {
    canvas.drawOval(
      Rect.fromCenter(
        center: start,
        width: math.max(startWidth, endWidth),
        height: math.max(2, math.min(startWidth, endWidth) * 0.3),
      ),
      Paint()..color = color,
    );
    return;
  }
  final nx = -dy / length;
  final ny = dx / length;
  final halfStart = startWidth / 2;
  final halfEnd = endWidth / 2;
  final mid = Offset((start.dx + end.dx) / 2, (start.dy + end.dy) / 2);
  final half = math.max(halfStart, halfEnd);
  final body = Path()
    ..moveTo(start.dx + nx * halfStart, start.dy + ny * halfStart)
    ..lineTo(end.dx + nx * halfEnd, end.dy + ny * halfEnd)
    ..lineTo(end.dx - nx * halfEnd, end.dy - ny * halfEnd)
    ..lineTo(start.dx - nx * halfStart, start.dy - ny * halfStart)
    ..close();
  final light = Color.lerp(color, Colors.white, 0.2)!;
  final dark = Color.lerp(color, Colors.black, 0.16)!;
  final bodyPaint = Paint()
    ..shader = LinearGradient(
      colors: [light, color, dark],
      stops: const [0, 0.52, 1],
    ).createShader(
      Rect.fromPoints(
        mid - Offset(nx * half, ny * half),
        mid + Offset(nx * half, ny * half),
      ),
    );
  canvas.drawPath(body, bodyPaint);

  final capHeight = math.max(2.0, math.min(startWidth, endWidth) * 0.3);
  final capAngle = math.atan2(ny, nx);
  void drawCap(Offset center, double width, Color capColor) {
    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(capAngle);
    canvas.drawOval(
      Rect.fromCenter(
        center: Offset.zero,
        width: width,
        height: capHeight,
      ),
      Paint()..color = capColor,
    );
    canvas.restore();
  }

  if (drawStartCap) {
    drawCap(start, startWidth, dark);
  }
  if (drawEndCap) {
    drawCap(end, endWidth, light);
  }
}

/// 绘制带圆头的两端不同宽度的简单肢体。
void drawTaperedLimb(
  Canvas canvas,
  Offset start,
  Offset end,
  double startWidth,
  double endWidth,
  Paint paint,
) {
  final dx = end.dx - start.dx;
  final dy = end.dy - start.dy;
  final length = math.sqrt(dx * dx + dy * dy);
  if (length < 0.001) {
    canvas.drawCircle(start, math.max(startWidth, endWidth) / 2, paint);
    return;
  }
  final nx = -dy / length;
  final ny = dx / length;
  final halfStart = startWidth / 2;
  final halfEnd = endWidth / 2;
  final path = Path()
    ..moveTo(start.dx + nx * halfStart, start.dy + ny * halfStart)
    ..lineTo(end.dx + nx * halfEnd, end.dy + ny * halfEnd)
    ..lineTo(end.dx - nx * halfEnd, end.dy - ny * halfEnd)
    ..lineTo(start.dx - nx * halfStart, start.dy - ny * halfStart)
    ..close();
  canvas.drawPath(path, paint);
  canvas.drawCircle(start, halfStart, paint);
  canvas.drawCircle(end, halfEnd, paint);
}

/// 绘制球形头部，带一点高光表现体积。
void drawSphericalHead(
  Canvas canvas,
  Offset center,
  double radius,
  Color color, {
  bool outline = false,
  Color outlineColor = const Color(0xFF5C4A38),
}) {
  final paint = Paint()
    ..shader = RadialGradient(
      center: const Alignment(-0.35, -0.35),
      radius: 0.95,
      colors: [Color.lerp(color, Colors.white, 0.22)!, color],
    ).createShader(Rect.fromCircle(center: center, radius: radius));
  canvas.drawCircle(center, radius, paint);
  if (outline) {
    canvas.drawCircle(
      center,
      radius,
      Paint()
        ..color = outlineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.2,
    );
  }
}
