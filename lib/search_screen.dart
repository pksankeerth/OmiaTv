import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart' show kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'addons_screen.dart';
import 'details_screen.dart';
import 'flox_services_rail.dart';
import 'flox_typography.dart';
import 'iptv_ingestion.dart';
import 'iptv_service.dart';
import 'media_server_service.dart';
import 'playback_provider_service.dart';
import 'player_screen.dart';
import 'profile_storage.dart';
import 'services/content_rating_service.dart';
import 'services/flox_nav_shell.dart';
import 'services/media_taxonomy.dart';
import 'services/om_ai_agent_service.dart';
import 'services/om_ai_global_controller.dart';
import 'services/om_ai_profile_memory.dart';
import 'services/parental_control_service.dart';
import 'services/sports_service.dart';
import 'services/verified_sports_match_store.dart';
import 'services/watchlist_repository.dart';
import 'settings_screen.dart';
import 'tv_focus.dart';
import 'vod_screen.dart';
import 'widgets/actor_profile_modal.dart';
import 'widgets/flox_filter_box_dialog.dart';
import 'widgets/flox_poster_action_menu.dart';
import 'widgets/flox_poster_artwork.dart';
import 'widgets/flox_quick_filter_chips.dart';
import 'widgets/flox_search_bar.dart';
import 'widgets/flox_slanted_ui.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';

enum FloxSearchBucket {
  all,
  movies,
  series,
  soap,
  shows,
  reality,
  people,
  liveTv,
  sports,
  iptvVod,
  addons,
}

class FloxFederatedSearchItem {
  final String id;
  final String imdbId;
  final String title;
  final String year;
  final String rating;
  final String meta;
  final String synopsis;
  final String posterUrl;
  final String backdropUrl;
  final String sourceBadge;
  final FloxSearchBucket bucket;
  final String mediaType; // 'movie', 'series', or 'person'
  final FloxVodItem? vodItem;
  final IptvChannelEntry? liveChannel;
  final FloxMediaServerItemRecord? mediaServerRecord;
  final CastCreditEntry? personEntry;

  const FloxFederatedSearchItem({
    required this.id,
    this.imdbId = '',
    required this.title,
    this.year = '',
    this.rating = '',
    required this.meta,
    required this.synopsis,
    required this.posterUrl,
    required this.backdropUrl,
    required this.sourceBadge,
    required this.bucket,
    required this.mediaType,
    this.vodItem,
    this.liveChannel,
    this.mediaServerRecord,
    this.personEntry,
  });

  String get dedupeKey {
    final cleanImdb = imdbId.trim().toLowerCase();
    if (cleanImdb.startsWith('tt')) return 'imdb:$cleanImdb';
    final normTitle =
        title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]+'), '');
    final normYear = year.trim();
    return 'ty:$normTitle:$normYear';
  }
}

class _StremioSearchCatalog {
  final String addonName;
  final String manifestUrl;
  final String type; // 'movie' or 'series'
  final String id;

  const _StremioSearchCatalog({
    required this.addonName,
    required this.manifestUrl,
    required this.type,
    required this.id,
  });
}

class _SearchSortOption {
  final String id;
  final String label;
  final String movieSortBy;
  final String tvSortBy;
  final bool isTrending;
  final int minVoteCount;

  const _SearchSortOption({
    required this.id,
    required this.label,
    required this.movieSortBy,
    required this.tvSortBy,
    this.isTrending = false,
    this.minVoteCount = 0,
  });
}

class FloxSearchScreen extends StatefulWidget {
  final String? initialProviderName;
  final List<int>? initialProviderIds;
  final String? initialProviderRegion;
  final String? initialGenreId;
  final String? initialQuery;
  final FloxSearchBucket? initialBucket;
  final bool embeddedInExplore;
  final FocusNode? externalEntryFocusNode;
  final VoidCallback? onMoveUpToExploreTab;

  const FloxSearchScreen({
    super.key,
    this.initialProviderName,
    this.initialProviderIds,
    this.initialProviderRegion,
    this.initialGenreId,
    this.initialQuery,
    this.initialBucket,
    this.embeddedInExplore = false,
    this.externalEntryFocusNode,
    this.onMoveUpToExploreTab,
  });

  @override
  State<FloxSearchScreen> createState() => _FloxSearchScreenState();
}

class _FloxSearchScreenState extends State<FloxSearchScreen>
    with RouteAware {
  static const Color _bg = Color(0xFF090B10);
  static const Color _accentCyan = Color(0xFF00D4FF);
  static const Color _focusTextNavy = Color(0xFF06121E);
  static const String _recentPrefsKey = 'flox_recent_searches_v1';

  static const List<String> _abcKeys = [
    'A', 'B', 'C', 'D', 'E', 'F',
    'G', 'H', 'I', 'J', 'K', 'L',
    'M', 'N', 'O', 'P', 'Q', 'R',
    'S', 'T', 'U', 'V', 'W', 'X',
    'Y', 'Z', '0', '1', '2', '3',
    '4', '5', '6', '7', '8', '9',
  ];

  static const List<String> _numSymKeys = [
    '1', '2', '3', '4', '5', '6',
    '7', '8', '9', '0', '-', ':',
    '&', '\'', '.', '!', '?', '/',
    'A', 'B', 'C', 'D', 'E', 'F',
    'G', 'H', 'I', 'J', 'K', 'L',
    'M', 'N', 'O', 'P', 'Q', 'R',
  ];

  static const List<String> _trendingSearches = [
    'Dune',
    'Spider-Man',
    'Avengers',
    'Stranger Things',
    'Interstellar',
    'Breaking Bad',
    'Oppenheimer',
    'Inception',
    'RRR',
    'Squid Game',
  ];

  static const List<({FloxSearchBucket bucket, String label})> _sourceTabs = [
    (bucket: FloxSearchBucket.all, label: 'All'),
    (bucket: FloxSearchBucket.movies, label: 'Movies'),
    (bucket: FloxSearchBucket.series, label: 'Series'),
    (bucket: FloxSearchBucket.soap, label: 'Soap'),
    (bucket: FloxSearchBucket.shows, label: 'Shows'),
    (bucket: FloxSearchBucket.reality, label: 'Reality'),
    (bucket: FloxSearchBucket.people, label: 'People'),
    (bucket: FloxSearchBucket.liveTv, label: 'Live TV'),
    (bucket: FloxSearchBucket.sports, label: 'Sports'),
    (bucket: FloxSearchBucket.iptvVod, label: 'IPTV VOD'),
    (bucket: FloxSearchBucket.addons, label: 'Add-ons'),
  ];

  static const List<_SearchSortOption> _sortOptions = [
    _SearchSortOption(
      id: 'popularity',
      label: 'Popularity',
      movieSortBy: 'popularity.desc',
      tvSortBy: 'popularity.desc',
    ),
    _SearchSortOption(
      id: 'latest',
      label: 'Latest Release',
      movieSortBy: 'primary_release_date.desc',
      tvSortBy: 'first_air_date.desc',
    ),
    _SearchSortOption(
      id: 'top_rated',
      label: 'Top Rated',
      movieSortBy: 'vote_average.desc',
      tvSortBy: 'vote_average.desc',
      minVoteCount: 50,
    ),
    _SearchSortOption(
      id: 'trending',
      label: 'Trending',
      movieSortBy: 'popularity.desc',
      tvSortBy: 'popularity.desc',
      isTrending: true,
    ),
    _SearchSortOption(
      id: 'classic',
      label: 'Classic / Older',
      movieSortBy: 'primary_release_date.asc',
      tvSortBy: 'first_air_date.asc',
    ),
  ];

  static const Set<String> _excludedOttIds = <String>{
    'shahid',
    'osn',
    'starzplay',
    'showmax',
    'tod',
    'jawwy',
    'watch_it',
  };

  List<FloxStreamingServiceSpec> get _ottProviders =>
      FloxWatchProviderCatalog.services
          .where((s) => !_excludedOttIds.contains(s.id.toLowerCase()))
          .toList(growable: false);

  String _query = '';
  bool _isNumericKeyboard = false;
  FloxSearchBucket _selectedBucket = FloxSearchBucket.all;
  FloxGenreOption _selectedGenre = FloxGenres.all;
  FloxStreamingServiceSpec? _selectedProvider;
  FloxLanguageFilterOption _selectedLanguage = FloxDiscoverFilters.allLanguages;
  FloxYearFilterOption _selectedYear = FloxDiscoverFilters.allYears;
  FloxRatingFilterOption _selectedMinScore = FloxDiscoverFilters.allRatings;
  FloxCountryOption _selectedCountry = FloxCountryCatalog.allCountries;
  _SearchSortOption _selectedSort = _sortOptions.first;
  bool _hasActiveBrowseMode = false;
  bool _isDisposed = false;
  final Set<String> _discoverMatchedKeys = <String>{};
  bool _isSearchingNetwork = false;
  int _searchSeq = 0;
  Timer? _debounceTimer;
  ModalRoute<void>? _subscribedRoute;
  String? _scopedProviderName;
  List<int> _scopedProviderIds = const [];
  String _scopedProviderRegion = 'US';

  List<String> _recentSearches = const [];
  List<_StremioSearchCatalog> _stremioSearchCatalogs = const [];

  final Map<FloxSearchBucket, List<FloxFederatedSearchItem>> _resultsByBucket = {
    FloxSearchBucket.movies: [],
    FloxSearchBucket.series: [],
    FloxSearchBucket.soap: [],
    FloxSearchBucket.shows: [],
    FloxSearchBucket.reality: [],
    FloxSearchBucket.people: [],
    FloxSearchBucket.liveTv: [],
    FloxSearchBucket.sports: [],
    FloxSearchBucket.iptvVod: [],
    FloxSearchBucket.addons: [],
  };

  int _movieTmdbPageLoaded = 3;
  int _movieTmdbTotalPages = 3;
  int _seriesTmdbPageLoaded = 3;
  int _seriesTmdbTotalPages = 3;
  bool _loadingMoreMovies = false;
  bool _loadingMoreSeries = false;

  final TextEditingController _searchController = TextEditingController();
  late final FocusNode _searchBarFocus = widget.externalEntryFocusNode ??
      FocusNode(debugLabel: 'search_bar_pill');
  final FocusNode _omAiBtnFocus = FocusNode(debugLabel: 'search_top_om_ai');
  final FocusNode _backPillFocus = FocusNode(debugLabel: 'search_back_pill');
  final FocusNode _homePillFocus = FocusNode(debugLabel: 'search_home_pill');
  final FocusNode _clearBtnFocus = FocusNode(debugLabel: 'search_top_clear');
  final FocusNode _searchGoBtnFocus = FocusNode(debugLabel: 'search_top_go');
  final FocusNode _actionSpaceFocus = FocusNode(debugLabel: 'search_act_space');
  final FocusNode _actionBackspaceFocus =
      FocusNode(debugLabel: 'search_act_backspace');
  final FocusNode _actionClearFocus = FocusNode(debugLabel: 'search_act_clear');
  final FocusNode _actionModeFocus = FocusNode(debugLabel: 'search_act_mode');
  final List<FocusNode> _keyboardNodes = List<FocusNode>.generate(
    36,
    (i) => FocusNode(debugLabel: 'search_kb_$i'),
  );
  final List<FocusNode> _sourceTabNodes = List<FocusNode>.generate(
    _sourceTabs.length,
    (i) => FocusNode(debugLabel: 'search_src_$i'),
  );
  final FocusNode _filterGenreFocus =
      FocusNode(debugLabel: 'search_filter_genre');
  final FocusNode _filterOttFocus = FocusNode(debugLabel: 'search_filter_ott');
  final FocusNode _filterLangFocus =
      FocusNode(debugLabel: 'search_filter_lang');
  final FocusNode _filterYearFocus =
      FocusNode(debugLabel: 'search_filter_year');
  final FocusNode _filterScoreFocus =
      FocusNode(debugLabel: 'search_filter_score');
  final FocusNode _filterMaturityFocus =
      FocusNode(debugLabel: 'search_filter_maturity');
  final FocusNode _filterCountryFocus =
      FocusNode(debugLabel: 'search_filter_country');
  final FocusNode _filterSortFocus =
      FocusNode(debugLabel: 'search_filter_sort');
  final FocusNode _filterClearFocus =
      FocusNode(debugLabel: 'search_filter_clear');
  final FocusNode _filterTextFocus =
      FocusNode(debugLabel: 'search_filter_text');
  final FocusNode _clearRecentBtnFocus =
      FocusNode(debugLabel: 'search_clear_recent');
  final FocusNode _recentFirstFocus =
      FocusNode(debugLabel: 'search_recent_first');
  final FocusNode _browseTrendingBtnFocus =
      FocusNode(debugLabel: 'search_browse_trending');
  final FocusNode _trendingFirstFocus =
      FocusNode(debugLabel: 'search_trending_first');
  final FocusNode _firstResultPosterFocus =
      FocusNode(debugLabel: 'search_first_poster');

  FocusNode get _keyboardAnchorFocus => _keyboardNodes.first;

  @override
  void initState() {
    super.initState();
    OmAiGlobalController.instance.enterSearchSurface();
    _scopedProviderName = widget.initialProviderName;
    _scopedProviderIds = widget.initialProviderIds ?? const [];
    final rawRegion = (widget.initialProviderRegion ?? '').trim().toUpperCase();
    _scopedProviderRegion = rawRegion.isEmpty ? 'US' : rawRegion;
    final initGenre = (widget.initialGenreId ?? '').trim();
    if (initGenre.isNotEmpty) {
      _selectedGenre = FloxGenres.byId(initGenre);
      _hasActiveBrowseMode = !_selectedGenre.isAll;
    }
    final initQuery = (widget.initialQuery ?? '').trim();
    if (widget.initialBucket != null) {
      _selectedBucket = widget.initialBucket!;
    }
    if (initQuery.isNotEmpty) {
      _query = initQuery;
      _searchController.text = initQuery;
    }
    FloxTvBackCoordinator.register(_handleSearchBack);
    FloxNavShell.instance.registerTopLevelFocusAnchor(
      isAtFirstItem: () =>
          _searchBarFocus.hasFocus || _keyboardAnchorFocus.hasFocus,
      focusFirstItem: _focusFirstItem,
    );
    _loadRecentSearches();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isDisposed || !mounted) return;
      if (!widget.embeddedInExplore) {
        if (_searchBarFocus.canRequestFocus && _searchBarFocus.context != null) {
          _searchBarFocus.requestFocus();
        } else if (_keyboardAnchorFocus.canRequestFocus &&
            _keyboardAnchorFocus.context != null) {
          _keyboardAnchorFocus.requestFocus();
        }
      }
      // Defer all network catalog discovery and optional initial filter fetch
      // until after the first frame so D-pad input stays immediately responsive.
      unawaited(_discoverSearchableStremioCatalogs());
      if (_query.trim().isNotEmpty) {
        _triggerFederatedSearch(_query.trim());
      } else if (_hasActiveBrowseMode) {
        _triggerDiscoverBrowse();
      }
    });
  }

  @override
  void didUpdateWidget(covariant FloxSearchScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.initialGenreId != oldWidget.initialGenreId) {
      final nextGenre = (widget.initialGenreId ?? '').trim();
      final resolved =
          nextGenre.isNotEmpty ? FloxGenres.byId(nextGenre) : FloxGenres.all;
      if (resolved.id != _selectedGenre.id) {
        setState(() {
          _selectedGenre = resolved;
          _hasActiveBrowseMode =
              _query.trim().isEmpty && _hasNonDefaultFilters;
        });
        if (_query.trim().isEmpty && _hasNonDefaultFilters) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (_isDisposed || !mounted) return;
            _triggerDiscoverBrowse();
          });
        }
      }
    }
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
  void didPopNext() {
    // Returning from Details or Player: preserve active search results & tab.
  }

  @override
  void didPop() {
    // Exiting Search: reset query and active filter tab back to All.
    _selectedBucket = FloxSearchBucket.all;
    _query = '';
    _searchController.clear();
  }

  @override
  void dispose() {
    _isDisposed = true;
    _searchSeq++;
    OmAiGlobalController.instance.leaveSearchSurface();
    if (_subscribedRoute != null) {
      floxRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    FloxTvBackCoordinator.unregister(_handleSearchBack);
    FloxNavShell.instance.clearTopLevelFocusAnchor(_focusFirstItem);
    _debounceTimer?.cancel();
    _debounceTimer = null;
    _searchController.dispose();
    if (widget.externalEntryFocusNode == null) {
      _searchBarFocus.dispose();
    }
    _omAiBtnFocus.dispose();
    _clearBtnFocus.dispose();
    _searchGoBtnFocus.dispose();
    _actionSpaceFocus.dispose();
    _backPillFocus.dispose();
    _homePillFocus.dispose();
    _actionBackspaceFocus.dispose();
    _actionClearFocus.dispose();
    _actionModeFocus.dispose();
    for (final node in _keyboardNodes) {
      node.dispose();
    }
    for (final node in _sourceTabNodes) {
      node.dispose();
    }
    _filterGenreFocus.dispose();
    _filterOttFocus.dispose();
    _filterLangFocus.dispose();
    _filterYearFocus.dispose();
    _filterScoreFocus.dispose();
    _filterMaturityFocus.dispose();
    _filterCountryFocus.dispose();
    _filterSortFocus.dispose();
    _filterClearFocus.dispose();
    _filterTextFocus.dispose();
    _clearRecentBtnFocus.dispose();
    _recentFirstFocus.dispose();
    _browseTrendingBtnFocus.dispose();
    _trendingFirstFocus.dispose();
    _firstResultPosterFocus.dispose();
    super.dispose();
  }

  bool _safeFocus(FocusNode? node) {
    final ok = safeRequestFocus(
      node,
      isMounted: () => !_isDisposed && mounted,
    );
    if (ok && node?.context != null) {
      safeEnsureVisible(node!.context, alignment: 0.35, duration: Duration.zero);
    }
    return ok;
  }

  void _safeFocusFirst(List<FocusNode> candidates, {FocusNode? fallback}) {
    for (final node in candidates) {
      if (_safeFocus(node)) return;
    }
    if (fallback != null) {
      _safeFocus(fallback);
    }
  }

  void _focusFirstItem() {
    if (_isDisposed || !mounted) return;
    _safeFocusFirst([_searchBarFocus, _keyboardAnchorFocus]);
  }

  void _focusFirstBodyControl() {
    if (_query.trim().isEmpty && !_hasActiveBrowseMode) {
      _safeFocusFirst(
        [
          if (_recentSearches.isNotEmpty) _recentFirstFocus,
          _browseTrendingBtnFocus,
          _trendingFirstFocus,
        ],
        fallback: _filterGenreFocus,
      );
      return;
    }
    _safeFocusFirst(
      [_firstResultPosterFocus],
      fallback: _filterGenreFocus,
    );
  }

  List<FocusNode> get _visibleFilterNodes => [
        _filterGenreFocus,
        _filterOttFocus,
        _filterLangFocus,
        _filterYearFocus,
        _filterScoreFocus,
        _filterMaturityFocus,
        _filterCountryFocus,
        _filterSortFocus,
        if (_hasNonDefaultFilters) _filterClearFocus,
        _filterTextFocus,
      ];

  void _moveFilterFocus(FocusNode current, int delta) {
    final nodes = _visibleFilterNodes;
    final idx = nodes.indexOf(current);
    if (idx < 0) return;
    final nextIdx = idx + delta;
    if (nextIdx < 0) {
      _safeFocusFirst([_searchGoBtnFocus, _clearBtnFocus, _searchBarFocus]);
      return;
    }
    if (nextIdx >= nodes.length) {
      _safeFocus(current);
      return;
    }
    _safeFocus(nodes[nextIdx]);
  }

  void _moveUpToActiveSourceTab() {
    final idx = _sourceTabs.indexWhere((t) => t.bucket == _selectedBucket);
    final node = (idx >= 0 && idx < _sourceTabNodes.length)
        ? _sourceTabNodes[idx]
        : _sourceTabNodes.first;
    _safeFocusFirst([node, _sourceTabNodes.first], fallback: _searchBarFocus);
  }

  void _focusSearchRightTarget() {
    _safeFocusFirst(
      [_omAiBtnFocus, _clearBtnFocus, _searchGoBtnFocus, _sourceTabNodes.first],
      fallback: _searchBarFocus,
    );
  }

  bool get _hasNonDefaultFilters =>
      !_selectedGenre.isAll ||
      _selectedProvider != null ||
      !_selectedLanguage.isAll ||
      !_selectedYear.isAll ||
      !_selectedMinScore.isAll ||
      _selectedCountry.code != 'ALL' ||
      _selectedSort.id != 'popularity';

  bool _handleSearchBack() {
    if (_isDisposed || !mounted) return false;
    return false;
  }

  Future<void> _loadRecentSearches() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final saved = prefs.getStringList(_recentPrefsKey) ?? const [];
      if (mounted) {
        setState(() => _recentSearches = saved.take(10).toList());
      }
    } catch (_) {}
  }

  Future<void> _recordRecentSearch(String raw) async {
    final clean = raw.trim();
    if (clean.length < 2) return;
    final next = <String>[
      clean,
      ..._recentSearches
          .where((e) => e.toLowerCase() != clean.toLowerCase()),
    ].take(10).toList();
    if (mounted) {
      setState(() => _recentSearches = next);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setStringList(_recentPrefsKey, next);
    } catch (_) {}
  }

  Future<void> _clearRecentSearches() async {
    if (mounted) {
      setState(() => _recentSearches = const []);
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_recentPrefsKey);
    } catch (_) {}
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isDisposed || !mounted) return;
      _safeFocusFirst(
        [_searchBarFocus, _browseTrendingBtnFocus, _trendingFirstFocus],
      );
    });
  }

  Future<void> _discoverSearchableStremioCatalogs() async {
    final installed = AddonsRegistry.sharedStremioAddons
        .where((a) => a.isInstalled && a.isEnabled && a.url.trim().isNotEmpty);

    final seenManifests = <String>{};
    final found = <_StremioSearchCatalog>[];

    await Future.wait(installed.map((addon) async {
      final manifestUrl = FloxExtensionItem.normalizeAddonUrl(addon.url);
      if (manifestUrl.isEmpty || !seenManifests.add(manifestUrl)) return;
      try {
        final res = await FloxIptvIngestionService.resilientGet(
          manifestUrl,
          timeout: const Duration(seconds: 7),
        );
        if (res.statusCode != 200) return;
        final decoded =
            jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        if (decoded is! Map) return;
        final catalogs = decoded['catalogs'];
        if (catalogs is! List) return;
        final addonName = (decoded['name'] ?? addon.name).toString().trim();

        for (final c in catalogs) {
          if (c is! Map) continue;
          final type = (c['type'] ?? '').toString().trim().toLowerCase();
          final id = (c['id'] ?? '').toString().trim();
          if (id.isEmpty || (type != 'movie' && type != 'series')) continue;

          bool supportsSearch = false;
          final extra = c['extra'];
          if (extra is List) {
            for (final ex in extra) {
              if (ex is Map &&
                  (ex['name'] ?? '').toString().toLowerCase() == 'search') {
                supportsSearch = true;
                break;
              }
            }
          }
          if (!supportsSearch && c['extraSupported'] is List) {
            for (final ex in (c['extraSupported'] as List)) {
              if (ex.toString().toLowerCase() == 'search') {
                supportsSearch = true;
                break;
              }
            }
          }

          if (supportsSearch) {
            found.add(_StremioSearchCatalog(
              addonName: addonName,
              manifestUrl: manifestUrl,
              type: type,
              id: id,
            ));
          }
        }
      } catch (_) {}
    }));

    // Always keep Cinemeta searchable fallback even if manifest fetch timed out
    if (!found.any((c) => c.manifestUrl.contains('v3-cinemeta.strem.io'))) {
      found.addAll(const [
        _StremioSearchCatalog(
          addonName: 'Cinemeta',
          manifestUrl: 'https://v3-cinemeta.strem.io/manifest.json',
          type: 'movie',
          id: 'top',
        ),
        _StremioSearchCatalog(
          addonName: 'Cinemeta',
          manifestUrl: 'https://v3-cinemeta.strem.io/manifest.json',
          type: 'series',
          id: 'top',
        ),
      ]);
    }

    if (mounted) {
      _stremioSearchCatalogs = found;
    }
  }

  void _setQuery(String next) {
    if (next == _query) return;
    if (_searchController.text != next) {
      _searchController.value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
    }
    setState(() {
      _query = next;
    });
    _triggerFederatedSearch(next);
  }

  void _appendChar(String ch) => _setQuery('$_query$ch');

  void _backspace() {
    if (_query.isEmpty) return;
    _setQuery(_query.substring(0, _query.length - 1));
  }

  void _clearQuery() {
    _debounceTimer?.cancel();
    _searchSeq++;
    if (_searchController.text.isNotEmpty) {
      _searchController.clear();
    }
    _discoverMatchedKeys.clear();
    if (_hasNonDefaultFilters) {
      setState(() {
        _query = '';
        _hasActiveBrowseMode = true;
      });
      _triggerDiscoverBrowse();
    } else {
      setState(() {
        _query = '';
        _hasActiveBrowseMode = false;
        _isSearchingNetwork = false;
        for (final list in _resultsByBucket.values) {
          list.clear();
        }
      });
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isDisposed || !mounted) return;
      _safeFocus(_searchBarFocus);
    });
  }

  void _clearAllFilters() {
    _debounceTimer?.cancel();
    _searchSeq++;
    _discoverMatchedKeys.clear();
    setState(() {
      _selectedBucket = FloxSearchBucket.all;
      _selectedGenre = FloxGenres.all;
      _selectedProvider = null;
      _scopedProviderName = null;
      _scopedProviderIds = const [];
      _selectedLanguage = FloxDiscoverFilters.allLanguages;
      _selectedYear = FloxDiscoverFilters.allYears;
      _selectedMinScore = FloxDiscoverFilters.allRatings;
      _selectedCountry = FloxCountryCatalog.allCountries;
      _selectedSort = _sortOptions.first;
      if (_query.trim().isEmpty) {
        _hasActiveBrowseMode = false;
        _isSearchingNetwork = false;
        for (final list in _resultsByBucket.values) {
          list.clear();
        }
      }
    });
    if (_query.trim().isNotEmpty) {
      _triggerFederatedSearch(_query);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isDisposed || !mounted) return;
      _safeFocusFirst([_filterGenreFocus, _searchBarFocus]);
    });
  }

  KeyEventResult _handlePhysicalKeyboardEvent(FocusNode node, KeyEvent event) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    final key = event.logicalKey;
    if (key == LogicalKeyboardKey.backspace) {
      if (_query.isNotEmpty) {
        _backspace();
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }
    if (key == LogicalKeyboardKey.space && _query.isNotEmpty) {
      if (HardwareKeyboard.instance.isControlPressed ||
          HardwareKeyboard.instance.isMetaPressed) {
        return KeyEventResult.ignored;
      }
      // Allow physical spacebar typing when user isn't pressing Enter/Select
      _appendChar(' ');
      return KeyEventResult.handled;
    }
    final ch = event.character;
    if (ch != null && ch.length == 1) {
      final code = ch.codeUnitAt(0);
      if (code >= 33 && code <= 126) {
        _appendChar(ch);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  void _triggerFederatedSearch(String rawQuery) {
    final clean = rawQuery.trim();
    _debounceTimer?.cancel();
    final seq = ++_searchSeq;

    if (clean.isEmpty) {
      if (_hasNonDefaultFilters || _hasActiveBrowseMode) {
        _triggerDiscoverBrowse();
        return;
      }
      setState(() {
        _isSearchingNetwork = false;
        for (final list in _resultsByBucket.values) {
          list.clear();
        }
      });
      return;
    }

    _discoverMatchedKeys.clear();
    _hasActiveBrowseMode = false;

    // Debounce both local SQLite and federated network search by 350ms so
    // rapid typing or D-pad key presses never trigger continuous rebuilds.
    _debounceTimer = Timer(const Duration(milliseconds: 350), () {
      if (_isDisposed || !mounted || seq != _searchSeq) return;
      if (!_isSearchingNetwork) {
        setState(() => _isSearchingNetwork = true);
      }
      unawaited(_runInstantLocalSqliteSearch(clean, seq));
      unawaited(_runFederatedNetworkSearch(clean, seq));
    });
  }

  void _triggerDiscoverBrowse() {
    _debounceTimer?.cancel();
    _discoverMatchedKeys.clear();
    final seq = ++_searchSeq;
    setState(() {
      _hasActiveBrowseMode = true;
      _isSearchingNetwork = true;
    });
    _debounceTimer = Timer(const Duration(milliseconds: 120), () {
      if (_isDisposed || !mounted || seq != _searchSeq) return;
      unawaited(_runDiscoverBrowse(seq));
    });
  }

  Future<void> _runDiscoverBrowse(int seq) async {
    final db = FloxIptvDatabase.instance;
    final genreLabel = _selectedGenre.isAll ? 'All' : _selectedGenre.label;
    final yearStr =
        _selectedYear.exactYear != null ? '${_selectedYear.exactYear}' : 'All';
    final langLabel =
        _selectedLanguage.isAll ? 'All' : _selectedLanguage.label;
    final vodSort = switch (_selectedSort.id) {
      'top_rated' => 'rating_desc',
      'latest' => 'year_desc',
      _ => 'recent',
    };
    final minVote = _selectedMinScore.minVoteAverage ?? 0.0;
    final localVodMatchedKeys = <String>{};

    // 1. Immediate local-first IPTV VOD match so posters appear with zero freeze.
    try {
      final localMovies = await db.queryVodItems(
        kind: 'movie',
        genre: genreLabel,
        year: yearStr,
        minRating: minVote,
        language: langLabel,
        sortBy: vodSort,
        limit: 24,
      );
      final localSeries = await db.queryVodItems(
        kind: 'series',
        genre: genreLabel,
        year: yearStr,
        minRating: minVote,
        language: langLabel,
        sortBy: vodSort,
        limit: 24,
      );
      if (_isDisposed || !mounted || seq != _searchSeq) return;

      final localVodItems = <FloxFederatedSearchItem>[];
      final seenVod = <String>{};
      for (final v in [...localMovies.items, ...localSeries.items]) {
        if (!seenVod.add(v.id)) continue;
        if (!ParentalControlService.instance.isAdultUnlocked &&
            (ParentalControlService.instance.isAdultIptvText(v.name) ||
                ParentalControlService.instance.isAdultIptvText(v.group))) {
          continue;
        }
        final cat = FloxMediaTaxonomy.classify(
          mediaType: v.isSeries ? 'series' : 'movie',
          genreNames: [v.group],
          title: v.name,
        );
        final item = FloxFederatedSearchItem(
          id: v.id,
          title: v.name,
          year: v.releaseDate,
          rating: v.rating,
          meta: '${cat.cardBadge} • ${v.group}',
          synopsis: v.plot.isNotEmpty ? v.plot : v.group,
          posterUrl: v.posterUrl,
          backdropUrl: v.backdropUrl.isNotEmpty ? v.backdropUrl : v.posterUrl,
          sourceBadge: 'IPTV VOD',
          bucket: FloxSearchBucket.iptvVod,
          mediaType: v.isSeries ? 'series' : 'movie',
          vodItem: v,
        );
        localVodItems.add(item);
        localVodMatchedKeys.add(item.dedupeKey);
      }
      _discoverMatchedKeys
        ..clear()
        ..addAll(localVodMatchedKeys);
      setState(() {
        _resultsByBucket[FloxSearchBucket.iptvVod] = localVodItems;
      });
    } catch (_) {}

    if (_isDisposed || !mounted || seq != _searchSeq) return;

    // 2. Single-page lightweight TMDB discover fetch (deferred, non-blocking).
    final apiKey = FloxSettingsStore.tmdbApiKey.trim();
    if (apiKey.isEmpty) {
      if (!_isDisposed && mounted && seq == _searchSeq) {
        setState(() => _isSearchingNetwork = false);
      }
      return;
    }

    final wantMovie = !_selectedGenre.forceTv &&
        (_selectedBucket == FloxSearchBucket.all ||
            _selectedBucket == FloxSearchBucket.movies);
    final wantTv = _selectedBucket == FloxSearchBucket.all ||
        _selectedBucket == FloxSearchBucket.series ||
        _selectedBucket == FloxSearchBucket.soap ||
        _selectedBucket == FloxSearchBucket.shows;

    final movieItems = <FloxFederatedSearchItem>[];
    final seriesItems = <FloxFederatedSearchItem>[];
    final soapItems = <FloxFederatedSearchItem>[];
    final showsItems = <FloxFederatedSearchItem>[];
    final fetchedMatchedKeys = <String>{};
    final dateRange = _selectedYear.resolveDateRange();
    final parental = ParentalControlService.instance;

    Future<void> fetchDiscover(bool isTv) async {
      final useTrendingEndpoint = _selectedSort.isTrending &&
          _selectedGenre.isAll &&
          _selectedProvider == null &&
          _selectedCountry.code == 'ALL' &&
          _selectedLanguage.isAll &&
          _selectedYear.isAll &&
          _selectedMinScore.isAll;
      final params = <String, String>{
        'language': 'en-US',
        'page': '1',
        if (!useTrendingEndpoint)
          'sort_by':
              isTv ? _selectedSort.tvSortBy : _selectedSort.movieSortBy,
        if (!useTrendingEndpoint)
          'include_adult':
              parental.isAdultUnlocked && _selectedGenre.includeAdult
                  ? 'true'
                  : 'false',
      };
      if (!useTrendingEndpoint && _selectedSort.minVoteCount > 0) {
        params['vote_count.gte'] = '${_selectedSort.minVoteCount}';
      }
      if (!useTrendingEndpoint) {
        final genreQuery = isTv
            ? (_selectedBucket == FloxSearchBucket.soap
                ? FloxMediaTaxonomy.soapGenreId
                : _selectedBucket == FloxSearchBucket.shows
                    ? FloxMediaTaxonomy.showsGenreQuery
                    : _selectedGenre.tvGenreQuery)
            : _selectedGenre.movieGenreQuery;
        if (genreQuery.isNotEmpty) {
          params['with_genres'] = genreQuery;
        }
        if (isTv &&
            _selectedBucket == FloxSearchBucket.series &&
            _selectedGenre.id != 'reality') {
          params['without_genres'] = FloxMediaTaxonomy.unscriptedExcludedGenres;
        }
        final activeProvider = _selectedProvider;
        if (activeProvider != null) {
          final settingsRegion =
              FloxSettingsStore.watchRegion.trim().toUpperCase();
          final watchRegion =
              activeProvider.supportedRegions.contains(settingsRegion)
                  ? settingsRegion
                  : activeProvider.defaultRegion;
          final provQuery = activeProvider.providerQueryForRegion(watchRegion);
          if (provQuery.isNotEmpty) {
            params['with_watch_providers'] = provQuery;
            params['watch_region'] = watchRegion;
          }
        }
        if (_selectedCountry.code != 'ALL') {
          params['with_origin_country'] = _selectedCountry.code;
        }
        if (!_selectedLanguage.isAll) {
          params['with_original_language'] = _selectedLanguage.code;
        }
        if (_selectedYear.exactYear != null) {
          params[isTv ? 'first_air_date_year' : 'primary_release_year'] =
              '${_selectedYear.exactYear}';
        } else {
          if (dateRange.gte != null && dateRange.gte!.isNotEmpty) {
            params[isTv ? 'first_air_date.gte' : 'primary_release_date.gte'] =
                dateRange.gte!;
          }
          if (dateRange.lte != null && dateRange.lte!.isNotEmpty) {
            params[isTv ? 'first_air_date.lte' : 'primary_release_date.lte'] =
                dateRange.lte!;
          }
        }
        if (_selectedMinScore.minVoteAverage != null) {
          params['vote_average.gte'] =
              _selectedMinScore.minVoteAverage!.toStringAsFixed(1);
          params['vote_count.gte'] = params['vote_count.gte'] ?? '15';
        } else if (_selectedMinScore.isUnrated) {
          params.remove('vote_count.gte');
          params.remove('vote_average.gte');
          params['vote_count.lte'] = '0';
          params['vote_average.lte'] = '0';
        }
      }

      final enforced = parental.enforceTmdbDiscoverParams(
        params,
        isDiscoverEndpoint: !useTrendingEndpoint,
        isTv: isTv,
      );
      final endpoint = useTrendingEndpoint
          ? (isTv ? '/3/trending/tv/week' : '/3/trending/movie/week')
          : (isTv ? '/3/discover/tv' : '/3/discover/movie');
      try {
        final req = FloxIptvIngestionService.buildTmdbRequest(
          endpoint,
          queryParameters: enforced,
          apiKeyOrToken: apiKey,
        );
        final res = await FloxIptvIngestionService.resilientGet(
          req.uri.toString(),
          extraHeaders: req.headers,
          timeout: const Duration(seconds: 8),
        );
        if (res.statusCode != 200) return;
        final decoded =
            jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        final list =
            (decoded is Map ? decoded['results'] as List? : null) ?? const [];
        for (final raw in list) {
          if (raw is! Map) continue;
          final rawMap = Map<String, dynamic>.from(raw);
          if (!parental.isAdultUnlocked && parental.isAdultTmdbItem(rawMap)) {
            continue;
          }
          final id = (raw['id'] ?? '').toString().trim();
          final title = (isTv
                  ? (raw['name'] ?? raw['original_name'] ?? '')
                  : (raw['title'] ?? raw['original_title'] ?? ''))
              .toString()
              .trim();
          if (id.isEmpty || title.isEmpty) continue;
          final release = (isTv
                  ? (raw['first_air_date'] ?? '')
                  : (raw['release_date'] ?? ''))
              .toString()
              .trim();
          final year = release.length >= 4 ? release.substring(0, 4) : '';
          final vote = raw['vote_average'] is num
              ? (raw['vote_average'] as num).toStringAsFixed(1)
              : '';
          final posterPath = (raw['poster_path'] ?? '').toString().trim();
          final backdropPath = (raw['backdrop_path'] ?? '').toString().trim();
          final posterUrl = posterPath.isNotEmpty
              ? 'https://image.tmdb.org/t/p/w500$posterPath'
              : (backdropPath.isNotEmpty
                  ? 'https://image.tmdb.org/t/p/w500$backdropPath'
                  : '');
          final backdropUrl = backdropPath.isNotEmpty
              ? 'https://image.tmdb.org/t/p/w780$backdropPath'
              : posterUrl;
          final rawGenreIds = (raw['genre_ids'] as List?) ?? const [];
          final cat = isTv
              ? FloxMediaTaxonomy.classify(
                  mediaType: 'series',
                  genreIds: rawGenreIds,
                  title: title,
                )
              : FloxMediaCategory.movies;
          final bucket = switch (cat) {
            FloxMediaCategory.soap => FloxSearchBucket.soap,
            FloxMediaCategory.shows => FloxSearchBucket.shows,
            FloxMediaCategory.series => FloxSearchBucket.series,
            _ => FloxSearchBucket.movies,
          };
          final item = FloxFederatedSearchItem(
            id: id,
            title: title,
            year: year,
            rating: vote == '0.0' ? '' : vote,
            meta: [
              cat.cardBadge,
              if (year.isNotEmpty) year,
              'TMDB',
            ].join(' • '),
            synopsis: (raw['overview'] ?? '').toString().trim(),
            posterUrl: posterUrl,
            backdropUrl: backdropUrl,
            sourceBadge: cat.label,
            bucket: bucket,
            mediaType: isTv ? 'series' : 'movie',
          );
          fetchedMatchedKeys.add(item.dedupeKey);
          switch (bucket) {
            case FloxSearchBucket.soap:
              soapItems.add(item);
              break;
            case FloxSearchBucket.shows:
              showsItems.add(item);
              break;
            case FloxSearchBucket.series:
              seriesItems.add(item);
              break;
            default:
              movieItems.add(item);
              break;
          }
        }
      } catch (_) {}
    }

    await Future.wait([
      if (wantMovie) fetchDiscover(false),
      if (wantTv) fetchDiscover(true),
    ]);

    if (_isDisposed || !mounted || seq != _searchSeq) return;

    _discoverMatchedKeys
      ..clear()
      ..addAll(localVodMatchedKeys)
      ..addAll(fetchedMatchedKeys);
    setState(() {
      _resultsByBucket[FloxSearchBucket.movies] = movieItems;
      _resultsByBucket[FloxSearchBucket.series] = seriesItems;
      _resultsByBucket[FloxSearchBucket.soap] = soapItems;
      _resultsByBucket[FloxSearchBucket.shows] = showsItems;
      _resultsByBucket[FloxSearchBucket.liveTv] = [];
      _resultsByBucket[FloxSearchBucket.sports] = [];
      _resultsByBucket[FloxSearchBucket.addons] = [];
      _isSearchingNetwork = false;
    });
  }

  Future<void> _runInstantLocalSqliteSearch(String query, int seq) async {
    final db = FloxIptvDatabase.instance;
    final variants = FloxMediaTaxonomy.expandSearchQueryVariants(query);

    final vodFutures = variants.map(
      (v) => db.searchVodPrefixRanked(query: v, limit: 60),
    );
    final liveFutures = variants.map(
      (v) => db.queryLiveChannels(search: v, limit: 40),
    );

    final vodBatches = await Future.wait(vodFutures);
    final liveBatches = await Future.wait(liveFutures);

    if (!mounted || seq != _searchSeq) return;

    final seenVodIds = <String>{};
    final vodItems = <FloxFederatedSearchItem>[];
    for (final batch in vodBatches) {
      for (final v in batch) {
        if (!seenVodIds.add(v.id)) continue;
        if (!ParentalControlService.instance.isAdultUnlocked &&
            (ParentalControlService.instance.isAdultIptvText(v.name) ||
                ParentalControlService.instance.isAdultIptvText(v.group))) {
          continue;
        }
        final cat = FloxMediaTaxonomy.classify(
          mediaType: v.isSeries ? 'series' : 'movie',
          genreNames: [v.group],
          title: v.name,
        );
        vodItems.add(
          FloxFederatedSearchItem(
            id: v.id,
            title: v.name,
            year: v.releaseDate,
            rating: v.rating,
            meta: '${cat.cardBadge} • ${v.group}',
            synopsis: v.plot.isNotEmpty ? v.plot : v.group,
            posterUrl: v.posterUrl,
            backdropUrl: v.backdropUrl.isNotEmpty ? v.backdropUrl : v.posterUrl,
            sourceBadge: 'IPTV VOD',
            bucket: FloxSearchBucket.iptvVod,
            mediaType: v.isSeries ? 'series' : 'movie',
            vodItem: v,
          ),
        );
      }
    }

    await VerifiedSportsMatchStore.instance.ensureLoaded();
    final verifiedByChannelId = <String, VerifiedSportsMatchEntry>{};
    for (final v in VerifiedSportsMatchStore.instance.entries) {
      if (v.channelId.isNotEmpty) {
        verifiedByChannelId[v.channelId] = v;
      }
    }

    int qualityRank(String name) {
      final upper = name.toUpperCase();
      if (upper.contains('UHD') || upper.contains('4K')) return 4;
      if (upper.contains('FHD') || upper.contains('1080')) return 3;
      if (upper.contains('HD') || upper.contains('720')) return 2;
      return 1;
    }

    bool isSportsText(String text) {
      final lower = text.toLowerCase();
      const keywords = [
        'sport',
        'espn',
        'fox sports',
        'sky sports',
        'bein',
        'dazn',
        'nfl',
        'nba',
        'mlb',
        'nhl',
        'ufc',
        'f1',
        'formula 1',
        'cricket',
        'soccer',
        'football',
        'tennis',
        'golf',
        'tnt sports',
        'tsn',
        'star sports',
        'sony ten',
        'willow',
        'redzone',
      ];
      return keywords.any(lower.contains);
    }

    final seenLiveIds = <String>{};
    final liveItems = <FloxFederatedSearchItem>[];
    final sportsItems = <FloxFederatedSearchItem>[];
    final qLower = query.toLowerCase().trim();

    for (final batch in liveBatches) {
      for (final ch in batch.channels) {
        if (!seenLiveIds.add(ch.id)) continue;
        if (!ParentalControlService.instance.isAdultUnlocked &&
            (ParentalControlService.instance.isAdultIptvText(ch.name) ||
                ParentalControlService.instance.isAdultIptvText(ch.group))) {
          continue;
        }
        final verified = verifiedByChannelId[ch.id];
        final isVerified = verified != null;
        final badge = isVerified ? 'Verified • Live' : 'Live TV';
        final liveItem = FloxFederatedSearchItem(
          id: ch.id,
          title: ch.name,
          meta: isVerified
              ? 'Verified • ${ch.group.isNotEmpty ? ch.group : "Live TV"}'
              : (ch.group.isNotEmpty ? 'Live TV • ${ch.group}' : 'Live TV'),
          synopsis: ch.sourceName.isNotEmpty
              ? 'Live channel on ${ch.sourceName}'
              : 'Live IPTV channel',
          posterUrl: ch.backdropUrl,
          backdropUrl: ch.backdropUrl,
          sourceBadge: badge,
          bucket: FloxSearchBucket.liveTv,
          mediaType: 'live',
          liveChannel: ch,
        );
        liveItems.add(liveItem);

        if (isVerified ||
            isSportsText('${ch.name} ${ch.group}') ||
            isSportsText(qLower)) {
          sportsItems.add(
            FloxFederatedSearchItem(
              id: 'sport_${ch.id}',
              title: ch.name,
              meta: isVerified
                  ? 'Verified Sports • ${ch.group.isNotEmpty ? ch.group : "Live"}'
                  : 'Sports • ${ch.group.isNotEmpty ? ch.group : "Live"}',
              synopsis: ch.sourceName.isNotEmpty
                  ? 'Sports broadcast on ${ch.sourceName}'
                  : 'Live sports channel',
              posterUrl: ch.backdropUrl,
              backdropUrl: ch.backdropUrl,
              sourceBadge: isVerified ? 'Verified' : 'Sports',
              bucket: FloxSearchBucket.sports,
              mediaType: 'live',
              liveChannel: ch,
            ),
          );
        }
      }
    }

    // Add matching Sports leagues from SportsCatalog when query matches a league/sport.
    for (final league in SportsCatalog.leagues) {
      final hay = '${league.label} ${league.sport} ${league.defaultNetworks.join(" ")}'
          .toLowerCase();
      if (hay.contains(qLower)) {
        sportsItems.add(
          FloxFederatedSearchItem(
            id: 'league_${league.key}',
            title: '${league.label} (${league.sport})',
            meta: 'Sports League • ${league.defaultNetworks.take(3).join(", ")}',
            synopsis: 'Live scores, schedules & verified streams in SportsHub',
            posterUrl: '',
            backdropUrl: '',
            sourceBadge: 'SportsHub',
            bucket: FloxSearchBucket.sports,
            mediaType: 'sports',
          ),
        );
      }
    }

    int compareChannels(FloxFederatedSearchItem a, FloxFederatedSearchItem b) {
      final aVerified = a.sourceBadge.contains('Verified') ? 1 : 0;
      final bVerified = b.sourceBadge.contains('Verified') ? 1 : 0;
      if (aVerified != bVerified) return bVerified.compareTo(aVerified);
      final aQ = qualityRank(a.title);
      final bQ = qualityRank(b.title);
      if (aQ != bQ) return bQ.compareTo(aQ);
      return a.title.compareTo(b.title);
    }

    liveItems.sort(compareChannels);
    sportsItems.sort(compareChannels);

    setState(() {
      _resultsByBucket[FloxSearchBucket.iptvVod] = vodItems;
      _resultsByBucket[FloxSearchBucket.liveTv] = liveItems;
      _resultsByBucket[FloxSearchBucket.sports] = sportsItems;
    });
  }

  void _openSearchOmAiOverlay() {
    final stateSummary = [
      if (_query.trim().isNotEmpty) 'query="${_query.trim()}"',
      'category=${_selectedBucket.name}',
      if (!_selectedGenre.isAll) 'genre=${_selectedGenre.label}',
      if (_selectedProvider != null) 'ott=${_selectedProvider!.name}',
      if (!_selectedLanguage.isAll) 'lang=${_selectedLanguage.label}',
      if (!_selectedYear.isAll) 'year=${_selectedYear.label}',
      if (!_selectedMinScore.isAll) 'rating=${_selectedMinScore.label}',
    ].join(', ');
    showOmAiOverlay(
      context: context,
      currentScreenContext: OmAiScreenContext.home,
      routeLabel: 'Search ($stateSummary)',
      activeProfileId: FloxProfileStorage.activeProfileId,
      returnFocusNode: _omAiBtnFocus,
      onToolCall: _applyOmAiSearchTool,
    );
  }

  void _applyOmAiSearchTool(OmAiToolCall tool) {
    if (_isDisposed || !mounted) return;
    final args = tool.args;
    final q = (args['query'] ?? '').toString().trim();
    final catRaw = (args['category'] ?? '').toString().toLowerCase().trim();
    final genreRaw = (args['genre'] ?? '').toString().toLowerCase().trim();
    final ottRaw = (args['ott'] ?? '').toString().toLowerCase().trim();
    final langRaw = (args['lang'] ?? '').toString().toLowerCase().trim();
    final yearRaw = (args['year'] ?? '').toString().trim();
    final ratingRaw = (args['rating'] ?? '').toString().toLowerCase().trim();

    setState(() {
      if (q.isNotEmpty) {
        _query = q;
        _searchController.text = q;
      }
      if (catRaw.isNotEmpty) {
        _selectedBucket = switch (catRaw) {
          'movies' => FloxSearchBucket.movies,
          'series' => FloxSearchBucket.series,
          'soap' => FloxSearchBucket.soap,
          'shows' => FloxSearchBucket.shows,
          'reality' => FloxSearchBucket.reality,
          'people' || 'actors' || 'directors' => FloxSearchBucket.people,
          'live_tv' => FloxSearchBucket.liveTv,
          'sports' || 'live_sports' => FloxSearchBucket.sports,
          'iptv_vod' => FloxSearchBucket.iptvVod,
          'addons' => FloxSearchBucket.addons,
          _ => FloxSearchBucket.all,
        };
      }
      if (genreRaw.isNotEmpty) {
        final visibleGenres = FloxGenres.visibleForProfile(
          isKid: ParentalControlService.instance.isKidProfile,
          explicitBlockedGenres: ParentalControlService.instance.blockedGenres,
        );
        final match = visibleGenres.where((g) =>
            g.id.toLowerCase() == genreRaw ||
            g.label.toLowerCase() == genreRaw ||
            g.label.toLowerCase().contains(genreRaw));
        if (match.isNotEmpty) _selectedGenre = match.first;
      }
      if (ottRaw.isNotEmpty) {
        final match = _ottProviders.where((p) =>
            p.id.toLowerCase() == ottRaw ||
            p.name.toLowerCase().contains(ottRaw));
        if (match.isNotEmpty) _selectedProvider = match.first;
      }
      if (langRaw.isNotEmpty) {
        final match = FloxDiscoverFilters.languages.where((l) =>
            l.code.toLowerCase() == langRaw ||
            l.label.toLowerCase().contains(langRaw));
        if (match.isNotEmpty) _selectedLanguage = match.first;
      }
      if (yearRaw.isNotEmpty) {
        final match = FloxDiscoverFilters.years.where((y) =>
            y.label.toLowerCase().contains(yearRaw.toLowerCase()) ||
            '${y.exactYear ?? ''}' == yearRaw);
        if (match.isNotEmpty) _selectedYear = match.first;
      }
      if (ratingRaw.isNotEmpty) {
        final numDigit = RegExp(r'\d+').firstMatch(ratingRaw)?.group(0) ?? '';
        final match = FloxDiscoverFilters.ratings.where((r) =>
            r.label.toLowerCase().contains(ratingRaw) ||
            (numDigit.isNotEmpty && r.label.contains(numDigit)));
        if (match.isNotEmpty) _selectedMinScore = match.first;
      }
      _hasActiveBrowseMode = _hasNonDefaultFilters;
    });

    if (_query.trim().isNotEmpty) {
      _triggerFederatedSearch(_query.trim());
    } else if (_hasActiveBrowseMode) {
      _triggerDiscoverBrowse();
    }
  }

  Future<List<FloxFederatedSearchItem>> _fetchTmdbPersonSearch({
    required String apiKey,
    required String query,
  }) async {
    if (apiKey.isEmpty || query.trim().isEmpty) return const [];
    try {
      final res = await FloxIptvIngestionService.getTmdb(
        '/3/search/person',
        apiKeyOrToken: apiKey,
        queryParameters: {
          'query': query.trim(),
          'page': '1',
          'include_adult':
              ParentalControlService.instance.isAdultUnlocked.toString(),
        },
        timeout: const Duration(seconds: 7),
      );
      if (res.statusCode != 200) return const [];
      final dec = jsonDecode(res.body);
      final results = (dec is Map ? dec['results'] : null) as List? ?? const [];
      final adultUnlocked = ParentalControlService.instance.isAdultUnlocked;
      final out = <FloxFederatedSearchItem>[];
      for (final raw in results.take(18)) {
        if (raw is! Map) continue;
        if (!adultUnlocked && raw['adult'] == true) continue;
        final pid = (raw['id'] as num?)?.toInt();
        final name = (raw['name'] ?? '').toString().trim();
        if (pid == null || pid <= 0 || name.isEmpty) continue;
        final dept = (raw['known_for_department'] ?? 'Actor').toString().trim();
        final profilePath = (raw['profile_path'] ?? '').toString().trim();
        final avatarUrl = profilePath.isNotEmpty
            ? FloxPosterArtwork.normalizeImageUrl(profilePath, isAvatar: true)
            : '';
        final knownForRaw = (raw['known_for'] as List?) ?? const [];
        final knownTitles = knownForRaw
            .whereType<Map>()
            .map((e) => (e['title'] ?? e['name'] ?? '').toString().trim())
            .where((t) => t.isNotEmpty)
            .take(3)
            .join(', ');
        final entry = CastCreditEntry(
          name: name,
          roleLabel: dept,
          avatarUrl: avatarUrl.isNotEmpty ? avatarUrl : null,
          tmdbPersonId: pid,
        );
        out.add(
          FloxFederatedSearchItem(
            id: 'person:$pid',
            title: name,
            meta: knownTitles.isNotEmpty ? '$dept • $knownTitles' : dept,
            synopsis: knownTitles.isNotEmpty ? 'Known for: $knownTitles' : dept,
            posterUrl: avatarUrl,
            backdropUrl: avatarUrl,
            sourceBadge: dept,
            bucket: FloxSearchBucket.people,
            mediaType: 'person',
            personEntry: entry,
          ),
        );
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _runFederatedNetworkSearch(String query, int seq) async {
    final apiKey = FloxSettingsStore.tmdbApiKey.trim();
    final variants = FloxMediaTaxonomy.expandSearchQueryVariants(query);

    final movieMap = <String, FloxFederatedSearchItem>{};
    final seriesMap = <String, FloxFederatedSearchItem>{};
    final soapMap = <String, FloxFederatedSearchItem>{};
    final showsMap = <String, FloxFederatedSearchItem>{};
    final realityMap = <String, FloxFederatedSearchItem>{};
    final peopleMap = <String, FloxFederatedSearchItem>{};
    final addonsMap = <String, FloxFederatedSearchItem>{};

    void addDeduped(
      Map<String, FloxFederatedSearchItem> target,
      FloxFederatedSearchItem item,
    ) {
      final k = item.dedupeKey;
      final existing = target[k];
      if (existing == null) {
        target[k] = item;
      } else if (existing.posterUrl.isEmpty && item.posterUrl.isNotEmpty) {
        target[k] = item;
      }
    }

    void routeTvItem(FloxFederatedSearchItem item) {
      switch (item.bucket) {
        case FloxSearchBucket.soap:
          addDeduped(soapMap, item);
          break;
        case FloxSearchBucket.reality:
          addDeduped(realityMap, item);
          break;
        case FloxSearchBucket.shows:
          addDeduped(showsMap, item);
          break;
        default:
          addDeduped(seriesMap, item);
          break;
      }
    }

    final tasks = <Future<void>>[];

    // 1. Deep Multi-Page TMDB Search (Movies, TV, and Multi across query variants)
    if (apiKey.isNotEmpty) {
      final isScoped =
          _scopedProviderName != null && _scopedProviderIds.isNotEmpty;
      final maxVariants = isScoped ? 1 : variants.length;
      for (int vIdx = 0; vIdx < maxVariants; vIdx++) {
        final qVariant = variants[vIdx];
        final maxPages = isScoped ? 2 : (vIdx == 0 ? 3 : 1);
        for (int page = 1; page <= maxPages; page++) {
          tasks.add(_fetchTmdbSearchPage(
            apiKey: apiKey,
            query: qVariant,
            isTv: false,
            page: page,
          ).then((res) {
            if (vIdx == 0 && page == 1) _movieTmdbTotalPages = res.totalPages;
            for (final item in res.items) {
              addDeduped(movieMap, item);
            }
          }));
          tasks.add(_fetchTmdbSearchPage(
            apiKey: apiKey,
            query: qVariant,
            isTv: true,
            page: page,
          ).then((res) {
            if (vIdx == 0 && page == 1) _seriesTmdbTotalPages = res.totalPages;
            for (final item in res.items) {
              routeTvItem(item);
            }
          }));
        }
        // Also query /3/search/multi on page 1 so compound reality/talk hits surface cleanly
        if (!isScoped) {
          tasks.add(_fetchTmdbMultiSearchPage(
            apiKey: apiKey,
            query: qVariant,
            page: 1,
          ).then((items) {
            for (final item in items) {
              if (item.mediaType == 'movie') {
                addDeduped(movieMap, item);
              } else {
                routeTvItem(item);
              }
            }
          }));
        }
      }
      _movieTmdbPageLoaded = isScoped ? 2 : 3;
      _seriesTmdbPageLoaded = isScoped ? 2 : 3;

      // Also search Actors / Actresses / Directors in parallel via TMDB /3/search/person
      tasks.add(
        _fetchTmdbPersonSearch(
          apiKey: apiKey,
          query: variants.first,
        ).then((people) {
          for (final p in people) {
            peopleMap.putIfAbsent(p.id, () => p);
          }
        }),
      );
    }

    // 2. All Installed Stremio Catalog Addons declaring "search"
    if (_scopedProviderName == null || _scopedProviderIds.isEmpty) {
      for (final cat in _stremioSearchCatalogs) {
        for (final qVariant in variants.take(2)) {
          tasks.add(_fetchStremioSearchCatalog(cat, qVariant).then((items) {
            for (final item in items) {
              addDeduped(
                addonsMap,
                FloxFederatedSearchItem(
                  id: item.id,
                  imdbId: item.imdbId,
                title: item.title,
                year: item.year,
                rating: item.rating,
                meta: item.meta,
                synopsis: item.synopsis,
                posterUrl: item.posterUrl,
                backdropUrl: item.backdropUrl,
                sourceBadge: item.sourceBadge,
                bucket: FloxSearchBucket.addons,
                mediaType: item.mediaType,
              ),
            );
            if (cat.type == 'series') {
              routeTvItem(item);
            } else {
              addDeduped(movieMap, item);
            }
          }
        }));
      }
    }
    }

    await Future.wait(tasks);
    if (!mounted || seq != _searchSeq) return;

    // If scoped to a specific OTT platform, filter TMDB items by watch/providers
    if (_scopedProviderName != null &&
        _scopedProviderIds.isNotEmpty &&
        apiKey.isNotEmpty) {
      final providerSet = _scopedProviderIds.toSet();
      Future<bool> isAvailableOnPlatform(FloxFederatedSearchItem item) async {
        final rawId = item.id.replaceFirst('tmdb:', '').trim();
        if (rawId.isEmpty) return false;
        final kind = item.mediaType == 'series' ? 'tv' : 'movie';
        try {
          final res = await FloxIptvIngestionService.getTmdb(
            '/3/$kind/$rawId/watch/providers',
            apiKeyOrToken: apiKey,
            timeout: const Duration(seconds: 4),
          );
          if (res.statusCode != 200) return false;
          final dec = jsonDecode(res.body);
          final results = dec is Map ? dec['results'] : null;
          if (results is! Map) return false;
          final regionsToCheck = <String>{_scopedProviderRegion, 'US', 'IN'};
          for (final reg in regionsToCheck) {
            final regData = results[reg];
            if (regData is! Map) continue;
            for (final bucket in const ['flatrate', 'free', 'ads', 'rent', 'buy']) {
              final list = regData[bucket];
              if (list is List) {
                for (final p in list) {
                  if (p is Map && providerSet.contains(p['provider_id'])) {
                    return true;
                  }
                }
              }
            }
          }
          return false;
        } catch (_) {
          return false;
        }
      }

      Future<void> filterMap(Map<String, FloxFederatedSearchItem> map) async {
        final entries = map.entries.take(16).toList();
        final checks = await Future.wait(
          entries.map((e) => isAvailableOnPlatform(e.value)),
        );
        map.clear();
        for (int i = 0; i < entries.length; i++) {
          if (checks[i]) {
            map[entries[i].key] = entries[i].value;
          }
        }
      }

      await Future.wait([
        filterMap(movieMap),
        filterMap(seriesMap),
        filterMap(soapMap),
        filterMap(showsMap),
      ]);
      if (!mounted || seq != _searchSeq) return;
    }

    var movieList = movieMap.values.toList();
    var seriesList = seriesMap.values.toList();
    var soapList = soapMap.values.toList();
    var showsList = showsMap.values.toList();
    final realityList = realityMap.values.toList();
    final peopleList = peopleMap.values.toList();
    var addonsList = addonsMap.values.toList();

    // Proactively resolve missing/metahub posters across all platforms so zero cards render blank
    movieList = await _resolveWebPostersForTopItems(movieList, limit: 12);
    if (!mounted || seq != _searchSeq) return;
    seriesList = await _resolveWebPostersForTopItems(seriesList, limit: 12);
    if (!mounted || seq != _searchSeq) return;
    soapList = await _resolveWebPostersForTopItems(soapList, limit: 12);
    if (!mounted || seq != _searchSeq) return;
    showsList = await _resolveWebPostersForTopItems(showsList, limit: 12);
    if (!mounted || seq != _searchSeq) return;
    addonsList = await _resolveWebPostersForTopItems(addonsList, limit: 12);
    if (!mounted || seq != _searchSeq) return;

    setState(() {
      _resultsByBucket[FloxSearchBucket.movies] = movieList;
      _resultsByBucket[FloxSearchBucket.series] = seriesList;
      _resultsByBucket[FloxSearchBucket.soap] = soapList;
      _resultsByBucket[FloxSearchBucket.shows] = showsList;
      _resultsByBucket[FloxSearchBucket.reality] = realityList;
      _resultsByBucket[FloxSearchBucket.people] = peopleList;
      _resultsByBucket[FloxSearchBucket.addons] = addonsList;
      _isSearchingNetwork = false;
    });

    _precacheTopPosters([
      ...movieList.take(4),
      ...seriesList.take(4),
      ...soapList.take(2),
      ...showsList.take(2),
    ]);
  }

  Future<List<FloxFederatedSearchItem>> _resolveWebPostersForTopItems(
    List<FloxFederatedSearchItem> items, {
    int limit = 8,
  }) async {
    final head = items.take(limit).toList();
    final updatedHead = await Future.wait(head.map((item) async {
      final isMetahub = item.posterUrl.contains('images.metahub.space');
      if (item.posterUrl.isNotEmpty && !isMetahub) return item;
      final resolved = await _TmdbPosterResolver.resolvePoster(
        imdbId: item.imdbId,
        title: item.title,
        year: item.year,
        mediaType: item.mediaType,
      );
      if (resolved == null || resolved.isEmpty) return item;
      return FloxFederatedSearchItem(
        id: item.id,
        imdbId: item.imdbId,
        title: item.title,
        year: item.year,
        rating: item.rating,
        meta: item.meta,
        synopsis: item.synopsis,
        posterUrl: resolved,
        backdropUrl:
            item.backdropUrl.isEmpty || item.backdropUrl.contains('metahub')
                ? resolved
                : item.backdropUrl,
        sourceBadge: item.sourceBadge,
        bucket: item.bucket,
        mediaType: item.mediaType,
        vodItem: item.vodItem,
        mediaServerRecord: item.mediaServerRecord,
      );
    }));
    return [...updatedHead, ...items.skip(limit)];
  }

  void _precacheTopPosters(List<FloxFederatedSearchItem> items) {
    if (!mounted) return;
    for (final item in items) {
      final url = item.posterUrl.trim();
      if (url.isEmpty) continue;
      if (kIsWeb && url.contains('images.metahub.space')) continue;
      unawaited(
        precacheImage(
          ResizeImage(NetworkImage(url), width: 260),
          context,
        ).catchError((_) {}),
      );
    }
  }

  Future<({List<FloxFederatedSearchItem> items, int totalPages})>
      _fetchTmdbSearchPage({
    required String apiKey,
    required String query,
    required bool isTv,
    required int page,
  }) async {
    try {
      final req = FloxIptvIngestionService.buildTmdbRequest(
        isTv ? '/3/search/tv' : '/3/search/movie',
        queryParameters: {
          'query': query,
          'include_adult': 'false',
          'language': 'en-US',
          'page': '$page',
        },
        apiKeyOrToken: apiKey,
      );
      final res = await FloxIptvIngestionService.resilientGet(
        req.uri.toString(),
        extraHeaders: req.headers,
        timeout: const Duration(seconds: 8),
      );
      if (res.statusCode != 200) return (items: const <FloxFederatedSearchItem>[], totalPages: 1);
      final decoded =
          jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
      final list =
          (decoded is Map ? decoded['results'] as List? : null) ?? const [];
      final totalPages = decoded is Map && decoded['total_pages'] is int
          ? (decoded['total_pages'] as int).clamp(1, 20)
          : 1;

      final out = <FloxFederatedSearchItem>[];
      for (final raw in list) {
        if (raw is! Map) continue;
        final rawMap = Map<String, dynamic>.from(raw);
        if (!ParentalControlService.instance.isAdultUnlocked &&
            ParentalControlService.instance.isAdultTmdbItem(rawMap)) {
          continue;
        }
        final id = (raw['id'] ?? '').toString().trim();
        final title = (isTv
                ? (raw['name'] ?? raw['original_name'] ?? '')
                : (raw['title'] ?? raw['original_title'] ?? ''))
            .toString()
            .trim();
        if (id.isEmpty || title.isEmpty) continue;
        final release = (isTv
                ? (raw['first_air_date'] ?? '')
                : (raw['release_date'] ?? ''))
            .toString()
            .trim();
        final year = release.length >= 4 ? release.substring(0, 4) : '';
        final vote = raw['vote_average'] is num
            ? (raw['vote_average'] as num).toStringAsFixed(1)
            : '';
        final posterPath = (raw['poster_path'] ?? '').toString().trim();
        final backdropPath = (raw['backdrop_path'] ?? '').toString().trim();
        final posterUrl = posterPath.isNotEmpty
            ? 'https://image.tmdb.org/t/p/w500$posterPath'
            : (backdropPath.isNotEmpty
                ? 'https://image.tmdb.org/t/p/w500$backdropPath'
                : '');
        final backdropUrl = backdropPath.isNotEmpty
            ? 'https://image.tmdb.org/t/p/w780$backdropPath'
            : posterUrl;

        final rawGenreIds =
            (raw['genre_ids'] as List?) ?? const [];
        final cat = isTv
            ? FloxMediaTaxonomy.classify(
                mediaType: 'series',
                genreIds: rawGenreIds,
                title: title,
              )
            : FloxMediaCategory.movies;
        final bucket = switch (cat) {
          FloxMediaCategory.soap => FloxSearchBucket.soap,
          FloxMediaCategory.shows => rawGenreIds
                  .any((g) => (g as num?)?.toInt() == 10764)
              ? FloxSearchBucket.reality
              : FloxSearchBucket.shows,
          FloxMediaCategory.series => FloxSearchBucket.series,
          _ => FloxSearchBucket.movies,
        };

        out.add(FloxFederatedSearchItem(
          id: id,
          title: title,
          year: year,
          rating: vote == '0.0' ? '' : vote,
          meta: [
            cat.cardBadge,
            if (year.isNotEmpty) year,
            'TMDB',
          ].join(' • '),
          synopsis: (raw['overview'] ?? '').toString().trim(),
          posterUrl: posterUrl,
          backdropUrl: backdropUrl,
          sourceBadge: cat.label,
          bucket: bucket,
          mediaType: isTv ? 'series' : 'movie',
        ));
      }
      return (items: out, totalPages: totalPages);
    } catch (_) {
      return (items: const <FloxFederatedSearchItem>[], totalPages: 1);
    }
  }

  Future<List<FloxFederatedSearchItem>> _fetchTmdbMultiSearchPage({
    required String apiKey,
    required String query,
    int page = 1,
  }) async {
    try {
      final req = FloxIptvIngestionService.buildTmdbRequest(
        '/3/search/multi',
        queryParameters: {
          'query': query,
          'include_adult': 'false',
          'language': 'en-US',
          'page': '$page',
        },
        apiKeyOrToken: apiKey,
      );
      final res = await FloxIptvIngestionService.resilientGet(
        req.uri.toString(),
        extraHeaders: req.headers,
        timeout: const Duration(seconds: 8),
      );
      if (res.statusCode != 200) return const [];
      final decoded =
          jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
      final list =
          (decoded is Map ? decoded['results'] as List? : null) ?? const [];
      final out = <FloxFederatedSearchItem>[];
      for (final raw in list) {
        if (raw is! Map) continue;
        final mType = (raw['media_type'] ?? '').toString().trim().toLowerCase();
        if (mType != 'movie' && mType != 'tv') continue;
        final isTv = mType == 'tv';
        final rawMap = Map<String, dynamic>.from(raw);
        if (!ParentalControlService.instance.isAdultUnlocked &&
            ParentalControlService.instance.isAdultTmdbItem(rawMap)) {
          continue;
        }
        final id = (raw['id'] ?? '').toString().trim();
        final title = (isTv
                ? (raw['name'] ?? raw['original_name'] ?? '')
                : (raw['title'] ?? raw['original_title'] ?? ''))
            .toString()
            .trim();
        if (id.isEmpty || title.isEmpty) continue;
        final release = (isTv
                ? (raw['first_air_date'] ?? '')
                : (raw['release_date'] ?? ''))
            .toString()
            .trim();
        final year = release.length >= 4 ? release.substring(0, 4) : '';
        final vote = raw['vote_average'] is num
            ? (raw['vote_average'] as num).toStringAsFixed(1)
            : '';
        final posterPath = (raw['poster_path'] ?? '').toString().trim();
        final backdropPath = (raw['backdrop_path'] ?? '').toString().trim();
        final posterUrl = posterPath.isNotEmpty
            ? 'https://image.tmdb.org/t/p/w500$posterPath'
            : (backdropPath.isNotEmpty
                ? 'https://image.tmdb.org/t/p/w500$backdropPath'
                : '');
        final backdropUrl = backdropPath.isNotEmpty
            ? 'https://image.tmdb.org/t/p/w780$backdropPath'
            : posterUrl;
        final rawGenreIds = (raw['genre_ids'] as List?) ?? const [];
        final cat = isTv
            ? FloxMediaTaxonomy.classify(
                mediaType: 'series',
                genreIds: rawGenreIds,
                title: title,
              )
            : FloxMediaCategory.movies;
        final bucket = switch (cat) {
          FloxMediaCategory.soap => FloxSearchBucket.soap,
          FloxMediaCategory.shows => rawGenreIds
                  .any((g) => (g as num?)?.toInt() == 10764)
              ? FloxSearchBucket.reality
              : FloxSearchBucket.shows,
          FloxMediaCategory.series => FloxSearchBucket.series,
          _ => FloxSearchBucket.movies,
        };
        out.add(FloxFederatedSearchItem(
          id: id,
          title: title,
          year: year,
          rating: vote == '0.0' ? '' : vote,
          meta: [
            cat.cardBadge,
            if (year.isNotEmpty) year,
            'TMDB',
          ].join(' • '),
          synopsis: (raw['overview'] ?? '').toString().trim(),
          posterUrl: posterUrl,
          backdropUrl: backdropUrl,
          sourceBadge: cat.label,
          bucket: bucket,
          mediaType: isTv ? 'series' : 'movie',
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<List<FloxFederatedSearchItem>> _fetchStremioSearchCatalog(
    _StremioSearchCatalog cat,
    String query,
  ) async {
    try {
      final targetId = '${cat.id}/search=${Uri.encodeComponent(query)}';
      final url = FloxPlaybackProviderService.buildStremioResourceUrl(
        cat.manifestUrl,
        resource: 'catalog',
        mediaType: cat.type,
        targetId: targetId,
      );
      if (url.isEmpty) return const [];
      final res = await FloxIptvIngestionService.resilientGet(
        url,
        timeout: const Duration(seconds: 7),
      );
      if (res.statusCode != 200) return const [];
      final decoded =
          jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
      final metas =
          (decoded is Map ? decoded['metas'] as List? : null) ?? const [];
      final out = <FloxFederatedSearchItem>[];
      for (final raw in metas) {
        if (raw is! Map) continue;
        final rawId = (raw['imdb_id'] ?? raw['id'] ?? '').toString().trim();
        final title = (raw['name'] ?? raw['title'] ?? '').toString().trim();
        if (rawId.isEmpty || title.isEmpty) continue;
        final year = (raw['releaseInfo'] ?? raw['year'] ?? '').toString().trim();
        final year4 = year.length >= 4 ? year.substring(0, 4) : year;
        final poster = (raw['poster'] ?? '').toString().trim();
        final backdrop = (raw['background'] ?? poster).toString().trim();
        final rating = (raw['imdbRating'] ?? '').toString().trim();
        final isSeries = cat.type == 'series';

        out.add(FloxFederatedSearchItem(
          id: rawId,
          imdbId: rawId.startsWith('tt') ? rawId : '',
          title: title,
          year: year4,
          rating: rating,
          meta: [
            isSeries ? 'Series' : 'Movie',
            if (year4.isNotEmpty) year4,
            cat.addonName,
          ].join(' • '),
          synopsis: (raw['description'] ?? '').toString().trim(),
          posterUrl: poster,
          backdropUrl: backdrop,
          sourceBadge: cat.addonName,
          bucket: isSeries ? FloxSearchBucket.series : FloxSearchBucket.movies,
          mediaType: cat.type,
        ));
      }
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _loadMoreTmdb(FloxSearchBucket bucket) async {
    final apiKey = FloxSettingsStore.tmdbApiKey.trim();
    final cleanQ = _query.trim();
    if (apiKey.isEmpty || cleanQ.isEmpty) return;

    final isTv = bucket == FloxSearchBucket.series;
    if (isTv) {
      if (_loadingMoreSeries || _seriesTmdbPageLoaded >= _seriesTmdbTotalPages) {
        return;
      }
      setState(() => _loadingMoreSeries = true);
    } else {
      if (_loadingMoreMovies || _movieTmdbPageLoaded >= _movieTmdbTotalPages) {
        return;
      }
      setState(() => _loadingMoreMovies = true);
    }

    final seq = _searchSeq;
    final nextPage =
        (isTv ? _seriesTmdbPageLoaded : _movieTmdbPageLoaded) + 1;
    final res = await _fetchTmdbSearchPage(
      apiKey: apiKey,
      query: cleanQ,
      isTv: isTv,
      page: nextPage,
    );
    if (!mounted || seq != _searchSeq) return;

    setState(() {
      final list = List<FloxFederatedSearchItem>.from(
          _resultsByBucket[bucket] ?? const []);
      final seenKeys = list.map((e) => e.dedupeKey).toSet();
      for (final item in res.items) {
        if (seenKeys.add(item.dedupeKey)) {
          list.add(item);
        }
      }
      _resultsByBucket[bucket] = list;
      if (isTv) {
        _seriesTmdbPageLoaded = nextPage;
        _loadingMoreSeries = false;
      } else {
        _movieTmdbPageLoaded = nextPage;
        _loadingMoreMovies = false;
      }
    });
  }

  void _openItem(FloxFederatedSearchItem item) {
    unawaited(_recordRecentSearch(_query));

    final person = item.personEntry;
    if (item.bucket == FloxSearchBucket.people && person != null) {
      showDialog<void>(
        context: context,
        barrierColor: Colors.black.withValues(alpha: 0.78),
        builder: (ctx) => FloxActorProfileModal(
          person: person,
          profileFuture: fetchFloxActorProfile(person),
          onOpenTitle: (credit) {
            Navigator.of(ctx).pop();
            Navigator.of(context).push(
              MaterialPageRoute(
                builder: (_) => FloxDetailsScreen(
                  mediaId: 'tmdb:${credit.tmdbId}',
                  mediaType: credit.mediaType,
                  initialTitle: credit.title,
                  initialMeta: credit.releaseYear,
                  initialSynopsis: credit.overview,
                  initialBackdropUrl: credit.backdropUrl,
                  initialRating: credit.rating,
                ),
              ),
            );
          },
        ),
      );
      return;
    }

    final ch = item.liveChannel;
    if ((item.bucket == FloxSearchBucket.liveTv ||
            item.bucket == FloxSearchBucket.sports) &&
        ch != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FloxPlayerScreen(
            title: ch.name,
            subtitle: ch.group.isNotEmpty ? ch.group : 'Live TV',
            streamUrl: ch.streamUrl,
            posterUrl: ch.backdropUrl,
            mediaId: ch.id,
            mediaType: 'live',
            isLive: true,
          ),
        ),
      );
      return;
    }
    if (item.bucket == FloxSearchBucket.sports) {
      FloxNavShell.instance.onSelectMenuIndex?.call(4);
      Navigator.of(context).popUntil((route) => route.isFirst);
      return;
    }

    final vod = item.vodItem;
    if (item.bucket == FloxSearchBucket.iptvVod && vod != null) {
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FloxVodDetailsScreen(item: vod),
        ),
      );
      return;
    }

    final rec = item.mediaServerRecord;
    if (rec != null) {
      if (rec.streamUrl.isNotEmpty && !rec.isFolder) {
        final headers = <String, String>{
          if (rec.accessToken.isNotEmpty) 'X-Emby-Token': rec.accessToken,
        };
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => FloxPlayerScreen(
              title: rec.name,
              subtitle: rec.subtitle,
              streamUrl: rec.streamUrl,
              posterUrl: rec.posterUrl,
              mediaId: rec.id,
              mediaType: rec.mediaKind == 'series' ? 'series' : 'movie',
              httpHeaders: headers,
            ),
          ),
        );
        return;
      }
      // Folder / Series record -> open Details screen if IMDb or title available
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FloxDetailsScreen(
            mediaId: rec.imdbId.isNotEmpty ? rec.imdbId : rec.id,
            mediaType: rec.mediaKind == 'series' ? 'series' : 'movie',
            initialTitle: rec.name,
            initialMeta: rec.subtitle,
            initialSynopsis: rec.overview,
            initialBackdropUrl: rec.posterUrl,
          ),
        ),
      );
      return;
    }

    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FloxDetailsScreen(
          mediaId: item.imdbId.isNotEmpty ? item.imdbId : item.id,
          mediaType: item.mediaType,
          initialTitle: item.title,
          initialMeta: item.meta,
          initialSynopsis: item.synopsis,
          initialBackdropUrl:
              item.backdropUrl.isNotEmpty ? item.backdropUrl : item.posterUrl,
          initialRating: item.rating,
        ),
      ),
    );
  }

  List<FloxFederatedSearchItem> _itemsForBucket(FloxSearchBucket bucket) {
    final raw = _resultsByBucket[bucket] ?? const [];
    final hasGenre = !_selectedGenre.isAll;
    final hasYear = !_selectedYear.isAll;
    final hasScore = !_selectedMinScore.isAll;
    final needSort = _selectedSort.id == 'top_rated' ||
        _selectedSort.id == 'latest' ||
        _selectedSort.id == 'classic';
    if (!hasGenre && !hasYear && !hasScore && !needSort) return raw;

    final aliases =
        hasGenre ? FloxGenres.matchAliasesFor(_selectedGenre.label) : const <String>[];
    final dateRange = hasYear ? _selectedYear.resolveDateRange() : null;
    final gteYear = dateRange?.gte != null && dateRange!.gte!.length >= 4
        ? int.tryParse(dateRange.gte!.substring(0, 4))
        : null;
    final lteYear = dateRange?.lte != null && dateRange!.lte!.length >= 4
        ? int.tryParse(dateRange.lte!.substring(0, 4))
        : null;

    final filtered = raw.where((item) {
      if (hasGenre && !_discoverMatchedKeys.contains(item.dedupeKey)) {
        final hay = '${item.meta} ${item.synopsis} ${item.title}'.toLowerCase();
        if (!aliases.any(hay.contains)) return false;
      }
      if (hasYear && !_discoverMatchedKeys.contains(item.dedupeKey)) {
        final yStr = item.year.trim();
        final y = yStr.length >= 4 ? int.tryParse(yStr.substring(0, 4)) : null;
        if (y == null) return false;
        if (_selectedYear.exactYear != null && y != _selectedYear.exactYear) {
          return false;
        }
        if (gteYear != null && y < gteYear) return false;
        if (lteYear != null && y > lteYear) return false;
      }
      if (hasScore && !_discoverMatchedKeys.contains(item.dedupeKey)) {
        final parsed = double.tryParse(item.rating.trim());
        if (_selectedMinScore.isUnrated) {
          if (parsed != null && parsed > 0) return false;
        } else if (_selectedMinScore.minVoteAverage != null) {
          if (parsed == null || parsed < _selectedMinScore.minVoteAverage!) {
            return false;
          }
        }
      }
      return true;
    }).toList();

    if (needSort && filtered.length > 1) {
      int yearOf(FloxFederatedSearchItem e) {
        final y = e.year.trim();
        return y.length >= 4 ? (int.tryParse(y.substring(0, 4)) ?? 0) : 0;
      }

      double scoreOf(FloxFederatedSearchItem e) =>
          double.tryParse(e.rating.trim()) ?? 0.0;

      if (_selectedSort.id == 'top_rated') {
        filtered.sort((a, b) => scoreOf(b).compareTo(scoreOf(a)));
      } else if (_selectedSort.id == 'latest') {
        filtered.sort((a, b) => yearOf(b).compareTo(yearOf(a)));
      } else if (_selectedSort.id == 'classic') {
        filtered.sort((a, b) {
          final ya = yearOf(a) == 0 ? 9999 : yearOf(a);
          final yb = yearOf(b) == 0 ? 9999 : yearOf(b);
          return ya.compareTo(yb);
        });
      }
    }
    return filtered;
  }

  int _countForBucket(FloxSearchBucket bucket) {
    if (bucket == FloxSearchBucket.all) {
      int total = 0;
      for (final b in _resultsByBucket.keys) {
        total += _itemsForBucket(b).length;
      }
      return total;
    }
    return _itemsForBucket(bucket).length;
  }

  void _afterFilterChanged(FocusNode returnFocus) {
    if (_query.trim().isEmpty) {
      if (_hasNonDefaultFilters) {
        _triggerDiscoverBrowse();
      } else if (_hasActiveBrowseMode) {
        _clearAllFilters();
      }
    } else if (_selectedProvider != null) {
      _triggerFederatedSearch(_query);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isDisposed || !mounted) return;
      _safeFocus(returnFocus);
    });
  }

  Future<void> _openGenrePicker() async {
    final visible = FloxGenres.visibleForProfile(
      isKid: ParentalControlService.instance.isKidProfile,
      explicitBlockedGenres: ParentalControlService.instance.blockedGenres,
    );
    final chosen = await showFloxFilterBoxDialog<FloxGenreOption>(
      context: context,
      title: 'Filter by Genre',
      currentValue: _selectedGenre,
      equals: (a, b) => a.id == b.id,
      columns: 2,
      returnFocusNode: _filterGenreFocus,
      options: [
        for (final g in visible)
          FloxFilterBoxOption<FloxGenreOption>(
            value: g,
            label: g.label,
            subtitle: FloxRatingsFilterChip.isGenreLocked(g)
                ? 'PIN required to unlock'
                : null,
            trailingIcon: FloxRatingsFilterChip.isGenreLocked(g)
                ? Icons.lock_outline_rounded
                : null,
            trailingColor: FloxRatingsFilterChip.isGenreLocked(g)
                ? const Color(0xFFFBBF24)
                : null,
          ),
      ],
    );
    if (chosen != null && chosen.id != _selectedGenre.id && !_isDisposed && mounted) {
      if (FloxRatingsFilterChip.isGenreLocked(chosen)) {
        final ok = await FloxRatingsFilterChip.ensureGenreUnlocked(
          context,
          chosen.label,
        );
        if (!ok || _isDisposed || !mounted) return;
      }
      setState(() => _selectedGenre = chosen);
      _afterFilterChanged(_filterGenreFocus);
    }
  }

  Future<void> _openOttPicker() async {
    const allKey = '__all_providers__';
    final providers = _ottProviders;
    final chosen = await showFloxFilterBoxDialog<String>(
      context: context,
      title: 'Filter by OTT Platform',
      currentValue: _selectedProvider?.id ?? allKey,
      equals: (a, b) => a == b,
      columns: 2,
      returnFocusNode: _filterOttFocus,
      options: [
        const FloxFilterBoxOption<String>(
          value: allKey,
          label: 'All Providers',
        ),
        for (final svc in providers)
          FloxFilterBoxOption<String>(
            value: svc.id,
            label: svc.name,
          ),
      ],
    );
    if (chosen == null || _isDisposed || !mounted) return;
    if (chosen == allKey) {
      if (_selectedProvider == null && _scopedProviderName == null) return;
      setState(() {
        _selectedProvider = null;
        _scopedProviderName = null;
        _scopedProviderIds = const [];
      });
    } else {
      final svc = providers.where((s) => s.id == chosen).firstOrNull;
      if (svc == null || _selectedProvider?.id == svc.id) return;
      final settingsRegion = FloxSettingsStore.watchRegion.trim().toUpperCase();
      final watchRegion = svc.supportedRegions.contains(settingsRegion)
          ? settingsRegion
          : svc.defaultRegion;
      setState(() {
        _selectedProvider = svc;
        _scopedProviderName = svc.name;
        _scopedProviderIds = svc.providerIdsForRegion(watchRegion);
        _scopedProviderRegion = watchRegion;
      });
    }
    _afterFilterChanged(_filterOttFocus);
  }

  Future<void> _openLanguagePicker() async {
    final chosen = await showFloxFilterBoxDialog<FloxLanguageFilterOption>(
      context: context,
      title: 'Filter by Language',
      currentValue: _selectedLanguage,
      equals: (a, b) => a.code == b.code,
      columns: 2,
      returnFocusNode: _filterLangFocus,
      options: [
        for (final lang in FloxDiscoverFilters.languages)
          FloxFilterBoxOption<FloxLanguageFilterOption>(
            value: lang,
            label: lang.label,
          ),
      ],
    );
    if (chosen != null &&
        chosen.code != _selectedLanguage.code &&
        !_isDisposed &&
        mounted) {
      setState(() => _selectedLanguage = chosen);
      _afterFilterChanged(_filterLangFocus);
    }
  }

  Future<void> _openYearPicker() async {
    final chosen = await showFloxFilterBoxDialog<FloxYearFilterOption>(
      context: context,
      title: 'Filter by Year',
      currentValue: _selectedYear,
      equals: (a, b) => a.id == b.id,
      columns: 2,
      returnFocusNode: _filterYearFocus,
      options: [
        for (final y in FloxDiscoverFilters.years)
          FloxFilterBoxOption<FloxYearFilterOption>(
            value: y,
            label: y.label,
          ),
      ],
    );
    if (chosen != null &&
        chosen.id != _selectedYear.id &&
        !_isDisposed &&
        mounted) {
      setState(() => _selectedYear = chosen);
      _afterFilterChanged(_filterYearFocus);
    }
  }

  Future<void> _openScorePicker() async {
    final chosen = await showFloxFilterBoxDialog<FloxRatingFilterOption>(
      context: context,
      title: 'Filter by Score',
      currentValue: _selectedMinScore,
      equals: (a, b) => a.id == b.id,
      columns: 2,
      returnFocusNode: _filterScoreFocus,
      options: [
        for (final r in FloxDiscoverFilters.ratings)
          FloxFilterBoxOption<FloxRatingFilterOption>(
            value: r,
            label: r.label,
          ),
      ],
    );
    if (chosen != null &&
        chosen.id != _selectedMinScore.id &&
        !_isDisposed &&
        mounted) {
      setState(() => _selectedMinScore = chosen);
      _afterFilterChanged(_filterScoreFocus);
    }
  }

  Future<void> _openCountryPicker() async {
    final chosen = await showFloxFilterBoxDialog<FloxCountryOption>(
      context: context,
      title: 'Filter by Country',
      currentValue: _selectedCountry,
      equals: (a, b) => a.code == b.code,
      columns: 2,
      returnFocusNode: _filterCountryFocus,
      options: [
        FloxFilterBoxOption<FloxCountryOption>(
          value: FloxCountryCatalog.allCountries,
          label: FloxCountryCatalog.allCountries.name,
          subtitle: 'Global',
        ),
        for (final group in FloxCountryCatalog.continentGroups)
          for (final country in group.countries)
            FloxFilterBoxOption<FloxCountryOption>(
              value: country,
              label: '${country.name} (${country.code})',
              subtitle: group.continent,
            ),
      ],
    );
    if (chosen != null &&
        chosen.code != _selectedCountry.code &&
        !_isDisposed &&
        mounted) {
      setState(() => _selectedCountry = chosen);
      _afterFilterChanged(_filterCountryFocus);
    }
  }

  Future<void> _openSortPicker() async {
    final chosen = await showFloxFilterBoxDialog<_SearchSortOption>(
      context: context,
      title: 'Sort Results',
      currentValue: _selectedSort,
      equals: (a, b) => a.id == b.id,
      columns: 1,
      returnFocusNode: _filterSortFocus,
      options: [
        for (final sort in _sortOptions)
          FloxFilterBoxOption<_SearchSortOption>(
            value: sort,
            label: sort.label,
          ),
      ],
    );
    if (chosen != null &&
        chosen.id != _selectedSort.id &&
        !_isDisposed &&
        mounted) {
      setState(() => _selectedSort = chosen);
      _afterFilterChanged(_filterSortFocus);
    }
  }

  bool _canLoadMore(FloxSearchBucket bucket) {
    if (FloxSettingsStore.tmdbApiKey.trim().isEmpty) return false;
    if (bucket == FloxSearchBucket.movies) {
      return _movieTmdbPageLoaded < _movieTmdbTotalPages;
    }
    if (bucket == FloxSearchBucket.series) {
      return _seriesTmdbPageLoaded < _seriesTmdbTotalPages;
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final keys = _isNumericKeyboard ? _numSymKeys : _abcKeys;

    return PopScope(
      canPop: !widget.embeddedInExplore,
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (node, event) {
          if (!widget.embeddedInExplore &&
              event is KeyDownEvent &&
              isTvBackKey(event.logicalKey)) {
            Navigator.of(context).maybePop();
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.contextMenu) {
            _openSearchOmAiOverlay();
            return KeyEventResult.handled;
          }
          return _handlePhysicalKeyboardEvent(node, event);
        },
        child: Scaffold(
          backgroundColor: _bg,
          body: SafeArea(
            child: Padding(
              padding: EdgeInsets.fromLTRB(
                28,
                widget.embeddedInExplore ? 66 : 16,
                28,
                16,
              ),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  if (!widget.embeddedInExplore) ...[
                    Row(
                      children: [
                        FloxInnerBackHomeHeader(
                          backFocusNode: _backPillFocus,
                          homeFocusNode: _homePillFocus,
                          onMoveDown: () => _safeFocus(_searchBarFocus),
                          onMoveRight: () => _safeFocusFirst(
                            [_sourceTabNodes.first, _searchBarFocus],
                          ),
                        ),
                        const SizedBox(width: 14),
                        const Text(
                          'SEARCH',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 16,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 1.0,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                  ],
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                // =============================================================
                // LEFT PANE (~33% width, pinned): Input + Action Row + 6x6 Grid
                // =============================================================
                Expanded(
                  flex: 33,
                  child: FloxCurvedPanel(
                    padding: const EdgeInsets.all(14),
                    radius: 18,
                    child: FocusTraversalGroup(
                      policy: OrderedTraversalPolicy(),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // Top Row: On-Demand Search Bar + Single Inline OM AI Button
                          Row(
                            children: [
                              Expanded(
                                child: FloxSearchBar(
                                  controller: _searchController,
                                  focusNode: _searchBarFocus,
                                  width: double.infinity,
                                  hintText: 'Search movies, series, people, IPTV...',
                                  showLoading: _isSearchingNetwork,
                                  accentColor: _accentCyan,
                                  fillColor: const Color(0xFF141B2B),
                                  onChanged: _setQuery,
                                  onSubmitted: _setQuery,
                                  onClear: _clearQuery,
                                  onMoveUp: widget.onMoveUpToExploreTab ??
                                      () {
                                        if (!widget.embeddedInExplore) {
                                          _safeFocus(_backPillFocus);
                                        }
                                      },
                                  onMoveDown: () => _safeFocusFirst(
                                    [_actionSpaceFocus, _keyboardAnchorFocus],
                                    fallback: _searchBarFocus,
                                  ),
                                  onMoveRight: _focusSearchRightTarget,
                                ),
                              ),
                              const SizedBox(width: 8),
                              OmAiOrbPillButton(
                                focusNode: _omAiBtnFocus,
                                height: 38,
                                onTap: _openSearchOmAiOverlay,
                                onMoveUp: widget.onMoveUpToExploreTab ??
                                    () {
                                      if (!widget.embeddedInExplore) {
                                        _safeFocus(_backPillFocus);
                                      }
                                    },
                                onMoveLeft: () => _safeFocus(_searchBarFocus),
                                onMoveRight: () => _safeFocusFirst(
                                  [_sourceTabNodes.first, _filterGenreFocus],
                                  fallback: _omAiBtnFocus,
                                ),
                                onMoveDown: () => _safeFocusFirst(
                                  [_actionModeFocus, _actionClearFocus],
                                  fallback: _omAiBtnFocus,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),

                          // Action Row: Space | Backspace | Clear | ABC/123
                          Row(
                            children: [
                              Expanded(
                                child: _SearchKeyTile(
                                  focusNode: _actionSpaceFocus,
                                  label: 'Space',
                                  compact: true,
                                  onArrowUp: () =>
                                      _safeFocus(_searchBarFocus),
                                  onArrowDown: () =>
                                      _safeFocus(_keyboardNodes[0]),
                                  onArrowLeft: () =>
                                      _safeFocus(_actionSpaceFocus),
                                  onArrowRight: () =>
                                      _safeFocus(_actionBackspaceFocus),
                                  onTap: () => _appendChar(' '),
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: _SearchKeyTile(
                                  focusNode: _actionBackspaceFocus,
                                  label: '⌫',
                                  compact: true,
                                  onArrowUp: () =>
                                      _safeFocus(_searchBarFocus),
                                  onArrowDown: () =>
                                      _safeFocus(_keyboardNodes[1]),
                                  onArrowLeft: () =>
                                      _safeFocus(_actionSpaceFocus),
                                  onArrowRight: () =>
                                      _safeFocus(_actionClearFocus),
                                  onTap: _backspace,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: _SearchKeyTile(
                                  focusNode: _actionClearFocus,
                                  label: 'Clear',
                                  compact: true,
                                  onArrowUp: () =>
                                      _safeFocus(_searchBarFocus),
                                  onArrowDown: () =>
                                      _safeFocus(_keyboardNodes[3]),
                                  onArrowLeft: () =>
                                      _safeFocus(_actionBackspaceFocus),
                                  onArrowRight: () =>
                                      _safeFocus(_actionModeFocus),
                                  onTap: _clearQuery,
                                ),
                              ),
                              const SizedBox(width: 6),
                              Expanded(
                                child: _SearchKeyTile(
                                  focusNode: _actionModeFocus,
                                  label: _isNumericKeyboard ? 'ABC' : '123',
                                  compact: true,
                                  onArrowUp: () =>
                                      _safeFocus(_searchBarFocus),
                                  onArrowDown: () =>
                                      _safeFocus(_keyboardNodes[5]),
                                  onArrowLeft: () =>
                                      _safeFocus(_actionClearFocus),
                                  onArrowRight: () => _safeFocusFirst(
                                    [_sourceTabNodes.first, _filterGenreFocus],
                                    fallback: _actionModeFocus,
                                  ),
                                  onTap: () => setState(
                                    () => _isNumericKeyboard =
                                        !_isNumericKeyboard,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 10),

                          // 6x6 Focusable TV Keyboard Grid
                          GridView.builder(
                            shrinkWrap: true,
                            physics: const NeverScrollableScrollPhysics(),
                            gridDelegate:
                                const SliverGridDelegateWithFixedCrossAxisCount(
                              crossAxisCount: 6,
                              mainAxisSpacing: 6,
                              crossAxisSpacing: 6,
                              childAspectRatio: 1.15,
                            ),
                            itemCount: keys.length,
                            itemBuilder: (context, idx) {
                              final ch = keys[idx];
                              final row = idx ~/ 6;
                              final col = idx % 6;
                              final isRightEdge = col == 5;
                              final isLeftEdge = col == 0;
                              return _SearchKeyTile(
                                focusNode: _keyboardNodes[idx],
                                label: ch,
                                onArrowUp: row == 0
                                    ? () {
                                        final upTarget = col <= 1
                                            ? _actionSpaceFocus
                                            : col == 2
                                                ? _actionBackspaceFocus
                                                : col <= 4
                                                    ? _actionClearFocus
                                                    : _actionModeFocus;
                                        _safeFocus(upTarget);
                                      }
                                    : () =>
                                        _safeFocus(_keyboardNodes[idx - 6]),
                                onArrowDown: row == 5
                                    ? () => _safeFocus(
                                          col <= 2
                                              ? _clearBtnFocus
                                              : _searchGoBtnFocus,
                                        )
                                    : () =>
                                        _safeFocus(_keyboardNodes[idx + 6]),
                                onArrowLeft: isLeftEdge
                                    ? () => _safeFocus(_keyboardNodes[idx])
                                    : () =>
                                        _safeFocus(_keyboardNodes[idx - 1]),
                                onArrowRight: isRightEdge
                                    ? () => _safeFocusFirst(
                                          [
                                            _filterGenreFocus,
                                            _sourceTabNodes.first,
                                          ],
                                          fallback: _keyboardNodes[idx],
                                        )
                                    : () =>
                                        _safeFocus(_keyboardNodes[idx + 1]),
                                onTap: () => _appendChar(ch.toLowerCase()),
                              );
                            },
                          ),
                          const SizedBox(height: 10),
                          // Action Bar directly beneath 4 5 6 7 8 9 row: Clear | Go / Search
                          Row(
                            children: [
                              Expanded(
                                child: _SearchPillButton(
                                  focusNode: _clearBtnFocus,
                                  icon: Icons.close_rounded,
                                  label: 'Clear',
                                  selected: false,
                                  onArrowLeft: () =>
                                      _safeFocus(_clearBtnFocus),
                                  onArrowRight: () =>
                                      _safeFocus(_searchGoBtnFocus),
                                  onArrowUp: () =>
                                      _safeFocus(_keyboardNodes[31]),
                                  onArrowDown: () =>
                                      _safeFocus(_clearBtnFocus),
                                  onTap: _clearQuery,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: _SearchPillButton(
                                  focusNode: _searchGoBtnFocus,
                                  icon: Icons.search_rounded,
                                  label: 'Go / Search',
                                  selected: _query.trim().isNotEmpty,
                                  onArrowLeft: () =>
                                      _safeFocus(_clearBtnFocus),
                                  onArrowRight: () => _safeFocusFirst(
                                    [
                                      _firstResultPosterFocus,
                                      _sourceTabNodes.first,
                                      _filterGenreFocus,
                                    ],
                                    fallback: _searchGoBtnFocus,
                                  ),
                                  onArrowUp: () =>
                                      _safeFocus(_keyboardNodes[34]),
                                  onArrowDown: () =>
                                      _safeFocus(_searchGoBtnFocus),
                                  onTap: () {
                                    if (_query.trim().isNotEmpty) {
                                      _triggerFederatedSearch(_query);
                                    } else {
                                      _triggerDiscoverBrowse();
                                    }
                                  },
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                        ],
                      ),
                    ),
                  ),
                ),

                const SizedBox(width: 18),

                // =============================================================
                // RIGHT PANE (~67% width, scrollable): Source Pills + Results
                // =============================================================
                Expanded(
                  flex: 67,
                  child: FloxCurvedPanel(
                    padding: const EdgeInsets.all(14),
                    radius: 18,
                    child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      // Source Filter Pills with Live Counts
                      if (_scopedProviderName != null &&
                          _scopedProviderIds.isNotEmpty) ...[
                        Container(
                          margin: const EdgeInsets.only(bottom: 10),
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: _accentCyan.withValues(alpha: 0.12),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: _accentCyan.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.filter_alt_rounded,
                                color: _accentCyan,
                                size: 18,
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  'Searching in: $_scopedProviderName',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: FloxTypography.bodyTitleSize,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                              const SizedBox(width: 10),
                              FloxTvFocusable(
                                borderRadius: BorderRadius.circular(8),
                                onTap: () {
                                  setState(() {
                                    _scopedProviderName = null;
                                    _scopedProviderIds = const [];
                                  });
                                  if (_query.trim().isNotEmpty) {
                                    _triggerFederatedSearch(_query);
                                  }
                                },
                                builder: (_, focused) => Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 6,
                                  ),
                                  decoration: BoxDecoration(
                                    color: focused
                                        ? _accentCyan
                                        : Colors.white.withValues(alpha: 0.1),
                                    borderRadius: BorderRadius.circular(8),
                                  ),
                                  child: Text(
                                    'Widen to All Platforms',
                                    style: TextStyle(
                                      color: focused
                                          ? _focusTextNavy
                                          : Colors.white,
                                      fontSize: FloxTypography.badgeSize,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                      RepaintBoundary(
                        child: FocusTraversalGroup(
                          policy: OrderedTraversalPolicy(),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Row 1: Type / Source Pills (standardized 36px height)
                              SizedBox(
                                height: 36,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.only(right: 28),
                                  itemCount: _sourceTabs.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 8),
                                  itemBuilder: (context, idx) {
                                    final tab = _sourceTabs[idx];
                                    final count = _countForBucket(tab.bucket);
                                    final showCount = _query.trim().isNotEmpty ||
                                        _hasActiveBrowseMode;
                                    final label = showCount
                                        ? '${tab.label} ($count)'
                                        : tab.label;
                                    return _SearchPillButton(
                                      focusNode: _sourceTabNodes[idx],
                                      label: label,
                                      compact: true,
                                      selected: _selectedBucket == tab.bucket,
                                      onArrowLeft: idx == 0
                                          ? () => _safeFocusFirst(
                                                [
                                                  _searchGoBtnFocus,
                                                  _clearBtnFocus,
                                                  _searchBarFocus,
                                                ],
                                                fallback: _sourceTabNodes[idx],
                                              )
                                          : () => _safeFocus(
                                                _sourceTabNodes[idx - 1],
                                              ),
                                      onArrowRight: idx == _sourceTabs.length - 1
                                          ? () => _safeFocus(
                                                _sourceTabNodes[idx],
                                              )
                                          : () => _safeFocus(
                                                _sourceTabNodes[idx + 1],
                                              ),
                                      onArrowUp: () =>
                                          _safeFocus(_sourceTabNodes[idx]),
                                      onArrowDown: () =>
                                          _safeFocus(_filterGenreFocus),
                                      onTap: () {
                                        setState(
                                          () => _selectedBucket = tab.bucket,
                                        );
                                        if (_query.trim().isEmpty &&
                                            _hasActiveBrowseMode &&
                                            tab.bucket != FloxSearchBucket.all) {
                                          _triggerDiscoverBrowse();
                                        }
                                      },
                                    );
                                  },
                                ),
                              ),
                              const SizedBox(height: 8),
                              // Row 2: Complete Standardized Discover Filter Bar (trailing padding prevents right-edge clipping)
                              SizedBox(
                                height: 36,
                                child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  padding: const EdgeInsets.only(right: 28),
                                  children: [
                                    _SearchPillButton(
                                      focusNode: _filterGenreFocus,
                                      icon: Icons.category_rounded,
                                      label: _selectedGenre.isAll
                                          ? 'Genre: All'
                                          : 'Genre: ${_selectedGenre.label}',
                                      compact: true,
                                      selected: !_selectedGenre.isAll,
                                      onArrowUp: _moveUpToActiveSourceTab,
                                      onArrowDown: _focusFirstBodyControl,
                                      onArrowLeft: () =>
                                          _moveFilterFocus(_filterGenreFocus, -1),
                                      onArrowRight: () =>
                                          _moveFilterFocus(_filterGenreFocus, 1),
                                      onTap: _openGenrePicker,
                                    ),
                                    const SizedBox(width: 8),
                                    _SearchPillButton(
                                      focusNode: _filterOttFocus,
                                      icon: Icons.live_tv_rounded,
                                      label: _selectedProvider == null
                                          ? 'OTT: All'
                                          : 'OTT: ${_selectedProvider!.name}',
                                      compact: true,
                                      selected: _selectedProvider != null,
                                      onArrowUp: _moveUpToActiveSourceTab,
                                      onArrowDown: _focusFirstBodyControl,
                                      onArrowLeft: () =>
                                          _moveFilterFocus(_filterOttFocus, -1),
                                      onArrowRight: () =>
                                          _moveFilterFocus(_filterOttFocus, 1),
                                      onTap: _openOttPicker,
                                    ),
                                    const SizedBox(width: 8),
                                    _SearchPillButton(
                                      focusNode: _filterLangFocus,
                                      icon: Icons.translate_rounded,
                                      label: _selectedLanguage.isAll
                                          ? 'Lang: All'
                                          : 'Lang: ${_selectedLanguage.label}',
                                      compact: true,
                                      selected: !_selectedLanguage.isAll,
                                      onArrowUp: _moveUpToActiveSourceTab,
                                      onArrowDown: _focusFirstBodyControl,
                                      onArrowLeft: () =>
                                          _moveFilterFocus(_filterLangFocus, -1),
                                      onArrowRight: () =>
                                          _moveFilterFocus(_filterLangFocus, 1),
                                      onTap: _openLanguagePicker,
                                    ),
                                    const SizedBox(width: 8),
                                    _SearchPillButton(
                                      focusNode: _filterYearFocus,
                                      icon: Icons.calendar_today_rounded,
                                      label: _selectedYear.isAll
                                          ? 'Year: All'
                                          : 'Year: ${_selectedYear.label}',
                                      compact: true,
                                      selected: !_selectedYear.isAll,
                                      onArrowUp: _moveUpToActiveSourceTab,
                                      onArrowDown: _focusFirstBodyControl,
                                      onArrowLeft: () =>
                                          _moveFilterFocus(_filterYearFocus, -1),
                                      onArrowRight: () =>
                                          _moveFilterFocus(_filterYearFocus, 1),
                                      onTap: _openYearPicker,
                                    ),
                                    const SizedBox(width: 8),
                                    _SearchPillButton(
                                      focusNode: _filterScoreFocus,
                                      icon: Icons.star_rounded,
                                      label: _selectedMinScore.isAll
                                          ? 'Rating: All'
                                          : 'Rating: ${_selectedMinScore.label}',
                                      compact: true,
                                      selected: !_selectedMinScore.isAll,
                                      onArrowUp: _moveUpToActiveSourceTab,
                                      onArrowDown: _focusFirstBodyControl,
                                      onArrowLeft: () =>
                                          _moveFilterFocus(_filterScoreFocus, -1),
                                      onArrowRight: () =>
                                          _moveFilterFocus(_filterScoreFocus, 1),
                                      onTap: _openScorePicker,
                                    ),
                                    const SizedBox(width: 8),
                                    _SearchPillButton(
                                      focusNode: _filterMaturityFocus,
                                      icon: FloxRatingsFilterChip
                                              .isMatureTierLocked()
                                          ? Icons.lock_outline_rounded
                                          : Icons.shield_outlined,
                                      label:
                                          FloxRatingsFilterChip.currentLabel(),
                                      compact: true,
                                      selected: ParentalControlService.instance
                                          .effectiveMaxRating.isNotEmpty,
                                      onArrowUp: _moveUpToActiveSourceTab,
                                      onArrowDown: _focusFirstBodyControl,
                                      onArrowLeft: () => _moveFilterFocus(
                                          _filterMaturityFocus, -1),
                                      onArrowRight: () => _moveFilterFocus(
                                          _filterMaturityFocus, 1),
                                      onTap: () => unawaited(
                                        FloxRatingsFilterChip.openPicker(
                                          context,
                                          returnFocusNode: _filterMaturityFocus,
                                          onChanged: () {
                                            if (_isDisposed || !mounted) return;
                                            if (_query.trim().isNotEmpty) {
                                              _triggerFederatedSearch(_query);
                                            } else if (_hasActiveBrowseMode) {
                                              _triggerDiscoverBrowse();
                                            }
                                          },
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    _SearchPillButton(
                                      focusNode: _filterCountryFocus,
                                      icon: Icons.public_rounded,
                                      label: _selectedCountry.code == 'ALL'
                                          ? 'Country: All'
                                          : 'Country: ${_selectedCountry.name}',
                                      compact: true,
                                      selected: _selectedCountry.code != 'ALL',
                                      onArrowUp: _moveUpToActiveSourceTab,
                                      onArrowDown: _focusFirstBodyControl,
                                      onArrowLeft: () => _moveFilterFocus(
                                          _filterCountryFocus, -1),
                                      onArrowRight: () => _moveFilterFocus(
                                          _filterCountryFocus, 1),
                                      onTap: _openCountryPicker,
                                    ),
                                    const SizedBox(width: 8),
                                    _SearchPillButton(
                                      focusNode: _filterSortFocus,
                                      icon: Icons.sort_rounded,
                                      label: 'Sort: ${_selectedSort.label}',
                                      compact: true,
                                      selected:
                                          _selectedSort.id != 'popularity',
                                      onArrowUp: _moveUpToActiveSourceTab,
                                      onArrowDown: _focusFirstBodyControl,
                                      onArrowLeft: () =>
                                          _moveFilterFocus(_filterSortFocus, -1),
                                      onArrowRight: () =>
                                          _moveFilterFocus(_filterSortFocus, 1),
                                      onTap: _openSortPicker,
                                    ),
                                    if (_hasNonDefaultFilters) ...[
                                      const SizedBox(width: 8),
                                      _SearchPillButton(
                                        focusNode: _filterClearFocus,
                                        icon: Icons.clear_all_rounded,
                                        label: 'Clear Filters',
                                        compact: true,
                                        selected: false,
                                        onArrowUp: _moveUpToActiveSourceTab,
                                        onArrowDown: _focusFirstBodyControl,
                                        onArrowLeft: () => _moveFilterFocus(
                                            _filterClearFocus, -1),
                                        onArrowRight: () => _moveFilterFocus(
                                            _filterClearFocus, 1),
                                        onTap: _clearAllFilters,
                                      ),
                                    ],
                                    const SizedBox(width: 8),
                                    FloxFontSizeFilterChip(
                                      focusNode: _filterTextFocus,
                                      height: 36,
                                      borderRadius: BorderRadius.circular(10),
                                      onMoveUp: _moveUpToActiveSourceTab,
                                      onMoveDown: _focusFirstBodyControl,
                                      onMoveLeft: () => _moveFilterFocus(
                                          _filterTextFocus, -1),
                                      onMoveRight: () =>
                                          _safeFocus(_filterTextFocus),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                      const SizedBox(height: 12),

                      // Body: Empty State (Recent + Trending) vs Unified Results
                      Expanded(
                        child: (_query.trim().isEmpty && !_hasActiveBrowseMode)
                            ? _buildInitialEmptyState()
                            : _selectedBucket == FloxSearchBucket.all
                                ? _buildAllSourceShelves()
                                : _buildSingleSourceGrid(_selectedBucket),
                      ),
                    ],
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
      ),
    ),
    );
  }

  Widget _buildInitialEmptyState() {
    return SingleChildScrollView(
      padding: const EdgeInsets.only(top: 6, bottom: 24),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          if (_recentSearches.isNotEmpty) ...[
            Row(
              children: [
                const Text(
                  'Recent Searches',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.sectionHeaderSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(width: 12),
                _SearchPillButton(
                  focusNode: _clearRecentBtnFocus,
                  icon: Icons.delete_sweep_rounded,
                  label: 'Clear',
                  compact: true,
                  selected: false,
                  onArrowUp: () => _safeFocus(_filterGenreFocus),
                  onArrowDown: () => _safeFocusFirst(
                    [_recentFirstFocus, _browseTrendingBtnFocus],
                    fallback: _searchBarFocus,
                  ),
                  onTap: _clearRecentSearches,
                ),
              ],
            ),
            const SizedBox(height: 10),
            Wrap(
              spacing: 10,
              runSpacing: 10,
              children: [
                for (int i = 0; i < _recentSearches.length; i++)
                  _SearchPillButton(
                    focusNode: i == 0 ? _recentFirstFocus : null,
                    icon: Icons.history_rounded,
                    label: _recentSearches[i],
                    selected: false,
                    onArrowLeft: i == 0
                        ? () => _safeFocusFirst(
                              [_keyboardNodes[5], _searchBarFocus],
                            )
                        : null,
                    onTap: () => _setQuery(_recentSearches[i]),
                  ),
              ],
            ),
            const SizedBox(height: 24),
          ],
          Row(
            children: [
              const Text(
                'Trending Searches',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 12),
              _SearchPillButton(
                focusNode: _browseTrendingBtnFocus,
                icon: Icons.explore_rounded,
                label: 'Browse Trending',
                compact: true,
                selected: false,
                onArrowUp: () => _safeFocusFirst(
                  [
                    if (_recentSearches.isNotEmpty) _recentFirstFocus,
                    _filterGenreFocus,
                  ],
                  fallback: _searchBarFocus,
                ),
                onArrowDown: () => _safeFocus(_trendingFirstFocus),
                onArrowLeft: () => _safeFocusFirst(
                  [_keyboardNodes[5], _searchBarFocus],
                ),
                onTap: _triggerDiscoverBrowse,
              ),
            ],
          ),
          const SizedBox(height: 10),
          Wrap(
            spacing: 10,
            runSpacing: 10,
            children: [
              for (int i = 0; i < _trendingSearches.length; i++)
                _SearchPillButton(
                  focusNode: i == 0 ? _trendingFirstFocus : null,
                  icon: Icons.trending_up_rounded,
                  label: _trendingSearches[i],
                  selected: false,
                  onArrowUp: () => _safeFocusFirst(
                    [_browseTrendingBtnFocus, _filterGenreFocus],
                  ),
                  onArrowLeft: i == 0
                      ? () => _safeFocusFirst(
                            [_keyboardNodes[5], _searchBarFocus],
                          )
                      : null,
                  onTap: () => _setQuery(_trendingSearches[i]),
                ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildAllSourceShelves() {
    final shelves = _sourceTabs
        .where((t) =>
            t.bucket != FloxSearchBucket.all &&
            _itemsForBucket(t.bucket).isNotEmpty)
        .toList();

    if (shelves.isEmpty) {
      final hasQuery = _query.trim().isNotEmpty;
      return Center(
        child: Text(
          _isSearchingNetwork
              ? (hasQuery
                  ? 'Searching TMDB, Stremio addons, IPTV VOD & My Media for "$_query"...'
                  : 'Loading filtered titles...')
              : (hasQuery
                  ? 'No matches found for "$_query".'
                  : 'No titles match the active filters. Try clearing a filter or typing a search.'),
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    return ListView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      itemCount: shelves.length,
      itemBuilder: (context, idx) {
        final tab = shelves[idx];
        final items = _itemsForBucket(tab.bucket);
        final canMore = _canLoadMore(tab.bucket);
        final loadingMore = (tab.bucket == FloxSearchBucket.movies &&
                _loadingMoreMovies) ||
            (tab.bucket == FloxSearchBucket.series && _loadingMoreSeries);

        return Padding(
          padding: const EdgeInsets.only(bottom: 18),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Row(
                children: [
                  Text(
                    '${tab.label} (${items.length})',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: FloxTypography.sectionHeaderSize,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const Spacer(),
                  _SearchPillButton(
                    label: 'View Grid',
                    compact: true,
                    selected: false,
                    onTap: () => setState(() => _selectedBucket = tab.bucket),
                  ),
                ],
              ),
              const SizedBox(height: 8),
              SizedBox(
                height: 156,
                child: FocusTraversalGroup(
                  policy: OrderedTraversalPolicy(),
                  child: ListView.separated(
                    scrollDirection: Axis.horizontal,
                    itemCount: items.length + (canMore ? 1 : 0),
                    separatorBuilder: (_, _) => const SizedBox(width: 12),
                    itemBuilder: (context, cardIdx) {
                      if (cardIdx == items.length) {
                        return _LoadMoreCard(
                          isLoading: loadingMore,
                          onTap: () => _loadMoreTmdb(tab.bucket),
                        );
                      }
                      final item = items[cardIdx];
                      return _SearchResultPosterCard(
                        focusNode:
                            (idx == 0 && cardIdx == 0) ? _firstResultPosterFocus : null,
                        item: item,
                        onArrowUp: idx == 0
                            ? () => _safeFocus(_filterGenreFocus)
                            : null,
                        onArrowLeft: cardIdx == 0
                            ? () => _safeFocusFirst(
                                  [_keyboardNodes[5], _searchBarFocus],
                                )
                            : null,
                        onTap: () => _openItem(item),
                      );
                    },
                  ),
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildSingleSourceGrid(FloxSearchBucket bucket) {
    final items = _itemsForBucket(bucket);
    final canMore = _canLoadMore(bucket);
    final loadingMore = (bucket == FloxSearchBucket.movies &&
            _loadingMoreMovies) ||
        (bucket == FloxSearchBucket.series && _loadingMoreSeries);

    if (items.isEmpty) {
      final hasQuery = _query.trim().isNotEmpty;
      final bucketLabel =
          _sourceTabs.firstWhere((t) => t.bucket == bucket).label;
      return Center(
        child: Text(
          _isSearchingNetwork
              ? 'Loading...'
              : (hasQuery
                  ? 'No matches in $bucketLabel for "$_query".'
                  : 'No titles in $bucketLabel match the active filters.'),
          style: const TextStyle(
            color: Colors.white70,
            fontSize: 15,
            fontWeight: FontWeight.w600,
          ),
        ),
      );
    }

    return GridView.builder(
      padding: const EdgeInsets.only(bottom: 24),
      gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
        maxCrossAxisExtent: 264,
        mainAxisExtent: 156,
        mainAxisSpacing: 12,
        crossAxisSpacing: 12,
      ),
      itemCount: items.length + (canMore ? 1 : 0),
      itemBuilder: (context, idx) {
        if (idx == items.length) {
          return _LoadMoreCard(
            isLoading: loadingMore,
            onTap: () => _loadMoreTmdb(bucket),
          );
        }
        return _SearchResultPosterCard(
          focusNode: idx == 0 ? _firstResultPosterFocus : null,
          item: items[idx],
          onArrowUp: idx == 0 ? () => _safeFocus(_filterGenreFocus) : null,
          onArrowLeft: idx == 0
              ? () => _safeFocusFirst([_keyboardNodes[5], _searchBarFocus])
              : null,
          onTap: () => _openItem(items[idx]),
        );
      },
    );
  }
}

class _SearchKeyTile extends StatefulWidget {
  final FocusNode? focusNode;
  final String label;
  final bool compact;
  final VoidCallback? onArrowUp;
  final VoidCallback? onArrowDown;
  final VoidCallback? onArrowLeft;
  final VoidCallback? onArrowRight;
  final VoidCallback onTap;

  const _SearchKeyTile({
    this.focusNode,
    required this.label,
    this.compact = false,
    this.onArrowUp,
    this.onArrowDown,
    this.onArrowLeft,
    this.onArrowRight,
    required this.onTap,
  });

  @override
  State<_SearchKeyTile> createState() => _SearchKeyTileState();
}

class _SearchKeyTileState extends State<_SearchKeyTile> {
  final ValueNotifier<bool> _focused = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _focused.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: FloxTvFocusable(
        focusNode: widget.focusNode,
        onFocusChange: (f) {
          _focused.value = f;
          if (f) {
            safeEnsureVisible(context, alignment: 0.35, duration: Duration.zero);
          }
        },
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final key = event.logicalKey;
          final onArrowUp = widget.onArrowUp;
          if (key == LogicalKeyboardKey.arrowUp && onArrowUp != null) {
            onArrowUp();
            return KeyEventResult.handled;
          }
          final onArrowDown = widget.onArrowDown;
          if (key == LogicalKeyboardKey.arrowDown && onArrowDown != null) {
            onArrowDown();
            return KeyEventResult.handled;
          }
          final onArrowLeft = widget.onArrowLeft;
          if (key == LogicalKeyboardKey.arrowLeft && onArrowLeft != null) {
            onArrowLeft();
            return KeyEventResult.handled;
          }
          final onArrowRight = widget.onArrowRight;
          if (key == LogicalKeyboardKey.arrowRight && onArrowRight != null) {
            onArrowRight();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        onTap: widget.onTap,
        child: ValueListenableBuilder<bool>(
          valueListenable: _focused,
          builder: (_, focused, _) => AnimatedScale(
            duration: const Duration(milliseconds: 90),
            scale: focused ? 1.06 : 1.0,
            child: Container(
              alignment: Alignment.center,
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 6 : 4,
                vertical: widget.compact ? 9 : 4,
              ),
              decoration: ShapeDecoration(
                color: focused
                    ? _FloxSearchScreenState._accentCyan
                    : kFloxGlassSurfaceSubtle,
                shape: FloxSlantedRoundedBorder(
                  radius: 10,
                  slant: 0.12,
                  side: BorderSide(
                    color: focused ? Colors.white : kFloxHairlineBorder,
                    width: focused ? 1.8 : 1.0,
                  ),
                ),
                shadows: focused ? const [kFloxTvFocusGlow] : null,
              ),
              child: Text(
                widget.label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: focused
                      ? _FloxSearchScreenState._focusTextNavy
                      : Colors.white,
                  fontSize: widget.compact ? 12 : 14.5,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _SearchPillButton extends StatefulWidget {
  final FocusNode? focusNode;
  final IconData? icon;
  final String label;
  final bool selected;
  final bool compact;
  final VoidCallback? onArrowUp;
  final VoidCallback? onArrowDown;
  final VoidCallback? onArrowLeft;
  final VoidCallback? onArrowRight;
  final VoidCallback onTap;

  const _SearchPillButton({
    this.focusNode,
    this.icon,
    required this.label,
    required this.selected,
    this.compact = false,
    this.onArrowUp,
    this.onArrowDown,
    this.onArrowLeft,
    this.onArrowRight,
    required this.onTap,
  });

  @override
  State<_SearchPillButton> createState() => _SearchPillButtonState();
}

class _SearchPillButtonState extends State<_SearchPillButton> {
  final ValueNotifier<bool> _focused = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _focused.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: FloxTvFocusable(
        focusNode: widget.focusNode,
        onFocusChange: (f) {
          _focused.value = f;
          if (f) {
            safeEnsureVisible(context, alignment: 0.35, duration: Duration.zero);
          }
        },
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          final key = event.logicalKey;
          final onArrowUp = widget.onArrowUp;
          if (key == LogicalKeyboardKey.arrowUp && onArrowUp != null) {
            onArrowUp();
            return KeyEventResult.handled;
          }
          final onArrowDown = widget.onArrowDown;
          if (key == LogicalKeyboardKey.arrowDown && onArrowDown != null) {
            onArrowDown();
            return KeyEventResult.handled;
          }
          final onArrowLeft = widget.onArrowLeft;
          if (key == LogicalKeyboardKey.arrowLeft && onArrowLeft != null) {
            onArrowLeft();
            return KeyEventResult.handled;
          }
          final onArrowRight = widget.onArrowRight;
          if (key == LogicalKeyboardKey.arrowRight && onArrowRight != null) {
            onArrowRight();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        onTap: widget.onTap,
        child: ValueListenableBuilder<bool>(
          valueListenable: _focused,
          builder: (_, focused, _) => AnimatedScale(
            duration: const Duration(milliseconds: 95),
            scale: focused ? 1.05 : 1.0,
            child: Container(
              height: widget.compact ? 36 : null,
              alignment: Alignment.center,
              padding: EdgeInsets.symmetric(
                horizontal: widget.compact ? 11 : 14,
                vertical: widget.compact ? 5 : 7,
              ),
              decoration: ShapeDecoration(
                color: focused
                    ? _FloxSearchScreenState._accentCyan
                    : widget.selected
                        ? const Color(0xFF00B8E6)
                        : kFloxGlassSurfaceSubtle,
                shape: FloxSlantedRoundedBorder(
                  radius: 12,
                  slant: kFloxSlantFactor,
                  side: BorderSide(
                    color: focused
                        ? Colors.white
                        : widget.selected
                            ? kFloxTvAccentLight
                            : kFloxHairlineBorder,
                    width: focused ? 1.8 : 1.0,
                  ),
                ),
                shadows: focused ? const [kFloxTvFocusGlow] : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  if (widget.icon != null) ...[
                    Icon(
                      widget.icon,
                      size: 14,
                      color: (focused || widget.selected)
                          ? _FloxSearchScreenState._focusTextNavy
                          : Colors.white,
                    ),
                    const SizedBox(width: 6),
                  ],
                  Text(
                    widget.label,
                    style: TextStyle(
                      color: (focused || widget.selected)
                          ? _FloxSearchScreenState._focusTextNavy
                          : Colors.white,
                      fontSize: 12.5,
                      fontWeight: FontWeight.w800,
                    ),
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

class _SearchResultPosterCard extends StatefulWidget {
  final FocusNode? focusNode;
  final FloxFederatedSearchItem item;
  final VoidCallback? onArrowUp;
  final VoidCallback? onArrowLeft;
  final VoidCallback onTap;

  const _SearchResultPosterCard({
    this.focusNode,
    required this.item,
    this.onArrowUp,
    this.onArrowLeft,
    required this.onTap,
  });

  @override
  State<_SearchResultPosterCard> createState() =>
      _SearchResultPosterCardState();
}

class _SearchResultPosterCardState extends State<_SearchResultPosterCard> {
  final ValueNotifier<bool> _focused = ValueNotifier<bool>(false);
  Timer? _longPressTimer;
  bool _longPressTriggered = false;
  String? _resolvedTmdbPoster;
  bool _resolvingPoster = false;
  bool _primaryFailed = false;
  bool _fallbackFailed = false;

  @override
  void initState() {
    super.initState();
    _maybeResolvePoster();
  }

  @override
  void didUpdateWidget(covariant _SearchResultPosterCard oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.item.id != widget.item.id ||
        oldWidget.item.posterUrl != widget.item.posterUrl) {
      _resolvedTmdbPoster = null;
      _resolvingPoster = false;
      _primaryFailed = false;
      _fallbackFailed = false;
      _maybeResolvePoster();
    }
  }

  void _maybeResolvePoster() {
    final item = widget.item;
    final rawImg = item.posterUrl.isNotEmpty ? item.posterUrl : item.backdropUrl;
    final isMetahub = rawImg.contains('images.metahub.space');
    final needsWebUpgrade = kIsWeb && (rawImg.isEmpty || isMetahub);
    if (needsWebUpgrade || rawImg.isEmpty) {
      _triggerTmdbResolution();
    }
  }

  void _triggerTmdbResolution() {
    if (_resolvingPoster || _resolvedTmdbPoster != null) return;
    _resolvingPoster = true;
    final item = widget.item;
    unawaited(
      _TmdbPosterResolver.resolvePoster(
        imdbId: item.imdbId,
        title: item.title,
        year: item.year,
        mediaType: item.mediaType,
      ).then((url) {
        if (!mounted) return;
        setState(() {
          _resolvingPoster = false;
          _resolvedTmdbPoster = url ?? '';
        });
      }),
    );
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    _focused.dispose();
    super.dispose();
  }

  void _openPosterActions() {
    final item = widget.item;
    final rec = item.mediaServerRecord;
    final id = rec != null
        ? (rec.imdbId.isNotEmpty ? rec.imdbId : rec.id)
        : (item.imdbId.isNotEmpty ? item.imdbId : item.id);
    final mediaType = rec != null
        ? (rec.mediaKind == 'series' ? 'series' : 'movie')
        : item.mediaType;
    final img = item.posterUrl.isNotEmpty ? item.posterUrl : item.backdropUrl;
    unawaited(
      showFloxPosterActionModal(
        context: context,
        item: FloxWatchlistItem(
          tmdbId: id,
          mediaType: mediaType,
          title: item.title,
          posterPath: img,
          releaseYear: item.year,
          addedAt: DateTime.now().toUtc(),
        ),
        onOpenDetails: widget.onTap,
      ),
    );
  }

  void _startLongPressTimer() {
    _longPressTimer?.cancel();
    _longPressTriggered = false;
    _longPressTimer = Timer(const Duration(milliseconds: 520), () {
      if (!mounted) return;
      _longPressTriggered = true;
      _openPosterActions();
    });
  }

  void _cancelLongPressTimer({required bool triggerTapIfShort}) {
    _longPressTimer?.cancel();
    _longPressTimer = null;
    if (triggerTapIfShort && !_longPressTriggered) {
      widget.onTap();
    }
    _longPressTriggered = false;
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final rawImg = item.posterUrl.isNotEmpty ? item.posterUrl : item.backdropUrl;
    final isMetahub = rawImg.contains('images.metahub.space');

    // On Web, prefer resolved TMDB w500 URL immediately instead of metahub.
    final String activeUrl;
    final resolvedPoster = _resolvedTmdbPoster;
    if (resolvedPoster != null && resolvedPoster.isNotEmpty) {
      activeUrl = resolvedPoster;
    } else if (kIsWeb && isMetahub) {
      activeUrl = '';
    } else if (_primaryFailed) {
      activeUrl = '';
    } else {
      activeUrl = rawImg;
    }

    final bool showFallbackCard = activeUrl.isEmpty;

    return RepaintBoundary(
      child: MouseRegion(
        onEnter: (_) => setWebPosterContextMenuSuppressed(true),
        onExit: (_) => setWebPosterContextMenuSuppressed(false),
        child: GestureDetector(
          onLongPress: _openPosterActions,
          onSecondaryTapDown: (_) => _openPosterActions(),
          child: FloxTvFocusable(
            focusNode: widget.focusNode,
            onFocusChange: (f) {
              if (!f) {
                _longPressTimer?.cancel();
                _longPressTriggered = false;
              } else {
                safeEnsureVisible(
                  context,
                  alignment: 0.35,
                  duration: Duration.zero,
                );
              }
              _focused.value = f;
            },
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent) {
                final onArrowUp = widget.onArrowUp;
                if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                    onArrowUp != null) {
                  onArrowUp();
                  return KeyEventResult.handled;
                }
                final onArrowLeft = widget.onArrowLeft;
                if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
                    onArrowLeft != null) {
                  onArrowLeft();
                  return KeyEventResult.handled;
                }
                if (isPosterContextMenuKey(event)) {
                  _openPosterActions();
                  return KeyEventResult.handled;
                }
                if (isTvSelectKey(event.logicalKey)) {
                  _startLongPressTimer();
                  return KeyEventResult.handled;
                }
              } else if (event is KeyUpEvent && isTvSelectKey(event.logicalKey)) {
                _cancelLongPressTimer(triggerTapIfShort: true);
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            onTap: widget.onTap,
            child: ValueListenableBuilder<bool>(
              valueListenable: _focused,
              builder: (_, focused, cardBody) => SizedBox(
                width: 248,
                child: AspectRatio(
                  aspectRatio: 16 / 9,
                  child: FloxSlantedCardFrame(
                    focused: focused,
                    radius: 16,
                    scaleOnFocus: 1.0,
                    backgroundColor: const Color(0xFF121826),
                    child: cardBody!,
                  ),
                ),
              ),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (activeUrl.isNotEmpty && !showFallbackCard)
                    Image.network(
                      activeUrl,
                      fit: BoxFit.cover,
                      cacheWidth: 260,
                      filterQuality: FilterQuality.low,
                      webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                      frameBuilder: (context, child, frame, wasSynchronouslyLoaded) {
                        if (wasSynchronouslyLoaded || frame != null) {
                          return child;
                        }
                        return const _PosterShimmerBox();
                      },
                      errorBuilder: (_, _, _) {
                        if (!_primaryFailed &&
                            activeUrl == rawImg &&
                            _resolvedTmdbPoster == null) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (!mounted) return;
                            setState(() => _primaryFailed = true);
                            _triggerTmdbResolution();
                          });
                          return const _PosterShimmerBox();
                        }
                        if (!_fallbackFailed) {
                          WidgetsBinding.instance.addPostFrameCallback((_) {
                            if (mounted) {
                              setState(() => _fallbackFailed = true);
                            }
                          });
                        }
                        return _StyledPosterFallback(item: item);
                      },
                    )
                  else if (_resolvingPoster)
                    const _PosterShimmerBox()
                  else
                    _StyledPosterFallback(item: item),

                  // Score + Source Badge Top-Left
                  Positioned(
                    top: 6,
                    left: 6,
                    right: 40,
                    child: Wrap(
                      spacing: 4,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FloxScoreBadge(scoreText: item.rating),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 6,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xDE090B10),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: _FloxSearchScreenState._accentCyan
                                  .withValues(alpha: 0.65),
                            ),
                          ),
                          child: Text(
                            item.sourceBadge,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: _FloxSearchScreenState._accentCyan,
                              fontSize: 9.5,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),

                  Positioned(
                    top: 6,
                    right: 6,
                    child: FloxPosterMaturityOverlay(
                      mediaId: item.id,
                      isTv: item.mediaType == 'series',
                      fallbackRating:
                          ParentalControlService.instance.isAdultLabel(
                        item.meta,
                      )
                              ? '18+'
                              : null,
                    ),
                  ),

              // Title & Meta Footer
              Positioned(
                left: 0,
                right: 0,
                bottom: 0,
                child: Container(
                  padding: const EdgeInsets.fromLTRB(8, 22, 8, 8),
                  decoration: const BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [Colors.transparent, Color(0xF0090B10)],
                    ),
                  ),
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.title,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 12,
                          fontWeight: FontWeight.w800,
                          height: 1.15,
                        ),
                      ),
                      if (item.year.isNotEmpty || item.rating.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          [
                            if (item.year.isNotEmpty) item.year,
                            if (item.rating.isNotEmpty) '★ ${item.rating}',
                          ].join(' • '),
                          style: const TextStyle(
                            color: Color(0xFFFBBF24),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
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

class _LoadMoreCard extends StatefulWidget {
  final bool isLoading;
  final VoidCallback onTap;

  const _LoadMoreCard({
    required this.isLoading,
    required this.onTap,
  });

  @override
  State<_LoadMoreCard> createState() => _LoadMoreCardState();
}

class _LoadMoreCardState extends State<_LoadMoreCard> {
  final ValueNotifier<bool> _focused = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _focused.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return RepaintBoundary(
      child: FloxTvFocusable(
        onFocusChange: (f) => _focused.value = f,
        onTap: widget.onTap,
        child: ValueListenableBuilder<bool>(
          valueListenable: _focused,
          builder: (_, focused, _) => AnimatedScale(
            duration: const Duration(milliseconds: 100),
            scale: focused ? 1.05 : 1.0,
            child: Container(
              width: 138,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: focused
                    ? _FloxSearchScreenState._accentCyan
                    : const Color(0xEB141923),
                borderRadius: BorderRadius.circular(12),
                border: Border.all(
                  color: focused
                      ? _FloxSearchScreenState._accentCyan
                      : Colors.white24,
                  width: focused ? 2.0 : 1.2,
                ),
                boxShadow: focused
                    ? [
                        BoxShadow(
                          color: _FloxSearchScreenState._accentCyan
                              .withValues(alpha: 0.42),
                          blurRadius: 12,
                        ),
                      ]
                    : null,
              ),
              child: widget.isLoading
                  ? CircularProgressIndicator(
                      color: focused
                          ? _FloxSearchScreenState._focusTextNavy
                          : _FloxSearchScreenState._accentCyan,
                    )
                  : Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.add_circle_outline_rounded,
                          color: focused
                              ? _FloxSearchScreenState._focusTextNavy
                              : _FloxSearchScreenState._accentCyan,
                          size: 30,
                        ),
                        const SizedBox(height: 8),
                        Text(
                          'Load More',
                          style: TextStyle(
                            color: focused
                                ? _FloxSearchScreenState._focusTextNavy
                                : Colors.white,
                            fontSize: 13,
                            fontWeight: FontWeight.w800,
                          ),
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


class _TmdbPosterResolver {
  static final Map<String, String> _cache = {};
  static final Map<String, Future<String?>> _inFlight = {};

  static Future<String?> resolvePoster({
    required String imdbId,
    required String title,
    required String year,
    required String mediaType,
  }) async {
    final cleanImdb = imdbId.trim().toLowerCase();
    final normTitle = title.trim().toLowerCase();
    final cleanYear = year.trim();
    final key = cleanImdb.startsWith('tt')
        ? '$mediaType:$cleanImdb'
        : '$mediaType:ty:$normTitle:$cleanYear';

    final cached = _cache[key];
    if (cached != null) {
      return cached.isEmpty ? null : cached;
    }
    final pending = _inFlight[key];
    if (pending != null) return pending;

    final future = _fetchFromTmdb(
      imdbId: cleanImdb,
      title: title.trim(),
      year: cleanYear,
      mediaType: mediaType,
    ).then((url) {
      _cache[key] = url ?? '';
      _inFlight.remove(key);
      return url;
    }).catchError((_) {
      _cache[key] = '';
      _inFlight.remove(key);
      return null;
    });

    _inFlight[key] = future;
    return future;
  }

  static Future<String?> _fetchFromTmdb({
    required String imdbId,
    required String title,
    required String year,
    required String mediaType,
  }) async {
    final apiKey = FloxSettingsStore.tmdbApiKey.trim();
    if (apiKey.isEmpty) return null;

    // 1. Exact IMDb ID lookup via /3/find/{imdb_id}
    if (imdbId.startsWith('tt')) {
      try {
        final req = FloxIptvIngestionService.buildTmdbRequest(
          '/3/find/$imdbId',
          queryParameters: const {'external_source': 'imdb_id'},
          apiKeyOrToken: apiKey,
        );
        final res = await FloxIptvIngestionService.resilientGet(
          req.uri.toString(),
          extraHeaders: req.headers,
          timeout: const Duration(seconds: 6),
        );
        if (res.statusCode == 200) {
          final decoded =
              jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
          if (decoded is Map) {
            final primaryKey =
                mediaType == 'series' ? 'tv_results' : 'movie_results';
            final secondaryKey =
                mediaType == 'series' ? 'movie_results' : 'tv_results';
            for (final k in [primaryKey, secondaryKey]) {
              final list = (decoded[k] as List?) ?? const [];
              for (final r in list) {
                if (r is Map) {
                  final p = (r['poster_path'] ?? '').toString().trim();
                  if (p.isNotEmpty) {
                    return 'https://image.tmdb.org/t/p/w500$p';
                  }
                }
              }
            }
          }
        }
      } catch (_) {}
    }

    // 2. Title + release year fallback via /3/search/movie or /3/search/tv
    if (title.isEmpty) return null;
    try {
      final isTv = mediaType == 'series';
      final qp = <String, String>{
        'query': title,
        'include_adult':
            ParentalControlService.instance.isAdultUnlocked ? 'true' : 'false',
        'language': 'en-US',
      };
      if (year.length == 4 && int.tryParse(year) != null) {
        qp[isTv ? 'first_air_date_year' : 'primary_release_year'] = year;
      }
      final req = FloxIptvIngestionService.buildTmdbRequest(
        isTv ? '/3/search/tv' : '/3/search/movie',
        queryParameters: qp,
        apiKeyOrToken: apiKey,
      );
      final res = await FloxIptvIngestionService.resilientGet(
        req.uri.toString(),
        extraHeaders: req.headers,
        timeout: const Duration(seconds: 6),
      );
      if (res.statusCode == 200) {
        final decoded =
            jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        final list =
            (decoded is Map ? decoded['results'] as List? : null) ?? const [];
        for (final r in list) {
          if (r is Map) {
            final p = (r['poster_path'] ?? '').toString().trim();
            if (p.isNotEmpty) {
              return 'https://image.tmdb.org/t/p/w500$p';
            }
          }
        }
      }
    } catch (_) {}

    return null;
  }
}

class _PosterShimmerBox extends StatefulWidget {
  const _PosterShimmerBox();

  @override
  State<_PosterShimmerBox> createState() => _PosterShimmerBoxState();
}

class _PosterShimmerBoxState extends State<_PosterShimmerBox>
    with SingleTickerProviderStateMixin {
  late final AnimationController _ctrl = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 950),
  )..repeat(reverse: true);

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AnimatedBuilder(
      animation: _ctrl,
      builder: (context, _) {
        final t = _ctrl.value;
        return Container(
          decoration: BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
              colors: [
                Color.lerp(const Color(0xFF101624), const Color(0xFF1B2438), t) ??
                    const Color(0xFF101624),
                Color.lerp(const Color(0xFF172033), const Color(0xFF0E1420), t) ??
                    const Color(0xFF172033),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _StyledPosterFallback extends StatelessWidget {
  final FloxFederatedSearchItem item;

  const _StyledPosterFallback({required this.item});

  @override
  Widget build(BuildContext context) {
    final badge = item.mediaType == 'series' ? 'SERIES' : 'MOVIE';
    return Container(
      decoration: const BoxDecoration(
        gradient: LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [Color(0xFF161F33), Color(0xFF0B0F19)],
        ),
      ),
      padding: const EdgeInsets.fromLTRB(10, 36, 10, 56),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 3),
            decoration: BoxDecoration(
              color: const Color(0xFF00E5FF).withValues(alpha: 0.14),
              borderRadius: BorderRadius.circular(6),
              border: Border.all(
                color: const Color(0xFF00E5FF).withValues(alpha: 0.4),
              ),
            ),
            child: Text(
              badge,
              style: const TextStyle(
                color: Color(0xFF00E5FF),
                fontSize: 9.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 0.6,
              ),
            ),
          ),
          const SizedBox(height: 10),
          Text(
            item.title,
            maxLines: 3,
            overflow: TextOverflow.ellipsis,
            textAlign: TextAlign.center,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 13,
              fontWeight: FontWeight.w800,
              height: 1.2,
            ),
          ),
          if (item.year.isNotEmpty) ...[
            const SizedBox(height: 6),
            Text(
              item.year,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.58),
                fontSize: 11,
                fontWeight: FontWeight.w700,
              ),
            ),
          ],
        ],
      ),
    );
  }
}
