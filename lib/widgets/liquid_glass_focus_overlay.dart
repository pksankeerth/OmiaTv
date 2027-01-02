import 'package:flutter/material.dart';

/// Passthrough no-op retained for backwards compatibility.
/// Global floating focus overlays are disabled in favor of local focus borders.
class LiquidGlassFocusOverlay extends StatelessWidget {
  final Widget? child;

  const LiquidGlassFocusOverlay({super.key, this.child});

  static final ValueNotifier<int> resyncNotifier = ValueNotifier<int>(0);

  /// Always null so [FloxTvFocusable] renders its local cyan focus border.
  static final ValueNotifier<FocusNode?> activeFocusNodeNotifier =
      ValueNotifier<FocusNode?>(null);

  static bool isCovering(FocusNode? node) => false;

  static void resync({bool snap = false}) {}

  @override
  Widget build(BuildContext context) => child ?? const SizedBox.shrink();
}
