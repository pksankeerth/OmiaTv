import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../flox_typography.dart';
import '../settings_theme_store.dart';
import '../tv_focus.dart';
import 'omiatv_keyboard_dialog.dart';

/// Shared Fire TV / D-Pad Click-to-Edit text input widget.
///
/// Behaves like a standard focusable button during D-pad navigation:
/// - Inner [TextField] stays keyboard-locked (`readOnly: true`,
///   `canRequestFocus: false`, `skipTraversal: true`, `autofocus: false`).
/// - Fire OS soft keyboard opens **only** when the user explicitly presses
///   OK / Select / Enter or taps the field.
/// - Pressing Done / Enter / Back or single-line Up / Down hides the keyboard
///   (`unfocus()` + `TextInput.hide`) and returns focus to the outer container
///   (or the target directional node) so D-pad navigation never gets trapped.
class TvClickToEditField extends StatefulWidget {
  final TextEditingController? controller;
  final FocusNode? focusNode;
  final FocusNode? nextFocusNode;
  final FocusNode? prevFocusNode;
  final FocusNode? leftFocusNode;
  final FocusNode? rightFocusNode;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final TextInputAction? textInputAction;
  final TextInputType? keyboardType;
  final IconData? icon;
  final Widget? suffix;
  final String? label;
  final String? hint;
  final String? errorText;
  final bool obscureText;
  final int maxLines;
  final bool isDense;
  final TextStyle? style;
  final Color? fillColor;
  final double borderRadius;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final EdgeInsetsGeometry? contentPadding;

  const TvClickToEditField({
    super.key,
    this.controller,
    this.focusNode,
    this.nextFocusNode,
    this.prevFocusNode,
    this.leftFocusNode,
    this.rightFocusNode,
    this.onMoveDown,
    this.onMoveUp,
    this.onMoveLeft,
    this.onMoveRight,
    this.textInputAction,
    this.keyboardType,
    this.icon,
    this.suffix,
    this.label,
    this.hint,
    this.errorText,
    this.obscureText = false,
    this.maxLines = 1,
    this.isDense = false,
    this.style,
    this.fillColor,
    this.borderRadius = 10,
    this.onChanged,
    this.onSubmitted,
    this.contentPadding,
  });

  @override
  State<TvClickToEditField> createState() => _TvClickToEditFieldState();
}

class _TvClickToEditFieldState extends State<TvClickToEditField> {
  FocusNode? _ownedNavNode;
  TextEditingController? _ownedController;
  late final FocusNode _inputFocusNode;
  bool _isEditing = false;
  bool _navFocused = false;
  bool _inputFocused = false;

  FocusNode get _navFocusNode =>
      widget.focusNode ??
      (_ownedNavNode ??= FocusNode(debugLabel: 'tv_click_edit_nav'));

  TextEditingController get _controller =>
      widget.controller ?? (_ownedController ??= TextEditingController());

  @override
  void initState() {
    super.initState();
    _inputFocusNode = FocusNode(
      debugLabel: '${widget.focusNode?.debugLabel ?? 'tv_field'}_input',
      canRequestFocus: false,
      skipTraversal: true,
    );
    _inputFocusNode.addListener(_onInputFocusChanged);
  }

  @override
  void dispose() {
    FloxTvBackCoordinator.unregister(_handleBackWhileEditing);
    _inputFocusNode.removeListener(_onInputFocusChanged);
    _inputFocusNode.dispose();
    _ownedNavNode?.dispose();
    _ownedController?.dispose();
    super.dispose();
  }

  void _onInputFocusChanged() {
    final hasFocus = _inputFocusNode.hasFocus;
    if (hasFocus) {
      if (mounted && !_inputFocused) {
        setState(() => _inputFocused = true);
      }
      return;
    }
    final wasFocused = _inputFocused;
    if (mounted && _inputFocused) {
      setState(() => _inputFocused = false);
    }
    if (wasFocused && _isEditing) {
      _lockKeyboard();
    }
  }

  bool _handleBackWhileEditing() {
    if (!_isEditing) return false;
    _exitEditMode(moveTo: _navFocusNode);
    return true;
  }

  void _lockKeyboard() {
    FloxTvBackCoordinator.unregister(_handleBackWhileEditing);
    _isEditing = false;
    _inputFocusNode.canRequestFocus = false;
    _inputFocusNode.skipTraversal = true;
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (mounted) {
      setState(() {});
    }
  }

  Future<void> _openKeyboardOrEdit() async {
    if (FloxExtendedSettingsStore.useFloxKeyboard && !_isEditing) {
      final result = await OmiaTvKeyboardDialog.show(
        context,
        initialValue: _controller.text,
        label: widget.label,
        hint: widget.hint,
        obscureText: widget.obscureText,
        keyboardType: widget.keyboardType,
      );
      if (!mounted) return;
      if (result != null) {
        _controller.text = result;
        _controller.selection = TextSelection.collapsed(offset: result.length);
        widget.onChanged?.call(result);
        widget.onSubmitted?.call(result);
      }
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          safeRequestFocus(_navFocusNode, isMounted: () => mounted);
        }
      });
      return;
    }
    _enterEditMode();
  }

  void _enterEditMode() {
    if (_isEditing) {
      safeRequestFocus(_inputFocusNode, isMounted: () => mounted);
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      return;
    }
    _inputFocusNode.canRequestFocus = true;
    _inputFocusNode.skipTraversal = false;
    FloxTvBackCoordinator.register(_handleBackWhileEditing);
    setState(() => _isEditing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isEditing) return;
      safeRequestFocus(_inputFocusNode, isMounted: () => mounted);
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    });
  }

  void _exitEditMode({
    FocusNode? moveTo,
    VoidCallback? afterExit,
  }) {
    FloxTvBackCoordinator.unregister(_handleBackWhileEditing);
    final target = moveTo ?? _navFocusNode;
    _isEditing = false;
    _inputFocused = false;
    _inputFocusNode.canRequestFocus = false;
    _inputFocusNode.skipTraversal = true;
    if (_inputFocusNode.hasFocus) {
      _inputFocusNode.unfocus();
    }
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (mounted) {
      setState(() {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (afterExit != null) {
        afterExit();
      } else {
        safeRequestFocus(target, isMounted: () => mounted);
      }
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;

    if (_isEditing) {
      if (isTvBackKey(key)) {
        if (event is KeyDownEvent) {
          _exitEditMode(moveTo: _navFocusNode);
        }
        return KeyEventResult.handled;
      }
      if (widget.maxLines == 1 &&
          (event is KeyDownEvent || event is KeyRepeatEvent)) {
        if (key == LogicalKeyboardKey.arrowDown) {
          _exitEditMode(
            moveTo: widget.nextFocusNode ?? _navFocusNode,
            afterExit: widget.nextFocusNode == null ? widget.onMoveDown : null,
          );
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          _exitEditMode(
            moveTo: widget.prevFocusNode ?? _navFocusNode,
            afterExit: widget.prevFocusNode == null ? widget.onMoveUp : null,
          );
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }

    if (event is KeyDownEvent && isTvSelectKey(key)) {
      _openKeyboardOrEdit();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (key == LogicalKeyboardKey.arrowDown) {
        if (widget.nextFocusNode != null) {
          safeRequestFocus(widget.nextFocusNode, isMounted: () => mounted);
          return KeyEventResult.handled;
        }
        if (widget.onMoveDown != null) {
          widget.onMoveDown!();
          return KeyEventResult.handled;
        }
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        if (widget.prevFocusNode != null) {
          safeRequestFocus(widget.prevFocusNode, isMounted: () => mounted);
          return KeyEventResult.handled;
        }
        if (widget.onMoveUp != null) {
          widget.onMoveUp!();
          return KeyEventResult.handled;
        }
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        if (widget.leftFocusNode != null) {
          safeRequestFocus(widget.leftFocusNode, isMounted: () => mounted);
          return KeyEventResult.handled;
        }
        if (widget.onMoveLeft != null) {
          widget.onMoveLeft!();
          return KeyEventResult.handled;
        }
      }
      if (key == LogicalKeyboardKey.arrowRight) {
        if (widget.rightFocusNode != null) {
          safeRequestFocus(widget.rightFocusNode, isMounted: () => mounted);
          return KeyEventResult.handled;
        }
        if (widget.onMoveRight != null) {
          widget.onMoveRight!();
          return KeyEventResult.handled;
        }
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final isHighlighted = _navFocused || _inputFocused || _isEditing;

    return Actions(
      actions: <Type, Action<Intent>>{
        ActivateIntent: CallbackAction<ActivateIntent>(
          onInvoke: (_) {
            _openKeyboardOrEdit();
            return null;
          },
        ),
      },
      child: Focus(
        focusNode: _navFocusNode,
        autofocus: false,
        onFocusChange: (focused) {
          if (mounted && _navFocused != focused) {
            setState(() => _navFocused = focused);
          }
          if (focused) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted || !context.mounted) return;
              safeEnsureVisible(
                context,
                alignment: 0.2,
                duration: const Duration(milliseconds: 120),
                curve: Curves.easeOut,
              );
            });
          }
        },
        onKeyEvent: _handleKeyEvent,
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: _openKeyboardOrEdit,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(widget.borderRadius),
            boxShadow: isHighlighted ? [kFloxTvFocusGlow] : null,
          ),
          child: IgnorePointer(
            ignoring: !_isEditing,
            child: TextField(
              controller: _controller,
              focusNode: _inputFocusNode,
              autofocus: false,
              readOnly: !_isEditing,
              showCursor: _isEditing,
              enableInteractiveSelection: _isEditing,
              obscureText: widget.obscureText,
              maxLines: widget.maxLines,
              keyboardType: widget.keyboardType,
              cursorColor: kFloxTvAccent,
              textInputAction: widget.textInputAction ??
                  (widget.nextFocusNode != null
                      ? TextInputAction.next
                      : TextInputAction.done),
              onChanged: widget.onChanged,
              onEditingComplete: () {},
              onSubmitted: (val) {
                widget.onSubmitted?.call(val);
                _exitEditMode(moveTo: _navFocusNode);
              },
              style: widget.style ??
                  const TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.bodyTitleSize,
                  ),
              decoration: InputDecoration(
                isDense: widget.isDense,
                contentPadding: widget.contentPadding,
                labelText: widget.label,
                hintText: widget.hint,
                errorText: widget.errorText,
                prefixIcon: widget.icon != null
                    ? Icon(
                        widget.icon,
                        size: 16,
                        color: isHighlighted ? kFloxTvAccent : Colors.white54,
                      )
                    : null,
                suffixIcon: widget.suffix ??
                    GestureDetector(
                      behavior: HitTestBehavior.opaque,
                      onTap: _openKeyboardOrEdit,
                      child: Icon(
                        _isEditing
                            ? Icons.keyboard_hide_rounded
                            : Icons.keyboard_rounded,
                        size: 16,
                        color: isHighlighted ? kFloxTvAccent : Colors.white54,
                      ),
                    ),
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
                fillColor: widget.fillColor ?? kFloxTvBg,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(widget.borderRadius),
                  borderSide: BorderSide(
                    color: isHighlighted ? kFloxTvAccent : Colors.white12,
                    width: isHighlighted ? 2.5 : 1.0,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(widget.borderRadius),
                  borderSide: const BorderSide(
                    color: kFloxTvAccent,
                    width: 2.5,
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    ),
    );
  }
}
