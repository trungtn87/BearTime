import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'kid_theme.dart';

/// Cảnh rừng: trời sáng khi còn phút, chạng vạng khi hết phút hoặc bị khóa.
class ForestScene extends StatelessWidget {
  const ForestScene({super.key, required this.isDay, this.child});

  final bool isDay;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _ForestPainter(isDay),
    child: child ?? const SizedBox.expand(),
  );
}

class _ForestPainter extends CustomPainter {
  const _ForestPainter(this.isDay);

  final bool isDay;

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width, h = size.height;
    final rect = Offset.zero & size;
    canvas.save();
    canvas.clipRect(rect);
    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: isDay
              ? const [Color(0xFF7FD3EA), Color(0xFFD9F5EE)]
              : const [KidColors.dusk, Color(0xFF55578F)],
        ).createShader(rect),
    );

    final p = Paint();
    if (isDay) {
      p.color = Colors.white.withAlpha(190);
      for (final (x, y, s) in const [
        (0.16, 0.24, 1.0),
        (0.88, 0.36, 0.8),
        (0.66, 0.14, 0.6),
      ]) {
        final c = Offset(w * x, h * y);
        canvas.drawCircle(c, 18 * s, p);
        canvas.drawCircle(c + Offset(20 * s, 4 * s), 14 * s, p);
        canvas.drawCircle(c + Offset(-20 * s, 5 * s), 13 * s, p);
      }
    } else {
      final rng = math.Random(7);
      for (var i = 0; i < 36; i++) {
        p.color = Colors.white.withAlpha(90 + rng.nextInt(130));
        canvas.drawCircle(
          Offset(rng.nextDouble() * w, rng.nextDouble() * h * 0.6),
          0.8 + rng.nextDouble() * 1.3,
          p,
        );
      }
      p.color = const Color(0xFFFFE9AE);
      canvas.drawCircle(Offset(w * 0.84, h * 0.13), 20, p);
    }

    final hills = isDay
        ? const [Color(0xFF9ADB8C), Color(0xFF5DBB6F), Color(0xFF2F9A61)]
        : const [Color(0xFF3F5B86), Color(0xFF2B4A6B), Color(0xFF1B3A52)];
    void hill(double y, double amp, double phase, Color color) {
      final path = Path()..moveTo(0, h);
      for (var x = 0.0; x <= w + 8; x += 8) {
        path.lineTo(x, h * y + math.sin(x / w * math.pi * 2 + phase) * amp);
      }
      path
        ..lineTo(w + 8, h)
        ..close();
      canvas.drawPath(path, p..color = color);
    }

    hill(0.66, 14, 0.4, hills[0]);
    // Hàng thông phía sau.
    p.color = hills[1];
    for (final (double x, double s) in const [
      (0.04, 1.0),
      (0.13, 0.7),
      (0.80, 0.75),
      (0.89, 1.1),
      (0.98, 0.85),
    ]) {
      final base = Offset(w * x, h * 0.80);
      for (var i = 0; i < 3; i++) {
        final top = base.dy - (84 - i * 22) * s;
        final half = (15 + i * 7) * s;
        canvas.drawPath(
          Path()
            ..moveTo(base.dx, top)
            ..lineTo(base.dx - half, top + 36 * s)
            ..lineTo(base.dx + half, top + 36 * s)
            ..close(),
          p,
        );
      }
    }
    hill(0.77, 10, 2.4, hills[1]);
    hill(0.88, 7, 4.2, hills[2]);
    canvas.restore();
  }

  @override
  bool shouldRepaint(_ForestPainter oldDelegate) => oldDelegate.isDay != isDay;
}

/// Hũ vẽ đầy khi còn từ 60 phút; chỉ là thang hình vẽ, không giới hạn phút kiếm được.
const honeyJarFullSeconds = 60 * 60;

/// Mỗi ô mật trên màn hình chính ứng với 15 phút kiếm được.
const honeyCellSeconds = 15 * 60;

/// Hũ mật: mực mật là số phút còn lại.
class HoneyJar extends StatelessWidget {
  const HoneyJar({super.key, required this.level, this.size = 110});

  final double level;
  final double size;

  @override
  Widget build(BuildContext context) => ExcludeSemantics(
    child: CustomPaint(
      size: Size(size * 0.86, size),
      painter: _JarPainter(level.clamp(0, 1).toDouble()),
    ),
  );
}

class _JarPainter extends CustomPainter {
  const _JarPainter(this.level);

  final double level;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.save();
    canvas.scale(size.height / 100);
    final glass = RRect.fromRectAndRadius(
      const Rect.fromLTWH(4, 18, 78, 80),
      const Radius.circular(20),
    );
    canvas.drawRRect(glass, Paint()..color = const Color(0xE6F4FCFF));
    if (level > 0) {
      canvas.save();
      canvas.clipRRect(glass);
      final double top = 98 - math.max<double>(6, 74 * level);
      final wave = Path()
        ..moveTo(0, 100)
        ..lineTo(0, top)
        ..quadraticBezierTo(22, top - 5, 43, top)
        ..quadraticBezierTo(64, top + 5, 86, top)
        ..lineTo(86, 100)
        ..close();
      canvas.drawPath(wave, Paint()..color = KidColors.honey);
      canvas.restore();
    }
    canvas.drawRRect(
      glass,
      Paint()
        ..color = KidColors.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    canvas.drawLine(
      const Offset(15, 40),
      const Offset(15, 62),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 5
        ..strokeCap = StrokeCap.round,
    );
    final lid = RRect.fromRectAndRadius(
      const Rect.fromLTWH(12, 4, 62, 16),
      const Radius.circular(7),
    );
    canvas.drawRRect(lid, Paint()..color = KidColors.coral);
    canvas.drawRRect(
      lid,
      Paint()
        ..color = KidColors.ink
        ..style = PaintingStyle.stroke
        ..strokeWidth = 4,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(_JarPainter oldDelegate) => oldDelegate.level != level;
}

Path hexagonPath(Rect r) => Path()
  ..addPolygon([
    Offset(r.center.dx, r.top),
    Offset(r.right, r.top + r.height * 0.25),
    Offset(r.right, r.top + r.height * 0.75),
    Offset(r.center.dx, r.bottom),
    Offset(r.left, r.top + r.height * 0.75),
    Offset(r.left, r.top + r.height * 0.25),
  ], true);

/// Ô tổ ong: đổ mật từ dưới lên theo [fill].
class HoneyCell extends StatelessWidget {
  const HoneyCell({
    super.key,
    this.fill = 0,
    this.size = 44,
    this.fillColor = KidColors.honey,
    this.emptyColor = KidColors.card,
    this.edgeColor = KidColors.cardEdge,
    this.child,
  });

  final double fill;
  final double size;
  final Color fillColor;
  final Color emptyColor;
  final Color edgeColor;
  final Widget? child;

  @override
  Widget build(BuildContext context) => CustomPaint(
    painter: _CellPainter(
      fill.clamp(0, 1).toDouble(),
      fillColor,
      emptyColor,
      edgeColor,
    ),
    child: SizedBox(
      width: size * 0.9,
      height: size,
      child: Center(child: child),
    ),
  );
}

class _CellPainter extends CustomPainter {
  const _CellPainter(this.fill, this.fillColor, this.emptyColor, this.edge);

  final double fill;
  final Color fillColor;
  final Color emptyColor;
  final Color edge;

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = size.height * 0.07;
    final path = hexagonPath((Offset.zero & size).deflate(stroke / 2));
    canvas.drawPath(path, Paint()..color = emptyColor);
    if (fill > 0) {
      canvas.save();
      canvas.clipPath(path);
      canvas.drawRect(
        Rect.fromLTRB(0, size.height * (1 - fill), size.width, size.height),
        Paint()..color = fillColor,
      );
      canvas.restore();
    }
    canvas.drawPath(
      path,
      Paint()
        ..color = edge
        ..style = PaintingStyle.stroke
        ..strokeJoin = StrokeJoin.round
        ..strokeWidth = stroke,
    );
  }

  @override
  bool shouldRepaint(_CellPainter old) =>
      old.fill != fill ||
      old.fillColor != fillColor ||
      old.emptyColor != emptyColor ||
      old.edge != edge;
}

/// Hàng 3 sao, sao đạt được màu mật.
class StarRow extends StatelessWidget {
  const StarRow({super.key, required this.stars, this.size = 18});

  final int stars;
  final double size;

  @override
  Widget build(BuildContext context) => Semantics(
    label: '$stars trên 3 sao',
    child: Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        for (var i = 0; i < 3; i++)
          Icon(
            i < stars ? Icons.star_rounded : Icons.star_border_rounded,
            size: size,
            color: i < stars ? KidColors.honeyDeep : const Color(0xFF8FA9B4),
          ),
      ],
    ),
  );
}

/// Pháo giấy hình ô mật rơi đúng một lần rồi dừng.
class HoneyConfetti extends StatelessWidget {
  const HoneyConfetti({super.key});

  @override
  Widget build(BuildContext context) {
    if (MediaQuery.disableAnimationsOf(context)) return const SizedBox.shrink();
    return IgnorePointer(
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: 1),
        duration: const Duration(milliseconds: 2200),
        builder: (_, t, _) =>
            CustomPaint(painter: _ConfettiPainter(t), size: Size.infinite),
      ),
    );
  }
}

class _ConfettiPainter extends CustomPainter {
  const _ConfettiPainter(this.t);

  final double t;

  @override
  void paint(Canvas canvas, Size size) {
    if (t >= 1) return;
    const colors = [
      KidColors.honey,
      KidColors.coral,
      KidColors.leaf,
      Colors.white,
    ];
    final rng = math.Random(11);
    final fade = t < 0.75 ? 1.0 : (1 - t) / 0.25;
    for (var i = 0; i < 44; i++) {
      final x = rng.nextDouble() * size.width;
      final delay = rng.nextDouble() * 0.25;
      final speed = 0.8 + rng.nextDouble() * 0.6;
      final r = 5 + rng.nextDouble() * 6;
      final local = (t - delay) / (1 - delay);
      if (local <= 0) continue;
      canvas.save();
      canvas.translate(
        x + math.sin(local * 7 + i) * 14,
        -20 + local * speed * size.height,
      );
      canvas.rotate(local * 6 + i);
      canvas.drawPath(
        hexagonPath(Rect.fromCircle(center: Offset.zero, radius: r)),
        Paint()..color = colors[i % 4].withAlpha((fade * 255).round()),
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(_ConfettiPainter oldDelegate) => oldDelegate.t != t;
}
