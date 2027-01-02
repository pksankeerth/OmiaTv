import 'package:flutter/material.dart';
import 'liquid_glass_focus_overlay.dart';

/// Backwards-compatible wrapper forwarding to [LiquidGlassFocusOverlay].
class FloxLiquidGlassFocusOverlay extends StatelessWidget {
  const FloxLiquidGlassFocusOverlay({super.key});

  @override
  Widget build(BuildContext context) => const LiquidGlassFocusOverlay();
}
