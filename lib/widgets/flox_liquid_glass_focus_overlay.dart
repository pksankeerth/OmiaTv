import 'dart:math' as math;
import 'dart:ui' show lerpDouble;
import 'package:flutter/material.dart';

/// Global **Liquid Glass** gliding focus highlight that smoothly animates
/// between D-pad focused tiles (buttons, posters, channel rows, menu items)
/// using a lightweight, 60fps GPU-friendly [CustomPainter] styled to match
/// the OM AI cyan-violet visual identity.
class FloxLiquidGlassFocusOverlay extends StatefulWidget {
  const FloxLiquidGlassFocusOverlay({super.key});

  @override
  State<FloxLiquidGlassFocusOverlay> createState() =>
      _FloxLiquidGlassFocusOverlayState();
}

class _FloxLiquidGlassFocusOverlayState
    extends State<FloxLiquidGlassFocusOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glideCtrl;
  late final Animation<double> _glideCurve;

  Rect? _fromRect;
  Rect? _toRect;
  double _fromRadius = 14.0;
  double _toRadius = 14.0;
  bool _postFrameScheduled = false;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _glideCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 165),
    );
    _glideCurve = CurvedAnimation(
      parent: _glideCtrl,
      curve: Curves.easeOutCubic,
    );
    FocusManager.instance.addListener(_onPrimaryFocusChanged);
    _scheduleMeasure();
  }

  @override
  void dispose() {
    FocusManager.instance.removeListener(_onPrimaryFocusChanged);
    _glideCtrl.dispose();
    super.dispose();
  }

  void _onPrimaryFocusChanged() {
    _scheduleMeasure();
  }

  void _scheduleMeasure() {
    if (_postFrameScheduled || !mounted) return;
    _postFrameScheduled = true;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _postFrameScheduled = false;
      if (!mounted) return;
      _measureAndGlide();
    });
  }

  void _measureAndGlide() {
    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (primary == null || ctx == null || !ctx.mounted) {
      if (_visible) setState(() => _visible = false);
      return;
    }

    // Never draw a tile cursor over an active text-editing caret.
    if (ctx.widget is EditableText) {
      if (_visible) setState(() => _visible = false);
      return;
    }

    final renderObj = ctx.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize || !renderObj.attached) {
      if (_visible) setState(() => _visible = false);
      return;
    }

    final size = renderObj.size;
    final screenSize = MediaQuery.sizeOf(context);
    if (size.width < 14 ||
        size.height < 14 ||
        (size.width > screenSize.width * 0.92 &&
            size.height > screenSize.height * 0.84)) {
      if (_visible) setState(() => _visible = false);
      return;
    }

    final overlayRender = context.findRenderObject();
    if (overlayRender is! RenderBox || !overlayRender.attached) return;

    final topLeft = renderObj.localToGlobal(
      Offset.zero,
      ancestor: overlayRender,
    );
    final nextRect = (topLeft & size).inflate(2.5);
    if (!nextRect.overlaps(Offset.zero & screenSize)) {
      if (_visible) setState(() => _visible = false);
      return;
    }

    final nextRadius = _estimateRadius(size);
    final currentRect = _currentRect() ?? nextRect;
    final currentRadius = _currentRadius() ?? nextRadius;

    // Ignore micro-jitter (< 1.5px) on the exact same tile.
    if (_visible &&
        _toRect != null &&
        (nextRect.left - _toRect!.left).abs() < 1.5 &&
        (nextRect.top - _toRect!.top).abs() < 1.5 &&
        (nextRect.width - _toRect!.width).abs() < 1.5 &&
        (nextRect.height - _toRect!.height).abs() < 1.5) {
      return;
    }

    final wasHidden = !_visible;
    _fromRect = currentRect;
    _toRect = nextRect;
    _fromRadius = currentRadius;
    _toRadius = nextRadius;
    _visible = true;
    if (wasHidden) {
      setState(() {});
    }
    _glideCtrl.forward(from: 0.0);
  }

  double _estimateRadius(Size size) {
    if (size.height <= 46 && size.width >= size.height * 1.65) {
      return size.height / 2.0 + 2.0;
    }
    return math.min(16.0, math.min(size.width, size.height) * 0.22);
  }

  Rect? _currentRect() {
    if (_fromRect == null || _toRect == null) return _toRect;
    return Rect.lerp(_fromRect, _toRect, _glideCurve.value);
  }

  double? _currentRadius() {
    return lerpDouble(_fromRadius, _toRadius, _glideCurve.value);
  }

  @override
  Widget build(BuildContext context) {
    if (!_visible || _toRect == null) {
      return const SizedBox.shrink();
    }
    return IgnorePointer(
      child: RepaintBoundary(
        child: AnimatedBuilder(
          animation: _glideCurve,
          builder: (_, _) {
            final rect = _currentRect();
            if (rect == null || rect.isEmpty) {
              return const SizedBox.shrink();
            }
            final radius = _currentRadius() ?? 14.0;
            final t = _glideCurve.value;
            // Brighter during glide, settles into a subtle liquid-glass halo.
            final intensity = lerpDouble(1.0, 0.42, t) ?? 0.42;
            return CustomPaint(
              size: Size.infinite,
              painter: _LiquidGlassCursorPainter(
                rect: rect,
                radius: radius,
                intensity: intensity,
              ),
            );
          },
        ),
      ),
    );
  }
}

class _LiquidGlassCursorPainter extends CustomPainter {
  final Rect rect;
  final double radius;
  final double intensity;

  const _LiquidGlassCursorPainter({
    required this.rect,
    required this.radius,
    required this.intensity,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final rrect = RRect.fromRectAndRadius(rect, Radius.circular(radius));

    // 1. Soft OM AI cyan-violet outer bloom.
    final bloomPaint = Paint()
      ..color = const Color(0xFF00D4FF).withValues(alpha: 0.26 * intensity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 5.0
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 9.0);
    canvas.drawRRect(rrect, bloomPaint);

    // 2. Subtle translucent liquid-glass sheen (keeps underlying text legible).
    final glassPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: 0.16 * intensity),
          const Color(0xFF00D4FF).withValues(alpha: 0.10 * intensity),
          const Color(0xFF9B5CFF).withValues(alpha: 0.11 * intensity),
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, glassPaint);

    // 3. Crisp liquid-glass rim with OM AI cyan-violet gradient.
    final rimPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xFF80EEFF).withValues(alpha: 0.85 * intensity),
          const Color(0xFF00D4FF).withValues(alpha: 0.72 * intensity),
          const Color(0xFF9B5CFF).withValues(alpha: 0.65 * intensity),
        ],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.6;
    canvas.drawRRect(rrect, rimPaint);
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassCursorPainter oldDelegate) =>
      oldDelegate.rect != rect ||
      oldDelegate.radius != radius ||
      oldDelegate.intensity != intensity;
}
