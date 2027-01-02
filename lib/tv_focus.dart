import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'flox_typography.dart';
import 'widgets/flox_filter_box_dialog.dart';
import 'widgets/liquid_glass_focus_overlay.dart';

const Color kFloxTvAccent = Color(0xFF00D4FF);
const Color kFloxTvAccentLight = Color(0xFF38E8FF);
const Color kFloxTvFocusFill = Color(0xFF00D4FF);
const Color kFloxTvInvertedText = Color(0xFF06121E);
const Color kFloxTvGapColor = Color(0xFF050B14);
const Color kFloxTvBg = Color(0xFF090B10);
const LinearGradient kTvFocusGradient = LinearGradient(
  colors: [kFloxTvAccent, kFloxTvAccentLight],
  begin: Alignment.topLeft,
  end: Alignment.bottomRight,
);
const BoxShadow kFloxTvFocusGlow = BoxShadow(
  color: Color(0x8C00D4FF),
  blurRadius: 14,
  spreadRadius: 1,
);
const List<BoxShadow> kFloxTvDoubleRingShadows = [];

/// Reusable high-contrast `#00D4FF` TV focus wrapper (2.5px border, glow,
/// subtle cyan tint, and 1.03x scale lift).
class TvFocusHighlight extends StatelessWidget {
  final Widget? child;
  final Widget Function(BuildContext context, bool focused)? builder;
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final ValueChanged<bool>? onFocusChange;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool ensureVisible;
  final double scaleOnFocus;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;

  const TvFocusHighlight({
    super.key,
    this.child,
    this.builder,
    this.onTap,
    this.onLongPress,
    this.onKeyEvent,
    this.onFocusChange,
    this.focusNode,
    this.autofocus = false,
    this.ensureVisible = true,
    this.scaleOnFocus = 1.03,
    this.borderRadius,
    this.padding,
  });

  @override
  Widget build(BuildContext context) {
    final customKeyHandler = onKeyEvent;
    return FloxTvFocusable(
      onTap: onTap,
      onLongPress: onLongPress,
      onKeyEvent: customKeyHandler == null
          ? null
          : (node, event) {
              // Never allow Back KeyUp/KeyRepeat to re-trigger pop handlers.
              if (isTvBackKey(event.logicalKey) && event is! KeyDownEvent) {
                return KeyEventResult.handled;
              }
              return customKeyHandler(node, event);
            },
      onFocusChange: onFocusChange,
      focusNode: focusNode,
      autofocus: autofocus,
      ensureVisible: ensureVisible,
      scaleOnFocus: scaleOnFocus,
      borderRadius: borderRadius,
      padding: padding,
      builder: builder,
      child: child,
    );
  }
}

bool isTvSelectKey(LogicalKeyboardKey key) {
  return key == LogicalKeyboardKey.select ||
      key == LogicalKeyboardKey.enter ||
      key == LogicalKeyboardKey.numpadEnter ||
      key == LogicalKeyboardKey.gameButtonA;
}

bool isTvBackKey(LogicalKeyboardKey key) {
  return key == LogicalKeyboardKey.goBack ||
      key == LogicalKeyboardKey.escape ||
      key == LogicalKeyboardKey.browserBack;
}

bool isTvMenuKey(LogicalKeyboardKey key) {
  return key == LogicalKeyboardKey.contextMenu ||
      key == LogicalKeyboardKey.tvContentsMenu ||
      key == LogicalKeyboardKey.mediaTopMenu ||
      key == LogicalKeyboardKey.gameButtonStart;
}

bool safeRequestFocus(FocusNode? node, {bool Function()? isMounted}) {
  if (node == null) return false;
  if (isMounted != null && !isMounted()) return false;
  try {
    final ctx = node.context;
    if (ctx == null || !ctx.mounted || !node.canRequestFocus) return false;
    node.requestFocus();
    return true;
  } catch (_) {
    return false;
  }
}

void safeEnsureVisible(
  BuildContext? ctx, {
  double alignment = 0.2,
  Duration duration = Duration.zero,
  Curve curve = Curves.easeOut,
}) {
  if (ctx == null) return;
  try {
    if (!ctx.mounted) return;
    Scrollable.ensureVisible(
      ctx,
      alignment: alignment,
      duration: duration,
      curve: curve,
    );
  } catch (_) {}
}

void restoreFloxFocusNode(FocusNode? node) {
  if (node == null) return;
  WidgetsBinding.instance.addPostFrameCallback((_) {
    safeRequestFocus(node);
  });
}

Future<T?> showFloxDialogWithFocusRestore<T>({
  required BuildContext context,
  required WidgetBuilder builder,
  bool barrierDismissible = true,
  FocusNode? returnFocusNode,
}) async {
  final previousFocus = returnFocusNode ?? FocusManager.instance.primaryFocus;
  try {
    return await showDialog<T>(
      context: context,
      barrierDismissible: barrierDismissible,
      builder: (dialogContext) => _FloxModalFocusTrap(
        child: builder(dialogContext),
      ),
    );
  } finally {
    restoreFloxFocusNode(previousFocus);
  }
}

class _FloxModalFocusTrap extends StatefulWidget {
  final Widget child;
  const _FloxModalFocusTrap({required this.child});

  @override
  State<_FloxModalFocusTrap> createState() => _FloxModalFocusTrapState();
}

class _FloxModalFocusTrapState extends State<_FloxModalFocusTrap> {
  final FocusScopeNode _scopeNode = FocusScopeNode(
    debugLabel: 'flox_modal_focus_trap',
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  bool _isPopping = false;

  @override
  void dispose() {
    _scopeNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return FocusScope(
      node: _scopeNode,
      autofocus: true,
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (isTvBackKey(event.logicalKey)) {
              if (event is! KeyDownEvent || _isPopping) {
                return KeyEventResult.handled;
              }
              if (FloxTvBackCoordinator.tryDismissActiveTextInput(context)) {
                return KeyEventResult.handled;
              }
              final nav = Navigator.of(context);
              if (mounted && nav.canPop()) {
                _isPopping = true;
                nav.pop();
              }
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: widget.child,
        ),
      ),
    );
  }
}

class FloxTvBackCoordinator {
  static final List<bool Function()> _handlers = [];

  static bool get hasHandlers => _handlers.isNotEmpty;

  static void register(bool Function() handler) {
    _handlers.remove(handler);
    _handlers.add(handler);
  }

  static void unregister(bool Function() handler) {
    _handlers.remove(handler);
  }

  static bool dispatchTopHandler() {
    for (int i = _handlers.length - 1; i >= 0; i--) {
      try {
        if (_handlers[i]()) return true;
      } catch (_) {}
    }
    return false;
  }

  /// Dismisses active software keyboard / focused EditableText before popping.
  static bool tryDismissActiveTextInput(BuildContext context) {
    final kbOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
    final focusedWidget = FocusManager.instance.primaryFocus?.context?.widget;
    final isEditableFocused = focusedWidget is EditableText;
    if (kbOpen || isEditableFocused) {
      FocusManager.instance.primaryFocus?.unfocus();
      SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
      return true;
    }
    return false;
  }
}

class FloxTvFocusable extends StatefulWidget {
  final VoidCallback? onTap;
  final VoidCallback? onLongPress;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final ValueChanged<bool>? onFocusChange;
  final FocusNode? focusNode;
  final bool autofocus;
  final bool ensureVisible;
  final double scaleOnFocus;
  final BorderRadius? borderRadius;
  final EdgeInsetsGeometry? padding;
  final Color? focusBorderColor;
  final Color? idleBorderColor;
  final Color? focusFillColor;
  final Color? idleFillColor;
  final Widget Function(BuildContext context, bool focused)? builder;
  final Widget? child;

  const FloxTvFocusable({
    super.key,
    this.onTap,
    this.onLongPress,
    this.onKeyEvent,
    this.onFocusChange,
    this.focusNode,
    this.autofocus = false,
    this.ensureVisible = true,
    this.scaleOnFocus = 1.03,
    this.borderRadius,
    this.padding,
    this.focusBorderColor,
    this.idleBorderColor,
    this.focusFillColor,
    this.idleFillColor,
    this.builder,
    this.child,
  });

  @override
  State<FloxTvFocusable> createState() => _FloxTvFocusableState();
}

class _FloxTvFocusableState extends State<FloxTvFocusable> {
  FocusNode? _internalFocusNode;
  final ValueNotifier<bool> _focusedNotifier = ValueNotifier<bool>(false);
  DateTime? _lastRepeatKeyAt;

  FocusNode get _effectiveFocusNode =>
      widget.focusNode ?? (_internalFocusNode ??= FocusNode());

  @override
  void dispose() {
    _internalFocusNode?.dispose();
    _focusedNotifier.dispose();
    super.dispose();
  }

  void _handleFocusChange(bool focused) {
    if (!mounted) return;
    if (_focusedNotifier.value != focused) {
      _focusedNotifier.value = focused;
    }
    widget.onFocusChange?.call(focused);
    if (focused && widget.ensureVisible) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !context.mounted || !_focusedNotifier.value) return;
        if (!_effectiveFocusNode.hasFocus) return;
        safeEnsureVisible(
          context,
          alignment: 0.2,
          duration: Duration.zero,
        );
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final radius = widget.borderRadius ?? BorderRadius.circular(12);
    final focusBorder = widget.focusBorderColor ?? kFloxTvAccent;
    final idleBorder =
        widget.idleBorderColor ?? Colors.white.withValues(alpha: 0.12);
    final focusFill = widget.focusFillColor ?? kFloxTvFocusFill;
    final idleFill = widget.idleFillColor ?? Colors.transparent;

    final invertText = widget.focusFillColor == null ||
        widget.focusFillColor == kFloxTvFocusFill;

    Widget wrapInverted(bool focused, Widget child) {
      if (!focused || !invertText) return child;
      return IconTheme.merge(
        data: const IconThemeData(color: kFloxTvInvertedText),
        child: DefaultTextStyle.merge(
          style: const TextStyle(
            color: kFloxTvInvertedText,
            fontWeight: FontWeight.w700,
          ),
          child: child,
        ),
      );
    }

    final staticChild = widget.builder == null
        ? (widget.child ?? const SizedBox.shrink())
        : null;

    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) {
          if (mounted && !_focusedNotifier.value) {
            _focusedNotifier.value = true;
          }
        },
        onExit: (_) {
          if (!mounted) return;
          final hasFocus = _effectiveFocusNode.hasFocus;
          if (_focusedNotifier.value != hasFocus) {
            _focusedNotifier.value = hasFocus;
          }
        },
        child: Focus(
          focusNode: _effectiveFocusNode,
          autofocus: widget.autofocus,
          onFocusChange: _handleFocusChange,
          onKeyEvent: (node, event) {
            if (event is KeyRepeatEvent) {
              final now = DateTime.now();
              if (_lastRepeatKeyAt != null &&
                  now.difference(_lastRepeatKeyAt!) <
                      const Duration(milliseconds: 50)) {
                return KeyEventResult.handled;
              }
              _lastRepeatKeyAt = now;
            }
            if (widget.onKeyEvent != null) {
              final custom = widget.onKeyEvent!(node, event);
              if (custom != KeyEventResult.ignored) return custom;
            }
            if (event is KeyDownEvent &&
                widget.onTap != null &&
                isTvSelectKey(event.logicalKey)) {
              widget.onTap!();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            onLongPress: widget.onLongPress,
            child: ValueListenableBuilder<bool>(
              valueListenable: _focusedNotifier,
              child: staticChild,
              builder: (context, focused, child) {
                Widget buildContent(bool showNativeFallback) {
                  Widget content;
                  if (widget.builder != null) {
                    content = wrapInverted(
                      focused,
                      widget.builder!(context, focused),
                    );
                    if (showNativeFallback) {
                      content = DecoratedBox(
                        position: DecorationPosition.foreground,
                        decoration: BoxDecoration(
                          borderRadius: radius,
                          border: Border.all(
                            color: focusBorder,
                            width: 2.0,
                          ),
                        ),
                        child: content,
                      );
                    }
                  } else {
                    content = AnimatedContainer(
                      duration: const Duration(milliseconds: 50),
                      curve: Curves.easeOut,
                      padding: widget.padding,
                      decoration: BoxDecoration(
                        gradient:
                            focused && invertText ? kTvFocusGradient : null,
                        color: focused ? focusFill : idleFill,
                        borderRadius: radius,
                        border: Border.all(
                          color: focused ? Colors.transparent : idleBorder,
                          width: 1.0,
                        ),
                        boxShadow: showNativeFallback
                            ? [
                                BoxShadow(
                                  color: focusBorder.withValues(alpha: 0.55),
                                  blurRadius: 14,
                                  spreadRadius: 1,
                                ),
                              ]
                            : null,
                      ),
                      foregroundDecoration: showNativeFallback
                          ? BoxDecoration(
                              borderRadius: radius,
                              border: Border.all(
                                color: focusBorder,
                                width: 2.0,
                              ),
                            )
                          : null,
                      child: wrapInverted(
                        focused,
                        child ?? const SizedBox.shrink(),
                      ),
                    );
                  }
                  if (widget.scaleOnFocus != 1.0) {
                    content = AnimatedScale(
                      scale: focused ? widget.scaleOnFocus : 1.0,
                      duration: const Duration(milliseconds: 50),
                      curve: Curves.easeOutCubic,
                      child: content,
                    );
                  }
                  return content;
                }

                if (!focused) return buildContent(false);
                return ValueListenableBuilder<FocusNode?>(
                  valueListenable:
                      LiquidGlassFocusOverlay.activeFocusNodeNotifier,
                  builder: (_, coveredNode, _) =>
                      buildContent(coveredNode != _effectiveFocusNode),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}

class FloxTvOption<T> {
  final T value;
  final String label;
  final String? subtitle;
  final Color? labelColor;
  final IconData? trailingIcon;
  final Color? trailingColor;

  const FloxTvOption({
    required this.value,
    required this.label,
    this.subtitle,
    this.labelColor,
    this.trailingIcon,
    this.trailingColor,
  });
}

Future<T?> showFloxTvPickerModal<T>({
  required BuildContext context,
  required String title,
  required List<FloxTvOption<T>> options,
  required T currentValue,
  FocusNode? returnFocusNode,
}) {
  return showFloxFilterBoxDialog<T>(
    context: context,
    title: title,
    currentValue: currentValue,
    returnFocusNode: returnFocusNode,
    options: [
      for (final opt in options)
        FloxFilterBoxOption<T>(
          value: opt.value,
          label: opt.label,
          subtitle: opt.subtitle,
          labelColor: opt.labelColor,
          trailingIcon: opt.trailingIcon,
          trailingColor: opt.trailingColor,
        ),
    ],
  );
}

class FloxTvDialogTextField extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final FocusNode? nextFocusNode;
  final FocusNode? prevFocusNode;
  final TextInputAction? textInputAction;
  final String? labelText;
  final String? hintText;
  final IconData? prefixIcon;
  final bool obscureText;
  final bool autofocus;
  final int maxLines;
  final TextInputType? keyboardType;
  final TextStyle? style;
  final InputDecoration? decoration;
  final ValueChanged<String>? onSubmittedExtra;

  const FloxTvDialogTextField({
    super.key,
    required this.controller,
    required this.focusNode,
    this.nextFocusNode,
    this.prevFocusNode,
    this.textInputAction,
    this.labelText,
    this.hintText,
    this.prefixIcon,
    this.obscureText = false,
    this.autofocus = false,
    this.maxLines = 1,
    this.keyboardType,
    this.style,
    this.decoration,
    this.onSubmittedExtra,
  });

  @override
  State<FloxTvDialogTextField> createState() => _FloxTvDialogTextFieldState();
}

class _FloxTvDialogTextFieldState extends State<FloxTvDialogTextField> {
  late final FocusNode _inputFocusNode;
  bool _navFocused = false;
  bool _inputFocused = false;

  @override
  void initState() {
    super.initState();
    _inputFocusNode = FocusNode(
      debugLabel: '${widget.focusNode.debugLabel ?? 'tv_field'}_input',
    );
  }

  @override
  void dispose() {
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _activateInput() {
    safeRequestFocus(_inputFocusNode, isMounted: () => mounted);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      safeRequestFocus(_inputFocusNode, isMounted: () => mounted);
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    });
  }

  void _exitInputToNav() {
    _inputFocusNode.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      safeRequestFocus(widget.focusNode, isMounted: () => mounted);
    });
  }

  void _dismissAndMove(BuildContext context, FocusNode? target) {
    _inputFocusNode.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (target != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        safeRequestFocus(target);
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final isHighlighted = _navFocused || _inputFocused;

    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (focused) {
        if (mounted && _navFocused != focused) {
          setState(() => _navFocused = focused);
        }
        if (focused) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            safeEnsureVisible(
              context,
              alignment: 0.2,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
            );
          });
        }
      },
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;

        if (_inputFocusNode.hasPrimaryFocus) {
          if (isTvBackKey(key)) {
            _exitInputToNav();
            return KeyEventResult.handled;
          }
          if (widget.maxLines == 1 &&
              key == LogicalKeyboardKey.arrowDown &&
              widget.nextFocusNode != null) {
            _dismissAndMove(context, widget.nextFocusNode);
            return KeyEventResult.handled;
          }
          if (widget.maxLines == 1 &&
              key == LogicalKeyboardKey.arrowUp &&
              widget.prevFocusNode != null) {
            _dismissAndMove(context, widget.prevFocusNode);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }

        if (isTvSelectKey(key)) {
          _activateInput();
          return KeyEventResult.handled;
        }
        if (isTvBackKey(key)) {
          final kbOpen = MediaQuery.viewInsetsOf(context).bottom > 0;
          if (kbOpen) {
            _exitInputToNav();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }
        if (widget.maxLines == 1 &&
            key == LogicalKeyboardKey.arrowDown &&
            widget.nextFocusNode != null) {
          _dismissAndMove(context, widget.nextFocusNode);
          return KeyEventResult.handled;
        }
        if (widget.maxLines == 1 &&
            key == LogicalKeyboardKey.arrowUp &&
            widget.prevFocusNode != null) {
          _dismissAndMove(context, widget.prevFocusNode);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Focus(
        canRequestFocus: false,
        onFocusChange: (focused) {
          if (mounted && _inputFocused != focused) {
            setState(() => _inputFocused = focused);
          }
        },
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            boxShadow: isHighlighted ? [kFloxTvFocusGlow] : null,
          ),
          child: TextField(
            controller: widget.controller,
            focusNode: _inputFocusNode,
            readOnly: false,
            enableInteractiveSelection: true,
            obscureText: widget.obscureText,
            maxLines: widget.maxLines,
            keyboardType: widget.keyboardType,
            cursorColor: kFloxTvAccent,
            textInputAction: widget.textInputAction ??
                (widget.nextFocusNode != null
                    ? TextInputAction.next
                    : TextInputAction.done),
            onTap: _activateInput,
            onEditingComplete: () {},
            onSubmitted: (val) {
              _dismissAndMove(context, widget.nextFocusNode ?? widget.focusNode);
              widget.onSubmittedExtra?.call(val);
            },
            style: widget.style ??
                const TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.bodyTitleSize,
                ),
            decoration: widget.decoration ??
                InputDecoration(
                  labelText: widget.labelText,
                  hintText: widget.hintText,
                  prefixIcon: widget.prefixIcon != null
                      ? Icon(widget.prefixIcon, size: 16, color: Colors.white54)
                      : null,
                  labelStyle: TextStyle(
                    color: isHighlighted
                        ? kFloxTvAccent
                        : Colors.white.withValues(alpha: 0.65),
                    fontSize: FloxTypography.bodyTitleSize,
                    fontWeight:
                        isHighlighted ? FontWeight.w700 : FontWeight.normal,
                  ),
                  floatingLabelStyle: const TextStyle(
                    color: kFloxTvAccent,
                    fontSize: FloxTypography.bodyTitleSize,
                    fontWeight: FontWeight.w700,
                  ),
                  hintStyle: TextStyle(
                    color: Colors.white.withValues(alpha: 0.35),
                    fontSize: FloxTypography.bodyTitleSize,
                  ),
                  filled: true,
                  fillColor: kFloxTvBg,
                  enabledBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide: BorderSide(
                      color: isHighlighted ? kFloxTvAccent : Colors.white12,
                      width: isHighlighted ? 2.5 : 1.0,
                    ),
                  ),
                  focusedBorder: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(10),
                    borderSide:
                        const BorderSide(color: kFloxTvAccent, width: 2.5),
                  ),
                ),
          ),
        ),
      ),
    );
  }
}
