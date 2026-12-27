import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'discover_screen.dart';
import 'flox_typography.dart';
import 'search_screen.dart';
import 'tv_focus.dart';

/// Unified Explore container combining Search (default tab 0) and Discover
/// (tab 1) inside an IndexedStack so state is preserved across tab switches.
class FloxExploreScreen extends StatefulWidget {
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
  State<FloxExploreScreen> createState() => _FloxExploreScreenState();
}

class _FloxExploreScreenState extends State<FloxExploreScreen> {
  late int _activeTab;
  final FocusNode _searchTabFocus = FocusNode(debugLabel: 'explore_tab_search');
  final FocusNode _discoverTabFocus =
      FocusNode(debugLabel: 'explore_tab_discover');
  final FocusNode _searchContentEntryNode =
      FocusNode(debugLabel: 'explore_search_entry');
  final FocusNode _discoverContentEntryNode =
      FocusNode(debugLabel: 'explore_discover_entry');

  @override
  void initState() {
    super.initState();
    _activeTab = widget.initialTab.clamp(0, 1);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final target = _activeTab == 1 ? _discoverTabFocus : _searchTabFocus;
      if (target.canRequestFocus && target.context != null) {
        target.requestFocus();
      }
    });
  }

  @override
  void didUpdateWidget(covariant FloxExploreScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialDiscoverGenreId != null &&
        widget.initialDiscoverGenreId != oldWidget.initialDiscoverGenreId) {
      setState(() => _activeTab = 1);
    }
  }

  @override
  void dispose() {
    _searchTabFocus.dispose();
    _discoverTabFocus.dispose();
    _searchContentEntryNode.dispose();
    _discoverContentEntryNode.dispose();
    super.dispose();
  }

  void _selectTab(int idx) {
    if (_activeTab == idx) return;
    setState(() => _activeTab = idx);
  }

  void _focusActiveTab() {
    final target = _activeTab == 1 ? _discoverTabFocus : _searchTabFocus;
    if (mounted && target.canRequestFocus && target.context != null) {
      target.requestFocus();
    }
  }

  void _enterActiveTabContent() {
    final target = _activeTab == 1
        ? _discoverContentEntryNode
        : _searchContentEntryNode;
    if (mounted && target.canRequestFocus && target.context != null) {
      target.requestFocus();
    }
  }

  @override
  Widget build(BuildContext context) {
    final topPad = MediaQuery.viewPaddingOf(context).top;
    return Scaffold(
      backgroundColor: const Color(0xFF090B10),
      body: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            RepaintBoundary(
              child: Container(
                padding: EdgeInsets.fromLTRB(136, topPad + 12, 28, 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF0C1220),
                  border: Border(
                    bottom: BorderSide(
                      color: Colors.white.withValues(alpha: 0.08),
                    ),
                  ),
                ),
                child: Row(
                  children: [
                    // Single Connected Segmented Pill Bar (Search | Discover)
                    Container(
                      width: 304,
                      padding: const EdgeInsets.all(4),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0B1628),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: const Color(0xFF1A2D4A),
                          width: 1.2,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: FocusTraversalOrder(
                              order: const NumericFocusOrder(0),
                              child: _SegmentedExploreTab(
                                focusNode: _searchTabFocus,
                                icon: Icons.search_rounded,
                                label: 'Search',
                                selected: _activeTab == 0,
                                onTap: () => _selectTab(0),
                                onKeyEvent: (_, event) {
                                  if (event is! KeyDownEvent) {
                                    return KeyEventResult.ignored;
                                  }
                                  if (event.logicalKey ==
                                      LogicalKeyboardKey.arrowRight) {
                                    _selectTab(1);
                                    safeRequestFocus(
                                      _discoverTabFocus,
                                      isMounted: () => mounted,
                                    );
                                    return KeyEventResult.handled;
                                  }
                                  if (event.logicalKey ==
                                      LogicalKeyboardKey.arrowDown) {
                                    _enterActiveTabContent();
                                    return KeyEventResult.handled;
                                  }
                                  return KeyEventResult.ignored;
                                },
                              ),
                            ),
                          ),
                          const SizedBox(width: 4),
                          Expanded(
                            child: FocusTraversalOrder(
                              order: const NumericFocusOrder(1),
                              child: _SegmentedExploreTab(
                                focusNode: _discoverTabFocus,
                                icon: Icons.explore_outlined,
                                label: 'Discover',
                                selected: _activeTab == 1,
                                onTap: () => _selectTab(1),
                                onKeyEvent: (_, event) {
                                  if (event is! KeyDownEvent) {
                                    return KeyEventResult.ignored;
                                  }
                                  if (event.logicalKey ==
                                      LogicalKeyboardKey.arrowLeft) {
                                    _selectTab(0);
                                    safeRequestFocus(
                                      _searchTabFocus,
                                      isMounted: () => mounted,
                                    );
                                    return KeyEventResult.handled;
                                  }
                                  if (event.logicalKey ==
                                      LogicalKeyboardKey.arrowDown) {
                                    _enterActiveTabContent();
                                    return KeyEventResult.handled;
                                  }
                                  return KeyEventResult.ignored;
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
            Expanded(
              child: FocusTraversalOrder(
                order: const NumericFocusOrder(2),
                child: IndexedStack(
                  index: _activeTab,
                  children: [
                    FloxSearchScreen(
                      embeddedInExplore: true,
                      externalEntryFocusNode: _searchContentEntryNode,
                      onMoveUpToExploreTab: _focusActiveTab,
                    ),
                    FloxDiscoverScreen(
                      key: ValueKey(
                        'discover_${widget.initialDiscoverGenreId ?? 'default'}',
                      ),
                      initialGenreId: widget.initialDiscoverGenreId,
                      onBackToHome: widget.onBackToHome,
                      embeddedInExplore: true,
                      externalEntryFocusNode: _discoverContentEntryNode,
                      onMoveUpToExploreTab: _focusActiveTab,
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _SegmentedExploreTab extends StatelessWidget {
  final FocusNode focusNode;
  final IconData icon;
  final String label;
  final bool selected;
  final VoidCallback onTap;
  final KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent;

  const _SegmentedExploreTab({
    required this.focusNode,
    required this.icon,
    required this.label,
    required this.selected,
    required this.onTap,
    this.onKeyEvent,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      focusNode: focusNode,
      scaleOnFocus: 1.0,
      borderRadius: BorderRadius.circular(999),
      onTap: onTap,
      onKeyEvent: onKeyEvent,
      builder: (_, focused) {
        final fg = focused
            ? kFloxTvInvertedText
            : selected
                ? kFloxTvAccent
                : const Color(0xFF94A3B8);
        return AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          height: 40,
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: focused
                ? kFloxTvFocusFill
                : selected
                    ? const Color(0x2200D4FF)
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(999),
            border: focused
                ? Border.all(color: kFloxTvAccent, width: 1.5)
                : selected
                    ? Border.all(
                        color: kFloxTvAccent.withValues(alpha: 0.45),
                        width: 1.0,
                      )
                    : null,
            boxShadow: focused ? kFloxTvDoubleRingShadows : null,
          ),
          child: IconTheme.merge(
            data: IconThemeData(color: fg, size: 17),
            child: DefaultTextStyle.merge(
              style: TextStyle(
                color: fg,
                fontSize: FloxTypography.bodyTitleSize,
                fontWeight: focused ? FontWeight.w700 : FontWeight.w800,
              ),
              child: Row(
                mainAxisAlignment: MainAxisAlignment.center,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(icon),
                  const SizedBox(width: 8),
                  Text(label),
                ],
              ),
            ),
          ),
        );
      },
    );
  }
}
