import 'dart:math' as math;
import 'dart:ui' show lerpDouble;
import 'package:flutter/material.dart';
import '../services/flox_nav_shell.dart';

/// Global **Liquid Glass** gliding focus highlight mounted near the root of
/// [MaterialApp] that smoothly animates between D-pad focused widgets
/// (buttons, posters, channel rows, filter chips, settings, profiles, OM AI)
/// using a lightweight 60fps GPU-friendly [CustomPainter].
class LiquidGlassFocusOverlay extends StatefulWidget {
  const LiquidGlassFocusOverlay({super.key});

  static final ValueNotifier<int> resyncNotifier = ValueNotifier<int>(0);

  /// Tracks the [FocusNode] currently covered by the gliding liquid-glass
  /// highlight. Null when the overlay is hidden or skips the focused node so
  /// widgets can fall back cleanly to their native focus border.
  static final ValueNotifier<FocusNode?> activeFocusNodeNotifier =
      ValueNotifier<FocusNode?>(null);

  static bool isCovering(FocusNode? node) =>
      node != null && activeFocusNodeNotifier.value == node;

  /// Triggers an immediate post-frame re-measurement (used on scroll & route
  /// transitions so the highlight stays locked to the focused widget).
  static void resync({bool snap = false}) {
    if (snap) {
      _snapNextMeasure = true;
    }
    resyncNotifier.value = resyncNotifier.value + 1;
  }

  static bool _snapNextMeasure = false;

  @override
  State<LiquidGlassFocusOverlay> createState() =>
      _LiquidGlassFocusOverlayState();
}

class _LiquidGlassFocusOverlayState extends State<LiquidGlassFocusOverlay>
    with SingleTickerProviderStateMixin {
  late final AnimationController _glideCtrl;
  late final Animation<double> _glideCurve;

  Rect? _fromRect;
  Rect? _toRect;
  Rect? _lastRect;
  double _fromRadius = 14.0;
  double _toRadius = 14.0;
  double _lastRadius = 14.0;
  FocusNode? _lastFocusedNode;
  DateTime? _lastHiddenAt;
  bool _postFrameScheduled = false;
  bool _visible = false;

  @override
  void initState() {
    super.initState();
    _glideCtrl = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 185),
    );
    _glideCurve = CurvedAnimation(
      parent: _glideCtrl,
      curve: Curves.easeOutCubic,
    );
    FocusManager.instance.addListener(_onFocusOrShellChanged);
    FloxNavShell.instance.addListener(_onFocusOrShellChanged);
    FloxNavShell.instance.playerControlsVisibleNotifier
        .addListener(_onFocusOrShellChanged);
    LiquidGlassFocusOverlay.resyncNotifier.addListener(_onResync);
    _scheduleMeasure();
  }

  @override
  void dispose() {
    if (LiquidGlassFocusOverlay.activeFocusNodeNotifier.value != null) {
      LiquidGlassFocusOverlay.activeFocusNodeNotifier.value = null;
    }
    FocusManager.instance.removeListener(_onFocusOrShellChanged);
    FloxNavShell.instance.removeListener(_onFocusOrShellChanged);
    FloxNavShell.instance.playerControlsVisibleNotifier
        .removeListener(_onFocusOrShellChanged);
    LiquidGlassFocusOverlay.resyncNotifier.removeListener(_onResync);
    _glideCtrl.dispose();
    super.dispose();
  }

  void _onFocusOrShellChanged() {
    _scheduleMeasure();
  }

  void _onResync() {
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

  void _hideOverlay() {
    if (LiquidGlassFocusOverlay.activeFocusNodeNotifier.value != null) {
      LiquidGlassFocusOverlay.activeFocusNodeNotifier.value = null;
    }
    if (_visible) {
      _lastRect = _currentRect() ?? _toRect;
      _lastRadius = _currentRadius() ?? _toRadius;
      _lastHiddenAt = DateTime.now();
      setState(() => _visible = false);
    }
  }

  void _measureAndGlide() {
    final snap = LiquidGlassFocusOverlay._snapNextMeasure;
    LiquidGlassFocusOverlay._snapNextMeasure = false;

    final shell = FloxNavShell.instance;
    if (shell.isFullScreenVideo && !shell.playerControlsVisibleNotifier.value) {
      _hideOverlay();
      return;
    }

    final primary = FocusManager.instance.primaryFocus;
    final ctx = primary?.context;
    if (primary == null || ctx == null || !ctx.mounted) {
      _hideOverlay();
      return;
    }

    // Never draw a tile cursor over an active text-editing caret, or on true
    // FocusScope / traversal / scroll container wrappers.
    if (primary is FocusScopeNode ||
        ctx.widget is EditableText ||
        ctx.widget is FocusScope ||
        ctx.widget is FocusTraversalGroup ||
        ctx.widget is ListView ||
        ctx.widget is GridView ||
        ctx.widget is CustomScrollView ||
        ctx.widget is SingleChildScrollView ||
        ctx.widget is Scrollable ||
        ctx.widget is PageView ||
        ctx.widget is TabBarView) {
      _hideOverlay();
      return;
    }

    // Never draw a full-pane glass/border cursor over the Live TV video preview
    // (especially HTML5 <video> on Web), tab body panels, or the Profiles fan
    // carousel wrapper (whose centered card renders its own cyan border).
    final focusLabel = primary.debugLabel ?? '';
    if (focusLabel.contains('live_tv_preview') ||
        focusLabel.contains('iptv_preview') ||
        focusLabel.contains('video_preview') ||
        focusLabel.contains('tab_body') ||
        focusLabel.contains('profile_deck')) {
      _hideOverlay();
      return;
    }

    final renderObj = ctx.findRenderObject();
    if (renderObj is! RenderBox || !renderObj.hasSize || !renderObj.attached) {
      _hideOverlay();
      return;
    }

    final size = renderObj.size;
    final overlayRender = context.findRenderObject();
    if (overlayRender is! RenderBox || !overlayRender.attached) return;

    final screenSize =
        overlayRender.hasSize && !overlayRender.size.isEmpty
            ? overlayRender.size
            : MediaQuery.sizeOf(context);
    final isExplicitGlassCard = focusLabel.contains('glass_card');
    final isFullScreenWrapper = !isExplicitGlassCard &&
        size.width > screenSize.width * 0.85 &&
        size.height > screenSize.height * 0.55;
    if (size.width < 14 || size.height < 14 || isFullScreenWrapper) {
      _hideOverlay();
      return;
    }

    final transformedRect = MatrixUtils.transformRect(
      renderObj.getTransformTo(overlayRender),
      Offset.zero & size,
    );
    final nextRect = transformedRect.inflate(2.5);
    if (!nextRect.overlaps(Offset.zero & screenSize)) {
      _hideOverlay();
      return;
    }

    if (LiquidGlassFocusOverlay.activeFocusNodeNotifier.value != primary) {
      LiquidGlassFocusOverlay.activeFocusNodeNotifier.value = primary;
    }

    final nextRadius = _resolveRadius(ctx, size);
    final isSameNode = identical(primary, _lastFocusedNode);
    final wasHidden = !_visible;
    final canGlideFromLast = wasHidden &&
        !isSameNode &&
        _lastRect != null &&
        _lastHiddenAt != null &&
        DateTime.now().difference(_lastHiddenAt!) <
            const Duration(milliseconds: 300);

    // Ignore micro-jitter (< 1.2px) on the exact same tile.
    if (_visible &&
        isSameNode &&
        _toRect != null &&
        (nextRect.left - _toRect!.left).abs() < 1.2 &&
        (nextRect.top - _toRect!.top).abs() < 1.2 &&
        (nextRect.width - _toRect!.width).abs() < 1.2 &&
        (nextRect.height - _toRect!.height).abs() < 1.2) {
      return;
    }

    // Only honor snap=true when the *same* focused widget shifted during a
    // scroll. When focus transitions to a different leaf control, always glide.
    final shouldSnap = snap && isSameNode && !wasHidden;
    final startRect = shouldSnap
        ? nextRect
        : (wasHidden
            ? (canGlideFromLast ? _lastRect! : nextRect)
            : (_currentRect() ?? nextRect));
    final startRadius = shouldSnap
        ? nextRadius
        : (wasHidden
            ? (canGlideFromLast ? _lastRadius : nextRadius)
            : (_currentRadius() ?? nextRadius));

    _lastFocusedNode = primary;
    _lastHiddenAt = null;
    _lastRect = nextRect;
    _lastRadius = nextRadius;
    _fromRect = startRect;
    _toRect = nextRect;
    _fromRadius = startRadius;
    _toRadius = nextRadius;

    if (shouldSnap) {
      _glideCtrl.value = 1.0;
      setState(() {});
      return;
    }

    _visible = true;
    if (wasHidden) {
      setState(() {});
    }
    _glideCtrl.forward(from: 0.0);
  }

  double _resolveRadius(BuildContext ctx, Size size) {
    final maxR = math.min(size.width, size.height) / 2.0 + 2.5;
    double? found;

    void inspectWidget(Widget w) {
      if (found != null) return;
      if (w is ClipRRect) {
        final br = w.borderRadius;
        if (br is BorderRadius) {
          found = br.topLeft.x;
        }
      } else if (w is DecoratedBox) {
        final dec = w.decoration;
        if (dec is BoxDecoration) {
          if (dec.shape == BoxShape.circle) {
            found = maxR;
          } else if (dec.borderRadius is BorderRadius) {
            found = (dec.borderRadius as BorderRadius).topLeft.x;
          }
        } else if (dec is ShapeDecoration) {
          final shape = dec.shape;
          if (shape is CircleBorder || shape is StadiumBorder) {
            found = maxR;
          } else if (shape is RoundedRectangleBorder &&
              shape.borderRadius is BorderRadius) {
            found = (shape.borderRadius as BorderRadius).topLeft.x;
          }
        }
      } else if (w is Container && w.decoration is BoxDecoration) {
        final dec = w.decoration as BoxDecoration;
        if (dec.shape == BoxShape.circle) {
          found = maxR;
        } else if (dec.borderRadius is BorderRadius) {
          found = (dec.borderRadius as BorderRadius).topLeft.x;
        }
      } else if (w is Material) {
        final shape = w.shape;
        final br = w.borderRadius;
        if (shape is CircleBorder || shape is StadiumBorder) {
          found = maxR;
        } else if (shape is RoundedRectangleBorder &&
            shape.borderRadius is BorderRadius) {
          found = (shape.borderRadius as BorderRadius).topLeft.x;
        } else if (br is BorderRadius) {
          found = br.topLeft.x;
        }
      } else if (w is PhysicalModel) {
        if (w.shape == BoxShape.circle) {
          found = maxR;
        } else {
          found = w.borderRadius?.topLeft.x;
        }
      }
    }

    int depth = 0;
    void visitor(Element el) {
      if (found != null || depth > 5) return;
      inspectWidget(el.widget);
      if (found != null) return;
      depth++;
      el.visitChildren(visitor);
      depth--;
    }

    if (ctx is Element) {
      ctx.visitChildren(visitor);
    }
    if (found != null) {
      return found!.clamp(4.0, maxR);
    }
    return _estimateRadius(size);
  }

  double _estimateRadius(Size size) {
    if (size.height <= 48 && size.width >= size.height * 1.55) {
      return size.height / 2.0 + 2.5;
    }
    if ((size.width - size.height).abs() < 2.0 && size.width <= 64) {
      return size.width / 2.0 + 2.5;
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
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: (_visible && _toRect != null) ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
        child: _toRect == null
            ? const SizedBox.shrink()
            : RepaintBoundary(
                child: AnimatedBuilder(
                  animation: _glideCurve,
                  builder: (_, _) {
                    final rect = _currentRect();
                    if (rect == null || rect.isEmpty) {
                      return const SizedBox.shrink();
                    }
                    final radius = _currentRadius() ?? 14.0;
                    final t = _glideCurve.value;
                    final intensity = lerpDouble(1.0, 0.78, t) ?? 0.78;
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

    // 1. Soft cyan-to-teal outer bloom (no BackdropFilter for 60fps on Fire TV).
    final bloomPaint = Paint()
      ..color = const Color(0xFF00D4FF).withValues(alpha: 0.28 * intensity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 6.0
      ..maskFilter = const MaskFilter.blur(BlurStyle.normal, 10.0);
    canvas.drawRRect(rrect, bloomPaint);

    // 2. Subtle frosted liquid-glass sheen (keeps underlying artwork/text crisp).
    final glassPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          Colors.white.withValues(alpha: 0.14 * intensity),
          const Color(0xFF00D4FF).withValues(alpha: 0.08 * intensity),
          const Color(0xFF14F1D9).withValues(alpha: 0.09 * intensity),
        ],
      ).createShader(rect);
    canvas.drawRRect(rrect, glassPaint);

    // 3. Crisp 1.8px cyan-to-teal translucent liquid-glass rim.
    final rimPaint = Paint()
      ..shader = LinearGradient(
        begin: Alignment.topLeft,
        end: Alignment.bottomRight,
        colors: [
          const Color(0xFF80EEFF).withValues(alpha: 0.92 * intensity),
          const Color(0xFF00D4FF).withValues(alpha: 0.85 * intensity),
          const Color(0xFF14F1D9).withValues(alpha: 0.78 * intensity),
        ],
      ).createShader(rect)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.8;
    canvas.drawRRect(rrect, rimPaint);

    // 4. Specular top-left glass edge highlight.
    final innerRect = rect.deflate(1.2);
    if (innerRect.width > 12 && innerRect.height > 12) {
      final innerRRect = RRect.fromRectAndRadius(
        innerRect,
        Radius.circular(math.max(2.0, radius - 1.2)),
      );
      final specularPaint = Paint()
        ..shader = LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.center,
          colors: [
            Colors.white.withValues(alpha: 0.52 * intensity),
            Colors.white.withValues(alpha: 0.0),
          ],
        ).createShader(innerRect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.0;
      canvas.drawRRect(innerRRect, specularPaint);
    }
  }

  @override
  bool shouldRepaint(covariant _LiquidGlassCursorPainter oldDelegate) =>
      oldDelegate.rect != rect ||
      oldDelegate.radius != radius ||
      oldDelegate.intensity != intensity;
}
