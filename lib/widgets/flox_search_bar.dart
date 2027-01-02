import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../flox_typography.dart';
import '../tv_focus.dart';

/// Standardized on-demand search pill across FLOX TV screens.
///
/// D-pad focus highlights the pill border without opening the soft keyboard.
/// Pressing OK/Enter or tapping enters typing mode and opens the keyboard;
/// pressing Back or Done exits typing mode and returns focus to the pill.
class FloxSearchBar extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode? focusNode;
  final String hintText;
  final ValueChanged<String>? onChanged;
  final ValueChanged<String>? onSubmitted;
  final VoidCallback? onClear;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final double height;
  final double? width;
  final bool showLoading;
  final Color accentColor;
  final Color? fillColor;
  final bool autofocus;

  const FloxSearchBar({
    super.key,
    required this.controller,
    this.focusNode,
    this.hintText = 'Search...',
    this.onChanged,
    this.onSubmitted,
    this.onClear,
    this.onMoveDown,
    this.onMoveUp,
    this.onMoveLeft,
    this.onMoveRight,
    this.height = 40,
    this.width,
    this.showLoading = false,
    this.accentColor = kFloxTvAccent,
    this.fillColor,
    this.autofocus = false,
  });

  @override
  State<FloxSearchBar> createState() => _FloxSearchBarState();
}

class _FloxSearchBarState extends State<FloxSearchBar> {
  FocusNode? _internalPillNode;
  final FocusNode _textFocusNode = FocusNode(
    debugLabel: 'flox_search_input',
    canRequestFocus: false,
    skipTraversal: true,
  );
  bool _pillFocused = false;
  bool _isEditing = false;

  FocusNode get _pillNode =>
      widget.focusNode ?? (_internalPillNode ??= FocusNode(debugLabel: 'flox_search_pill'));

  @override
  void initState() {
    super.initState();
    _textFocusNode.addListener(_onTextFocusChanged);
  }

  @override
  void dispose() {
    FloxTvBackCoordinator.unregister(_handleBackWhileEditing);
    _textFocusNode.removeListener(_onTextFocusChanged);
    _textFocusNode.dispose();
    _internalPillNode?.dispose();
    super.dispose();
  }

  void _onTextFocusChanged() {
    if (!_textFocusNode.hasFocus && _isEditing && mounted) {
      _exitEditing(restorePillFocus: false);
    }
  }

  bool _handleBackWhileEditing() {
    if (!_isEditing) return false;
    _exitEditing(restorePillFocus: true);
    return true;
  }

  void _enterEditing() {
    if (_isEditing) return;
    _textFocusNode.canRequestFocus = true;
    _textFocusNode.skipTraversal = false;
    setState(() => _isEditing = true);
    FloxTvBackCoordinator.register(_handleBackWhileEditing);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (safeRequestFocus(_textFocusNode, isMounted: () => mounted)) {
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      }
    });
  }

  void _exitEditing({
    required bool restorePillFocus,
    VoidCallback? afterExit,
  }) {
    FloxTvBackCoordinator.unregister(_handleBackWhileEditing);
    _textFocusNode.canRequestFocus = false;
    _textFocusNode.skipTraversal = true;
    if (_isEditing && mounted) {
      setState(() => _isEditing = false);
    } else {
      _isEditing = false;
    }
    _textFocusNode.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (afterExit != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) afterExit();
      });
    } else if (restorePillFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        safeRequestFocus(_pillNode, isMounted: () => mounted);
      });
    }
  }

  void _clearText() {
    widget.controller.clear();
    widget.onChanged?.call('');
    widget.onClear?.call();
    if (_isEditing) {
      _exitEditing(restorePillFocus: true);
    } else {
      safeRequestFocus(_pillNode, isMounted: () => mounted);
    }
  }

  @override
  Widget build(BuildContext context) {
    final fill = widget.fillColor ?? const Color(0xFF131824);
    final borderColor = _isEditing
        ? widget.accentColor
        : (_pillFocused ? widget.accentColor : Colors.white.withValues(alpha: 0.16));

    final pill = Focus(
      focusNode: _pillNode,
      autofocus: widget.autofocus,
      onFocusChange: (hasFocus) {
        if (mounted && _pillFocused != hasFocus) {
          setState(() => _pillFocused = hasFocus);
        }
      },
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        final key = event.logicalKey;
        if (_isEditing) {
          if (event is KeyDownEvent && isTvBackKey(key)) {
            if (key == LogicalKeyboardKey.escape &&
                widget.controller.text.isNotEmpty) {
              _clearText();
            }
            _exitEditing(restorePillFocus: true);
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowDown &&
              widget.onMoveDown != null) {
            _exitEditing(
              restorePillFocus: false,
              afterExit: widget.onMoveDown,
            );
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowUp && widget.onMoveUp != null) {
            _exitEditing(
              restorePillFocus: false,
              afterExit: widget.onMoveUp,
            );
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }
        if (event is KeyDownEvent &&
            key == LogicalKeyboardKey.escape &&
            widget.controller.text.isNotEmpty) {
          _clearText();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent && isTvSelectKey(key)) {
          _enterEditing();
          return KeyEventResult.handled;
        }
        final onMoveDown = widget.onMoveDown;
        if (key == LogicalKeyboardKey.arrowDown && onMoveDown != null) {
          onMoveDown();
          return KeyEventResult.handled;
        }
        final onMoveUp = widget.onMoveUp;
        if (key == LogicalKeyboardKey.arrowUp && onMoveUp != null) {
          onMoveUp();
          return KeyEventResult.handled;
        }
        final onMoveLeft = widget.onMoveLeft;
        if (key == LogicalKeyboardKey.arrowLeft && onMoveLeft != null) {
          onMoveLeft();
          return KeyEventResult.handled;
        }
        final onMoveRight = widget.onMoveRight;
        if (key == LogicalKeyboardKey.arrowRight && onMoveRight != null) {
          onMoveRight();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _enterEditing,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 80),
          height: widget.height,
          padding: const EdgeInsets.symmetric(horizontal: 12),
          decoration: BoxDecoration(
            color: _pillFocused && !_isEditing ? kFloxTvFocusFill : fill,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _pillFocused && !_isEditing
                  ? Colors.transparent
                  : borderColor,
              width: _isEditing ? 1.8 : 1.0,
            ),
          ),
          child: Row(
            children: [
              Icon(
                Icons.search_rounded,
                size: 18,
                color: _pillFocused && !_isEditing
                    ? kFloxTvInvertedText
                    : (_isEditing ? widget.accentColor : Colors.white54),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: ExcludeFocus(
                  excluding: !_isEditing,
                  child: IgnorePointer(
                    ignoring: !_isEditing,
                    child: TextField(
                      controller: widget.controller,
                      focusNode: _textFocusNode,
                      autofocus: false,
                      readOnly: !_isEditing,
                      showCursor: _isEditing,
                      enableInteractiveSelection: _isEditing,
                      textInputAction: TextInputAction.search,
                      style: TextStyle(
                        color: _pillFocused && !_isEditing
                            ? kFloxTvInvertedText
                            : Colors.white,
                        fontSize: FloxTypography.bodyTitleSize,
                        fontWeight: _pillFocused && !_isEditing
                            ? FontWeight.w700
                            : FontWeight.w600,
                      ),
                      decoration: InputDecoration(
                        hintText: widget.hintText,
                        hintStyle: TextStyle(
                          color: _pillFocused && !_isEditing
                              ? kFloxTvInvertedText.withValues(alpha: 0.78)
                              : Colors.white.withValues(alpha: 0.42),
                          fontSize: FloxTypography.bodyTitleSize,
                          fontWeight: _pillFocused && !_isEditing
                              ? FontWeight.w700
                              : FontWeight.w500,
                        ),
                        border: InputBorder.none,
                        isDense: true,
                        contentPadding: EdgeInsets.zero,
                      ),
                      onChanged: widget.onChanged,
                      onSubmitted: (val) {
                        widget.onSubmitted?.call(val);
                        _exitEditing(restorePillFocus: true);
                      },
                    ),
                  ),
                ),
              ),
              if (widget.showLoading) ...[
                const SizedBox(width: 6),
                SizedBox(
                  width: 14,
                  height: 14,
                  child: CircularProgressIndicator(
                    strokeWidth: 2,
                    color: widget.accentColor,
                  ),
                ),
              ],
              ValueListenableBuilder<TextEditingValue>(
                valueListenable: widget.controller,
                builder: (_, value, _) {
                  if (value.text.isEmpty) return const SizedBox.shrink();
                  return Padding(
                    padding: const EdgeInsets.only(left: 6),
                    child: GestureDetector(
                      onTap: _clearText,
                      child: Container(
                        width: 22,
                        height: 22,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.12),
                          shape: BoxShape.circle,
                        ),
                        child: const Icon(
                          Icons.close_rounded,
                          size: 14,
                          color: Colors.white70,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ],
          ),
        ),
      ),
    );

    if (widget.width != null) {
      return SizedBox(width: widget.width, child: pill);
    }
    return pill;
  }
}
