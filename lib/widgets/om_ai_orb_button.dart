import 'dart:async';
import 'dart:math' as math;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../flox_version_service.dart';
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
  final VoiceState voiceState;

  const OmAiOrbPainter({
    required this.phase,
    required this.energy,
    required this.focused,
    this.voiceState = VoiceState.idle,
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
    const aqua = Color(0xFF38E8FF);

    final isListening = voiceState == VoiceState.listening;
    final isThinking = voiceState == VoiceState.thinking;
    final isSpeaking = voiceState == VoiceState.speaking;

    // Outer ambient luminous aura.
    final auraColor = isListening
        ? violet
        : (isThinking ? gold : (isSpeaking ? aqua : cyan));
    final auraPaint = Paint()
      ..shader = RadialGradient(
        colors: [
          auraColor.withValues(alpha: focused ? 0.55 : 0.36),
          violet.withValues(alpha: focused ? 0.25 : 0.14),
          Colors.transparent,
        ],
      ).createShader(Rect.fromCircle(center: center, radius: r * 1.9));
    canvas.drawCircle(center, r * 1.9, auraPaint);

    if (isListening || isSpeaking) {
      // Listening: energetic reactive soundwave bars; Speaking: calm rhythmic wave.
      final barCount = 5;
      final barWidth = math.max(1.8, size.width * 0.085);
      final gap = barWidth * 0.9;
      final totalWidth = barCount * barWidth + (barCount - 1) * gap;
      final startX = center.dx - totalWidth / 2 + barWidth / 2;
      final barColors = isSpeaking
          ? [aqua, cyan, violet, cyan, aqua]
          : [cyan, violet, gold, violet, cyan];
      final effectiveEnergy = isSpeaking
          ? 0.55
          : (energy > 0.04 ? energy.clamp(0.18, 1.0) : 0.58);
      final speed = isSpeaking ? 2.4 : 4.2;
      for (int i = 0; i < barCount; i++) {
        final wave = math.sin((phase * math.pi * speed) + i * 0.95).abs();
        final amp = (0.30 + effectiveEnergy * 0.70) * (0.42 + 0.58 * wave);
        final barH = size.height * (isSpeaking ? 0.60 : 0.74) * amp;
        final x = startX + i * (barWidth + gap);
        final rect = RRect.fromRectAndRadius(
          Rect.fromCenter(
            center: Offset(x, center.dy),
            width: barWidth,
            height: math.max(barWidth * 1.2, barH),
          ),
          Radius.circular(barWidth),
        );
        canvas.drawRRect(rect, Paint()..color = barColors[i]);
      }
      return;
    }

    if (isThinking) {
      // Orbiting gradient shimmer dots around a soft pulsing core.
      final coreGlow = Paint()
        ..shader = RadialGradient(
          colors: [
            Colors.white.withValues(alpha: 0.85),
            cyan.withValues(alpha: 0.45),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: center, radius: r * 0.65));
      canvas.drawCircle(center, r * 0.65, coreGlow);

      final dotColors = [cyan, violet, gold];
      final orbitR = r * 0.92;
      for (int i = 0; i < 3; i++) {
        final angle = phase * math.pi * 2 * 1.6 + (i * math.pi * 2 / 3);
        final dx = center.dx + math.cos(angle) * orbitR;
        final dy = center.dy + math.sin(angle) * orbitR;
        final dotR = math.max(2.0, size.width * 0.105);
        canvas.drawCircle(Offset(dx, dy), dotR, Paint()..color = dotColors[i]);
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
      oldDelegate.voiceState != voiceState;
}

/// Standalone animated living orb used both inside the top-right header pill
/// and inside the OM AI glassmorphic overlay.
class OmAiAnimatedOrb extends StatefulWidget {
  final double size;
  final bool focused;
  final bool forceListening;
  final VoiceState? overrideState;

  const OmAiAnimatedOrb({
    super.key,
    this.size = 22,
    this.focused = false,
    this.forceListening = false,
    this.overrideState,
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
    return ValueListenableBuilder<VoiceState>(
      valueListenable: OmAiVoiceService.instance.voiceState,
      builder: (_, svcState, _) {
        final effectiveState = widget.overrideState ??
            (widget.forceListening ? VoiceState.listening : svcState);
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
                voiceState: effectiveState,
              ),
            ),
          ),
        );
      },
    );
  }
}

/// Prominent custom-painted liquid-glass **OM AI Voice Orb** (`idle`,
/// `listening`, `thinking`, `speaking`) placed above the transcript/reply area
/// in the OM AI overlay. Respects `MediaQuery.disableAnimationsOf(context)`.
class OmAiVoiceOrb extends StatefulWidget {
  final double size;
  final FocusNode? focusNode;
  final VoidCallback onTap;

  const OmAiVoiceOrb({
    super.key,
    this.size = 74,
    this.focusNode,
    required this.onTap,
  });

  @override
  State<OmAiVoiceOrb> createState() => _OmAiVoiceOrbState();
}

class _OmAiVoiceOrbState extends State<OmAiVoiceOrb>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 2800),
    )..repeat();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final reduceMotion = MediaQuery.disableAnimationsOf(context);
    return ValueListenableBuilder<VoiceState>(
      valueListenable: OmAiVoiceService.instance.voiceState,
      builder: (_, vState, _) => ValueListenableBuilder<double>(
        valueListenable: OmAiVoiceService.instance.soundLevel,
        builder: (_, energy, _) => FloxTvFocusable(
          focusNode: widget.focusNode,
          borderRadius: BorderRadius.circular(999),
          scaleOnFocus: 1.05,
          onTap: widget.onTap,
          builder: (_, focused) {
            final paintPhase = reduceMotion ? 0.25 : _controller.value;
            return AnimatedBuilder(
              animation: _controller,
              builder: (_, _) => CustomPaint(
                size: Size.square(widget.size),
                painter: _OmAiVoiceOrbPainter(
                  phase: reduceMotion ? 0.25 : paintPhase,
                  energy: energy,
                  focused: focused,
                  voiceState: vState,
                ),
              ),
            );
          },
        ),
      ),
    );
  }
}

class _OmAiVoiceOrbPainter extends CustomPainter {
  final double phase;
  final double energy;
  final bool focused;
  final VoiceState voiceState;

  const _OmAiVoiceOrbPainter({
    required this.phase,
    required this.energy,
    required this.focused,
    required this.voiceState,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final center = Offset(size.width / 2, size.height / 2);
    final baseR = math.min(size.width, size.height) * 0.34;
    final breathe = 1.0 + math.sin(phase * math.pi * 2) * 0.05;
    final orbR = baseR * (voiceState == VoiceState.listening ? 1.08 : breathe);

    const cyan = Color(0xFF00D4FF);
    const teal = Color(0xFF00BFA5);
    const violet = Color(0xFF9B5CFF);
    const gold = Color(0xFFFFD166);
    const aqua = Color(0xFF38E8FF);

    // Ambient soft outer glow.
    final glowColor = switch (voiceState) {
      VoiceState.listening => violet,
      VoiceState.thinking => gold,
      VoiceState.speaking => aqua,
      VoiceState.idle => cyan,
    };
    canvas.drawCircle(
      center,
      orbR * 1.55,
      Paint()
        ..shader = RadialGradient(
          colors: [
            glowColor.withValues(alpha: focused ? 0.50 : 0.32),
            violet.withValues(alpha: focused ? 0.22 : 0.12),
            Colors.transparent,
          ],
        ).createShader(Rect.fromCircle(center: center, radius: orbR * 1.55)),
    );

    if (voiceState == VoiceState.listening) {
      // Two pulsing concentric aura rings.
      for (int ring = 0; ring < 2; ring++) {
        final t = (phase + ring * 0.5) % 1.0;
        final ringR = orbR * (1.05 + t * 0.52);
        final alpha = (1.0 - t) * 0.55;
        canvas.drawCircle(
          center,
          ringR,
          Paint()
            ..color = (ring == 0 ? cyan : violet).withValues(alpha: alpha)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 2.0,
        );
      }
    } else if (voiceState == VoiceState.speaking) {
      // Calm rhythmic sine-wave ripple rings synced with TTS.
      for (int ring = 0; ring < 2; ring++) {
        final wave = 0.5 + 0.5 * math.sin(phase * math.pi * 2 + ring * 1.4);
        final ringR = orbR * (1.12 + wave * 0.26 + ring * 0.14);
        canvas.drawCircle(
          center,
          ringR,
          Paint()
            ..color = aqua.withValues(alpha: 0.34 - ring * 0.12)
            ..style = PaintingStyle.stroke
            ..strokeWidth = 1.8,
        );
      }
    }

    // Core liquid-glass sphere (deep cyan, violet, and teal radial gradient).
    canvas.drawCircle(
      center,
      orbR,
      Paint()
        ..shader = RadialGradient(
          center: const Alignment(-0.28, -0.32),
          colors: [
            Colors.white.withValues(alpha: 0.90),
            cyan.withValues(alpha: 0.88),
            teal.withValues(alpha: 0.82),
            violet.withValues(alpha: 0.90),
            const Color(0xFF0A142B),
          ],
          stops: const [0.0, 0.25, 0.52, 0.80, 1.0],
        ).createShader(Rect.fromCircle(center: center, radius: orbR)),
    );

    // Glass specular highlight arc at top-left.
    canvas.drawArc(
      Rect.fromCircle(center: center, radius: orbR * 0.82),
      -math.pi * 0.85,
      math.pi * 0.45,
      false,
      Paint()
        ..color = Colors.white.withValues(alpha: 0.55)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2.2
        ..strokeCap = StrokeCap.round,
    );

    // Focus / glass rim.
    canvas.drawCircle(
      center,
      orbR,
      Paint()
        ..color = (focused ? aqua : Colors.white.withValues(alpha: 0.38))
        ..style = PaintingStyle.stroke
        ..strokeWidth = focused ? 2.4 : 1.1,
    );

    if (voiceState == VoiceState.listening || voiceState == VoiceState.speaking) {
      // Live 9-bar rounded audio equalizer / rhythmic sine waveform inside orb.
      const barCount = 9;
      final barWidth = math.max(2.0, orbR * 0.11);
      final gap = barWidth * 0.68;
      final totalW = barCount * barWidth + (barCount - 1) * gap;
      final startX = center.dx - totalW / 2 + barWidth / 2;
      final effectiveEnergy = voiceState == VoiceState.speaking
          ? 0.58
          : (energy > 0.04 ? energy.clamp(0.22, 1.0) : 0.62);
      final speed = voiceState == VoiceState.speaking ? 2.4 : 4.6;
      for (int i = 0; i < barCount; i++) {
        final wave = math.sin(phase * math.pi * speed + i * 0.72).abs();
        final centerBias = 1.0 - ((i - 4).abs() / 5.5);
        final amp =
            (0.26 + effectiveEnergy * 0.74) * (0.35 + 0.65 * wave) * centerBias;
        final barH = math.max(barWidth * 1.4, orbR * 1.25 * amp);
        final x = startX + i * (barWidth + gap);
        canvas.drawRRect(
          RRect.fromRectAndRadius(
            Rect.fromCenter(
              center: Offset(x, center.dy),
              width: barWidth,
              height: barH,
            ),
            Radius.circular(barWidth),
          ),
          Paint()..color = Colors.white.withValues(alpha: 0.94),
        );
      }
    } else if (voiceState == VoiceState.thinking) {
      // Flowing, orbiting multi-color aurora swirl wrapping the orb.
      canvas.save();
      canvas.translate(center.dx, center.dy);
      canvas.rotate(phase * math.pi * 2 * 1.5);
      final swirlRect = Rect.fromCircle(center: Offset.zero, radius: orbR * 1.22);
      final swirlPaint = Paint()
        ..shader = const SweepGradient(
          colors: [cyan, violet, gold, aqua, cyan],
        ).createShader(swirlRect)
        ..style = PaintingStyle.stroke
        ..strokeWidth = 3.2
        ..strokeCap = StrokeCap.round;
      canvas.drawArc(swirlRect, 0, math.pi * 1.45, false, swirlPaint);
      canvas.drawArc(
        Rect.fromCircle(center: Offset.zero, radius: orbR * 1.36),
        math.pi,
        math.pi * 0.85,
        false,
        Paint()
          ..color = violet.withValues(alpha: 0.75)
          ..style = PaintingStyle.stroke
          ..strokeWidth = 2.0
          ..strokeCap = StrokeCap.round,
      );
      canvas.restore();
    }
  }

  @override
  bool shouldRepaint(covariant _OmAiVoiceOrbPainter oldDelegate) =>
      oldDelegate.phase != phase ||
      oldDelegate.energy != energy ||
      oldDelegate.focused != focused ||
      oldDelegate.voiceState != voiceState;
}

/// Fixed-position top-right **`✦ OM AI`** header pill placed directly next to
/// the active Profile Avatar on every screen except Settings.
class OmAiOrbPillButton extends StatelessWidget {
  final FocusNode? focusNode;
  final bool autofocus;
  final VoidCallback onTap;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveUp;
  final double height;

  const OmAiOrbPillButton({
    super.key,
    this.focusNode,
    this.autofocus = false,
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
      autofocus: autofocus,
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
      builder: (_, focused) => ValueListenableBuilder<AppUpdateInfo?>(
        valueListenable: FloxVersionService.instance.availableUpdateNotifier,
        builder: (_, availableUpdate, _) {
          return ValueListenableBuilder<String>(
            valueListenable:
                FloxVersionService.instance.skippedUpdateVersionNotifier,
            builder: (_, skippedVersion, _) {
              final hasUpdate = availableUpdate != null &&
                  availableUpdate.displayVersion.trim() !=
                      skippedVersion.trim();
              return Stack(
            clipBehavior: Clip.none,
            children: [
              AnimatedContainer(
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
                        ? Colors.transparent
                        : kFloxTvAccent.withValues(alpha: 0.45),
                    width: 1.15,
                  ),
                  boxShadow: focused
                      ? null
                      : [
                          BoxShadow(
                            color:
                                const Color(0xFF9B5CFF).withValues(alpha: 0.24),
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
              if (hasUpdate)
                Positioned(
                  top: -2,
                  right: -2,
                  child: _OmAiPulsingUpdateDot(focused: focused),
                ),
            ],
          );
            },
          );
        },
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
                      ? Colors.transparent
                      : Colors.white.withValues(alpha: 0.4),
                  width: 1.2,
                ),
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

class _OmAiPulsingUpdateDot extends StatefulWidget {
  final bool focused;

  const _OmAiPulsingUpdateDot({required this.focused});

  @override
  State<_OmAiPulsingUpdateDot> createState() => _OmAiPulsingUpdateDotState();
}

class _OmAiPulsingUpdateDotState extends State<_OmAiPulsingUpdateDot>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller;

  @override
  void initState() {
    super.initState();
    _controller = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 1300),
    )..repeat(reverse: true);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _controller,
      builder: (_, _) {
        final t = _controller.value;
        final scale = 0.88 + (0.28 * t);
        return Transform.scale(
          scale: scale,
          child: Container(
            width: 9,
            height: 9,
            decoration: BoxDecoration(
              shape: BoxShape.circle,
              color: widget.focused ? kFloxTvInvertedText : kFloxTvAccent,
              border: Border.all(
                color: widget.focused
                    ? kFloxTvAccent
                    : const Color(0xFF050B14),
                width: 1.5,
              ),
              boxShadow: [
                BoxShadow(
                  color: kFloxTvAccent.withValues(alpha: 0.55 + (0.35 * t)),
                  blurRadius: 6 + (4 * t),
                  spreadRadius: 0.8,
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

/// Non-focus-stealing, auto-dismissing (6s) corner toast shown during active
/// video playback when a newer OmiaTV release is detected in the background.
class OmAiPlayerUpdateToast extends StatefulWidget {
  const OmAiPlayerUpdateToast({super.key});

  @override
  State<OmAiPlayerUpdateToast> createState() => _OmAiPlayerUpdateToastState();
}

class _OmAiPlayerUpdateToastState extends State<OmAiPlayerUpdateToast> {
  Timer? _hideTimer;
  Timer? _clearTimer;
  AppUpdateInfo? _activeInfo;
  bool _visible = false;
  int _lastHandledSeq = -1;

  @override
  void initState() {
    super.initState();
    FloxVersionService.instance.availableUpdateNotifier
        .addListener(_onUpdateChanged);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _onUpdateChanged();
    });
  }

  void _onUpdateChanged() {
    final info = FloxVersionService.instance.availableUpdateNotifier.value;
    if (info == null) return;
    if (info.checkSequence == _lastHandledSeq) return;
    _lastHandledSeq = info.checkSequence;

    if (!FloxVersionService.instance.shouldShowUpdateToast(info)) return;
    FloxVersionService.instance.markUpdateToastShown(info.displayVersion);

    _hideTimer?.cancel();
    _clearTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _activeInfo = info;
      _visible = true;
    });

    _hideTimer = Timer(const Duration(seconds: 6), () {
      if (!mounted) return;
      setState(() => _visible = false);
      _clearTimer = Timer(const Duration(milliseconds: 260), () {
        if (mounted && !_visible) {
          setState(() => _activeInfo = null);
        }
      });
    });
  }

  @override
  void dispose() {
    FloxVersionService.instance.availableUpdateNotifier
        .removeListener(_onUpdateChanged);
    _hideTimer?.cancel();
    _clearTimer?.cancel();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final info = _activeInfo;
    if (info == null) return const SizedBox.shrink();

    return ExcludeFocus(
      child: IgnorePointer(
        child: AnimatedOpacity(
          opacity: _visible ? 1.0 : 0.0,
          duration: const Duration(milliseconds: 240),
          curve: Curves.easeOut,
          child: Container(
            constraints: const BoxConstraints(maxWidth: 400),
            padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
            decoration: BoxDecoration(
              color: const Color(0xEC0A1222),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(
                color: kFloxTvAccent.withValues(alpha: 0.7),
                width: 1.3,
              ),
              boxShadow: [
                BoxShadow(
                  color: kFloxTvAccent.withValues(alpha: 0.22),
                  blurRadius: 16,
                  spreadRadius: 1,
                ),
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.55),
                  blurRadius: 18,
                ),
              ],
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                const OmAiAnimatedOrb(size: 18),
                const SizedBox(width: 9),
                Flexible(
                  child: Text(
                    'OM AI: Update v${info.version} is available — install after watching.',
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w700,
                      height: 1.3,
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
