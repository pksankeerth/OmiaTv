import 'dart:async';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'flox_media_engine.dart';
import 'flox_multiview_screen.dart';
import 'iptv_ingestion.dart';
import 'iptv_service.dart';
import 'navigation/tv_back_handler.dart';
import 'player_screen.dart';
import 'profile_storage.dart';
import 'services/flox_nav_shell.dart';
import 'services/live_channel_aggregator.dart';
import 'services/om_ai_profile_memory.dart';
import 'services/sports_channel_matcher.dart';
import 'services/sports_stream_verifier.dart';
import 'services/verified_sports_match_store.dart';
import 'settings_screen.dart';
import 'settings_theme_store.dart';
import 'tv_focus.dart';
import 'widgets/flox_channel_action_row.dart';
import 'widgets/flox_filter_box_dialog.dart';
import 'widgets/flox_quick_filter_chips.dart';
import 'widgets/flox_search_bar.dart';
import 'widgets/flox_slanted_ui.dart';
import 'widgets/live_clock_widget.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';

export 'iptv_ingestion.dart';

/// Lightweight UI-only channel display-name normalizer.
///
/// Cleans noisy IPTV decorator characters (`#`, `*`, `=`, `~`, `|`, `•`, `>`,
/// `<`, extra dashes/underscores), removes redundant country/VIP/provider tags
/// duplicated in [group] or [sourceName], collapses repeated tokens such as
/// `F1 - F1 TV` → `F1 TV`, and collapses extra whitespace.
///
/// Never modifies underlying stream URLs, IDs, or EPG mappings.
String cleanChannelDisplayName(
  String raw, {
  String group = '',
  String sourceName = '',
}) {
  if (raw.isEmpty) return '';

  // 1. Strip decorator runs and normalize repeated dashes/spaces.
  var cleaned = raw
      .replaceAll(RegExp(r'[#*=~|•><_]+'), ' ')
      .replaceAll(RegExp(r'\s*-{2,}\s*'), ' - ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
  cleaned = cleaned
      .replaceAll(RegExp(r'^[\s\-:|.,]+'), '')
      .replaceAll(RegExp(r'[\s\-:|.,]+$'), '')
      .trim();
  if (cleaned.isEmpty) return '';

  // 2. Remove redundant provider prefix when duplicated from sourceName.
  final normSource = sourceName.trim();
  if (normSource.isNotEmpty) {
    final escapedSrc = RegExp.escape(normSource);
    final stripped = cleaned.replaceFirst(
      RegExp('^$escapedSrc\\s*[-:]\\s*', caseSensitive: false),
      '',
    ).trim();
    if (stripped.length >= 2) cleaned = stripped;
  }

  // 3. Remove redundant country/VIP/category prefix tags duplicated in group.
  final groupUpper = group.toUpperCase();
  if (groupUpper.isNotEmpty) {
    final groupTokens = RegExp(r'[A-Z0-9]{2,}')
        .allMatches(groupUpper)
        .map((m) => m.group(0)!)
        .toSet();
    final commonTags = <String>{
      'US', 'USA', 'UK', 'GB', 'IN', 'IND', 'CA', 'CAN', 'AU', 'AUS',
      'DE', 'FR', 'ES', 'IT', 'NL', 'PT', 'BR', 'AR', 'MX', 'ZA',
      'VIP', 'RAW', 'HEVC', 'BACKUP', '4K', 'UHD', 'FHD', 'HD', 'SD',
      'F1', 'NBA', 'NFL', 'MLB', 'NHL', 'UFC', 'PPV', 'EPL', 'UCL',
    };
    final removable = groupTokens.intersection(commonTags);
    for (int pass = 0; pass < 2; pass++) {
      final prefixMatch = RegExp(
        r'^[\[(]?([A-Za-z0-9]{2,6})[\])]?\s*[-:]\s*(.+)$',
      ).firstMatch(cleaned);
      if (prefixMatch == null) break;
      final tag = prefixMatch.group(1)!.toUpperCase();
      final rest = prefixMatch.group(2)!.trim();
      if (removable.contains(tag) && rest.length >= 2) {
        cleaned = rest;
      } else {
        break;
      }
    }
    if (groupTokens.contains('VIP')) {
      final noVip = cleaned
          .replaceAll(RegExp(r'[\[(]VIP[\])]', caseSensitive: false), ' ')
          .replaceAll(RegExp(r'\s+'), ' ')
          .trim();
      if (noVip.length >= 2) cleaned = noVip;
    }
  }

  // 4. Split on dash separators and collapse repeated tokens across segments
  //    (e.g. `F1 - F1 TV - RACE` → `F1 TV - RACE`).
  final rawSegments = cleaned
      .split(RegExp(r'\s+-\s+'))
      .map((s) => s.trim())
      .where((s) => s.isNotEmpty)
      .toList();
  final dedupedSegments = <String>[];
  for (final seg in rawSegments) {
    // Collapse adjacent duplicate words inside each segment (`F1 F1 TV` → `F1 TV`).
    final words = seg.split(RegExp(r'\s+')).where((w) => w.isNotEmpty).toList();
    final collapsedWords = <String>[];
    for (final w in words) {
      if (collapsedWords.isNotEmpty &&
          collapsedWords.last.toLowerCase() == w.toLowerCase()) {
        continue;
      }
      collapsedWords.add(w);
    }
    final normSeg = collapsedWords.join(' ').trim();
    if (normSeg.isEmpty) continue;

    if (dedupedSegments.isNotEmpty) {
      final prev = dedupedSegments.last;
      final prevLower = prev.toLowerCase();
      final curLower = normSeg.toLowerCase();
      // Exact duplicate segment: `F1 - F1` → `F1`
      if (prevLower == curLower) continue;
      // Previous short token repeated at start of next segment:
      // `F1 - F1 TV` → `F1 TV`
      if (curLower.startsWith('$prevLower ')) {
        dedupedSegments[dedupedSegments.length - 1] = normSeg;
        continue;
      }
      // Next short token already finishes previous segment:
      // `SKY F1 - F1` → `SKY F1`
      if (prevLower.endsWith(' $curLower')) {
        continue;
      }
    }
    dedupedSegments.add(normSeg);
  }

  final joined = dedupedSegments.isNotEmpty ? dedupedSegments.join(' - ') : cleaned;
  return joined
      .replaceAll(RegExp(r'\s+'), ' ')
      .replaceAll(RegExp(r'^[\s\-:|.,]+'), '')
      .replaceAll(RegExp(r'[\s\-:|.,]+$'), '')
      .trim();
}

/// Returns true if [ch] is a pure separator/divider row (no text after
/// cleaning or wrapped in `###`/`***`/`===` with no playable stream URL).
bool isChannelSeparatorHeader(IptvChannelEntry ch) {
  if (isDummySeparatorChannelName(ch.name)) return true;
  if (ch.streamUrl.trim().isEmpty) return true;
  final cleaned = cleanChannelDisplayName(
    ch.name,
    group: ch.group,
    sourceName: ch.sourceName,
  );
  return cleaned.isEmpty;
}

/// Multi-level Sports filter constants (`Sports` -> `Region` -> `Sport/League`).
class FloxIptvSportsFilter {
  static const List<String> regionOptions = [
    'All Regions',
    'US',
    'UK',
    'India',
    'CA',
    'AU',
    'Global',
  ];

  static const List<String> sportOptions = [
    'All Sports',
    'NFL',
    'NBA',
    'Cricket',
    'Tennis',
    'Football / Soccer',
    'Motorsport',
  ];

  static const List<String> cricketTokens = [
    'cricket',
    'willow',
    'fox cricket',
    'sky cricket',
    'sky sports cricket',
    'star sports',
    'sony ten',
    'sony sports',
    'ten cricket',
    'ten sports',
    'ptv sports',
    'astro cricket',
    'fancode',
    'ipl',
    'icc',
  ];

  static bool matchesCricketChannel(IptvChannelEntry ch) {
    final combined = '${ch.name} ${ch.group}'.toLowerCase();
    for (final token in cricketTokens) {
      if (combined.contains(token)) return true;
    }
    return false;
  }

  static bool matchesSportsChannel(IptvChannelEntry ch) {
    final cls = computeSportsClassification(ch.name, ch.group);
    return cls.sportsTags.contains('SPORTS') || matchesCricketChannel(ch);
  }

  static List<IptvChannelEntry> filterSportsChannels(
    List<IptvChannelEntry> input, {
    String region = 'All Regions',
    String sport = 'All Sports',
  }) {
    final regionCode = switch (region) {
      'All Regions' || 'All Countries' => '',
      'India' => 'IN',
      'Global' => 'GLOBAL',
      _ => region.toUpperCase(),
    };
    final leagueToken = switch (sport) {
      'All Sports' => '',
      'Football / Soccer' => 'FOOTBALL',
      _ => sport.toUpperCase().contains('CRICKET')
          ? 'CRICKET'
          : sport.toUpperCase().contains('TENNIS')
              ? 'TENNIS'
              : sport.toUpperCase().contains('MOTOR')
                  ? 'MOTORSPORT'
                  : sport.toUpperCase(),
    };

    return input.where((ch) {
      final cls = computeSportsClassification(ch.name, ch.group);
      final isCricket = matchesCricketChannel(ch);
      if (!cls.sportsTags.contains('SPORTS') && !isCricket) return false;
      if (regionCode.isNotEmpty && cls.regionTag != regionCode) return false;
      if (leagueToken.isNotEmpty) {
        if (leagueToken == 'CRICKET') {
          return isCricket || cls.sportsTags.contains('CRICKET');
        }
        if (!cls.sportsTags.contains(leagueToken)) {
          return false;
        }
      }
      return true;
    }).toList();
  }
}

/// FLOX TV-First Live TV & Sports Hub screen (`Schedule beside the list` default,
/// plus `Classic` and `Guide grid` layouts), backed by SQLite (`FloxIptvDatabase`)
/// and unified `FloxPlayerService` singleton `Media3 ExoPlayer`.
class FloxIptvScreen extends StatefulWidget {
  final VoidCallback? onBackToChannels;
  final int initialTabIndex; // 0 = Live TV, 1 = Sports Hub
  final ValueChanged<String>? onNavigateAppSection;
  final IptvChannelEntry? initialChannel;
  final String initialSearch;

  const FloxIptvScreen({
    super.key,
    this.onBackToChannels,
    this.initialTabIndex = 0,
    this.onNavigateAppSection,
    this.initialChannel,
    this.initialSearch = '',
  });

  @override
  State<FloxIptvScreen> createState() => _FloxIptvScreenState();
}

class _FloxIptvScreenState extends State<FloxIptvScreen>
    with RouteAware, WidgetsBindingObserver {
  static const Color _bgDark = Color(0xFF070B12);
  static const Color _paneDark = Color(0xFF0C121E);
  static const Color _accentCyan = Color(0xFF00E5FF);
  static const Color _accentPink = Color(0xFFFF4D8D);
  static const String _previewOwnerId = 'flox_iptv_live_preview';
  static const String _prefLastChannelIdKey = 'flox_iptv_last_channel_id';

  final FloxPlayerService _player = FloxPlayerService.instance;
  final FloxIptvDatabase _db = FloxIptvDatabase.instance;
  ModalRoute<void>? _subscribedRoute;

  late int _activeTab; // 0 = Live TV, 1 = Sports Hub

  // Filter state
  String _selectedProvider = 'All';
  String _selectedCountry = 'All Countries';
  String _selectedGroup = 'All';
  bool _favoritesOnly = false;
  bool _verifiedOnly = false;
  bool _sportsOnly = false;
  String _sportsLeague = 'All Sports';
  String _searchQuery = '';

  // Paginated SQLite & active-only lazy Xtream cache data
  IptvPlaylistSource? _activeProfile;
  List<({String id, String name, int count})> _lazyCategories = const [];
  bool _loadingLazyCategory = false;
  bool _refreshingLazyCategories = false;
  int _lazyLoadGen = 0;
  final Set<String> _hydratedSportsCategoryIds = {};
  bool _isModalOpen = false;
  DateTime? _lastModalClosedAt;
  List<({String providerName, int count})> _providers = const [];
  List<FloxGroupCount> _groups = const [];
  List<IptvChannelEntry> _channels = const [];
  int _totalChannels = 0;
  bool _loadingChannels = true;
  bool _loadingMore = false;
  Set<String> _favoriteIds = const {};

  // Active selection & preview
  IptvChannelEntry? _focusedChannel;
  IptvChannelEntry? _previewChannel;
  String? _lastFocusedChannelId;
  final Map<String, FocusNode> _channelRowFocusNodes = {};
  bool _isFullscreenPushed = false;
  bool _previewClosing = false;
  bool _previewMuted = false;
  bool _isExiting = false;
  bool _appInBackground = false;
  bool _initialFocusRequested = false;
  bool _userInitiatedSync = false;
  bool _isSyncRequestInFlight = false;
  bool _syncBannerDismissed = false;
  Set<String> _suppressedLogoUrls = const {};
  bool _showUnavailableStreams = false;
  int _deadStreamCount = 0;
  bool _isAggregatedMode = false;
  LiveSortMode _sortMode = LiveSortMode.bestQuality;
  Set<String> _promotedChannelIds = const {};
  int _filterRequestId = 0;
  bool _isFiltering = false;
  Timer? _searchDebounceTimer;
  List<IptvChannelEntry> _aggPrimaryChannels = const [];
  List<IptvChannelEntry> _aggOtherChannels = const [];
  String _aggPrimaryName = '';
  final FocusNode _showUnavailableFocus =
      FocusNode(debugLabel: 'flox_live_show_unavailable');

  final ScrollController _channelScroll = ScrollController();
  final TextEditingController _searchCtrl = TextEditingController();
  final FocusScopeNode _topRowScopeNode =
      FocusScopeNode(debugLabel: 'flox_live_top_row_scope');
  final FocusScopeNode _filterRowScopeNode =
      FocusScopeNode(debugLabel: 'flox_live_filter_row_scope');
  final FocusScopeNode _sportsRegionScopeNode =
      FocusScopeNode(debugLabel: 'flox_live_sports_region_scope');
  final FocusScopeNode _sportsLeagueScopeNode =
      FocusScopeNode(debugLabel: 'flox_live_sports_league_scope');
  late final List<FocusNode> _sportsRegionNodes = List<FocusNode>.generate(
    FloxIptvSportsFilter.regionOptions.length,
    (i) => FocusNode(debugLabel: 'flox_live_sports_region_$i'),
    growable: false,
  );
  late final List<FocusNode> _sportsSportNodes = List<FocusNode>.generate(
    FloxIptvSportsFilter.sportOptions.length,
    (i) => FocusNode(debugLabel: 'flox_live_sports_sport_$i'),
    growable: false,
  );
  FocusNode? _lastFocusedRow1Node;
  final FocusNode _menuButtonFocus = FocusNode(debugLabel: 'flox_live_menu_btn');
  final FocusNode _homeMenuBackFocus =
      FocusNode(debugLabel: 'flox_live_home_menu_btn');
  final FocusNode _searchFocusNode = FocusNode(debugLabel: 'flox_live_search');
  final FocusNode _firstChannelFocus = FocusNode(debugLabel: 'flox_live_first_ch');
  final FocusNode _emptyActionFocus =
      FocusNode(debugLabel: 'flox_live_empty_action');
  final FocusNode _providersChipFocus =
      FocusNode(debugLabel: 'flox_live_providers_chip');
  final FocusNode _allChannelsChipFocus =
      FocusNode(debugLabel: 'flox_live_all_channels_chip');
  final FocusNode _favoritesChipFocus =
      FocusNode(debugLabel: 'flox_live_favorites_chip');
  final FocusNode _verifiedChipFocus =
      FocusNode(debugLabel: 'flox_live_verified_chip');
  final FocusNode _sortChipFocus =
      FocusNode(debugLabel: 'flox_live_sort_chip');
  final FocusNode _categoryChipFocus =
      FocusNode(debugLabel: 'flox_live_category_chip');
  final FocusNode _countryChipFocus =
      FocusNode(debugLabel: 'flox_live_country_chip');
  final FocusNode _ratingsChipFocus =
      FocusNode(debugLabel: 'flox_live_ratings_chip');
  final FocusNode _fontSizeChipFocus =
      FocusNode(debugLabel: 'flox_live_font_size_chip');
  final FocusNode _syncFocusNode = FocusNode(debugLabel: 'flox_live_sync');
  final FocusNode _multiviewFocusNode =
      FocusNode(debugLabel: 'flox_live_multiview');
  final FocusNode _omAiFocusNode = FocusNode(debugLabel: 'flox_iptv_om_ai');
  final FocusNode _avatarFocusNode = FocusNode(debugLabel: 'flox_iptv_avatar');
  final FocusNode _sportsChipFocus =
      FocusNode(debugLabel: 'flox_live_sports_chip');
  final FocusNode _previewMuteFocus =
      FocusNode(debugLabel: 'flox_preview_mute');
  final FocusNode _previewCcFocus = FocusNode(debugLabel: 'flox_preview_cc');
  final FocusNode _previewFavFocus = FocusNode(debugLabel: 'flox_preview_fav');
  final FocusNode _previewFullscreenFocus =
      FocusNode(debugLabel: 'flox_preview_fullscreen');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _activeTab = widget.initialTabIndex == 1 ? 1 : 0;
    if (_activeTab == 1) {
      _sportsOnly = true;
    }
    final seedSearch = widget.initialSearch.trim();
    if (seedSearch.isNotEmpty) {
      _searchQuery = seedSearch;
      _searchCtrl.text = seedSearch;
    }
    _channelScroll.addListener(_onChannelListScroll);
    _db.revision.addListener(_onDbUpdated);
    _db.isSyncing.addListener(_onSyncStateChanged);
    SportsStreamVerifier.instance.revision.addListener(_onProbeRevision);
    FloxExtendedSettingsStore.revision.addListener(_onSettingsChanged);
    _bootstrapData();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (OmAiProfileMemory.instance.pendingOpenContextAfterNavigate ==
          OmAiScreenContext.liveTv) {
        OmAiProfileMemory.instance.pendingOpenContextAfterNavigate = null;
        _openLiveTvOmAiOverlay();
      }
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    final route = ModalRoute.of(context);
    if (route != null && route != _subscribedRoute) {
      if (_subscribedRoute != null) {
        floxRouteObserver.unsubscribe(this);
      }
      _subscribedRoute = route;
      floxRouteObserver.subscribe(this, route);
    }
  }

  @override
  void didPushNext() {
    if (!_isFullscreenPushed) {
      unawaited(_stopAndBlankPlayback());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bg = state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden;
    if (bg != _appInBackground && mounted) {
      setState(() => _appInBackground = bg);
    } else {
      _appInBackground = bg;
    }
  }

  Future<void> _stopAndBlankPlayback({bool awaitRelease = false}) async {
    _player.cancelPendingOpens();
    _previewClosing = true;
    _previewChannel = null;
    _isFullscreenPushed = false;
    if (mounted && !_isExiting) {
      setState(() {});
    }
    final stopFuture = _player.safeStopAndRelease(
      timeout: const Duration(milliseconds: 350),
    );
    if (awaitRelease) {
      await stopFuture;
      _previewClosing = false;
      if (mounted && !_isExiting) {
        setState(() {});
      }
    } else {
      unawaited(
        stopFuture.whenComplete(() {
          _previewClosing = false;
          if (mounted && !_isExiting) {
            setState(() {});
          }
        }),
      );
    }
  }

  void _prepareBackExit() {
    if (_isExiting) return;
    _isExiting = true;
    unawaited(FloxPlayerService.recordExitBreadcrumb('iptv_back'));
    // Immediately detach listeners/pending opens and release player async so
    // Back returns in 1 step with zero UI-thread stall or ANR.
    _db.revision.removeListener(_onDbUpdated);
    _db.isSyncing.removeListener(_onSyncStateChanged);
    SportsStreamVerifier.instance.revision.removeListener(_onProbeRevision);
    FloxExtendedSettingsStore.revision.removeListener(_onSettingsChanged);
    _player.cancelPendingOpens();
    _previewClosing = true;
    _previewChannel = null;
    _isFullscreenPushed = false;
    unawaited(
      _player.safeStopAndRelease(timeout: const Duration(milliseconds: 350)),
    );
    unawaited(FloxPlayerService.recordExitBreadcrumb('iptv_back_done'));
  }

  Future<void> _handleBackExit() async {
    if (_isExiting) return;
    _prepareBackExit();
    if (!mounted) return;
    if (widget.onBackToChannels != null) {
      widget.onBackToChannels!();
    } else if (Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  @override
  void dispose() {
    _isExiting = true;
    WidgetsBinding.instance.removeObserver(this);
    if (_subscribedRoute != null) {
      floxRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    _searchDebounceTimer?.cancel();
    _channelScroll.removeListener(_onChannelListScroll);
    _channelScroll.dispose();
    _searchCtrl.dispose();
    _topRowScopeNode.dispose();
    _filterRowScopeNode.dispose();
    _sportsRegionScopeNode.dispose();
    _sportsLeagueScopeNode.dispose();
    for (final node in _sportsRegionNodes) {
      node.dispose();
    }
    for (final node in _sportsSportNodes) {
      node.dispose();
    }
    _menuButtonFocus.dispose();
    _homeMenuBackFocus.dispose();
    _searchFocusNode.dispose();
    _firstChannelFocus.dispose();
    _emptyActionFocus.dispose();
    _showUnavailableFocus.dispose();
    for (final node in _channelRowFocusNodes.values) {
      node.dispose();
    }
    _channelRowFocusNodes.clear();
    _providersChipFocus.dispose();
    _allChannelsChipFocus.dispose();
    _favoritesChipFocus.dispose();
    _verifiedChipFocus.dispose();
    _sortChipFocus.dispose();
    _categoryChipFocus.dispose();
    _countryChipFocus.dispose();
    _ratingsChipFocus.dispose();
    _fontSizeChipFocus.dispose();
    _syncFocusNode.dispose();
    _multiviewFocusNode.dispose();
    _omAiFocusNode.dispose();
    _avatarFocusNode.dispose();
    _sportsChipFocus.dispose();
    _previewMuteFocus.dispose();
    _previewCcFocus.dispose();
    _previewFavFocus.dispose();
    _previewFullscreenFocus.dispose();
    _db.revision.removeListener(_onDbUpdated);
    _db.isSyncing.removeListener(_onSyncStateChanged);
    SportsStreamVerifier.instance.revision.removeListener(_onProbeRevision);
    FloxExtendedSettingsStore.revision.removeListener(_onSettingsChanged);
    _player.cancelPendingOpens();
    _previewClosing = true;
    _previewChannel = null;
    if (_player.isSessionActive) {
      unawaited(
        _player.safeStopAndRelease(timeout: const Duration(milliseconds: 350)),
      );
    }
    super.dispose();
  }

  void _onSettingsChanged() {
    if (mounted && !_isExiting) setState(() {});
  }

  void _onProbeRevision() {
    if (!mounted || _isExiting || _isFiltering) return;
    if (_isAggregatedMode) {
      final agg = LiveChannelAggregator.instance;
      var sortedPrimary = agg.sortByHealth(
        _aggPrimaryChannels,
        providerRanks: agg.enabledProviderPriorityRanks(),
        sortMode: _sortMode,
      );
      var sortedOther = agg.sortByHealth(
        _aggOtherChannels,
        providerRanks: agg.enabledProviderPriorityRanks(),
        sortMode: _sortMode,
      );
      var deadCount = _deadStreamCount;
      if (_verifiedOnly && !_showUnavailableStreams) {
        final livePrimary = <IptvChannelEntry>[];
        final liveOther = <IptvChannelEntry>[];
        deadCount = 0;
        for (final ch in sortedPrimary) {
          if (agg.inspectChannel(ch).health == LiveChannelHealth.failed &&
              !_isChannelPinned(ch)) {
            deadCount++;
          } else {
            livePrimary.add(ch);
          }
        }
        for (final ch in sortedOther) {
          if (agg.inspectChannel(ch).health == LiveChannelHealth.failed &&
              !_isChannelPinned(ch)) {
            deadCount++;
          } else {
            liveOther.add(ch);
          }
        }
        sortedPrimary = livePrimary;
        sortedOther = liveOther;
      }
      setState(() {
        _aggPrimaryChannels = sortedPrimary;
        _aggOtherChannels = sortedOther;
        _deadStreamCount = deadCount;
        _channels = _buildTwoTierChannelList(
          primaryName: _aggPrimaryName,
          primary: sortedPrimary,
          other: sortedOther,
        );
      });
    } else {
      setState(() {});
    }
  }

  void _triggerFilterReload({bool resetScroll = true}) {
    final reqId = ++_filterRequestId;
    if (mounted) {
      setState(() {
        _isFiltering = true;
        _channels = const [];
      });
    }
    unawaited(
      _reloadGroupsAndChannels(
        resetScroll: resetScroll,
        requestId: reqId,
      ),
    );
  }

  bool get _shouldAggregateAcrossProviders =>
      _sportsOnly ||
      _selectedCountry != 'All Countries' ||
      _searchQuery.trim().isNotEmpty ||
      _favoritesOnly ||
      _verifiedOnly;

  List<IptvChannelEntry> _buildTwoTierChannelList({
    required String primaryName,
    required List<IptvChannelEntry> primary,
    required List<IptvChannelEntry> other,
  }) {
    final out = <IptvChannelEntry>[];
    if (primary.isNotEmpty) {
      final label = primaryName.isNotEmpty ? primaryName : 'Primary';
      out.add(
        IptvChannelEntry(
          id: '__HDR_PRIMARY__',
          number: '',
          name: 'Primary • $label (${primary.length})',
          group: '',
          currentProgram: '',
          currentTimeRange: '',
          nextProgram: '',
          epgSynopsis: '',
          streamUrl: '',
          sourceName: primaryName,
        ),
      );
      out.addAll(primary);
    }
    if (other.isNotEmpty) {
      out.add(
        IptvChannelEntry(
          id: '__HDR_OTHER__',
          number: '',
          name: 'Other Verified Sources (${other.length})',
          group: '',
          currentProgram: '',
          currentTimeRange: '',
          nextProgram: '',
          epgSynopsis: '',
          streamUrl: '',
        ),
      );
      out.addAll(other);
    }
    return out;
  }

  void _onDbUpdated() {
    if (!mounted || _isExiting) return;
    LiveChannelAggregator.instance.invalidateFilterCache();
    _reloadGroupsAndChannels(resetScroll: _channels.isEmpty);
  }

  bool get _hasPopulatedLocalCache {
    if (_channels.isNotEmpty || _totalChannels > 0) return true;
    if (_lazyCategories.isNotEmpty) return true;
    final totalLoadedChannels =
        _providers.fold<int>(0, (sum, p) => sum + p.count);
    return totalLoadedChannels > 0 || FloxIptvIngestionStore.hasCachedChannels;
  }

  void _showSubtleToast(String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context)
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF131C2B),
          duration: const Duration(seconds: 3),
          margin: const EdgeInsets.fromLTRB(20, 0, 20, 16),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(10),
            side: BorderSide(color: _accentCyan.withValues(alpha: 0.35)),
          ),
          content: ExcludeFocus(
            child: IgnorePointer(
              child: Text(
                message,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
        ),
      );
  }

  String? _categoryIdForName(String name) {
    final target = name.trim().toLowerCase();
    if (target.isEmpty || target == 'all') return null;
    for (final c in _lazyCategories) {
      if (c.name.trim().toLowerCase() == target) return c.id;
    }
    return null;
  }

  Future<void> _revalidateActiveProfileCategories(
    IptvPlaylistSource profile, {
    bool fetchFirstIfEmpty = false,
    bool userInitiated = false,
  }) async {
    if (!FloxIptvDatabase.isXtreamSource(profile)) return;
    final myGen = _lazyLoadGen;
    if (mounted) setState(() => _refreshingLazyCategories = true);
    try {
      final res = await _db.refreshLiveCategoriesLazy(profile);
      if (!mounted || myGen != _lazyLoadGen) return;
      if (res.categories.isNotEmpty) {
        setState(() {
          _lazyCategories = res.categories;
        });
      }
      if (res.error != null && res.error!.isNotEmpty) {
        if (res.usedStaleCache || _hasPopulatedLocalCache) {
          _showSubtleToast('Showing cached list • ${res.error}');
        } else if (userInitiated) {
          _showSubtleToast(res.error!);
        }
      } else if (userInitiated && res.categories.isNotEmpty) {
        _showSubtleToast(
          'Updated ${res.categories.length} categories (${profile.name})',
        );
      }

      if (fetchFirstIfEmpty &&
          _channels.isEmpty &&
          !_favoritesOnly &&
          !_sportsOnly &&
          !_verifiedOnly &&
          _searchQuery.isEmpty &&
          res.categories.isNotEmpty) {
        final targetCat = _selectedGroup != 'All'
            ? res.categories.firstWhere(
                (c) =>
                    c.name.trim().toLowerCase() ==
                    _selectedGroup.trim().toLowerCase(),
                orElse: () => res.categories.first,
              )
            : res.categories.first;
        if (mounted && myGen == _lazyLoadGen) {
          setState(() => _selectedGroup = targetCat.name);
        }
        await _loadLazyCategoryStreams(
          profile,
          categoryId: targetCat.id,
          categoryName: targetCat.name,
          force: userInitiated,
        );
      } else if (userInitiated &&
          _selectedGroup != 'All' &&
          !_favoritesOnly &&
          !_sportsOnly) {
        final cid = _categoryIdForName(_selectedGroup);
        if (cid != null) {
          await _loadLazyCategoryStreams(
            profile,
            categoryId: cid,
            categoryName: _selectedGroup,
            force: true,
          );
        }
      }
    } finally {
      if (mounted && myGen == _lazyLoadGen) {
        setState(() => _refreshingLazyCategories = false);
      }
    }
  }

  Future<void> _loadLazyCategoryStreams(
    IptvPlaylistSource profile, {
    required String categoryId,
    required String categoryName,
    bool force = false,
  }) async {
    final myGen = _lazyLoadGen;
    // Immediately hydrate any cached streams for this playlistId + categoryId.
    final cached = await _db.getCachedCategoryStreams(
      profile,
      categoryId: categoryId,
      categoryName: categoryName,
    );
    if (!mounted || myGen != _lazyLoadGen) return;
    if (cached.isNotEmpty) {
      setState(() {
        _channels = cached;
        _totalChannels = cached.length;
        _suppressedLogoUrls =
            _IptvChannelLogoHelper.computeSuppressedLogoUrls(_channels);
        _loadingChannels = false;
        _focusedChannel = cached.first;
      });
    }
    if (!force && cached.isNotEmpty) return;

    if (mounted) setState(() => _loadingLazyCategory = true);
    try {
      final res = await _db.fetchCategoryStreamsLazy(
        profile,
        categoryId: categoryId,
        categoryName: categoryName,
        force: force,
      );
      if (!mounted || myGen != _lazyLoadGen) return;
      if (res.channels.isNotEmpty) {
        setState(() {
          _channels = res.channels;
          _totalChannels = res.channels.length;
          _suppressedLogoUrls =
              _IptvChannelLogoHelper.computeSuppressedLogoUrls(_channels);
          _loadingChannels = false;
          _focusedChannel = res.channels.first;
        });
      }
      if (res.error != null && res.error!.isNotEmpty) {
        if (res.usedStaleCache || res.channels.isNotEmpty) {
          _showSubtleToast('Showing cached channels • ${res.error}');
        } else {
          _showSubtleToast(res.error!);
        }
      }
    } finally {
      if (mounted && myGen == _lazyLoadGen) {
        setState(() => _loadingLazyCategory = false);
      }
    }
  }

  void _startManualPlaylistRefresh() {
    if (_refreshingLazyCategories ||
        _loadingLazyCategory ||
        _isSyncRequestInFlight ||
        _db.isSyncing.value ||
        FloxIptvIngestionService.isRefreshing) {
      return;
    }
    final activeProf = _activeProfile ?? _db.resolveActiveLiveProfile();
    if (activeProf != null && FloxIptvDatabase.isXtreamSource(activeProf)) {
      _activeProfile = activeProf;
      unawaited(
        _revalidateActiveProfileCategories(
          activeProf,
          fetchFirstIfEmpty: _channels.isEmpty,
          userInitiated: true,
        ),
      );
      return;
    }
    _isSyncRequestInFlight = true;
    if (mounted) {
      setState(() {
        _userInitiatedSync = true;
        _syncBannerDismissed = false;
      });
    } else {
      _userInitiatedSync = true;
      _syncBannerDismissed = false;
    }
    unawaited(
      _db
          .syncActivePlaylistToSqlite(force: true)
          .catchError((Object _) {
        if (mounted && _hasPopulatedLocalCache) {
          _showSubtleToast('Showing cached playlist • Refresh failed');
        }
        return (
          liveCount: _totalChannels,
          vodCount: 0,
          seriesCount: 0,
          epgCount: 0,
          error: 'Sync failed',
        );
      }).whenComplete(() {
        _isSyncRequestInFlight = false;
        if (!mounted) {
          _userInitiatedSync = false;
          return;
        }
        setState(() {
          _userInitiatedSync = false;
        });
      }),
    );
  }

  void _stopActiveSync() {
    _isSyncRequestInFlight = false;
    _lazyLoadGen++;
    if (mounted) {
      setState(() {
        _userInitiatedSync = false;
        _refreshingLazyCategories = false;
        _loadingLazyCategory = false;
        _syncBannerDismissed = true;
      });
    } else {
      _userInitiatedSync = false;
      _refreshingLazyCategories = false;
      _loadingLazyCategory = false;
      _syncBannerDismissed = true;
    }
    try {
      FloxIptvIngestionStore.requestStopUpdate();
    } catch (_) {}
    try {
      _db.cancelActiveSync();
    } catch (_) {}
  }

  void _onSyncStateChanged() {
    if (!mounted || _isExiting) return;
    if (!_db.isSyncing.value) {
      _isSyncRequestInFlight = false;
      _userInitiatedSync = false;
      _reloadGroupsAndChannels(resetScroll: _channels.isEmpty);
    } else {
      setState(() {});
    }
  }

  void _onChannelListScroll() {
    if (!mounted || _isExiting || _loadingMore || _channels.length >= _totalChannels) {
      return;
    }
    if (_channelScroll.position.pixels >=
        _channelScroll.position.maxScrollExtent - 340) {
      _loadMoreChannels();
    }
  }

  Future<void> _bootstrapData() async {
    unawaited(VerifiedSportsMatchStore.instance.ensureLoaded());
    // Active-only lazy Xtream loading: connect ONLY to the active/primary
    // profile and NEVER eagerly sync idle backup usernames on open.
    _activeProfile = _db.resolveActiveLiveProfile();
    if (_activeProfile != null) {
      _selectedProvider = _activeProfile!.name;
      final cachedCats = await _db.getCachedLiveCategories(_activeProfile!);
      if (mounted && cachedCats.isNotEmpty) {
        _lazyCategories = cachedCats;
      }
    }

    var counts = await _db.getCounts();
    if (counts.live == 0) {
      if (FloxIptvIngestionStore.entries.isEmpty) {
        await FloxIptvIngestionStore.loadCachedIntoStoreIfNeeded(
          FloxProfileStorage.activeProfileId,
        );
      }
      if (FloxIptvIngestionStore.entries.isNotEmpty) {
        await _db.seedFromLegacyEntriesIfEmpty(FloxIptvIngestionStore.entries);
        counts = await _db.getCounts();
      }
    }

    // Open straight into cached Live TV immediately with zero blocking sync.
    await _reloadGroupsAndChannels(resetScroll: true);

    if (!mounted) return;
    final hasPopulatedCache = counts.live > 0 || _hasPopulatedLocalCache;
    if (hasPopulatedCache &&
        _db.isSyncing.value &&
        !_userInitiatedSync &&
        !FloxIptvIngestionStore.progressNotifier.value.isUpdating &&
        FloxIptvIngestionStore.isCacheFreshWithin(
          FloxIptvIngestionStore.defaultCacheFreshnessWindow,
        )) {
      _stopActiveSync();
    }

    // Stale-while-revalidate ONLY `get_live_categories` for the active profile
    // in the background (never wiping cached channels/categories on failure).
    if (_activeProfile != null &&
        FloxIptvDatabase.isXtreamSource(_activeProfile!)) {
      unawaited(
        _revalidateActiveProfileCategories(
          _activeProfile!,
          fetchFirstIfEmpty: _channels.isEmpty,
          userInitiated: false,
        ),
      );
    }

    if (widget.initialChannel != null && mounted) {
      final target = widget.initialChannel!;
      setState(() {
        _focusedChannel = target;
        if (!_channels.any((c) => c.id == target.id)) {
          _channels = [target, ..._channels];
        }
      });
      await _playChannelInPreview(target);
      return;
    }

    // Optional resume last channel ONLY when user enabled it in Settings (default OFF)
    if (FloxExtendedSettingsStore.iptvResumeLastChannel &&
        _channels.isNotEmpty &&
        !_isExiting) {
      try {
        final prefs = await SharedPreferences.getInstance();
        final rawLastId = prefs.get(_prefLastChannelIdKey);
        final lastId = rawLastId is String ? rawLastId : '';
        final target = _channels.firstWhere(
          (c) => c.id == lastId,
          orElse: () => _channels.first,
        );
        if (mounted && !_isExiting) {
          await _playChannelInPreview(target);
          if (FloxExtendedSettingsStore.iptvResumeFullscreen &&
              mounted &&
              !_isExiting) {
            await _expandToFullscreen(target);
          }
        }
      } catch (e) {
        debugPrint('[LiveTV] resume last channel warning: $e');
      }
    }
  }

  Future<void> _hydrateSportsLazyCategoriesIfNeeded(
    IptvPlaylistSource profile,
  ) async {
    if (_lazyCategories.isEmpty) return;
    final loadedGroupCounts = <String, int>{
      for (final g in _groups) g.name.trim().toLowerCase(): g.count,
    };
    const catHints = <String>[
      'sport',
      'cricket',
      'willow',
      'espn',
      'fox',
      'sky',
      'star',
      'sony',
      'ten',
      'ipl',
      'dazn',
      'bein',
      'ppv',
      'nfl',
      'nba',
    ];
    final toFetch = <({String id, String name, int count})>[];
    for (final cat in _lazyCategories) {
      if (_hydratedSportsCategoryIds.contains(cat.id)) continue;
      final lower = cat.name.trim().toLowerCase();
      if (lower.isEmpty || lower == 'all' || lower == 'all channels') continue;
      final isSportsCat =
          computeSportsClassification('', cat.name).sportsTags.contains('SPORTS') ||
              catHints.any(lower.contains);
      if (!isSportsCat) continue;
      if ((loadedGroupCounts[lower] ?? 0) > 0) {
        _hydratedSportsCategoryIds.add(cat.id);
        continue;
      }
      toFetch.add(cat);
      if (toFetch.length >= 15) break;
    }
    if (toFetch.isEmpty) return;
    for (var i = 0; i < toFetch.length; i += 4) {
      if (!mounted || _isExiting) return;
      final batch = toFetch.skip(i).take(4).toList();
      await Future.wait([
        for (final c in batch)
          (() async {
            _hydratedSportsCategoryIds.add(c.id);
            await _db.fetchCategoryStreamsLazy(
              profile,
              categoryId: c.id,
              categoryName: c.name,
              force: false,
            );
          })(),
      ]);
    }
  }

  Future<void> _reloadGroupsAndChannels({
    bool resetScroll = true,
    int? requestId,
  }) async {
    if (!mounted || _isExiting) return;
    final reqId = requestId ?? ++_filterRequestId;
    if (_sportsOnly &&
        _activeProfile != null &&
        FloxIptvDatabase.isXtreamSource(_activeProfile!) &&
        _lazyCategories.isNotEmpty) {
      await _hydrateSportsLazyCategoriesIfNeeded(_activeProfile!);
      if (reqId != _filterRequestId || !mounted || _isExiting) return;
    }
    final isCricketQuery = _sportsOnly && _sportsLeague == 'Cricket';
    final effectiveRegion =
        _selectedCountry == 'All Countries' ? 'All Regions' : _selectedCountry;
    if (_verifiedOnly) {
      await VerifiedSportsMatchStore.instance.ensureLoaded();
      if (reqId != _filterRequestId || !mounted || _isExiting) return;
    }
    if (_shouldAggregateAcrossProviders) {
      final aggRes =
          await LiveChannelAggregator.instance.aggregateCascadingChannels(
        preferredProvider: _selectedProvider,
        group: _selectedGroup,
        country: _selectedCountry,
        favoritesOnly: _favoritesOnly,
        sportsOnly: _sportsOnly,
        sportsRegion: effectiveRegion,
        sportsLeague: _sportsLeague,
        search: _searchQuery,
        sortMode: _sortMode,
        hideDeadWhenVerified: _verifiedOnly,
        showUnavailable: _showUnavailableStreams,
        extraFilter: isCricketQuery
            ? (ch) =>
                FloxIptvSportsFilter.matchesCricketChannel(ch) ||
                computeSportsClassification(ch.name, ch.group)
                    .sportsTags
                    .contains('CRICKET')
            : null,
        limitPerQuery: (isCricketQuery || _verifiedOnly) ? 500 : 250,
      );
      if (reqId != _filterRequestId || !mounted || _isExiting) return;
      final metaResults = await Future.wait([
        _db.queryLiveGroups(providerName: _selectedProvider),
        _db.getFavoriteIds('live'),
        _db.queryLiveProviders(),
      ]);
      if (reqId != _filterRequestId || !mounted || _isExiting) return;
      final grp = metaResults[0] as List<FloxGroupCount>;
      final favs = metaResults[1] as Set<String>;
      final provs = metaResults[2] as List<({String providerName, int count})>;

      final combined = _buildTwoTierChannelList(
        primaryName: aggRes.primaryProviderName,
        primary: aggRes.primaryChannels,
        other: aggRes.otherChannels,
      );
      final realChannels = [
        ...aggRes.primaryChannels,
        ...aggRes.otherChannels,
      ];
      final totalVisible = realChannels.length;

      setState(() {
        _isFiltering = false;
        _providers = provs;
        _groups = grp;
        _favoriteIds = favs;
        _isAggregatedMode = true;
        _aggPrimaryName = aggRes.primaryProviderName;
        _aggPrimaryChannels = aggRes.primaryChannels;
        _aggOtherChannels = aggRes.otherChannels;
        _promotedChannelIds = aggRes.promotedChannelIds;
        _deadStreamCount = aggRes.deadChannels.length;
        _channels = combined;
        _totalChannels = totalVisible;
        _suppressedLogoUrls =
            _IptvChannelLogoHelper.computeSuppressedLogoUrls(realChannels);
        _loadingChannels = false;
        _loadingMore = false;
        if (realChannels.isNotEmpty &&
            (_focusedChannel == null ||
                !realChannels.any((c) => c.id == _focusedChannel!.id))) {
          _focusedChannel = realChannels.first;
        }
      });

      if (realChannels.isNotEmpty) {
        unawaited(
          LiveChannelAggregator.instance.probeChannels(
            realChannels,
            maxToProbe: 24,
            allowDuringPlayback: _verifiedOnly,
          ),
        );
      }

      if (resetScroll && _channelScroll.hasClients) {
        _channelScroll.jumpTo(0);
      }
      if (!_initialFocusRequested) {
        _initialFocusRequested = true;
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          if (realChannels.isNotEmpty &&
              _firstChannelFocus.context != null &&
              _firstChannelFocus.canRequestFocus) {
            _firstChannelFocus.requestFocus();
          } else if (_menuButtonFocus.context != null &&
              _menuButtonFocus.canRequestFocus) {
            _menuButtonFocus.requestFocus();
          }
        });
      }
      return;
    }

    final results = await Future.wait([
      _db.queryLiveGroups(providerName: _selectedProvider),
      _db.getFavoriteIds('live'),
      _db.queryLiveChannels(
        group: _selectedGroup,
        providerName: _selectedProvider,
        country: _selectedCountry,
        favoritesOnly: _favoritesOnly,
        sportsOnly: _sportsOnly,
        sportsRegion: effectiveRegion,
        sportsLeague: _sportsLeague,
        search: _searchQuery,
        limit: (isCricketQuery || _verifiedOnly) ? 500 : 120,
        offset: 0,
      ),
      _db.queryLiveProviders(),
    ]);
    if (reqId != _filterRequestId || !mounted || _isExiting) return;
    final grp = results[0] as List<FloxGroupCount>;
    final favs = results[1] as Set<String>;
    final page = results[2] as ({List<IptvChannelEntry> channels, int total});
    final provs = results[3] as List<({String providerName, int count})>;

    var filteredChannels = isCricketQuery
        ? page.channels
            .where((ch) =>
                FloxIptvSportsFilter.matchesCricketChannel(ch) ||
                computeSportsClassification(ch.name, ch.group)
                    .sportsTags
                    .contains('CRICKET'))
            .toList()
        : page.channels;
    if (_verifiedOnly) {
      // Keep verified, slow, pinned, and unverified/checkFailed channels visible
      // while excluding confirmed offline/dead streams, and actively trigger a
      // probe so single-provider mode never collapses to 0 channels before probing.
      final agg = LiveChannelAggregator.instance;
      filteredChannels = filteredChannels
          .where((ch) =>
              _isChannelPinned(ch) ||
              agg.inspectChannel(ch).health != LiveChannelHealth.failed)
          .toList();
      filteredChannels = agg.sortByHealth(
        filteredChannels,
        providerRanks: agg.enabledProviderPriorityRanks(),
        sortMode: _sortMode,
      );
      if (filteredChannels.isNotEmpty) {
        unawaited(
          agg.probeChannels(
            filteredChannels,
            maxToProbe: 24,
            allowDuringPlayback: true,
          ),
        );
      }
      final vCount = filteredChannels
          .where((ch) =>
              agg.inspectChannel(ch).health == LiveChannelHealth.verified)
          .length;
      final cfCount = filteredChannels
          .where((ch) =>
              agg.inspectChannel(ch).probeStatus ==
              SportsProbeStatus.checkFailed)
          .length;
      debugPrint(
        '[SeekrVerified] single-provider filter provider="$_selectedProvider" '
        'visible=${filteredChannels.length} verified=$vCount checkFailed=$cfCount',
      );
    }
    final filteredTotal =
        (isCricketQuery || _verifiedOnly) ? filteredChannels.length : page.total;
    debugPrint(
      '[LiveTVFilter] provider="$_selectedProvider" group="$_selectedGroup" '
      'country="$_selectedCountry" sports=$_sportsOnly league="$_sportsLeague" '
      'fav=$_favoritesOnly verified=$_verifiedOnly search="$_searchQuery" '
      'matched=${filteredChannels.length}/$filteredTotal',
    );

    setState(() {
      _isFiltering = false;
      _isAggregatedMode = false;
      _aggPrimaryChannels = const [];
      _aggOtherChannels = const [];
      _promotedChannelIds = const {};
      _deadStreamCount = 0;
      _providers = provs;
      final isConfiguredProfile = _selectedProvider == _activeProfile?.name ||
          FloxSettingsStore.iptvSources
              .any((s) => s.isEnabled && s.name == _selectedProvider);
      if (_selectedProvider != 'All' &&
          !isConfiguredProfile &&
          !provs.any((p) => p.providerName == _selectedProvider)) {
        _selectedProvider = 'All';
      }
      _groups = grp;
      _favoriteIds = favs;
      _channels = filteredChannels;
      _totalChannels = filteredTotal;
      _suppressedLogoUrls = _IptvChannelLogoHelper.computeSuppressedLogoUrls(_channels);
      _loadingChannels = false;
      _loadingMore = false;
      if (_channels.isNotEmpty &&
          (_focusedChannel == null ||
              !_channels.any((c) => c.id == _focusedChannel!.id))) {
        _focusedChannel = _channels.first;
      }
    });
    if (resetScroll && _channelScroll.hasClients) {
      _channelScroll.jumpTo(0);
    }
    if (!_initialFocusRequested) {
      _initialFocusRequested = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        if (_channels.isNotEmpty &&
            _firstChannelFocus.context != null &&
            _firstChannelFocus.canRequestFocus) {
          _firstChannelFocus.requestFocus();
        } else if (_menuButtonFocus.context != null &&
            _menuButtonFocus.canRequestFocus) {
          _menuButtonFocus.requestFocus();
        }
      });
    }
  }

  Future<void> _loadMoreChannels() async {
    if (_isAggregatedMode ||
        !mounted ||
        _isExiting ||
        _loadingMore ||
        _channels.length >= _totalChannels) {
      return;
    }
    setState(() => _loadingMore = true);
    final isCricketQuery = _sportsOnly && _sportsLeague == 'Cricket';
    final effectiveRegion =
        _selectedCountry == 'All Countries' ? 'All Regions' : _selectedCountry;
    final page = await _db.queryLiveChannels(
      group: _selectedGroup,
      providerName: _selectedProvider,
      country: _selectedCountry,
      favoritesOnly: _favoritesOnly,
      sportsOnly: _sportsOnly,
      sportsRegion: effectiveRegion,
      sportsLeague: _sportsLeague,
      search: _searchQuery,
      limit: isCricketQuery ? 500 : 120,
      offset: _channels.length,
    );
    if (!mounted || _isExiting) return;
    var nextChannels = isCricketQuery
        ? page.channels
            .where((ch) => FloxIptvSportsFilter.matchesCricketChannel(ch))
            .toList()
        : page.channels;
    if (_verifiedOnly) {
      final agg = LiveChannelAggregator.instance;
      nextChannels = nextChannels
          .where((ch) =>
              _isChannelPinned(ch) ||
              agg.inspectChannel(ch).health != LiveChannelHealth.failed)
          .toList();
    }
    setState(() {
      _channels = [..._channels, ...nextChannels];
      _totalChannels =
          (isCricketQuery || _verifiedOnly) ? _channels.length : page.total;
      _suppressedLogoUrls = _IptvChannelLogoHelper.computeSuppressedLogoUrls(_channels);
      _loadingMore = false;
    });
  }

  bool _isChannelPinned(IptvChannelEntry ch) {
    final normProv =
        SportsChannelMatcher.sanitizeProviderLabel(ch.sourceName).toLowerCase();
    final normTitle = SportsChannelMatcher.normalize(ch.name);
    for (final entry in VerifiedSportsMatchStore.instance.entries) {
      if (entry.channelId.isNotEmpty && entry.channelId == ch.id) {
        return true;
      }
      final savedProv = SportsChannelMatcher.sanitizeProviderLabel(
        entry.providerName,
      ).toLowerCase();
      final savedTitle = SportsChannelMatcher.normalize(entry.channelTitle);
      if (normProv == savedProv &&
          normTitle.isNotEmpty &&
          normTitle == savedTitle) {
        return true;
      }
    }
    return false;
  }

  Future<void> _playChannelInPreview(IptvChannelEntry ch) async {
    unawaited(FloxPlayerService.recordExitBreadcrumb('iptv_channel_switch'));
    setState(() {
      _previewClosing = true;
      _previewChannel = ch;
      _focusedChannel = ch;
    });

    // Persist last watched & recent channel history cleanly
    unawaited(
      SharedPreferences.getInstance().then((prefs) => prefs.setString(_prefLastChannelIdKey, ch.id)),
    );
    unawaited(
      _db.upsertWatchHistory(
        itemId: ch.id,
        kind: 'live',
        title: ch.name,
        subtitle: ch.group,
        poster: ch.backdropUrl,
        streamUrl: ch.streamUrl,
        positionMs: 0,
        durationMs: 0,
        watched: false,
      ),
    );

    final headers = FloxPlayerService.buildPlaybackHeaders(
      customHeader: ch.customHeader,
    );
    await _player.safeStopAndRelease();
    if (!mounted || _isExiting) return;
    setState(() => _previewClosing = false);
    await _player.openStream(
      rawUrl: ch.streamUrl,
      ownerId: _previewOwnerId,
      channelId: ch.id,
      isLive: true,
      headers: headers,
      customHeader: ch.customHeader,
      autoPlay: true,
      initialVolume: _previewMuted ? 0.0 : 1.0,
    );
  }

  Future<void> _onChannelActivated(IptvChannelEntry ch) async {
    if (_previewChannel?.id == ch.id &&
        _player.canPromoteActiveStream(url: ch.streamUrl, channelId: ch.id)) {
      await _expandToFullscreen(ch);
      return;
    }
    await _playChannelInPreview(ch);
  }

  Future<void> _expandToFullscreen(IptvChannelEntry ch) async {
    if (_isExiting) return;
    unawaited(FloxPlayerService.recordExitBreadcrumb('iptv_fullscreen_push'));
    setState(() => _previewClosing = true);
    await _player.safeStopAndRelease();
    if (!mounted) return;

    _lastFocusedChannelId = ch.id;
    final restoreChannelId = ch.id;
    _isFullscreenPushed = true;
    final queueUrls = [for (final c in _channels) c.streamUrl];
    final queueIds = [for (final c in _channels) c.id];
    final queueTitles = [for (final c in _channels) c.name];
    final queueSubs = [for (final c in _channels) c.currentProgram];

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FloxPlayerScreen(
          title: ch.name,
          subtitle: ch.currentProgram,
          streamUrl: ch.streamUrl,
          isLive: true,
          mediaId: ch.id,
          mediaType: 'iptv',
          channelQueue: queueUrls,
          channelIds: queueIds,
          channelTitles: queueTitles,
          channelSubtitles: queueSubs,
          customHeader: ch.customHeader,
          httpHeaders: FloxPlayerService.buildPlaybackHeaders(
            customHeader: ch.customHeader,
          ),
          promoteActivePreview: false,
          onChannelIndexChanged: (nextIdx) {
            if (nextIdx >= 0 && nextIdx < _channels.length && mounted) {
              final switched = _channels[nextIdx];
              _lastFocusedChannelId = switched.id;
              setState(() {
                _previewChannel = switched;
                _focusedChannel = switched;
              });
            }
          },
        ),
      ),
    );
    final targetChannelId = _previewChannel?.id ??
        _focusedChannel?.id ??
        _lastFocusedChannelId ??
        restoreChannelId;
    _isFullscreenPushed = false;
    unawaited(_stopAndBlankPlayback());
    if (mounted && !_isExiting) {
      _restoreFocusAfterFullscreen(targetChannelId);
    }
  }

  FocusNode _focusNodeForChannel(int idx, String channelId) {
    if (idx == 0) return _firstChannelFocus;
    return _channelRowFocusNodes.putIfAbsent(
      channelId,
      () => FocusNode(debugLabel: 'flox_live_ch_$channelId'),
    );
  }

  void _restoreFocusAfterFullscreen(String? targetChannelId) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _isExiting) return;
      if (targetChannelId != null && targetChannelId.isNotEmpty) {
        final idx = _channels.indexWhere((c) => c.id == targetChannelId);
        if (idx >= 0) {
          final node = idx == 0
              ? _firstChannelFocus
              : _channelRowFocusNodes[targetChannelId];
          if (node != null && node.context != null && node.canRequestFocus) {
            node.requestFocus();
            Scrollable.ensureVisible(
              node.context!,
              alignment: 0.45,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
            );
            return;
          }
        }
      }
      if (_focusNodeSafe(_firstChannelFocus)) {
        if (_firstChannelFocus.context != null) {
          Scrollable.ensureVisible(
            _firstChannelFocus.context!,
            alignment: 0.0,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
          );
        }
        return;
      }
      if (_focusNodeSafe(_categoryChipFocus)) return;
      _focusNodeSafe(_menuButtonFocus);
    });
  }

  Future<void> _openMultiview() async {
    if (_isExiting) return;
    final initialCh =
        _previewChannel ?? _focusedChannel ?? _channels.firstOrNull;
    setState(() => _previewClosing = true);
    await _player.safeStopAndRelease();
    if (!mounted) return;

    _isFullscreenPushed = true;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FloxMultiviewScreen(
          initialPrimary: initialCh,
          availableChannels: _channels,
          sourceLabel: 'OmiaTV LIVE',
        ),
      ),
    );
    _isFullscreenPushed = false;
    unawaited(_stopAndBlankPlayback());
    if (mounted &&
        !_isExiting &&
        _multiviewFocusNode.context != null &&
        _multiviewFocusNode.canRequestFocus) {
      _multiviewFocusNode.requestFocus();
    }
  }

  Future<void> _showChannelContextMenu(IptvChannelEntry ch) async {
    final isFav = _favoriteIds.contains(ch.id);
    await showDialog<void>(
      context: context,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF101828),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: _accentCyan.withValues(alpha: 0.45)),
        ),
        title: Text(
          cleanChannelDisplayName(
            ch.name,
            group: ch.group,
            sourceName: ch.sourceName,
          ),
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: const Icon(Icons.play_arrow, color: _accentCyan),
              title: const Text('Play in Full Screen',
                  style: TextStyle(color: Colors.white)),
              onTap: () {
                Navigator.pop(ctx);
                _expandToFullscreen(ch);
              },
            ),
            ListTile(
              leading: Icon(
                isFav ? Icons.star : Icons.star_outline,
                color: _accentPink,
              ),
              title: Text(
                isFav ? 'Remove from Favorites' : 'Add to Favorites',
                style: const TextStyle(color: Colors.white),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                await _db.toggleFavorite(
                  itemId: ch.id,
                  kind: 'live',
                  name: ch.name,
                  groupName: ch.group,
                  logo: ch.backdropUrl,
                );
                await _reloadGroupsAndChannels(resetScroll: false);
              },
            ),
          ],
        ),
      ),
    );
  }

  Future<void> _toggleChannelFavorite(IptvChannelEntry ch) async {
    await _db.toggleFavorite(
      itemId: ch.id,
      kind: 'live',
      name: ch.name,
      groupName: ch.group,
      logo: ch.backdropUrl,
    );
    await _reloadGroupsAndChannels(resetScroll: false);
  }

  bool _focusNodeSafe(FocusNode node) {
    if (mounted && node.context != null && node.canRequestFocus) {
      node.requestFocus();
      return true;
    }
    return false;
  }

  bool _focusNodeWithScroll(FocusNode node, {double alignment = 0.5}) {
    if (!_focusNodeSafe(node)) return false;
    final ctx = node.context;
    if (ctx != null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (ctx.mounted) {
          Scrollable.ensureVisible(
            ctx,
            alignment: alignment,
            duration: const Duration(milliseconds: 120),
            curve: Curves.easeOut,
          );
        }
      });
    }
    return true;
  }

  List<FocusNode> get _topHeaderFocusNodes => [
        _menuButtonFocus,
        _homeMenuBackFocus,
        _searchFocusNode,
        _multiviewFocusNode,
        _syncFocusNode,
        _omAiFocusNode,
        _avatarFocusNode,
      ];

  bool get _showCategoryChip =>
      _buildAvailableCategoryItems(_groups).isNotEmpty ||
      _selectedGroup != 'All';

  List<FocusNode> get _filterPillFocusNodes => [
        _providersChipFocus,
        _allChannelsChipFocus,
        _favoritesChipFocus,
        _verifiedChipFocus,
        _sortChipFocus,
        if (_showCategoryChip) _categoryChipFocus,
        _countryChipFocus,
        _sportsChipFocus,
        _ratingsChipFocus,
        _fontSizeChipFocus,
      ];

  int get _activeRegionIndex {
    if (_selectedCountry == 'All Countries') return 0;
    final idx = FloxIptvSportsFilter.regionOptions.indexOf(_selectedCountry);
    return idx >= 0 ? idx : 0;
  }

  int get _activeSportIndex {
    final idx = FloxIptvSportsFilter.sportOptions.indexOf(_sportsLeague);
    return idx >= 0 ? idx : 0;
  }

  int get _firstFocusableChannelIndex {
    for (var i = 0; i < _channels.length; i++) {
      if (!isChannelSeparatorHeader(_channels[i])) return i;
    }
    return -1;
  }

  void _focusActiveRow1Pill() {
    final candidates = <FocusNode>[
      if (_lastFocusedRow1Node != null) _lastFocusedRow1Node!,
      if (_sportsOnly) _sportsChipFocus,
      if (_favoritesOnly) _favoritesChipFocus,
      if (_verifiedOnly) _verifiedChipFocus,
      _allChannelsChipFocus,
      ..._filterPillFocusNodes,
      ..._topHeaderFocusNodes,
    ];
    for (final node in candidates) {
      if (_focusNodeWithScroll(node, alignment: 0.5)) return;
    }
  }

  bool _focusSportsRegionRow() {
    if (!_sportsOnly || _sportsRegionNodes.isEmpty) return false;
    final idx = _activeRegionIndex.clamp(0, _sportsRegionNodes.length - 1);
    return _focusNodeWithScroll(_sportsRegionNodes[idx], alignment: 0.5);
  }

  bool _focusSportsSportRow() {
    if (!_sportsOnly || _sportsSportNodes.isEmpty) return false;
    final idx = _activeSportIndex.clamp(0, _sportsSportNodes.length - 1);
    return _focusNodeWithScroll(_sportsSportNodes[idx], alignment: 0.5);
  }

  void _focusTopHeaderFromFilterRow() {
    for (final node in _topHeaderFocusNodes) {
      if (_focusNodeWithScroll(node, alignment: 0.5)) return;
    }
  }

  void _focusFilterRowFromTopRow() {
    for (final node in _filterPillFocusNodes) {
      if (_focusNodeWithScroll(node, alignment: 0.5)) return;
    }
    _focusContentFromFilterRow();
  }

  void _focusContentFromFilterRow() {
    if (_sportsOnly) {
      if (_focusSportsRegionRow()) return;
      if (_focusSportsSportRow()) return;
    }
    _focusFirstChannelCard();
  }

  void _focusFirstChannelCard() {
    if (_channels.isNotEmpty) {
      final firstIdx = _firstFocusableChannelIndex;
      bool tryFocusFirst() {
        if (firstIdx == 0 &&
            _focusNodeWithScroll(_firstChannelFocus, alignment: 0.0)) {
          return true;
        }
        if (firstIdx >= 0 && firstIdx < _channels.length) {
          final targetId = _channels[firstIdx].id;
          final node = firstIdx == 0
              ? _firstChannelFocus
              : _channelRowFocusNodes[targetId];
          if (node != null && _focusNodeWithScroll(node, alignment: 0.0)) {
            return true;
          }
        }
        if (_focusNodeWithScroll(_firstChannelFocus, alignment: 0.0)) {
          return true;
        }
        for (final node in _channelRowFocusNodes.values) {
          if (_focusNodeWithScroll(node, alignment: 0.0)) return true;
        }
        return false;
      }

      if (_channelScroll.hasClients && _channelScroll.offset > 0) {
        _channelScroll.jumpTo(0);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          tryFocusFirst();
        });
        return;
      }
      if (tryFocusFirst()) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        tryFocusFirst();
      });
      return;
    }
    _focusNodeWithScroll(_emptyActionFocus, alignment: 0.5);
  }

  void _focusAboveChannelList() {
    if (_sportsOnly) {
      if (_focusSportsSportRow()) return;
      if (_focusSportsRegionRow()) return;
    }
    _focusActiveRow1Pill();
  }

  KeyEventResult _handleTopHeaderKey(
    List<FocusNode> nodes,
    int index,
    KeyEvent event,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowUp) {
      // Clamp strictly on the top header row — never drop cursor.
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (index > 0) {
        _focusNodeWithScroll(nodes[index - 1], alignment: 0.5);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (index + 1 < nodes.length) {
        _focusNodeWithScroll(nodes[index + 1], alignment: 0.5);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _focusFilterRowFromTopRow();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleFilterRowKey(
    List<FocusNode> nodes,
    int index,
    KeyEvent event,
  ) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.arrowLeft) {
      if (index > 0) {
        _focusNodeWithScroll(nodes[index - 1], alignment: 0.5);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      if (index + 1 < nodes.length) {
        _focusNodeWithScroll(nodes[index + 1], alignment: 0.5);
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _focusTopHeaderFromFilterRow();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (index >= 0 && index < nodes.length) {
        _lastFocusedRow1Node = nodes[index];
      }
      _focusContentFromFilterRow();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleSportsRegionKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final nodes = _sportsRegionNodes;
    if (key == LogicalKeyboardKey.arrowLeft) {
      final prev = (index - 1).clamp(0, nodes.length - 1);
      if (prev != index) {
        _focusNodeWithScroll(nodes[prev], alignment: 0.5);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final next = (index + 1).clamp(0, nodes.length - 1);
      if (next != index) {
        _focusNodeWithScroll(nodes[next], alignment: 0.5);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      _focusActiveRow1Pill();
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      if (!_focusSportsSportRow()) {
        _focusFirstChannelCard();
      }
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleSportsSportKey(int index, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    final nodes = _sportsSportNodes;
    if (key == LogicalKeyboardKey.arrowLeft) {
      final prev = (index - 1).clamp(0, nodes.length - 1);
      if (prev != index) {
        _focusNodeWithScroll(nodes[prev], alignment: 0.5);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowRight) {
      final next = (index + 1).clamp(0, nodes.length - 1);
      if (next != index) {
        _focusNodeWithScroll(nodes[next], alignment: 0.5);
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowUp) {
      if (!_focusSportsRegionRow()) {
        _focusActiveRow1Pill();
      }
      return KeyEventResult.handled;
    }
    if (key == LogicalKeyboardKey.arrowDown) {
      _focusFirstChannelCard();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  KeyEventResult _handleEmptyActionKey(KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      _focusAboveChannelList();
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowRight ||
        event.logicalKey == LogicalKeyboardKey.arrowDown) {
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  void _focusTopBarFromChannelList() {
    for (final node in [
      _providersChipFocus,
      _allChannelsChipFocus,
      _sportsChipFocus,
      _menuButtonFocus,
    ]) {
      if (_focusNodeWithScroll(node, alignment: 0.5)) {
        return;
      }
    }
  }

  bool _dismissLiveOverlay() {
    if (_isExiting || _isModalOpen) return true;
    final now = DateTime.now();
    if (_lastModalClosedAt != null &&
        now.difference(_lastModalClosedAt!) <
            const Duration(milliseconds: 400)) {
      return true;
    }
    if (FloxTvBackCoordinator.tryDismissActiveTextInput(context)) {
      return true;
    }
    return false;
  }

  bool _returnLiveToTopBar() {
    final primary = FocusManager.instance.primaryFocus;
    if (primary == null) return false;
    final inHeaderOrFilters = _topHeaderFocusNodes.any((n) => n.hasFocus) ||
        _filterPillFocusNodes.any((n) => n.hasFocus) ||
        _sportsRegionNodes.any((n) => n.hasFocus) ||
        _sportsSportNodes.any((n) => n.hasFocus);
    if (inHeaderOrFilters) return false;
    _focusNodeWithScroll(_menuButtonFocus, alignment: 0.5);
    return true;
  }

  String get _activeCategoryHeading {
    if (_favoritesOnly) return 'Favorites';
    if (_sportsOnly) {
      final parts = ['Sports'];
      if (_selectedCountry != 'All Countries') parts.add(_selectedCountry);
      if (_sportsLeague != 'All Sports') parts.add(_sportsLeague);
      return parts.join(' • ');
    }
    final grp = _selectedGroup == 'All' ? 'All channels' : _selectedGroup;
    if (_selectedCountry != 'All Countries') {
      return '$grp • $_selectedCountry';
    }
    return grp;
  }

  String get _activeCategoryHeadingLabel {
    if (_totalChannels == 0 &&
        _lazyCategories.isNotEmpty &&
        !_loadingLazyCategory &&
        _searchQuery.isEmpty &&
        !_favoritesOnly &&
        !_sportsOnly) {
      final cachedSum =
          _lazyCategories.fold<int>(0, (sum, c) => sum + c.count);
      if (cachedSum > 0) {
        return '$_activeCategoryHeading ($cachedSum cached • ${_lazyCategories.length} categories)';
      }
      return '$_activeCategoryHeading (${_lazyCategories.length} categories • Loaded on demand)';
    }
    return '$_activeCategoryHeading ($_totalChannels)';
  }

  @override
  Widget build(BuildContext context) {
    return TvBackScope(
      canPop: false,
      backDebounce: const Duration(milliseconds: 220),
      onDismissOverlay: _dismissLiveOverlay,
      onReturnToTopBar: _returnLiveToTopBar,
      onBeforePop: _prepareBackExit,
      onPop: widget.onBackToChannels,
      child: Scaffold(
        backgroundColor: _bgDark,
        body: SafeArea(
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                _buildTopBarAndSportsFilters(),
                Expanded(
                  child: _buildTwoFrameLiveLayout(),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Active-profile switcher (1–2 D-pad clicks): lists ALL enabled saved
  /// IPTV profiles (including backup usernames sharing the same server) even
  /// before their channels are downloaded lazily.
  Future<void> _openProviderPicker() async {
    final enabledSources = FloxSettingsStore.sortedIptvSources(
      sortMode: FloxExtendedSettingsStore.iptvPlaylistSortMode,
      enabledOnly: true,
    );
    final countsByName = <String, int>{
      for (final p in _providers) p.providerName: p.count,
    };
    final options = <FloxTvOption<String>>[];

    if (enabledSources.isNotEmpty) {
      for (final s in enabledSources) {
        final cachedCnt = countsByName[s.name] ?? 0;
        final userHint =
            s.username.trim().isNotEmpty ? 'User: ${s.username.trim()}' : s.loginTypeLabel;
        final primaryTag = s.isPrimary ? 'Primary • ' : '';
        final isActive = _activeProfile?.id == s.id;
        options.add(
          FloxTvOption<String>(
            value: 'pl:${s.id}',
            label: isActive
                ? '${s.name} (Active)${cachedCnt > 0 ? ' • $cachedCnt' : ''}'
                : '${s.name}${cachedCnt > 0 ? ' • $cachedCnt' : ''}',
            subtitle: cachedCnt > 0
                ? '$primaryTag$userHint • $cachedCnt cached channels'
                : '$primaryTag$userHint • Loads categories on demand',
          ),
        );
      }
    }

    // Include any synced legacy provider names not already listed.
    for (final p in _providers) {
      if (enabledSources.any((s) => s.name == p.providerName)) continue;
      options.add(
        FloxTvOption<String>(
          value: 'legacy:${p.providerName}',
          label: '${p.providerName} (${p.count})',
          subtitle: '${p.count} cached channels',
        ),
      );
    }

    if (_providers.length > 1) {
      final allTotal = _providers.fold<int>(0, (sum, p) => sum + p.count);
      options.add(
        FloxTvOption<String>(
          value: 'All',
          label: 'All Synced ($allTotal)',
          subtitle: 'Combine channels already cached across profiles',
        ),
      );
    }

    final currentKey = _selectedProvider == 'All'
        ? 'All'
        : (_activeProfile != null &&
                enabledSources.any((s) => s.id == _activeProfile!.id)
            ? 'pl:${_activeProfile!.id}'
            : 'legacy:$_selectedProvider');

    final chosen = await showFloxTvPickerModal<String>(
      context: context,
      title: 'Switch IPTV Profile',
      currentValue: currentKey,
      options: options,
    );
    if (chosen == null || chosen == currentKey || !mounted) return;

    _lazyLoadGen++;
    if (chosen == 'All') {
      setState(() {
        _selectedProvider = 'All';
        _selectedGroup = 'All';
      });
      await _reloadGroupsAndChannels(resetScroll: true);
      return;
    }

    if (chosen.startsWith('pl:')) {
      final targetId = chosen.substring(3);
      final target =
          enabledSources.where((s) => s.id == targetId).firstOrNull;
      if (target == null) return;
      FloxExtendedSettingsStore.iptvActivePlaylistId = target.id;
      unawaited(FloxProfileStorage.saveExtendedSettings());
      final cachedCats = await _db.getCachedLiveCategories(target);
      if (!mounted) return;
      setState(() {
        _activeProfile = target;
        _selectedProvider = target.name;
        _selectedGroup = 'All';
        _favoritesOnly = false;
        _sportsOnly = false;
        _lazyCategories = cachedCats;
        _loadingChannels = true;
      });
      await _reloadGroupsAndChannels(resetScroll: true);
      if (FloxIptvDatabase.isXtreamSource(target)) {
        unawaited(
          _revalidateActiveProfileCategories(
            target,
            fetchFirstIfEmpty: _channels.isEmpty,
            userInitiated: false,
          ),
        );
      }
      return;
    }

    if (chosen.startsWith('legacy:')) {
      final name = chosen.substring(7);
      setState(() {
        _selectedProvider = name;
        _selectedGroup = 'All';
      });
      await _reloadGroupsAndChannels(resetScroll: true);
    }
  }

  Future<void> _openCountryPicker() async {
    const countries = <String>[
      'All Countries',
      'US',
      'UK',
      'India',
      'CA',
      'AU',
      'Global',
    ];
    final options = [
      for (final c in countries)
        FloxTvOption<String>(
          value: c,
          label: c,
          subtitle: c == 'All Countries'
              ? 'Show channels from every country/region'
              : 'Filter Live TV channels to $c',
        ),
    ];
    final chosen = await showFloxTvPickerModal<String>(
      context: context,
      title: 'Select Country / Region',
      currentValue: _selectedCountry,
      options: options,
    );
    if (chosen != null && chosen != _selectedCountry && mounted) {
      setState(() => _selectedCountry = chosen);
      await _reloadGroupsAndChannels(resetScroll: true);
    }
  }

  static const List<String> _presetCategories = <String>[
    'Sports',
    'Entertainment',
    'News',
    'Movies',
    'Kids',
    'Music',
  ];

  bool _isIgnorableGroupName(String raw) {
    final lower = raw.trim().toLowerCase();
    return lower.isEmpty || lower == 'all' || lower == 'all channels';
  }

  List<({String name, int count, bool isPinned, bool isLazy})>
      _buildAvailableCategoryItems(List<FloxGroupCount> groups) {
    final items = <({String name, int count, bool isPinned, bool isLazy})>[];
    final seenLower = <String>{};

    for (final g in groups) {
      final name = g.name.trim();
      if (_isIgnorableGroupName(name) || g.count <= 0) continue;
      final lower = name.toLowerCase();
      if (seenLower.add(lower)) {
        items.add((name: name, count: g.count, isPinned: g.isPinned, isLazy: false));
      }
    }

    for (final lc in _lazyCategories) {
      final name = lc.name.trim();
      if (_isIgnorableGroupName(name)) continue;
      final lower = name.toLowerCase();
      if (seenLower.add(lower)) {
        items.add((name: name, count: lc.count, isPinned: false, isLazy: true));
      }
    }

    final channelGroupCounts = <String, int>{};
    final channelGroupDisplay = <String, String>{};
    for (final ch in _channels) {
      final name = ch.group.trim();
      if (_isIgnorableGroupName(name)) continue;
      final lower = name.toLowerCase();
      channelGroupDisplay.putIfAbsent(lower, () => name);
      channelGroupCounts[lower] = (channelGroupCounts[lower] ?? 0) + 1;
    }
    for (final entry in channelGroupCounts.entries) {
      if (seenLower.add(entry.key)) {
        items.add((
          name: channelGroupDisplay[entry.key]!,
          count: entry.value,
          isPinned: false,
          isLazy: false,
        ));
      }
    }

    for (final preset in _presetCategories) {
      final presetLower = preset.toLowerCase();
      if (seenLower.contains(presetLower)) continue;
      final matchingLoaded = _channels.where((ch) {
        final combined = '${ch.group} ${ch.name}'.toLowerCase();
        return combined.contains(presetLower);
      }).length;
      final matchingInCategories = items.any(
        (it) => it.name.toLowerCase().contains(presetLower),
      );
      if (matchingLoaded > 0 || matchingInCategories) {
        seenLower.add(presetLower);
        items.add((
          name: preset,
          count: matchingLoaded,
          isPinned: false,
          isLazy: false,
        ));
      }
    }

    return items;
  }

  Future<void> _openGroupPicker() async {
    var currentGroups = List<FloxGroupCount>.from(_groups);
    _isModalOpen = true;
    String? chosen;
    try {
      chosen = await showFloxDialogWithFocusRestore<String>(
        context: context,
        barrierDismissible: true,
        returnFocusNode: _categoryChipFocus,
        builder: (dialogCtx) => StatefulBuilder(
          builder: (ctx, setModalState) {
            final available = _buildAvailableCategoryItems(currentGroups);
            final options = <FloxFilterBoxOption<String>>[
              const FloxFilterBoxOption<String>(
                value: 'All',
                label: 'All Categories / Groups',
                subtitle: 'Show all cached live channels in the active profile',
              ),
              for (final item in available)
                FloxFilterBoxOption<String>(
                  value: item.name,
                  label: item.count > 0
                      ? '${item.name} (${item.count})'
                      : item.name,
                  subtitle: item.isLazy
                      ? 'Select to load channels on demand'
                      : item.isPinned
                          ? 'Pinned group • Hold OK to unpin'
                          : 'Filter channels by ${item.name}',
                  trailingIcon: item.isPinned ? Icons.push_pin : null,
                  trailingColor: item.isPinned ? _accentPink : null,
                  onLongPress: item.isLazy
                      ? null
                      : () async {
                          await _db.togglePinnedGroup(item.name, 'live');
                          final refreshed = await _db.queryLiveGroups(
                            providerName: _selectedProvider,
                          );
                          if (!ctx.mounted) return;
                          setModalState(() => currentGroups = refreshed);
                          if (mounted) {
                            setState(() => _groups = refreshed);
                          }
                        },
                ),
            ];
            return FloxFilterBoxDialog<String>(
              title: 'Select Category / Group',
              headerHint: 'OK SELECT • BACK CLOSE',
              currentValue: _selectedGroup,
              options: options,
              onSelected: (value) => Navigator.of(dialogCtx).pop(value),
            );
          },
        ),
      );
    } finally {
      _isModalOpen = false;
      _lastModalClosedAt = DateTime.now();
    }
    if (chosen != null && mounted) {
      final selectedGroup = chosen;
      _lazyLoadGen++;
      setState(() {
        _favoritesOnly = false;
        _sportsOnly = false;
        _selectedGroup = selectedGroup;
      });
      final activeProf = _activeProfile;
      final catId = selectedGroup != 'All' ? _categoryIdForName(selectedGroup) : null;
      if (activeProf != null &&
          catId != null &&
          FloxIptvDatabase.isXtreamSource(activeProf)) {
        await _loadLazyCategoryStreams(
          activeProf,
          categoryId: catId,
          categoryName: selectedGroup,
          force: false,
        );
      } else {
        await _reloadGroupsAndChannels(resetScroll: true);
      }
    }
  }

  void _openLiveTvOmAiOverlay() {
    unawaited(
      showOmAiOverlay(
        context: context,
        currentScreenContext: OmAiScreenContext.liveTv,
        activeProfileId: FloxProfileStorage.activeProfileId,
        returnFocusNode: _omAiFocusNode,
        onAction: (action) {
          if (!mounted) return;
          switch (action.kind) {
            case OmAiAction.kindLanguage:
              setState(() {
                _selectedCountry = 'All Countries';
                _searchQuery = action.value;
                _searchCtrl.text = action.value;
                if (action.secondaryValue != null &&
                    action.secondaryValue!.isNotEmpty) {
                  _sportsOnly =
                      action.secondaryValue!.toLowerCase() == 'sports';
                }
              });
              unawaited(_reloadGroupsAndChannels(resetScroll: true));
            case OmAiAction.kindCategory:
              final isSports = action.value.toLowerCase() == 'sports';
              setState(() {
                _favoritesOnly = false;
                _sportsOnly = isSports;
                _selectedGroup = isSports ? 'Sports' : action.value;
                if (action.secondaryValue != null &&
                    action.secondaryValue!.isNotEmpty) {
                  _searchQuery = action.secondaryValue!;
                  _searchCtrl.text = action.secondaryValue!;
                }
              });
              unawaited(_reloadGroupsAndChannels(resetScroll: true));
            case OmAiAction.kindSearch:
              setState(() {
                _searchQuery = action.value;
                _searchCtrl.text = action.value;
              });
              unawaited(_reloadGroupsAndChannels(resetScroll: true));
            case OmAiAction.kindSurpriseMe:
              if (_channels.isNotEmpty) {
                unawaited(_expandToFullscreen(_channels.first));
              }
            case OmAiAction.kindToggleVerified:
              setState(() => _verifiedOnly = !_verifiedOnly);
              unawaited(_reloadGroupsAndChannels(resetScroll: true));
            case OmAiAction.kindOpenProvider:
              _openProviderPicker();
            case OmAiAction.kindOpenRegion:
              _openCountryPicker();
            case OmAiAction.kindOpenRatings:
              unawaited(
                FloxRatingsFilterChip.openPicker(
                  context,
                  onChanged: () =>
                      unawaited(_reloadGroupsAndChannels(resetScroll: true)),
                ),
              );
            case OmAiAction.kindOpenTextSize:
              unawaited(FloxFontSizeFilterChip.openPicker(context));
            case OmAiAction.kindResetFilters:
              setState(() {
                _searchQuery = '';
                _searchCtrl.clear();
                _favoritesOnly = false;
                _verifiedOnly = false;
                _sportsOnly = false;
                _selectedGroup = 'All';
                _selectedCountry = 'All Countries';
              });
              unawaited(_reloadGroupsAndChannels(resetScroll: true));
          }
        },
      ),
    );
  }

  Widget _buildTopBarAndSportsFilters() {
    final allProviderTotal =
        _providers.fold<int>(0, (sum, p) => sum + p.count);
    final activeProviderCount = _selectedProvider == 'All'
        ? allProviderTotal
        : _providers
                .where((p) => p.providerName == _selectedProvider)
                .map((p) => p.count)
                .firstOrNull ??
            _totalChannels;
    final providerPillLabel = _selectedProvider == 'All'
        ? 'Profile: All ($allProviderTotal)'
        : activeProviderCount > 0
            ? 'Profile: $_selectedProvider ($activeProviderCount)'
            : 'Profile: $_selectedProvider';
    final groupPillLabel = _selectedGroup == 'All'
        ? 'Category: All'
        : _selectedGroup;

    final topNodes = _topHeaderFocusNodes;
    final showCategoryChip = _showCategoryChip;
    final filterNodes = _filterPillFocusNodes;
    int filterIdx(FocusNode node) => filterNodes.indexOf(node);

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      decoration: BoxDecoration(
        color: _paneDark,
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
        ),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          FocusScope(
            node: _topRowScopeNode,
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: Focus(
                canRequestFocus: false,
                onKeyEvent: (_, event) {
                  if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                      event.logicalKey == LogicalKeyboardKey.arrowUp) {
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: Row(
                  children: [
                    FloxInnerBackHomeHeader(
                      backFocusNode: _menuButtonFocus,
                      homeFocusNode: _homeMenuBackFocus,
                      onBack: () => unawaited(_handleBackExit()),
                      onHome: () {
                        if (widget.onBackToChannels != null) {
                          widget.onBackToChannels!();
                        } else {
                          Navigator.of(context)
                              .popUntil((route) => route.isFirst);
                        }
                      },
                      onMoveLeft: () {},
                      onMoveRight: () =>
                          _focusNodeWithScroll(_searchFocusNode, alignment: 0.5),
                      onMoveDown: _focusFilterRowFromTopRow,
                    ),
                    const SizedBox(width: 10),
                    Text(
                      'OmiaTV LIVE',
                      style: TextStyle(
                        color: _accentCyan,
                        fontSize: 16,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.4,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        _activeCategoryHeadingLabel,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    FloxSearchBar(
                      width: 220,
                      height: 36,
                      controller: _searchCtrl,
                      focusNode: _searchFocusNode,
                      hintText: 'Filter live channels...',
                      accentColor: _accentCyan,
                      onMoveUp: () {},
                      onMoveLeft: () => _focusNodeWithScroll(
                        _homeMenuBackFocus,
                        alignment: 0.5,
                      ),
                      onMoveRight: () => _focusNodeWithScroll(
                        _multiviewFocusNode,
                        alignment: 0.5,
                      ),
                      onMoveDown: _focusFilterRowFromTopRow,
                      onChanged: (v) {
                        _searchQuery = v.trim();
                        _searchDebounceTimer?.cancel();
                        _searchDebounceTimer = Timer(
                          const Duration(milliseconds: 180),
                          () {
                            if (mounted) {
                              _triggerFilterReload(resetScroll: true);
                            }
                          },
                        );
                      },
                      onSubmitted: (v) {
                        _searchDebounceTimer?.cancel();
                        _searchQuery = v.trim();
                        _triggerFilterReload(resetScroll: true);
                      },
                      onClear: () {
                        _searchQuery = '';
                        unawaited(_reloadGroupsAndChannels(resetScroll: true));
                      },
                    ),
                    const SizedBox(width: 8),
                    _LiveChipPill(
                      focusNode: _multiviewFocusNode,
                      icon: Icons.view_column_rounded,
                      label: 'Multiview',
                      selected: false,
                      accentColor: _accentCyan,
                      onKeyEvent: (_, event) =>
                          _handleTopHeaderKey(topNodes, 3, event),
                      onPressed: _openMultiview,
                    ),
                    const SizedBox(width: 8),
                    ValueListenableBuilder<bool>(
                      valueListenable: _db.isSyncing,
                      builder: (context, syncing, _) {
                        final activeSync = _refreshingLazyCategories ||
                            _loadingLazyCategory ||
                            (syncing &&
                                !_syncBannerDismissed &&
                                !FloxIptvIngestionStore.stopRequested &&
                                (_userInitiatedSync ||
                                    !_hasPopulatedLocalCache));
                        return _LiveChipPill(
                          focusNode: _syncFocusNode,
                          icon: activeSync ? Icons.sync : Icons.refresh,
                          label: activeSync ? 'Reloading…' : 'Reload Playlist',
                          selected: activeSync,
                          onKeyEvent: (_, event) =>
                              _handleTopHeaderKey(topNodes, 4, event),
                          onPressed: activeSync
                              ? _stopActiveSync
                              : _startManualPlaylistRefresh,
                        );
                      },
                    ),
                    const SizedBox(width: 10),
                    OmAiOrbPillButton(
                      focusNode: _omAiFocusNode,
                      height: 36,
                      onTap: _openLiveTvOmAiOverlay,
                      onMoveUp: () {},
                      onMoveLeft: () => _focusNodeWithScroll(
                        _syncFocusNode,
                        alignment: 0.5,
                      ),
                      onMoveRight: () => _focusNodeWithScroll(
                        _avatarFocusNode,
                        alignment: 0.5,
                      ),
                      onMoveDown: _focusFilterRowFromTopRow,
                    ),
                    const SizedBox(width: 8),
                    OmAiProfileAvatarButton(
                      focusNode: _avatarFocusNode,
                      size: 36,
                      onMoveUp: () {},
                      onMoveLeft: () => _focusNodeWithScroll(
                        _omAiFocusNode,
                        alignment: 0.5,
                      ),
                      onMoveRight: () {},
                      onMoveDown: _focusFilterRowFromTopRow,
                    ),
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          FocusScope(
            node: _filterRowScopeNode,
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                clipBehavior: Clip.none,
                child: Row(
                  children: [
                    _LiveChipPill(
                      focusNode: _providersChipFocus,
                      icon: Icons.dns_outlined,
                      label: providerPillLabel,
                      selected: _selectedProvider != 'All',
                      onKeyEvent: (_, event) => _handleFilterRowKey(
                        filterNodes,
                        filterIdx(_providersChipFocus),
                        event,
                      ),
                      onPressed: _openProviderPicker,
                    ),
                    const SizedBox(width: 8),
                    _LiveChipPill(
                      focusNode: _allChannelsChipFocus,
                      icon: Icons.live_tv_outlined,
                      label: 'All channels',
                      selected: !_favoritesOnly &&
                          !_verifiedOnly &&
                          !_sportsOnly &&
                          _selectedGroup == 'All',
                      onKeyEvent: (_, event) => _handleFilterRowKey(
                        filterNodes,
                        filterIdx(_allChannelsChipFocus),
                        event,
                      ),
                      onPressed: () {
                        setState(() {
                          _favoritesOnly = false;
                          _verifiedOnly = false;
                          _sportsOnly = false;
                          _selectedGroup = 'All';
                        });
                        _triggerFilterReload(resetScroll: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    _LiveChipPill(
                      focusNode: _favoritesChipFocus,
                      icon: Icons.star,
                      label: _favoriteIds.isNotEmpty
                          ? 'Favourites (${_favoriteIds.length})'
                          : 'Favourites',
                      selected: _favoritesOnly,
                      onKeyEvent: (_, event) => _handleFilterRowKey(
                        filterNodes,
                        filterIdx(_favoritesChipFocus),
                        event,
                      ),
                      onPressed: () {
                        setState(() {
                          _favoritesOnly = !_favoritesOnly;
                          if (_favoritesOnly) {
                            _sportsOnly = false;
                            _selectedGroup = 'Favorites';
                          } else {
                            _selectedGroup = 'All';
                          }
                        });
                        _triggerFilterReload(resetScroll: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    _LiveChipPill(
                      focusNode: _verifiedChipFocus,
                      icon: Icons.verified_rounded,
                      label: 'Verified Only',
                      selected: _verifiedOnly,
                      onKeyEvent: (_, event) => _handleFilterRowKey(
                        filterNodes,
                        filterIdx(_verifiedChipFocus),
                        event,
                      ),
                      onPressed: () {
                        setState(() {
                          _verifiedOnly = !_verifiedOnly;
                        });
                        _triggerFilterReload(resetScroll: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    _LiveChipPill(
                      focusNode: _sortChipFocus,
                      icon: Icons.sort_rounded,
                      label: _sortMode == LiveSortMode.bestQuality
                          ? 'Best Quality'
                          : 'Provider Order',
                      selected: _sortMode == LiveSortMode.bestQuality,
                      onKeyEvent: (_, event) => _handleFilterRowKey(
                        filterNodes,
                        filterIdx(_sortChipFocus),
                        event,
                      ),
                      onPressed: () {
                        setState(() {
                          _sortMode = _sortMode == LiveSortMode.bestQuality
                              ? LiveSortMode.providerOrder
                              : LiveSortMode.bestQuality;
                        });
                        _triggerFilterReload(resetScroll: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    if (showCategoryChip) ...[
                      _LiveChipPill(
                        focusNode: _categoryChipFocus,
                        icon: Icons.category_outlined,
                        label: groupPillLabel,
                        selected: !_favoritesOnly &&
                            !_sportsOnly &&
                            _selectedGroup != 'All',
                        onKeyEvent: (_, event) => _handleFilterRowKey(
                          filterNodes,
                          filterIdx(_categoryChipFocus),
                          event,
                        ),
                        onPressed: _openGroupPicker,
                      ),
                      const SizedBox(width: 8),
                    ],
                    _LiveChipPill(
                      focusNode: _countryChipFocus,
                      icon: Icons.public,
                      label: _selectedCountry == 'All Countries'
                          ? 'Country: All'
                          : 'Country: $_selectedCountry',
                      selected: _selectedCountry != 'All Countries',
                      onKeyEvent: (_, event) => _handleFilterRowKey(
                        filterNodes,
                        filterIdx(_countryChipFocus),
                        event,
                      ),
                      onPressed: _openCountryPicker,
                    ),
                    const SizedBox(width: 8),
                    _LiveChipPill(
                      focusNode: _sportsChipFocus,
                      icon: Icons.sports_football,
                      label: 'Sports',
                      selected: _sportsOnly,
                      accentColor: _accentPink,
                      onKeyEvent: (_, event) => _handleFilterRowKey(
                        filterNodes,
                        filterIdx(_sportsChipFocus),
                        event,
                      ),
                      onPressed: () {
                        _lastFocusedRow1Node = _sportsChipFocus;
                        setState(() {
                          _sportsOnly = !_sportsOnly;
                          if (_sportsOnly) {
                            _favoritesOnly = false;
                            _selectedGroup = 'Sports';
                          } else {
                            _selectedGroup = 'All';
                          }
                        });
                        _triggerFilterReload(resetScroll: true);
                      },
                    ),
                    const SizedBox(width: 8),
                    FloxRatingsFilterChip(
                      focusNode: _ratingsChipFocus,
                      height: 32,
                      onMoveLeft: () {
                        final i = filterIdx(_ratingsChipFocus);
                        if (i > 0) {
                          _focusNodeWithScroll(filterNodes[i - 1], alignment: 0.5);
                        }
                      },
                      onMoveRight: () {
                        final i = filterIdx(_ratingsChipFocus);
                        if (i >= 0 && i + 1 < filterNodes.length) {
                          _focusNodeWithScroll(filterNodes[i + 1], alignment: 0.5);
                        }
                      },
                      onMoveUp: _focusTopHeaderFromFilterRow,
                      onMoveDown: () {
                        _lastFocusedRow1Node = _ratingsChipFocus;
                        _focusContentFromFilterRow();
                      },
                      onChanged: () =>
                          _triggerFilterReload(resetScroll: true),
                    ),
                    const SizedBox(width: 8),
                    FloxFontSizeFilterChip(
                      focusNode: _fontSizeChipFocus,
                      height: 32,
                      onMoveLeft: () {
                        final i = filterIdx(_fontSizeChipFocus);
                        if (i > 0) {
                          _focusNodeWithScroll(filterNodes[i - 1], alignment: 0.5);
                        }
                      },
                      onMoveRight: () {},
                      onMoveUp: _focusTopHeaderFromFilterRow,
                      onMoveDown: () {
                        _lastFocusedRow1Node = _fontSizeChipFocus;
                        _focusContentFromFilterRow();
                      },
                    ),
                  ],
                ),
              ),
            ),
          ),
          if (_sportsOnly) ...[
            const SizedBox(height: 6),
            FocusScope(
              node: _sportsRegionScopeNode,
              child: FocusTraversalGroup(
                policy: OrderedTraversalPolicy(),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: Row(
                    children: [
                      for (var i = 0;
                          i < FloxIptvSportsFilter.regionOptions.length;
                          i++) ...[
                        Builder(
                          builder: (_) {
                            final reg = FloxIptvSportsFilter.regionOptions[i];
                            final isAllChip = reg == 'All Regions';
                            final mappedCountry =
                                isAllChip ? 'All Countries' : reg;
                            return FocusTraversalOrder(
                              order: NumericFocusOrder(i.toDouble()),
                              child: _LiveChipPill(
                                focusNode: _sportsRegionNodes[i],
                                label: isAllChip ? 'All' : reg,
                                compact: true,
                                selected: _selectedCountry == mappedCountry,
                                onKeyEvent: (_, event) =>
                                    _handleSportsRegionKey(i, event),
                                onPressed: () {
                                  setState(
                                    () => _selectedCountry = mappedCountry,
                                  );
                                  _triggerFilterReload(resetScroll: true);
                                },
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ),
            ),
            const SizedBox(height: 6),
            FocusScope(
              node: _sportsLeagueScopeNode,
              child: FocusTraversalGroup(
                policy: OrderedTraversalPolicy(),
                child: SingleChildScrollView(
                  scrollDirection: Axis.horizontal,
                  clipBehavior: Clip.none,
                  child: Row(
                    children: [
                      for (var i = 0;
                          i < FloxIptvSportsFilter.sportOptions.length;
                          i++) ...[
                        Builder(
                          builder: (_) {
                            final lg = FloxIptvSportsFilter.sportOptions[i];
                            return FocusTraversalOrder(
                              order: NumericFocusOrder(i.toDouble()),
                              child: _LiveChipPill(
                                focusNode: _sportsSportNodes[i],
                                label: lg,
                                compact: true,
                                accentColor: _accentPink,
                                selected: _sportsLeague == lg,
                                onKeyEvent: (_, event) =>
                                    _handleSportsSportKey(i, event),
                                onPressed: () {
                                  setState(() => _sportsLeague = lg);
                                  _triggerFilterReload(resetScroll: true);
                                },
                              ),
                            );
                          },
                        ),
                        const SizedBox(width: 6),
                      ],
                    ],
                  ),
                ),
              ),
            ),
          ],
        ],
      ),
    );
  }

  /// Live-Only 2-Frame Layout:
  /// Left Frame (42%): Full-height Live Channel List
  /// Right Frame (58%): Full-height Live Stream Preview / Player
  Widget _buildTwoFrameLiveLayout() {
    return Row(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Expanded(
          flex: 42,
          child: _buildChannelListPane(),
        ),
        Container(width: 1, color: Colors.white.withValues(alpha: 0.08)),
        Expanded(
          flex: 58,
          child: _buildPreviewPane(),
        ),
      ],
    );
  }

  Widget _buildNonBlockingSyncBanner(IptvIngestionProgress progress, bool dbSyncing) {
    final foregroundProgressActive =
        progress.isUpdating && !progress.isSilentBackground;
    final allowedToShow = _userInitiatedSync ||
        !_hasPopulatedLocalCache ||
        foregroundProgressActive;
    final active = (progress.isUpdating || dbSyncing) &&
        !progress.isSilentBackground &&
        !_syncBannerDismissed &&
        !FloxIptvIngestionStore.stopRequested &&
        allowedToShow;
    if (!active) return const SizedBox.shrink();
    final stage = progress.phaseLabel.isNotEmpty && progress.phaseLabel != 'Idle'
        ? progress.phaseLabel
        : (_db.syncStatus.value.isNotEmpty ? _db.syncStatus.value : 'Syncing…');
    final meta = progress.etaLabel.isNotEmpty ? ' • ${progress.etaLabel}' : '';
    return Container(
      margin: const EdgeInsets.fromLTRB(10, 8, 10, 4),
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
      decoration: BoxDecoration(
        color: _paneDark,
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: _accentCyan.withValues(alpha: 0.35)),
      ),
      child: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const SizedBox(
                width: 14,
                height: 14,
                child: CircularProgressIndicator(
                  strokeWidth: 2,
                  color: _accentCyan,
                ),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  '$stage$meta',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              _LiveChipPill(
                icon: Icons.stop_rounded,
                label: 'Stop update',
                compact: true,
                accentColor: _accentPink,
                selected: true,
                onPressed: _stopActiveSync,
              ),
            ],
          ),
          const SizedBox(height: 6),
          ClipRRect(
            borderRadius: BorderRadius.circular(4),
            child: LinearProgressIndicator(
              minHeight: 3,
              value: progress.fraction,
              color: _accentCyan,
              backgroundColor: Colors.white12,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChannelListPane() {
    return ValueListenableBuilder<bool>(
      valueListenable: _db.isSyncing,
      builder: (context, syncing, _) {
        return ValueListenableBuilder<IptvIngestionProgress>(
          valueListenable: FloxIptvIngestionStore.progressNotifier,
          builder: (context, progress, _) {
            final banner = _buildNonBlockingSyncBanner(progress, syncing);

            if ((_isFiltering || _loadingChannels || _loadingLazyCategory) &&
                _channels.isEmpty) {
              return Column(
                children: [
                  banner,
                  if (_isFiltering)
                    Container(
                      margin: const EdgeInsets.fromLTRB(10, 10, 10, 4),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0C121E),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _accentCyan.withValues(alpha: 0.3),
                        ),
                      ),
                      child: Row(
                        children: [
                          const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: _accentCyan,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Text(
                              'Filtering $_activeCategoryHeading…',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  Expanded(
                    child: Center(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.2,
                              color: _accentCyan,
                            ),
                          ),
                          if (_loadingLazyCategory) ...[
                            const SizedBox(height: 10),
                            Text(
                              'Loading $_activeCategoryHeading…',
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 13,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                ],
              );
            }

            if (_channels.isEmpty) {
              final totalLoadedChannels =
                  _providers.fold<int>(0, (sum, p) => sum + p.count);
              final isBusyLoading =
                  syncing || _refreshingLazyCategories || _loadingLazyCategory;
              final hasActiveFilter = _sportsOnly ||
                  _favoritesOnly ||
                  _verifiedOnly ||
                  _selectedCountry != 'All Countries' ||
                  _sportsLeague != 'All Sports' ||
                  _searchQuery.trim().isNotEmpty ||
                  (_selectedGroup != 'All' && _selectedGroup != 'All channels');
              return Column(
                children: [
                  banner,
                  Expanded(
                    child: Center(
                      child: Padding(
                        padding: const EdgeInsets.all(24),
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            const Icon(Icons.live_tv_outlined,
                                size: 46, color: Colors.white24),
                            const SizedBox(height: 12),
                            Text(
                              isBusyLoading
                                  ? 'Loading categories for ${_activeProfile?.name ?? 'active profile'}…'
                                  : (hasActiveFilter
                                      ? 'No channels match $_activeCategoryHeading'
                                      : (_lazyCategories.isNotEmpty
                                          ? 'Select a category (${_lazyCategories.length} cached)'
                                          : 'No channels found in $_activeCategoryHeading')),
                              textAlign: TextAlign.center,
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: 15,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (!isBusyLoading) ...[
                              const SizedBox(height: 12),
                              if (!hasActiveFilter && _lazyCategories.isNotEmpty)
                                _LiveChipPill(
                                  focusNode: _emptyActionFocus,
                                  icon: Icons.category_outlined,
                                  label: 'Pick a Category',
                                  selected: true,
                                  onKeyEvent: (_, event) =>
                                      _handleEmptyActionKey(event),
                                  onPressed: _openGroupPicker,
                                )
                              else if (hasActiveFilter || totalLoadedChannels > 0)
                                _LiveChipPill(
                                  focusNode: _emptyActionFocus,
                                  icon: Icons.filter_alt_off_rounded,
                                  label: 'Clear Filters',
                                  selected: true,
                                  onKeyEvent: (_, event) =>
                                      _handleEmptyActionKey(event),
                                  onPressed: () {
                                    _searchCtrl.clear();
                                    setState(() {
                                      _selectedProvider = 'All';
                                      _selectedCountry = 'All Countries';
                                      _selectedGroup = 'All';
                                      _favoritesOnly = false;
                                      _verifiedOnly = false;
                                      _sportsOnly = false;
                                      _sportsLeague = 'All Sports';
                                      _searchQuery = '';
                                    });
                                    unawaited(
                                      _reloadGroupsAndChannels(
                                        resetScroll: true,
                                      ),
                                    );
                                  },
                                )
                              else
                                _LiveChipPill(
                                  focusNode: _emptyActionFocus,
                                  icon: Icons.refresh,
                                  label: 'Reload Playlist',
                                  selected: true,
                                  onKeyEvent: (_, event) =>
                                      _handleEmptyActionKey(event),
                                  onPressed: _startManualPlaylistRefresh,
                                ),
                            ],
                          ],
                        ),
                      ),
                    ),
                  ),
                ],
              );
            }

            final distinctProvidersInView = <String>{
              for (final c in _channels)
                if (c.sourceName.trim().isNotEmpty) c.sourceName.trim(),
            };
            final showProviderPill = _isAggregatedMode ||
                (_selectedProvider == 'All' &&
                    distinctProvidersInView.length > 1);
            final showDeadToggle = _isAggregatedMode &&
                _verifiedOnly &&
                (_deadStreamCount > 0 || _showUnavailableStreams);
            final firstFocusableIdx = _firstFocusableChannelIndex;

            return Column(
              children: [
                banner,
                Expanded(
                  child: ListView.separated(
                    controller: _channelScroll,
                    padding:
                        const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                    itemCount: _channels.length +
                        (_loadingMore ? 1 : 0) +
                        (showDeadToggle ? 1 : 0),
                    separatorBuilder: (_, __) => const SizedBox(height: 5),
                    itemBuilder: (context, idx) {
            if (showDeadToggle && idx == _channels.length) {
              return Padding(
                padding: const EdgeInsets.symmetric(vertical: 4),
                child: _LiveChipPill(
                  focusNode: _showUnavailableFocus,
                  icon: _showUnavailableStreams
                      ? Icons.visibility_off_outlined
                      : Icons.visibility_outlined,
                  label: _showUnavailableStreams
                      ? 'Hide unavailable'
                      : 'Show unavailable ($_deadStreamCount)',
                  selected: _showUnavailableStreams,
                  compact: true,
                  onPressed: () {
                    setState(() {
                      _showUnavailableStreams = !_showUnavailableStreams;
                    });
                    unawaited(_reloadGroupsAndChannels(resetScroll: false));
                  },
                ),
              );
            }
            if (idx >= _channels.length) {
              return const Padding(
                padding: EdgeInsets.all(14),
                child: Center(
                  child: SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(
                        strokeWidth: 2.2, color: _accentCyan),
                  ),
                ),
              );
            }
            final ch = _channels[idx];
            final displayName = cleanChannelDisplayName(
              ch.name,
              group: ch.group,
              sourceName: ch.sourceName,
            );
            if (isChannelSeparatorHeader(ch)) {
              if (displayName.isEmpty) {
                return const SizedBox.shrink();
              }
              return _LiveSectionHeaderRow(title: displayName);
            }
            final resolvedLogo =
                _IptvChannelLogoHelper.resolveLogoUrl(ch, _suppressedLogoUrls);
            final isPreviewingRow = _previewChannel != null &&
                (_previewChannel!.id == ch.id ||
                    (_previewChannel!.streamUrl.isNotEmpty &&
                        _previewChannel!.streamUrl == ch.streamUrl));
            return _LiveChannelRow(
              key: ValueKey('ch_row_${ch.id}'),
              channel: ch,
              displayName: displayName,
              showProviderPill: showProviderPill,
              isAutoPromoted: _promotedChannelIds.contains(ch.id),
              resolvedLogoUrl: resolvedLogo,
              focusNode: _focusNodeForChannel(idx, ch.id),
              isPreviewing: isPreviewingRow,
              playbackStateListenable: isPreviewingRow
                  ? Listenable.merge([
                      _player.isPlaying,
                      _player.isBuffering,
                      _player.errorMessage,
                      _player.activeOwnerId,
                    ])
                  : null,
              isActivelyPlayingCheck: isPreviewingRow
                  ? () =>
                      _player.activeOwnerId.value == _previewOwnerId &&
                      _player.isPlaying.value &&
                      !_player.isBuffering.value &&
                      _player.errorMessage.value == null
                  : null,
              isFavorite: _favoriteIds.contains(ch.id),
              onLeftArrow: _focusTopBarFromChannelList,
              onUpArrow:
                  idx == firstFocusableIdx ? _focusAboveChannelList : null,
              onFocusGained: () {
                _lastFocusedChannelId = ch.id;
                if (_focusedChannel?.id != ch.id) {
                  setState(() => _focusedChannel = ch);
                }
              },
              onToggleFavorite: () => _toggleChannelFavorite(ch),
              onPlayArrowTap: () => _playChannelInPreview(ch),
              onFullscreenTap: () => _expandToFullscreen(ch),
              onRightArrowToPreview: () => _focusNodeSafe(_previewMuteFocus),
              onActivate: () => _onChannelActivated(ch),
                    onLongPress: () => _showChannelContextMenu(ch),
                  );
                },
              ),
            ),
          ],
        );
      },
    );
  },
);
  }

  /// Borderless clean preview frame using FloxPlayerService shared Texture.
  /// Zero player-switcher pills or visual clutter.
  Widget _buildPreviewPane() {
    final active = _previewChannel ?? _focusedChannel;
    return Container(
      color: Colors.black,
      child: GestureDetector(
        behavior: HitTestBehavior.translucent,
        onTap: () {
          if (active != null) {
            _expandToFullscreen(active);
          }
        },
        child: Stack(
          fit: StackFit.expand,
          children: [
            if (_previewChannel != null)
              ValueListenableBuilder<String>(
                valueListenable: _player.activeOwnerId,
                builder: (context, ownerId, _) {
                  return ValueListenableBuilder<String>(
                    valueListenable: _player.activeUrl,
                    builder: (context, activeUrl, __) {
                      final isPreviewActive = !_isExiting &&
                          !_previewClosing &&
                          !_appInBackground &&
                          _previewChannel != null &&
                          ownerId == _previewOwnerId &&
                          activeUrl.trim().isNotEmpty;
                      if (!isPreviewActive) {
                        return const ColoredBox(color: Colors.black);
                      }
                      return Stack(
                        fit: StackFit.expand,
                        children: [
                          RepaintBoundary(
                            child: _player.buildVideoSurface(
                              aspectMode: FloxVideoAspectMode.fit,
                              surfaceKey: ValueKey(
                                'iptv_preview_${_player.currentGeneration}_${_previewChannel!.id}_${_previewChannel!.streamUrl}',
                              ),
                            ),
                          ),
                          ListenableBuilder(
                            listenable: Listenable.merge([
                              _player.firstFrameRendered,
                              _player.errorMessage,
                            ]),
                            builder: (context, _) {
                              final ready =
                                  _player.firstFrameRendered.value &&
                                      _player.errorMessage.value == null;
                              if (ready) return const SizedBox.shrink();
                              return const ColoredBox(color: Colors.black);
                            },
                          ),
                        ],
                      );
                    },
                  );
                },
              )
            else
              Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.live_tv_rounded,
                      size: 46,
                      color: Colors.white.withValues(alpha: 0.25),
                    ),
                    const SizedBox(height: 10),
                    Text(
                      active != null
                          ? 'Press OK or ▶ on ${cleanChannelDisplayName(active.name, group: active.group, sourceName: active.sourceName)} to preview'
                          : 'Select a channel to preview',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 13.5,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),

              // Live Subtitle Cues Overlay in Preview Pane
              if (_previewChannel != null)
                ValueListenableBuilder<List<String>>(
                  valueListenable: _player.activeCues,
                  builder: (context, lines, _) {
                    if (lines.isEmpty) return const SizedBox.shrink();
                    return Positioned(
                      left: 16,
                      right: 16,
                      bottom: 14,
                      child: IgnorePointer(
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 4),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              lines.join('\n'),
                              textAlign: TextAlign.center,
                              maxLines: 3,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                        ),
                      ),
                    );
                  },
                ),

              // Top overlay bar: Channel name/provider (left), Live Clock (center), Actions (right)
              if (_previewChannel != null)
                Positioned(
                  top: 10,
                  left: 12,
                  right: 12,
                  child: Row(
                    crossAxisAlignment: CrossAxisAlignment.center,
                    children: [
                      Expanded(
                        child: Align(
                          alignment: Alignment.centerLeft,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                                horizontal: 10, vertical: 5),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.55),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: _FloxMarqueeText(
                              text: _previewChannel!.sourceName.trim().isNotEmpty
                                  ? '${_previewChannel!.number}  ${cleanChannelDisplayName(_previewChannel!.name, group: _previewChannel!.group, sourceName: _previewChannel!.sourceName)}  •  ${_previewChannel!.sourceName}'
                                  : '${_previewChannel!.number}  ${cleanChannelDisplayName(_previewChannel!.name, group: _previewChannel!.group, sourceName: _previewChannel!.sourceName)}',
                              active: true,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      IgnorePointer(
                        child: LiveClockWidget(
                          compact: true,
                          backgroundColor: Colors.black.withValues(alpha: 0.48),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Padding(
                            padding: const EdgeInsets.only(right: 6),
                            child: _RowActionIconButton(
                              focusNode: _previewMuteFocus,
                              icon: _previewMuted
                                  ? Icons.volume_off_rounded
                                  : Icons.volume_up_rounded,
                              iconColor:
                                  _previewMuted ? _accentPink : Colors.white,
                              active: !_previewMuted,
                              accentColor: _accentCyan,
                              size: 32,
                              tooltip: _previewMuted
                                  ? 'Unmute preview audio'
                                  : 'Mute preview audio',
                              onKeyEvent: (_, event) {
                                if (event is! KeyDownEvent) {
                                  return KeyEventResult.ignored;
                                }
                                if (event.logicalKey ==
                                    LogicalKeyboardKey.arrowLeft) {
                                  _focusNodeSafe(_firstChannelFocus);
                                  return KeyEventResult.handled;
                                }
                                if (event.logicalKey ==
                                    LogicalKeyboardKey.arrowRight) {
                                  _focusNodeSafe(_previewCcFocus);
                                  return KeyEventResult.handled;
                                }
                                if (event.logicalKey ==
                                    LogicalKeyboardKey.arrowUp) {
                                  if (!_focusNodeSafe(_searchFocusNode)) {
                                    _focusNodeSafe(_sportsChipFocus);
                                  }
                                  return KeyEventResult.handled;
                                }
                                if (event.logicalKey ==
                                    LogicalKeyboardKey.arrowDown) {
                                  _focusNodeSafe(_firstChannelFocus);
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              onTap: () {
                                final nextMuted = !_previewMuted;
                                setState(() => _previewMuted = nextMuted);
                                unawaited(
                                  _player.setVolume(nextMuted ? 0.0 : 1.0),
                                );
                              },
                            ),
                          ),
                          ValueListenableBuilder<List<FloxSubtitleTrack>>(
                            valueListenable: _player.subtitleTracks,
                            builder: (context, tracks, _) {
                              final hasTracks = tracks.isNotEmpty;
                              final active =
                                  hasTracks && tracks.any((t) => t.selected);
                              return Padding(
                                padding: const EdgeInsets.only(right: 6),
                                child: _RowActionIconButton(
                                  focusNode: _previewCcFocus,
                                  icon: active
                                      ? Icons.closed_caption_rounded
                                      : Icons.closed_caption_off_rounded,
                                  iconColor: !hasTracks
                                      ? Colors.white54
                                      : active
                                          ? _accentCyan
                                          : Colors.white,
                                  active: active,
                                  accentColor: _accentCyan,
                                  size: 32,
                                  tooltip: !hasTracks
                                      ? 'Subtitles unavailable'
                                      : active
                                          ? 'Subtitles On (tap to turn off)'
                                          : 'Subtitles Off (tap to enable)',
                                  onKeyEvent: (_, event) {
                                    if (event is! KeyDownEvent) {
                                      return KeyEventResult.ignored;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowLeft) {
                                      _focusNodeSafe(_previewMuteFocus);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowRight) {
                                      _focusNodeSafe(_previewFavFocus);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowUp) {
                                      if (!_focusNodeSafe(_searchFocusNode)) {
                                        _focusNodeSafe(_sportsChipFocus);
                                      }
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown) {
                                      _focusNodeSafe(_firstChannelFocus);
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                  onTap: () {
                                    if (!hasTracks) {
                                      if (mounted) {
                                        ScaffoldMessenger.of(context)
                                          ..hideCurrentSnackBar()
                                          ..showSnackBar(
                                            const SnackBar(
                                              content: ExcludeFocus(
                                                child: IgnorePointer(
                                                  child: Text(
                                                    'No subtitle tracks available',
                                                  ),
                                                ),
                                              ),
                                              duration: Duration(seconds: 2),
                                            ),
                                          );
                                      }
                                      return;
                                    }
                                    _player.toggleEmbeddedSubtitles();
                                  },
                                ),
                              );
                            },
                          ),
                          _RowActionIconButton(
                            focusNode: _previewFavFocus,
                            icon: _favoriteIds.contains(_previewChannel!.id)
                                ? Icons.star_rounded
                                : Icons.star_outline_rounded,
                            iconColor: _favoriteIds.contains(_previewChannel!.id)
                                ? _accentPink
                                : Colors.white,
                            active: _favoriteIds.contains(_previewChannel!.id),
                            accentColor: _accentPink,
                            size: 32,
                            tooltip: 'Toggle Favorite',
                            onKeyEvent: (_, event) {
                              if (event is! KeyDownEvent) {
                                return KeyEventResult.ignored;
                              }
                              if (event.logicalKey ==
                                  LogicalKeyboardKey.arrowLeft) {
                                _focusNodeSafe(_previewCcFocus);
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey ==
                                  LogicalKeyboardKey.arrowRight) {
                                _focusNodeSafe(_previewFullscreenFocus);
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey ==
                                  LogicalKeyboardKey.arrowUp) {
                                if (!_focusNodeSafe(_searchFocusNode)) {
                                  _focusNodeSafe(_sportsChipFocus);
                                }
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey ==
                                  LogicalKeyboardKey.arrowDown) {
                                _focusNodeSafe(_firstChannelFocus);
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            onTap: () =>
                                _toggleChannelFavorite(_previewChannel!),
                          ),
                          const SizedBox(width: 6),
                          _RowActionIconButton(
                            focusNode: _previewFullscreenFocus,
                            icon: Icons.fullscreen_rounded,
                            iconColor: Colors.white,
                            active: false,
                            accentColor: _accentCyan,
                            size: 32,
                            tooltip: 'Fullscreen',
                            onKeyEvent: (_, event) {
                              if (event is! KeyDownEvent) {
                                return KeyEventResult.ignored;
                              }
                              if (event.logicalKey ==
                                  LogicalKeyboardKey.arrowLeft) {
                                _focusNodeSafe(_previewFavFocus);
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey ==
                                  LogicalKeyboardKey.arrowUp) {
                                if (!_focusNodeSafe(_syncFocusNode)) {
                                  _focusNodeSafe(_searchFocusNode);
                                }
                                return KeyEventResult.handled;
                              }
                              if (event.logicalKey ==
                                  LogicalKeyboardKey.arrowDown) {
                                _focusNodeSafe(_firstChannelFocus);
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            onTap: () =>
                                _expandToFullscreen(_previewChannel!),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),

              // Bottom-Left live resolution badge (nudged above subtitles when active)
              if (_previewChannel != null)
                ValueListenableBuilder<List<String>>(
                  valueListenable: _player.activeCues,
                  builder: (context, cues, _) => Positioned(
                    bottom: cues.isNotEmpty ? 54 : 10,
                    left: 10,
                  child: IgnorePointer(
                    child: ListenableBuilder(
                      listenable: Listenable.merge([
                        _player.videoSize,
                        _player.activeChannelId,
                        _player.isPlaying,
                      ]),
                      builder: (context, _) {
                        final isCurrent =
                            _player.activeChannelId.value == _previewChannel!.id;
                        final badge = _IptvChannelLogoHelper
                            .formatResolutionBadge(
                          _player.videoSize.value,
                          _previewChannel!.name,
                          hasDecodedDimensions: isCurrent,
                        );
                        if (badge.isEmpty) return const SizedBox.shrink();
                        return Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 8, vertical: 4),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.65),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: _accentCyan.withValues(alpha: 0.55),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Container(
                                width: 6,
                                height: 6,
                                decoration: BoxDecoration(
                                  color: _accentCyan,
                                  shape: BoxShape.circle,
                                  boxShadow: [
                                    BoxShadow(
                                      color: _accentCyan.withValues(alpha: 0.7),
                                      blurRadius: 4,
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(width: 6),
                              Text(
                                badge,
                                style: TextStyle(
                                  color: _accentCyan,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        );
                      },
                    ),
                  ),
                  ),
                ),

              if (_previewChannel != null)
                ValueListenableBuilder<bool>(
                  valueListenable: _player.isBuffering,
                  builder: (context, buffering, _) {
                    return ValueListenableBuilder<String?>(
                      valueListenable: _player.errorMessage,
                      builder: (context, err, __) {
                        if (err != null) {
                          return Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 14, vertical: 10),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.8),
                                borderRadius: BorderRadius.circular(10),
                              ),
                              child: Text(
                                err,
                                textAlign: TextAlign.center,
                                maxLines: 2,
                                style: const TextStyle(
                                    color: Colors.redAccent, fontSize: 12),
                              ),
                            ),
                          );
                        }
                        if (!buffering) return const SizedBox.shrink();
                        return const Center(
                          child: SizedBox(
                            width: 26,
                            height: 26,
                            child: CircularProgressIndicator(
                              strokeWidth: 2.5,
                              color: _accentCyan,
                            ),
                          ),
                        );
                      },
                    );
                  },
                ),
            ],
          ),
        ),
    );
  }

}

class _LiveSectionHeaderRow extends StatelessWidget {
  final String title;
  const _LiveSectionHeaderRow({required this.title});

  @override
  Widget build(BuildContext context) {
    return Padding(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 6),
      child: Row(
        children: [
          Expanded(
            child: Container(
              height: 1,
              color: Colors.white.withValues(alpha: 0.12),
            ),
          ),
          const SizedBox(width: 8),
          Text(
            title.toUpperCase(),
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: const Color(0xFF00E5FF).withValues(alpha: 0.72),
              fontSize: 10.5,
              fontWeight: FontWeight.w800,
              letterSpacing: 1.1,
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Container(
              height: 1,
              color: Colors.white.withValues(alpha: 0.12),
            ),
          ),
        ],
      ),
    );
  }
}

class _LiveChannelRow extends StatefulWidget {
  final IptvChannelEntry channel;
  final String displayName;
  final bool showProviderPill;
  final bool isAutoPromoted;
  final String resolvedLogoUrl;
  final FocusNode? focusNode;
  final bool isPreviewing;
  final Listenable? playbackStateListenable;
  final bool Function()? isActivelyPlayingCheck;
  final bool isFavorite;
  final VoidCallback onLeftArrow;
  final VoidCallback? onUpArrow;
  final VoidCallback onFocusGained;
  final VoidCallback onToggleFavorite;
  final VoidCallback onPlayArrowTap;
  final VoidCallback onFullscreenTap;
  final VoidCallback? onRightArrowToPreview;
  final VoidCallback onActivate;
  final VoidCallback onLongPress;

  const _LiveChannelRow({
    super.key,
    required this.channel,
    required this.displayName,
    this.showProviderPill = false,
    this.isAutoPromoted = false,
    required this.resolvedLogoUrl,
    this.focusNode,
    required this.isPreviewing,
    this.playbackStateListenable,
    this.isActivelyPlayingCheck,
    required this.isFavorite,
    required this.onLeftArrow,
    this.onUpArrow,
    required this.onFocusGained,
    required this.onToggleFavorite,
    required this.onPlayArrowTap,
    required this.onFullscreenTap,
    this.onRightArrowToPreview,
    required this.onActivate,
    required this.onLongPress,
  });

  @override
  State<_LiveChannelRow> createState() => _LiveChannelRowState();
}

class _LiveChannelRowState extends State<_LiveChannelRow> {
  bool _focused = false;
  FocusNode? _internalCardFocus;
  final FocusNode _favBtnFocus = FocusNode(debugLabel: 'ch_fav_btn');

  FocusNode get _effectiveCardFocus =>
      widget.focusNode ?? (_internalCardFocus ??= FocusNode());

  @override
  void dispose() {
    _internalCardFocus?.dispose();
    _favBtnFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final ch = widget.channel;
    final logoUrl = widget.resolvedLogoUrl;
    final borderColor = _focused
        ? kFloxTvFocusFill
        : widget.isPreviewing
            ? const Color(0xFF00E5FF).withValues(alpha: 0.65)
            : Colors.white.withValues(alpha: 0.08);

    return Row(
      children: [
        Expanded(
          child: FloxTvFocusable(
            focusNode: _effectiveCardFocus,
            onFocusChange: (f) {
              setState(() => _focused = f);
              if (f) {
                Scrollable.ensureVisible(
                  context,
                  alignment: 0.35,
                  duration: const Duration(milliseconds: 120),
                  curve: Curves.easeOutCubic,
                );
                widget.onFocusGained();
              }
            },
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                return KeyEventResult.ignored;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                  widget.onUpArrow != null) {
                widget.onUpArrow!();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                widget.onLeftArrow();
                return KeyEventResult.handled;
              }
              if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                if (mounted &&
                    _favBtnFocus.context != null &&
                    _favBtnFocus.canRequestFocus) {
                  _favBtnFocus.requestFocus();
                  return KeyEventResult.handled;
                }
              }
              return KeyEventResult.ignored;
            },
            onTap: widget.onActivate,
            onLongPress: widget.onLongPress,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 7),
              decoration: BoxDecoration(
                color: _focused
                    ? const Color(0xFF172238)
                    : widget.isPreviewing
                        ? const Color(0xFF0F1B2E)
                        : const Color(0xFF0C121E),
                borderRadius: BorderRadius.circular(10),
                border: Border.all(
                  color: _focused ? Colors.transparent : borderColor,
                  width: 1.2,
                ),
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      SizedBox(
                        width: 32,
                        child: Text(
                          ch.number,
                          style: TextStyle(
                            color: widget.isPreviewing
                                ? const Color(0xFF00E5FF)
                                : Colors.white54,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                      Container(
                        width: 32,
                        height: 24,
                        decoration: BoxDecoration(
                          color: Colors.white.withValues(alpha: 0.07),
                          borderRadius: BorderRadius.circular(4),
                        ),
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: logoUrl.isNotEmpty
                              ? Image.network(
                                  logoUrl,
                                  key: ValueKey('${ch.id}|$logoUrl'),
                                  gaplessPlayback: false,
                                  cacheWidth: 72,
                                  cacheHeight: 54,
                                  fit: BoxFit.contain,
                                  errorBuilder: (_, __, ___) =>
                                      _ChannelInitialsBadge(name: widget.displayName),
                                )
                              : _ChannelInitialsBadge(name: widget.displayName),
                        ),
                      ),
                      const SizedBox(width: 8),
                      Expanded(
                        child: _FloxMarqueeText(
                          text: widget.displayName.isNotEmpty
                              ? widget.displayName
                              : ch.name,
                          active: _focused,
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: widget.isPreviewing || _focused
                                ? FontWeight.w800
                                : FontWeight.w700,
                          ),
                        ),
                      ),
                      if (widget.showProviderPill &&
                          ch.sourceName.trim().isNotEmpty)
                        Container(
                          margin: const EdgeInsets.only(left: 6),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.white.withValues(alpha: 0.08),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                          child: Text(
                            ch.sourceName,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.78),
                              fontSize: 9.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                    ],
                  ),
                  const SizedBox(height: 3),
                  Builder(
                    builder: (_) {
                      final meta =
                          LiveChannelAggregator.instance.inspectChannel(ch);
                      final isCheckFailed =
                          meta.probeStatus == SportsProbeStatus.checkFailed;
                      final effectiveHealth = widget.isPreviewing
                          ? LiveChannelHealth.verified
                          : (kIsWeb && meta.health == LiveChannelHealth.failed
                              ? LiveChannelHealth.unknown
                              : meta.health);
                      final healthColor = isCheckFailed
                          ? const Color(0xFFF59E0B).withValues(alpha: 0.78)
                          : switch (effectiveHealth) {
                              LiveChannelHealth.verified =>
                                const Color(0xFF22C55E),
                              LiveChannelHealth.slow => const Color(0xFFF59E0B),
                              LiveChannelHealth.failed =>
                                const Color(0xFFEF4444),
                              LiveChannelHealth.unknown => Colors.white38,
                            };
                      final healthLabel = isCheckFailed
                          ? 'Check failed'
                          : switch (effectiveHealth) {
                              LiveChannelHealth.verified =>
                                meta.latencyMs > 0
                                    ? '${meta.latencyMs}ms'
                                    : 'Verified',
                              LiveChannelHealth.slow =>
                                '${(meta.latencyMs / 1000).toStringAsFixed(1)}s',
                              LiveChannelHealth.failed => 'Offline',
                              LiveChannelHealth.unknown => '',
                            };
                      final resBadge = meta.resolutionLabel.isNotEmpty
                          ? (meta.fpsLabel.isNotEmpty
                              ? '${meta.resolutionLabel} ${meta.fpsLabel}'
                              : meta.resolutionLabel)
                          : '';
                      return Row(
                        children: [
                          const SizedBox(width: 72),
                          Expanded(
                            child: Text(
                              ch.group.trim().isNotEmpty ? ch.group : 'Live TV',
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: widget.isPreviewing
                                    ? const Color(0xFF00E5FF)
                                        .withValues(alpha: 0.85)
                                    : Colors.white.withValues(alpha: 0.58),
                                fontSize: 11.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ),
                          if (widget.isAutoPromoted) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF22C55E)
                                    .withValues(alpha: 0.16),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: const Color(0xFF22C55E)
                                      .withValues(alpha: 0.45),
                                ),
                              ),
                              child: const Text(
                                'Best Quality • Stable',
                                style: TextStyle(
                                  color: Color(0xFF86EFAC),
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                          if (resBadge.isNotEmpty) ...[
                            const SizedBox(width: 6),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 5,
                                vertical: 1.5,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF00E5FF)
                                    .withValues(alpha: 0.14),
                                borderRadius: BorderRadius.circular(4),
                                border: Border.all(
                                  color: const Color(0xFF00E5FF)
                                      .withValues(alpha: 0.35),
                                ),
                              ),
                              child: Text(
                                resBadge,
                                style: const TextStyle(
                                  color: Color(0xFF8BE9FF),
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ],
                          const SizedBox(width: 6),
                          Container(
                            width: 7,
                            height: 7,
                            decoration: BoxDecoration(
                              color: healthColor,
                              shape: BoxShape.circle,
                            ),
                          ),
                          if (healthLabel.isNotEmpty) ...[
                            const SizedBox(width: 4),
                            Text(
                              healthLabel,
                              style: TextStyle(
                                color: healthColor,
                                fontSize: 9.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ],
                        ],
                      );
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
        const SizedBox(width: 6),
        if (widget.isPreviewing && widget.playbackStateListenable != null)
          ListenableBuilder(
            listenable: widget.playbackStateListenable!,
            builder: (context, _) => FloxChannelActionRow(
              isFavorite: widget.isFavorite,
              isPlaying: widget.isPreviewing,
              isActivelyPlaying:
                  widget.isActivelyPlayingCheck?.call() ?? false,
              favoriteFocusNode: _favBtnFocus,
              onToggleFavorite: widget.onToggleFavorite,
              onPlayTap: widget.onPlayArrowTap,
              onFullscreenTap: widget.onFullscreenTap,
              onArrowRightFromLast: widget.onRightArrowToPreview,
              onArrowUp: widget.onUpArrow,
              onArrowLeftFromFirst: () {
                if (mounted &&
                    _effectiveCardFocus.context != null &&
                    _effectiveCardFocus.canRequestFocus) {
                  _effectiveCardFocus.requestFocus();
                }
              },
            ),
          )
        else
          FloxChannelActionRow(
            isFavorite: widget.isFavorite,
            isPlaying: widget.isPreviewing,
            isActivelyPlaying: false,
            favoriteFocusNode: _favBtnFocus,
            onToggleFavorite: widget.onToggleFavorite,
            onPlayTap: widget.onPlayArrowTap,
            onFullscreenTap: widget.onFullscreenTap,
            onArrowRightFromLast: widget.onRightArrowToPreview,
            onArrowUp: widget.onUpArrow,
            onArrowLeftFromFirst: () {
              if (mounted &&
                  _effectiveCardFocus.context != null &&
                  _effectiveCardFocus.canRequestFocus) {
                _effectiveCardFocus.requestFocus();
              }
            },
          ),
      ],
    );
  }
}

class _RowActionIconButton extends StatefulWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final Color iconColor;
  final bool active;
  final Color accentColor;
  final double? size;
  final String tooltip;
  final KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent;
  final VoidCallback onTap;

  const _RowActionIconButton({
    this.focusNode,
    required this.icon,
    required this.iconColor,
    required this.active,
    required this.accentColor,
    this.size,
    required this.tooltip,
    this.onKeyEvent,
    required this.onTap,
  });

  @override
  State<_RowActionIconButton> createState() => _RowActionIconButtonState();
}

class _RowActionIconButtonState extends State<_RowActionIconButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final w = widget.size ?? 34;
    final h = widget.size ?? 44;
    return Tooltip(
      message: widget.tooltip,
      child: FloxTvFocusable(
        focusNode: widget.focusNode,
        onKeyEvent: widget.onKeyEvent,
        onFocusChange: (f) => setState(() => _focused = f),
        onTap: widget.onTap,
        child: AnimatedScale(
          duration: const Duration(milliseconds: 100),
          scale: _focused ? 1.06 : 1.0,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 100),
            width: w,
            height: h,
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: _focused
                  ? const Color(0xFF1A2639)
                  : widget.active
                      ? widget.accentColor.withValues(alpha: 0.16)
                      : const Color(0xEB141923),
              borderRadius: BorderRadius.circular(9),
              border: Border.all(
                color: _focused
                    ? Colors.transparent
                    : widget.active
                        ? widget.accentColor.withValues(alpha: 0.65)
                        : Colors.white24,
                width: 1.3,
              ),
            ),
            child: Icon(
              widget.icon,
              size: w <= 34 ? 19 : 21,
              color: _focused ? widget.accentColor : widget.iconColor,
            ),
          ),
        ),
      ),
    );
  }
}

class _ChannelInitialsBadge extends StatelessWidget {
  final String name;
  const _ChannelInitialsBadge({required this.name});

  @override
  Widget build(BuildContext context) {
    final initials = _IptvChannelLogoHelper.computeInitials(name);
    final bg = _IptvChannelLogoHelper.badgeColor(name);
    return Container(
      alignment: Alignment.center,
      color: bg,
      child: Text(
        initials,
        style: const TextStyle(
          color: Colors.white,
          fontSize: 10,
          fontWeight: FontWeight.w900,
          letterSpacing: 0.4,
        ),
      ),
    );
  }
}

class _IptvChannelLogoHelper {
  static final RegExp _sports18TitleRx =
      RegExp(r'\bsports?\s*18\b', caseSensitive: false);
  static final RegExp _sports18UrlRx =
      RegExp(r'sports?[-_]?18', caseSensitive: false);
  static final RegExp _prefixRx = RegExp(
    r'^(?:HINDI|TAMIL|TELUGU|MALAYALAM|KANNADA|PUNJABI|BENGALI|MARATHI|GUJARATI|URDU|ENGLISH|IN|US|UK|CA|AU)\s*[-:|]\s*',
    caseSensitive: false,
  );
  static final RegExp _suffixRx = RegExp(
    r'\b(?:HD|FHD|UHD|SD|4K|HEVC|VIP|BACKUP)\b',
    caseSensitive: false,
  );
  static final RegExp _res4kRx =
      RegExp(r'\b(4k|uhd|2160p?)\b', caseSensitive: false);
  static final RegExp _res1080Rx =
      RegExp(r'\b(fhd|1080p?)\b', caseSensitive: false);
  static final RegExp _res720Rx =
      RegExp(r'\b(hd|720p?)\b', caseSensitive: false);
  static final RegExp _resSdRx =
      RegExp(r'\b(sd|480p?|576p?)\b', caseSensitive: false);

  static const List<Color> _palette = [
    Color(0xFF1B3B5A),
    Color(0xFF2B2E58),
    Color(0xFF1B4D4A),
    Color(0xFF4A2545),
    Color(0xFF243B55),
    Color(0xFF3B3054),
  ];

  static Set<String> computeSuppressedLogoUrls(List<IptvChannelEntry> channels) {
    final urlToNames = <String, Set<String>>{};
    for (final ch in channels) {
      final url = ch.backdropUrl.trim();
      if (url.isEmpty) continue;
      final cleanName = ch.name
          .replaceAll(_prefixRx, '')
          .replaceAll(_suffixRx, '')
          .trim()
          .toLowerCase();
      urlToNames.putIfAbsent(url, () => <String>{}).add(cleanName);
    }
    return {
      for (final entry in urlToNames.entries)
        if (entry.value.length >= 4) entry.key,
    };
  }

  static String resolveLogoUrl(
    IptvChannelEntry ch,
    Set<String> suppressedUrls,
  ) {
    final url = ch.backdropUrl.trim();
    if (url.isEmpty) return '';
    final isSports18Title = _sports18TitleRx.hasMatch(ch.name);
    if (_sports18UrlRx.hasMatch(url) && !isSports18Title) {
      return '';
    }
    if (suppressedUrls.contains(url) && !isSports18Title) {
      return '';
    }
    return url;
  }

  static String computeInitials(String name) {
    var cleaned = name.replaceAll(_prefixRx, '').replaceAll(_suffixRx, '').trim();
    if (cleaned.isEmpty) cleaned = name.trim();
    final parts = cleaned
        .split(RegExp(r'[\s\-_|:]+'))
        .where((p) => p.isNotEmpty)
        .toList();
    if (parts.isEmpty) return 'TV';
    if (parts.length == 1) {
      final word = parts.first.replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
      if (word.isEmpty) return 'TV';
      return word.substring(0, word.length >= 2 ? 2 : 1).toUpperCase();
    }
    final first = parts[0].replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final second = parts[1].replaceAll(RegExp(r'[^A-Za-z0-9]'), '');
    final c1 = first.isNotEmpty ? first[0] : '';
    final c2 = second.isNotEmpty ? second[0] : '';
    final combined = '$c1$c2'.toUpperCase();
    return combined.isNotEmpty ? combined : 'TV';
  }

  static Color badgeColor(String name) {
    final idx = name.hashCode.abs() % _palette.length;
    return _palette[idx];
  }

  static String formatResolutionBadge(
    Size sz,
    String channelName, {
    required bool hasDecodedDimensions,
  }) {
    if (hasDecodedDimensions && sz.width > 32 && sz.height > 32) {
      final w = sz.width.round();
      final h = sz.height.round();
      final tag = (h >= 2160 || w >= 3840)
          ? '4K'
          : (h >= 1440 || w >= 2560)
              ? '1440p'
              : (h >= 1080 || w >= 1920)
                  ? '1080p'
                  : (h >= 720 || w >= 1280)
                      ? '720p'
                      : (h >= 576)
                          ? '576p'
                          : (h >= 480)
                              ? '480p'
                              : 'SD';
      return '$tag • $w×$h';
    }
    if (_res4kRx.hasMatch(channelName)) return '4K';
    if (_res1080Rx.hasMatch(channelName)) return '1080p';
    if (_res720Rx.hasMatch(channelName)) return '720p';
    if (_resSdRx.hasMatch(channelName)) return 'SD';
    return '';
  }
}

class _LiveChipPill extends StatefulWidget {
  final FocusNode? focusNode;
  final IconData? icon;
  final String label;
  final bool selected;
  final bool compact;
  final Color accentColor;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final VoidCallback onPressed;

  const _LiveChipPill({
    this.focusNode,
    this.icon,
    required this.label,
    required this.selected,
    this.compact = false,
    this.accentColor = const Color(0xFF00E5FF),
    this.onKeyEvent,
    required this.onPressed,
  });

  @override
  State<_LiveChipPill> createState() => _LiveChipPillState();
}

class _LiveChipPillState extends State<_LiveChipPill> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final fgColor = _focused
        ? kFloxTvInvertedText
        : widget.selected
            ? const Color(0xFF8BE9FF)
            : Colors.white.withValues(alpha: 0.9);
    return FloxTvFocusable(
      focusNode: widget.focusNode,
      onKeyEvent: widget.onKeyEvent,
      onFocusChange: (f) => setState(() => _focused = f),
      onTap: widget.onPressed,
      child: AnimatedScale(
        duration: kFloxFocusDuration,
        scale: _focused ? 1.04 : 1.0,
        child: AnimatedContainer(
          duration: kFloxFocusDuration,
          padding: EdgeInsets.symmetric(
            horizontal: widget.compact ? 12 : 14,
            vertical: widget.compact ? 6 : 8,
          ),
          alignment: Alignment.center,
          decoration: ShapeDecoration(
            color: _focused
                ? kFloxTvFocusFill
                : widget.selected
                    ? const Color(0xFF0C1D2E)
                    : kFloxGlassSurfaceSubtle,
            shape: FloxSlantedRoundedBorder(
              radius: 12,
              slant: kFloxSlantFactor,
              side: BorderSide(
                color: _focused
                    ? Colors.transparent
                    : widget.selected
                        ? kFloxTvFocusFill.withValues(alpha: 0.45)
                        : kFloxHairlineBorder,
                width: 1.0,
              ),
            ),
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              if (!_focused && widget.selected) ...[
                Container(
                  width: 5,
                  height: 5,
                  decoration: BoxDecoration(
                    color: kFloxTvFocusFill.withValues(alpha: 0.85),
                    shape: BoxShape.circle,
                  ),
                ),
                const SizedBox(width: 6),
              ],
              if (widget.icon != null) ...[
                Icon(
                  widget.icon,
                  size: widget.compact ? 14 : 16,
                  color: fgColor,
                ),
                const SizedBox(width: 5),
              ],
              Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: fgColor,
                  fontSize: 12.5,
                  fontWeight: _focused ? FontWeight.w800 : FontWeight.w700,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

/// Lightweight, zero-dependency horizontal marquee for single-line channel titles.
/// Renders static ellipsis text when [active] is false so unfocused rows incur
/// zero scroll controllers or animation overhead.
class _FloxMarqueeText extends StatefulWidget {
  final String text;
  final TextStyle style;
  final bool active;

  const _FloxMarqueeText({
    required this.text,
    required this.style,
    required this.active,
  });

  @override
  State<_FloxMarqueeText> createState() => _FloxMarqueeTextState();
}

class _FloxMarqueeTextState extends State<_FloxMarqueeText> {
  ScrollController? _scrollCtrl;
  int _runGeneration = 0;

  @override
  void initState() {
    super.initState();
    if (widget.active) {
      _scrollCtrl = ScrollController();
      _scheduleLoop();
    }
  }

  @override
  void didUpdateWidget(covariant _FloxMarqueeText oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.active != oldWidget.active || widget.text != oldWidget.text) {
      _runGeneration++;
      if (widget.active) {
        _scrollCtrl ??= ScrollController();
        if (_scrollCtrl!.hasClients) {
          _scrollCtrl!.jumpTo(0);
        }
        _scheduleLoop();
      } else {
        _scrollCtrl?.dispose();
        _scrollCtrl = null;
      }
    }
  }

  void _scheduleLoop() {
    final gen = ++_runGeneration;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      unawaited(_runMarqueeLoop(gen));
    });
  }

  Future<void> _runMarqueeLoop(int gen) async {
    while (mounted && widget.active && gen == _runGeneration) {
      final ctrl = _scrollCtrl;
      if (ctrl == null || !ctrl.hasClients) return;
      final maxExtent = ctrl.position.maxScrollExtent;
      if (maxExtent <= 4.0) return;

      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (!mounted || !widget.active || gen != _runGeneration) return;
      if (!ctrl.hasClients) return;

      final ms = (maxExtent * 24).clamp(1200, 6500).toInt();
      try {
        await ctrl.animateTo(
          maxExtent,
          duration: Duration(milliseconds: ms),
          curve: Curves.linear,
        );
      } catch (_) {
        return;
      }

      await Future<void>.delayed(const Duration(milliseconds: 900));
      if (!mounted || !widget.active || gen != _runGeneration) return;
      if (!ctrl.hasClients) return;

      try {
        await ctrl.animateTo(
          0.0,
          duration: const Duration(milliseconds: 450),
          curve: Curves.easeOut,
        );
      } catch (_) {
        return;
      }
    }
  }

  @override
  void dispose() {
    _runGeneration++;
    _scrollCtrl?.dispose();
    _scrollCtrl = null;
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (!widget.active || _scrollCtrl == null) {
      return Text(
        widget.text,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: widget.style,
      );
    }
    return SingleChildScrollView(
      controller: _scrollCtrl,
      scrollDirection: Axis.horizontal,
      physics: const NeverScrollableScrollPhysics(),
      child: Text(
        widget.text,
        maxLines: 1,
        softWrap: false,
        style: widget.style,
      ),
    );
  }
}
