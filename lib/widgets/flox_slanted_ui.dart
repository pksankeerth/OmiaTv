import 'dart:math' as math show max;
import 'dart:typed_data';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../tv_focus.dart';

/// Shared visual tokens for the OmiaTV slanted pill & curved-rectangle UI.
const double kFloxSlantFactor = 0.14;
const double kFloxCardRadius = 18.0;
const double kFloxPillRadius = 14.0;
const Color kFloxGlassSurface = Color(0xCC0D131F);
const Color kFloxGlassSurfaceSubtle = Color(0x990B101B);
const Color kFloxGlassChip = Color(0x18FFFFFF);
const Color kFloxHairlineBorder = Color(0x28FFFFFF);
const Duration kFloxFocusDuration = Duration(milliseconds: 130);

/// An [OutlinedBorder] that renders a smooth rounded rectangle with a subtle
/// horizontal slant, keeping all four corners cleanly curved inside `rect`.
class FloxSlantedRoundedBorder extends OutlinedBorder {
  final double radius;
  final double slant;

  const FloxSlantedRoundedBorder({
    super.side,
    this.radius = kFloxPillRadius,
    this.slant = kFloxSlantFactor,
  });

  @override
  OutlinedBorder copyWith({BorderSide? side}) {
    return FloxSlantedRoundedBorder(
      side: side ?? this.side,
      radius: radius,
      slant: slant,
    );
  }

  Path _buildSlantedPath(Rect rect) {
    if (rect.isEmpty) return Path();
    final maxDx = math.max(0.0, rect.width * 0.18);
    final dx = (rect.height * 0.5 * slant.abs()).clamp(0.0, maxDx);
    final innerRect = Rect.fromLTRB(
      rect.left + dx,
      rect.top,
      rect.right - dx,
      rect.bottom,
    );
    final maxRadius = math.max(0.0, innerRect.shortestSide * 0.5);
    final rrect = RRect.fromRectAndRadius(
      innerRect,
      Radius.circular(radius.clamp(0.0, maxRadius)),
    );
    final path = Path()..addRRect(rrect);
    if (slant == 0) return path;
    final s = -slant;
    final cy = rect.center.dy;
    final matrix = Float64List.fromList(<double>[
      1, 0, 0, 0,
      s, 1, 0, 0,
      0, 0, 1, 0,
      -s * cy, 0, 0, 1,
    ]);
    return path.transform(matrix);
  }

  @override
  Path getInnerPath(Rect rect, {TextDirection? textDirection}) {
    return _buildSlantedPath(rect.deflate(side.strokeInset));
  }

  @override
  Path getOuterPath(Rect rect, {TextDirection? textDirection}) {
    return _buildSlantedPath(rect);
  }

  @override
  void paint(Canvas canvas, Rect rect, {TextDirection? textDirection}) {
    if (side.style == BorderStyle.none || side.width <= 0) return;
    final paint = side.toPaint();
    canvas.drawPath(
      _buildSlantedPath(rect.deflate(side.strokeInset)),
      paint,
    );
  }

  @override
  ShapeBorder scale(double t) {
    return FloxSlantedRoundedBorder(
      side: side.scale(t),
      radius: radius * t,
      slant: slant,
    );
  }

  @override
  bool operator ==(Object other) {
    if (identical(this, other)) return true;
    return other is FloxSlantedRoundedBorder &&
        other.side == side &&
        other.radius == radius &&
        other.slant == slant;
  }

  @override
  int get hashCode => Object.hash(side, radius, slant);
}

/// Translucent dark glass curved-rectangle container with a crisp hairline
/// border and optional `#00D4FF` cyan highlight when focused/active.
class FloxCurvedPanel extends StatelessWidget {
  final Widget child;
  final EdgeInsetsGeometry? padding;
  final EdgeInsetsGeometry? margin;
  final double radius;
  final bool focused;
  final Color? backgroundColor;
  final double? width;
  final double? height;

  const FloxCurvedPanel({
    super.key,
    required this.child,
    this.padding,
    this.margin,
    this.radius = kFloxCardRadius,
    this.focused = false,
    this.backgroundColor,
    this.width,
    this.height,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedContainer(
      duration: kFloxFocusDuration,
      width: width,
      height: height,
      margin: margin,
      padding: padding,
      decoration: BoxDecoration(
        color: backgroundColor ?? kFloxGlassSurface,
        borderRadius: BorderRadius.circular(radius),
        border: Border.all(
          color: focused ? kFloxTvAccent : kFloxHairlineBorder,
          width: focused ? 2.5 : 1.0,
        ),
        boxShadow: focused ? const [kFloxTvFocusGlow] : null,
      ),
      child: child,
    );
  }
}

/// Focusable slanted pill for navigation bars, category tabs, filter chips,
/// scope chips, transport controls, and primary action buttons.
class FloxSlantedPill extends StatefulWidget {
  final Widget? child;
  final String? label;
  final IconData? icon;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final ValueChanged<bool>? onFocusChange;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool isSelected;
  final bool ensureVisible;
  final double slant;
  final double radius;
  final double scaleOnFocus;
  final EdgeInsetsGeometry padding;
  final Color? inactiveColor;
  final Color? activeColor;
  final double fontSize;

  const FloxSlantedPill({
    super.key,
    this.child,
    this.label,
    this.icon,
    this.onTap,
    this.onLongPress,
    this.onFocusChange,
    this.onKeyEvent,
    this.focusNode,
    this.autofocus = false,
    this.isSelected = false,
    this.ensureVisible = true,
    this.slant = kFloxSlantFactor,
    this.radius = kFloxPillRadius,
    this.scaleOnFocus = 1.03,
    this.padding = const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
    this.inactiveColor,
    this.activeColor,
    this.fontSize = 13,
  }) : assert(child != null || label != null || icon != null);

  @override
  State<FloxSlantedPill> createState() => _FloxSlantedPillState();
}

class _FloxSlantedPillState extends State<FloxSlantedPill> {
  bool _focused = false;
  bool _hovered = false;

  void _handleFocus(bool hasFocus) {
    if (_focused != hasFocus) {
      setState(() => _focused = hasFocus);
    }
    if (hasFocus && widget.ensureVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        Scrollable.ensureVisible(
          context,
          duration: kFloxFocusDuration,
          curve: Curves.easeOut,
          alignmentPolicy: ScrollPositionAlignmentPolicy.keepVisibleAtEnd,
        );
      });
    }
    widget.onFocusChange?.call(hasFocus);
  }

  @override
  Widget build(BuildContext context) {
    final highlighted = _focused || widget.isSelected;
    final fillColor = _focused
        ? (widget.activeColor ?? kFloxTvFocusFill)
        : widget.isSelected
            ? const Color(0xFF00B8E6)
            : (_hovered
                ? const Color(0x2A00D4FF)
                : (widget.inactiveColor ?? kFloxGlassSurfaceSubtle));
    final fgColor = highlighted ? kFloxTvInvertedText : Colors.white.withValues(alpha: 0.90);
    final borderSide = _focused
        ? const BorderSide(color: Colors.white, width: 1.5)
        : widget.isSelected
            ? const BorderSide(color: kFloxTvAccentLight, width: 1.4)
            : const BorderSide(color: kFloxHairlineBorder, width: 1.0);

    final content = widget.child ??
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            if (widget.icon != null) ...[
              Icon(widget.icon, size: widget.fontSize + 3, color: fgColor),
              if (widget.label != null) const SizedBox(width: 7),
            ],
            if (widget.label != null)
              Text(
                widget.label!,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fgColor,
                  fontSize: widget.fontSize,
                  fontWeight: FontWeight.w700,
                  letterSpacing: 0.4,
                ),
              ),
          ],
        );

    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: _handleFocus,
      onKeyEvent: (node, event) {
        if (widget.onKeyEvent != null) {
          final res = widget.onKeyEvent!(node, event);
          if (res == KeyEventResult.handled) return res;
        }
        if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
          widget.onTap?.call();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        cursor: widget.onTap != null ? SystemMouseCursors.click : MouseCursor.defer,
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          child: AnimatedScale(
            scale: _focused ? widget.scaleOnFocus : 1.0,
            duration: kFloxFocusDuration,
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: kFloxFocusDuration,
              curve: Curves.easeOut,
              padding: widget.padding,
              decoration: ShapeDecoration(
                color: fillColor,
                shape: FloxSlantedRoundedBorder(
                  side: borderSide,
                  radius: widget.radius,
                  slant: widget.slant,
                ),
                shadows: _focused
                    ? const [
                        BoxShadow(
                          color: Color(0x8800D4FF),
                          blurRadius: 14,
                          spreadRadius: 1,
                        ),
                      ]
                    : null,
              ),
              child: IconTheme.merge(
                data: IconThemeData(color: fgColor),
                child: DefaultTextStyle.merge(
                  style: TextStyle(
                    color: fgColor,
                    fontWeight: FontWeight.w700,
                  ),
                  child: content,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Curved-rectangle poster / media card frame that keeps artwork visible and
/// renders a crisp `3.5px` `#00D4FF` border + glow + `1.04` scale lift on focus.
class FloxSlantedCardFrame extends StatelessWidget {
  final Widget child;
  final bool focused;
  final double radius;
  final double scaleOnFocus;
  final Color? backgroundColor;

  const FloxSlantedCardFrame({
    super.key,
    required this.child,
    required this.focused,
    this.radius = 16.0,
    this.scaleOnFocus = 1.04,
    this.backgroundColor,
  });

  @override
  Widget build(BuildContext context) {
    return AnimatedScale(
      scale: focused ? scaleOnFocus : 1.0,
      duration: kFloxFocusDuration,
      curve: Curves.easeOut,
      child: AnimatedContainer(
        duration: kFloxFocusDuration,
        curve: Curves.easeOut,
        decoration: BoxDecoration(
          color: backgroundColor ?? kFloxGlassSurfaceSubtle,
          borderRadius: BorderRadius.circular(radius),
          border: Border.all(
            color: focused ? kFloxTvAccent : kFloxHairlineBorder,
            width: focused ? 3.5 : 1.0,
          ),
          boxShadow: focused
              ? const [
                  BoxShadow(
                    color: Color(0x8C00D4FF),
                    blurRadius: 18,
                    spreadRadius: 2,
                  ),
                ]
              : null,
        ),
        child: ClipRRect(
          borderRadius: BorderRadius.circular(radius - (focused ? 2.5 : 1.0)),
          child: child,
        ),
      ),
    );
  }
}

/// Slanted segmented selector for Settings and filter bars.
class FloxSlantedSegmentedControl<T> extends StatelessWidget {
  final List<({T value, String label})> options;
  final T selected;
  final ValueChanged<T> onChanged;
  final double fontSize;

  const FloxSlantedSegmentedControl({
    super.key,
    required this.options,
    required this.selected,
    required this.onChanged,
    this.fontSize = 12,
  });

  @override
  Widget build(BuildContext context) {
    return Wrap(
      spacing: 8,
      runSpacing: 8,
      children: options.map((opt) {
        return FloxSlantedPill(
          label: opt.label,
          isSelected: opt.value == selected,
          fontSize: fontSize,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
          onTap: () => onChanged(opt.value),
        );
      }).toList(),
    );
  }
}

/// High-contrast cyan toggle pill for Settings controls.
class FloxCyanToggle extends StatelessWidget {
  final bool value;
  final ValueChanged<bool> onChanged;
  final FocusNode? focusNode;
  final bool focused;

  const FloxCyanToggle({
    super.key,
    required this.value,
    required this.onChanged,
    this.focusNode,
    this.focused = false,
  });

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: focusNode,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
          onChanged(!value);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: () => onChanged(!value),
        child: AnimatedContainer(
          duration: kFloxFocusDuration,
          width: 52,
          height: 28,
          padding: const EdgeInsets.all(3),
          decoration: ShapeDecoration(
            color: value ? kFloxTvAccent : kFloxGlassChip,
            shape: FloxSlantedRoundedBorder(
              radius: 14,
              slant: 0.10,
              side: BorderSide(
                color: focused
                    ? Colors.white
                    : (value ? kFloxTvAccentLight : kFloxHairlineBorder),
                width: focused ? 2.0 : 1.0,
              ),
            ),
            shadows: focused ? const [kFloxTvFocusGlow] : null,
          ),
          child: Align(
            alignment: value ? Alignment.centerRight : Alignment.centerLeft,
            child: Container(
              width: 20,
              height: 20,
              decoration: BoxDecoration(
                color: value ? kFloxTvInvertedText : Colors.white70,
                borderRadius: BorderRadius.circular(10),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// Universal top-left inner-screen header with two compact slanted icon pills:
/// Back (`←`) and Home (`⌂`). No menu, hamburger, edit, or 3-dot icons.
class FloxInnerBackHomeHeader extends StatefulWidget {
  final FocusNode? backFocusNode;
  final FocusNode? homeFocusNode;
  final VoidCallback? onBack;
  final VoidCallback? onHome;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onMoveDown;
  final bool autofocusBack;

  const FloxInnerBackHomeHeader({
    super.key,
    this.backFocusNode,
    this.homeFocusNode,
    this.onBack,
    this.onHome,
    this.onMoveLeft,
    this.onMoveRight,
    this.onMoveDown,
    this.autofocusBack = false,
  });

  @override
  State<FloxInnerBackHomeHeader> createState() =>
      _FloxInnerBackHomeHeaderState();
}

class _FloxInnerBackHomeHeaderState extends State<FloxInnerBackHomeHeader> {
  FocusNode? _ownedBackNode;
  FocusNode? _ownedHomeNode;

  FocusNode get _backNode =>
      widget.backFocusNode ??
      (_ownedBackNode ??= FocusNode(debugLabel: 'inner_back_pill'));

  FocusNode get _homeNode =>
      widget.homeFocusNode ??
      (_ownedHomeNode ??= FocusNode(debugLabel: 'inner_home_pill'));

  @override
  void dispose() {
    _ownedBackNode?.dispose();
    _ownedHomeNode?.dispose();
    super.dispose();
  }

  void _triggerBack() {
    if (widget.onBack != null) {
      widget.onBack!();
      return;
    }
    final nav = Navigator.of(context);
    if (nav.canPop()) {
      nav.pop();
      return;
    }
    final rootNav = Navigator.of(context, rootNavigator: true);
    if (rootNav.canPop()) {
      rootNav.pop();
      return;
    }
    rootNav.popUntil((route) => route.isFirst);
  }

  void _triggerHome() {
    if (widget.onHome != null) {
      widget.onHome!();
      return;
    }
    final rootNav = Navigator.of(context, rootNavigator: true);
    if (rootNav.canPop()) {
      rootNav.popUntil((route) => route.isFirst);
    } else {
      Navigator.of(context).popUntil((route) => route.isFirst);
    }
  }

  void _focusNode(FocusNode node) {
    if (node.canRequestFocus && node.context != null) {
      node.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        FloxSlantedPill(
          focusNode: _backNode,
          autofocus: widget.autofocusBack,
          ensureVisible: false,
          icon: Icons.arrow_back_rounded,
          fontSize: 15,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          onTap: _triggerBack,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
              _triggerBack();
              return KeyEventResult.handled;
            }
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              if (widget.onMoveLeft != null) {
                widget.onMoveLeft!();
              }
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              _focusNode(_homeNode);
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                widget.onMoveDown != null) {
              widget.onMoveDown!();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
        ),
        const SizedBox(width: 8),
        FloxSlantedPill(
          focusNode: _homeNode,
          ensureVisible: false,
          icon: Icons.home_rounded,
          fontSize: 15,
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
          onTap: _triggerHome,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
              _triggerHome();
              return KeyEventResult.handled;
            }
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
              _focusNode(_backNode);
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
              if (widget.onMoveRight != null) {
                widget.onMoveRight!();
              } else {
                FocusScope.of(context)
                    .focusInDirection(TraversalDirection.right);
              }
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                widget.onMoveDown != null) {
              widget.onMoveDown!();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
        ),
      ],
    );
  }
}
