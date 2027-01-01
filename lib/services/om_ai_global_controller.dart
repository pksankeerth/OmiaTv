import 'dart:async';
import 'package:flutter/material.dart';
import '../flox_multiview_screen.dart';
import '../search_screen.dart';
import '../settings_screen.dart';
import '../widgets/flox_catchup_screen.dart';
import 'flox_nav_shell.dart';
import 'om_ai_agent_service.dart';
import 'om_ai_profile_memory.dart';

/// Tracks the active route/screen/modal across the entire OmiaTV app so
/// `OmAiOrbButton` and `OmAiOverlay` are globally available everywhere
/// (Home, Search, Actor/Cast modals, Choose a Source, IPTV Playlists, Settings)
/// and executes Gemini function-calling tool actions globally.
class OmAiGlobalController extends ChangeNotifier {
  OmAiGlobalController._();
  static final OmAiGlobalController instance = OmAiGlobalController._();

  final ValueNotifier<String> currentRouteLabel = ValueNotifier<String>('Home');
  final ValueNotifier<bool> isGlobalOrbVisible = ValueNotifier<bool>(false);
  final ValueNotifier<bool> isOverlayOpen = ValueNotifier<bool>(false);

  String _rawRouteName = '';
  int _sportsSurfaceDepth = 0;
  int _searchSurfaceDepth = 0;

  void enterSportsSurface() {
    _sportsSurfaceDepth++;
    WidgetsBinding.instance.addPostFrameCallback((_) => refreshVisibility());
  }

  void leaveSportsSurface() {
    if (_sportsSurfaceDepth > 0) {
      _sportsSurfaceDepth--;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => refreshVisibility());
  }

  void enterSearchSurface() {
    _searchSurfaceDepth++;
    WidgetsBinding.instance.addPostFrameCallback((_) => refreshVisibility());
  }

  void leaveSearchSurface() {
    if (_searchSurfaceDepth > 0) {
      _searchSurfaceDepth--;
    }
    WidgetsBinding.instance.addPostFrameCallback((_) => refreshVisibility());
  }

  bool _shouldHideGlobalOrb() {
    final lower = _rawRouteName.toLowerCase();
    final isHiddenRoute = lower.contains('splash') ||
        lower.contains('profileselection') ||
        lower.contains('sports') ||
        lower.contains('matchdetail') ||
        lower.contains('search');
    final shell = FloxNavShell.instance;
    final inSportsTab = shell.selectedMenuIndex == 4;
    return isHiddenRoute ||
        inSportsTab ||
        _sportsSurfaceDepth > 0 ||
        _searchSurfaceDepth > 0 ||
        shell.isFullScreenVideo;
  }

  void updateFromRoute(Route<dynamic>? route) {
    final name = route?.settings.name ?? route?.runtimeType.toString() ?? '';
    _rawRouteName = name;
    isGlobalOrbVisible.value = !_shouldHideGlobalOrb();

    currentRouteLabel.value = _humanizeRoute(name);
    notifyListeners();
  }

  void refreshVisibility() {
    isGlobalOrbVisible.value = !_shouldHideGlobalOrb();
  }

  String _humanizeRoute(String raw) {
    final lower = raw.toLowerCase();
    if (lower.contains('search')) return 'Search';
    if (lower.contains('settings')) return 'Settings';
    if (lower.contains('choosesource') || lower.contains('source')) {
      return 'Choose a Source';
    }
    if (lower.contains('actor') || lower.contains('cast')) {
      return 'Actor / Cast';
    }
    if (lower.contains('details')) return 'Details';
    if (lower.contains('iptv') || lower.contains('playlist')) {
      return 'IPTV Playlists';
    }
    if (lower.contains('catchup')) return 'Catch-up';
    if (lower.contains('multiview')) return 'Multiview';
    if (lower.contains('vod')) return 'Movies & Series';
    if (lower.contains('sports')) return 'SportsHub';
    if (lower.contains('watchlist')) return 'Watchlist';
    if (lower.contains('addon')) return 'Addons';
    if (lower.contains('dialog')) return 'Modal';

    return switch (FloxNavShell.instance.selectedMenuIndex) {
      0 => 'Explore',
      1 => 'Home',
      2 => 'OTT Hub',
      3 => 'Live TV',
      4 => 'SportsHub',
      5 => 'Addons',
      6 => 'Watchlist',
      7 => 'OmiaTV Guide',
      8 => 'Settings',
      _ => 'Home',
    };
  }

  OmAiScreenContext resolveScreenContext() {
    final label = currentRouteLabel.value.toLowerCase();
    if (label.contains('live tv') ||
        label.contains('iptv') ||
        label.contains('catch-up')) {
      return OmAiScreenContext.liveTv;
    }
    if (label.contains('sports')) {
      return OmAiScreenContext.sportsHub;
    }
    if (label.contains('movies') ||
        label.contains('vod') ||
        label.contains('details')) {
      return OmAiScreenContext.vod;
    }
    return OmAiScreenContext.home;
  }

  /// Executes a structured Gemini function call across the app.
  Future<void> executeToolCall(
    OmAiToolCall call, {
    NavigatorState? navigator,
  }) async {
    final nav = navigator ?? FloxNavShell.instance.navigatorKey?.currentState;
    final shell = FloxNavShell.instance;

    switch (call.name) {
      case 'navigate_to':
        final screen =
            (call.args['screen'] ?? 'home').toString().toLowerCase().trim();
        _popToHomeShell(nav);
        switch (screen) {
          case 'home':
            shell.onSelectMenuIndex?.call(1);
          case 'live_tv':
            shell.onSelectMenuIndex?.call(3);
          case 'sports_hub':
            shell.onSelectMenuIndex?.call(4);
          case 'vod':
            shell.onSelectSubmenuTarget?.call(FloxSubmenuTarget.iptvVod);
          case 'watchlist':
            shell.onSelectMenuIndex?.call(6);
          case 'ott_hub':
            shell.onSelectMenuIndex?.call(2);
          case 'addons':
            shell.onSelectMenuIndex?.call(5);
          case 'settings':
            shell.onSelectMenuIndex?.call(8);
          case 'iptv_playlists':
            nav?.push(
              MaterialPageRoute(
                settings: const RouteSettings(name: 'Settings:Sources'),
                builder: (_) => const FloxSettingsScreen(
                  initialCategoryIndex: 1,
                ),
              ),
            );
          case 'search':
            nav?.push(
              MaterialPageRoute(
                settings: const RouteSettings(name: 'Search'),
                builder: (_) => const FloxSearchScreen(),
              ),
            );
          case 'catchup':
            nav?.push(
              MaterialPageRoute(
                settings: const RouteSettings(name: 'Catchup'),
                builder: (_) => const FloxCatchUpScreen(),
              ),
            );
          case 'multiview':
            nav?.push(
              MaterialPageRoute(
                settings: const RouteSettings(name: 'Multiview'),
                builder: (_) => const FloxMultiviewScreen(),
              ),
            );
          default:
            shell.onSelectMenuIndex?.call(1);
        }

      case 'search_all_sources':
        final query = (call.args['query'] ?? '').toString().trim();
        final category =
            (call.args['category'] ?? 'all').toString().toLowerCase().trim();
        final genre = (call.args['genre'] ?? '').toString().trim();
        final bucket = switch (category) {
          'movies' => FloxSearchBucket.movies,
          'series' => FloxSearchBucket.series,
          'soap' => FloxSearchBucket.soap,
          'shows' => FloxSearchBucket.shows,
          'reality' => FloxSearchBucket.reality,
          'people' || 'actors' || 'directors' => FloxSearchBucket.people,
          'live_tv' || 'live_sports' => FloxSearchBucket.liveTv,
          'iptv_vod' => FloxSearchBucket.iptvVod,
          'addons' => FloxSearchBucket.addons,
          _ => FloxSearchBucket.all,
        };
        nav?.push(
          MaterialPageRoute(
            settings: const RouteSettings(name: 'Search'),
            builder: (_) => FloxSearchScreen(
              initialQuery: query,
              initialBucket: bucket,
              initialGenreId: genre.isNotEmpty ? genre : null,
            ),
          ),
        );

      case 'search_and_open':
        final query = (call.args['query'] ?? '').toString().trim();
        final category =
            (call.args['category'] ?? 'all').toString().toLowerCase().trim();
        if (query.isEmpty) return;

        final bucket = switch (category) {
          'movies' => FloxSearchBucket.movies,
          'series' => FloxSearchBucket.series,
          'shows' => FloxSearchBucket.shows,
          'live_tv' || 'live_sports' => FloxSearchBucket.liveTv,
          _ => FloxSearchBucket.all,
        };
        nav?.push(
          MaterialPageRoute(
            settings: const RouteSettings(name: 'Search'),
            builder: (_) => FloxSearchScreen(
              initialQuery: query,
              initialBucket: bucket,
            ),
          ),
        );

      case 'manage_provider':
        final action =
            (call.args['action'] ?? '').toString().toLowerCase().trim();
        if (action == 'add') {
          nav?.push(
            MaterialPageRoute(
              settings: const RouteSettings(name: 'Settings:Sources'),
              builder: (_) => const FloxSettingsScreen(
                initialCategoryIndex: 1,
              ),
            ),
          );
        }

      case 'help_with_setting':
        final pane =
            (call.args['pane'] ?? 'general').toString().toLowerCase().trim();
        if (pane == 'gemini_key') {
          final ctx = nav?.context;
          if (ctx != null && ctx.mounted) {
            unawaited(showFloxGeminiKeyDialog(ctx));
            return;
          }
        }
        final idx = switch (pane) {
          'sources' => 1,
          'playback' => 2,
          'network' => 3,
          'devices' => 4,
          'profiles' => 5,
          'about' => 6,
          _ => 0,
        };
        nav?.push(
          MaterialPageRoute(
            settings: RouteSettings(name: 'Settings:$pane'),
            builder: (_) => FloxSettingsScreen(initialCategoryIndex: idx),
          ),
        );
    }
  }

  void _popToHomeShell(NavigatorState? nav) {
    if (nav == null) return;
    nav.popUntil((route) => route.isFirst);
  }
}

/// NavigatorObserver that keeps [OmAiGlobalController] synchronized with the
/// active route/modal/sub-screen.
class OmAiRouteObserver extends NavigatorObserver {
  void _sync(Route<dynamic>? route) {
    OmAiGlobalController.instance.updateFromRoute(route);
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPush(route, previousRoute);
    _sync(route);
  }

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didPop(route, previousRoute);
    _sync(previousRoute);
  }

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    super.didReplace(newRoute: newRoute, oldRoute: oldRoute);
    _sync(newRoute);
  }

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) {
    super.didRemove(route, previousRoute);
    _sync(previousRoute);
  }
}
