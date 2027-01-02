import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../tv_focus.dart';

/// Built-in **OmiaTV Keyboard** modal overlay for Fire TV / D-pad and mouse/touch.
///
/// Opens when [FloxExtendedSettingsStore.useFloxKeyboard] is enabled and returns
/// the submitted string (or `null` if cancelled).
class OmiaTvKeyboardDialog extends StatefulWidget {
  final String initialValue;
  final String? label;
  final String? hint;
  final bool obscureText;
  final TextInputType? keyboardType;

  const OmiaTvKeyboardDialog({
    super.key,
    required this.initialValue,
    this.label,
    this.hint,
    this.obscureText = false,
    this.keyboardType,
  });

  static Future<String?> show(
    BuildContext context, {
    required String initialValue,
    String? label,
    String? hint,
    bool obscureText = false,
    TextInputType? keyboardType,
  }) {
    return showDialog<String>(
      context: context,
      useRootNavigator: true,
      barrierDismissible: true,
      barrierColor: Colors.black.withValues(alpha: 0.78),
      builder: (_) => OmiaTvKeyboardDialog(
        initialValue: initialValue,
        label: label,
        hint: hint,
        obscureText: obscureText,
        keyboardType: keyboardType,
      ),
    );
  }

  @override
  State<OmiaTvKeyboardDialog> createState() => _OmiaTvKeyboardDialogState();
}

class _OmiaTvKeyboardDialogState extends State<OmiaTvKeyboardDialog> {
  late String _text;
  bool _shift = false;
  bool _symbols = false;
  final FocusNode _firstKeyFocus = FocusNode(debugLabel: 'omiatv_kb_first_key');

  static const List<List<String>> _alphaRows = [
    ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
    ['q', 'w', 'e', 'r', 't', 'y', 'u', 'i', 'o', 'p'],
    ['a', 's', 'd', 'f', 'g', 'h', 'j', 'k', 'l', ':'],
    ['z', 'x', 'c', 'v', 'b', 'n', 'm', '.', '/', '-'],
  ];

  static const List<List<String>> _symbolRows = [
    ['1', '2', '3', '4', '5', '6', '7', '8', '9', '0'],
    ['://', '?', '&', '=', '_', '@', '+', '#', '%', '~'],
    ['.', ':', '/', '-', '(', ')', '[', ']', '{', '}'],
    ['!', '*', '\$', '^', ',', ';', '"', "'", '\\', '|'],
  ];

  @override
  void initState() {
    super.initState();
    _text = widget.initialValue;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) {
        _firstKeyFocus.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _firstKeyFocus.dispose();
    super.dispose();
  }

  void _append(String ch) {
    setState(() => _text += ch);
  }

  void _backspace() {
    if (_text.isEmpty) return;
    setState(() => _text = _text.substring(0, _text.length - 1));
  }

  void _clear() {
    if (_text.isEmpty) return;
    setState(() => _text = '');
  }

  void _submit() {
    Navigator.of(context, rootNavigator: true).pop(_text);
  }

  void _cancel() {
    Navigator.of(context, rootNavigator: true).pop(null);
  }

  KeyEventResult _handleDialogKey(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (isTvBackKey(key)) {
      _cancel();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.backspace) {
      _backspace();
      return KeyEventResult.handled;
    }
    // Physical keyboard typing passthrough while the overlay is open.
    final char = event.character;
    if (char != null &&
        char.length == 1 &&
        char.codeUnitAt(0) >= 32 &&
        char.codeUnitAt(0) != 127) {
      _append(char);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final rows = _symbols ? _symbolRows : _alphaRows;
    final displayText = widget.obscureText
        ? '•' * _text.length
        : _text;

    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 20),
      child: FocusScope(
        autofocus: true,
        onKeyEvent: _handleDialogKey,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 740),
            child: Container(
              padding: const EdgeInsets.all(20),
              decoration: BoxDecoration(
                color: const Color(0xFF0A1422),
                borderRadius: BorderRadius.circular(18),
                border: Border.all(
                  color: kFloxTvAccent.withValues(alpha: 0.45),
                  width: 1.5,
                ),
                boxShadow: [
                  BoxShadow(
                    color: Colors.black.withValues(alpha: 0.7),
                    blurRadius: 32,
                    spreadRadius: 4,
                  ),
                ],
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      const Icon(
                        Icons.keyboard_alt_rounded,
                        color: kFloxTvAccent,
                        size: 20,
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: Text(
                          widget.label ?? 'OmiaTV Keyboard',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Text(
                        'OK to type • Back to close',
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.55),
                          fontSize: 11.5,
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 12),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: const Color(0xFF050B14),
                      borderRadius: BorderRadius.circular(10),
                      border: Border.all(
                        color: kFloxTvAccent.withValues(alpha: 0.65),
                        width: 1.4,
                      ),
                    ),
                    child: Text(
                      displayText.isEmpty
                          ? (widget.hint ?? 'Type using D-pad or keyboard...')
                          : '$displayText|',
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: displayText.isEmpty
                            ? Colors.white.withValues(alpha: 0.35)
                            : Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w600,
                        letterSpacing: 0.3,
                      ),
                    ),
                  ),
                  const SizedBox(height: 14),
                  for (int r = 0; r < rows.length; r++) ...[
                    Row(
                      children: [
                        for (int c = 0; c < rows[r].length; c++) ...[
                          if (c > 0) const SizedBox(width: 6),
                          Expanded(
                            child: _KeyboardKeyButton(
                              focusNode:
                                  (r == 0 && c == 0) ? _firstKeyFocus : null,
                              label: (!_symbols && _shift)
                                  ? rows[r][c].toUpperCase()
                                  : rows[r][c],
                              onTap: () {
                                final ch = (!_symbols && _shift)
                                    ? rows[r][c].toUpperCase()
                                    : rows[r][c];
                                _append(ch);
                              },
                            ),
                          ),
                        ],
                      ],
                    ),
                    const SizedBox(height: 6),
                  ],
                  const SizedBox(height: 4),
                  Row(
                    children: [
                      Expanded(
                        flex: 2,
                        child: _KeyboardKeyButton(
                          label: _shift ? 'SHIFT ON' : 'SHIFT',
                          isActive: _shift,
                          onTap: () => setState(() => _shift = !_shift),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: _KeyboardKeyButton(
                          label: _symbols ? 'ABC' : '#+=',
                          isActive: _symbols,
                          onTap: () => setState(() => _symbols = !_symbols),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 3,
                        child: _KeyboardKeyButton(
                          label: 'SPACE',
                          onTap: () => _append(' '),
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: _KeyboardKeyButton(
                          label: '⌫',
                          onTap: _backspace,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: _KeyboardKeyButton(
                          label: 'CLEAR',
                          onTap: _clear,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: _KeyboardKeyButton(
                          label: 'CANCEL',
                          onTap: _cancel,
                        ),
                      ),
                      const SizedBox(width: 6),
                      Expanded(
                        flex: 2,
                        child: _KeyboardKeyButton(
                          label: 'DONE',
                          isPrimary: true,
                          onTap: _submit,
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _KeyboardKeyButton extends StatefulWidget {
  final FocusNode? focusNode;
  final String label;
  final VoidCallback onTap;
  final bool isPrimary;
  final bool isActive;

  const _KeyboardKeyButton({
    this.focusNode,
    required this.label,
    required this.onTap,
    this.isPrimary = false,
    this.isActive = false,
  });

  @override
  State<_KeyboardKeyButton> createState() => _KeyboardKeyButtonState();
}

class _KeyboardKeyButtonState extends State<_KeyboardKeyButton> {
  bool _focused = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final highlighted = _focused || _hovered;
    final bgColor = _focused
        ? kFloxTvFocusFill
        : widget.isPrimary
            ? kFloxTvAccent.withValues(alpha: 0.22)
            : widget.isActive
                ? kFloxTvAccent.withValues(alpha: 0.16)
                : highlighted
                    ? Colors.white.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.08);
    final fgColor = _focused ? kFloxTvInvertedText : Colors.white;

    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: (f) {
        if (mounted && _focused != f) setState(() => _focused = f);
      },
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: MouseRegion(
        onEnter: (_) => setState(() => _hovered = true),
        onExit: (_) => setState(() => _hovered = false),
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            height: 40,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: bgColor,
              borderRadius: BorderRadius.circular(8),
              border: Border.all(
                color: _focused
                    ? kFloxTvFocusFill
                    : widget.isPrimary
                        ? kFloxTvAccent.withValues(alpha: 0.7)
                        : Colors.white.withValues(alpha: 0.12),
                width: _focused ? 2.0 : 1.0,
              ),
              boxShadow: _focused ? [kFloxTvFocusGlow] : null,
            ),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                color: fgColor,
                fontSize: widget.label.length > 3 ? 11.5 : 14,
                fontWeight: _focused || widget.isPrimary
                    ? FontWeight.w700
                    : FontWeight.w600,
              ),
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
            ),
          ),
        ),
      ),
    );
  }
}
