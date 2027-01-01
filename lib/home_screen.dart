import 'dart:async';
import 'dart:convert';
import 'dart:math' as math show max, min;
import 'dart:math' show Random;
import 'package:flutter/foundation.dart' show ValueListenable, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'addons_manager_pane.dart';
import 'details_screen.dart';
import 'profile_screen.dart';
import 'profile_storage.dart';
import 'search_screen.dart';
import 'flox_typography.dart';
import 'settings_screen.dart';
import 'settings_theme_store.dart';
import 'explore_screen.dart';
import 'iptv_screen.dart';
import 'iptv_service.dart';
import 'flox_logo.dart';
import 'flox_media_engine.dart';
import 'flox_multiview_screen.dart';
import 'flox_qr_import.dart';
import 'flox_version_service.dart';
import 'omia_guide_screen.dart';
import 'player_screen.dart';
import 'services/content_rating_service.dart';
import 'services/flox_nav_shell.dart';
import 'services/home_layout_store.dart';
import 'services/media_taxonomy.dart';
import 'services/om_ai_profile_memory.dart';
import 'services/om_ai_voice_service.dart';
import 'services/parental_control_service.dart';
import 'services/trailer_service.dart';
import 'services/update_service.dart';
import 'services/watchlist_repository.dart';
import 'sports_hub_screen.dart';
import 'trailer_player_screen.dart';
import 'tv_focus.dart';
import 'vod_screen.dart';
import 'watchlist_screen.dart';
import 'widgets/flox_catchup_screen.dart';
import 'widgets/flox_filter_box_dialog.dart';
import 'widgets/flox_ott_hub_screen.dart';
import 'widgets/flox_quick_filter_chips.dart';
import 'widgets/flox_poster_action_menu.dart';
import 'widgets/flox_poster_artwork.dart';
import 'widgets/flox_slanted_ui.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';

class _CinemetaItem {
  final String id;
  final String title;
  final String rating;
  final String maturity;
  final String year;
  final String meta;
  final String synopsis;
  final String posterUrl;
  final String backdropUrl;
  final String mediaType;
  final String? trailerYoutubeId;
  final bool isRestricted;
  final String heroBadge;
  final List<String> genres;
  final String releaseDate;
  final bool isComingSoon;
  final String categoryTag;
  final String languageLabel;
  final String homeBadgeUrl;
  final String awayBadgeUrl;
  final String sportsScore;
  final String sportsStatus;
  final bool isPriority;

  const _CinemetaItem({
    required this.id,
    required this.title,
    required this.rating,
    this.maturity = 'NR',
    this.year = '',
    required this.meta,
    required this.synopsis,
    this.posterUrl = '',
    required this.backdropUrl,
    this.mediaType = 'movie',
    this.trailerYoutubeId,
    this.isRestricted = false,
    this.heroBadge = '',
    this.genres = const [],
    this.releaseDate = '',
    this.isComingSoon = false,
    this.categoryTag = '',
    this.languageLabel = '',
    this.homeBadgeUrl = '',
    this.awayBadgeUrl = '',
    this.sportsScore = '',
    this.sportsStatus = '',
    this.isPriority = false,
  });

  String get displayGenres => genres.take(2).join(' • ');

  Map<String, dynamic> toJson() => {
        'id': id,
        'title': title,
        'rating': rating,
        'maturity': maturity,
        'year': year,
        'meta': meta,
        'synopsis': synopsis,
        'posterUrl': posterUrl,
        'backdropUrl': backdropUrl,
        'mediaType': mediaType,
        'trailerYoutubeId': trailerYoutubeId,
        'isRestricted': isRestricted,
        'heroBadge': heroBadge,
        'genres': genres,
        'releaseDate': releaseDate,
        'isComingSoon': isComingSoon,
        'categoryTag': categoryTag,
        'languageLabel': languageLabel,
        'homeBadgeUrl': homeBadgeUrl,
        'awayBadgeUrl': awayBadgeUrl,
        'sportsScore': sportsScore,
        'sportsStatus': sportsStatus,
        'isPriority': isPriority,
      };

  factory _CinemetaItem.fromJson(Map<String, dynamic> json) => _CinemetaItem(
        id: (json['id'] ?? '').toString(),
        title: (json['title'] ?? '').toString(),
        rating: (json['rating'] ?? '').toString(),
        maturity: (json['maturity'] ?? 'NR').toString(),
        year: (json['year'] ?? '').toString(),
        meta: (json['meta'] ?? '').toString(),
        synopsis: (json['synopsis'] ?? '').toString(),
        posterUrl: (json['posterUrl'] ?? '').toString(),
        backdropUrl: (json['backdropUrl'] ?? '').toString(),
        mediaType: (json['mediaType'] ?? 'movie').toString(),
        trailerYoutubeId: json['trailerYoutubeId']?.toString(),
        isRestricted: json['isRestricted'] == true,
        heroBadge: (json['heroBadge'] ?? '').toString(),
        genres: (json['genres'] as List?)
                ?.map((e) => e.toString())
                .toList() ??
            const [],
        releaseDate: (json['releaseDate'] ?? '').toString(),
        isComingSoon: json['isComingSoon'] == true,
        categoryTag: (json['categoryTag'] ?? '').toString(),
        languageLabel: (json['languageLabel'] ?? '').toString(),
        homeBadgeUrl: (json['homeBadgeUrl'] ?? '').toString(),
        awayBadgeUrl: (json['awayBadgeUrl'] ?? '').toString(),
        sportsScore: (json['sportsScore'] ?? '').toString(),
        sportsStatus: (json['sportsStatus'] ?? '').toString(),
        isPriority: json['isPriority'] == true,
      );
}

class _InlineTrailerViewState {
  final String? targetKey;
  final VideoPlayerController? controller;
  final bool ready;
  final bool muted;

  const _InlineTrailerViewState({
    this.targetKey,
    this.controller,
    this.ready = false,
    this.muted = true,
  });

  static const empty = _InlineTrailerViewState();
}

const String _kLegacySportsBackdropUrl =
    'https://image.tmdb.org/t/p/w1280/2u7zbn8EudG6kLlBzUYqP8RyFU4.jpg';

const Map<String, String> _kHeroLanguageLabels = {
  'hi': 'Hindi',
  'te': 'Telugu',
  'ta': 'Tamil',
  'ml': 'Malayalam',
  'kn': 'Kannada',
  'en': 'English',
  'bn': 'Bengali',
  'mr': 'Marathi',
  'pa': 'Punjabi',
  'gu': 'Gujarati',
};

const Map<int, String> _kHomeTmdbGenreNames = {
  28: 'Action',
  12: 'Adventure',
  16: 'Animation',
  35: 'Comedy',
  80: 'Crime',
  99: 'Documentary',
  18: 'Drama',
  10751: 'Family',
  14: 'Fantasy',
  36: 'History',
  27: 'Horror',
  10402: 'Music',
  9648: 'Mystery',
  10749: 'Romance',
  878: 'Sci-Fi',
  10770: 'TV Movie',
  53: 'Thriller',
  10752: 'War',
  37: 'Western',
  10759: 'Action & Adventure',
  10762: 'Kids',
  10763: 'News',
  10764: 'Reality',
  10765: 'Sci-Fi & Fantasy',
  10766: 'Soap',
  10767: 'Talk',
  10768: 'War & Politics',
};

class _HomeLiveChannelItem {
  final String id;
  final String name;
  final String logoUrl;
  final String streamUrl;
  final String epgTitle;
  final String groupName;

  const _HomeLiveChannelItem({
    required this.id,
    required this.name,
    required this.logoUrl,
    required this.streamUrl,
    this.epgTitle = '',
    this.groupName = '',
  });
}

class _MenuEntry {
  final String label;
  final IconData icon;

  const _MenuEntry({required this.label, required this.icon});
}

class FloxHomeScreen extends StatefulWidget {
  const FloxHomeScreen({super.key});

  @override
  State<FloxHomeScreen> createState() => _FloxHomeScreenState();
}

class _FloxHomeScreenState extends State<FloxHomeScreen>
    with WidgetsBindingObserver {
  static const Color _tvAccent = Color(0xFF00D4FF);
  static const Color _tvFocusFill = Color(0x2400D4FF);

  final List<_MenuEntry> menuEntries = const [
    _MenuEntry(label: 'Explore', icon: Icons.explore_outlined),
    _MenuEntry(label: 'Home', icon: Icons.home_rounded),
    _MenuEntry(label: 'OTT Hub', icon: Icons.apps_rounded),
    _MenuEntry(label: 'IPTV', icon: Icons.live_tv_rounded),
    _MenuEntry(label: 'SportsHub', icon: Icons.sports_soccer_rounded),
    _MenuEntry(label: 'Addons', icon: Icons.extension_rounded),
    _MenuEntry(label: 'Watchlist', icon: Icons.bookmark_rounded),
    _MenuEntry(label: 'OmiaTV Guide', icon: Icons.menu_book_rounded),
    _MenuEntry(label: 'Settings', icon: Icons.settings_rounded),
  ];

  late final List<FocusNode> _drawerItemNodes;
  final FocusNode _drawerProfileNode = FocusNode(debugLabel: 'drawer_profile');
  final FocusNode _navSearchPillNode = FocusNode(debugLabel: 'nav_search_pill');
  final FocusNode _navHomePillNode = FocusNode(debugLabel: 'nav_home_pill');
  final FocusNode _navLiveTvPillNode = FocusNode(debugLabel: 'nav_livetv_pill');
  final FocusNode _navVodPillNode = FocusNode(debugLabel: 'nav_vod_pill');
  final FocusNode _navOttPillNode = FocusNode(debugLabel: 'nav_ott_pill');
  final FocusNode _navSportsPillNode = FocusNode(debugLabel: 'nav_sports_pill');
  final FocusNode _navWatchlistPillNode =
      FocusNode(debugLabel: 'nav_watchlist_pill');
  final FocusNode _homeSettingsPillNode =
      FocusNode(debugLabel: 'home_settings_pill');
  DateTime? _lastHomeBackPressAt;
  Timer? _exitToastTimer;
  bool _showExitToast = false;
  final FocusNode _homeReorderPillNode =
      FocusNode(debugLabel: 'home_reorder_pill');
  final FocusNode _homeCategoryPillNode =
      FocusNode(debugLabel: 'home_category_pill');
  final FocusNode _homeRatingsPillNode =
      FocusNode(debugLabel: 'home_ratings_pill');
  final FocusNode _homeFontSizePillNode =
      FocusNode(debugLabel: 'home_font_size_pill');
  final FocusNode _homeChangelogPillNode =
      FocusNode(debugLabel: 'home_changelog_pill');
  final FocusNode _homeOmAiPillNode =
      FocusNode(debugLabel: 'home_om_ai_pill');
  final FocusNode _homeProfileAvatarNode =
      FocusNode(debugLabel: 'home_profile_avatar');
  String? _welcomeBubbleName;
  final FocusNode _updateBannerPrimaryNode =
      FocusNode(debugLabel: 'home_update_banner_primary');
  final FocusNode _heroBannerNode = FocusNode(debugLabel: 'hero_banner');
  bool _heroBannerFocused = false;
  final FocusNode _heroPlayNode = FocusNode(debugLabel: 'hero_play');
  final FocusNode _heroStreamsNode = FocusNode(debugLabel: 'hero_streams');
  final FocusNode _heroTrailerNode = FocusNode(debugLabel: 'hero_trailer');
  final FocusNode _heroMuteNode = FocusNode(debugLabel: 'hero_mute');
  final FocusNode _firstCatalogCardNode =
      FocusNode(debugLabel: 'home_first_catalog_card');
  final FocusNode _genresFirstNode =
      FocusNode(debugLabel: 'home_genres_first');
  final Map<String, Map<int, FocusNode>> _rowCardNodes = {};
  final Map<String, GlobalKey> _rowContainerKeys = {};
  final Map<String, int> _lastColByRow = {};
  bool _homeDisposed = false;
  int _activeHomeRowIndex = 0;
  int _activeHomeItemIndex = 0;
  static const String _heroCachePrefsKey = 'flox_cached_hero_slides_v2';
  static const int _maxHeroSlides = 12;
  static const Duration _inlineTrailerDwell = Duration(milliseconds: 1500);
  final int _heroSessionSeed =
      DateTime.now().microsecondsSinceEpoch ^ Random().nextInt(1 << 20);
  bool _appInBackground = false;
  bool _lastMenuOpenState = false;
  bool _lastSubScreenState = false;
  bool _heroZoneFocused = true;
  DateTime? _heroUserPausedUntil;
  DateTime? _heroTrailerStartedAt;
  Timer? _heroAutoAdvanceTimer;
  Timer? _trailerDwellTimer;
  int _trailerRequestToken = 0;
  VideoPlayerController? _sharedTrailerController;
  String? _sharedTrailerTargetKey;
  bool _sharedTrailerMuted = true;
  bool _sharedTrailerReady = false;
  bool _sharedTrailerFirstFrameRendered = false;
  final ValueNotifier<_InlineTrailerViewState> _inlineTrailerNotifier =
      ValueNotifier<_InlineTrailerViewState>(_InlineTrailerViewState.empty);
  List<_HomeLiveChannelItem> _homeLiveChannels = [];
  List<_CinemetaItem> _dynamicHeroSlides = [];
  final ScrollController _homeScrollController = ScrollController();
  Timer? _clockTimer;
  int _focusedDrawerIndex = 1;
  bool _isProfileRowFocused = false;
  DateTime? _lastBackHandledAt;

  int selectedMenuIndex = 1;
  bool get isMenuOpen => FloxNavShell.instance.isMenuOpen;
  bool _openedSportsHubFromSettings = false;
  int _settingsInitialCategory = 0;
  String _ottHubSection = 'all';
  bool _watchlistContinueMode = false;
  int _exploreInitialTab = 0;
  String? _discoverInitialGenreId;
  Map<String, String> _genreBackdrops = const {};
  int heroIndex = 0;

  FloxProfile? _activeProfile;
  bool isLoadingCatalog = true;
  String? catalogError;

  List<_CinemetaItem> _rawPopularMovies = [];
  List<_CinemetaItem> _rawNewMovies = [];
  List<_CinemetaItem> _rawPopularSeries = [];
  List<_CinemetaItem> _rawNewSeries = [];
  List<_CinemetaItem> _rawPopularSoap = [];
  List<_CinemetaItem> _rawPopularShows = [];
  List<_CinemetaItem> _rawFreshGlobalMovies = [];
  List<_CinemetaItem> _rawFreshGlobalSeries = [];
  List<_CinemetaItem> _rawComingSoonMovies = [];
  List<_CinemetaItem> _rawComingSoonSeries = [];

  List<FloxWatchHistoryItem> _recentWatchHistory = const [];
  List<_CinemetaItem> _allSuggestedForYou = const [];
  List<_CinemetaItem> _suggestedForYou = const [];
  bool _hasWatchHistoryForSuggestions = false;

  List<_CinemetaItem> heroItems = [];
  List<_CinemetaItem> popularMovies = [];
  List<_CinemetaItem> newMovies = [];
  List<_CinemetaItem> popularSeries = [];
  List<_CinemetaItem> newSeries = [];
  List<_CinemetaItem> popularSoap = [];
  List<_CinemetaItem> popularShows = [];
  List<_CinemetaItem> freshGlobalMovies = [];
  List<_CinemetaItem> freshGlobalSeries = [];
  List<_CinemetaItem> comingSoonMovies = [];
  List<_CinemetaItem> comingSoonSeries = [];

  FloxMediaCategory _homeCategory = FloxMediaCategory.all;

  bool get _canAccessRestricted => ParentalControlService.instance.isAdultUnlocked;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FloxNavShell.instance.attachHomeShell(
      navKey: FloxNavShell.instance.navigatorKey ?? GlobalKey<NavigatorState>(),
      onSelectMenu: _selectMenuIndex,
      onSelectSubmenu: _selectSubmenuTarget,
    );
    _registerHomeFocusAnchor();
    _drawerItemNodes = List.generate(
      menuEntries.length,
      (i) => FocusNode(debugLabel: 'drawer_${menuEntries[i].label}'),
    );
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) {
      if (mounted && isMenuOpen) setState(() {});
    });
    _startHeroAutoAdvanceTimer();
    _lastMenuOpenState = isMenuOpen;
    _lastSubScreenState = FloxNavShell.instance.isSubScreen;
    FloxNavShell.instance.addListener(_onNavShellChanged);
    unawaited(FloxHomeLayoutStore.instance.load());
    unawaited(_loadHomeLiveChannels());
    unawaited(_loadHomeGenreBackdrops());
    unawaited(_loadSuggestedForYou());
    FloxIptvDatabase.instance.revision.addListener(_onIptvDbRevisionChanged);
    unawaited(FloxVersionService.instance.load(forceRefresh: kIsWeb));
    FloxProfileStorage.activeProfileNotifier.addListener(
      _onActiveProfileChanged,
    );
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final pendingWelcome =
          OmAiProfileMemory.instance.consumeWelcomePending();
      if (pendingWelcome != null) {
        setState(() => _welcomeBubbleName = pendingWelcome);
      }
      final greetName = pendingWelcome ??
          FloxProfileStorage.activeProfileNotifier.value?.name ??
          '';
      unawaited(OmAiVoiceService.instance.speakHomeWelcomeIfNeeded(greetName));
      unawaited(UpdateService.instance.checkForUpdate());
    });
    _initProfileAndCatalogs();
  }

  void _onNavShellChanged() {
    final shell = FloxNavShell.instance;
    final open = shell.isMenuOpen;
    final isSubScreen = shell.isSubScreen;
    final returnedToHomeFromSubScreen =
        _lastSubScreenState &&
        !isSubScreen &&
        !open &&
        selectedMenuIndex == 1 &&
        !shell.isModalPopupOpen &&
        !shell.isFullScreenVideo;
    _lastSubScreenState = isSubScreen;

    if (returnedToHomeFromSubScreen && mounted) {
      _scrollHomeToTop();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || isMenuOpen || selectedMenuIndex != 1) return;
        if (_navHomePillNode.canRequestFocus &&
            _navHomePillNode.context != null) {
          _navHomePillNode.requestFocus();
        }
      });
    }

    if (open == _lastMenuOpenState) return;
    _lastMenuOpenState = open;
    if (open) {
      _stopSharedInlineTrailer();
    } else if (mounted &&
        selectedMenuIndex == 1 &&
        !_appInBackground &&
        _heroZoneFocused) {
      _scheduleActiveHeroTrailer();
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    _appInBackground = state != AppLifecycleState.resumed;
    if (_appInBackground) {
      _stopSharedInlineTrailer();
    } else if (mounted) {
      unawaited(UpdateService.instance.checkForUpdate());
      if (selectedMenuIndex == 1 && !isMenuOpen && _heroZoneFocused) {
        _scheduleActiveHeroTrailer();
      }
    }
  }

  void _startHeroAutoAdvanceTimer() {
    _heroAutoAdvanceTimer?.cancel();
    _heroAutoAdvanceTimer = Timer.periodic(const Duration(seconds: 9), (_) {
      final pausedByUser = _heroUserPausedUntil != null &&
          DateTime.now().isBefore(_heroUserPausedUntil!);
      final heroTrailerPlaying = _sharedTrailerReady &&
          _sharedTrailerTargetKey != null &&
          _sharedTrailerTargetKey!.startsWith('hero:') &&
          _heroTrailerStartedAt != null &&
          DateTime.now().difference(_heroTrailerStartedAt!) <
              const Duration(seconds: 25);
      if (!mounted ||
          selectedMenuIndex != 1 ||
          isMenuOpen ||
          _appInBackground ||
          pausedByUser ||
          heroTrailerPlaying ||
          heroItems.length <= 1) {
        return;
      }
      _setHeroSlideIndex((heroIndex + 1) % heroItems.length);
    });
  }

  void _pauseHeroAutoRotateBriefly() {
    _heroUserPausedUntil = DateTime.now().add(const Duration(seconds: 12));
    _startHeroAutoAdvanceTimer();
  }

  void _publishInlineTrailerState() {
    _inlineTrailerNotifier.value = _InlineTrailerViewState(
      targetKey: _sharedTrailerTargetKey,
      controller: _sharedTrailerController,
      ready: _sharedTrailerReady,
      muted: _sharedTrailerMuted,
    );
  }

  void _onSharedTrailerValueChanged() {
    final vc = _sharedTrailerController;
    if (vc == null || _homeDisposed || !mounted) return;
    final val = vc.value;
    if (val.hasError) {
      _stopSharedInlineTrailer();
      return;
    }
    if (val.isInitialized &&
        val.isPlaying &&
        val.position >= const Duration(milliseconds: 120) &&
        val.size.width > 0 &&
        val.size.height > 0) {
      _sharedTrailerFirstFrameRendered = true;
    }
    final isReady = val.isInitialized &&
        !val.hasError &&
        val.isPlaying &&
        _sharedTrailerFirstFrameRendered &&
        val.size.width > 0 &&
        val.size.height > 0;
    if (isReady != _sharedTrailerReady) {
      _sharedTrailerReady = isReady;
      if (isReady &&
          _sharedTrailerTargetKey != null &&
          _sharedTrailerTargetKey!.startsWith('hero:')) {
        _heroTrailerStartedAt = DateTime.now();
      }
      _publishInlineTrailerState();
    }
  }

  void _stopSharedInlineTrailer({
    String? onlyIfTargetKey,
    bool cancelTimer = true,
    bool notify = true,
  }) {
    if (onlyIfTargetKey != null && _sharedTrailerTargetKey != onlyIfTargetKey) {
      return;
    }
    _trailerRequestToken++;
    if (cancelTimer) {
      _trailerDwellTimer?.cancel();
      _trailerDwellTimer = null;
    }
    final old = _sharedTrailerController;
    _sharedTrailerController = null;
    _sharedTrailerTargetKey = null;
    _sharedTrailerReady = false;
    _sharedTrailerFirstFrameRendered = false;
    _heroTrailerStartedAt = null;
    if (old != null) {
      old.removeListener(_onSharedTrailerValueChanged);
      unawaited(() async {
        try {
          await old.pause();
        } catch (_) {}
        try {
          await old.dispose();
        } catch (_) {}
      }());
    }
    if (notify && !_homeDisposed && mounted) {
      _publishInlineTrailerState();
    }
  }

  void _toggleSharedTrailerMute() {
    _sharedTrailerMuted = !_sharedTrailerMuted;
    final vc = _sharedTrailerController;
    if (vc != null) {
      unawaited(vc.setVolume(_sharedTrailerMuted ? 0.0 : 1.0));
    }
    if (!_homeDisposed && mounted) {
      _publishInlineTrailerState();
    }
  }

  bool _canPlayInlineTrailerNow() {
    if (kIsWeb || _homeDisposed || !mounted) return false;
    if (selectedMenuIndex != 1 || isMenuOpen || _appInBackground) return false;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return false;
    return true;
  }

  void _scheduleInlineTrailer({
    required String targetKey,
    required _CinemetaItem item,
  }) {
    if (_sharedTrailerTargetKey == targetKey &&
        (_sharedTrailerController != null || _trailerDwellTimer != null)) {
      return;
    }
    _stopSharedInlineTrailer();
    if (item.mediaType == 'sports' || !_canPlayInlineTrailerNow()) {
      return;
    }
    _sharedTrailerTargetKey = targetKey;
    final token = _trailerRequestToken;
    _trailerDwellTimer = Timer(_inlineTrailerDwell, () async {
      if (token != _trailerRequestToken || !_canPlayInlineTrailerNow()) {
        return;
      }
      final ytId = await _resolveTrailerYoutubeId(item).timeout(
        const Duration(seconds: 3),
        onTimeout: () => null,
      );
      if (token != _trailerRequestToken ||
          !_canPlayInlineTrailerNow() ||
          ytId == null ||
          ytId.isEmpty) {
        return;
      }
      final streamUrl = await FloxTrailerService.instance
          .resolveDirectStreamUrl(
            ytId,
            timeout: const Duration(seconds: 4),
            allowVideoOnly: true,
          );
      if (token != _trailerRequestToken ||
          !_canPlayInlineTrailerNow() ||
          streamUrl == null ||
          streamUrl.isEmpty) {
        return;
      }
      VideoPlayerController? vc;
      try {
        final trimmedUrl = streamUrl.trim();
        final uri = Uri.tryParse(trimmedUrl);
        if (uri == null ||
            (uri.scheme != 'http' && uri.scheme != 'https') ||
            uri.host.isEmpty) {
          return;
        }
        if (token != _trailerRequestToken || !_canPlayInlineTrailerNow()) {
          return;
        }
        vc = VideoPlayerController.networkUrl(
          uri,
          viewType: VideoViewType.textureView,
          httpHeaders: const {
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 11; AFTMM) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
          },
        );
        await vc.initialize().timeout(const Duration(seconds: 6));
        if (token != _trailerRequestToken || !_canPlayInlineTrailerNow()) {
          try {
            unawaited(vc.dispose());
          } catch (_) {}
          return;
        }
        await vc.setLooping(true);
        await vc.setVolume(_sharedTrailerMuted ? 0.0 : 1.0);
        if (token != _trailerRequestToken || !_canPlayInlineTrailerNow()) {
          try {
            unawaited(vc.dispose());
          } catch (_) {}
          return;
        }
        _sharedTrailerController = vc;
        _sharedTrailerReady = false;
        _sharedTrailerFirstFrameRendered = false;
        vc.addListener(_onSharedTrailerValueChanged);
        await vc.play();
        if (token != _trailerRequestToken || !_canPlayInlineTrailerNow()) {
          _stopSharedInlineTrailer();
          return;
        }
        _onSharedTrailerValueChanged();
        _publishInlineTrailerState();
      } catch (e) {
        debugPrint('[HomeTrailer] inline preview failed: $e');
        if (vc != null) {
          if (_sharedTrailerController == vc) {
            _stopSharedInlineTrailer();
          } else {
            try {
              unawaited(vc.dispose());
            } catch (_) {}
          }
        }
      }
    });
  }

  void _scheduleActiveHeroTrailer() {
    if (heroItems.isEmpty || !_heroZoneFocused || !_canPlayInlineTrailerNow()) {
      return;
    }
    final slide = heroItems[heroIndex % heroItems.length];
    if (slide.mediaType == 'sports') {
      _stopSharedInlineTrailer();
      return;
    }
    _scheduleInlineTrailer(
      targetKey: 'hero:${slide.id}',
      item: slide,
    );
  }

  void _stepHeroSlide(int delta) {
    if (heroItems.length <= 1) return;
    _pauseHeroAutoRotateBriefly();
    final next = (heroIndex + delta + heroItems.length) % heroItems.length;
    _setHeroSlideIndex(next);
  }

  void _setHeroSlideIndex(int nextIndex) {
    if (heroItems.isEmpty) return;
    final normalized = nextIndex % heroItems.length;
    if (normalized == heroIndex) return;
    _stopSharedInlineTrailer();
    setState(() {
      heroIndex = normalized;
    });
    _precacheAdjacentHeroSlides();
    if (_heroZoneFocused && _canPlayInlineTrailerNow()) {
      _scheduleActiveHeroTrailer();
    }
  }

  void _onActiveProfileChanged() {
    final updated = FloxProfileStorage.activeProfileNotifier.value;
    if (mounted && updated != null) {
      setState(() => _activeProfile = updated);
    }
  }

  @override
  void dispose() {
    _homeDisposed = true;
    _stopSharedInlineTrailer(notify: false);
    FloxNavShell.instance.removeListener(_onNavShellChanged);
    FloxIptvDatabase.instance.revision.removeListener(_onIptvDbRevisionChanged);
    FloxProfileStorage.activeProfileNotifier.removeListener(
      _onActiveProfileChanged,
    );
    WidgetsBinding.instance.removeObserver(this);
    _clockTimer?.cancel();
    _heroAutoAdvanceTimer?.cancel();
    _exitToastTimer?.cancel();
    _inlineTrailerNotifier.dispose();
    _homeScrollController.dispose();
    _drawerProfileNode.dispose();
    _navSearchPillNode.dispose();
    _navHomePillNode.dispose();
    _navLiveTvPillNode.dispose();
    _navVodPillNode.dispose();
    _navOttPillNode.dispose();
    _navSportsPillNode.dispose();
    _navWatchlistPillNode.dispose();
    _homeSettingsPillNode.dispose();
    _homeReorderPillNode.dispose();
    _homeCategoryPillNode.dispose();
    _homeRatingsPillNode.dispose();
    _homeFontSizePillNode.dispose();
    _homeChangelogPillNode.dispose();
    _homeOmAiPillNode.dispose();
    _homeProfileAvatarNode.dispose();
    _updateBannerPrimaryNode.dispose();
    _heroBannerNode.dispose();
    _heroPlayNode.dispose();
    _heroStreamsNode.dispose();
    _heroTrailerNode.dispose();
    _heroMuteNode.dispose();
    _firstCatalogCardNode.dispose();
    _genresFirstNode.dispose();
    for (final rowMap in _rowCardNodes.values) {
      for (final node in rowMap.values) {
        if (node != _firstCatalogCardNode) node.dispose();
      }
    }
    _rowCardNodes.clear();
    for (final node in _drawerItemNodes) {
      node.dispose();
    }
    super.dispose();
  }

  void _scrollHomeToTop() {
    if (_homeScrollController.hasClients && _homeScrollController.offset > 0) {
      _homeScrollController.animateTo(
        0,
        duration: const Duration(milliseconds: 110),
        curve: Curves.easeOut,
      );
    }
  }

  void _focusTopBarNode(FocusNode node) {
    if (_homeDisposed || !mounted || isMenuOpen) return;
    if (_safeRequestFocus(node) && node.context != null) {
      Scrollable.ensureVisible(
        node.context!,
        alignment: 0.5,
        duration: const Duration(milliseconds: 140),
        curve: Curves.easeOut,
      );
    }
  }

  bool _safeRequestFocus(FocusNode? node) {
    if (_homeDisposed || !mounted || node == null) return false;
    try {
      final ctx = node.context;
      if (ctx == null || !ctx.mounted || !node.canRequestFocus) return false;
      node.requestFocus();
      return true;
    } catch (_) {
      return false;
    }
  }

  void _moveUpToTopNav() {
    _scrollHomeToTop();
    _focusTopBarNode(_navHomePillNode);
  }

  void _moveDownFromTopNav() {
    if (selectedMenuIndex != 1) {
      if (!FocusScope.of(context).focusInDirection(TraversalDirection.down)) {
        FocusScope.of(context).nextFocus();
      }
      return;
    }
    _scrollHomeToTop();
    if (!mounted || isMenuOpen) return;
    if (UpdateService.instance.shouldShowBanner &&
        _updateBannerPrimaryNode.context != null &&
        _updateBannerPrimaryNode.canRequestFocus) {
      _updateBannerPrimaryNode.requestFocus();
    } else if (heroItems.isNotEmpty &&
        _heroBannerNode.context != null &&
        _heroBannerNode.canRequestFocus) {
      _heroBannerNode.requestFocus();
    } else if (heroItems.isNotEmpty &&
        _heroPlayNode.context != null &&
        _heroPlayNode.canRequestFocus) {
      _heroPlayNode.requestFocus();
    } else if (_firstCatalogCardNode.context != null &&
        _firstCatalogCardNode.canRequestFocus) {
      _firstCatalogCardNode.requestFocus();
    } else {
      FocusScope.of(context).focusInDirection(TraversalDirection.down);
    }
  }

  void _handleUpFromFirstRow() {
    if (heroItems.isEmpty) {
      _moveUpToTopNav();
      return;
    }
    _scrollHomeToTop();
    if (_heroBannerNode.context != null && _heroBannerNode.canRequestFocus) {
      _heroBannerNode.requestFocus();
    } else if (_heroPlayNode.context != null && _heroPlayNode.canRequestFocus) {
      _heroPlayNode.requestFocus();
    } else {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || isMenuOpen || selectedMenuIndex != 1) return;
        if (_heroBannerNode.canRequestFocus &&
            _heroBannerNode.context != null) {
          _heroBannerNode.requestFocus();
        } else if (_heroPlayNode.canRequestFocus &&
            _heroPlayNode.context != null) {
          _heroPlayNode.requestFocus();
        } else {
          _moveUpToTopNav();
        }
      });
    }
  }

  void _moveDownFromHeroActions() {
    final visible = _visibleHomeRowIds();
    if (visible.isNotEmpty && _focusHomeRowById(visible.first)) {
      return;
    }
    if (_firstCatalogCardNode.canRequestFocus) {
      _firstCatalogCardNode.requestFocus();
    } else {
      FocusScope.of(context).focusInDirection(TraversalDirection.down);
    }
  }

  void _registerHomeFocusAnchor() {
    if (selectedMenuIndex != 1) return;
    FloxNavShell.instance.registerTopLevelFocusAnchor(
      isAtFirstItem: _isAtFirstHomeItem,
      focusFirstItem: _focusFirstHomeItem,
    );
  }

  bool _isAtFirstHomeItem() {
    final nearTop =
        !_homeScrollController.hasClients || _homeScrollController.offset < 120;
    if (!nearTop) return false;
    if (_navHomePillNode.hasFocus) return true;
    return heroItems.isEmpty &&
        _activeHomeRowIndex == 0 &&
        _activeHomeItemIndex == 0 &&
        _firstCatalogCardNode.hasFocus;
  }

  void _focusFirstHomeItem() {
    _scrollHomeToTop();
    _activeHomeRowIndex = 0;
    _activeHomeItemIndex = 0;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || isMenuOpen || selectedMenuIndex != 1) return;
      if (_navHomePillNode.canRequestFocus &&
          _navHomePillNode.context != null) {
        _navHomePillNode.requestFocus();
      } else if (heroItems.isNotEmpty &&
          _heroPlayNode.canRequestFocus &&
          _heroPlayNode.context != null) {
        _heroPlayNode.requestFocus();
      } else if (_firstCatalogCardNode.canRequestFocus &&
          _firstCatalogCardNode.context != null) {
        _firstCatalogCardNode.requestFocus();
      }
    });
  }

  void _openMenuDrawer() {
    FloxNavShell.instance.openMenuDrawer(context);
  }

  void _closeMenuDrawer() {
    FloxNavShell.instance.closeMenuDrawer(restoreFocus: true);
  }

  void _selectMenuIndex(int index) {
    if (index != 1) {
      _stopSharedInlineTrailer();
    }
    if (!FloxNavShell.instance.isMenuOpen) {
      FloxNavShell.instance.clearPushedRoutesToRoot();
    }
    if (selectedMenuIndex == 3 && index != 3) {
      FloxPlayerService.instance.cancelPendingOpens();
      unawaited(FloxPlayerService.instance.stop());
    }
    FloxNavShell.instance.setSelectedMenuIndex(index);
    setState(() {
      selectedMenuIndex = index;
      _focusedDrawerIndex = index;
      if (index != 0) {
        _exploreInitialTab = 0;
        _discoverInitialGenreId = null;
      } else {
        _exploreInitialTab = 0;
      }
      if (index != 2) _ottHubSection = 'all';
      if (index != 4) _openedSportsHubFromSettings = false;
      if (index != 6) _watchlistContinueMode = false;
      if (index != 8) _settingsInitialCategory = 0;
    });
    if (index == 1) {
      _registerHomeFocusAnchor();
      _focusFirstHomeItem();
    }
  }

  void _selectSubmenuTarget(FloxSubmenuTarget target) {
    _stopSharedInlineTrailer();
    if (!FloxNavShell.instance.isMenuOpen) {
      FloxNavShell.instance.clearPushedRoutesToRoot();
    }
    if (selectedMenuIndex == 3 && target != FloxSubmenuTarget.iptvLive) {
      FloxPlayerService.instance.cancelPendingOpens();
      unawaited(FloxPlayerService.instance.stop());
    }
    switch (target) {
      case FloxSubmenuTarget.ottSports:
      case FloxSubmenuTarget.ottIndian:
      case FloxSubmenuTarget.ottGlobal:
        final section = switch (target) {
          FloxSubmenuTarget.ottSports => 'sports',
          FloxSubmenuTarget.ottIndian => 'indian',
          _ => 'world',
        };
        FloxNavShell.instance.setSelectedMenuIndex(2);
        setState(() {
          _ottHubSection = section;
          selectedMenuIndex = 2;
          _focusedDrawerIndex = 2;
          _discoverInitialGenreId = null;
          _openedSportsHubFromSettings = false;
          _settingsInitialCategory = 0;
        });
      case FloxSubmenuTarget.iptvLive:
        _selectMenuIndex(3);
      case FloxSubmenuTarget.iptvVod:
      case FloxSubmenuTarget.iptvCatchup:
      case FloxSubmenuTarget.iptvMultiView:
        final Widget routeScreen = switch (target) {
          FloxSubmenuTarget.iptvVod =>
            const FloxVodScreen(initialKind: 'all'),
          FloxSubmenuTarget.iptvCatchup => const FloxCatchUpScreen(),
          _ => const FloxMultiviewScreen(sourceLabel: 'OmiaTV LIVE'),
        };
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          Navigator.of(context).push(
            MaterialPageRoute(builder: (_) => routeScreen),
          );
        });
      case FloxSubmenuTarget.watchlistSaved:
      case FloxSubmenuTarget.watchlistContinue:
        final continueMode = target == FloxSubmenuTarget.watchlistContinue;
        FloxNavShell.instance.setSelectedMenuIndex(6);
        setState(() {
          _watchlistContinueMode = continueMode;
          selectedMenuIndex = 6;
          _focusedDrawerIndex = 6;
          _exploreInitialTab = 0;
          _discoverInitialGenreId = null;
          _openedSportsHubFromSettings = false;
          _settingsInitialCategory = 0;
        });
    }
  }

  void _openDiscoverWithGenre(String genreId) {
    _stopSharedInlineTrailer();
    if (selectedMenuIndex == 3) {
      FloxPlayerService.instance.cancelPendingOpens();
      unawaited(FloxPlayerService.instance.stop());
    }
    FloxNavShell.instance.setSelectedMenuIndex(0);
    setState(() {
      _exploreInitialTab = 1;
      _discoverInitialGenreId = genreId;
      selectedMenuIndex = 0;
      _focusedDrawerIndex = 0;
      _openedSportsHubFromSettings = false;
      _settingsInitialCategory = 0;
    });
  }

  void _handleGuideAction(OmiaGuideAction action) {
    _stopSharedInlineTrailer();
    switch (action) {
      case OmiaGuideAction.switchProfile:
        Navigator.of(context).push(
          MaterialPageRoute(builder: (_) => const ProfileSelectionScreen()),
        );
      case OmiaGuideAction.openExplore:
        _selectMenuIndex(0);
      case OmiaGuideAction.openLiveTv:
        _selectMenuIndex(3);
      case OmiaGuideAction.openSportsHub:
        _selectMenuIndex(4);
      case OmiaGuideAction.openAddons:
        _selectMenuIndex(5);
      case OmiaGuideAction.openMovies:
        Navigator.of(context).push(
          MaterialPageRoute(
            builder: (_) => const FloxVodScreen(initialKind: 'all'),
          ),
        );
      case OmiaGuideAction.openPlaylists:
        FloxNavShell.instance.setSelectedMenuIndex(8);
        setState(() {
          selectedMenuIndex = 8;
          _focusedDrawerIndex = 8;
          _settingsInitialCategory = 9;
        });
      case OmiaGuideAction.parentalControls:
        FloxNavShell.instance.setSelectedMenuIndex(8);
        setState(() {
          selectedMenuIndex = 8;
          _focusedDrawerIndex = 8;
          _settingsInitialCategory = 8;
        });
      case OmiaGuideAction.playbackSettings:
        FloxNavShell.instance.setSelectedMenuIndex(8);
        setState(() {
          selectedMenuIndex = 8;
          _focusedDrawerIndex = 8;
          _settingsInitialCategory = 5;
        });
      case OmiaGuideAction.openSettings:
        _selectMenuIndex(8);
      case OmiaGuideAction.openSync:
        FloxQrImportService.showImportDialog(
          context,
          initialTarget: FloxQrTarget.all,
        );
      case OmiaGuideAction.checkUpdates:
        UpdateService.instance.checkForUpdate(force: true);
        FloxVersionService.showChangelogModal(context);
    }
  }

  List<_CinemetaItem> _sanitizeHeroSlide(_CinemetaItem item) {
    if (item.title.trim().isEmpty) return const [];
    if (item.mediaType == 'sports' &&
        item.backdropUrl.trim() == _kLegacySportsBackdropUrl) {
      return [
        _CinemetaItem(
          id: item.id,
          title: item.title,
          rating: item.rating,
          maturity: item.maturity,
          year: item.year,
          meta: item.meta,
          synopsis: item.synopsis,
          posterUrl: item.posterUrl,
          backdropUrl: '',
          mediaType: 'sports',
          isRestricted: item.isRestricted,
          heroBadge: item.heroBadge,
          genres: item.genres,
          releaseDate: item.releaseDate,
          isComingSoon: item.isComingSoon,
          categoryTag: 'sports',
          languageLabel: item.languageLabel,
          homeBadgeUrl: item.homeBadgeUrl,
          awayBadgeUrl: item.awayBadgeUrl,
          sportsScore: item.sportsScore,
          sportsStatus: item.sportsStatus,
          isPriority: item.isPriority,
        ),
      ];
    }
    if (item.mediaType != 'sports' &&
        item.backdropUrl.trim().isEmpty &&
        item.posterUrl.trim().isEmpty) {
      return const [];
    }
    return [item];
  }

  List<_CinemetaItem> _rotateHeroSlides(
    List<_CinemetaItem> slides, {
    int salt = 0,
  }) {
    if (slides.length <= 1) return List<_CinemetaItem>.from(slides);
    final copy = List<_CinemetaItem>.from(slides);
    copy.shuffle(Random(_heroSessionSeed + salt * 7919));
    return copy;
  }

  String _normalizedHeroTitleKey(String title) =>
      title.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');

  bool _isRecentReleaseYear(String rawYear) {
    final match = RegExp(r'(19|20)\d{2}').firstMatch(rawYear);
    if (match == null) return false;
    final yr = int.tryParse(match.group(0)!) ?? 0;
    return yr >= DateTime.now().year - 1;
  }

  Future<void> _loadCachedHeroSlides() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final rawObj = prefs.get(_heroCachePrefsKey);
      if (rawObj == null) return;
      if (rawObj is! String) {
        await prefs.remove(_heroCachePrefsKey);
        return;
      }
      if (rawObj.trim().isEmpty) return;
      final decoded = jsonDecode(rawObj);
      if (decoded is! List) {
        await prefs.remove(_heroCachePrefsKey);
        return;
      }
      final priority = <_CinemetaItem>[];
      final regular = <_CinemetaItem>[];
      for (final entry in decoded) {
        if (entry is Map) {
          try {
            final parsed =
                _CinemetaItem.fromJson(Map<String, dynamic>.from(entry));
            for (final item in _sanitizeHeroSlide(parsed)) {
              if (item.isPriority) {
                priority.add(item);
              } else {
                regular.add(item);
              }
            }
          } catch (_) {}
        }
      }
      final rotated = [
        ...priority.take(2),
        ..._rotateHeroSlides(regular, salt: 11),
      ].take(_maxHeroSlides).toList();
      final filtered = _filterForProfile(rotated);
      if (mounted && !_homeDisposed && filtered.isNotEmpty && heroItems.isEmpty) {
        setState(() {
          _dynamicHeroSlides = filtered;
          heroItems = filtered;
          if (heroIndex >= heroItems.length) heroIndex = 0;
        });
        _precacheAdjacentHeroSlides();
        _scheduleActiveHeroTrailer();
      }
    } catch (e) {
      debugPrint('[HomeHero] cache read warning: $e');
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.remove(_heroCachePrefsKey);
      } catch (_) {}
    }
  }

  Future<void> _saveCachedHeroSlides(List<_CinemetaItem> slides) async {
    if (slides.isEmpty) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final encoded = jsonEncode(
        slides.take(_maxHeroSlides).map((e) => e.toJson()).toList(),
      );
      await prefs.setString(_heroCachePrefsKey, encoded);
    } catch (_) {}
  }

  Future<void> _initProfileAndCatalogs() async {
    unawaited(_loadCachedHeroSlides());
    final profile = await FloxProfileStorage.getActiveProfile();
    if (mounted) {
      setState(() => _activeProfile = profile);
    }
    if (profile != null) {
      unawaited(_hydrateCachedIptvForProfile(profile.id));
    }
    // Kick off hero slides in parallel with Cinemeta catalogs so a slow
    // Cinemeta response never delays the Hero banner.
    unawaited(_loadDynamicHeroSlides());
    await loadCinemetaCatalogs();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || isMenuOpen || selectedMenuIndex != 1) return;
      if (_navHomePillNode.canRequestFocus &&
          _navHomePillNode.context != null) {
        _navHomePillNode.requestFocus();
      } else if (heroItems.isNotEmpty &&
          _heroPlayNode.canRequestFocus &&
          _heroPlayNode.context != null) {
        _heroPlayNode.requestFocus();
        _heroZoneFocused = true;
        _scheduleActiveHeroTrailer();
      }
    });
  }

  Future<void> _hydrateCachedIptvForProfile(String profileId) async {
    try {
      FloxIptvIngestionStore.hydrateFromSources(FloxSettingsStore.iptvSources);
      await FloxIptvIngestionStore.loadCachedIntoStoreIfNeeded(profileId);
    } catch (_) {}
  }

  bool _containsRestrictedKeyword(String text) {
    final lower = text.toLowerCase();
    return lower.contains('romance') ||
        lower.contains('adult') ||
        lower.contains('erotic') ||
        lower.contains('xxx') ||
        lower.contains('nsfw');
  }

  String _inferMaturity({
    required Map<String, dynamic> rawMeta,
    required List<String> genres,
    required String tag,
    required String name,
    required String synopsis,
    required bool isSeries,
  }) {
    String? normalizeRating(String raw) {
      final clean = raw.trim().toUpperCase();
      if (clean.isEmpty) return null;

      if (clean.contains('TV-MA') || clean.contains('TVMA')) return 'TV-MA';
      if (clean.contains('TV-14') || clean.contains('TV14')) return 'TV-14';
      if (clean.contains('TV-PG') || clean.contains('TVPG')) return 'TV-PG';
      if (clean.contains('TV-Y7')) return 'TV-Y7';
      if (clean.contains('TV-Y') || clean.contains('TVY')) return 'TV-Y';
      if (clean.contains('TV-G') || clean.contains('TVG')) return 'TV-G';

      if (clean.contains('NC-17') || clean.contains('NC17')) return 'NC-17';
      if (clean.contains('PG-13') || clean.contains('PG13')) return 'PG-13';
      if (clean == 'R' ||
          clean.startsWith('R ') ||
          clean.contains('(R)') ||
          clean == 'RATED R') {
        return 'R';
      }
      if (clean == 'PG' ||
          clean.startsWith('PG ') ||
          clean.contains('(PG)') ||
          clean == 'RATED PG') {
        return 'PG';
      }
      if (clean == 'G' ||
          clean.startsWith('G ') ||
          clean.contains('(G)') ||
          clean == 'RATED G') {
        return 'G';
      }

      if (clean == 'A' || clean.contains('18+') || clean.contains('R18')) {
        return isSeries ? 'TV-MA' : 'R';
      }
      if (clean.contains('U/A 16+') ||
          clean.contains('UA 16+') ||
          clean.contains('16+') ||
          clean.contains('15+') ||
          clean.contains('U/A 13+') ||
          clean.contains('UA 13+') ||
          clean.contains('13+') ||
          clean.contains('12+')) {
        return isSeries ? 'TV-14' : 'PG-13';
      }
      if (clean.contains('U/A 7+') ||
          clean.contains('UA 7+') ||
          clean.contains('U/A') ||
          clean.contains('UA')) {
        return isSeries ? 'TV-PG' : 'PG';
      }
      if (clean == 'U' || clean.contains('ALL AGES')) {
        return isSeries ? 'TV-G' : 'G';
      }
      if (clean.contains('UNRATED') ||
          clean == 'NR' ||
          clean == 'NOT RATED') {
        return 'NR';
      }
      return null;
    }

    for (final key in const [
      'certification',
      'rated',
      'mpaa',
      'contentRating',
      'ageRating',
      'maturityRating',
    ]) {
      final val = rawMeta[key];
      if (val != null) {
        final parsed = normalizeRating(val.toString());
        if (parsed != null) return parsed;
      }
    }

    final links = rawMeta['links'];
    if (links is List) {
      for (final entry in links) {
        if (entry is Map) {
          final category = (entry['category'] ?? '').toString().toLowerCase();
          final linkName = (entry['name'] ?? '').toString();
          if (category.contains('cert') ||
              category.contains('rating') ||
              category.contains('maturity') ||
              category.contains('age')) {
            final parsed = normalizeRating(linkName);
            if (parsed != null) return parsed;
          }
        }
      }
    }

    final combined = '$tag ${genres.join(' ')} $name $synopsis'.toLowerCase();
    if (combined.contains('erotic') ||
        combined.contains('adult') ||
        combined.contains('xxx') ||
        combined.contains('nsfw') ||
        combined.contains('horror') ||
        combined.contains('slasher') ||
        combined.contains('gore')) {
      return isSeries ? 'TV-MA' : 'R';
    }
    if (combined.contains('thriller') ||
        combined.contains('crime') ||
        combined.contains('mystery') ||
        combined.contains('action') ||
        combined.contains('sci-fi') ||
        combined.contains('adventure')) {
      return isSeries ? 'TV-14' : 'PG-13';
    }
    if (combined.contains('animation') || combined.contains('family')) {
      return isSeries ? 'TV-PG' : 'PG';
    }
    return 'NR';
  }

  List<_CinemetaItem> _filterForProfile(List<_CinemetaItem> source) {
    return source.where((item) {
      if (!_canAccessRestricted && item.isRestricted) return false;
      return !ParentalControlService.instance.shouldHideItem(
        isAdult: item.isRestricted,
        title: item.title,
        rating: item.maturity,
        genres: item.genres,
      );
    }).toList();
  }

  static const List<String> _monthShort = [
    'JAN', 'FEB', 'MAR', 'APR', 'MAY', 'JUN',
    'JUL', 'AUG', 'SEP', 'OCT', 'NOV', 'DEC',
  ];

  String _formatDateBadge(String rawIsoDate) {
    final dt = DateTime.tryParse(rawIsoDate.trim());
    if (dt == null) return '';
    return '${_monthShort[(dt.month - 1).clamp(0, 11)]} ${dt.day}';
  }

  Future<void> _loadHomeLiveChannels() async {
    try {
      final dbRes = await FloxIptvDatabase.instance.queryLiveChannels(
        limit: 20,
      );
      final sourceList = dbRes.channels.isNotEmpty
          ? dbRes.channels
          : FloxIptvIngestionStore.entries
              .where((x) => x.mediaKind == 'live')
              .take(20)
              .toList();
      final list = <_HomeLiveChannelItem>[];
      for (final e in sourceList) {
        if (e.name.trim().isEmpty || e.streamUrl.trim().isEmpty) continue;
        list.add(
          _HomeLiveChannelItem(
            id: e.id,
            name: e.name,
            logoUrl: e.backdropUrl,
            streamUrl: e.streamUrl,
            epgTitle: e.currentProgram,
            groupName: e.group,
          ),
        );
      }
      if (mounted) {
        setState(() => _homeLiveChannels = list);
      }
    } catch (_) {}
  }

  String _isoDateOffsetDays(int deltaDays) {
    final dt = DateTime.now().add(Duration(days: deltaDays));
    final y = dt.year.toString().padLeft(4, '0');
    final m = dt.month.toString().padLeft(2, '0');
    final d = dt.day.toString().padLeft(2, '0');
    return '$y-$m-$d';
  }

  List<_CinemetaItem> _composeDiverseHeroDeck({
    required List<_CinemetaItem> priority,
    required List<_CinemetaItem> indianMovies,
    required List<_CinemetaItem> indianSeries,
    required List<_CinemetaItem> indianSoapReality,
    required List<_CinemetaItem> englishMovies,
    required List<_CinemetaItem> englishSeries,
    required List<_CinemetaItem> sports,
  }) {
    final out = <_CinemetaItem>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};

    bool tryAdd(_CinemetaItem item) {
      if (out.length >= _maxHeroSlides) return false;
      final cleanId = item.id.trim().toLowerCase();
      final cleanTitle = _normalizedHeroTitleKey(item.title);
      if (cleanId.isEmpty || cleanTitle.isEmpty) return false;
      if (seenIds.contains(cleanId) || seenTitles.contains(cleanTitle)) {
        return false;
      }
      if (!_canAccessRestricted && item.isRestricted) return false;
      if (ParentalControlService.instance.shouldHideItem(
        isAdult: item.isRestricted,
        title: item.title,
        rating: item.maturity,
        genres: item.genres,
      )) {
        return false;
      }
      seenIds.add(cleanId);
      seenTitles.add(cleanTitle);
      out.add(item);
      return true;
    }

    // 1. Prioritize Continue Watching / Watchlist near the front (up to 2).
    var priorityAdded = 0;
    for (final p in priority) {
      if (priorityAdded >= 2) break;
      if (tryAdd(p)) priorityAdded++;
    }

    // 2. Round-robin blend across diverse rotated buckets so every launch
    // feels fresh and balanced across Indian cinema/TV, English, and Sports.
    final buckets = <List<_CinemetaItem>>[
      _rotateHeroSlides(indianMovies, salt: 1),
      _rotateHeroSlides(sports, salt: 2),
      _rotateHeroSlides(indianSeries, salt: 3),
      _rotateHeroSlides(englishMovies, salt: 4),
      _rotateHeroSlides(indianSoapReality, salt: 5),
      _rotateHeroSlides(englishSeries, salt: 6),
    ];
    final cursors = List<int>.filled(buckets.length, 0);
    var progressed = true;
    while (out.length < _maxHeroSlides && progressed) {
      progressed = false;
      for (var b = 0; b < buckets.length && out.length < _maxHeroSlides; b++) {
        final list = buckets[b];
        while (cursors[b] < list.length) {
          final candidate = list[cursors[b]++];
          if (tryAdd(candidate)) {
            progressed = true;
            break;
          }
        }
      }
    }
    return out;
  }

  Future<void> _loadDynamicHeroSlides() async {
    final priorityBucket = <_CinemetaItem>[];
    final indianMoviesBucket = <_CinemetaItem>[];
    final indianSeriesBucket = <_CinemetaItem>[];
    final indianSoapRealityBucket = <_CinemetaItem>[];
    final englishMoviesBucket = <_CinemetaItem>[];
    final englishSeriesBucket = <_CinemetaItem>[];
    final sportsBucket = <_CinemetaItem>[];

    final hydratedKey = await FloxProfileStorage.hydrateTmdbApiKeyFromPrefs();
    final tmdbKey = hydratedKey.trim().isNotEmpty
        ? hydratedKey.trim()
        : FloxSettingsStore.tmdbApiKey.trim();

    void publishReadySlides() {
      if (!mounted) return;
      final blended = _composeDiverseHeroDeck(
        priority: priorityBucket,
        indianMovies: indianMoviesBucket,
        indianSeries: indianSeriesBucket,
        indianSoapReality: indianSoapRealityBucket,
        englishMovies: englishMoviesBucket,
        englishSeries: englishSeriesBucket,
        sports: sportsBucket,
      );
      if (blended.isEmpty) return;
      final previousHeroId =
          heroItems.isNotEmpty ? heroItems[heroIndex % heroItems.length].id : null;
      setState(() {
        _dynamicHeroSlides = blended;
        _applyFilteredCatalogsToState();
      });
      final newHeroId =
          heroItems.isNotEmpty ? heroItems[heroIndex % heroItems.length].id : null;
      if (previousHeroId != newHeroId && _heroZoneFocused) {
        _stopSharedInlineTrailer();
        _scheduleActiveHeroTrailer();
      }
      _precacheAdjacentHeroSlides();
      unawaited(_saveCachedHeroSlides(blended));
    }

    _CinemetaItem? parseTmdbHeroItem(
      Map raw, {
      required String mediaType,
      required String badgePrefix,
      required String categoryTag,
      String fallbackLang = '',
    }) {
      final rawMap = Map<String, dynamic>.from(raw);
      if (!ParentalControlService.instance.isAdultUnlocked &&
          ParentalControlService.instance.isAdultTmdbItem(rawMap)) {
        return null;
      }
      final rawId = (raw['id'] ?? '').toString().trim();
      if (rawId.isEmpty) return null;
      final title = (raw['title'] ?? raw['name'] ?? '').toString().trim();
      final backdropPath = (raw['backdrop_path'] ?? '').toString().trim();
      final posterPath = (raw['poster_path'] ?? '').toString().trim();
      if (title.isEmpty || (backdropPath.isEmpty && posterPath.isEmpty)) {
        return null;
      }
      final dateStr = (raw['release_date'] ?? raw['first_air_date'] ?? '')
          .toString()
          .trim();
      final fmtDate = _formatDateBadge(dateStr);
      final vote = raw['vote_average'];
      final rating = vote is num && vote > 0 ? vote.toStringAsFixed(1) : '';
      final origLang = (raw['original_language'] ?? fallbackLang)
          .toString()
          .trim()
          .toLowerCase();
      final langLabel = _kHeroLanguageLabels[origLang] ?? '';
      final rawGenreIds = raw['genre_ids'];
      final mappedGenres = <String>[];
      if (rawGenreIds is List) {
        for (final gid in rawGenreIds) {
          final idInt = gid is int ? gid : int.tryParse(gid.toString());
          if (idInt != null && _kHomeTmdbGenreNames.containsKey(idInt)) {
            mappedGenres.add(_kHomeTmdbGenreNames[idInt]!);
          }
        }
      }
      final normBackdrop = FloxPosterArtwork.normalizeImageUrl(
        backdropPath,
        isBackdrop: true,
      );
      final normPoster = FloxPosterArtwork.normalizeImageUrl(
        posterPath,
        preferW500: true,
      );
      final badgeParts = <String>[
        badgePrefix,
        if (langLabel.isNotEmpty) langLabel.toUpperCase(),
        if (fmtDate.isNotEmpty) fmtDate,
      ];
      final metaParts = <String>[
        mediaType == 'series' ? 'Series' : 'Movie',
        if (langLabel.isNotEmpty) langLabel,
        if (dateStr.isNotEmpty) dateStr,
      ];
      final overview = (raw['overview'] ?? '').toString().trim();
      return _CinemetaItem(
        id: 'tmdb:$rawId',
        title: title,
        rating: rating,
        maturity: mediaType == 'series' ? 'TV-14' : 'PG-13',
        year: dateStr.length >= 4 ? dateStr.substring(0, 4) : '',
        meta: metaParts.join(' • '),
        synopsis: overview.isNotEmpty
            ? overview
            : 'Fresh ${langLabel.isNotEmpty ? '$langLabel ' : ''}${mediaType == 'series' ? 'series' : 'release'}.',
        posterUrl: normPoster,
        backdropUrl: normBackdrop.isNotEmpty ? normBackdrop : normPoster,
        mediaType: mediaType,
        heroBadge: badgeParts.join(' • '),
        genres: mappedGenres.take(2).toList(),
        releaseDate: dateStr,
        categoryTag: categoryTag,
        languageLabel: langLabel,
      );
    }

    Future<void> fetchTmdbBucket({
      required String path,
      required Map<String, String> query,
      required String mediaType,
      required String badgePrefix,
      required String categoryTag,
      required List<_CinemetaItem> target,
      int maxItems = 4,
      bool diversifyLanguage = false,
    }) async {
      if (tmdbKey.isEmpty) return;
      try {
        final res = await FloxIptvIngestionService.getTmdb(
          path,
          queryParameters: {
            'language': 'en-US',
            'page': '1',
            'include_adult':
                ParentalControlService.instance.isAdultUnlocked ? 'true' : 'false',
            ...query,
          },
          apiKeyOrToken: tmdbKey,
          timeout: const Duration(seconds: 6),
        );
        if (res.statusCode != 200) {
          debugPrint('[HomeHero] TMDB $path returned HTTP ${res.statusCode}');
          return;
        }
        final dec = jsonDecode(res.body);
        final results = (dec is Map && dec['results'] is List)
            ? (dec['results'] as List)
            : const [];
        final parsed = <_CinemetaItem>[];
        for (final raw in results.take(18)) {
          if (raw is! Map) continue;
          final item = parseTmdbHeroItem(
            raw,
            mediaType: mediaType,
            badgePrefix: badgePrefix,
            categoryTag: categoryTag,
          );
          if (item != null) parsed.add(item);
        }
        if (parsed.isEmpty) return;
        final shuffled = _rotateHeroSlides(parsed, salt: categoryTag.hashCode);
        if (diversifyLanguage) {
          final pickedLangs = <String>{};
          final diverse = <_CinemetaItem>[];
          final overflow = <_CinemetaItem>[];
          for (final item in shuffled) {
            if (item.languageLabel.isNotEmpty &&
                pickedLangs.add(item.languageLabel)) {
              diverse.add(item);
            } else {
              overflow.add(item);
            }
          }
          target.addAll([...diverse, ...overflow].take(maxItems));
        } else {
          target.addAll(shuffled.take(maxItems));
        }
        publishReadySlides();
      } on TimeoutException {
        debugPrint('[HomeHero] TMDB $path timed out after 6s');
      } catch (e) {
        debugPrint('[HomeHero] TMDB $path error: $e');
      }
    }

    Future<void> fetchPrimeReserveVodIndianFallback() async {
      try {
        final primaryVod = FloxIptvDatabase.instance.resolvePrimeReserveVodProfile();
        final cached = await FloxIptvDatabase.instance.queryVodItems(
          kind: 'movie',
          sortBy: 'recent',
          sourceName: primaryVod?.name ?? '',
          limit: 30,
        );
        const langMarkers = {
          'hindi': 'Hindi',
          'bollywood': 'Hindi',
          'telugu': 'Telugu',
          'tollywood': 'Telugu',
          'tamil': 'Tamil',
          'kollywood': 'Tamil',
          'malayalam': 'Malayalam',
          'kannada': 'Kannada',
        };
        var added = 0;
        for (final v in cached.items) {
          if (added >= 2) break;
          final tmdbRaw = v.tmdbId.trim();
          if (tmdbRaw.isEmpty) continue;
          final hay = '${v.group} ${v.name}'.toLowerCase();
          String matchedLang = '';
          for (final entry in langMarkers.entries) {
            if (hay.contains(entry.key)) {
              matchedLang = entry.value;
              break;
            }
          }
          if (matchedLang.isEmpty) continue;
          final poster = FloxPosterArtwork.normalizeImageUrl(
            v.posterUrl,
            preferW500: true,
          );
          final backdrop = FloxPosterArtwork.normalizeImageUrl(
            v.backdropUrl,
            isBackdrop: true,
          );
          if (poster.isEmpty && backdrop.isEmpty) continue;
          final id = tmdbRaw.startsWith('tt') || tmdbRaw.startsWith('tmdb:')
              ? tmdbRaw
              : 'tmdb:$tmdbRaw';
          indianMoviesBucket.add(
            _CinemetaItem(
              id: id,
              title: v.name.trim(),
              rating: v.rating.trim(),
              maturity: 'PG-13',
              year: v.releaseDate.length >= 4
                  ? v.releaseDate.substring(0, 4)
                  : '',
              meta: 'Movie • $matchedLang${v.releaseDate.isNotEmpty ? ' • ${v.releaseDate}' : ''}',
              synopsis: v.plot.trim().isNotEmpty
                  ? v.plot.trim()
                  : 'Featured $matchedLang movie from your catalog.',
              posterUrl: poster,
              backdropUrl: backdrop.isNotEmpty ? backdrop : poster,
              mediaType: 'movie',
              heroBadge: 'INDIAN MOVIE • ${matchedLang.toUpperCase()}',
              categoryTag: 'indian_movie',
              languageLabel: matchedLang,
            ),
          );
          added++;
        }
        if (added > 0) publishReadySlides();
      } catch (e) {
        debugPrint('[HomeHero] cached VOD hero warning: $e');
      }
    }

    Future<void> fetchPriorityContinueAndWatchlist() async {
      try {
        final cwItems = await FloxIptvDatabase.instance
            .getContinueWatchingItems(limit: 6)
            .timeout(const Duration(seconds: 3));
        for (final cw in cwItems) {
          if (cw.watched || cw.kind == 'live' || cw.title.trim().isEmpty) {
            continue;
          }
          final cleanId = cw.parentId.trim().isNotEmpty
              ? cw.parentId.trim()
              : cw.itemId.trim();
          final isCanonical =
              cleanId.startsWith('tt') || cleanId.startsWith('tmdb:');
          final poster = FloxPosterArtwork.normalizeImageUrl(
            cw.poster,
            preferW500: true,
          );
          if (!isCanonical || poster.isEmpty) continue;
          final pct = cw.durationMs > 0
              ? ((cw.positionMs / cw.durationMs) * 100).round().clamp(1, 99)
              : 0;
          priorityBucket.add(
            _CinemetaItem(
              id: cleanId,
              title: cw.title.trim(),
              rating: '',
              maturity: cw.kind == 'series' ? 'TV-14' : 'PG-13',
              year: '',
              meta: cw.subtitle.trim().isNotEmpty
                  ? cw.subtitle.trim()
                  : (pct > 0 ? 'Resume • $pct% watched' : 'Continue Watching'),
              synopsis: 'Pick up right where you left off.',
              posterUrl: poster,
              backdropUrl: poster,
              mediaType: cw.kind == 'series' ? 'series' : 'movie',
              heroBadge: pct > 0
                  ? 'CONTINUE WATCHING • $pct%'
                  : 'CONTINUE WATCHING',
              categoryTag: 'priority',
              isPriority: true,
            ),
          );
          if (priorityBucket.length >= 1) break;
        }
      } catch (_) {}

      try {
        if (!FloxWatchlistRepository.instance.isLoaded) {
          await FloxWatchlistRepository.instance
              .load()
              .timeout(const Duration(seconds: 3));
        }
        final wl = FloxWatchlistRepository.instance.items;
        if (wl.isNotEmpty) {
          final first = wl.first;
          var backdrop = '';
          var synopsis = 'Saved in your Watchlist.';
          final rawNumeric = FloxTrailerService.extractNumericId(first.tmdbId);
          if (tmdbKey.isNotEmpty && rawNumeric != null) {
            try {
              final detailRes = await FloxIptvIngestionService.getTmdb(
                '/3/${first.isSeries ? 'tv' : 'movie'}/$rawNumeric',
                queryParameters: const {'language': 'en-US'},
                apiKeyOrToken: tmdbKey,
                timeout: const Duration(seconds: 3),
              );
              if (detailRes.statusCode == 200) {
                final dec = jsonDecode(detailRes.body);
                if (dec is Map) {
                  final bp = (dec['backdrop_path'] ?? '').toString().trim();
                  if (bp.isNotEmpty) {
                    backdrop = FloxPosterArtwork.normalizeImageUrl(
                      bp,
                      isBackdrop: true,
                    );
                  }
                  final ov = (dec['overview'] ?? '').toString().trim();
                  if (ov.isNotEmpty) synopsis = ov;
                }
              }
            } catch (_) {}
          }
          final poster = first.resolvedPosterUrl;
          if (poster.isNotEmpty || backdrop.isNotEmpty) {
            priorityBucket.add(
              _CinemetaItem(
                id: first.tmdbId.startsWith('tt') ||
                        first.tmdbId.startsWith('tmdb:')
                    ? first.tmdbId
                    : 'tmdb:${first.tmdbId}',
                title: first.title,
                rating: first.voteAverage,
                maturity: first.certification.isNotEmpty
                    ? first.certification
                    : (first.isSeries ? 'TV-14' : 'PG-13'),
                year: first.releaseYear,
                meta: [
                  first.isSeries ? 'Series' : 'Movie',
                  if (first.releaseYear.isNotEmpty) first.releaseYear,
                  if (first.genres.isNotEmpty) first.genres.take(2).join(' • '),
                ].join(' • '),
                synopsis: synopsis,
                posterUrl: poster,
                backdropUrl: backdrop.isNotEmpty ? backdrop : poster,
                mediaType: first.isSeries ? 'series' : 'movie',
                heroBadge: 'FROM WATCHLIST',
                genres: first.genres.take(2).toList(),
                categoryTag: 'priority',
                isPriority: true,
              ),
            );
          }
        }
      } catch (_) {}

      if (priorityBucket.isNotEmpty) publishReadySlides();
    }

    Future<void> fetchSportsHero() async {
      try {
        var fixtures = await FloxSportsService.instance
            .queryCachedFixtures(dateBucket: 'live', sport: 'All Sports')
            .timeout(const Duration(seconds: 4));
        if (fixtures.isEmpty) {
          fixtures = await FloxSportsService.instance
              .queryCachedFixtures(dateBucket: 'today', sport: 'All Sports')
              .timeout(const Duration(seconds: 4));
        }
        final activeFixtures =
            fixtures.where((f) => !f.isFinal).toList(growable: false);
        final liveOnly =
            activeFixtures.where((f) => f.isLive).toList(growable: false);
        final pool = liveOnly.isNotEmpty ? liveOnly : activeFixtures;
        final shuffled = List<SportsFixture>.from(pool)
          ..shuffle(Random(_heroSessionSeed + 991));

        for (final f in shuffled.take(3)) {
          final kickoffDt = f.kickoffMs > 0
              ? DateTime.fromMillisecondsSinceEpoch(f.kickoffMs, isUtc: true)
                  .toLocal()
              : DateTime.now();
          final badge = f.isLive
              ? 'SPORTSHUB • LIVE NOW'
              : 'SPORTSHUB • ${_formatDateBadge(kickoffDt.toIso8601String())}';
          final scoreText =
              (f.homeScore.isNotEmpty || f.awayScore.isNotEmpty)
                  ? '${f.homeScore} - ${f.awayScore}'
                  : '';
          final statusLine = f.periodClock.isNotEmpty
              ? f.periodClock
              : (f.isLive ? 'LIVE IN PROGRESS' : f.sport.toUpperCase());
          sportsBucket.add(
            _CinemetaItem(
              id: 'sports_${f.id}',
              title: '${f.homeTeam} vs ${f.awayTeam}',
              rating: f.isLive ? 'LIVE' : '',
              maturity: f.sport.toUpperCase(),
              year: f.league,
              meta:
                  '${f.league}${f.periodClock.isNotEmpty ? ' • ${f.periodClock}' : ''}',
              synopsis: f.broadcastHint.isNotEmpty
                  ? 'Broadcast: ${f.broadcastHint}${scoreText.isNotEmpty ? ' • Score: $scoreText' : ''}'
                  : '${f.league}${scoreText.isNotEmpty ? ' • Score: $scoreText' : ' • Open SportsHub for live streams and stats.'}',
              // No hardcoded movie backdrop — dedicated SportsHub backdrop renders.
              backdropUrl: '',
              posterUrl: '',
              mediaType: 'sports',
              heroBadge: badge,
              categoryTag: 'sports',
              homeBadgeUrl: f.homeBadge.trim(),
              awayBadgeUrl: f.awayBadge.trim(),
              sportsScore: scoreText,
              sportsStatus: statusLine,
            ),
          );
        }
        if (sportsBucket.isNotEmpty) publishReadySlides();
      } catch (e) {
        debugPrint('[HomeHero] Sports hero warning: $e');
      }
    }

    await Future.wait([
      fetchPriorityContinueAndWatchlist(),
      fetchSportsHero(),
      fetchPrimeReserveVodIndianFallback(),
      fetchTmdbBucket(
        path: '/3/discover/movie',
        query: {
          'with_original_language': 'hi|te|ta|ml|kn',
          'primary_release_date.gte': _isoDateOffsetDays(-210),
          'primary_release_date.lte': _isoDateOffsetDays(14),
          'sort_by': 'popularity.desc',
          'vote_count.gte': '3',
        },
        mediaType: 'movie',
        badgePrefix: 'INDIAN MOVIE',
        categoryTag: 'indian_movie',
        target: indianMoviesBucket,
        maxItems: 5,
        diversifyLanguage: true,
      ),
      fetchTmdbBucket(
        path: '/3/discover/tv',
        query: {
          'with_origin_country': 'IN',
          'with_original_language': 'hi|te|ta|ml|kn',
          'air_date.gte': _isoDateOffsetDays(-180),
          'sort_by': 'popularity.desc',
        },
        mediaType: 'series',
        badgePrefix: 'INDIAN SERIES',
        categoryTag: 'indian_series',
        target: indianSeriesBucket,
        maxItems: 4,
        diversifyLanguage: true,
      ),
      fetchTmdbBucket(
        path: '/3/discover/tv',
        query: {
          'with_origin_country': 'IN',
          'with_genres': '10766|10764|10767',
          'sort_by': 'popularity.desc',
        },
        mediaType: 'series',
        badgePrefix: 'SOAP & REALITY',
        categoryTag: 'indian_soap_reality',
        target: indianSoapRealityBucket,
        maxItems: 4,
      ),
      fetchTmdbBucket(
        path: '/3/discover/movie',
        query: {
          'with_original_language': 'en',
          'primary_release_date.gte': _isoDateOffsetDays(-210),
          'primary_release_date.lte': _isoDateOffsetDays(14),
          'sort_by': 'popularity.desc',
          'vote_count.gte': '25',
        },
        mediaType: 'movie',
        badgePrefix: 'NEW MOVIE',
        categoryTag: 'english_movie',
        target: englishMoviesBucket,
        maxItems: 4,
      ),
      fetchTmdbBucket(
        path: '/3/discover/tv',
        query: {
          'with_original_language': 'en',
          'air_date.gte': _isoDateOffsetDays(-120),
          'sort_by': 'popularity.desc',
          'vote_count.gte': '15',
        },
        mediaType: 'series',
        badgePrefix: 'NEW SERIES',
        categoryTag: 'english_series',
        target: englishSeriesBucket,
        maxItems: 4,
      ),
    ]);

    if (tmdbKey.isEmpty) {
      debugPrint('[HomeHero] TMDB key empty; using cached VOD/Cinemeta/Sports hero');
    }
  }

  void _onIptvDbRevisionChanged() {
    if (!mounted) return;
    unawaited(_loadSuggestedForYou());
  }

  static String _normalizeSuggestionKey(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(RegExp(r'\(\s*(?:19|20)\d{2}\s*\)'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
  }

  List<_CinemetaItem> _allLoadedHomeCatalogItems() {
    return <_CinemetaItem>[
      ..._rawPopularMovies,
      ..._rawPopularSeries,
      ..._rawNewMovies,
      ..._rawNewSeries,
      ..._rawPopularSoap,
      ..._rawPopularShows,
      ..._rawFreshGlobalMovies,
      ..._rawFreshGlobalSeries,
      ..._rawComingSoonMovies,
      ..._rawComingSoonSeries,
    ];
  }

  Future<void> _loadSuggestedForYou() async {
    try {
      final hist = await FloxIptvDatabase.instance
          .getContinueWatchingItems(limit: 40)
          .timeout(const Duration(seconds: 3), onTimeout: () => const []);
      if (!mounted) return;
      final validHist = hist
          .where((h) => h.kind != 'live' && h.title.trim().isNotEmpty)
          .toList(growable: false);
      _recentWatchHistory = validHist;
      _hasWatchHistoryForSuggestions = validHist.isNotEmpty;
      final next = _computeSuggestedForYou(validHist);
      setState(() {
        _allSuggestedForYou = next;
        _suggestedForYou = next.take(18).toList(growable: false);
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _hasWatchHistoryForSuggestions = false;
        _allSuggestedForYou = const [];
        _suggestedForYou = const [];
      });
    }
  }

  List<_CinemetaItem> _computeSuggestedForYou(
    List<FloxWatchHistoryItem> history,
  ) {
    if (history.isEmpty) return const [];
    final catalog = _allLoadedHomeCatalogItems();
    if (catalog.isEmpty) return const [];

    final finishedIds = <String>{};
    final finishedTitles = <String>{};
    final genreWeights = <String, double>{};
    final langWeights = <String, double>{};
    final categoryWeights = <String, double>{};
    final mediaTypeWeights = <String, double>{};

    const knownLangs = <String>[
      'malayalam',
      'tamil',
      'telugu',
      'kannada',
      'hindi',
      'english',
      'punjabi',
      'bengali',
      'marathi',
      'korean',
      'japanese',
      'spanish',
      'french',
      'urdu',
      'gujarati',
      'sinhala',
    ];

    final catalogById = <String, _CinemetaItem>{};
    final catalogByTitle = <String, _CinemetaItem>{};
    for (final c in catalog) {
      final cid = c.id.trim().toLowerCase();
      if (cid.isNotEmpty) catalogById.putIfAbsent(cid, () => c);
      final ct = _normalizeSuggestionKey(c.title);
      if (ct.isNotEmpty) catalogByTitle.putIfAbsent(ct, () => c);
    }

    for (int i = 0; i < history.length; i++) {
      final h = history[i];
      // Recency weight decays smoothly from 3.0 (most recent) down to 1.0.
      final recencyWeight =
          history.length <= 1 ? 3.0 : (3.0 - (2.0 * (i / (history.length - 1))));

      final isFinished = h.watched || h.progress >= 0.9;
      final cleanId = (h.parentId.trim().isNotEmpty ? h.parentId : h.itemId)
          .trim()
          .toLowerCase();
      final cleanTitle = _normalizeSuggestionKey(h.title);
      if (isFinished) {
        if (cleanId.isNotEmpty) finishedIds.add(cleanId);
        if (cleanTitle.isNotEmpty) finishedTitles.add(cleanTitle);
      }

      final mt = h.kind.toLowerCase().contains('series') ? 'series' : 'movie';
      mediaTypeWeights[mt] = (mediaTypeWeights[mt] ?? 0) + recencyWeight;

      final matched = catalogById[cleanId] ?? catalogByTitle[cleanTitle];
      if (matched != null) {
        for (final g in matched.genres) {
          final gk = g.trim().toLowerCase();
          if (gk.length >= 3) {
            genreWeights[gk] = (genreWeights[gk] ?? 0) + recencyWeight;
          }
        }
        final ml = matched.languageLabel.trim().toLowerCase();
        if (ml.isNotEmpty) {
          langWeights[ml] = (langWeights[ml] ?? 0) + recencyWeight;
        }
        final mc = matched.categoryTag.trim().toLowerCase();
        if (mc.isNotEmpty) {
          categoryWeights[mc] = (categoryWeights[mc] ?? 0) + recencyWeight;
        }
      }

      final subLower = '${h.subtitle} ${h.title}'.toLowerCase();
      for (final lang in knownLangs) {
        if (subLower.contains(lang)) {
          langWeights[lang] = (langWeights[lang] ?? 0) + recencyWeight;
        }
      }
      for (final tok in h.subtitle.toLowerCase().split(RegExp(r'[,|•/]+'))) {
        final t = tok.trim();
        if (t.length >= 3 && t != 'vod' && t != 'srs' && t != 'all') {
          categoryWeights[t] = (categoryWeights[t] ?? 0) + recencyWeight * 0.7;
        }
      }
    }

    final seenIds = <String>{};
    final seenTitles = <String>{};
    final scored = <({_CinemetaItem item, double score})>[];

    for (final c in _filterForProfile(catalog)) {
      if (c.isRestricted) continue;
      if (!ParentalControlService.instance.isAdultUnlocked &&
          ParentalControlService.instance.isAdultIptvText(
            '${c.title} ${c.categoryTag} ${c.meta}',
          )) {
        continue;
      }
      final cid = c.id.trim().toLowerCase();
      final ct = _normalizeSuggestionKey(c.title);
      if (cid.isEmpty || ct.isEmpty) continue;
      if (finishedIds.contains(cid) || finishedTitles.contains(ct)) continue;
      if (!seenIds.add(cid) || !seenTitles.add(ct)) continue;

      double score = 0.0;
      final langKey = c.languageLabel.trim().toLowerCase();
      if (langKey.isNotEmpty && langWeights.containsKey(langKey)) {
        score += (langWeights[langKey] ?? 0) * 4.0;
      }
      for (final g in c.genres) {
        final gk = g.trim().toLowerCase();
        if (genreWeights.containsKey(gk)) {
          score += (genreWeights[gk] ?? 0) * 3.0;
        }
      }
      final catKey = c.categoryTag.trim().toLowerCase();
      if (catKey.isNotEmpty && categoryWeights.containsKey(catKey)) {
        score += (categoryWeights[catKey] ?? 0) * 2.0;
      }
      final metaLower = c.meta.toLowerCase();
      for (final entry in categoryWeights.entries) {
        if (metaLower.contains(entry.key)) {
          score += entry.value * 1.2;
        }
      }
      final mt = c.mediaType.toLowerCase() == 'series' ? 'series' : 'movie';
      if (mediaTypeWeights.containsKey(mt)) {
        score += (mediaTypeWeights[mt] ?? 0) * 0.6;
      }
      final ratingVal = double.tryParse(c.rating.trim()) ?? 0.0;
      score += ratingVal * 0.25;

      scored.add((item: c, score: score));
    }

    scored.sort((a, b) {
      final sCmp = b.score.compareTo(a.score);
      if (sCmp != 0) return sCmp;
      final ra = double.tryParse(a.item.rating.trim()) ?? 0.0;
      final rb = double.tryParse(b.item.rating.trim()) ?? 0.0;
      return rb.compareTo(ra);
    });

    return scored.take(40).map((e) => e.item).toList(growable: false);
  }

  List<_CinemetaItem> _filteredSuggestionsForHomeCategory({bool full = false}) {
    final base = full ? _allSuggestedForYou : _suggestedForYou;
    if (_homeCategory == FloxMediaCategory.all) return base;
    return base.where((item) {
      final isTv = item.mediaType.toLowerCase() == 'series';
      return switch (_homeCategory) {
        FloxMediaCategory.movies => !isTv,
        FloxMediaCategory.series => isTv,
        FloxMediaCategory.soap =>
          item.genres.any((g) => g.toLowerCase().contains('soap')),
        FloxMediaCategory.shows => isTv,
        FloxMediaCategory.all => true,
      };
    }).toList(growable: false);
  }

  void _openSuggestedForYouViewAll() {
    _stopSharedInlineTrailer();
    final items = _filteredSuggestionsForHomeCategory(full: true);
    if (items.isEmpty) return;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => _SuggestedForYouAllScreen(
          items: items,
          onOpenDetails: openDetails,
        ),
      ),
    );
  }

  List<String> _visibleHomeRowIds() {
    final baseOrder = FloxHomeLayoutStore.instance.homeRowOrder;
    const requiredIds = [
      'suggested_for_you',
      'fresh_global_movies',
      'fresh_global_series',
      'coming_soon_movies',
      'coming_soon_series',
    ];
    final order = <String>[
      ...baseOrder,
      for (final rId in requiredIds)
        if (!baseOrder.contains(rId)) rId,
    ];
    return order.where((id) {
      if (!FloxHomeLayoutStore.instance.isRowVisible(id)) return false;
      if (_homeCategory != FloxMediaCategory.all) {
        final allowed = switch (_homeCategory) {
          FloxMediaCategory.movies =>
            id == 'suggested_for_you' ||
                id == 'popular_movies' ||
                id == 'new_movies' ||
                id == 'fresh_global_movies' ||
                id == 'coming_soon_movies',
          FloxMediaCategory.series =>
            id == 'suggested_for_you' ||
                id == 'popular_series' ||
                id == 'new_series' ||
                id == 'fresh_global_series' ||
                id == 'coming_soon_series',
          FloxMediaCategory.soap =>
            id == 'suggested_for_you' || id == 'popular_soap',
          FloxMediaCategory.shows =>
            id == 'suggested_for_you' || id == 'popular_shows',
          FloxMediaCategory.all => true,
        };
        if (!allowed) return false;
      }
      return switch (id) {
        'suggested_for_you' => _hasWatchHistoryForSuggestions &&
            _filteredSuggestionsForHomeCategory().isNotEmpty,
        'popular_movies' => popularMovies.isNotEmpty,
        'popular_series' => popularSeries.isNotEmpty,
        'popular_soap' => popularSoap.isNotEmpty,
        'popular_shows' => popularShows.isNotEmpty,
        'live_tv' => _homeLiveChannels.isNotEmpty,
        'genres' => true,
        'new_movies' => newMovies.isNotEmpty,
        'new_series' => newSeries.isNotEmpty,
        'fresh_global_movies' => freshGlobalMovies.isNotEmpty,
        'fresh_global_series' => freshGlobalSeries.isNotEmpty,
        'coming_soon_movies' => comingSoonMovies.isNotEmpty,
        'coming_soon_series' => comingSoonSeries.isNotEmpty,
        _ => false,
      };
    }).toList();
  }

  FocusNode _getRowCardNode(String rowId, int itemIndex, {required bool isVeryFirstRow}) {
    if (isVeryFirstRow && itemIndex == 0) {
      return _firstCatalogCardNode;
    }
    final rowMap = _rowCardNodes.putIfAbsent(rowId, () => {});
    return rowMap.putIfAbsent(
      itemIndex,
      () => FocusNode(debugLabel: 'home_${rowId}_c$itemIndex'),
    );
  }

  int _itemCountForRow(String rowId) => switch (rowId) {
        'suggested_for_you' => _filteredSuggestionsForHomeCategory().length,
        'popular_movies' => popularMovies.length,
        'popular_series' => popularSeries.length,
        'popular_soap' => popularSoap.length,
        'popular_shows' => popularShows.length,
        'live_tv' => _homeLiveChannels.length,
        'new_movies' => newMovies.length,
        'new_series' => newSeries.length,
        'fresh_global_movies' => freshGlobalMovies.length,
        'fresh_global_series' => freshGlobalSeries.length,
        'coming_soon_movies' => comingSoonMovies.length,
        'coming_soon_series' => comingSoonSeries.length,
        _ => 1,
      };

  GlobalKey _rowKeyFor(String rowId) =>
      _rowContainerKeys.putIfAbsent(rowId, () => GlobalKey(debugLabel: 'row_$rowId'));

  bool _isNodeAttached(FocusNode node) {
    if (_homeDisposed || !mounted) return false;
    try {
      final ctx = node.context;
      return ctx != null && ctx.mounted && node.canRequestFocus;
    } catch (_) {
      return false;
    }
  }

  FocusNode? _pickBestAttachedNodeForRow(
    String rowId, {
    required bool isFirst,
    required int preferredCol,
    required int itemCount,
  }) {
    final targetCol = preferredCol.clamp(0, itemCount - 1);
    final exact = _getRowCardNode(rowId, targetCol, isVeryFirstRow: isFirst);
    if (_isNodeAttached(exact)) return exact;

    // Pick the nearest mounted column in this row's horizontal ListView
    final rowMap = _rowCardNodes[rowId];
    if (rowMap != null && rowMap.isNotEmpty) {
      FocusNode? best;
      int bestDist = 1 << 30;
      for (final entry in rowMap.entries) {
        if (!_isNodeAttached(entry.value)) continue;
        final dist = (entry.key - targetCol).abs();
        if (dist < bestDist) {
          bestDist = dist;
          best = entry.value;
        }
      }
      if (best != null) return best;
    }

    final fallbackZero = _getRowCardNode(rowId, 0, isVeryFirstRow: isFirst);
    return fallbackZero.canRequestFocus ? fallbackZero : null;
  }

  bool _focusHomeRowById(String rowId, {int? preferredCol}) {
    if (!mounted || isMenuOpen) return false;
    final visible = _visibleHomeRowIds();
    final visualRowIdx = visible.indexOf(rowId);
    if (visualRowIdx < 0) return false;
    final isFirst = visualRowIdx == 0;

    // Ensure the target row is scrolled into view before requesting focus
    final rowCtx = _rowContainerKeys[rowId]?.currentContext;
    if (rowCtx != null) {
      Scrollable.ensureVisible(
        rowCtx,
        alignment: 0.32,
        duration: const Duration(milliseconds: 120),
        curve: Curves.easeOut,
      );
    }

    void requestNodeSafely(FocusNode node, int col) {
      _activeHomeRowIndex = visualRowIdx;
      _activeHomeItemIndex = col;
      _lastColByRow[rowId] = col;
      if (!_safeRequestFocus(node)) {
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (_homeDisposed || !mounted || isMenuOpen || selectedMenuIndex != 1) {
            return;
          }
          _safeRequestFocus(node);
        });
      }
    }

    if (rowId == 'genres') {
      final node = isFirst ? _firstCatalogCardNode : _genresFirstNode;
      if (node.canRequestFocus) {
        _heroZoneFocused = false;
        _stopSharedInlineTrailer();
        requestNodeSafely(node, 0);
        return true;
      }
      return false;
    }

    final count = _itemCountForRow(rowId);
    if (count <= 0) return false;
    final desiredCol =
        (_lastColByRow[rowId] ?? preferredCol ?? 0).clamp(0, count - 1);
    final node = _pickBestAttachedNodeForRow(
      rowId,
      isFirst: isFirst,
      preferredCol: desiredCol,
      itemCount: count,
    );
    if (node != null) {
      requestNodeSafely(node, desiredCol);
      return true;
    }
    return false;
  }

  void _applyFilteredCatalogsToState() {
    popularMovies = _filterForProfile(_rawPopularMovies);
    newMovies = _filterForProfile(_rawNewMovies);
    popularSeries = _filterForProfile(_rawPopularSeries);
    newSeries = _filterForProfile(_rawNewSeries);
    popularSoap = _filterForProfile(_rawPopularSoap);
    popularShows = _filterForProfile(_rawPopularShows);
    freshGlobalMovies = _filterForProfile(_rawFreshGlobalMovies);
    freshGlobalSeries = _filterForProfile(_rawFreshGlobalSeries);
    comingSoonMovies = _filterForProfile(_rawComingSoonMovies);
    comingSoonSeries = _filterForProfile(_rawComingSoonSeries);
    if (_hasWatchHistoryForSuggestions && _recentWatchHistory.isNotEmpty) {
      final ranked = _computeSuggestedForYou(_recentWatchHistory);
      _allSuggestedForYou = ranked;
      _suggestedForYou = ranked.take(18).toList(growable: false);
    }

    final combinedHeroes = <_CinemetaItem>[];
    final seenIds = <String>{};
    final seenTitles = <String>{};

    void appendHero(_CinemetaItem candidate) {
      if (combinedHeroes.length >= _maxHeroSlides) return;
      final sanitized = _sanitizeHeroSlide(candidate);
      if (sanitized.isEmpty) return;
      final item = sanitized.first;
      final cleanId = item.id.trim().toLowerCase();
      final cleanTitle = _normalizedHeroTitleKey(item.title);
      if (cleanId.isEmpty || cleanTitle.isEmpty) return;
      if (seenIds.contains(cleanId) || seenTitles.contains(cleanTitle)) return;
      seenIds.add(cleanId);
      seenTitles.add(cleanTitle);
      combinedHeroes.add(item);
    }

    for (final s in _filterForProfile(_dynamicHeroSlides)) {
      appendHero(s);
    }

    // Only top up with recent Cinemeta / TMDB Soap & Show items when dynamic
    // hero slides are still sparse so old filler titles never crowd the deck.
    if (combinedHeroes.length < 8) {
      final supplemental = <_CinemetaItem>[
        ..._rotateHeroSlides(
          freshGlobalMovies.take(4).toList(),
          salt: 31,
        ).map(
          (m) => _CinemetaItem(
            id: m.id,
            title: m.title,
            rating: m.rating,
            maturity: m.maturity,
            year: m.year,
            meta: m.meta,
            synopsis: m.synopsis,
            posterUrl: m.posterUrl,
            backdropUrl: m.backdropUrl,
            mediaType: m.mediaType,
            trailerYoutubeId: m.trailerYoutubeId,
            isRestricted: m.isRestricted,
            genres: m.genres,
            heroBadge: m.year.isNotEmpty
                ? 'NEW MOVIE • ${m.year}'
                : 'NEW MOVIE',
          ),
        ),
        ..._rotateHeroSlides(
          popularSoap.take(4).toList(),
          salt: 32,
        ).map(
          (s) => _CinemetaItem(
            id: s.id,
            title: s.title,
            rating: s.rating,
            maturity: s.maturity,
            year: s.year,
            meta: s.meta,
            synopsis: s.synopsis,
            posterUrl: s.posterUrl,
            backdropUrl: s.backdropUrl,
            mediaType: s.mediaType,
            trailerYoutubeId: s.trailerYoutubeId,
            isRestricted: s.isRestricted,
            genres: s.genres,
            heroBadge: 'SOAP • TRENDING',
          ),
        ),
        ..._rotateHeroSlides(
          popularShows.take(4).toList(),
          salt: 33,
        ).map(
          (s) => _CinemetaItem(
            id: s.id,
            title: s.title,
            rating: s.rating,
            maturity: s.maturity,
            year: s.year,
            meta: s.meta,
            synopsis: s.synopsis,
            posterUrl: s.posterUrl,
            backdropUrl: s.backdropUrl,
            mediaType: s.mediaType,
            trailerYoutubeId: s.trailerYoutubeId,
            isRestricted: s.isRestricted,
            genres: s.genres,
            heroBadge: 'SHOW • TRENDING',
          ),
        ),
        ..._rotateHeroSlides(
          newMovies.where((m) => _isRecentReleaseYear(m.year)).take(6).toList(),
          salt: 34,
        ).map(
          (m) => _CinemetaItem(
            id: m.id,
            title: m.title,
            rating: m.rating,
            maturity: m.maturity,
            year: m.year,
            meta: m.meta,
            synopsis: m.synopsis,
            posterUrl: m.posterUrl,
            backdropUrl: m.backdropUrl,
            mediaType: m.mediaType,
            trailerYoutubeId: m.trailerYoutubeId,
            isRestricted: m.isRestricted,
            genres: m.genres,
            heroBadge: m.year.isNotEmpty
                ? 'MOVIE • NEW RELEASE ${m.year}'
                : 'MOVIE • NEW RELEASE',
          ),
        ),
        ..._rotateHeroSlides(
          newSeries.where((s) => _isRecentReleaseYear(s.year)).take(6).toList(),
          salt: 35,
        ).map(
          (s) => _CinemetaItem(
            id: s.id,
            title: s.title,
            rating: s.rating,
            maturity: s.maturity,
            year: s.year,
            meta: s.meta,
            synopsis: s.synopsis,
            posterUrl: s.posterUrl,
            backdropUrl: s.backdropUrl,
            mediaType: s.mediaType,
            trailerYoutubeId: s.trailerYoutubeId,
            isRestricted: s.isRestricted,
            genres: s.genres,
            heroBadge: s.year.isNotEmpty
                ? 'SERIES • NEW RELEASE ${s.year}'
                : 'SERIES • NEW RELEASE',
          ),
        ),
      ];
      for (final s in supplemental) {
        appendHero(s);
        if (combinedHeroes.length >= _maxHeroSlides) break;
      }
    }

    if (combinedHeroes.isNotEmpty) {
      heroItems = combinedHeroes;
      if (heroIndex >= heroItems.length) heroIndex = 0;
    } else {
      heroItems = [];
      heroIndex = 0;
    }
  }

  Future<void> loadCinemetaCatalogs() async {
    setState(() {
      isLoadingCatalog = true;
      catalogError = null;
    });

    try {
      final results = await Future.wait([
        fetchCinemetaList(
          Uri.https('v3-cinemeta.strem.io', '/catalog/movie/top.json'),
          mediaType: 'movie',
          tag: 'Trending',
        ),
        fetchCinemetaList(
          Uri.https('v3-cinemeta.strem.io', '/catalog/movie/year.json'),
          mediaType: 'movie',
          tag: 'New Release',
        ),
        fetchCinemetaList(
          Uri.https('v3-cinemeta.strem.io', '/catalog/series/top.json'),
          mediaType: 'series',
          tag: 'Series',
        ),
        fetchCinemetaList(
          Uri.https('v3-cinemeta.strem.io', '/catalog/series/year.json'),
          mediaType: 'series',
          tag: 'New Series',
        ),
      ]).timeout(const Duration(seconds: 7));

      if (mounted) {
        setState(() {
          _rawPopularMovies = results[0];
          _rawNewMovies = results[1];
          _rawPopularSeries = results[2];
          _rawNewSeries = results[3];
          _applyFilteredCatalogsToState();
          isLoadingCatalog = false;
        });
        unawaited(_loadTmdbSoapAndShowsRails());
        unawaited(_loadTmdbFreshAndComingSoonRails());
        unawaited(_loadHomeGenreBackdrops());
      }
    } catch (err) {
      debugPrint('[HomeCatalog] Cinemeta load error: $err');
      if (mounted) {
        setState(() {
          isLoadingCatalog = false;
          catalogError = err.toString();
        });
      }
    }
  }

  Future<void> _loadHomeGenreBackdrops() async {
    final tmdbKey = FloxSettingsStore.tmdbApiKey.trim();
    try {
      final map = await FloxIptvIngestionService.fetchUniqueGenreBackdrops(
        genreIdToTmdbMovieGenreId: {
          for (final g in _kHomeBrowseGenres)
            if (g.tmdbMovieGenreId > 0) g.id: g.tmdbMovieGenreId,
        },
        apiKeyOrToken: tmdbKey,
      );
      if (!mounted || map.isEmpty) return;
      setState(() {
        _genreBackdrops = map;
      });
    } catch (_) {}
  }

  Future<void> _loadTmdbFreshAndComingSoonRails() async {
    final tmdbKey = FloxSettingsStore.tmdbApiKey.trim();
    if (tmdbKey.isEmpty) return;
    try {
      final results = await Future.wait([
        FloxIptvIngestionService.fetchTmdbDiscoverReleases(
          isTv: false,
          comingSoon: false,
          apiKeyOrToken: tmdbKey,
        ),
        FloxIptvIngestionService.fetchTmdbDiscoverReleases(
          isTv: true,
          comingSoon: false,
          apiKeyOrToken: tmdbKey,
        ),
        FloxIptvIngestionService.fetchTmdbDiscoverReleases(
          isTv: false,
          comingSoon: true,
          apiKeyOrToken: tmdbKey,
        ),
        FloxIptvIngestionService.fetchTmdbDiscoverReleases(
          isTv: true,
          comingSoon: true,
          apiKeyOrToken: tmdbKey,
        ),
      ]);
      if (!mounted) return;
      List<_CinemetaItem> toItems(
        List<FloxTmdbReleaseEntry> list, {
        required bool comingSoon,
      }) {
        return list.map((e) {
          final genres = [
            for (final gid in e.genreIds)
              if (_kHomeTmdbGenreNames.containsKey(gid))
                _kHomeTmdbGenreNames[gid]!,
          ];
          return _CinemetaItem(
            id: e.tmdbId,
            title: e.title,
            rating: e.rating,
            year: e.year,
            meta: e.releaseDate.isNotEmpty
                ? e.releaseDate
                : (e.mediaType == 'series' ? 'Series' : 'Movie'),
            synopsis: e.overview,
            posterUrl: e.posterUrl,
            backdropUrl: e.backdropUrl,
            mediaType: e.mediaType,
            isRestricted: e.isAdult,
            genres: genres,
            releaseDate: e.releaseDate,
            isComingSoon: comingSoon,
          );
        }).toList();
      }

      setState(() {
        _rawFreshGlobalMovies = toItems(results[0], comingSoon: false);
        _rawFreshGlobalSeries = toItems(results[1], comingSoon: false);
        _rawComingSoonMovies = toItems(results[2], comingSoon: true);
        _rawComingSoonSeries = toItems(results[3], comingSoon: true);
        _applyFilteredCatalogsToState();
      });
    } catch (_) {}
  }

  Future<void> _loadTmdbSoapAndShowsRails() async {
    final tmdbKey = FloxSettingsStore.tmdbApiKey.trim();
    if (tmdbKey.isEmpty) return;

    Future<List<_CinemetaItem>> fetchTmdbTvRail(
      String genresQuery, {
      required String label,
    }) async {
      try {
        final res = await FloxIptvIngestionService.getTmdb(
          '/3/discover/tv',
          queryParameters: {
            'language': 'en-US',
            'page': '1',
            'sort_by': 'popularity.desc',
            'with_genres': genresQuery,
            'include_adult':
                ParentalControlService.instance.isAdultUnlocked ? 'true' : 'false',
          },
          apiKeyOrToken: tmdbKey,
          timeout: const Duration(seconds: 7),
        );
        if (res.statusCode != 200) return const [];
        final dec = jsonDecode(res.body);
        final results =
            (dec is Map && dec['results'] is List) ? (dec['results'] as List) : const [];
        final out = <_CinemetaItem>[];
        for (final raw in results.take(18)) {
          if (raw is! Map) continue;
          final rawMap = Map<String, dynamic>.from(raw);
          if (!ParentalControlService.instance.isAdultUnlocked &&
              ParentalControlService.instance.isAdultTmdbItem(rawMap)) {
            continue;
          }
          final title = (raw['name'] ?? raw['original_name'] ?? '').toString().trim();
          final posterPath = (raw['poster_path'] ?? '').toString().trim();
          final backdropPath = (raw['backdrop_path'] ?? '').toString().trim();
          if (title.isEmpty || (posterPath.isEmpty && backdropPath.isEmpty)) continue;
          final dateStr = (raw['first_air_date'] ?? '').toString().trim();
          final year = dateStr.length >= 4 ? dateStr.substring(0, 4) : '';
          final vote = raw['vote_average'];
          final rating = vote is num && vote > 0 ? vote.toStringAsFixed(1) : '';
          final rawGenreIds = raw['genre_ids'];
          final mappedGenres = <String>[];
          if (rawGenreIds is List) {
            for (final gid in rawGenreIds) {
              final idInt = gid is int ? gid : int.tryParse(gid.toString());
              if (idInt != null && _kHomeTmdbGenreNames.containsKey(idInt)) {
                mappedGenres.add(_kHomeTmdbGenreNames[idInt]!);
              }
            }
          }
          final normPoster = FloxPosterArtwork.normalizeImageUrl(
            posterPath,
            preferW500: true,
          );
          final normBackdrop = FloxPosterArtwork.normalizeImageUrl(
            backdropPath,
            isBackdrop: true,
          );
          final posterUrl = normPoster.isNotEmpty ? normPoster : normBackdrop;
          final backdropUrl = normBackdrop.isNotEmpty ? normBackdrop : posterUrl;
          out.add(
            _CinemetaItem(
              id: 'tmdb:${raw['id']}',
              title: title,
              rating: rating,
              maturity: 'TV-14',
              year: year,
              meta: '$label${year.isNotEmpty ? ' • $year' : ''}',
              synopsis: (raw['overview'] ?? '').toString().trim(),
              posterUrl: posterUrl,
              backdropUrl: backdropUrl,
              mediaType: 'series',
              genres: mappedGenres,
            ),
          );
        }
        return out;
      } catch (_) {
        return const [];
      }
    }

    final results = await Future.wait([
      fetchTmdbTvRail(FloxMediaTaxonomy.soapGenreId, label: 'Soap'),
      fetchTmdbTvRail(FloxMediaTaxonomy.showsGenreQuery, label: 'Show'),
    ]);

    if (!mounted) return;
    setState(() {
      _rawPopularSoap = results[0];
      _rawPopularShows = results[1];
      _applyFilteredCatalogsToState();
    });
  }

  Future<void> _openHomeCategoryDialog() async {
    final chosen = await showFloxFilterBoxDialog<FloxMediaCategory>(
      context: context,
      title: 'Category',
      currentValue: _homeCategory,
      returnFocusNode: _homeCategoryPillNode,
      options: [
        for (final cat in FloxMediaCategory.values)
          FloxFilterBoxOption<FloxMediaCategory>(
            value: cat,
            label: cat.label,
          ),
      ],
    );
    if (!mounted) return;
    if (chosen != null && chosen != _homeCategory) {
      setState(() => _homeCategory = chosen);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || isMenuOpen || selectedMenuIndex != 1) return;
      _focusTopBarNode(_homeCategoryPillNode);
    });
  }

  Future<List<_CinemetaItem>> fetchCinemetaList(
    Uri uri, {
    required String mediaType,
    required String tag,
  }) async {
    final res = await http.get(uri).timeout(const Duration(seconds: 6));
    if (res.statusCode != 200) {
      throw Exception('Cinemeta HTTP ${res.statusCode}');
    }
    final decoded = jsonDecode(res.body) as Map<String, dynamic>;
    final metas = (decoded['metas'] as List?) ?? [];
    final isSeries = mediaType == 'series';

    return metas.take(16).map((raw) {
      final m = raw as Map<String, dynamic>;
      final id = (m['id'] ?? '').toString();
      final title = (m['name'] ?? 'Untitled').toString();
      final rating = (m['imdbRating'] ?? '').toString();
      final genresList =
          (m['genres'] as List?)?.map((e) => e.toString()).toList() ?? [];
      final genres = genresList.take(2).join(' • ');
      final year = (m['releaseInfo'] ?? '').toString();
      final synopsis =
          (m['description'] ?? 'No synopsis available.').toString();
      final maturity = _inferMaturity(
        rawMeta: m,
        genres: genresList,
        tag: tag,
        name: title,
        synopsis: synopsis,
        isSeries: isSeries,
      );
      final metaLine = [
        isSeries ? 'Series' : 'Film',
        maturity,
        if (genres.isNotEmpty) genres,
        if (year.isNotEmpty) year,
      ].join(' • ');

      final restricted = _containsRestrictedKeyword(tag) ||
          _containsRestrictedKeyword(title) ||
          _containsRestrictedKeyword(synopsis) ||
          genresList.any((g) => _containsRestrictedKeyword(g));

      String? trailerId;
      if (m['trailers'] is List && (m['trailers'] as List).isNotEmpty) {
        final first = (m['trailers'] as List).first;
        if (first is Map && first['source'] != null) {
          trailerId = first['source'].toString();
        }
      }

      final poster = (m['poster'] ??
              Uri.https(
                'images.metahub.space',
                '/poster/medium/$id/img',
              ).toString())
          .toString();
      final backdrop = (m['background'] ??
              Uri.https(
                'images.metahub.space',
                '/background/medium/$id/img',
              ).toString())
          .toString();

      return _CinemetaItem(
        id: id,
        title: title,
        rating: rating,
        maturity: maturity,
        year: year,
        meta: metaLine.isEmpty ? '$tag • $maturity' : metaLine,
        synopsis: synopsis,
        posterUrl: poster,
        backdropUrl: backdrop,
        mediaType: mediaType,
        trailerYoutubeId: trailerId,
        isRestricted: restricted,
        genres: genresList.take(2).toList(),
      );
    }).toList();
  }

  Future<String?> _resolveTrailerYoutubeId(_CinemetaItem item) async {
    if (item.trailerYoutubeId != null && item.trailerYoutubeId!.isNotEmpty) {
      return item.trailerYoutubeId;
    }
    if (item.id.startsWith('tt')) {
      try {
        final uri = Uri.https(
          'v3-cinemeta.strem.io',
          '/meta/${item.mediaType}/${item.id}.json',
        );
        final res = await http.get(uri).timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          final meta = decoded['meta'] as Map<String, dynamic>?;
          if (meta != null &&
              meta['trailers'] is List &&
              (meta['trailers'] as List).isNotEmpty) {
            final first = (meta['trailers'] as List).first;
            if (first is Map && first['source'] != null) {
              return first['source'].toString();
            }
          }
        }
      } catch (_) {}
    }
    return FloxTrailerService.instance.resolveTrailerKey(
      mediaId: item.id,
      isTv: item.mediaType == 'series',
      knownYoutubeId: item.trailerYoutubeId,
    );
  }

  void openDetails(_CinemetaItem item) {
    _stopSharedInlineTrailer();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => FloxDetailsScreen(
          mediaId: item.id,
          mediaType: item.mediaType,
          initialTitle: item.title,
          initialMeta: item.meta,
          initialSynopsis: item.synopsis,
          initialBackdropUrl: item.backdropUrl,
          initialRating: item.rating,
        ),
      ),
    );
  }

  void openStreamsSelector(_CinemetaItem item) {
    _stopSharedInlineTrailer();
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => FloxDetailsScreen(
          mediaId: item.id,
          mediaType: item.mediaType,
          initialTitle: item.title,
          initialMeta: item.meta,
          initialSynopsis: item.synopsis,
          initialBackdropUrl: item.backdropUrl,
          initialRating: item.rating,
          openStreamsOnLoad: true,
        ),
      ),
    );
  }

  Future<void> launchHeroTrailer(_CinemetaItem item) async {
    _stopSharedInlineTrailer();
    final ytId = await _resolveTrailerYoutubeId(item);
    if (!mounted) return;
    await FloxTrailerLauncher.play(
      context,
      mediaId: item.id,
      isTv: item.mediaType == 'series',
      title: item.title,
      knownYoutubeId: ytId,
    );
  }

  void _handleRootBackRequest() {
    if (FloxNavShell.instance.isExitingApp ||
        FloxNavShell.instance.isExitDialogOpen) {
      return;
    }
    final now = DateTime.now();
    if (_lastBackHandledAt != null &&
        now.difference(_lastBackHandledAt!) <
            const Duration(milliseconds: 180)) {
      return;
    }
    _lastBackHandledAt = now;

    if (FloxTvBackCoordinator.dispatchTopHandler()) {
      return;
    }

    if (FloxTvBackCoordinator.tryDismissActiveTextInput(context)) {
      return;
    }

    if (selectedMenuIndex != 1) {
      _selectMenuIndex(1);
      return;
    }

    final exitNow = DateTime.now();
    if (_lastHomeBackPressAt == null ||
        exitNow.difference(_lastHomeBackPressAt!) >
            const Duration(seconds: 2)) {
      _lastHomeBackPressAt = exitNow;
      _exitToastTimer?.cancel();
      if (mounted) {
        setState(() => _showExitToast = true);
      }
      _exitToastTimer = Timer(const Duration(seconds: 2), () {
        if (mounted) {
          setState(() => _showExitToast = false);
        }
      });
      return;
    }
    _exitToastTimer?.cancel();
    if (mounted) {
      setState(() => _showExitToast = false);
    }
    unawaited(SystemNavigator.pop());
  }

  void _openSearchScreen() {
    _stopSharedInlineTrailer();
    Navigator.of(context).push(
      MaterialPageRoute<void>(
        builder: (_) => const FloxSearchScreen(),
      ),
    );
  }

  bool _handleRemoteBackKey(KeyEvent event) {
    if (FloxNavShell.instance.isExitDialogOpen) {
      return isTvBackKey(event.logicalKey);
    }
    if (event is! KeyDownEvent) return false;
    if (ModalRoute.of(context)?.isCurrent != true) return false;
    final isBackKey = event.logicalKey == LogicalKeyboardKey.goBack ||
        event.logicalKey == LogicalKeyboardKey.escape ||
        event.logicalKey == LogicalKeyboardKey.browserBack;
    if (!isBackKey) return false;

    _handleRootBackRequest();
    return true;
  }

  Widget _buildLegacyDrawerRow(int index) {
    final entry = menuEntries[index];
    final isSelected = selectedMenuIndex == index;
    final isFocused = !_isProfileRowFocused && _focusedDrawerIndex == index;
    final node = _drawerItemNodes[index];

    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 1),
      child: Focus(
        focusNode: node,
        onFocusChange: (hasFocus) {
          if (hasFocus && mounted) {
            setState(() {
              _isProfileRowFocused = false;
              _focusedDrawerIndex = index;
            });
            final ctx = node.context;
            if (ctx != null) {
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted || node.context == null) return;
                Scrollable.ensureVisible(
                  node.context!,
                  alignment: 0.45,
                  duration: const Duration(milliseconds: 110),
                  curve: Curves.easeOut,
                );
              });
            }
          }
        },
        onKeyEvent: (fNode, event) {
          if (event is! KeyDownEvent) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            if (index + 1 < menuEntries.length) {
              final next = index + 1;
              setState(() {
                _isProfileRowFocused = false;
                _focusedDrawerIndex = next;
              });
              _drawerItemNodes[next].requestFocus();
            } else {
              setState(() => _isProfileRowFocused = true);
              _drawerProfileNode.requestFocus();
            }
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            final prev =
                (index - 1 + menuEntries.length) % menuEntries.length;
            setState(() {
              _isProfileRowFocused = false;
              _focusedDrawerIndex = prev;
            });
            _drawerItemNodes[prev].requestFocus();
            return KeyEventResult.handled;
          }
          if (isTvSelectKey(event.logicalKey)) {
            _selectMenuIndex(index);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
            _closeMenuDrawer();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: () => _selectMenuIndex(index),
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 110),
            padding: const EdgeInsets.symmetric(
              horizontal: 12,
              vertical: 7,
            ),
            decoration: BoxDecoration(
              color: isFocused
                  ? Colors.white
                  : (isSelected
                      ? Colors.white.withValues(alpha: 0.1)
                      : Colors.transparent),
              borderRadius: BorderRadius.circular(11),
            ),
            child: Row(
              children: [
                Icon(
                  entry.icon,
                  size: 17,
                  color: isFocused
                      ? const Color(0xFF090B10)
                      : (isSelected ? Colors.white : Colors.white70),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    entry.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: isFocused
                          ? const Color(0xFF090B10)
                          : (isSelected ? Colors.white : Colors.white70),
                      fontWeight: isFocused || isSelected
                          ? FontWeight.w800
                          : FontWeight.w600,
                      fontSize: FloxTypography.bodyTitleSize,
                    ),
                  ),
                ),
                if (index == 3)
                  ValueListenableBuilder<IptvHydratedCounts>(
                    valueListenable: FloxIptvIngestionStore.countsNotifier,
                    builder: (_, counts, _) {
                      final count = counts.liveCount > 0
                          ? counts.liveCount
                          : FloxIptvIngestionStore.effectiveLiveCount;
                      if (count <= 0) {
                        return const SizedBox.shrink();
                      }
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: isFocused
                              ? const Color(0xFF090B10).withValues(alpha: 0.14)
                              : _tvAccent.withValues(alpha: 0.18),
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          '$count',
                          style: TextStyle(
                            color: isFocused
                                ? const Color(0xFF090B10)
                                : _tvAccent,
                            fontSize: FloxTypography.badge,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      );
                    },
                  ),
                if (index == 8)
                  ListenableBuilder(
                    listenable: UpdateService.instance,
                    builder: (_, _) {
                      if (!UpdateService.instance.hasUpdate) {
                        return const SizedBox.shrink();
                      }
                      return Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: isFocused
                              ? const Color(0xFF090B10).withValues(alpha: 0.14)
                              : const Color(0xFF34D399).withValues(alpha: 0.22),
                          borderRadius: BorderRadius.circular(8),
                          border: Border.all(
                            color: isFocused
                                ? const Color(0xFF090B10).withValues(alpha: 0.3)
                                : const Color(0xFF34D399),
                          ),
                        ),
                        child: Text(
                          'UPDATE',
                          style: TextStyle(
                            color: isFocused
                                ? const Color(0xFF090B10)
                                : const Color(0xFF34D399),
                            fontSize: FloxTypography.badge,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                      );
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final activeMenu = menuEntries[selectedMenuIndex];
    final profileDisplayName =
        _activeProfile?.name ?? FloxProfileStorage.activeProfileId;

    return PopScope(
      canPop: FloxNavShell.instance.isExitingApp,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop) {
          _handleRootBackRequest();
        }
      },
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent && _welcomeBubbleName != null) {
            _dismissWelcomeBubble();
          }
          return _handleRemoteBackKey(event)
              ? KeyEventResult.handled
              : KeyEventResult.ignored;
        },
        child: Scaffold(
        backgroundColor: FloxExtendedSettingsStore.effectiveBackground,
        body: Listener(
          onPointerDown: (_) => _dismissWelcomeBubble(),
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Stack(
            children: [
            FocusTraversalOrder(
              order: const NumericFocusOrder(1),
              child: FocusTraversalGroup(
                policy: ReadingOrderTraversalPolicy(),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Offstage(
                      offstage: selectedMenuIndex != 1,
                      child: TickerMode(
                        enabled: selectedMenuIndex == 1,
                        child: buildHomeCanvas(),
                      ),
                    ),
                    if (selectedMenuIndex != 1)
                      selectedMenuIndex == 0
                          ? FloxExploreScreen(
                              initialTab: _exploreInitialTab,
                              initialDiscoverGenreId: _discoverInitialGenreId,
                              onBackToHome: () => _selectMenuIndex(1),
                            )
                          : selectedMenuIndex == 2
                              ? FloxOttHubScreen(
                                  initialSection: _ottHubSection,
                                  onMoveUpToNav: _moveUpToTopNav,
                                  onMoveLeftToMenu: () {},
                                  onBackToMenu: () => _selectMenuIndex(1),
                                  onOpenDiscoverGenre: _openDiscoverWithGenre,
                                )
                              : selectedMenuIndex == 3
                                  ? FloxIptvScreen(
                                      onBackToChannels: () {
                                        _selectMenuIndex(1);
                                      },
                                    )
                                  : selectedMenuIndex == 4
                                      ? FloxSportsHubScreen(
                                          onBackToChannels:
                                              _openedSportsHubFromSettings
                                                  ? () => setState(() {
                                                        _openedSportsHubFromSettings =
                                                            false;
                                                        _settingsInitialCategory =
                                                            9;
                                                        selectedMenuIndex = 7;
                                                      })
                                                  : () => _selectMenuIndex(1),
                                        )
                                      : selectedMenuIndex == 5
                                          ? _buildAddonsHubView()
                                          : selectedMenuIndex == 6
                                              ? FloxWatchlistScreen(
                                                  initialContinueWatching:
                                                      _watchlistContinueMode,
                                                  onBackToHome: () =>
                                                      _selectMenuIndex(1),
                                                  onMoveUpToNav:
                                                      _moveUpToTopNav,
                                                  onMoveLeftToMenu: () {},
                                                  onBackToMenu: () =>
                                                      _selectMenuIndex(1),
                                                )
                                              : selectedMenuIndex == 7
                                                  ? OmiaGuideScreen(
                                                      onBackToHome: () =>
                                                          _selectMenuIndex(1),
                                                      onAction:
                                                          _handleGuideAction,
                                                    )
                                                  : FloxSettingsScreen(
                                                      initialCategoryIndex:
                                                          _settingsInitialCategory,
                                                      onBackToHome: () =>
                                                          _selectMenuIndex(1),
                                                      onOpenAddons: () =>
                                                          _selectMenuIndex(5),
                                                      onOpenSportsHub: () =>
                                                          setState(() {
                                                        _openedSportsHubFromSettings =
                                                            true;
                                                        _settingsInitialCategory =
                                                            9;
                                                        selectedMenuIndex = 4;
                                                      }),
                                                    ),
                  ],
                ),
              ),
            ),
            if (!isMenuOpen &&
                selectedMenuIndex != 1 &&
                selectedMenuIndex != 2 &&
                selectedMenuIndex != 3 &&
                selectedMenuIndex != 5 &&
                selectedMenuIndex != 6 &&
                selectedMenuIndex != 7 &&
                selectedMenuIndex != 8)
              Positioned(
                top: MediaQuery.viewPaddingOf(context).top + 10,
                left: 32,
                child: FocusTraversalOrder(
                  order: const NumericFocusOrder(0),
                  child: FloxInnerBackHomeHeader(
                    onBack: () => _selectMenuIndex(1),
                    onHome: () => _selectMenuIndex(1),
                    onMoveDown: _moveDownFromTopNav,
                  ),
                ),
              ),
            if (!isMenuOpen &&
                selectedMenuIndex != 1 &&
                selectedMenuIndex != 2 &&
                selectedMenuIndex != 3 &&
                selectedMenuIndex != 4 &&
                selectedMenuIndex != 6 &&
                selectedMenuIndex != 7 &&
                MediaQuery.sizeOf(context).width >= 600)
              Positioned(
                top: MediaQuery.viewPaddingOf(context).top + 12,
                right: 32,
                child: _WelcomeGreeting(name: profileDisplayName),
              ),
            if (_welcomeBubbleName != null && selectedMenuIndex == 1)
              Positioned(
                top: MediaQuery.viewPaddingOf(context).top + 58,
                right: 32,
                child: OmAiWelcomeBubble(
                  profileName: _welcomeBubbleName!,
                  onDismissed: _dismissWelcomeBubble,
                ),
              ),
            if (_showExitToast)
              Positioned(
                left: 0,
                right: 0,
                bottom: 36,
                child: ExcludeFocus(
                  child: IgnorePointer(
                    child: Center(
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 22,
                          vertical: 12,
                        ),
                        decoration: ShapeDecoration(
                          color: const Color(0xE80A111D),
                          shape: FloxSlantedRoundedBorder(
                            radius: 14,
                            slant: kFloxSlantFactor,
                            side: BorderSide(
                              color: kFloxTvAccent.withValues(alpha: 0.85),
                              width: 1.5,
                            ),
                          ),
                          shadows: const [
                            BoxShadow(
                              color: Color(0x5500D4FF),
                              blurRadius: 16,
                            ),
                          ],
                        ),
                        child: const Text(
                          'Press BACK again to exit OmiaTV',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: 13.5,
                            fontWeight: FontWeight.w700,
                            letterSpacing: 0.2,
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
            Positioned(
              right: 28,
              bottom: 22,
              child: SafeArea(
                child: ValueListenableBuilder<IptvIngestionProgress>(
                  valueListenable: FloxIptvIngestionStore.progressNotifier,
                  builder: (_, progress, _) {
                    final showSilentPill = progress.isUpdating &&
                        progress.isSilentBackground &&
                        !FloxIptvIngestionStore.stopRequested &&
                        activeMenu.label != 'IPTV';
                    if (showSilentPill) {
                      final phase = progress.phaseLabel.isNotEmpty &&
                              progress.phaseLabel != 'Idle'
                          ? progress.phaseLabel
                          : 'Indexing VOD & Series…';
                      return ExcludeFocus(
                        child: IgnorePointer(
                          ignoring: true,
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 7,
                            ),
                            decoration: ShapeDecoration(
                              color: kFloxGlassSurface,
                              shape: FloxSlantedRoundedBorder(
                                radius: 12,
                                slant: kFloxSlantFactor,
                                side: BorderSide(
                                  color: kFloxTvAccent.withValues(alpha: 0.45),
                                ),
                              ),
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                const SizedBox(
                                  width: 12,
                                  height: 12,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.8,
                                    color: Color(0xFF00D4FF),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                ConstrainedBox(
                                  constraints: const BoxConstraints(maxWidth: 220),
                                  child: Text(
                                    phase,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: 11.5,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      );
                    }
                    final showToast = progress.isUpdating &&
                        !progress.isSilentBackground &&
                        !FloxIptvIngestionStore.stopRequested &&
                        activeMenu.label != 'IPTV';
                    if (!showToast) {
                      return const SizedBox.shrink();
                    }
                    final etaText = progress.etaLabel;
                    final titleText = progress.currentSourceName.isNotEmpty
                        ? 'Syncing ${progress.currentSourceName}'
                        : (progress.phaseLabel.isNotEmpty &&
                                progress.phaseLabel != 'Idle'
                            ? progress.phaseLabel
                            : 'Syncing playlist…');
                    return Material(
                      color: Colors.transparent,
                      child: Container(
                        constraints: const BoxConstraints(
                          minWidth: 280,
                          maxWidth: 370,
                        ),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 14,
                          vertical: 11,
                        ),
                        decoration: BoxDecoration(
                          // Solid opaque surface so Settings rows never bleed through.
                          color: const Color(0xFF0E1420),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: _tvAccent.withValues(alpha: 0.6),
                            width: 1.2,
                          ),
                          boxShadow: [
                            BoxShadow(
                              color: Colors.black.withValues(alpha: 0.72),
                              blurRadius: 22,
                              offset: const Offset(0, 6),
                            ),
                          ],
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
                                    strokeWidth: 2.0,
                                    color: _tvAccent,
                                  ),
                                ),
                                const SizedBox(width: 9),
                                Expanded(
                                  child: Text(
                                    titleText,
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: FloxTypography.subtitleSize,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                FloxTvFocusable(
                                  borderRadius: BorderRadius.circular(8),
                                  idleFillColor: const Color(0xFF7F1D1D),
                                  focusFillColor: const Color(0xFFEF4444),
                                  idleBorderColor: const Color(0xFFF87171)
                                      .withValues(alpha: 0.65),
                                  focusBorderColor: Colors.white,
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 10,
                                    vertical: 5,
                                  ),
                                  onTap: () {
                                    FloxIptvIngestionStore.requestStopUpdate();
                                    FloxIptvDatabase.instance
                                        .cancelActiveSync();
                                  },
                                  child: const Text(
                                    'Stop',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: FloxTypography.badgeSize,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            ClipRRect(
                              borderRadius: BorderRadius.circular(4),
                              child: LinearProgressIndicator(
                                value: progress.fraction,
                                minHeight: 4,
                                backgroundColor: Colors.white12,
                                color: _tvAccent,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              etaText.isNotEmpty
                                  ? '${progress.phaseLabel} • $etaText'
                                  : progress.phaseLabel,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Color(0xFFCBD5E1),
                                fontSize: FloxTypography.badgeSize,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    );
                  },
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

  void _precacheAdjacentHeroSlides() {
    if (!mounted || heroItems.length <= 1) return;
    final len = heroItems.length;
    final indices = <int>{
      (heroIndex + 1) % len,
      (heroIndex - 1 + len) % len,
    };
    for (final idx in indices) {
      final slide = heroItems[idx];
      final raw = slide.backdropUrl.trim().isNotEmpty
          ? slide.backdropUrl
          : slide.posterUrl;
      final url = FloxPosterArtwork.normalizeImageUrl(
        raw,
        isBackdrop: slide.backdropUrl.trim().isNotEmpty,
      );
      if (url.isEmpty) continue;
      final provider = NetworkImage(
        url,
        headers: kIsWeb ? null : FloxPosterArtwork.defaultImageHeaders,
      );
      unawaited(
        precacheImage(provider, context).catchError((_) {}),
      );
    }
  }

  Widget _buildSportsHeroTeamBadge({
    required String url,
    required String fallbackName,
    required Color accent,
  }) {
    final trimmed = fallbackName.trim();
    final initials = trimmed
        .split(RegExp(r'\s+'))
        .where((p) => p.isNotEmpty)
        .take(2)
        .map((p) => p[0].toUpperCase())
        .join();
    Widget fallback() => Container(
          width: 92,
          height: 92,
          decoration: BoxDecoration(
            shape: BoxShape.circle,
            color: const Color(0xCC0D1B2A),
            border: Border.all(
              color: accent.withValues(alpha: 0.55),
              width: 2.0,
            ),
          ),
          alignment: Alignment.center,
          child: Text(
            initials.isNotEmpty ? initials : 'VS',
            style: TextStyle(
              color: accent,
              fontSize: 24,
              fontWeight: FontWeight.w900,
              letterSpacing: 1.0,
            ),
          ),
        );
    if (url.trim().isEmpty) return fallback();
    return Container(
      width: 96,
      height: 96,
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        shape: BoxShape.circle,
        color: const Color(0xCC0A1624),
        border: Border.all(
          color: accent.withValues(alpha: 0.45),
          width: 1.8,
        ),
        boxShadow: [
          BoxShadow(
            color: accent.withValues(alpha: 0.22),
            blurRadius: 24,
            spreadRadius: 2,
          ),
        ],
      ),
      child: Image.network(
        url,
        fit: BoxFit.contain,
        errorBuilder: (_, _, _) => fallback(),
      ),
    );
  }

  Widget _buildSportsHeroBackdrop(
    _CinemetaItem item, {
    required Key key,
  }) {
    final isLive = item.rating.toUpperCase() == 'LIVE';
    final accent = isLive ? const Color(0xFF00D4FF) : const Color(0xFF38BDF8);
    final teams = item.title.split(' vs ');
    final homeName = teams.isNotEmpty ? teams.first : item.title;
    final awayName = teams.length > 1 ? teams.sublist(1).join(' vs ') : '';
    final statusBadge = item.sportsStatus.isNotEmpty
        ? item.sportsStatus
        : (isLive ? 'LIVE NOW' : item.maturity);

    return SizedBox.expand(
      key: key,
      child: Stack(
        fit: StackFit.expand,
        children: [
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topLeft,
                end: Alignment.bottomRight,
                colors: isLive
                    ? const [
                        Color(0xFF051829),
                        Color(0xFF0A2E47),
                        Color(0xFF061B2E),
                      ]
                    : const [
                        Color(0xFF071322),
                        Color(0xFF0E253D),
                        Color(0xFF07101C),
                      ],
              ),
            ),
          ),
          DecoratedBox(
            decoration: BoxDecoration(
              gradient: RadialGradient(
                center: const Alignment(0.55, -0.1),
                radius: 0.9,
                colors: [
                  (isLive ? const Color(0xFF00D4FF) : const Color(0xFF38BDF8))
                      .withValues(alpha: 0.28),
                  Colors.transparent,
                ],
              ),
            ),
          ),
          if (isLive)
            const DecoratedBox(
              decoration: BoxDecoration(
                gradient: RadialGradient(
                  center: Alignment(0.82, -0.55),
                  radius: 0.55,
                  colors: [
                    Color(0x40EF4444),
                    Colors.transparent,
                  ],
                ),
              ),
            ),
          Positioned.fill(
            child: CustomPaint(
              painter: _SportsBackdropStripesPainter(accent: accent),
            ),
          ),
          Positioned(
            right: 72,
            top: 0,
            bottom: 40,
            child: IgnorePointer(
              child: Center(
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 14,
                        vertical: 5,
                      ),
                      decoration: BoxDecoration(
                        color: isLive
                            ? const Color(0xCCDC2626)
                            : const Color(0xCC0D2236),
                        borderRadius: BorderRadius.circular(20),
                        border: Border.all(
                          color: isLive
                              ? const Color(0xFFFCA5A5)
                              : accent.withValues(alpha: 0.65),
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            isLive
                                ? Icons.circle
                                : Icons.sports_score_rounded,
                            size: isLive ? 8 : 13,
                            color: Colors.white,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            statusBadge,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.8,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        _buildSportsHeroTeamBadge(
                          url: item.homeBadgeUrl,
                          fallbackName: homeName,
                          accent: accent,
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (item.sportsScore.isNotEmpty)
                                Text(
                                  item.sportsScore,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 30,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 1.0,
                                  ),
                                )
                              else
                                Text(
                                  'VS',
                                  style: TextStyle(
                                    color: accent,
                                    fontSize: 22,
                                    fontWeight: FontWeight.w900,
                                    letterSpacing: 2.2,
                                  ),
                                ),
                            ],
                          ),
                        ),
                        if (awayName.isNotEmpty)
                          _buildSportsHeroTeamBadge(
                            url: item.awayBadgeUrl,
                            fallbackName: awayName,
                            accent: accent,
                          ),
                      ],
                    ),
                    if (item.year.isNotEmpty) ...[
                      const SizedBox(height: 14),
                      Text(
                        item.year.toUpperCase(),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 1.6,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }


  void _dismissWelcomeBubble() {
    if (_welcomeBubbleName != null && mounted) {
      setState(() => _welcomeBubbleName = null);
    }
  }

  void _openHomeOmAiOverlay() {
    _dismissWelcomeBubble();
    unawaited(
      showOmAiOverlay(
        context: context,
        currentScreenContext: OmAiScreenContext.home,
        activeProfileId: FloxProfileStorage.activeProfileId,
        returnFocusNode: _homeOmAiPillNode,
        onNavigate: (dest) {
          switch (dest) {
            case OmAiDestination.liveTv:
              _selectMenuIndex(3);
            case OmAiDestination.sportsHub:
              _selectMenuIndex(4);
            case OmAiDestination.vod:
              _selectSubmenuTarget(FloxSubmenuTarget.iptvVod);
            case OmAiDestination.continueWatching:
              _selectSubmenuTarget(FloxSubmenuTarget.watchlistContinue);
          }
        },
        onAction: (action) {
          if (action.kind == OmAiAction.kindSearch &&
              action.value.trim().isNotEmpty) {
            _openSearchScreen();
          } else if (action.kind == OmAiAction.kindGenre) {
            _openDiscoverWithGenre(action.value);
          }
        },
      ),
    );
  }

  Widget _buildHomeOmAiCluster() => Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          OmAiOrbPillButton(
            focusNode: _homeOmAiPillNode,
            height: 36,
            onTap: _openHomeOmAiOverlay,
            onMoveLeft: () => _focusTopBarNode(
              kIsWeb ? _homeChangelogPillNode : _homeFontSizePillNode,
            ),
            onMoveRight: () => _focusTopBarNode(_homeProfileAvatarNode),
            onMoveDown: _moveDownFromTopNav,
          ),
          const SizedBox(width: 8),
          OmAiProfileAvatarButton(
            focusNode: _homeProfileAvatarNode,
            size: 36,
            onMoveLeft: () => _focusTopBarNode(_homeOmAiPillNode),
            onMoveDown: _moveDownFromTopNav,
          ),
        ],
      );

  Widget _buildHomeTopNavBar(String profileDisplayName) {
    final topSafeInset = MediaQuery.viewPaddingOf(context).top;
    final screenWidth = MediaQuery.sizeOf(context).width;
    final isNarrowPhone = screenWidth < 600;

    final navRow = FocusTraversalOrder(
      order: const NumericFocusOrder(0),
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.hardEdge,
          padding: EdgeInsets.symmetric(
            horizontal: isNarrowPhone ? 16 : 0,
            vertical: 4,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(0),
                                child: FloxSlantedPill(
                                  focusNode: _navSearchPillNode,
                                  icon: Icons.search_rounded,
                                  isSelected: false,
                                  fontSize: 13.5,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  onTap: _openSearchScreen,
                                  onKeyEvent: (_, event) {
                                    if (event is! KeyDownEvent &&
                                        event is! KeyRepeatEvent) {
                                      return KeyEventResult.ignored;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowRight) {
                                      _focusTopBarNode(_navHomePillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown) {
                                      _moveDownFromTopNav();
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(1),
                                child: FloxSlantedPill(
                                  focusNode: _navHomePillNode,
                                  autofocus: true,
                                  label: 'HOME',
                                  icon: Icons.home_rounded,
                                  isSelected: selectedMenuIndex == 1,
                                  fontSize: 11.5,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  onTap: () => _selectMenuIndex(1),
                                  onKeyEvent: (_, event) {
                                    if (event is! KeyDownEvent &&
                                        event is! KeyRepeatEvent) {
                                      return KeyEventResult.ignored;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowLeft) {
                                      _focusTopBarNode(_navSearchPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowRight) {
                                      _focusTopBarNode(_navLiveTvPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown) {
                                      _moveDownFromTopNav();
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(2),
                                child: FloxSlantedPill(
                                  focusNode: _navLiveTvPillNode,
                                  label: 'LIVE TV',
                                  icon: Icons.live_tv_rounded,
                                  isSelected: selectedMenuIndex == 3,
                                  fontSize: 11.5,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  onTap: () => _selectMenuIndex(3),
                                  onKeyEvent: (_, event) {
                                    if (event is! KeyDownEvent &&
                                        event is! KeyRepeatEvent) {
                                      return KeyEventResult.ignored;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowLeft) {
                                      _focusTopBarNode(_navHomePillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowRight) {
                                      _focusTopBarNode(_navVodPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown) {
                                      _moveDownFromTopNav();
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(3),
                                child: FloxSlantedPill(
                                  focusNode: _navVodPillNode,
                                  label: 'VOD',
                                  icon: Icons.movie_creation_outlined,
                                  isSelected: false,
                                  fontSize: 11.5,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  onTap: () => _selectSubmenuTarget(
                                      FloxSubmenuTarget.iptvVod),
                                  onKeyEvent: (_, event) {
                                    if (event is! KeyDownEvent &&
                                        event is! KeyRepeatEvent) {
                                      return KeyEventResult.ignored;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowLeft) {
                                      _focusTopBarNode(_navLiveTvPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowRight) {
                                      _focusTopBarNode(_navOttPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown) {
                                      _moveDownFromTopNav();
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(4),
                                child: FloxSlantedPill(
                                  focusNode: _navOttPillNode,
                                  label: 'OTT',
                                  icon: Icons.apps_rounded,
                                  isSelected: selectedMenuIndex == 2,
                                  fontSize: 11.5,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  onTap: () => _selectMenuIndex(2),
                                  onKeyEvent: (_, event) {
                                    if (event is! KeyDownEvent &&
                                        event is! KeyRepeatEvent) {
                                      return KeyEventResult.ignored;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowLeft) {
                                      _focusTopBarNode(_navVodPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowRight) {
                                      _focusTopBarNode(_navSportsPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown) {
                                      _moveDownFromTopNav();
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(5),
                                child: FloxSlantedPill(
                                  focusNode: _navSportsPillNode,
                                  label: 'SPORTSHUB',
                                  icon: Icons.sports_soccer_rounded,
                                  isSelected: selectedMenuIndex == 4,
                                  fontSize: 11.5,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  onTap: () => _selectMenuIndex(4),
                                  onKeyEvent: (_, event) {
                                    if (event is! KeyDownEvent &&
                                        event is! KeyRepeatEvent) {
                                      return KeyEventResult.ignored;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowLeft) {
                                      _focusTopBarNode(_navOttPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowRight) {
                                      _focusTopBarNode(_navWatchlistPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown) {
                                      _moveDownFromTopNav();
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(6),
                                child: FloxSlantedPill(
                                  focusNode: _navWatchlistPillNode,
                                  label: 'WATCHLIST',
                                  icon: Icons.bookmark_rounded,
                                  isSelected: selectedMenuIndex == 6,
                                  fontSize: 11.5,
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 12, vertical: 8),
                                  onTap: () => _selectMenuIndex(6),
                                  onKeyEvent: (_, event) {
                                    if (event is! KeyDownEvent &&
                                        event is! KeyRepeatEvent) {
                                      return KeyEventResult.ignored;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowLeft) {
                                      _focusTopBarNode(_navSportsPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowRight) {
                                      _focusTopBarNode(_homeSettingsPillNode);
                                      return KeyEventResult.handled;
                                    }
                                    if (event.logicalKey ==
                                        LogicalKeyboardKey.arrowDown) {
                                      _moveDownFromTopNav();
                                      return KeyEventResult.handled;
                                    }
                                    return KeyEventResult.ignored;
                                  },
                                ),
                              ),
                              const SizedBox(width: 8),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(7),
                                child: ListenableBuilder(
                                  listenable: UpdateService.instance,
                                  builder: (_, _) => FloxSlantedPill(
                                    focusNode: _homeSettingsPillNode,
                                    label: UpdateService.instance.hasUpdate
                                        ? 'SETTINGS •'
                                        : 'SETTINGS',
                                    icon: Icons.settings_rounded,
                                    isSelected: selectedMenuIndex == 8,
                                    fontSize: 11.5,
                                    padding: const EdgeInsets.symmetric(
                                        horizontal: 12, vertical: 8),
                                    onTap: () => _selectMenuIndex(8),
                                    onKeyEvent: (_, event) {
                                      if (event is! KeyDownEvent &&
                                          event is! KeyRepeatEvent) {
                                        return KeyEventResult.ignored;
                                      }
                                      if (event.logicalKey ==
                                          LogicalKeyboardKey.arrowLeft) {
                                        _focusTopBarNode(_navWatchlistPillNode);
                                        return KeyEventResult.handled;
                                      }
                                      if (event.logicalKey ==
                                          LogicalKeyboardKey.arrowRight) {
                                        _focusTopBarNode(_homeReorderPillNode);
                                        return KeyEventResult.handled;
                                      }
                                      if (event.logicalKey ==
                                          LogicalKeyboardKey.arrowDown) {
                                        _moveDownFromTopNav();
                                        return KeyEventResult.handled;
                                      }
                                      return KeyEventResult.ignored;
                                    },
                                  ),
                                ),
                              ),
                              const SizedBox(width: 8),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(8),
                                child: _FloatingPillButton(
                                  focusNode: _homeReorderPillNode,
                                  icon: Icons.swap_vert_rounded,
                                  tooltip: 'Reorder Rows',
                                  alwaysShowLabel: true,
                                  onTap: _openReorderHomeRowsDialog,
                                  onMoveLeft: () =>
                                      _focusTopBarNode(_homeSettingsPillNode),
                                  onMoveRight: () =>
                                      _focusTopBarNode(_homeCategoryPillNode),
                                  onMoveDown: _moveDownFromTopNav,
                                ),
                              ),
                              const SizedBox(width: 12),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(9),
                                child: _FloatingPillButton(
                                  focusNode: _homeCategoryPillNode,
                                  icon: Icons.filter_list_rounded,
                                  tooltip: _homeCategory.label,
                                  trailingIcon:
                                      Icons.keyboard_arrow_down_rounded,
                                  alwaysShowLabel: true,
                                  isHighlighted:
                                      _homeCategory != FloxMediaCategory.all,
                                  onTap: _openHomeCategoryDialog,
                                  onMoveLeft: () =>
                                      _focusTopBarNode(_homeReorderPillNode),
                                  onMoveRight: () =>
                                      _focusTopBarNode(_homeRatingsPillNode),
                                  onMoveDown: _moveDownFromTopNav,
                                ),
                              ),
                              const SizedBox(width: 12),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(10),
                                child: FloxRatingsFilterChip(
                                  focusNode: _homeRatingsPillNode,
                                  height: 36,
                                  labelOverride: 'Ratings',
                                  onMoveLeft: () =>
                                      _focusTopBarNode(_homeCategoryPillNode),
                                  onMoveRight: () =>
                                      _focusTopBarNode(_homeFontSizePillNode),
                                  onMoveDown: _moveDownFromTopNav,
                                  onChanged: () {
                                    if (mounted) {
                                      setState(_applyFilteredCatalogsToState);
                                    }
                                  },
                                ),
                              ),
                              const SizedBox(width: 12),
                              FocusTraversalOrder(
                                order: const NumericFocusOrder(11),
                                child: FloxFontSizeFilterChip(
                                  focusNode: _homeFontSizePillNode,
                                  height: 36,
                                  onMoveLeft: () =>
                                      _focusTopBarNode(_homeRatingsPillNode),
                                  onMoveRight: () => _focusTopBarNode(
                                    kIsWeb
                                        ? _homeChangelogPillNode
                                        : _homeOmAiPillNode,
                                  ),
                                  onMoveDown: _moveDownFromTopNav,
                                ),
                              ),
                              if (kIsWeb) ...[
                                const SizedBox(width: 12),
                                FocusTraversalOrder(
                                  order: const NumericFocusOrder(12),
                                  child: ValueListenableBuilder<
                                      FloxAppVersionInfo>(
                                    valueListenable: FloxVersionService
                                        .instance.versionNotifier,
                                    builder: (_, verInfo, _) => FloxTvFocusable(
                                      focusNode: _homeChangelogPillNode,
                                      borderRadius: BorderRadius.circular(20),
                                      onTap: () =>
                                          FloxVersionService.showChangelogModal(
                                        context,
                                      ),
                                      onKeyEvent: (_, event) {
                                        if (event is KeyDownEvent &&
                                            event.logicalKey ==
                                                LogicalKeyboardKey.arrowLeft) {
                                          _focusTopBarNode(
                                              _homeFontSizePillNode);
                                          return KeyEventResult.handled;
                                        }
                                        if (event is KeyDownEvent &&
                                            event.logicalKey ==
                                                LogicalKeyboardKey.arrowRight) {
                                          _focusTopBarNode(_homeOmAiPillNode);
                                          return KeyEventResult.handled;
                                        }
                                        if (event is KeyDownEvent &&
                                            event.logicalKey ==
                                                LogicalKeyboardKey.arrowDown) {
                                          _moveDownFromTopNav();
                                          return KeyEventResult.handled;
                                        }
                                        return KeyEventResult.ignored;
                                      },
                                      builder: (_, focused) => Container(
                                        height: 36,
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 12,
                                        ),
                                        decoration: BoxDecoration(
                                          color: focused
                                              ? kFloxTvFocusFill
                                              : const Color(0xFF131824),
                                          borderRadius:
                                              BorderRadius.circular(20),
                                          border: Border.all(
                                            color: focused
                                                ? kFloxTvAccent
                                                : Colors.white24,
                                            width: focused ? 2.0 : 1.0,
                                          ),
                                          boxShadow: focused
                                              ? kFloxTvDoubleRingShadows
                                              : null,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              Icons.new_releases_outlined,
                                              size: 15,
                                              color: focused
                                                  ? kFloxTvInvertedText
                                                  : Colors.white70,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              '${verInfo.versionTag} • Changelog',
                                              style: TextStyle(
                                                color: focused
                                                    ? kFloxTvInvertedText
                                                    : Colors.white70,
                                                fontSize: FloxTypography.badge,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                    ],
                  ),
                ),
              ),
            );

    if (isNarrowPhone) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Padding(
            padding: EdgeInsets.fromLTRB(16, topSafeInset + 8, 16, 2),
            child: Align(
              alignment: Alignment.centerRight,
              child: _buildHomeOmAiCluster(),
            ),
          ),
          Padding(
            padding: const EdgeInsets.only(bottom: 4),
            child: navRow,
          ),
        ],
      );
    }

    return Padding(
      padding: EdgeInsets.fromLTRB(32, topSafeInset + 6, 32, 2),
      child: Row(
        children: [
          Expanded(child: navRow),
          const SizedBox(width: 12),
          _buildHomeOmAiCluster(),
        ],
      ),
    );
  }

  Widget buildHomeCanvas() {
    final hasHeroes = heroItems.isNotEmpty;
    final currentHero =
        hasHeroes ? heroItems[heroIndex % heroItems.length] : null;
    final screenHeight = MediaQuery.of(context).size.height;
    final topSafeInset = MediaQuery.viewPaddingOf(context).top;
    final profileDisplayName =
        _activeProfile?.name ?? FloxProfileStorage.activeProfileId;
    final double maxHeroHeight =
        math.max(240.0, math.min(720.0, screenHeight * 0.85));
    final double minHeroHeight = math.min(420.0, maxHeroHeight);
    final double heroHeight =
        (screenHeight * 0.78).clamp(minHeroHeight, maxHeroHeight);

    return CustomScrollView(
      controller: _homeScrollController,
      cacheExtent: 600,
      slivers: [
        SliverToBoxAdapter(
          child: _buildHomeTopNavBar(profileDisplayName),
        ),
        SliverToBoxAdapter(
          child: SizedBox(
            height: heroHeight,
            width: double.infinity,
            child: Stack(
              fit: StackFit.expand,
              children: [
                // Full-bleed edge-to-edge hero backdrop (zero horizontal bars).
                const DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topRight,
                      end: Alignment.bottomLeft,
                      colors: [Color(0xFF101929), Color(0xFF070A10)],
                    ),
                  ),
                ),
                // ~90% height full-bleed curved Hero Banner with subtle bottom-left scrim
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 6, 24, 8),
                  child: Focus(
                    focusNode: _heroBannerNode,
                    onFocusChange: (focused) {
                      if (_heroBannerFocused != focused && mounted) {
                        setState(() => _heroBannerFocused = focused);
                      }
                      if (focused) {
                        _heroZoneFocused = true;
                        _scrollHomeToTop();
                        _scheduleActiveHeroTrailer();
                      }
                    },
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent &&
                          event is! KeyRepeatEvent) {
                        return KeyEventResult.ignored;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                        _pauseHeroAutoRotateBriefly();
                        _stepHeroSlide(-1);
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                        _pauseHeroAutoRotateBriefly();
                        _stepHeroSlide(1);
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                        _moveUpToTopNav();
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                        if (_heroPlayNode.context != null &&
                            _heroPlayNode.canRequestFocus) {
                          _heroPlayNode.requestFocus();
                        } else {
                          _moveDownFromHeroActions();
                        }
                        return KeyEventResult.handled;
                      }
                      if (event is KeyDownEvent &&
                          isTvSelectKey(event.logicalKey) &&
                          currentHero != null) {
                        if (currentHero.mediaType == 'sports') {
                          _selectMenuIndex(4);
                        } else {
                          openDetails(currentHero);
                        }
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    child: GestureDetector(
                      onTap: currentHero == null
                          ? null
                          : () {
                              if (currentHero.mediaType == 'sports') {
                                _selectMenuIndex(4);
                              } else {
                                openDetails(currentHero);
                              }
                            },
                      child: AnimatedContainer(
                        duration: kFloxFocusDuration,
                        curve: Curves.easeOut,
                        decoration: BoxDecoration(
                          color: Colors.black,
                          borderRadius: BorderRadius.circular(22),
                          border: Border.all(
                            color: _heroBannerFocused
                                ? kFloxTvAccent
                                : kFloxHairlineBorder,
                            width: _heroBannerFocused ? 3.5 : 1.2,
                          ),
                          boxShadow: _heroBannerFocused
                              ? kFloxTvDoubleRingShadows
                              : [
                                  BoxShadow(
                                    color: Colors.black.withValues(alpha: 0.55),
                                    blurRadius: 28,
                                    offset: const Offset(0, 10),
                                  ),
                                ],
                        ),
                        child: ClipRRect(
                      borderRadius: BorderRadius.circular(21),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (currentHero != null)
                            RepaintBoundary(
                              child: AnimatedSwitcher(
                                duration: const Duration(milliseconds: 280),
                                switchInCurve: Curves.easeOut,
                                switchOutCurve: Curves.easeIn,
                                layoutBuilder:
                                    (currentChild, previousChildren) => Stack(
                                  fit: StackFit.expand,
                                  children: [
                                    ...previousChildren,
                                    if (currentChild != null) currentChild,
                                  ],
                                ),
                                child: currentHero.mediaType == 'sports' &&
                                        currentHero.backdropUrl.trim().isEmpty
                                    ? _buildSportsHeroBackdrop(
                                        currentHero,
                                        key: ValueKey<String>(currentHero.id),
                                      )
                                    : SizedBox.expand(
                                        key: ValueKey<String>(currentHero.id),
                                        child: FloxPosterArtwork(
                                          key: ValueKey<String>(
                                            'hero_${currentHero.id}_${currentHero.mediaType}',
                                          ),
                                          primaryUrl: currentHero.backdropUrl,
                                          fallbackBackdropUrl:
                                              currentHero.posterUrl,
                                          imdbId: RegExp(
                                            r'^tt\d+$',
                                            caseSensitive: false,
                                          ).hasMatch(currentHero.id.trim())
                                              ? currentHero.id.trim()
                                              : '',
                                          title: currentHero.title,
                                          badge: currentHero.heroBadge,
                                          year: currentHero.year,
                                          isBackdrop: true,
                                          cacheWidth: 1280,
                                          fit: BoxFit.cover,
                                          alignment: Alignment.center,
                                        ),
                                      ),
                              ),
                            ),
                          // Shared muted inline trailer overlay inside the full-bleed Hero.
                          if (currentHero != null &&
                              currentHero.mediaType != 'sports')
                            Positioned.fill(
                              child: ValueListenableBuilder<
                                  _InlineTrailerViewState>(
                                valueListenable: _inlineTrailerNotifier,
                                builder: (_, trailerState, _) {
                                  final isThisHero = trailerState.targetKey ==
                                      'hero:${currentHero.id}';
                                  final vc = trailerState.controller;
                                  final canAttach = isThisHero &&
                                      vc != null &&
                                      trailerState.ready;
                                  if (!canAttach) {
                                    return const SizedBox.shrink();
                                  }
                                  return IgnorePointer(
                                    child: ValueListenableBuilder<
                                        VideoPlayerValue>(
                                      valueListenable: vc,
                                      builder: (_, val, _) {
                                        final videoWidth = val.size.width;
                                        final videoHeight = val.size.height;
                                        final show = val.isInitialized &&
                                            !val.hasError &&
                                            val.isPlaying &&
                                            videoWidth > 0 &&
                                            videoHeight > 0;
                                        return AnimatedSwitcher(
                                          duration: const Duration(
                                            milliseconds: 350,
                                          ),
                                          switchInCurve: Curves.easeOut,
                                          switchOutCurve: Curves.easeIn,
                                          child: show
                                              ? ClipRRect(
                                                  key: ValueKey<String>(
                                                    'hero_vid_${currentHero.id}',
                                                  ),
                                                  borderRadius:
                                                      BorderRadius.circular(21),
                                                  child: ColoredBox(
                                                    color: Colors.black,
                                                    child: SizedBox.expand(
                                                      child: FittedBox(
                                                        fit: BoxFit.cover,
                                                        clipBehavior:
                                                            Clip.hardEdge,
                                                        child: SizedBox(
                                                          width: videoWidth,
                                                          height: videoHeight,
                                                          child:
                                                              VideoPlayer(vc),
                                                        ),
                                                      ),
                                                    ),
                                                  ),
                                                )
                                              : const SizedBox.shrink(
                                                  key: ValueKey<String>(
                                                    'hero_vid_empty',
                                                  ),
                                                ),
                                        );
                                      },
                                    ),
                                  );
                                },
                              ),
                            ),
                          // Bright artwork scrim: dark gradient ONLY behind bottom-left text/buttons.
                          const Positioned.fill(
                            child: IgnorePointer(
                              child: DecoratedBox(
                                decoration: BoxDecoration(
                                  gradient: RadialGradient(
                                    center: Alignment(-0.88, 0.92),
                                    radius: 1.05,
                                    stops: [0.0, 0.42, 0.72, 1.0],
                                    colors: [
                                      Color(0xDE070A10),
                                      Color(0x9E070A10),
                                      Color(0x38070A10),
                                      Colors.transparent,
                                    ],
                                  ),
                                ),
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    ),
                    ),
                  ),
                ),
                Positioned(
                  top: 12,
                  left: 32,
                  right: 32,
                  child: _HomeUpdateBanner(
                    primaryFocusNode: _updateBannerPrimaryNode,
                    onMoveUp: _moveUpToTopNav,
                    onMoveDown: () {
                      if (heroItems.isNotEmpty &&
                          _heroBannerNode.canRequestFocus) {
                        _heroBannerNode.requestFocus();
                      } else if (_firstCatalogCardNode.canRequestFocus) {
                        _firstCatalogCardNode.requestFocus();
                      }
                    },
                  ),
                ),
                Focus(
                  canRequestFocus: false,
                  onKeyEvent: (_, event) {
                    if (event is KeyDownEvent || event is KeyRepeatEvent) {
                      _pauseHeroAutoRotateBriefly();
                    }
                    return KeyEventResult.ignored;
                  },
                  child: Padding(
                    padding: EdgeInsets.fromLTRB(
                      44,
                      topSafeInset + 56,
                      44,
                      20,
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        if (currentHero != null)
                          ConstrainedBox(
                            constraints: const BoxConstraints(maxWidth: 560),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 9,
                                        vertical: 3.5,
                                      ),
                                      decoration: BoxDecoration(
                                        color: currentHero.mediaType == 'sports'
                                            ? const Color(0xFFDC2626)
                                                .withValues(alpha: 0.25)
                                            : _tvFocusFill,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color:
                                              currentHero.mediaType == 'sports'
                                                  ? const Color(0xFFF87171)
                                                  : _tvAccent
                                                      .withValues(alpha: 0.6),
                                        ),
                                      ),
                                      child: Text(
                                        currentHero.heroBadge.isNotEmpty
                                            ? currentHero.heroBadge
                                            : (currentHero.mediaType == 'series'
                                                ? 'SERIES • FEATURED'
                                                : 'MOVIE • FEATURED'),
                                        style: TextStyle(
                                          color:
                                              currentHero.mediaType == 'sports'
                                                  ? const Color(0xFFFCA5A5)
                                                  : _tvAccent,
                                          fontSize: FloxTypography.badgeSize,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.8,
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 7,
                                        vertical: 3,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF141824)
                                            .withValues(alpha: 0.9),
                                        borderRadius: BorderRadius.circular(5),
                                        border:
                                            Border.all(color: Colors.white12),
                                      ),
                                      child: Text(
                                        currentHero.maturity,
                                        style: const TextStyle(
                                          color: Color(0xFFFDE68A),
                                          fontSize: FloxTypography.badgeSize,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              const SizedBox(height: 9),
                              Text(
                                currentHero.title,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: FloxTypography.heroTitleSize,
                                  fontWeight: FontWeight.w800,
                                  height: 1.08,
                                  letterSpacing: -0.4,
                                  color: Colors.white,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Row(
                                children: [
                                  if (currentHero.rating.isNotEmpty) ...[
                                    const Icon(
                                      Icons.star_rounded,
                                      color: Color(0xFFFBBF24),
                                      size: 14,
                                    ),
                                    const SizedBox(width: 3),
                                    Text(
                                      currentHero.rating,
                                      style: const TextStyle(
                                        color: Color(0xFFFDE68A),
                                        fontSize: FloxTypography.subtitleSize,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                  ],
                                  Expanded(
                                    child: Text(
                                      currentHero.meta,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        fontSize: FloxTypography.bodyTitleSize,
                                        fontWeight: FontWeight.w500,
                                        color:
                                            Colors.white.withValues(alpha: 0.78),
                                      ),
                                    ),
                                  ),
                                ],
                              ),
                              const SizedBox(height: 9),
                                Text(
                                currentHero.synopsis,
                                maxLines: 3,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  fontSize: FloxTypography.body,
                                  height: 1.42,
                                  color: Colors.white.withValues(alpha: 0.74),
                                ),
                              ),
                              const SizedBox(height: 12),
                              SingleChildScrollView(
                                scrollDirection: Axis.horizontal,
                                clipBehavior: Clip.none,
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    _HeroActionPill(
                                      focusNode: _heroPlayNode,
                                      icon: currentHero.mediaType == 'sports'
                                          ? Icons.sports_rounded
                                          : Icons.play_arrow_rounded,
                                      label: currentHero.mediaType == 'sports'
                                          ? 'Open Sports Hub'
                                          : 'Details & Play',
                                      isPrimary: true,
                                      onMoveUp: () =>
                                          _safeRequestFocus(_heroBannerNode),
                                      onMoveDown: _moveDownFromHeroActions,
                                      onMoveLeft: () {
                                        _pauseHeroAutoRotateBriefly();
                                        _stepHeroSlide(-1);
                                      },
                                      onMoveRight: currentHero.mediaType ==
                                                  'sports' &&
                                              heroItems.length > 1
                                          ? () {
                                              _pauseHeroAutoRotateBriefly();
                                              _stepHeroSlide(1);
                                            }
                                          : null,
                                      onFocused: () {
                                        _heroZoneFocused = true;
                                        _scrollHomeToTop();
                                        _scheduleActiveHeroTrailer();
                                      },
                                      onTap: () {
                                        if (currentHero.mediaType == 'sports') {
                                          _selectMenuIndex(4);
                                        } else {
                                          openDetails(currentHero);
                                        }
                                      },
                                    ),
                                    if (currentHero.mediaType != 'sports') ...[
                                      const SizedBox(width: 10),
                                      _HeroActionPill(
                                        focusNode: _heroStreamsNode,
                                        icon: Icons.layers_rounded,
                                        label: 'Streams',
                                        onMoveUp: _moveUpToTopNav,
                                        onMoveDown: _moveDownFromHeroActions,
                                        onFocused: () {
                                          _heroZoneFocused = true;
                                          _scrollHomeToTop();
                                          _scheduleActiveHeroTrailer();
                                        },
                                        onTap: () =>
                                            openStreamsSelector(currentHero),
                                      ),
                                      const SizedBox(width: 10),
                                      _HeroActionPill(
                                        focusNode: _heroTrailerNode,
                                        icon: Icons.smart_display_rounded,
                                        label: 'Trailer',
                                        onMoveUp: _moveUpToTopNav,
                                        onMoveDown: _moveDownFromHeroActions,
                                        onMoveRight: () {
                                          if (_heroMuteNode.context != null &&
                                              _heroMuteNode.canRequestFocus) {
                                            _heroMuteNode.requestFocus();
                                          } else if (_homeSettingsPillNode
                                              .canRequestFocus) {
                                            _scrollHomeToTop();
                                            _homeSettingsPillNode.requestFocus();
                                          }
                                        },
                                        onFocused: () {
                                          _heroZoneFocused = true;
                                          _scrollHomeToTop();
                                          _scheduleActiveHeroTrailer();
                                        },
                                        onTap: () =>
                                            launchHeroTrailer(currentHero),
                                      ),
                                      ValueListenableBuilder<
                                          _InlineTrailerViewState>(
                                        valueListenable: _inlineTrailerNotifier,
                                        builder: (_, trailerState, _) {
                                          final active =
                                              trailerState.targetKey ==
                                                      'hero:${currentHero.id}' &&
                                                  trailerState.ready &&
                                                  trailerState.controller !=
                                                      null;
                                          if (!active) {
                                            return const SizedBox.shrink();
                                          }
                                          return Padding(
                                            padding: const EdgeInsets.only(
                                              left: 10,
                                            ),
                                            child: _HeroMuteTogglePill(
                                              focusNode: _heroMuteNode,
                                              muted: trailerState.muted,
                                              onMoveUp: _moveUpToTopNav,
                                              onMoveDown:
                                                  _moveDownFromHeroActions,
                                              onMoveLeft: () {
                                                if (_heroTrailerNode
                                                    .canRequestFocus) {
                                                  _heroTrailerNode
                                                      .requestFocus();
                                                }
                                              },
                                              onMoveRight: heroItems.length > 1
                                                  ? () {
                                                      _pauseHeroAutoRotateBriefly();
                                                      _stepHeroSlide(1);
                                                    }
                                                  : null,
                                              onTap: _toggleSharedTrailerMute,
                                            ),
                                          );
                                        },
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      else if (isLoadingCatalog)
                        const Row(
                          children: [
                            SizedBox(
                              width: 18,
                              height: 18,
                              child: CircularProgressIndicator(
                                strokeWidth: 2,
                                color: _tvAccent,
                              ),
                            ),
                            SizedBox(width: 12),
                            Text(
                              'Loading Cinemeta catalog...',
                              style: TextStyle(
                                color: Colors.white70,
                                fontSize: FloxTypography.bodyTitleSize,
                              ),
                            ),
                          ],
                        )
                      else
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            const Text(
                              'Unable to load Cinemeta catalog',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: FloxTypography.sectionHeaderSize,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            if (catalogError != null) ...[
                              const SizedBox(height: 4),
                              Text(
                                catalogError!,
                                style: const TextStyle(
                                  color: Colors.white54,
                                  fontSize: FloxTypography.subtitleSize,
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            ElevatedButton.icon(
                              onPressed: loadCinemetaCatalogs,
                              icon: const Icon(Icons.refresh_rounded, size: 16),
                              label: const Text('Retry'),
                            ),
                          ],
                        ),
                      if (heroItems.length > 1) ...[
                        const SizedBox(height: 16),
                        ExcludeFocus(
                          child: Row(
                            mainAxisAlignment: MainAxisAlignment.center,
                            children: List.generate(heroItems.length, (i) {
                              final active =
                                  (heroIndex % heroItems.length) == i;
                              return GestureDetector(
                                onTap: () {
                                  _pauseHeroAutoRotateBriefly();
                                  _setHeroSlideIndex(i);
                                },
                                child: AnimatedContainer(
                                  duration: const Duration(milliseconds: 140),
                                  curve: Curves.easeOut,
                                  margin: const EdgeInsets.symmetric(
                                    horizontal: 4,
                                  ),
                                  width: active ? 18 : 6,
                                  height: 6,
                                  decoration: BoxDecoration(
                                    borderRadius: BorderRadius.circular(3),
                                    color: active ? _tvAccent : Colors.white24,
                                  ),
                                ),
                              );
                            }),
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
        ListenableBuilder(
          listenable: FloxHomeLayoutStore.instance,
          builder: (context, _) {
            final visibleRows = _visibleHomeRowIds();
            return SliverPadding(
              padding: const EdgeInsets.only(bottom: 48),
              sliver: SliverList.builder(
                itemCount: visibleRows.length,
                itemBuilder: (context, i) {
                  final rowId = visibleRows[i];
                  return KeyedSubtree(
                    key: _rowKeyFor(rowId),
                    child: _buildOrderedHomeRow(
                      rowId: rowId,
                      visualIndex: i,
                      prevRowId: i > 0 ? visibleRows[i - 1] : null,
                      nextRowId: i + 1 < visibleRows.length
                          ? visibleRows[i + 1]
                          : null,
                    ),
                  );
                },
              ),
            );
          },
        ),
      ],
    );
  }

  Future<void> _openReorderHomeRowsDialog() async {
    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) => const _ReorderHomeRowsDialog(),
    );
  }

  Widget _buildOrderedHomeRow({
    required String rowId,
    required int visualIndex,
    String? prevRowId,
    String? nextRowId,
  }) {
    final isFirst = visualIndex == 0;
    final upCb = prevRowId != null
        ? () => _focusHomeRowById(prevRowId)
        : (isFirst ? _handleUpFromFirstRow : null);
    final downCb = nextRowId != null ? () => _focusHomeRowById(nextRowId) : null;

    switch (rowId) {
      case 'suggested_for_you':
        return buildMediaRow(
          'Suggested For You',
          _filteredSuggestionsForHomeCategory(),
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
          onViewAll: _openSuggestedForYouViewAll,
        );
      case 'popular_movies':
        return buildMediaRow(
          'Popular Movies',
          popularMovies,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'popular_series':
        return buildMediaRow(
          'Popular Series',
          popularSeries,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'popular_soap':
        return buildMediaRow(
          'Popular Soap',
          popularSoap,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'popular_shows':
        return buildMediaRow(
          'Popular Shows',
          popularShows,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'new_movies':
        return buildMediaRow(
          'New Releases • Movies',
          newMovies,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'new_series':
        return buildMediaRow(
          'New Releases • Series',
          newSeries,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'fresh_global_movies':
        return buildMediaRow(
          'Fresh Global Movies',
          freshGlobalMovies,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'fresh_global_series':
        return buildMediaRow(
          'Fresh Global Series',
          freshGlobalSeries,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'coming_soon_movies':
        return buildMediaRow(
          'Coming Soon Movies',
          comingSoonMovies,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'coming_soon_series':
        return buildMediaRow(
          'Coming Soon Series',
          comingSoonSeries,
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'live_tv':
        return _buildLiveTvHomeRow(
          rowId: rowId,
          visualIndex: visualIndex,
          isFirstRow: isFirst,
          prevRowId: prevRowId,
          nextRowId: nextRowId,
        );
      case 'genres':
        return _HomeBrowseByGenreRail(
          backdropsByGenre: _genreBackdrops,
          firstCardFocusNode: isFirst ? _firstCatalogCardNode : _genresFirstNode,
          onMoveLeftFromFirst: _openMenuDrawer,
          onMoveUp: upCb,
          onMoveDown: downCb,
          onItemFocused: (idx) {
            _heroZoneFocused = false;
            _stopSharedInlineTrailer();
            _activeHomeRowIndex = visualIndex;
            _activeHomeItemIndex = idx;
          },
          onHeaderReorderRequested: _openReorderHomeRowsDialog,
          onSelectGenre: _openDiscoverWithGenre,
        );
      default:
        return const SizedBox.shrink();
    }
  }

  Widget _buildLiveTvHomeRow({
    required String rowId,
    required int visualIndex,
    required bool isFirstRow,
    String? prevRowId,
    String? nextRowId,
  }) {
    if (_homeLiveChannels.isEmpty) return const SizedBox.shrink();
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 44),
              child: GestureDetector(
                onLongPress: _openReorderHomeRowsDialog,
                child: Row(
                  children: [
                    const Icon(
                      Icons.live_tv_rounded,
                      color: Color(0xFFEF4444),
                      size: 18,
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'Live TV Channels',
                      style: TextStyle(
                        fontSize: FloxTypography.sectionHeaderSize,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 8,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFFEF4444).withValues(alpha: 0.18),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: const Color(0xFFEF4444).withValues(alpha: 0.55),
                        ),
                      ),
                      child: const Text(
                        'LIVE',
                        style: TextStyle(
                          color: Color(0xFFFCA5A5),
                          fontSize: FloxTypography.badgeSize,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 152,
              child: ListView.separated(
                clipBehavior: Clip.none,
                padding:
                    const EdgeInsets.symmetric(horizontal: 44, vertical: 14),
                scrollDirection: Axis.horizontal,
                itemCount: _homeLiveChannels.length,
                separatorBuilder: (_, _) => const SizedBox(width: 16),
                itemBuilder: (context, index) {
                  final ch = _homeLiveChannels[index];
                  return _HomeLiveTvCard(
                    focusNode: _getRowCardNode(
                      rowId,
                      index,
                      isVeryFirstRow: isFirstRow,
                    ),
                    channel: ch,
                    onFocused: () {
                      _heroZoneFocused = false;
                      _stopSharedInlineTrailer();
                      _activeHomeRowIndex = visualIndex;
                      _activeHomeItemIndex = index;
                      _lastColByRow[rowId] = index;
                    },
                    onMoveLeftFromEdge: index == 0 ? _openMenuDrawer : null,
                    onMoveUp: prevRowId != null
                        ? () =>
                            _focusHomeRowById(prevRowId, preferredCol: index)
                        : (isFirstRow ? _handleUpFromFirstRow : null),
                    onMoveDown: nextRowId != null
                        ? () =>
                            _focusHomeRowById(nextRowId, preferredCol: index)
                        : null,
                    onTap: () {
                      _stopSharedInlineTrailer();
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (_) => FloxPlayerScreen(
                            title: ch.name,
                            subtitle: ch.epgTitle.isNotEmpty
                                ? ch.epgTitle
                                : (ch.groupName.isNotEmpty
                                    ? 'Live TV • ${ch.groupName}'
                                    : 'Live TV'),
                            streamUrl: ch.streamUrl,
                            mediaId: ch.id,
                            mediaType: 'live',
                          ),
                        ),
                      );
                    },
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget buildMediaRow(
    String sectionTitle,
    List<_CinemetaItem> items, {
    required String rowId,
    required int visualIndex,
    bool isFirstRow = false,
    String? prevRowId,
    String? nextRowId,
    VoidCallback? onViewAll,
  }) {
    return Padding(
      padding: const EdgeInsets.only(top: 18),
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 44),
              child: Row(
                children: [
                  GestureDetector(
                    onLongPress: _openReorderHomeRowsDialog,
                    child: Text(
                      sectionTitle,
                      style: const TextStyle(
                        fontSize: FloxTypography.sectionHeaderSize,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                  if (onViewAll != null) ...[
                    const SizedBox(width: 14),
                    FloxTvFocusable(
                      borderRadius: BorderRadius.circular(14),
                      onTap: onViewAll,
                      builder: (_, focused) => Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 12,
                          vertical: 4,
                        ),
                        decoration: BoxDecoration(
                          color: focused
                              ? kFloxTvFocusFill
                              : const Color(0x1E00D4FF),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: focused
                                ? kFloxTvAccent
                                : kFloxTvAccent.withValues(alpha: 0.48),
                            width: focused ? 2.0 : 1.0,
                          ),
                          boxShadow:
                              focused ? kFloxTvDoubleRingShadows : const [],
                        ),
                        child: Text(
                          'View All →',
                          style: TextStyle(
                            color: focused
                                ? kFloxTvInvertedText
                                : kFloxTvAccent,
                            fontSize: 12,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
            const SizedBox(height: 6),
            SizedBox(
              height: 204,
              child: ListView.separated(
                clipBehavior: Clip.none,
                padding:
                    const EdgeInsets.symmetric(horizontal: 44, vertical: 16),
                scrollDirection: Axis.horizontal,
                itemCount: items.length,
                separatorBuilder: (ctx, idx) => const SizedBox(width: 16),
                itemBuilder: (context, index) {
                  final item = items[index];
                  final cardTargetKey = 'card:$rowId:$index:${item.id}';
                  return _HomePosterCard(
                    focusNode: _getRowCardNode(
                      rowId,
                      index,
                      isVeryFirstRow: isFirstRow,
                    ),
                    item: item,
                    trailerTargetKey: cardTargetKey,
                    inlineTrailerListenable: _inlineTrailerNotifier,
                    onRequestTrailer: () => _scheduleInlineTrailer(
                      targetKey: cardTargetKey,
                      item: item,
                    ),
                    onCancelTrailer: () => _stopSharedInlineTrailer(
                      onlyIfTargetKey: cardTargetKey,
                    ),
                    onToggleTrailerMute: _toggleSharedTrailerMute,
                    onFocused: () {
                      _heroZoneFocused = false;
                      _activeHomeRowIndex = visualIndex;
                      _activeHomeItemIndex = index;
                      _lastColByRow[rowId] = index;
                    },
                    onMoveLeftFromEdge: index == 0 ? _openMenuDrawer : null,
                    onMoveUp: prevRowId != null
                        ? () =>
                            _focusHomeRowById(prevRowId, preferredCol: index)
                        : (isFirstRow ? _handleUpFromFirstRow : null),
                    onMoveDown: nextRowId != null
                        ? () =>
                            _focusHomeRowById(nextRowId, preferredCol: index)
                        : null,
                    onTap: () => openDetails(item),
                  );
                },
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget buildModulePlaceholder(_MenuEntry active) {
    return Center(
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          Icon(active.icon, size: 32, color: _tvAccent),
          const SizedBox(height: 12),
          Text(
            '${active.label} Hub',
            style: const TextStyle(
              fontSize: FloxTypography.screenTitleSize,
              fontWeight: FontWeight.w700,
              color: Colors.white,
            ),
          ),
          const SizedBox(height: 6),
          const Text(
            'D-pad ready',
            style: TextStyle(color: Colors.white54, fontSize: FloxTypography.bodyTitleSize),
          ),
        ],
      ),
    );
  }

  String _formattedClock() {
    final now = DateTime.now();
    final hour12 = now.hour % 12 == 0 ? 12 : now.hour % 12;
    final min = now.minute.toString().padLeft(2, '0');
    final period = now.hour >= 12 ? 'PM' : 'AM';
    return '$hour12:$min $period';
  }

  Widget _buildAddonsHubView() {
    return SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(32, 16, 32, 16),
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: FloxAddonsManagerPane(
            onBack: () => _selectMenuIndex(1),
            onHome: () => _selectMenuIndex(1),
          ),
        ),
      ),
    );
  }

  Widget buildSidebarDrawer() {
    final profileName = _activeProfile?.name ?? 'Admin';
    final profileRole = switch (_activeProfile?.role ?? ProfileRole.admin) {
      ProfileRole.admin => 'Admin',
      ProfileRole.member => 'Member',
      ProfileRole.kid => 'Kid',
    };

    return Container(
      margin: const EdgeInsets.fromLTRB(18, 18, 0, 18),
      width: 268,
      decoration: BoxDecoration(
        color: const Color(0xF20D121D),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: Colors.white.withValues(alpha: 0.14),
          width: 1.0,
        ),
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(20),
        child: Container(
            padding: const EdgeInsets.fromLTRB(12, 14, 12, 12),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Header: Circular FLOX icon + FLOX title on left, live time on right
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
                  child: Row(
                    children: [
                      const FloxBrandLogo(
                        iconSize: 22,
                        fontSize: FloxTypography.sectionHeaderSize,
                        letterSpacing: 1.4,
                      ),
                      const SizedBox(width: 8),
                      ValueListenableBuilder<FloxAppVersionInfo>(
                        valueListenable:
                            FloxVersionService.instance.versionNotifier,
                        builder: (_, verInfo, _) => GestureDetector(
                          onTap: () =>
                              FloxVersionService.showChangelogModal(context),
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF34D399)
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Text(
                              verInfo.versionTag,
                              style: const TextStyle(
                                color: Color(0xFF34D399),
                                fontSize: FloxTypography.badgeSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ),
                      const Spacer(),
                      Text(
                        _formattedClock(),
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.72),
                          fontSize: FloxTypography.subtitleSize,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 8),
                Expanded(
                  child: SingleChildScrollView(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [
                        for (int index = 0; index < menuEntries.length - 1; index++)
                          _buildLegacyDrawerRow(index),
                      ],
                    ),
                  ),
                ),
                Divider(
                  height: 8,
                  thickness: 0.8,
                  color: Colors.white.withValues(alpha: 0.10),
                ),
                if (menuEntries.isNotEmpty)
                  _buildLegacyDrawerRow(menuEntries.length - 1),
                const SizedBox(height: 6),
                Focus(
                  focusNode: _drawerProfileNode,
                  onFocusChange: (hasFocus) {
                    if (hasFocus && mounted) {
                      setState(() => _isProfileRowFocused = true);
                    }
                  },
                  onKeyEvent: (_, event) {
                    if (event is! KeyDownEvent) return KeyEventResult.ignored;
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                      final last = menuEntries.length - 1;
                      setState(() {
                        _isProfileRowFocused = false;
                        _focusedDrawerIndex = last;
                      });
                      _drawerItemNodes[last].requestFocus();
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      _closeMenuDrawer();
                      return KeyEventResult.handled;
                    }
                    if (isTvSelectKey(event.logicalKey)) {
                      _closeMenuDrawer();
                      Navigator.of(context).pushReplacement(
                        MaterialPageRoute(
                          builder: (_) => const ProfileSelectionScreen(),
                        ),
                      );
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                  child: GestureDetector(
                    onTap: () {
                      _closeMenuDrawer();
                      Navigator.of(context).pushReplacement(
                        MaterialPageRoute(
                          builder: (_) => const ProfileSelectionScreen(),
                        ),
                      );
                    },
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 11,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: _isProfileRowFocused
                            ? Colors.white
                            : Colors.white.withValues(alpha: 0.06),
                        borderRadius: BorderRadius.circular(13),
                        border: Border.all(
                          color: _isProfileRowFocused
                              ? Colors.white
                              : Colors.white12,
                        ),
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 34,
                            height: 34,
                            decoration: BoxDecoration(
                              shape: BoxShape.circle,
                              gradient: LinearGradient(
                                colors: [
                                  Color(_activeProfile?.color1Value ?? 0xFFF43F5E),
                                  Color(_activeProfile?.color2Value ?? 0xFFFB7185),
                                ],
                              ),
                            ),
                            child: Icon(
                              kFloxAvatarPresets
                                  .firstWhere(
                                    (a) =>
                                        a.id == _activeProfile?.avatarId ||
                                        a.icon.codePoint ==
                                            _activeProfile?.iconCodePoint,
                                    orElse: () => kFloxAvatarPresets.first,
                                  )
                                  .icon,
                              size: 18,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  profileName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: _isProfileRowFocused
                                        ? const Color(0xFF090B10)
                                        : Colors.white,
                                    fontSize: FloxTypography.bodyTitleSize,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  profileRole,
                                  style: TextStyle(
                                    color: _isProfileRowFocused
                                        ? const Color(0xFF475569)
                                        : Colors.white54,
                                    fontSize: FloxTypography.subtitleSize,
                                    fontWeight: FontWeight.w600,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          Icon(
                            Icons.chevron_right_rounded,
                            size: 18,
                            color: _isProfileRowFocused
                                ? const Color(0xFF090B10)
                                : Colors.white54,
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ),
    );
  }
}

class _SuggestedForYouAllScreen extends StatelessWidget {
  final List<_CinemetaItem> items;
  final void Function(_CinemetaItem item) onOpenDetails;

  const _SuggestedForYouAllScreen({
    required this.items,
    required this.onOpenDetails,
  });

  FloxVodItem _toVodCardItem(_CinemetaItem c) {
    return FloxVodItem(
      id: c.id,
      kind: c.mediaType.toLowerCase() == 'series' ? 'series' : 'movie',
      name: c.title,
      group: c.languageLabel.isNotEmpty ? c.languageLabel : c.categoryTag,
      posterUrl: c.posterUrl.isNotEmpty ? c.posterUrl : c.backdropUrl,
      backdropUrl: c.backdropUrl,
      rating: c.rating,
      releaseDate: c.year.isNotEmpty ? c.year : c.releaseDate,
      tmdbId: c.id,
    );
  }

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      backgroundColor: const Color(0xFF060B14),
      body: SafeArea(
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.stretch,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(20, 14, 20, 10),
                child: Row(
                  children: [
                    FloxInnerBackHomeHeader(
                      onBack: () => Navigator.of(context).maybePop(),
                      onHome: () => Navigator.of(context)
                          .popUntil((route) => route.isFirst),
                    ),
                    const SizedBox(width: 14),
                    const Text(
                      'Suggested For You',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 18,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 0.4,
                      ),
                    ),
                    const SizedBox(width: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 9,
                        vertical: 2,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0x2200D4FF),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(color: const Color(0x5500D4FF)),
                      ),
                      child: Text(
                        '${items.length}',
                        style: const TextStyle(
                          color: kFloxTvAccent,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
              Expanded(
                child: GridView.builder(
                  padding: const EdgeInsets.fromLTRB(20, 8, 20, 28),
                  gridDelegate: const SliverGridDelegateWithMaxCrossAxisExtent(
                    maxCrossAxisExtent: 340,
                    childAspectRatio: 16 / 9,
                    crossAxisSpacing: 16,
                    mainAxisSpacing: 16,
                  ),
                  itemCount: items.length,
                  itemBuilder: (context, idx) {
                    final item = items[idx];
                    final vodItem = _toVodCardItem(item);
                    return _SuggestedGridCard(
                      autofocus: idx == 0,
                      item: vodItem,
                      onTap: () => onOpenDetails(item),
                    );
                  },
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _SuggestedGridCard extends StatefulWidget {
  final bool autofocus;
  final FloxVodItem item;
  final VoidCallback onTap;

  const _SuggestedGridCard({
    this.autofocus = false,
    required this.item,
    required this.onTap,
  });

  @override
  State<_SuggestedGridCard> createState() => _SuggestedGridCardState();
}

class _SuggestedGridCardState extends State<_SuggestedGridCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (hasFocus) {
        if (mounted) setState(() => _focused = hasFocus);
        if (hasFocus) {
          Scrollable.ensureVisible(
            context,
            alignment: 0.35,
            duration: const Duration(milliseconds: 140),
          );
        }
      },
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: FloxVodPosterCard(
        item: widget.item,
        focused: _focused,
        onTap: widget.onTap,
      ),
    );
  }
}

class _ReorderHomeRowsDialog extends StatefulWidget {
  const _ReorderHomeRowsDialog();

  @override
  State<_ReorderHomeRowsDialog> createState() => _ReorderHomeRowsDialogState();
}

class _ReorderHomeRowsDialogState extends State<_ReorderHomeRowsDialog> {
  final ScrollController _scrollController =
      ScrollController(initialScrollOffset: 0);
  final FocusNode _firstArrowFocusNode =
      FocusNode(debugLabel: 'reorder_row_0_up');

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_scrollController.hasClients) {
        _scrollController.jumpTo(0);
      }
      safeRequestFocus(_firstArrowFocusNode, isMounted: () => mounted);
    });
  }

  @override
  void dispose() {
    _scrollController.dispose();
    _firstArrowFocusNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: FloxHomeLayoutStore.instance,
      builder: (context, _) {
        final rows = FloxHomeLayoutStore.instance.homeRowOrder;
        return Dialog(
          backgroundColor: const Color(0xFF0E131F),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(color: kFloxTvAccent.withValues(alpha: 0.6)),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540, maxHeight: 560),
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        const Icon(
                          Icons.swap_vert_rounded,
                          color: kFloxTvAccent,
                          size: 20,
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Text(
                            'Reorder Home Screen Rows (${rows.length})',
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: FloxTypography.sectionHeaderSize,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 6),
                    Text(
                      'Scroll through all Home rows and move any row up or down. Changes sync automatically to Cloud Vault.',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: FloxTypography.subtitleSize,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Expanded(
                      child: Scrollbar(
                        controller: _scrollController,
                        thumbVisibility: true,
                        trackVisibility: true,
                        thickness: 6,
                        radius: const Radius.circular(4),
                        child: ListView.builder(
                          controller: _scrollController,
                          padding: const EdgeInsets.only(right: 10),
                          itemCount: rows.length,
                          itemBuilder: (_, idx) {
                            final rowId = rows[idx];
                            final label =
                                FloxHomeLayoutStore.labelForRow(rowId);
                            final isVisible =
                                FloxHomeLayoutStore.instance.isRowVisible(rowId);
                            return Padding(
                              padding: const EdgeInsets.only(bottom: 8),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF141824),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: isVisible
                                        ? Colors.white12
                                        : Colors.white.withValues(alpha: 0.06),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    SizedBox(
                                      width: 28,
                                      child: Text(
                                        '${idx + 1}.',
                                        style: TextStyle(
                                          color: isVisible
                                              ? kFloxTvAccent
                                              : Colors.white38,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                    ),
                                    Expanded(
                                      child: Text(
                                        label,
                                        style: TextStyle(
                                          color: isVisible
                                              ? Colors.white
                                              : Colors.white38,
                                          fontSize:
                                              FloxTypography.bodyTitleSize,
                                          fontWeight: FontWeight.w700,
                                          decoration: isVisible
                                              ? null
                                              : TextDecoration.lineThrough,
                                        ),
                                      ),
                                    ),
                                    FocusTraversalOrder(
                                      order: NumericFocusOrder(
                                        (idx * 3).toDouble(),
                                      ),
                                      child: FloxTvFocusable(
                                        focusNode: idx == 0
                                            ? _firstArrowFocusNode
                                            : null,
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: () => FloxHomeLayoutStore.instance
                                            .toggleRowVisibility(rowId),
                                        builder: (_, focused) => Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color: focused
                                                ? kFloxTvFocusFill
                                                : (isVisible
                                                    ? const Color(0x2200D4FF)
                                                    : const Color(0xFF1E293B)),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            boxShadow: focused
                                                ? kFloxTvDoubleRingShadows
                                                : null,
                                          ),
                                          child: Icon(
                                            isVisible
                                                ? Icons.visibility_rounded
                                                : Icons.visibility_off_rounded,
                                            size: 16,
                                            color: focused
                                                ? kFloxTvInvertedText
                                                : (isVisible
                                                    ? kFloxTvAccent
                                                    : Colors.white38),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    FocusTraversalOrder(
                                      order: NumericFocusOrder(
                                        (idx * 3 + 1).toDouble(),
                                      ),
                                      child: FloxTvFocusable(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: idx > 0
                                            ? () => FloxHomeLayoutStore.instance
                                                .moveHomeRow(rowId, -1)
                                            : null,
                                        builder: (_, focused) => Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color: focused
                                                ? kFloxTvFocusFill
                                                : const Color(0xFF1E293B),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            boxShadow: focused
                                                ? kFloxTvDoubleRingShadows
                                                : null,
                                          ),
                                          child: Icon(
                                            Icons.arrow_upward_rounded,
                                            size: 16,
                                            color: focused
                                                ? kFloxTvInvertedText
                                                : (idx > 0
                                                    ? Colors.white
                                                    : Colors.white24),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(width: 6),
                                    FocusTraversalOrder(
                                      order: NumericFocusOrder(
                                        (idx * 3 + 2).toDouble(),
                                      ),
                                      child: FloxTvFocusable(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: idx < rows.length - 1
                                            ? () => FloxHomeLayoutStore.instance
                                                .moveHomeRow(rowId, 1)
                                            : null,
                                        builder: (_, focused) => Container(
                                          padding: const EdgeInsets.all(6),
                                          decoration: BoxDecoration(
                                            color: focused
                                                ? kFloxTvFocusFill
                                                : const Color(0xFF1E293B),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            boxShadow: focused
                                                ? kFloxTvDoubleRingShadows
                                                : null,
                                          ),
                                          child: Icon(
                                            Icons.arrow_downward_rounded,
                                            size: 16,
                                            color: focused
                                                ? kFloxTvInvertedText
                                                : (idx < rows.length - 1
                                                    ? Colors.white
                                                    : Colors.white24),
                                          ),
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            );
                          },
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FocusTraversalOrder(
                          order: NumericFocusOrder(
                            (rows.length * 3 + 1).toDouble(),
                          ),
                          child: FloxTvFocusable(
                            borderRadius: BorderRadius.circular(9),
                            onTap: () =>
                                FloxHomeLayoutStore.instance.resetToDefaults(),
                            builder: (_, focused) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: focused
                                    ? kFloxTvFocusFill
                                    : Colors.white.withValues(alpha: 0.06),
                                borderRadius: BorderRadius.circular(9),
                                border: Border.all(
                                  color:
                                      focused ? kFloxTvAccent : Colors.white24,
                                ),
                                boxShadow:
                                    focused ? kFloxTvDoubleRingShadows : null,
                              ),
                              child: Text(
                                'Reset Order',
                                style: TextStyle(
                                  color: focused
                                      ? kFloxTvInvertedText
                                      : Colors.white70,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FocusTraversalOrder(
                          order: NumericFocusOrder(
                            (rows.length * 3 + 2).toDouble(),
                          ),
                          child: FloxTvFocusable(
                            borderRadius: BorderRadius.circular(9),
                            onTap: () => Navigator.pop(context),
                            builder: (_, focused) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 16,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: focused
                                    ? kFloxTvFocusFill
                                    : kFloxTvAccent.withValues(alpha: 0.85),
                                borderRadius: BorderRadius.circular(9),
                                boxShadow:
                                    focused ? kFloxTvDoubleRingShadows : null,
                              ),
                              child: const Text(
                                'Done',
                                style: TextStyle(
                                  color: kFloxTvInvertedText,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        );
      },
    );
  }
}

class _HeroActionPill extends StatefulWidget {
  final FocusNode focusNode;
  final IconData icon;
  final String label;
  final bool isPrimary;
  final VoidCallback onTap;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onFocused;

  const _HeroActionPill({
    required this.focusNode,
    required this.icon,
    required this.label,
    this.isPrimary = false,
    required this.onTap,
    this.onMoveUp,
    this.onMoveDown,
    this.onMoveLeft,
    this.onMoveRight,
    this.onFocused,
  });

  @override
  State<_HeroActionPill> createState() => _HeroActionPillState();
}

class _HeroActionPillState extends State<_HeroActionPill> {
  bool _focused = false;

  void _setFocused(bool value) {
    if (_focused == value) return;
    setState(() => _focused = value);
    if (value) widget.onFocused?.call();
  }

  @override
  Widget build(BuildContext context) {
    final bgColor = _focused
        ? kFloxTvFocusFill
        : (widget.isPrimary
            ? const Color(0xFF00B8E6)
            : kFloxGlassSurfaceSubtle);
    final fgColor = (_focused || widget.isPrimary)
        ? kFloxTvInvertedText
        : Colors.white;

    return MouseRegion(
      onEnter: (_) => _setFocused(true),
      onExit: (_) => _setFocused(false),
      child: Focus(
        focusNode: widget.focusNode,
        autofocus: false,
        onFocusChange: _setFocused,
        onKeyEvent: (node, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          final key = event.logicalKey;
          if (key == LogicalKeyboardKey.arrowUp && widget.onMoveUp != null) {
            widget.onMoveUp!();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowDown &&
              widget.onMoveDown != null) {
            widget.onMoveDown!();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowLeft && widget.onMoveLeft != null) {
            widget.onMoveLeft!();
            return KeyEventResult.handled;
          }
          if (key == LogicalKeyboardKey.arrowRight &&
              widget.onMoveRight != null) {
            widget.onMoveRight!();
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent && isTvSelectKey(key)) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          child: AnimatedScale(
            scale: _focused ? 1.05 : 1.0,
            duration: kFloxFocusDuration,
            curve: Curves.easeOut,
            child: AnimatedContainer(
              duration: kFloxFocusDuration,
              curve: Curves.easeOut,
              padding: EdgeInsets.symmetric(
                horizontal: widget.isPrimary ? 18 : 15,
                vertical: 10,
              ),
              decoration: ShapeDecoration(
                color: bgColor,
                shape: FloxSlantedRoundedBorder(
                  radius: 13,
                  slant: kFloxSlantFactor,
                  side: BorderSide(
                    color: _focused
                        ? Colors.white
                        : (widget.isPrimary
                            ? kFloxTvAccentLight
                            : kFloxHairlineBorder),
                    width: _focused ? 1.8 : 1.0,
                  ),
                ),
                shadows: _focused ? const [kFloxTvFocusGlow] : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.icon,
                    color: fgColor,
                    size: widget.isPrimary ? 17 : 15,
                  ),
                  const SizedBox(width: 6),
                  Text(
                    widget.label,
                    style: TextStyle(
                      color: fgColor,
                      fontWeight: FontWeight.w800,
                      fontSize: FloxTypography.bodyTitleSize,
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

class _SportsBackdropStripesPainter extends CustomPainter {
  final Color accent;

  const _SportsBackdropStripesPainter({required this.accent});

  @override
  void paint(Canvas canvas, Size size) {
    final paint = Paint()
      ..color = accent.withValues(alpha: 0.06)
      ..strokeWidth = 2.0
      ..style = PaintingStyle.stroke;

    for (double x = size.width * 0.25; x < size.width + size.height; x += 64) {
      canvas.drawLine(
        Offset(x, 0),
        Offset(x - size.height * 0.55, size.height),
        paint,
      );
    }

    final circlePaint = Paint()
      ..color = accent.withValues(alpha: 0.09)
      ..strokeWidth = 1.6
      ..style = PaintingStyle.stroke;
    canvas.drawCircle(
      Offset(size.width * 0.72, size.height * 0.45),
      size.height * 0.34,
      circlePaint,
    );
    canvas.drawCircle(
      Offset(size.width * 0.72, size.height * 0.45),
      size.height * 0.22,
      circlePaint,
    );
  }

  @override
  bool shouldRepaint(covariant _SportsBackdropStripesPainter oldDelegate) =>
      oldDelegate.accent != accent;
}

class _HeroMuteTogglePill extends StatefulWidget {
  final FocusNode focusNode;
  final bool muted;
  final VoidCallback onTap;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;

  const _HeroMuteTogglePill({
    required this.focusNode,
    required this.muted,
    required this.onTap,
    this.onMoveUp,
    this.onMoveDown,
    this.onMoveLeft,
    this.onMoveRight,
  });

  @override
  State<_HeroMuteTogglePill> createState() => _HeroMuteTogglePillState();
}

class _HeroMuteTogglePillState extends State<_HeroMuteTogglePill> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: widget.muted ? 'Unmute trailer' : 'Mute trailer',
      child: MouseRegion(
        onEnter: (_) => setState(() => _focused = true),
        onExit: (_) => setState(() => _focused = widget.focusNode.hasFocus),
        child: Focus(
          focusNode: widget.focusNode,
          onFocusChange: (f) {
            if (_focused != f) setState(() => _focused = f);
          },
          onKeyEvent: (_, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            final key = event.logicalKey;
            if (key == LogicalKeyboardKey.arrowUp && widget.onMoveUp != null) {
              widget.onMoveUp!();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowDown &&
                widget.onMoveDown != null) {
              widget.onMoveDown!();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowLeft &&
                widget.onMoveLeft != null) {
              widget.onMoveLeft!();
              return KeyEventResult.handled;
            }
            if (key == LogicalKeyboardKey.arrowRight &&
                widget.onMoveRight != null) {
              widget.onMoveRight!();
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent && isTvSelectKey(key)) {
              widget.onTap();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 110),
              width: 38,
              height: 38,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                color: _focused
                    ? kFloxTvFocusFill
                    : const Color(0xCC0D1524),
                border: Border.all(
                  color: _focused ? kFloxTvAccent : Colors.white24,
                  width: _focused ? 2.0 : 1.0,
                ),
                boxShadow: _focused ? kFloxTvDoubleRingShadows : null,
              ),
              child: Icon(
                widget.muted
                    ? Icons.volume_off_rounded
                    : Icons.volume_up_rounded,
                size: 18,
                color: _focused ? kFloxTvInvertedText : Colors.white,
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _HomePosterCard extends StatefulWidget {
  final FocusNode? focusNode;
  final _CinemetaItem item;
  final String trailerTargetKey;
  final ValueListenable<_InlineTrailerViewState> inlineTrailerListenable;
  final VoidCallback onRequestTrailer;
  final VoidCallback onCancelTrailer;
  final VoidCallback onToggleTrailerMute;
  final VoidCallback? onFocused;
  final VoidCallback? onMoveLeftFromEdge;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final VoidCallback onTap;

  const _HomePosterCard({
    this.focusNode,
    required this.item,
    required this.trailerTargetKey,
    required this.inlineTrailerListenable,
    required this.onRequestTrailer,
    required this.onCancelTrailer,
    required this.onToggleTrailerMute,
    this.onFocused,
    this.onMoveLeftFromEdge,
    this.onMoveUp,
    this.onMoveDown,
    required this.onTap,
  });

  @override
  State<_HomePosterCard> createState() => _HomePosterCardState();
}

class _HomePosterCardState extends State<_HomePosterCard> {
  static const double _fixedCardWidth = 300.0;
  static const List<String> _months = [
    'Jan',
    'Feb',
    'Mar',
    'Apr',
    'May',
    'Jun',
    'Jul',
    'Aug',
    'Sep',
    'Oct',
    'Nov',
    'Dec',
  ];

  String _comingSoonBadgeLabel(String ymd) {
    final dt = DateTime.tryParse(ymd);
    if (dt == null) return ymd;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final target = DateTime(dt.year, dt.month, dt.day);
    final days = target.difference(today).inDays;
    if (days <= 1) return 'Tomorrow';
    if (days <= 14) return 'In ${days}d';
    return '${_months[(dt.month - 1).clamp(0, 11)]} ${dt.day}';
  }

  String _formatComingSoonDate(String ymd) {
    final dt = DateTime.tryParse(ymd);
    if (dt == null) return ymd;
    return '${_months[(dt.month - 1).clamp(0, 11)]} ${dt.day}, ${dt.year}';
  }

  bool isFocused = false;
  Timer? _longPressTimer;
  bool _longPressTriggered = false;

  void _openPosterActions() {
    widget.onCancelTrailer();
    unawaited(
      showFloxPosterActionModal(
        context: context,
        item: FloxWatchlistItem(
          tmdbId: widget.item.id,
          mediaType: widget.item.mediaType,
          title: widget.item.title,
          posterPath: widget.item.posterUrl.isNotEmpty
              ? widget.item.posterUrl
              : widget.item.backdropUrl,
          releaseYear: widget.item.year,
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

  void _setActiveState(bool active) {
    if (isFocused == active) return;
    setState(() {
      isFocused = active;
    });

    if (active) {
      widget.onFocused?.call();
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted || !isFocused) return;
        Scrollable.ensureVisible(
          context,
          alignment: 0.45,
          duration: const Duration(milliseconds: 60),
          curve: Curves.easeOut,
        );
      });
      widget.onRequestTrailer();
    } else {
      widget.onCancelTrailer();
    }
  }

  @override
  void dispose() {
    _longPressTimer?.cancel();
    widget.onCancelTrailer();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final active = isFocused;
    final normPoster = FloxPosterArtwork.normalizeImageUrl(
      widget.item.posterUrl,
    );
    final normBackdrop = FloxPosterArtwork.normalizeImageUrl(
      widget.item.backdropUrl,
      isBackdrop: true,
    );
    final primaryImageUrl = normBackdrop.isNotEmpty ? normBackdrop : normPoster;
    final genreLine = widget.item.displayGenres;

    return MouseRegion(
      onEnter: (_) {
        setWebPosterContextMenuSuppressed(true);
        _setActiveState(true);
      },
      onExit: (_) {
        setWebPosterContextMenuSuppressed(false);
        _setActiveState(false);
      },
      child: Focus(
        focusNode: widget.focusNode,
        descendantsAreFocusable: false,
        onFocusChange: (hasFocus) {
          if (!hasFocus) {
            _longPressTimer?.cancel();
            _longPressTriggered = false;
          }
          _setActiveState(hasFocus);
        },
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent || event is KeyRepeatEvent) {
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
                widget.onMoveLeftFromEdge != null) {
              widget.onMoveLeftFromEdge!();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                widget.onMoveUp != null) {
              widget.onMoveUp!();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                widget.onMoveDown != null) {
              widget.onMoveDown!();
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent &&
                (event.logicalKey == LogicalKeyboardKey.audioVolumeMute ||
                    event.logicalKey == LogicalKeyboardKey.keyM)) {
              final st = widget.inlineTrailerListenable.value;
              if (st.targetKey == widget.trailerTargetKey && st.ready) {
                widget.onToggleTrailerMute();
                return KeyEventResult.handled;
              }
            }
            if (event is KeyDownEvent && isPosterContextMenuKey(event)) {
              _openPosterActions();
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
              _startLongPressTimer();
              return KeyEventResult.handled;
            }
          } else if (event is KeyUpEvent && isTvSelectKey(event.logicalKey)) {
            _cancelLongPressTimer(triggerTapIfShort: true);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          onTap: widget.onTap,
          onLongPress: _openPosterActions,
          onSecondaryTapDown: (_) => _openPosterActions(),
          child: RepaintBoundary(
            child: SizedBox(
              width: _fixedCardWidth,
              child: FloxSlantedCardFrame(
                focused: active,
                radius: 16,
                scaleOnFocus: 1.0,
                backgroundColor: const Color(0xFF141824),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                        FloxPosterArtwork(
                          primaryUrl: primaryImageUrl,
                          fallbackBackdropUrl: normPoster,
                          imdbId: RegExp(r'^tt\d+$', caseSensitive: false)
                                  .hasMatch(widget.item.id.trim())
                              ? widget.item.id.trim()
                              : '',
                          title: widget.item.title,
                          badge: widget.item.mediaType == 'series'
                              ? 'Series'
                              : 'Movie',
                          year: widget.item.year,
                          isBackdrop: normBackdrop.isNotEmpty,
                          cacheWidth: 640,
                          alignment: Alignment.center,
                        ),
                        // Shared inline trailer layer constrained to fixed card bounds.
                        Positioned.fill(
                          child: ValueListenableBuilder<_InlineTrailerViewState>(
                            valueListenable: widget.inlineTrailerListenable,
                            builder: (_, trailerState, _) {
                              final isThisCard = trailerState.targetKey ==
                                  widget.trailerTargetKey;
                              final vc = trailerState.controller;
                              final ready = isThisCard &&
                                  vc != null &&
                                  trailerState.ready &&
                                  vc.value.isInitialized &&
                                  !vc.value.hasError &&
                                  vc.value.size.width > 0 &&
                                  vc.value.size.height > 0;
                              return AnimatedSwitcher(
                                duration: const Duration(milliseconds: 260),
                                switchInCurve: Curves.easeOut,
                                switchOutCurve: Curves.easeIn,
                                child: ready
                                    ? SizedBox.expand(
                                        key: ValueKey<String>(
                                          'card_vid_${widget.trailerTargetKey}',
                                        ),
                                        child: FittedBox(
                                          fit: BoxFit.cover,
                                          clipBehavior: Clip.hardEdge,
                                          child: SizedBox(
                                            width: vc.value.size.width,
                                            height: vc.value.size.height,
                                            child: VideoPlayer(vc),
                                          ),
                                        ),
                                      )
                                    : const SizedBox.shrink(
                                        key: ValueKey<String>('card_vid_empty'),
                                      ),
                              );
                            },
                          ),
                        ),
                        Container(
                          decoration: BoxDecoration(
                            gradient: LinearGradient(
                              begin: Alignment.topCenter,
                              end: Alignment.bottomCenter,
                              stops: active
                                  ? const [0.0, 0.52, 1.0]
                                  : const [0.0, 0.72, 1.0],
                              colors: [
                                active
                                    ? Colors.black.withValues(alpha: 0.22)
                                    : Colors.transparent,
                                Colors.transparent,
                                Colors.black.withValues(
                                  alpha: active ? 0.90 : 0.70,
                                ),
                              ],
                            ),
                          ),
                        ),
                        Positioned(
                          top: 7,
                          right: 7,
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              ValueListenableBuilder<_InlineTrailerViewState>(
                                valueListenable: widget.inlineTrailerListenable,
                                builder: (_, trailerState, _) {
                                  final showMute = trailerState.targetKey ==
                                          widget.trailerTargetKey &&
                                      trailerState.ready &&
                                      trailerState.controller != null;
                                  if (!showMute) return const SizedBox.shrink();
                                  return Padding(
                                    padding: const EdgeInsets.only(right: 5),
                                    child: GestureDetector(
                                      onTap: widget.onToggleTrailerMute,
                                      child: Container(
                                        padding: const EdgeInsets.all(4),
                                        decoration: BoxDecoration(
                                          color: const Color(0xCC06121E),
                                          shape: BoxShape.circle,
                                          border: Border.all(
                                            color: kFloxTvAccent
                                                .withValues(alpha: 0.75),
                                          ),
                                        ),
                                        child: Icon(
                                          trailerState.muted
                                              ? Icons.volume_off_rounded
                                              : Icons.volume_up_rounded,
                                          color: kFloxTvAccent,
                                          size: 13,
                                        ),
                                      ),
                                    ),
                                  );
                                },
                              ),
                              FloxPosterMaturityOverlay(
                                mediaId: widget.item.id,
                                isTv: widget.item.mediaType == 'series',
                                fallbackRating: widget.item.maturity,
                              ),
                            ],
                          ),
                        ),
                        if (widget.item.isComingSoon &&
                            widget.item.releaseDate.isNotEmpty)
                          Positioned(
                            top: 7,
                            left: 7,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xE60F172A),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: kFloxTvAccent.withValues(alpha: 0.75),
                                ),
                              ),
                              child: Text(
                                _comingSoonBadgeLabel(widget.item.releaseDate),
                                style: const TextStyle(
                                  color: kFloxTvAccent,
                                  fontSize: 9.5,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                            ),
                          )
                        else if (active &&
                            widget.item.rating.isNotEmpty &&
                            widget.item.rating != '0.0')
                          Positioned(
                            top: 7,
                            left: 7,
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 6,
                                vertical: 2,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xE6090B10),
                                borderRadius: BorderRadius.circular(5),
                                border: Border.all(
                                  color: const Color(0xFFFBBF24)
                                      .withValues(alpha: 0.6),
                                ),
                              ),
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  const Icon(
                                    Icons.star_rounded,
                                    color: Color(0xFFFBBF24),
                                    size: 10,
                                  ),
                                  const SizedBox(width: 2),
                                  Text(
                                    widget.item.rating,
                                    style: const TextStyle(
                                      color: Color(0xFFFDE68A),
                                      fontSize: 10,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ),
                        Positioned(
                          left: 8,
                          right: 8,
                          bottom: 8,
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                widget.item.title,
                                maxLines: active ? 2 : 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  fontSize: FloxTypography.subtitleSize,
                                  fontWeight: FontWeight.w800,
                                  color: Colors.white,
                                  height: 1.2,
                                ),
                              ),
                              if (widget.item.isComingSoon &&
                                  widget.item.releaseDate.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  'Releases ${_formatComingSoonDate(widget.item.releaseDate)}',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color:
                                        kFloxTvAccent.withValues(alpha: 0.92),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ] else if (genreLine.isNotEmpty) ...[
                                const SizedBox(height: 3),
                                Text(
                                  genreLine,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color:
                                        kFloxTvAccent.withValues(alpha: 0.92),
                                    fontSize: 9.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                              if (active) ...[
                                const SizedBox(height: 4),
                                Row(
                                  children: [
                                    if (widget.item.year.isNotEmpty) ...[
                                      Text(
                                        widget.item.year,
                                        style: const TextStyle(
                                          color: Colors.white70,
                                          fontSize: 10,
                                          fontWeight: FontWeight.w700,
                                        ),
                                      ),
                                      const SizedBox(width: 6),
                                    ],
                                    Container(
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 4,
                                        vertical: 1,
                                      ),
                                      decoration: BoxDecoration(
                                        color: Colors.white.withValues(
                                          alpha: 0.14,
                                        ),
                                        borderRadius: BorderRadius.circular(4),
                                      ),
                                      child: Text(
                                        widget.item.maturity,
                                        style: const TextStyle(
                                          color: Color(0xFFFDE68A),
                                          fontSize: 9,
                                          fontWeight: FontWeight.w800,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ],
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
    );
  }
}

class _FloatingPillButton extends StatefulWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final IconData? trailingIcon;
  final String tooltip;
  final bool alwaysShowLabel;
  final bool isHighlighted;
  final VoidCallback onTap;
  final VoidCallback? onMoveLeft;
  final VoidCallback? onMoveRight;
  final VoidCallback? onMoveDown;

  const _FloatingPillButton({
    this.focusNode,
    required this.icon,
    this.trailingIcon,
    required this.tooltip,
    this.alwaysShowLabel = false,
    this.isHighlighted = false,
    required this.onTap,
    this.onMoveLeft,
    this.onMoveRight,
    this.onMoveDown,
  });

  @override
  State<_FloatingPillButton> createState() => _FloatingPillButtonState();
}

class _FloatingPillButtonState extends State<_FloatingPillButton> {
  bool isFocused = false;

  @override
  Widget build(BuildContext context) {
    final showLabel = isFocused || widget.alwaysShowLabel;
    return Tooltip(
      message: widget.tooltip,
      child: MouseRegion(
        onEnter: (_) {
          if (!isFocused) setState(() => isFocused = true);
        },
        onExit: (_) {
          final hasFocus = widget.focusNode?.hasFocus ?? false;
          if (isFocused != hasFocus) setState(() => isFocused = hasFocus);
        },
        child: Focus(
          focusNode: widget.focusNode,
          onFocusChange: (f) {
            if (isFocused != f) setState(() => isFocused = f);
          },
          onKeyEvent: (node, event) {
            if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
              return KeyEventResult.ignored;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
                widget.onMoveLeft != null) {
              widget.onMoveLeft!();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
                widget.onMoveRight != null) {
              widget.onMoveRight!();
              return KeyEventResult.handled;
            }
            if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                widget.onMoveDown != null) {
              widget.onMoveDown!();
              return KeyEventResult.handled;
            }
            if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
              widget.onTap();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: widget.onTap,
            child: AnimatedContainer(
              duration: kFloxFocusDuration,
              curve: Curves.easeOut,
              height: 36,
              padding: EdgeInsets.symmetric(
                horizontal: showLabel ? 13 : 9,
              ),
              decoration: ShapeDecoration(
                color: isFocused
                    ? kFloxTvFocusFill
                    : (widget.isHighlighted
                        ? kFloxTvAccent.withValues(alpha: 0.16)
                        : kFloxGlassSurfaceSubtle),
                shape: FloxSlantedRoundedBorder(
                  radius: 13,
                  slant: kFloxSlantFactor,
                  side: BorderSide(
                    color: isFocused
                        ? Colors.white
                        : (widget.isHighlighted
                            ? kFloxTvAccent
                            : kFloxHairlineBorder),
                    width: isFocused ? 1.8 : 1.0,
                  ),
                ),
                shadows: isFocused ? const [kFloxTvFocusGlow] : null,
              ),
              child: Row(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Icon(
                    widget.icon,
                    size: 15,
                    color: isFocused
                        ? kFloxTvInvertedText
                        : (widget.isHighlighted
                            ? kFloxTvAccent
                            : Colors.white70),
                  ),
                  if (showLabel) ...[
                    const SizedBox(width: 6),
                    Text(
                      widget.tooltip,
                      style: TextStyle(
                        color: isFocused
                            ? kFloxTvInvertedText
                            : (widget.isHighlighted
                                ? kFloxTvAccent
                                : Colors.white70),
                        fontSize: FloxTypography.badge,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                  if (widget.trailingIcon != null) ...[
                    const SizedBox(width: 4),
                    Icon(
                      widget.trailingIcon,
                      size: 16,
                      color: isFocused
                          ? kFloxTvInvertedText
                          : (widget.isHighlighted
                              ? kFloxTvAccent
                              : Colors.white70),
                    ),
                  ],
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _WelcomeGreeting extends StatelessWidget {
  final String name;

  const _WelcomeGreeting({required this.name});

  @override
  Widget build(BuildContext context) {
    return ExcludeFocus(
      child: IgnorePointer(
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Container(
              width: 7,
              height: 7,
              decoration: const BoxDecoration(
                shape: BoxShape.circle,
                color: Color(0xFF38BDF8),
              ),
            ),
            const SizedBox(width: 7),
            Text(
              'Welcome, $name',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.88),
                fontSize: FloxTypography.bodyTitleSize,
                fontWeight: FontWeight.w700,
                letterSpacing: 0.2,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HomeUpdateBanner extends StatelessWidget {
  final FocusNode primaryFocusNode;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;

  const _HomeUpdateBanner({
    required this.primaryFocusNode,
    required this.onMoveUp,
    required this.onMoveDown,
  });

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: UpdateService.instance,
      builder: (context, _) {
        final updater = UpdateService.instance;
        if (!updater.shouldShowBanner) {
          return const SizedBox.shrink();
        }
        final currentTag = updater.currentVersion.versionTag;
        final targetTag = updater.latestVersionTag;
        final isDownloading = updater.isDownloading;
        final progress = updater.downloadProgress;
        final statusText = updater.statusMessage;

        return FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 18, vertical: 14),
            decoration: BoxDecoration(
              color: kFloxGlassSurface,
              borderRadius: BorderRadius.circular(18),
              border: Border.all(
                color: kFloxTvAccent.withValues(alpha: 0.45),
                width: 1.2,
              ),
              boxShadow: [
                BoxShadow(
                  color: kFloxTvAccent.withValues(alpha: 0.16),
                  blurRadius: 18,
                  offset: const Offset(0, 6),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Container(
                      padding: const EdgeInsets.all(8),
                      decoration: ShapeDecoration(
                        color: kFloxTvAccent.withValues(alpha: 0.16),
                        shape: FloxSlantedRoundedBorder(
                          radius: 10,
                          slant: kFloxSlantFactor,
                          side: BorderSide(
                            color: kFloxTvAccent.withValues(alpha: 0.55),
                          ),
                        ),
                      ),
                      child: const Icon(
                        Icons.system_update_rounded,
                        color: kFloxTvAccent,
                        size: 20,
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              const Text(
                                'Update Available',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: FloxTypography.bodyTitleSize,
                                  fontWeight: FontWeight.w900,
                                ),
                              ),
                              const SizedBox(width: 10),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 3,
                                ),
                                decoration: const ShapeDecoration(
                                  color: kFloxTvAccent,
                                  shape: FloxSlantedRoundedBorder(
                                    radius: 10,
                                    slant: kFloxSlantFactor,
                                  ),
                                ),
                                child: Text(
                                  '$currentTag → $targetTag',
                                  style: const TextStyle(
                                    color: kFloxTvInvertedText,
                                    fontSize: FloxTypography.badgeSize,
                                    fontWeight: FontWeight.w900,
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 3),
                          Text(
                            isDownloading && statusText.isNotEmpty
                                ? statusText
                                : updater.changelogSummary,
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.82),
                              fontSize: FloxTypography.subtitleSize,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(width: 12),
                    Wrap(
                      spacing: 8,
                      runSpacing: 8,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        FocusTraversalOrder(
                          order: const NumericFocusOrder(1),
                          child: _BannerActionPill(
                            focusNode: primaryFocusNode,
                            icon: kIsWeb
                                ? Icons.refresh_rounded
                                : Icons.download_for_offline_rounded,
                            label: isDownloading
                                ? (kIsWeb
                                    ? 'Reloading...'
                                    : (progress != null
                                        ? 'Downloading ${(progress * 100).round()}%'
                                        : 'Downloading...'))
                                : (kIsWeb
                                    ? 'Reload New Version'
                                    : 'Download & Install'),
                            isPrimary: true,
                            enabled: !isDownloading,
                            onTap: () async {
                              if (kIsWeb) {
                                await updater.reloadWebNewVersion();
                              } else {
                                final res =
                                    await updater.installAvailableUpdate();
                                if (!res.launched && context.mounted) {
                                  ScaffoldMessenger.of(context)
                                    ..hideCurrentSnackBar()
                                    ..showSnackBar(
                                      SnackBar(
                                        behavior: SnackBarBehavior.floating,
                                        backgroundColor:
                                            const Color(0xFF1E293B),
                                        duration: const Duration(seconds: 5),
                                        content: Text(
                                          res.message,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                    );
                                }
                              }
                            },
                            onMoveUp: onMoveUp,
                            onMoveDown: onMoveDown,
                            onBack: () {
                              updater.dismissBanner();
                              onMoveDown();
                            },
                          ),
                        ),
                        if (kIsWeb && updater.latestApkUrl.isNotEmpty)
                          FocusTraversalOrder(
                            order: const NumericFocusOrder(2),
                            child: _BannerActionPill(
                              icon: Icons.android_rounded,
                              label: 'Download Android / Fire TV APK',
                              isPrimary: false,
                              enabled: true,
                              onTap: () =>
                                  unawaited(updater.openAndroidApkDownload()),
                              onMoveUp: onMoveUp,
                              onMoveDown: onMoveDown,
                              onBack: () {
                                updater.dismissBanner();
                                onMoveDown();
                              },
                            ),
                          ),
                        FocusTraversalOrder(
                          order: const NumericFocusOrder(3),
                          child: _BannerActionPill(
                            icon: Icons.close_rounded,
                            label: 'Later',
                            isPrimary: false,
                            enabled: true,
                            onTap: () {
                              updater.dismissBanner();
                              onMoveDown();
                            },
                            onMoveUp: onMoveUp,
                            onMoveDown: onMoveDown,
                            onBack: () {
                              updater.dismissBanner();
                              onMoveDown();
                            },
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
                if (isDownloading) ...[
                  const SizedBox(height: 10),
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: LinearProgressIndicator(
                      value: progress,
                      minHeight: 5,
                      backgroundColor: Colors.white12,
                      color: kFloxTvAccent,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }
}

class _BannerActionPill extends StatelessWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final String label;
  final bool isPrimary;
  final bool enabled;
  final VoidCallback onTap;
  final VoidCallback onMoveUp;
  final VoidCallback onMoveDown;
  final VoidCallback? onBack;

  const _BannerActionPill({
    this.focusNode,
    required this.icon,
    required this.label,
    required this.isPrimary,
    required this.enabled,
    required this.onTap,
    required this.onMoveUp,
    required this.onMoveDown,
    this.onBack,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      focusNode: focusNode,
      borderRadius: BorderRadius.circular(10),
      onTap: enabled ? onTap : null,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        if (isTvBackKey(event.logicalKey) && onBack != null) {
          onBack!();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          onMoveUp();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
          onMoveDown();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      builder: (_, focused) {
        final highlighted = isPrimary || focused;
        final bg = focused
            ? kFloxTvFocusFill
            : (isPrimary ? const Color(0xFF00B8E6) : kFloxGlassSurfaceSubtle);
        final fg = highlighted ? kFloxTvInvertedText : Colors.white;
        return AnimatedScale(
          scale: focused ? 1.04 : 1.0,
          duration: kFloxFocusDuration,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 15, vertical: 9),
            decoration: ShapeDecoration(
              color: bg,
              shape: FloxSlantedRoundedBorder(
                radius: 12,
                slant: kFloxSlantFactor,
                side: BorderSide(
                  color: focused
                      ? Colors.white
                      : (isPrimary ? kFloxTvAccentLight : kFloxHairlineBorder),
                  width: focused ? 1.8 : 1.0,
                ),
              ),
              shadows: focused ? const [kFloxTvFocusGlow] : null,
            ),
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                Icon(icon, size: 16, color: fg),
                const SizedBox(width: 7),
                Text(
                  label,
                  style: TextStyle(
                    color: fg,
                    fontSize: FloxTypography.subtitleSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _HomeLiveTvCard extends StatefulWidget {
  final _HomeLiveChannelItem channel;
  final FocusNode? focusNode;
  final VoidCallback onTap;
  final VoidCallback? onFocused;
  final VoidCallback? onMoveLeftFromEdge;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;

  const _HomeLiveTvCard({
    required this.channel,
    required this.onTap,
    this.focusNode,
    this.onFocused,
    this.onMoveLeftFromEdge,
    this.onMoveUp,
    this.onMoveDown,
  });

  @override
  State<_HomeLiveTvCard> createState() => _HomeLiveTvCardState();
}

class _HomeLiveTvCardState extends State<_HomeLiveTvCard> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: FloxTvFocusable(
        focusNode: widget.focusNode,
        borderRadius: BorderRadius.circular(14),
        onTap: widget.onTap,
        onFocusChange: (focused) {
          if (focused) {
            widget.onFocused?.call();
          }
        },
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent) return KeyEventResult.ignored;
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
              widget.onMoveLeftFromEdge != null) {
            widget.onMoveLeftFromEdge!();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
              widget.onMoveUp != null) {
            widget.onMoveUp!();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
              widget.onMoveDown != null) {
            widget.onMoveDown!();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        builder: (_, focused) {
          final active = focused || _hovered;
          return AnimatedScale(
            scale: active ? 1.08 : 1.0,
            duration: const Duration(milliseconds: 160),
            curve: Curves.easeOutCubic,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 160),
              width: 216,
              height: 122,
              padding: EdgeInsets.all(active ? 2.5 : 1.0),
              decoration: BoxDecoration(
                borderRadius: BorderRadius.circular(14),
                gradient: active
                    ? const LinearGradient(
                        begin: Alignment.topLeft,
                        end: Alignment.bottomRight,
                        colors: [
                          Color(0xFF00E5FF),
                          Color(0xFF38BDF8),
                          Color(0xFFEF4444),
                        ],
                      )
                    : null,
                border: active
                    ? null
                    : Border.all(
                        color: Colors.white.withValues(alpha: 0.14),
                      ),
                boxShadow: active
                    ? [
                        BoxShadow(
                          color:
                              const Color(0xFF00E5FF).withValues(alpha: 0.42),
                          blurRadius: 20,
                          spreadRadius: 1,
                        ),
                      ]
                    : const [
                        BoxShadow(
                          color: Color(0x55000000),
                          blurRadius: 8,
                          offset: Offset(0, 4),
                        ),
                      ],
              ),
              child: ClipRRect(
                borderRadius: BorderRadius.circular(12),
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Container(
                      decoration: const BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.topLeft,
                          end: Alignment.bottomRight,
                          colors: [Color(0xFF151E30), Color(0xFF0B0F1A)],
                        ),
                      ),
                    ),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(12, 10, 12, 10),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            children: [
                              Container(
                                width: 96,
                                height: 48,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 6,
                                  vertical: 4,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: Colors.white12),
                                ),
                                clipBehavior: Clip.antiAlias,
                                child: widget.channel.logoUrl.isNotEmpty
                                    ? _HomeChannelLogoImage(
                                        url: widget.channel.logoUrl,
                                      )
                                    : const Icon(
                                        Icons.live_tv_rounded,
                                        size: 22,
                                        color: Color(0xFF38BDF8),
                                      ),
                              ),
                              const Spacer(),
                              AnimatedOpacity(
                                opacity: active ? 1.0 : 0.72,
                                duration: const Duration(milliseconds: 140),
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 7,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFFDC2626),
                                    borderRadius: BorderRadius.circular(6),
                                    boxShadow: active
                                        ? [
                                            BoxShadow(
                                              color: const Color(0xFFEF4444)
                                                  .withValues(alpha: 0.65),
                                              blurRadius: 10,
                                            ),
                                          ]
                                        : null,
                                  ),
                                  child: const Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      Icon(
                                        Icons.circle,
                                        size: 6,
                                        color: Colors.white,
                                      ),
                                      SizedBox(width: 4),
                                      Text(
                                        'LIVE',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize: 9.5,
                                          fontWeight: FontWeight.w900,
                                          letterSpacing: 0.6,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ),
                            ],
                          ),
                          const Spacer(),
                          Text(
                            widget.channel.name,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: FloxTypography.bodyTitleSize,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 2),
                          Text(
                            widget.channel.epgTitle.isNotEmpty
                                ? widget.channel.epgTitle
                                : (widget.channel.groupName.isNotEmpty
                                    ? widget.channel.groupName
                                    : 'Live Channel'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: active
                                  ? const Color(0xFF7DD3FC)
                                  : Colors.white60,
                              fontSize: FloxTypography.badgeSize,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    );
  }
}

class _HomeChannelLogoImage extends StatefulWidget {
  final String url;
  const _HomeChannelLogoImage({required this.url});

  @override
  State<_HomeChannelLogoImage> createState() => _HomeChannelLogoImageState();
}

class _HomeChannelLogoImageState extends State<_HomeChannelLogoImage> {
  bool _useCorsProxy = false;
  bool _failed = false;

  @override
  void didUpdateWidget(covariant _HomeChannelLogoImage oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.url != widget.url) {
      _useCorsProxy = false;
      _failed = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final trimmed = widget.url.trim();
    if (_failed || trimmed.isEmpty) {
      return const Icon(
        Icons.live_tv_rounded,
        size: 22,
        color: Color(0xFF38BDF8),
      );
    }
    final resolvedUrl = (_useCorsProxy && kIsWeb)
        ? 'https://wsrv.nl/?url=${Uri.encodeComponent(trimmed)}'
        : trimmed;
    return Image.network(
      resolvedUrl,
      fit: BoxFit.contain,
      filterQuality: FilterQuality.high,
      webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
      errorBuilder: (_, _, _) {
        if (kIsWeb && !_useCorsProxy) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) setState(() => _useCorsProxy = true);
          });
          return const SizedBox.shrink();
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (mounted) setState(() => _failed = true);
        });
        return const Icon(
          Icons.live_tv_rounded,
          size: 22,
          color: Color(0xFF38BDF8),
        );
      },
    );
  }
}

class _HomeGenreCardSpec {
  final String id;
  final String label;
  final int tmdbMovieGenreId;
  final IconData icon;
  final Color accentColor;

  const _HomeGenreCardSpec({
    required this.id,
    required this.label,
    required this.tmdbMovieGenreId,
    required this.icon,
    required this.accentColor,
  });
}

const List<_HomeGenreCardSpec> _kHomeBrowseGenres = [
  _HomeGenreCardSpec(
    id: 'action',
    label: 'Action',
    tmdbMovieGenreId: 28,
    icon: Icons.local_fire_department_rounded,
    accentColor: Color(0xFFF43F5E),
  ),
  _HomeGenreCardSpec(
    id: 'adult',
    label: 'Adult (18+)',
    tmdbMovieGenreId: 0,
    icon: Icons.explicit_rounded,
    accentColor: Color(0xFFEF4444),
  ),
  _HomeGenreCardSpec(
    id: 'adventure',
    label: 'Adventure',
    tmdbMovieGenreId: 12,
    icon: Icons.explore_rounded,
    accentColor: Color(0xFF06B6D4),
  ),
  _HomeGenreCardSpec(
    id: 'animation',
    label: 'Animation',
    tmdbMovieGenreId: 16,
    icon: Icons.auto_awesome_rounded,
    accentColor: Color(0xFF34D399),
  ),
  _HomeGenreCardSpec(
    id: 'comedy',
    label: 'Comedy',
    tmdbMovieGenreId: 35,
    icon: Icons.sentiment_very_satisfied_rounded,
    accentColor: Color(0xFFFBBF24),
  ),
  _HomeGenreCardSpec(
    id: 'crime',
    label: 'Crime',
    tmdbMovieGenreId: 80,
    icon: Icons.policy_rounded,
    accentColor: Color(0xFFF97316),
  ),
  _HomeGenreCardSpec(
    id: 'documentary',
    label: 'Documentary',
    tmdbMovieGenreId: 99,
    icon: Icons.public_rounded,
    accentColor: Color(0xFF60A5FA),
  ),
  _HomeGenreCardSpec(
    id: 'drama',
    label: 'Drama',
    tmdbMovieGenreId: 18,
    icon: Icons.theater_comedy_rounded,
    accentColor: Color(0xFFA855F7),
  ),
  _HomeGenreCardSpec(
    id: 'erotic',
    label: 'Erotic',
    tmdbMovieGenreId: 10749,
    icon: Icons.whatshot_rounded,
    accentColor: Color(0xFFE11D48),
  ),
  _HomeGenreCardSpec(
    id: 'family',
    label: 'Family',
    tmdbMovieGenreId: 10751,
    icon: Icons.family_restroom_rounded,
    accentColor: Color(0xFF22D3EE),
  ),
  _HomeGenreCardSpec(
    id: 'fantasy',
    label: 'Fantasy',
    tmdbMovieGenreId: 14,
    icon: Icons.auto_fix_high_rounded,
    accentColor: Color(0xFFC084FC),
  ),
  _HomeGenreCardSpec(
    id: 'history',
    label: 'History',
    tmdbMovieGenreId: 36,
    icon: Icons.history_edu_rounded,
    accentColor: Color(0xFFD4A373),
  ),
  _HomeGenreCardSpec(
    id: 'horror',
    label: 'Horror',
    tmdbMovieGenreId: 27,
    icon: Icons.dark_mode_rounded,
    accentColor: Color(0xFFDC2626),
  ),
  _HomeGenreCardSpec(
    id: 'kids',
    label: 'Kids',
    tmdbMovieGenreId: 10751,
    icon: Icons.child_care_rounded,
    accentColor: Color(0xFF4ADE80),
  ),
  _HomeGenreCardSpec(
    id: 'music',
    label: 'Music',
    tmdbMovieGenreId: 10402,
    icon: Icons.music_note_rounded,
    accentColor: Color(0xFFEC4899),
  ),
  _HomeGenreCardSpec(
    id: 'mystery',
    label: 'Mystery',
    tmdbMovieGenreId: 9648,
    icon: Icons.search_rounded,
    accentColor: Color(0xFF818CF8),
  ),
  _HomeGenreCardSpec(
    id: 'reality',
    label: 'Reality',
    tmdbMovieGenreId: 10764,
    icon: Icons.live_tv_rounded,
    accentColor: Color(0xFFFB923C),
  ),
  _HomeGenreCardSpec(
    id: 'romance',
    label: 'Romance',
    tmdbMovieGenreId: 10749,
    icon: Icons.favorite_rounded,
    accentColor: Color(0xFFFB7185),
  ),
  _HomeGenreCardSpec(
    id: 'scifi',
    label: 'Sci-Fi',
    tmdbMovieGenreId: 878,
    icon: Icons.rocket_launch_rounded,
    accentColor: Color(0xFF38BDF8),
  ),
  _HomeGenreCardSpec(
    id: 'thriller',
    label: 'Thriller',
    tmdbMovieGenreId: 53,
    icon: Icons.bolt_rounded,
    accentColor: Color(0xFFEF4444),
  ),
  _HomeGenreCardSpec(
    id: 'war',
    label: 'War',
    tmdbMovieGenreId: 10752,
    icon: Icons.shield_rounded,
    accentColor: Color(0xFF94A3B8),
  ),
  _HomeGenreCardSpec(
    id: 'western',
    label: 'Western',
    tmdbMovieGenreId: 37,
    icon: Icons.landscape_rounded,
    accentColor: Color(0xFFD97706),
  ),
];

class _HomeBrowseByGenreRail extends StatefulWidget {
  final Map<String, String> backdropsByGenre;
  final FocusNode? firstCardFocusNode;
  final VoidCallback? onMoveLeftFromFirst;
  final VoidCallback? onMoveUp;
  final VoidCallback? onMoveDown;
  final ValueChanged<int>? onItemFocused;
  final VoidCallback? onHeaderReorderRequested;
  final ValueChanged<String> onSelectGenre;

  const _HomeBrowseByGenreRail({
    required this.backdropsByGenre,
    this.firstCardFocusNode,
    this.onMoveLeftFromFirst,
    this.onMoveUp,
    this.onMoveDown,
    this.onItemFocused,
    this.onHeaderReorderRequested,
    required this.onSelectGenre,
  });

  @override
  State<_HomeBrowseByGenreRail> createState() => _HomeBrowseByGenreRailState();
}

class _HomeBrowseByGenreRailState extends State<_HomeBrowseByGenreRail> {
  static const Color _cyanFocus = Color(0xFF00E5FF);
  String? _movingGenreId;
  final Map<String, FocusNode> _tileNodes = {};

  @override
  void dispose() {
    for (final n in _tileNodes.values) {
      if (n != widget.firstCardFocusNode) n.dispose();
    }
    _tileNodes.clear();
    super.dispose();
  }

  List<_HomeGenreCardSpec> _orderedGenres() {
    final isKid = ParentalControlService.instance.isKidProfile;
    final base = _kHomeBrowseGenres.where((g) {
      if (isKid && ParentalControlService.instance.isAdultLabel(g.label)) {
        return false;
      }
      return !ParentalControlService.instance.isProfileBlockedGenre(g.label);
    }).toList(growable: false);
    final savedIds = FloxHomeLayoutStore.instance.genreOrder;
    if (savedIds.isEmpty) return base;
    final byId = {for (final g in base) g.id: g};
    final out = <_HomeGenreCardSpec>[];
    for (final id in savedIds) {
      final g = byId.remove(id);
      if (g != null) out.add(g);
    }
    out.addAll(byId.values);
    return out;
  }

  Future<void> _swapMoving(int delta) async {
    final movingId = _movingGenreId;
    if (movingId == null) return;
    final list = List<_HomeGenreCardSpec>.from(_orderedGenres());
    final idx = list.indexWhere((g) => g.id == movingId);
    if (idx < 0) return;
    final nextIdx = (idx + delta).clamp(0, list.length - 1);
    if (nextIdx == idx) return;
    final item = list.removeAt(idx);
    list.insert(nextIdx, item);
    await FloxHomeLayoutStore.instance.setGenreOrder(
      list.map((g) => g.id).toList(),
    );
    if (!mounted) return;
    setState(() {});
    WidgetsBinding.instance.addPostFrameCallback((_) {
      final node = _tileNodes[movingId];
      if (mounted &&
          node != null &&
          node.context != null &&
          node.canRequestFocus) {
        node.requestFocus();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: Listenable.merge([
        FloxHomeLayoutStore.instance,
        ParentalControlService.instance.isAdultUnlockedNotifier,
        FloxProfileStorage.activeProfileNotifier,
      ]),
      builder: (context, _) {
        final genres = _orderedGenres();
        final isMovingAny = _movingGenreId != null;

        return Padding(
          padding: const EdgeInsets.only(top: 18),
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.symmetric(horizontal: 44),
                  child: Row(
                    children: [
                      GestureDetector(
                        onLongPress: widget.onHeaderReorderRequested,
                        child: const Text(
                          'Browse By Genre',
                          style: TextStyle(
                            fontSize: FloxTypography.sectionHeaderSize,
                            fontWeight: FontWeight.w800,
                            color: Colors.white,
                          ),
                        ),
                      ),
                      if (isMovingAny) ...[
                        const SizedBox(width: 12),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 10,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xFFF59E0B)
                                .withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: const Color(0xFFF59E0B),
                            ),
                          ),
                          child: const Text(
                            '◄ MOVE MODE ► Press Left/Right to move • Select to place',
                            style: TextStyle(
                              color: Color(0xFFFDE68A),
                              fontSize: FloxTypography.badgeSize,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ] else ...[
                        const SizedBox(width: 10),
                        Text(
                          'Hold Select to reorder',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.36),
                            fontSize: FloxTypography.badgeSize,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                const SizedBox(height: 6),
                SizedBox(
                  height: 154,
                  child: ListView.separated(
                    clipBehavior: Clip.none,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 44,
                      vertical: 14,
                    ),
                    scrollDirection: Axis.horizontal,
                    itemCount: genres.length,
                    separatorBuilder: (_, _) => const SizedBox(width: 14),
                    itemBuilder: (context, index) {
                      final genre = genres[index];
                      final backdropUrl =
                          widget.backdropsByGenre[genre.id] ?? '';
                      final isMovingThis = _movingGenreId == genre.id;
                      final node =
                          index == 0 && widget.firstCardFocusNode != null
                              ? widget.firstCardFocusNode!
                              : _tileNodes.putIfAbsent(
                                  genre.id,
                                  () => FocusNode(
                                    debugLabel: 'home_genre_${genre.id}',
                                  ),
                                );

                      return FloxTvFocusable(
                        focusNode: node,
                        borderRadius: BorderRadius.circular(14),
                        scaleOnFocus: isMovingThis ? 1.07 : 1.05,
                        onFocusChange: (f) {
                          if (f) widget.onItemFocused?.call(index);
                        },
                        onLongPress: () => setState(() {
                          _movingGenreId = isMovingThis ? null : genre.id;
                        }),
                        onKeyEvent: (_, event) {
                          if (event is! KeyDownEvent &&
                              event is! KeyRepeatEvent) {
                            return KeyEventResult.ignored;
                          }
                          if (isTvBackKey(event.logicalKey) && isMovingThis) {
                            setState(() => _movingGenreId = null);
                            return KeyEventResult.handled;
                          }
                          if (event.logicalKey ==
                              LogicalKeyboardKey.arrowLeft) {
                            if (isMovingThis) {
                              unawaited(_swapMoving(-1));
                              return KeyEventResult.handled;
                            }
                            if (index == 0 &&
                                widget.onMoveLeftFromFirst != null) {
                              widget.onMoveLeftFromFirst!();
                              return KeyEventResult.handled;
                            }
                          }
                          if (event.logicalKey ==
                                  LogicalKeyboardKey.arrowRight &&
                              isMovingThis) {
                            unawaited(_swapMoving(1));
                            return KeyEventResult.handled;
                          }
                          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                            if (isMovingThis) return KeyEventResult.handled;
                            if (widget.onMoveUp != null) {
                              widget.onMoveUp!();
                              return KeyEventResult.handled;
                            }
                          }
                          if (event.logicalKey ==
                              LogicalKeyboardKey.arrowDown) {
                            if (isMovingThis) return KeyEventResult.handled;
                            if (widget.onMoveDown != null) {
                              widget.onMoveDown!();
                              return KeyEventResult.handled;
                            }
                          }
                          return KeyEventResult.ignored;
                        },
                        onTap: () async {
                          if (isMovingThis) {
                            setState(() => _movingGenreId = null);
                            return;
                          }
                          if (FloxRatingsFilterChip.isGenreNameLocked(
                            genre.label,
                          )) {
                            final ok =
                                await FloxRatingsFilterChip.ensureGenreUnlocked(
                              context,
                              genre.label,
                            );
                            if (!ok || !mounted) return;
                          }
                          widget.onSelectGenre(genre.id);
                        },
                        builder: (_, focused) {
                          final borderColor = isMovingThis
                              ? const Color(0xFFF59E0B)
                              : (focused
                                  ? _cyanFocus
                                  : const Color(0xFF262A36));
                          final fallbackTile = Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topLeft,
                                end: Alignment.bottomRight,
                                colors: [
                                  genre.accentColor.withValues(alpha: 0.45),
                                  const Color(0xFF141824),
                                  const Color(0xFF090B10),
                                ],
                              ),
                            ),
                          );

                          return SizedBox(
                            width: 224,
                            child: AspectRatio(
                              aspectRatio: 16 / 9,
                              child: AnimatedContainer(
                                duration: const Duration(milliseconds: 120),
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(
                                    color: borderColor,
                                    width: (focused || isMovingThis) ? 2.5 : 1.2,
                                  ),
                                  boxShadow: (focused || isMovingThis)
                                      ? [
                                          BoxShadow(
                                            color: (isMovingThis
                                                    ? const Color(0xFFF59E0B)
                                                    : _cyanFocus)
                                                .withValues(alpha: 0.48),
                                            blurRadius: 18,
                                            spreadRadius: 1.5,
                                          ),
                                        ]
                                      : null,
                                ),
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(12),
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (backdropUrl.isNotEmpty)
                                        FloxBannerArtwork(
                                          primaryUrl: backdropUrl.replaceFirst(
                                            '/t/p/w780/',
                                            '/t/p/w500/',
                                          ),
                                          fit: BoxFit.cover,
                                          cacheWidth: 500,
                                          emptyFallback: fallbackTile,
                                        )
                                      else
                                        fallbackTile,
                                      Container(
                                        decoration: const BoxDecoration(
                                          gradient: LinearGradient(
                                            begin: Alignment.topCenter,
                                            end: Alignment.bottomCenter,
                                            stops: [0.50, 0.78, 1.0],
                                            colors: [
                                              Colors.transparent,
                                              Color(0x73090B10),
                                              Color(0xE0090B10),
                                            ],
                                          ),
                                        ),
                                      ),
                                      Padding(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 14,
                                          vertical: 12,
                                        ),
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          mainAxisAlignment:
                                              MainAxisAlignment.spaceBetween,
                                          children: [
                                            Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Container(
                                                  padding:
                                                      const EdgeInsets.all(6),
                                                  decoration: BoxDecoration(
                                                    color:
                                                        const Color(0xB8090B10),
                                                    borderRadius:
                                                        BorderRadius.circular(
                                                            8),
                                                    border: Border.all(
                                                      color: focused
                                                          ? _cyanFocus
                                                              .withValues(
                                                              alpha: 0.7,
                                                            )
                                                          : Colors.white
                                                              .withValues(
                                                              alpha: 0.16,
                                                            ),
                                                    ),
                                                  ),
                                                  child: Icon(
                                                    genre.icon,
                                                    size: 16,
                                                    color: focused
                                                        ? _cyanFocus
                                                        : Colors.white,
                                                  ),
                                                ),
                                                if (FloxRatingsFilterChip
                                                    .isGenreNameLocked(
                                                        genre.label)) ...[
                                                  const SizedBox(width: 6),
                                                  Container(
                                                    padding:
                                                        const EdgeInsets.all(4),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                          0xB8090B10),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              6),
                                                      border: Border.all(
                                                        color: const Color(
                                                                0xFFFBBF24)
                                                            .withValues(
                                                                alpha: 0.7),
                                                      ),
                                                    ),
                                                    child: const Icon(
                                                      Icons
                                                          .lock_outline_rounded,
                                                      size: 12,
                                                      color: Color(0xFFFBBF24),
                                                    ),
                                                  ),
                                                ],
                                              ],
                                            ),
                                            Text(
                                              genre.label,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 16,
                                                fontWeight: FontWeight.w800,
                                                letterSpacing: 0.2,
                                                shadows: [
                                                  Shadow(
                                                    color: Color(0xDD000000),
                                                    blurRadius: 8,
                                                    offset: Offset(0, 1),
                                                  ),
                                                ],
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
                          );
                        },
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}