import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../profile_screen.dart';
import '../profile_storage.dart';
import '../services/om_ai_voice_service.dart';
import '../tv_focus.dart';

/// AGY-style living holographic orb painter with swirling cyan, electric violet,
/// and gold energy rings that breathe when idle, expand when TV D-pad focused,
/// and morph into a live reactive waveform when listening to voice input.
class OmAiOrbPainter extends CustomPainter {
  final double phase;
  final double energy;
  final bool focused;
  final bool listening;

  const OmAiOrbPainter({
    required this.phase,
    required this.energy,
    required this.focused,
    required this.listening,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseRadius = math.min(size.width, size.height) * 0.42;
    final breathe = 1.0 + math.sin(phase * math.pi * 2) * 0.06;
    final r = baseRadius * (focused ? 1.12 : breathe);

    const cyan = Color(0xFF00D4FF);
    const violet = Color(0xFF9B5CFF);
    const gold = Color(0xFFFFD166);

    // Outer ambient luminous aura.
    final auraPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          (listening ? violet : cyan).withValues(alpha: focused ? 0.55 : 0.34),
          violet.withValues(alpha: focused ? 0.25 : 0.14),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: center, radius: r * 1.9));
    canvas.drawCircle(center, r * 1.9, auraPaint);

    if (listening) {
      // Morph into a live reactive multi-bar waveform while listening.
      final barCount = 5;
      final barWidth = math.max(1.8, size.width * 0.085);
      final gap = barWidth * 0.9;
      final totalWidth = barCount * barWidth + (barCount - 1) * gap;
      final startX = center.dx - totalWidth / 2 + barWidth / 2;
      final barColors = [cyan, violet, gold, violet, cyan];
      for (int i = 0; i < barCount; i++) {
        final wave = math
            .sin((phase * math.pi * 4) + i * 0.95)
            .abs();
        final amp = (0.32 + (energy.clamp(0.15, 1.0) * 0.68)) *
            (0.45 + 0.55 * wave);
        final barH = size.height * 0.72 * amp;
        final x = startX + i * (barWidth + gap);
        final rect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(x, center.dy),
            width: barWidth,
            height: math.max(barWidth * 1.2, barH),
          ),
          Radius.circular(barWidth),
        );
        canvas.drawRRect(
          rect,
          Paint()..color = barColors[i],
        );
      }
      return;
    }

    // Core holographic sphere.
    final corePaint = Paint()
      ..shader = RadialGradient(
        center: const Alignment(-0.3, -0.35),
        colors: [
          Colors.white.withValues(alpha: 0.92),
          cyan.withValues(alpha: 0.85),
          violet.withValues(alpha: 0.88),
          const Color(0xFF0A1633),
        ],
        stops: const [0.0, 0.34, 0.72, 1.0],
      ).createShader(Rect.fromCircle(center: center, radius: r));
    canvas.drawCircle(center, r * 0.86, corePaint);

    // Three swirling energy rings (cyan, electric violet, gold).
    void drawRing({
      required double tiltRad,
      required double spinSpeed,
      required Color color,
      required double strokeWidth,
      required double sweepScale,
    }) {
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(tiltRad + phase * math.pi * 2 * spinSpeed);
      final oval = Rect.fromCenter(
        center: Offset.zero,
        width: r * 2.25 * sweepScale,
        height: r * 0.98 * sweepScale,
      );
      final paint = Paint()
        ..color = color.withValues(alpha: focused ? 0.96 : 0.82)
        ..style = PaintingStyle.stroke
        ..strokeWidth = strokeWidth
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(oval, 0, math.pi * 1.55, false, paint);
      canvas.restore();
    }

    drawRing(
      tiltRad: 0.25,
      spinSpeed: 1.0,
      color: focused ? kFloxTvInvertedText : cyan,
      strokeWidth: focused ? 1.8 : 1.5,
      sweepScale: 1.0,
    );
    drawRing(
      tiltRad: -0.95,
      spinSpeed: -1.4,
      color: violet,
      strokeWidth: focused ? 1.6 : 1.35,
      sweepScale: 0.95,
    );
    drawRing(
      tiltRad: 1.15,
      spinSpeed: 0.8,
      color: gold,
      strokeWidth: 1.25,
      sweepScale: 1.06,
    );
  }

  @override
  bool shouldRepaint(covariant OmAiOrbPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.energy != energy ||
      oldDelegate.focused != focused ||
      oldDelegate.listening != listening;
}

/// Standalone animated living orb used both inside the top-right header pill
/// and inside the OM AI glassmorphic overlay.
class OmAiAnimatedOrb extends StatefulWidget {
  final double size;
  final bool focused;
  final bool forceListening;

  const OmAiAnimatedOrb({
    super.key,
    this.size = 22,
    this.focused = false,
    this.forceListening = false,
  });

  @override
  State<OmAiAnimatedOrb> createState() => _OmAiAnimatedOrbState();
}

class _OmAiAnimatedOrbState extends State<OmAiAnimatedOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 3400),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: OmAiVoiceService.instance.isListening,
      builder: (_, listeningSvc, _) {
        final listening = widget.forceListening || listeningSvc;
        return ValueListenableBuilder<double>(
          valueListenable: OmAiVoiceService.instance.soundLevel,
          builder: (_, energy, _) => AnimatedBuilder(
            animation: _controller,
            builder: (_, _) => CustomPaint(
              size: Size.square(widget.size),
              painter: OmAiOrbPainter(
                phase: _controller.value,
                energy: energy,
                focused: widget.focused,
                listening: listening,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Fixed-position top-right **`✦ OM AI`** header pill placed directly next to
/// the active Profile Avatar on every screen except Settings.
class OmAiOrbPillButton extends StatelessWidget {
  final FocusNode? focusNode;
  final VoidCallback onTap;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveUp;
  final double height;

  const OmAiOrbPillButton({
    super.key,
    this.focusNode,
    required this.onTap,
    this.onMoveLeft,
    this.onMoveRight,
    this.onMoveDown,
    this.onMoveUp,
    this.height = 36,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      focusNode: focusNode,
      onTap: onTap,
      scaleOnFocus: 1.04,
      borderRadius: BorderRadius.circular(999),
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
            onMoveLeft != null) {
          onMoveLeft!();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
            onMoveRight != null) {
          onMoveRight!();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
            onMoveDown != null) {
          onMoveDown!();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
            onMoveUp != null) {
          onMoveUp!();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 140),
        height: height,
        padding: const EdgeInsets.symmetric(horizontal: 11),
        decoration: BoxDecoration(
          color: focused
              ? kFloxTvFocusFill
              : const Color(0xFF0E1728).withValues(alpha: 0.92),
          borderRadius: BorderRadius.circular(999),
          border: Border.all(
            color: focused
                ? kFloxTvAccent
                : kFloxTvAccent.withValues(alpha: 0.45),
            width: focused ? 2.0 : 1.15,
          ),
          boxShadow: focused
              ? kFloxTvDoubleRingShadows
              : [
                  BoxShadow(
                    color: const Color(0xFF9B5CFF).withValues(alpha: 0.24),
                    blurRadius: 12,
                    spreadRadius: 0.5,
                  ),
                  BoxShadow(
                    color: kFloxTvAccent.withValues(alpha: 0.2),
                    blurRadius: 10,
                    spreadRadius: 0.5,
                  ),
                ],
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            OmAiAnimatedOrb(
              size: height >= 36 ? 21 : 18,
              focused: focused,
            ),
            const SizedBox(width: 6),
            Text(
              '✦ OM AI',
              style: TextStyle(
                color: focused ? kFloxTvInvertedText : Colors.white,
                fontSize: 11.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

/// Compact D-pad focusable Profile Avatar pill placed immediately to the right
/// of `✦ OM AI` across screens (except Settings).
class OmAiProfileAvatarButton extends StatelessWidget {
  final FocusNode? focusNode;
  final VoidCallback? onTap;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveUp;
  final double size;

  const OmAiProfileAvatarButton({
    super.key,
    this.focusNode,
    this.onTap,
    this.onMoveLeft,
    this.onMoveRight,
    this.onMoveDown,
    this.onMoveUp,
    this.size = 36,
  });

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<FloxProfile?>(
      valueListenable: FloxProfileStorage.activeProfileNotifier,
      builder: (_, profile, _) {
        final name = (profile?.name ?? FloxProfileStorage.activeProfileId).trim();
        final initial = name.isNotEmpty ? name[0].toUpperCase() : 'P';
        final c1 = Color(profile?.color1Value ?? 0xFF00D4FF);
        final c2 = Color(profile?.color2Value ?? 0xFF9B5CFF);

        return Tooltip(
          message: name.isNotEmpty ? 'Profile: $name' : 'Switch Profile',
          child: FloxTvFocusable(
            focusNode: focusNode,
            scaleOnFocus: 1.05,
            borderRadius: BorderRadius.circular(999),
            onTap: onTap ??
                () {
                  Navigator.of(context).pushReplacement(
                    MaterialPageRoute(
                      builder: (_) => const ProfileSelectionScreen(),
                    ),
                  );
                },
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
                  onMoveLeft != null) {
                onMoveLeft!();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
                  onMoveRight != null) {
                onMoveRight!();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                  onMoveDown != null) {
                onMoveDown!();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                  onMoveUp != null) {
                onMoveUp!();
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            builder: (_, focused) => AnimatedContainer(
              duration: const Duration(milliseconds: 140),
              width: size,
              height: size,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: focused ? kFloxTvFocusFill : null,
                gradient: focused
                    ? null
                    : LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [c1, c2],
                      ),
                border: Border.all(
                  color: focused
                      ? kFloxTvAccent
                      : Colors.white.withValues(alpha: 0.4),
                  width: focused ? 2.2 : 1.2,
                ),
                boxShadow: focused ? kFloxTvDoubleRingShadows : null,
              ),
              alignment: Alignment.center,
              child: Text(
                initial,
                style: TextStyle(
                  color: focused ? kFloxTvInvertedText : Colors.white,
                  fontSize: size * 0.42,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Non-blocking translucent speech bubble shown directly below **`✦ OM AI`**
/// for 5 seconds after unlocking a profile. Fades automatically or immediately
/// upon any remote key press / pointer movement.
class OmAiWelcomeBubble extends StatefulWidget {
  final String profileName;
  final VoidCallback onDismissed;

  const OmAiWelcomeBubble({
    super.key,
    required this.profileName,
    required this.onDismissed,
  });

  @override
  State<OmAiWelcomeBubble> createState() => _OmAiWelcomeBubbleState();
}

class _OmAiWelcomeBubbleState extends State<OmAiWelcomeBubble> {
  Timer? _autoTimer;
  bool _visible = true;
  bool _dismissStarted = false;

  @override
  void initState() {
    super.initState();
    _autoTimer = Timer(const Duration(seconds: 5), _dismiss);
  }

  void _dismiss() {
    if (_dismissStarted) return;
    _dismissStarted = true;
    _autoTimer?.cancel();
    if (!mounted) return;
    setState(() => _visible = false);
    Timer(const Duration(milliseconds: 220), () {
      if (mounted) widget.onDismissed();
    });
  }

  @override
  void dispose() {
    _autoTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: AnimatedOpacity(
        opacity: _visible ? 1.0 : 0.0,
        duration: const Duration(milliseconds: 200),
        curve: Curves.easeOut,
        child: Container(
          constraints: const BoxConstraints(maxWidth: 330),
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
          decoration: BoxDecoration(
            color: const Color(0xE60B1426),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: kFloxTvAccent.withValues(alpha: 0.65),
              width: 1.2,
            ),
            boxShadow: [
              BoxShadow(
                color: kFloxTvAccent.withValues(alpha: 0.25),
                blurRadius: 18,
                spreadRadius: 1,
              ),
              BoxShadow(
                color: const Color(0xFF9B5CFF).withValues(alpha: 0.18),
                blurRadius: 22,
                spreadRadius: 1,
              ),
            ],
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const Padding(
                padding: EdgeInsets.only(top: 2),
                child: OmAiAnimatedOrb(size: 18),
              ),
              const SizedBox(width: 9),
              Flexible(
                child: Text(
                  'Welcome back, ${widget.profileName}! I\'m OM AI—tap me anytime to navigate or find something to watch.',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w600,
                    height: 1.35,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}
