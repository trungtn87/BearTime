import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'kid_theme.dart';

enum BearMood { happy, cheer, thinking, sleepy }

/// Gấu đeo tai nghe: nhân vật đồng hành, vẽ bằng mã nên không cần file ảnh.
class Bear extends StatelessWidget {
  const Bear({super.key, this.mood = BearMood.happy, this.size = 120});

  final BearMood mood;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(size: Size.square(size), painter: BearPainter(mood)),
  );
}

class BearPainter extends CustomPainter {
  const BearPainter(this.mood, {this.headOnly = false, this.headphones = true});

  final BearMood mood;
  final bool headOnly;
  final bool headphones;

  static const _fur = Color(0xFF8A5230);
  static const _innerEar = Color(0xFFE0A58A);
  static const _cheek = Color(0xFFD9785F);
  static const _muzzle = Color(0xFFF0CFA4);
  static const _line = Color(0xFF2C1A12);

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.width / 200);
    final fill = Paint()..isAntiAlias = true;
    void circle(double x, double y, double r, Color c) =>
        canvas.drawCircle(Offset(x, y), r, fill..color = c);
    Paint stroke(Color c, double w) => Paint()
      ..color = c
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round
      ..strokeWidth = w;

    if (!headOnly) {
      // Áo.
      final body = Path()
        ..moveTo(28, 200)
        ..cubicTo(30, 160, 56, 146, 100, 146)
        ..cubicTo(144, 146, 170, 160, 172, 200)
        ..close();
      if (mood == BearMood.cheer) {
        for (final s in const [-1.0, 1.0]) {
          canvas.drawPath(
            Path()
              ..moveTo(100 + s * 54, 176)
              ..quadraticBezierTo(100 + s * 88, 168, 100 + s * 84, 134),
            stroke(KidColors.honey, 26),
          );
          circle(100 + s * 84, 126, 15, _fur);
        }
      }
      canvas.drawPath(body, fill..color = KidColors.honey);
      canvas.drawPath(
        Path()
          ..moveTo(84, 158)
          ..lineTo(82, 184)
          ..moveTo(116, 158)
          ..lineTo(118, 184),
        stroke(KidColors.honeyDeep, 4),
      );
    }

    // Tai, đầu.
    for (final x in const [52.0, 148.0]) {
      circle(x, 42, 23, _fur);
      circle(x, 42, 12, _innerEar);
    }
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        const Rect.fromLTWH(32, 32, 136, 122),
        const Radius.circular(60),
      ),
      fill..color = _fur,
    );

    // Má hồng.
    for (final x in const [56.0, 144.0]) {
      circle(x, 106, 9, _cheek);
    }

    if (headphones) {
      // Tai nghe.
      canvas.drawArc(
        const Rect.fromLTWH(27, 21, 146, 136),
        math.pi * 1.04,
        math.pi * 0.92,
        false,
        stroke(KidColors.dusk, 9),
      );
      for (final x in const [18.0, 158.0]) {
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromLTWH(x, 70, 24, 46),
            const Radius.circular(11),
          ),
          fill..color = KidColors.coral,
        );
      }
    }

    // Mõm, mũi.
    canvas.drawOval(const Rect.fromLTWH(64, 92, 72, 52), fill..color = _muzzle);
    canvas.drawRRect(
      RRect.fromRectAndCorners(
        const Rect.fromLTWH(87, 96, 26, 16),
        topLeft: const Radius.circular(8),
        topRight: const Radius.circular(8),
        bottomLeft: const Radius.circular(13),
        bottomRight: const Radius.circular(13),
      ),
      fill..color = _line,
    );

    final line = stroke(_line, 5);
    switch (mood) {
      case BearMood.happy:
        circle(74, 82, 8, _line);
        circle(126, 82, 8, _line);
        circle(77, 79, 2.6, Colors.white);
        circle(129, 79, 2.6, Colors.white);
        canvas.drawArc(
          const Rect.fromLTWH(84, 108, 32, 22),
          0.25,
          math.pi - 0.5,
          false,
          line,
        );
      case BearMood.cheer:
        for (final x in const [64.0, 116.0]) {
          canvas.drawArc(
            Rect.fromLTWH(x, 74, 20, 20),
            math.pi,
            math.pi,
            false,
            line,
          );
        }
        canvas.drawPath(
          Path()
            ..moveTo(84, 117)
            ..lineTo(116, 117)
            ..quadraticBezierTo(114, 138, 100, 138)
            ..quadraticBezierTo(86, 138, 84, 117)
            ..close(),
          fill..color = const Color(0xFF8E2A2A),
        );
      case BearMood.thinking:
        circle(76, 84, 8, _line);
        circle(128, 84, 8, _line);
        circle(79, 80, 2.8, Colors.white);
        circle(131, 80, 2.8, Colors.white);
        canvas.drawLine(const Offset(64, 68), const Offset(82, 66), line);
        canvas.drawLine(const Offset(118, 62), const Offset(136, 66), line);
        canvas.drawLine(const Offset(92, 126), const Offset(110, 123), line);
      case BearMood.sleepy:
        for (final x in const [64.0, 116.0]) {
          canvas.drawArc(
            Rect.fromLTWH(x, 74, 20, 16),
            0.1,
            math.pi - 0.2,
            false,
            line,
          );
        }
        canvas.drawOval(
          const Rect.fromLTWH(94, 119, 12, 14),
          fill..color = _line,
        );
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(BearPainter oldDelegate) => oldDelegate.mood != mood;
}
