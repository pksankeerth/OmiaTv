import 'package:flutter/material.dart';
import 'search_screen.dart';

/// Unified Explore destination hosting the single lightweight Search + Filters
/// screen. The standalone Discover tab has been retired and merged into Search
/// so Fire TV never mounts duplicate poster grids or image caches.
class FloxExploreScreen extends StatelessWidget {
  final int initialTab;
  final String? initialDiscoverGenreId;
  final VoidCallback? onBackToHome;

  const FloxExploreScreen({
    super.key,
    this.initialTab = 0,
    this.initialDiscoverGenreId,
    this.onBackToHome,
  });

  @override
  Widget build(BuildContext context) {
    return FloxSearchScreen(
      key: ValueKey('explore_search_${initialDiscoverGenreId ?? 'default'}'),
      initialGenreId: initialDiscoverGenreId,
      embeddedInExplore: false,
    );
  }
}
