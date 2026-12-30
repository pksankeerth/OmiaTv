import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../tv_focus.dart';

/// Centralized Back/Left navigation guard for OmiaTV screens, dialogs, and
/// overlays.
///
/// Contract:
/// 1. Reacts strictly to [KeyDownEvent] (ignores [KeyUpEvent] and
///    [KeyRepeatEvent] so holding Back cannot trigger duplicate pops).
/// 2. Never allows [LogicalKeyboardKey.arrowLeft] to pop a route (child widgets
///    receive Left first for horizontal focus traversal; unhandled Left is
///    consumed so it cannot bubble out as Back).
/// 3. Uses an `_isPopping` guard plus `mounted` and `Navigator.canPop()` checks
///    so rapid Back presses cannot double-pop or crash.
/// 4. Priority order:
///    `onDismissOverlay` -> `onReturnToTopBar` -> single-level pop
///    (`onPop` callback if provided, otherwise `Navigator.of(context).maybePop`
///    when [canPop] is `true`, or `Navigator.of(context).pop` when [canPop] is
///    `false` to avoid `PopScope(canPop: false)` recursion).
class TvBackScope extends StatefulWidget {
  final Widget child;

  /// Whether the underlying route allows direct system pops.
  ///
  /// When `false` (default for full screens and custom-pop routes), system Back
  /// and hardware Back keys both flow through [_TvBackScopeState._handleBack].
  /// When `true` (e.g. standard dialogs), direct Back/barrier dismissal is
  /// allowed while [onDismissOverlay], [onReturnToTopBar], and [onBeforePop]
  /// still run once cleanly.
  final bool canPop;

  /// Optional step 1 callback: return `true` if an active overlay, modal,
  /// keyboard/text input, or expanded pane was dismissed.
  final bool Function()? onDismissOverlay;

  /// Optional step 2 callback: return `true` if focus was moved back to the
  /// top bar / header / menu anchor.
  final bool Function()? onReturnToTopBar;

  /// Optional non-blocking cleanup run once right before popping (or once when
  /// a `canPop: true` route finishes popping).
  final VoidCallback? onBeforePop;

  /// Optional custom single-level pop callback (e.g. embedded tab `onBack`).
  /// When omitted, defaults to single-level `Navigator.of(context)` pop.
  final VoidCallback? onPop;

  /// Optional result passed when popping via `Navigator.of(context)`.
  final Object? popResult;

  /// Optional debounce interval between consecutive Back `KeyDownEvent`s.
  final Duration backDebounce;

  /// Optional `Focus` child key interception is left untouched inside [child].
  /// Only unhandled Back and Left keys reach this guard.
  const TvBackScope({
    super.key,
    required this.child,
    this.canPop = false,
    this.onDismissOverlay,
    this.onReturnToTopBar,
    this.onBeforePop,
    this.onPop,
    this.popResult,
    this.backDebounce = Duration.zero,
  });

  @override
  State<TvBackScope> createState() => _TvBackScopeState();
}

class _TvBackScopeState extends State<TvBackScope> {
  bool _isPopping = false;
  bool _didRunBeforePop = false;
  DateTime? _lastBackAt;
  Timer? _resetPopGuardTimer;

  @override
  void dispose() {
    _resetPopGuardTimer?.cancel();
    _resetPopGuardTimer = null;
    super.dispose();
  }

  void _runBeforePopOnce() {
    if (_didRunBeforePop) return;
    _didRunBeforePop = true;
    widget.onBeforePop?.call();
  }

  void _schedulePopGuardReset() {
    _resetPopGuardTimer?.cancel();
    _resetPopGuardTimer = Timer(const Duration(milliseconds: 350), () {
      _resetPopGuardTimer = null;
      if (!mounted) return;
      final route = ModalRoute.of(context);
      if (route == null || route.isCurrent) {
        _isPopping = false;
        _didRunBeforePop = false;
      }
    });
  }

  void _handleBack() {
    if (!mounted || _isPopping) return;

    if (widget.backDebounce > Duration.zero) {
      final now = DateTime.now();
      if (_lastBackAt != null &&
          now.difference(_lastBackAt!) < widget.backDebounce) {
        return;
      }
      _lastBackAt = now;
    }

    if (widget.onDismissOverlay != null && widget.onDismissOverlay!()) {
      return;
    }
    if (widget.onReturnToTopBar != null && widget.onReturnToTopBar!()) {
      return;
    }
    if (!mounted) return;

    if (widget.onPop != null) {
      _isPopping = true;
      _runBeforePopOnce();
      widget.onPop!();
      _schedulePopGuardReset();
      return;
    }

    final nav = Navigator.of(context);
    if (!nav.canPop()) return;

    _isPopping = true;
    _runBeforePopOnce();
    if (widget.canPop) {
      nav.maybePop(widget.popResult).then((didPop) {
        if (!didPop && mounted) {
          _isPopping = false;
          _didRunBeforePop = false;
        }
      });
    } else {
      nav.pop(widget.popResult);
    }
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: widget.canPop,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          _runBeforePopOnce();
          return;
        }
        _handleBack();
      },
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (isTvBackKey(event.logicalKey)) {
            if (event is KeyDownEvent) {
              _handleBack();
            }
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: widget.child,
      ),
    );
  }
}
