import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

class BrandMark extends StatelessWidget {
  const BrandMark({super.key, this.size = 52});

  final double size;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return SizedBox(
      width: size,
      height: size,
      child: CustomPaint(
        painter: _LunaLogoPainter(
          boxColor: scheme.primary,
          moonColor: scheme.onPrimary,
          starColor: scheme.tertiary,
        ),
      ),
    );
  }
}

class _LunaLogoPainter extends CustomPainter {
  const _LunaLogoPainter({
    required this.boxColor,
    required this.moonColor,
    required this.starColor,
  });

  final Color boxColor;
  final Color moonColor;
  final Color starColor;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    if (s <= 0) return;
    final box = Path()
      ..addRRect(
        RRect.fromRectAndRadius(
          Rect.fromLTWH(s * 0.06, s * 0.06, s * 0.88, s * 0.88),
          Radius.circular(s * 0.24),
        ),
      );
    canvas.drawShadow(
      box,
      Colors.black.withValues(alpha: 0.28),
      s * 0.16,
      false,
    );
    canvas.save();
    canvas.clipPath(box);
    canvas.drawPath(box, Paint()..color = boxColor);
    // A crescent moon carved out of the box with an overlapping box-colored
    // circle, matching the "moon hiding inside a box" brand motif.
    canvas.drawCircle(
      Offset(s * 0.71, s * 0.33),
      s * 0.21,
      Paint()..color = moonColor,
    );
    canvas.drawCircle(
      Offset(s * 0.83, s * 0.27),
      s * 0.21,
      Paint()..color = boxColor,
    );
    canvas.restore();
    canvas.drawCircle(
      Offset(s * 0.30, s * 0.30),
      s * 0.045,
      Paint()..color = starColor,
    );
  }

  @override
  bool shouldRepaint(covariant _LunaLogoPainter oldDelegate) {
    return oldDelegate.boxColor != boxColor ||
        oldDelegate.moonColor != moonColor ||
        oldDelegate.starColor != starColor;
  }
}

class AppBackground extends StatelessWidget {
  const AppBackground({super.key, required this.child});

  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final scheme = theme.colorScheme;
    final base = theme.scaffoldBackgroundColor;
    final end = Color.lerp(
      base,
      isDark ? scheme.secondary : scheme.primary,
      isDark ? 0.14 : 0.06,
    )!;
    return DecoratedBox(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: <Color>[base, end],
        ),
      ),
      child: Stack(
        children: <Widget>[
          if (isDark)
            Positioned.fill(
              child: CustomPaint(
                painter: _StarFieldPainter(
                  color: scheme.onSurface.withValues(alpha: 0.34),
                ),
              ),
            ),
          Positioned(
            right: -120,
            top: -100,
            child: _Glow(
              size: 340,
              color: scheme.primary.withValues(alpha: isDark ? 0.18 : 0.12),
            ),
          ),
          Positioned(
            left: -130,
            bottom: -150,
            child: _Glow(
              size: 380,
              color: scheme.secondary.withValues(alpha: isDark ? 0.14 : 0.07),
            ),
          ),
          child,
        ],
      ),
    );
  }
}

class _StarFieldPainter extends CustomPainter {
  const _StarFieldPainter({required this.color});

  final Color color;

  static const List<(double, double, double)> _stars =
      <(double, double, double)>[
        (0.06, 0.16, 0.8),
        (0.13, 0.31, 1.2),
        (0.21, 0.09, 0.7),
        (0.28, 0.39, 1.0),
        (0.34, 0.18, 1.4),
        (0.42, 0.29, 0.7),
        (0.48, 0.07, 1.0),
        (0.54, 0.42, 0.8),
        (0.61, 0.13, 1.2),
        (0.67, 0.34, 0.7),
        (0.75, 0.08, 1.1),
        (0.81, 0.27, 0.9),
        (0.89, 0.14, 1.3),
        (0.94, 0.38, 0.8),
        (0.09, 0.57, 1.1),
        (0.18, 0.72, 0.7),
        (0.27, 0.86, 1.3),
        (0.39, 0.64, 0.9),
        (0.52, 0.79, 0.7),
        (0.63, 0.58, 1.1),
        (0.73, 0.76, 0.8),
        (0.86, 0.63, 1.2),
        (0.92, 0.84, 0.7),
        (0.45, 0.93, 1.0),
      ];

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()..color = color;
    for (final star in _stars) {
      canvas.drawCircle(
        Offset(size.width * star.$1, size.height * star.$2),
        star.$3,
        paint,
      );
    }
  }

  @override
  bool shouldRepaint(covariant _StarFieldPainter oldDelegate) {
    return oldDelegate.color != color;
  }
}

class _Glow extends StatelessWidget {
  const _Glow({required this.size, required this.color});

  final double size;
  final Color color;

  @override
  Widget build(BuildContext context) {
    return Container(
      width: size,
      height: size,
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        gradient: RadialGradient(
          colors: <Color>[color, color.withValues(alpha: 0)],
        ),
      ),
    );
  }
}

class SectionCard extends StatelessWidget {
  const SectionCard({
    super.key,
    required this.child,
    this.padding = const EdgeInsets.all(20),
    this.color,
  });

  final Widget child;
  final EdgeInsetsGeometry padding;
  final Color? color;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final isDark = theme.brightness == Brightness.dark;
    final baseColor =
        color ??
        (isDark
            ? theme.colorScheme.surfaceContainer.withValues(alpha: 0.84)
            : theme.colorScheme.surfaceContainer);
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: baseColor,
        borderRadius: BorderRadius.circular(22),
        border: Border.all(
          color: isDark
              ? Colors.white.withValues(alpha: 0.09)
              : theme.colorScheme.outlineVariant.withValues(alpha: 0.55),
        ),
        boxShadow: <BoxShadow>[
          BoxShadow(
            color: Colors.black.withValues(alpha: isDark ? 0.16 : 0.04),
            blurRadius: 24,
            offset: const Offset(0, 10),
          ),
        ],
      ),
      child: child,
    );
  }
}

class ErrorBanner extends StatelessWidget {
  const ErrorBanner({super.key, required this.message});

  final String message;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
      decoration: BoxDecoration(
        color: scheme.errorContainer.withValues(alpha: 0.55),
        borderRadius: BorderRadius.circular(12),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: <Widget>[
          Icon(Icons.error_outline_rounded, color: scheme.error, size: 20),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: TextStyle(color: scheme.onErrorContainer, fontSize: 13.5),
            ),
          ),
        ],
      ),
    );
  }
}

class EmptyState extends StatelessWidget {
  const EmptyState({
    super.key,
    required this.icon,
    required this.title,
    required this.subtitle,
    this.action,
  });

  final IconData icon;
  final String title;
  final String subtitle;
  final Widget? action;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return Center(
      child: ConstrainedBox(
        constraints: const BoxConstraints(maxWidth: 360),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: <Widget>[
            Container(
              width: 68,
              height: 68,
              decoration: BoxDecoration(
                color: scheme.primary.withValues(alpha: 0.1),
                shape: BoxShape.circle,
              ),
              child: Icon(icon, color: scheme.primary, size: 30),
            ),
            const SizedBox(height: 18),
            Text(
              title,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.titleMedium
                  ?.copyWith(fontWeight: FontWeight.w700),
            ),
            const SizedBox(height: 6),
            Text(
              subtitle,
              textAlign: TextAlign.center,
              style: Theme.of(context).textTheme.bodyMedium
                  ?.copyWith(color: scheme.onSurfaceVariant, height: 1.5),
            ),
            if (action != null) ...<Widget>[
              const SizedBox(height: 20),
              action!,
            ],
          ],
        ),
      ),
    );
  }
}

class MoonPhaseLoader extends StatefulWidget {
  const MoonPhaseLoader({super.key, this.size = 34, this.color});

  final double size;
  final Color? color;

  @override
  State<MoonPhaseLoader> createState() => _MoonPhaseLoaderState();
}

class _MoonPhaseLoaderState extends State<MoonPhaseLoader>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 2200),
  )..repeat();

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final color = widget.color ?? Theme.of(context).colorScheme.primary;
    return SizedBox(
      width: widget.size,
      height: widget.size,
      child: AnimatedBuilder(
        animation: _controller,
        builder: (context, _) {
          return CustomPaint(
            painter: _MoonPhasePainter(
              progress: _controller.value,
              color: color,
            ),
          );
        },
      ),
    );
  }
}

class _MoonPhasePainter extends CustomPainter {
  const _MoonPhasePainter({required this.progress, required this.color});

  final double progress;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) {
    final s = math.min(size.width, size.height);
    final center = Offset(size.width / 2, size.height / 2);
    final radius = s * 0.30;
    final orbit = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = math.max(1.0, s * 0.045)
      ..color = color.withValues(alpha: 0.18);
    canvas.drawCircle(center, radius * 1.45, orbit);

    canvas.save();
    canvas.translate(center.dx, center.dy);
    canvas.rotate(progress * math.pi * 2);
    final outer = Path()
      ..addOval(Rect.fromCircle(center: Offset.zero, radius: radius));
    final inner = Path()
      ..addOval(
        Rect.fromCircle(
          center: Offset(radius * 0.46, -radius * 0.06),
          radius: radius,
        ),
      );
    final crescent = Path.combine(PathOperation.difference, outer, inner);
    canvas.drawPath(crescent, Paint()..color = color);
    canvas.restore();

    canvas.drawCircle(
      Offset(center.dx - radius * 1.05, center.dy + radius * 0.72),
      radius * 0.14,
      Paint()..color = color.withValues(alpha: 0.65),
    );
  }

  @override
  bool shouldRepaint(covariant _MoonPhasePainter oldDelegate) {
    return oldDelegate.progress != progress || oldDelegate.color != color;
  }
}
