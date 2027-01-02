import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' show ImageFilter;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'package:webview_flutter/webview_flutter.dart';
import 'flox_typography.dart';
import 'iptv_service.dart';
import 'iptv_settings_panel.dart' show showStalkerDiagnosticModal;
import 'navigation/tv_back_handler.dart';
import 'profile_storage.dart';
import 'services/content_rating_service.dart';
import 'services/media_taxonomy.dart';
import 'services/om_ai_profile_memory.dart';
import 'services/parental_control_service.dart';
import 'services/stalker_portal_client.dart';
import 'services/trailer_service.dart';
import 'settings_screen.dart';
import 'settings_theme_store.dart';
import 'tv_focus.dart';
import 'vod_details_screen.dart';
import 'widgets/tv_click_to_edit_field.dart';
import 'widgets/flox_poster_artwork.dart';
import 'widgets/flox_quick_filter_chips.dart';
import 'widgets/flox_slanted_ui.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';

export 'vod_details_screen.dart';

enum _BrowserZone { header, sidebar, modeToggle, filters, grid }

/// OmiaTV 2-Column VOD Hub (`All` | `Movies` | `Series`):
/// - Column 1: Unified collapsible language/region category accordion combining Movies & Series
/// - Column 2: Compact top VOD header bar (Back, Search, All, Recent, Favorites, Refresh,
///   Language, Rating), `All` | `Movies` | `Series` toggle pill, filter bar,
///   and stacked 16:9 widescreen poster rows with muted inline trailer preview (lazy per-category
///   Xtream hydration locked exclusively to the primary/pinned PrimeReserve profile).
class FloxVodScreen extends StatefulWidget {
  final String initialKind; // 'all' | 'movie' | 'series'
  final VoidCallback? onBack;

  const FloxVodScreen({
    super.key,
    this.initialKind = 'all',
    this.onBack,
  });

  @override
  State<FloxVodScreen> createState() => _FloxVodScreenState();
}

class _VodCategoryRef {
  final String id;
  final String name;
  final String kind; // 'movie' | 'series'
  final int count;
  final IptvPlaylistSource? source;

  const _VodCategoryRef({
    required this.id,
    required this.name,
    required this.kind,
    this.count = 0,
    this.source,
  });

  String get uniqueKey =>
      source != null ? '${source!.id}::$kind::$name' : '$kind::$name';
  bool get isSeries => kind == 'series';
}

class _SmartVodBucket {
  final String key; // '__SMART__:<PARENT>::<bucketId>'
  final String parentKey; // 'HINDI' | 'ENGLISH'
  final String bucketId; // 'all' | 'latest' | '4k' | 'classics' | 'series'
  final String label;
  final List<FloxVodItem> items;
  final bool isSeriesBucket;

  const _SmartVodBucket({
    required this.key,
    required this.parentKey,
    required this.bucketId,
    required this.label,
    required this.items,
    this.isSeriesBucket = false,
  });
}

class _FloxVodScreenState extends State<FloxVodScreen> {
  static const Color _accentCyan = kFloxTvAccent;
  static const Color _accentPink = Color(0xFFFF4D8D);
  static const Color _bgDark = Color(0xFF060B14);
  static const Color _accordionDark = Color(0xFF0C1424);

  static const int _gridColumns = 3;
  static const double _sidebarRowHeight = 46.0;
  static const double _carouselCardWidth = 300.0;
  static const double _carouselCardHeight = 169.0;
  static const double _carouselCardGap = 14.0;
  static const double _carouselCardExtent = _carouselCardWidth + _carouselCardGap;
  static const double _carouselRowHeight = 228.0;
  static const Duration _inlineTrailerDwell = Duration(milliseconds: 1500);
  static const int _headerItemCount = 9; // Back, Search, All, Provider, Recent, Fav, Refresh, Lang, Rating
  static const int _filterChipCountBase = 8; // Sort, Genre, Year, Reset, Ratings, Adult (18+), Text, Hidden
  static const int _maxConcurrentLazyFetches = 3;

  static const List<String> _languageGroupOrder = [
    'ENGLISH',
    'HINDI',
    'SOUTH INDIAN',
    'URDU',
    'PUNJABI',
    'BENGALI',
    'MARATHI',
    'GUJARATI',
    'KANNADA',
    'MALAYALAM',
    'TELUGU',
    'TAMIL',
    'SINHALA',
    'MULTI-LANG',
    'FRENCH',
    'SPANISH',
    'Other',
  ];

  static const List<String> _smartBucketParentGroups = ['HINDI', 'ENGLISH'];
  static final RegExp _smart4kRegex = RegExp(
    r'(?<![a-z0-9])(?:4k|uhd|2160p?)(?![a-z0-9])',
    caseSensitive: false,
  );
  static final RegExp _smartYearInDateRegex = RegExp(r'\b(19\d{2}|20\d{2})\b');
  static final RegExp _smartYearInNameRegex = RegExp(
    r'[\(\[\s\-](19\d{2}|20[0-2]\d)(?:[\)\]\s\-]|$)',
  );

  static const List<({String id, String label})> _sortOptions = [
    (id: 'recent', label: 'Recently added'),
    (id: 'title_asc', label: 'Title A–Z'),
    (id: 'title_desc', label: 'Title Z–A'),
    (id: 'rating_desc', label: 'Rating High → Low'),
    (id: 'year_desc', label: 'Year Newest → Oldest'),
  ];

  static const List<String> _yearOptions = [
    'All',
    '2026',
    '2025',
    '2024',
    '2023',
    '2022',
    '2021',
    '2020',
    '2010s',
    '2000s',
    'Classic',
  ];

  static const List<String> _languageOptions = [
    'All',
    'Hindi',
    'English',
    'Telugu',
    'Tamil',
    'Malayalam',
    'Kannada',
    'Punjabi',
    'Urdu',
    'Bengali',
    'Marathi',
    'Gujarati',
    'Sinhala',
    'Spanish',
    'Korean',
    'Japanese',
    'French',
    'Arabic',
  ];

  static const List<String> _ratingFilterOptions = [
    'All',
    '8+ ★',
    '7+ ★',
    '6+ ★',
    'U / PG',
    'UA',
    '18+',
    'Unrated',
  ];

  late String _kind; // 'all' | 'movie' | 'series'
  String _filterMode = 'all'; // 'all' | 'recent' | 'favorites' | 'hidden'
  String _selectedGroup = 'All'; // 'All' | '__GROUP__:<LANG>' | '<kind>::<exact category name>'
  bool _expandGridView = false; // true when user taps 'View All →' on a category row
  String _sortBy = 'recent';
  String _selectedGenre = 'All';
  String _selectedYear = 'All';
  double _minRating = 0.0;
  String _selectedRatingFilter = 'All';
  String _selectedLanguage = 'All';
  bool _adultOnly = false;
  String _searchQuery = '';
  bool _showSearchBar = false;

  // Primary VOD profile (Xtream like PrimeReserve OR unified Stalker like primeHub)
  static const String _prefSelectedProviderKey = 'flox_vod_selected_provider_v1';
  IptvPlaylistSource? _primeProfile;
  String _activeSourceName = '';
  bool _allProvidersMode = false;
  String? _selectedProviderId;
  bool _providerPrefLoaded = false;
  int _providerRequestId = 0;
  bool get _isUnifiedStalker =>
      _primeProfile != null &&
      FloxIptvDatabase.isStalkerSource(_primeProfile!) &&
      _cachedSeriesCount == 0 &&
      !_allCategories.any((c) => c.kind == 'series');
  List<_VodCategoryRef> _allCategories = const [];
  final Map<String, int> _itemCountByKey = {};
  bool _isRefreshingCategories = false;
  String _statusText = 'Loading cache...';
  String? _stalkerChallengeUrl;
  String? _stalkerErrorText;
  final FocusNode _verifyBrowserFocusNode =
      FocusNode(debugLabel: 'vod_verify_browser');

  // Lazy per-category fetch queue (max 3 concurrent so single-connection IPTV stays happy)
  int _activeLazyFetches = 0;
  final List<({_VodCategoryRef cat, int seq, bool force})> _lazyQueue = [];
  final Set<String> _carouselLoading = <String>{};
  final Set<String> _carouselQueued = <String>{};
  final Set<String> _carouselFailed = <String>{};
  final Map<String, String> _carouselErrors = {};
  final Map<String, List<FloxVodItem>> _carouselItemsCache = {};
  final Map<int, ScrollController> _carouselRowScrolls = {};

  // Muted inline trailer dwell preview (native platforms only)
  Timer? _trailerDwellTimer;
  int _trailerRequestToken = 0;
  VideoPlayerController? _inlineTrailerController;
  String? _inlineTrailerTargetKey;
  bool _inlineTrailerReady = false;

  // Deterministic D-pad Focus Zone + Index state machine — top-first landing on "All"
  _BrowserZone _zone = _BrowserZone.sidebar;
  int _focusedHeaderIndex = 2; // 2 = All
  int _selectedSidebarIndex = 0; // 0 = All
  int _focusedSidebarIndex = 0;
  int _focusedModeIndex = 0; // 0 = All, 1 = Movies, 2 = Series
  int _focusedFilterIndex = 0;
  int _focusedGridIndex = 0;
  int _focusedCarouselRow = 0;
  int _focusedCarouselCol = 0;
  bool _focusedCarouselViewAll = false;
  bool _isEditingSearch = false;
  bool _isPopping = false;
  double _gridViewportWidth = 0.0;
  int _loadSeq = 0;

  List<_VodCategoryRef> _groups = const [];
  List<_VodAccordionEntry> _accordionEntries = const [];
  final Set<String> _expandedGroups = <String>{};
  final Map<String, List<_VodCategoryRef>> _groupChildrenMap = {};

  // Client-side smart sub-buckets derived strictly from cached/fetched PrimeReserve items.
  final Map<String, Map<String, FloxVodItem>> _smartSourceItemsByGroup = {};
  final Map<String, List<_SmartVodBucket>> _smartBucketsByGroup = {};
  final Map<String, _SmartVodBucket> _smartBucketByKey = {};
  int _smartHydrateSeq = 0;

  List<FloxVodItem> _items = const [];
  int _totalCount = 0;
  int _cachedMovieCount = 0;
  int _cachedSeriesCount = 0;
  bool _loading = true;
  bool _loadingMore = false;
  String _focusedItemKey = '';
  Set<String> _favoriteIds = const {};

  final TextEditingController _searchCtrl = TextEditingController();
  final ScrollController _sidebarScroll = ScrollController();
  final ScrollController _gridScroll = ScrollController();
  final ScrollController _carouselVerticalScroll = ScrollController();
  final List<GlobalKey> _headerItemKeys =
      List<GlobalKey>.generate(_headerItemCount, (_) => GlobalKey());
  final FocusNode _rootFocus = FocusNode(debugLabel: 'flox_vod_root');
  final FocusNode _omAiFocusNode = FocusNode(debugLabel: 'flox_vod_om_ai');
  final FocusNode _avatarFocusNode = FocusNode(debugLabel: 'flox_vod_avatar');
  final FocusNode _searchFocusNode = FocusNode(
    debugLabel: 'flox_vod_search_input',
    canRequestFocus: false,
  );

  bool get _hasBackToRowsChip => _expandGridView || _selectedGroup != 'All' || _filterMode != 'all';
  int get _activeFilterChipCount =>
      _hasBackToRowsChip ? _filterChipCountBase + 1 : _filterChipCountBase;
  int get _sidebarCount => _accordionEntries.length;

  /// Maps any raw provider category name into one of the canonical parent
  /// language/region groups (`ENGLISH`, `HINDI`, `SOUTH INDIAN`, `URDU`,
  /// `PUNJABI`, `BENGALI`, `MARATHI`, `GUJARATI`, `KANNADA`, `MALAYALAM`,
  /// `TELUGU`, `TAMIL`, `SINHALA`, `MULTI-LANG`, `FRENCH`, `SPANISH`, or
  /// `Other`).
  static String _classifyLanguageGroup(String rawName) {
    final clean = rawName.trim();
    if (clean.isEmpty) return 'Other';

    final rawLower = clean.toLowerCase();

    // Multi-language and South Indian aggregate categories before token scans.
    if (rawLower.contains('multi-lang') ||
        rawLower.contains('multi lang') ||
        rawLower.contains('multilang') ||
        rawLower.contains('multi-audio') ||
        rawLower.contains('multi audio')) {
      return 'MULTI-LANG';
    }
    if ((rawLower.contains('south indian') || rawLower.contains('south india')) &&
        !rawLower.contains('hindi dub') &&
        !rawLower.contains('dubbed hindi') &&
        !rawLower.contains('hin dub')) {
      return 'SOUTH INDIAN';
    }

    final hasIndiaPrefix = RegExp(
      r'^(?:(?:VOD|SRS|SERIES|MOVIES?|4K|UHD|FHD|HD)\s*(?:\||:|—|–|-|/|\s)+)?(?:IN|IND|INDIA|INDIAN|BOLLYWOOD|BWOOD|DESI)\b',
      caseSensitive: false,
    ).hasMatch(clean);

    // Strip leading catalog noise tags like "VOD |", "SRS |", "IN |", "IND -".
    final leadingNoise = RegExp(
      r'^(?:VOD|SRS|SERIES|MOVIES?|4K|UHD|FHD|HD|IN|IND|INDIA)\s*(?:\||:|—|–|-|/)\s*',
      caseSensitive: false,
    );
    var stripped = clean;
    for (int i = 0; i < 3; i++) {
      final next = stripped.replaceFirst(leadingNoise, '').trim();
      if (next.isEmpty || next == stripped) break;
      stripped = next;
    }

    final lower = stripped.toLowerCase();
    final tokens = lower
        .split(RegExp(r'[^a-z0-9]+'))
        .where((t) => t.isNotEmpty)
        .toList();
    final firstToken = tokens.isNotEmpty ? tokens.first : '';
    final tokenSet = tokens.toSet();

    // Check explicit prefix / exact language tokens first so e.g.
    // "HINDI | DUBBED ENGLISH" groups under HINDI rather than ENGLISH.
    String? matchToken(String t) {
      switch (t) {
        case 'english':
        case 'eng':
        case 'en':
        case 'hollywood':
        case 'hwood':
        case 'usa':
        case 'uk':
        case 'british':
        case 'american':
        case 'western':
          return 'ENGLISH';
        case 'hindi':
        case 'hin':
        case 'hi':
        case 'bollywood':
        case 'bwood':
        case 'desi':
          return 'HINDI';
        case 'urdu':
        case 'pakistan':
        case 'pakistani':
        case 'pak':
        case 'lollywood':
          return 'URDU';
        case 'punjabi':
        case 'panjabi':
        case 'punj':
        case 'pun':
        case 'pjb':
        case 'pollywood':
          return 'PUNJABI';
        case 'bengali':
        case 'bangali':
        case 'bangla':
        case 'beng':
        case 'ben':
        case 'tollybangla':
        case 'kolkata':
          return 'BENGALI';
        case 'marathi':
        case 'mar':
        case 'maharashtra':
          return 'MARATHI';
        case 'gujarati':
        case 'gujarathi':
        case 'gujrat':
        case 'gujarat':
        case 'guj':
        case 'gujju':
          return 'GUJARATI';
        case 'kannada':
        case 'kanada':
        case 'kan':
        case 'knd':
        case 'sandalwood':
          return 'KANNADA';
        case 'malayalam':
        case 'malyalam':
        case 'mal':
        case 'mlm':
        case 'mollywood':
        case 'kerala':
          return 'MALAYALAM';
        case 'telugu':
        case 'telgu':
        case 'tel':
        case 'tollywood':
        case 'andhra':
          return 'TELUGU';
        case 'tamil':
        case 'tam':
        case 'kollywood':
        case 'chennai':
          return 'TAMIL';
        case 'sinhala':
        case 'sinhalese':
        case 'sin':
        case 'srilanka':
        case 'srilankan':
          return 'SINHALA';
        case 'french':
        case 'francais':
        case 'français':
        case 'fre':
        case 'fra':
        case 'fr':
          return 'FRENCH';
        case 'spanish':
        case 'espanol':
        case 'español':
        case 'latino':
        case 'castellano':
        case 'spa':
        case 'es':
          return 'SPANISH';
        default:
          return null;
      }
    }

    final firstMatch = matchToken(firstToken);
    if (firstMatch != null) return firstMatch;

    // Multi-word phrase checks before generic fallback.
    if (rawLower.contains('sri lanka') || rawLower.contains('sinhalese')) {
      return 'SINHALA';
    }
    if (rawLower.contains('hindi dub') ||
        rawLower.contains('south dub') ||
        rawLower.contains('south indian dub') ||
        rawLower.contains('dubbed hindi') ||
        rawLower.contains('hin dub') ||
        rawLower.contains('bollywood')) {
      return 'HINDI';
    }

    // Secondary scan for language names / codes anywhere in the category label.
    const fullWordMap = <(String, String)>[
      ('malayalam', 'MALAYALAM'),
      ('malyalam', 'MALAYALAM'),
      ('mollywood', 'MALAYALAM'),
      ('telugu', 'TELUGU'),
      ('telgu', 'TELUGU'),
      ('tollywood', 'TELUGU'),
      ('tamil', 'TAMIL'),
      ('kollywood', 'TAMIL'),
      ('kannada', 'KANNADA'),
      ('kanada', 'KANNADA'),
      ('sandalwood', 'KANNADA'),
      ('bengali', 'BENGALI'),
      ('bangali', 'BENGALI'),
      ('bangla', 'BENGALI'),
      ('beng', 'BENGALI'),
      ('punjabi', 'PUNJABI'),
      ('panjabi', 'PUNJABI'),
      ('pollywood', 'PUNJABI'),
      ('punj', 'PUNJABI'),
      ('marathi', 'MARATHI'),
      ('gujarati', 'GUJARATI'),
      ('gujarathi', 'GUJARATI'),
      ('gujrat', 'GUJARATI'),
      ('gujju', 'GUJARATI'),
      ('sinhala', 'SINHALA'),
      ('sinhalese', 'SINHALA'),
      ('urdu', 'URDU'),
      ('pakistan', 'URDU'),
      ('pakistani', 'URDU'),
      ('lollywood', 'URDU'),
      ('hindi', 'HINDI'),
      ('hin', 'HINDI'),
      ('bollywood', 'HINDI'),
      ('bwood', 'HINDI'),
      ('desi', 'HINDI'),
      ('english', 'ENGLISH'),
      ('hollywood', 'ENGLISH'),
      ('hwood', 'ENGLISH'),
      ('french', 'FRENCH'),
      ('francais', 'FRENCH'),
      ('français', 'FRENCH'),
      ('spanish', 'SPANISH'),
      ('espanol', 'SPANISH'),
      ('español', 'SPANISH'),
      ('latino', 'SPANISH'),
      ('castellano', 'SPANISH'),
    ];
    for (final (word, group) in fullWordMap) {
      if (tokenSet.contains(word)) return group;
    }

    // Substring fallback for concatenated provider tags (e.g. "HINDI4K", "ENG-UHD").
    for (final (word, group) in fullWordMap) {
      if (word.length >= 4 && lower.contains(word)) return group;
    }

    // Fallback: categories prefixed with IND/INDIA/IN (e.g. "IND | NETFLIX",
    // "IN | AMAZON PRIME", "INDIA 4K UHD", "IN | UPCOMING") belong under HINDI
    // unless another specific language matched above.
    if (hasIndiaPrefix) return 'HINDI';

    return 'Other';
  }

  static bool _isAdultCategory(String name) {
    final upper = name.toUpperCase();
    return upper.contains('(18+)') ||
        upper.contains('18+') ||
        upper.contains('ADULT') ||
        upper.contains('XXX') ||
        ParentalControlService.instance.isAdultIptvText(name);
  }

  List<_VodCategoryRef> _visibleCategoriesForKind(
    List<_VodCategoryRef> all,
    String kind, {
    required bool includeAdultLocked,
  }) {
    final out = <_VodCategoryRef>[];
    for (final c in all) {
      if (kind != 'all' && c.kind != kind) continue;
      if (!includeAdultLocked &&
          !ParentalControlService.instance.isAdultUnlocked &&
          _isAdultCategory(c.name)) {
        continue;
      }
      out.add(c);
    }
    return out;
  }

  _VodCategoryRef? _findCategoryByKey(String key) {
    for (final c in _allCategories) {
      if (c.uniqueKey == key) return c;
    }
    for (final c in _groups) {
      if (c.uniqueKey == key) return c;
    }
    return null;
  }

  static int? _extractSmartYear(FloxVodItem item) {
    final fromDate = _smartYearInDateRegex.firstMatch(item.releaseDate);
    if (fromDate != null) {
      return int.tryParse(fromDate.group(1)!);
    }
    final fromName = _smartYearInNameRegex.firstMatch(item.name);
    if (fromName != null) {
      return int.tryParse(fromName.group(1)!);
    }
    return null;
  }

  static bool _isSmart4kItem(FloxVodItem item) =>
      _smart4kRegex.hasMatch(item.name);

  static bool _isHindiSeriesItem(FloxVodItem item) {
    if (item.isSeries) return true;
    final grp = item.group.toUpperCase();
    return grp.contains('SRS | INDIAN') || grp.contains('SRS|INDIAN');
  }

  bool _ingestSmartSourceItems(String parentKey, Iterable<FloxVodItem> items) {
    if (!_smartBucketParentGroups.contains(parentKey)) return false;
    final target = _smartSourceItemsByGroup.putIfAbsent(
      parentKey,
      () => <String, FloxVodItem>{},
    );
    var changed = false;
    for (final it in items) {
      final k = '${it.kind}::${it.id}';
      final prev = target[k];
      if (prev == null) {
        target[k] = it;
        changed = true;
      } else if (prev.addedTs == 0 && it.addedTs > 0 ||
          prev.releaseDate.isEmpty && it.releaseDate.isNotEmpty) {
        target[k] = it;
        changed = true;
      }
    }
    return changed;
  }

  List<FloxVodItem> _sortSmartItemsByNewest(List<FloxVodItem> items) {
    final copy = List<FloxVodItem>.of(items);
    copy.sort((a, b) {
      final ya = _extractSmartYear(a) ?? 0;
      final yb = _extractSmartYear(b) ?? 0;
      final yCmp = yb.compareTo(ya);
      if (yCmp != 0) return yCmp;
      final tCmp = b.addedTs.compareTo(a.addedTs);
      if (tCmp != 0) return tCmp;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return copy;
  }

  String _smartBucketSignature() {
    final parts = <String>[];
    for (final p in _smartBucketParentGroups) {
      final list = _smartBucketsByGroup[p];
      if (list == null || list.isEmpty) continue;
      for (final b in list) {
        parts.add('${b.key}:${b.items.length}');
      }
    }
    return parts.join('|');
  }

  bool _recomputeSmartBuckets() {
    final prevSig = _smartBucketSignature();
    final includeAdultLocked = !ParentalControlService.instance.isKidProfile;
    final unlockAdult = ParentalControlService.instance.isAdultUnlocked;

    _smartBucketsByGroup.clear();
    _smartBucketByKey.clear();

    for (final parentKey in _smartBucketParentGroups) {
      final poolMap = _smartSourceItemsByGroup[parentKey];
      if (poolMap == null || poolMap.isEmpty) continue;

      final pool = poolMap.values.where((item) {
        if (_kind != 'all' && item.kind != _kind) return false;
        if (!includeAdultLocked && !unlockAdult && _isAdultCategory(item.group)) {
          return false;
        }
        if (item.isHidden) return false;
        return true;
      }).toList();

      if (pool.isEmpty) continue;

      // Latest / Upcoming: year >= 2025 OR among the newest added timestamps.
      final withAddedTs = pool.where((it) => it.addedTs > 0).toList()
        ..sort((a, b) => b.addedTs.compareTo(a.addedTs));
      final newestCutoffTs = withAddedTs.isNotEmpty
          ? withAddedTs[math.min(39, withAddedTs.length - 1)].addedTs
          : 0;

      final latest = _sortSmartItemsByNewest(
        pool.where((it) {
          final year = _extractSmartYear(it);
          if (year != null && year >= 2025) return true;
          if (newestCutoffTs > 0 && it.addedTs >= newestCutoffTs) return true;
          return false;
        }).toList(),
      );

      final uhd4k = pool.where(_isSmart4kItem).toList();
      final classics = pool.where((it) {
        final year = _extractSmartYear(it);
        return year != null && year >= 1900 && year < 2005;
      }).toList();
      final seriesOnly = pool.where((it) {
        return parentKey == 'HINDI' ? _isHindiSeriesItem(it) : it.isSeries;
      }).toList();

      final isHindi = parentKey == 'HINDI';
      final prefix = isHindi ? 'Hindi' : 'English';
      final candidates = <_SmartVodBucket>[
        _SmartVodBucket(
          key: '__SMART__:$parentKey::all',
          parentKey: parentKey,
          bucketId: 'all',
          label: isHindi ? 'All Hindi' : 'All English',
          items: pool,
        ),
        _SmartVodBucket(
          key: '__SMART__:$parentKey::latest',
          parentKey: parentKey,
          bucketId: 'latest',
          label: '$prefix — Latest / Upcoming',
          items: latest,
        ),
        _SmartVodBucket(
          key: '__SMART__:$parentKey::4k',
          parentKey: parentKey,
          bucketId: '4k',
          label: '$prefix — 4K / UHD',
          items: uhd4k,
        ),
        _SmartVodBucket(
          key: '__SMART__:$parentKey::classics',
          parentKey: parentKey,
          bucketId: 'classics',
          label: '$prefix — Classics / Old Collection',
          items: classics,
        ),
        _SmartVodBucket(
          key: '__SMART__:$parentKey::series',
          parentKey: parentKey,
          bucketId: 'series',
          label: isHindi ? 'Hindi — Web Series & Serials' : 'English — Series',
          items: seriesOnly,
          isSeriesBucket: true,
        ),
      ];

      final nonEmpty = candidates.where((b) => b.items.isNotEmpty).toList();
      if (nonEmpty.isNotEmpty) {
        _smartBucketsByGroup[parentKey] = nonEmpty;
        for (final b in nonEmpty) {
          _smartBucketByKey[b.key] = b;
        }
      }
    }

    final nextSig = _smartBucketSignature();
    if (prevSig != nextSig) {
      final hSummary = (_smartBucketsByGroup['HINDI'] ?? const [])
          .map((b) => '${b.bucketId}=${b.items.length}')
          .join(', ');
      final eSummary = (_smartBucketsByGroup['ENGLISH'] ?? const [])
          .map((b) => '${b.bucketId}=${b.items.length}')
          .join(', ');
      debugPrint('[VODSmart] HINDI: [$hSummary] | ENGLISH: [$eSummary]');
    }
    return prevSig != nextSig;
  }

  Future<void> _hydrateSmartBucketsFromCache({
    required int seq,
    int? requestId,
  }) async {
    final reqId = requestId ?? _providerRequestId;
    final profile = _primeProfile;
    if (profile == null && !_allProvidersMode) return;
    final hydrateId = ++_smartHydrateSeq;
    final db = FloxIptvDatabase.instance;

    // 1. Fold in anything already loaded in memory (zero IO, zero network).
    for (final entry in _carouselItemsCache.entries) {
      final parts = entry.key.split('::');
      if (parts.length < 4) continue;
      final catName = parts.sublist(3).join('::');
      final parentKey = _classifyLanguageGroup(catName);
      if (_smartBucketParentGroups.contains(parentKey)) {
        _ingestSmartSourceItems(parentKey, entry.value);
      }
    }

    // 2. Read already-cached local SQLite/disk items for HINDI & ENGLISH only.
    final includeAdultLocked = !ParentalControlService.instance.isKidProfile;
    final targetCats = <_VodCategoryRef>[];
    for (final c in _allCategories) {
      if (!includeAdultLocked &&
          !ParentalControlService.instance.isAdultUnlocked &&
          _isAdultCategory(c.name)) {
        continue;
      }
      final parentKey = _classifyLanguageGroup(c.name);
      if (_smartBucketParentGroups.contains(parentKey)) {
        targetCats.add(c);
      }
    }

    for (final cat in targetCats) {
      if (!mounted ||
          seq != _loadSeq ||
          reqId != _providerRequestId ||
          hydrateId != _smartHydrateSeq) {
        return;
      }
      final parentKey = _classifyLanguageGroup(cat.name);
      final catProfile = cat.source ?? profile;
      try {
        List<FloxVodItem> cached = const [];
        if (catProfile != null && cat.id.isNotEmpty) {
          cached = await db.getCachedVodCategoryItems(
            catProfile,
            kind: cat.kind,
            categoryId: cat.id,
            categoryName: cat.name,
            sortBy: 'recent',
            limit: 1000,
          );
        } else {
          final local = await db.queryVodItems(
            kind: cat.kind,
            group: cat.name,
            sourceName: catProfile?.name ?? _activeSourceName,
            sortBy: 'recent',
            limit: 1000,
            offset: 0,
          );
          cached = local.items;
        }
        if (cached.isNotEmpty) {
          _ingestSmartSourceItems(parentKey, cached);
        }
      } catch (_) {}
    }

    if (!mounted ||
        seq != _loadSeq ||
        reqId != _providerRequestId ||
        hydrateId != _smartHydrateSeq) {
      return;
    }
    final changed = _recomputeSmartBuckets();
    if (changed) {
      setState(() {
        _rebuildAccordionEntries();
      });
      if (_selectedGroup.startsWith('__SMART__:')) {
        if (!_smartBucketByKey.containsKey(_selectedGroup)) {
          setState(() => _selectedGroup = 'All');
        }
        unawaited(_reloadItems(resetOffset: false, seq: seq));
      }
    }
  }

  void _rebuildAccordionEntries() {
    final prevSelectedQuery = (_selectedSidebarIndex >= 0 &&
            _selectedSidebarIndex < _accordionEntries.length)
        ? _accordionEntries[_selectedSidebarIndex].groupQuery
        : null;
    final prevFocusedQuery = (_focusedSidebarIndex >= 0 &&
            _focusedSidebarIndex < _accordionEntries.length)
        ? _accordionEntries[_focusedSidebarIndex].groupQuery
        : null;

    final buckets = <String, List<_VodCategoryRef>>{};
    for (final g in _groups) {
      final parentKey = _classifyLanguageGroup(g.name);
      buckets.putIfAbsent(parentKey, () => []).add(g);
    }
    _groupChildrenMap
      ..clear()
      ..addAll(buckets);
    final summary = [
      for (final k in _languageGroupOrder)
        if ((buckets[k]?.length ?? 0) > 0) '$k=${buckets[k]!.length}',
    ].join(', ');
    final movieCatCount = _groups.where((c) => c.kind == 'movie').length;
    final seriesCatCount = _groups.where((c) => c.kind == 'series').length;
    final totalBucketed =
        buckets.values.fold<int>(0, (sum, list) => sum + list.length);
    debugPrint(
      '[VODHub] kind=$_kind totalCategories=${_groups.length} '
      '(movies=$movieCatCount, series=$seriesCatCount) '
      'totalBucketed=$totalBucketed groups: $summary',
    );
    final otherCats = buckets['Other'];
    if (otherCats != null && otherCats.isNotEmpty) {
      debugPrint(
        '[VODHub][Other] kind=$_kind count=${otherCats.length}:',
      );
      for (int i = 0; i < otherCats.length; i++) {
        final c = otherCats[i];
        debugPrint(
          '[VODHub][Other] #$i [${c.kind}] id=${c.id} name=${c.name} count=${_itemCountByKey[c.uniqueKey] ?? c.count}',
        );
      }
    }

    final out = <_VodAccordionEntry>[
      _VodAccordionEntry(
        label: 'All',
        groupQuery: 'All',
        badgeCount: _groups.length,
        isAll: true,
        isParentGroup: false,
        isChild: false,
        parentKey: 'All',
        subCategories: _groups,
      ),
    ];

    for (final parentKey in _languageGroupOrder) {
      final children = buckets[parentKey];
      if (children == null || children.isEmpty) continue;
      final expanded = _expandedGroups.contains(parentKey);
      final isAdult = children.every((c) => _isAdultCategory(c.name));
      out.add(
        _VodAccordionEntry(
          label: parentKey,
          groupQuery: '__GROUP__:$parentKey',
          badgeCount: children.length,
          isAdult: isAdult,
          isParentGroup: true,
          isExpanded: expanded,
          isChild: false,
          parentKey: parentKey,
          subCategories: children,
        ),
      );
      if (expanded) {
        final smartList = _smartBucketsByGroup[parentKey];
        if (smartList != null && smartList.isNotEmpty) {
          for (final sb in smartList) {
            out.add(
              _VodAccordionEntry(
                label: sb.label,
                groupQuery: sb.key,
                badgeCount: sb.items.length,
                kind: sb.isSeriesBucket ? 'series' : '',
                isParentGroup: false,
                isChild: true,
                isSmartBucket: true,
                smartBucketId: sb.bucketId,
                parentKey: parentKey,
              ),
            );
          }
        }
        for (final child in children) {
          final liveCount = _itemCountByKey[child.uniqueKey] ?? child.count;
          out.add(
            _VodAccordionEntry(
              label: child.name,
              groupQuery: child.uniqueKey,
              badgeCount: liveCount,
              kind: child.kind,
              isAdult: _isAdultCategory(child.name),
              isParentGroup: false,
              isChild: true,
              parentKey: parentKey,
            ),
          );
        }
      }
    }

    _accordionEntries = out;
    final maxIdx = math.max(0, _accordionEntries.length - 1);
    if (prevSelectedQuery != null) {
      final idx = _accordionEntries.indexWhere((e) => e.groupQuery == prevSelectedQuery);
      if (idx >= 0) _selectedSidebarIndex = idx;
    }
    if (prevFocusedQuery != null) {
      final idx = _accordionEntries.indexWhere((e) => e.groupQuery == prevFocusedQuery);
      if (idx >= 0) _focusedSidebarIndex = idx;
    }
    if (_selectedSidebarIndex > maxIdx) _selectedSidebarIndex = 0;
    if (_focusedSidebarIndex > maxIdx) _focusedSidebarIndex = _selectedSidebarIndex;
  }

  int _modeIndexForKind(String kind) =>
      kind == 'movie' ? 1 : (kind == 'series' ? 2 : 0);

  @override
  void initState() {
    super.initState();
    _kind = widget.initialKind == 'series'
        ? 'series'
        : (widget.initialKind == 'movie' ? 'movie' : 'all');
    _focusedModeIndex = _modeIndexForKind(_kind);
    _rootFocus.addListener(_onRootFocusChanged);
    _searchFocusNode.addListener(_onSearchFocusChanged);
    _gridScroll.addListener(_onGridScroll);
    ParentalControlService.instance.isAdultUnlockedNotifier
        .addListener(_onParentalChanged);
    _loadInitial();
    _requestRootFocus();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (OmAiProfileMemory.instance.pendingOpenContextAfterNavigate ==
          OmAiScreenContext.vod) {
        OmAiProfileMemory.instance.pendingOpenContextAfterNavigate = null;
        _openVodOmAiOverlay();
      }
    });
  }

  @override
  void dispose() {
    _isPopping = true;
    _stopInlineTrailer(notify: false);
    ParentalControlService.instance.isAdultUnlockedNotifier
        .removeListener(_onParentalChanged);
    _rootFocus.removeListener(_onRootFocusChanged);
    _searchFocusNode.removeListener(_onSearchFocusChanged);
    _gridScroll.removeListener(_onGridScroll);
    _sidebarScroll.dispose();
    _gridScroll.dispose();
    _carouselVerticalScroll.dispose();
    for (final c in _carouselRowScrolls.values) {
      c.dispose();
    }
    _carouselRowScrolls.clear();
    _searchCtrl.dispose();
    _rootFocus.dispose();
    _omAiFocusNode.dispose();
    _avatarFocusNode.dispose();
    _searchFocusNode.dispose();
    _verifyBrowserFocusNode.dispose();
    super.dispose();
  }

  void _onRootFocusChanged() {
    if (mounted) setState(() {});
  }

  void _onSearchFocusChanged() {
    if (!_searchFocusNode.hasFocus && _isEditingSearch && mounted) {
      _exitSearchEditing();
    }
  }

  void _requestRootFocus() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_rootFocus.context != null && _rootFocus.canRequestFocus) {
        _rootFocus.requestFocus();
      }
    });
  }

  void _onParentalChanged() {
    if (!mounted) return;
    unawaited(_loadInitial());
  }

  void _onGridScroll() {
    if (!mounted || _isPopping || !_gridScroll.hasClients) return;
    if (_loadingMore || _items.length >= _totalCount) return;
    if (_gridScroll.position.pixels >=
        _gridScroll.position.maxScrollExtent - 320) {
      unawaited(_loadMore());
    }
  }

  List<IptvPlaylistSource> _enabledVodProviders() {
    final sorted = FloxSettingsStore.sortedIptvSources(
      sortMode: FloxExtendedSettingsStore.iptvPlaylistSortMode,
      enabledOnly: true,
    );
    return sorted
        .where(
          (s) =>
              FloxIptvDatabase.isXtreamSource(s) ||
              FloxIptvDatabase.isStalkerSource(s),
        )
        .toList();
  }

  IptvPlaylistSource? _resolveSelectedProfile(FloxIptvDatabase db) {
    if (_allProvidersMode) return null;
    if (_selectedProviderId != null) {
      final providers = _enabledVodProviders();
      final match = providers
          .where((s) => s.id == _selectedProviderId)
          .firstOrNull;
      if (match != null) return match;
    }
    return db.resolvePrimeReserveVodProfile();
  }

  Future<void> _loadInitial({
    bool forceCategoryRefresh = false,
    int? requestId,
  }) async {
    if (!mounted) return;
    final reqId = requestId ?? ++_providerRequestId;
    final seq = ++_loadSeq;
    final db = FloxIptvDatabase.instance;

    final providers = _enabledVodProviders();
    if (!_providerPrefLoaded) {
      _providerPrefLoaded = true;
      try {
        final prefs = await SharedPreferences.getInstance();
        final saved = prefs.getString(_prefSelectedProviderKey);
        if (saved == '__ALL__' && providers.length > 1) {
          _allProvidersMode = true;
          _selectedProviderId = null;
        } else if (saved != null && saved.startsWith('pl:')) {
          final targetId = saved.substring(3);
          if (providers.any((s) => s.id == targetId)) {
            _allProvidersMode = false;
            _selectedProviderId = targetId;
          }
        }
      } catch (_) {}
      if (!mounted || seq != _loadSeq || reqId != _providerRequestId) return;
    }
    final profile = _allProvidersMode ? null : _resolveSelectedProfile(db);
    _primeProfile = profile;
    if (!_allProvidersMode) {
      _selectedProviderId = profile?.id;
    }
    _activeSourceName = _allProvidersMode ? '' : (profile?.name ?? '');

    _lazyQueue.clear();
    _carouselQueued.clear();
    _carouselLoading.clear();
    _carouselFailed.clear();
    _carouselErrors.clear();
    _itemCountByKey.clear();
    _smartSourceItemsByGroup.clear();
    _smartBucketsByGroup.clear();
    _smartBucketByKey.clear();

    final includeAdultLocked = !ParentalControlService.instance.isKidProfile;

    // Phase 1: Instant local hydration for BOTH Movies and Series categories.
    List<_VodCategoryRef> hydratedAll = const [];
    bool needsCacheBust = false;
    if (_allProvidersMode && providers.isNotEmpty) {
      final combined = <_VodCategoryRef>[];
      for (final p in providers) {
        final results = await Future.wait<Object>([
          db.getCachedVodCategories(p, kind: 'movie'),
          db.getCachedVodCategories(p, kind: 'series'),
          db.needsVodCategoriesCacheBust(p, kind: 'movie'),
          db.needsVodCategoriesCacheBust(p, kind: 'series'),
        ]);
        if (!mounted || seq != _loadSeq || reqId != _providerRequestId) return;
        final cachedMovies =
            results[0] as List<({String id, String name, int count})>;
        final cachedSeries =
            results[1] as List<({String id, String name, int count})>;
        if ((results[2] as bool) ||
            (results[3] as bool) ||
            (cachedMovies.isEmpty && cachedSeries.isEmpty)) {
          needsCacheBust = true;
        }
        for (final c in cachedMovies) {
          combined.add(
            _VodCategoryRef(
              id: c.id,
              name: c.name,
              kind: 'movie',
              count: c.count,
              source: p,
            ),
          );
        }
        for (final c in cachedSeries) {
          combined.add(
            _VodCategoryRef(
              id: c.id,
              name: c.name,
              kind: 'series',
              count: c.count,
              source: p,
            ),
          );
        }
      }
      for (final c in combined) {
        if (c.count > 0) _itemCountByKey[c.uniqueKey] = c.count;
      }
      hydratedAll = combined;
      debugPrint(
        '[VODHub] Phase1 AllProviders count=${providers.length} kind=$_kind '
        'cats=${combined.length} needsCacheBust=$needsCacheBust',
      );
    } else if (profile != null) {
      final results = await Future.wait<Object>([
        db.getCachedVodCategories(profile, kind: 'movie'),
        db.getCachedVodCategories(profile, kind: 'series'),
        db.needsVodCategoriesCacheBust(profile, kind: 'movie'),
        db.needsVodCategoriesCacheBust(profile, kind: 'series'),
      ]);
      final cachedMovies =
          results[0] as List<({String id, String name, int count})>;
      final cachedSeries =
          results[1] as List<({String id, String name, int count})>;
      needsCacheBust = (results[2] as bool) || (results[3] as bool);
      if (!mounted || seq != _loadSeq || reqId != _providerRequestId) return;

      final combined = <_VodCategoryRef>[
        for (final c in cachedMovies)
          _VodCategoryRef(
            id: c.id,
            name: c.name,
            kind: 'movie',
            count: c.count,
            source: profile,
          ),
        for (final c in cachedSeries)
          _VodCategoryRef(
            id: c.id,
            name: c.name,
            kind: 'series',
            count: c.count,
            source: profile,
          ),
      ];
      for (final c in combined) {
        if (c.count > 0) _itemCountByKey[c.uniqueKey] = c.count;
      }
      hydratedAll = combined;
      debugPrint(
        '[VODHub] Phase1 profile=${profile.name} kind=$_kind '
        'cachedMovies=${cachedMovies.length} cachedSeries=${cachedSeries.length} '
        'needsCacheBust=$needsCacheBust',
      );
    }

    // Fallback to previously indexed SQLite groups for this profile only.
    if (hydratedAll.isEmpty) {
      final fallbackResults = await Future.wait([
        db.queryVodGroups(
          'movie',
          includeAdultLocked: includeAdultLocked,
          sourceName: _activeSourceName,
        ),
        db.queryVodGroups(
          'series',
          includeAdultLocked: includeAdultLocked,
          sourceName: _activeSourceName,
        ),
      ]);
      if (!mounted || seq != _loadSeq || reqId != _providerRequestId) return;
      hydratedAll = [
        for (final g in fallbackResults[0])
          _VodCategoryRef(
            id: '',
            name: g.name,
            kind: 'movie',
            count: g.count,
            source: profile,
          ),
        for (final g in fallbackResults[1])
          _VodCategoryRef(
            id: '',
            name: g.name,
            kind: 'series',
            count: g.count,
            source: profile,
          ),
      ];
      for (final g in hydratedAll) {
        if (g.count > 0) _itemCountByKey[g.uniqueKey] = g.count;
      }
    }

    final visibleGroups = _visibleCategoriesForKind(
      hydratedAll,
      _kind,
      includeAdultLocked: includeAdultLocked,
    );

    final meta = await Future.wait([
      db.getFavoriteIds('movie'),
      db.getFavoriteIds('series'),
      db.queryVodItems(kind: 'movie', sourceName: _activeSourceName, limit: 1),
      db.queryVodItems(kind: 'series', sourceName: _activeSourceName, limit: 1),
    ]);
    if (!mounted || seq != _loadSeq || reqId != _providerRequestId) return;

    final movieFavs = meta[0] as Set<String>;
    final seriesFavs = meta[1] as Set<String>;
    final movieMeta = meta[2] as ({List<FloxVodItem> items, int total});
    final seriesMeta = meta[3] as ({List<FloxVodItem> items, int total});

    setState(() {
      _allCategories = hydratedAll;
      _groups = visibleGroups;
      _favoriteIds = {...movieFavs, ...seriesFavs};
      _cachedMovieCount = movieMeta.total;
      _cachedSeriesCount = seriesMeta.total;
      _loading = false;
      _statusText = _allProvidersMode
          ? (visibleGroups.isNotEmpty
              ? 'All Providers • ${visibleGroups.length} categories'
              : 'All Providers • Fetching categories...')
          : (profile == null
              ? 'No primary IPTV profile'
              : (visibleGroups.isNotEmpty
                  ? '${profile.name} • ${visibleGroups.length} categories'
                  : '${profile.name} • Fetching categories...'));
      _rebuildAccordionEntries();
    });

    // Warm visible carousel rows from local cache / lazy endpoint.
    if (_isCarouselMode) {
      _primeVisibleCarouselRows(seq: seq);
    } else {
      unawaited(_reloadItems(resetOffset: true, seq: seq));
    }

    // Hydrate smart HINDI / ENGLISH sub-buckets strictly from local cache (zero API calls).
    unawaited(_hydrateSmartBucketsFromCache(seq: seq, requestId: reqId));

    // Phase 2: Background lazy category-list refresh ONLY (BOTH get_vod_categories + get_series_categories).
    final hasAnyId = hydratedAll.any((c) => c.id.isNotEmpty);
    if (_allProvidersMode && providers.isNotEmpty) {
      unawaited(
        _refreshCategoriesForAllProviders(
          providers,
          requestId: reqId,
          seq: seq,
          silent: !(forceCategoryRefresh ||
              needsCacheBust ||
              hydratedAll.isEmpty ||
              !hasAnyId),
        ),
      );
    } else if (profile != null &&
        (forceCategoryRefresh || needsCacheBust || hydratedAll.isEmpty || !hasAnyId)) {
      unawaited(_refreshCategoriesOnly(profile, requestId: reqId, seq: seq));
    } else if (profile != null) {
      unawaited(
        _refreshCategoriesOnly(profile, requestId: reqId, seq: seq, silent: true),
      );
    }
  }

  Future<void> _refreshCategoriesForAllProviders(
    List<IptvPlaylistSource> providers, {
    required int requestId,
    required int seq,
    bool silent = false,
  }) async {
    if (!mounted || seq != _loadSeq || requestId != _providerRequestId) return;
    if (!silent) {
      setState(() {
        _isRefreshingCategories = true;
        _statusText = 'Syncing ${providers.length} VOD providers...';
      });
    } else {
      _isRefreshingCategories = true;
    }

    final db = FloxIptvDatabase.instance;
    final merged = <_VodCategoryRef>[];
    int movieCatTotal = 0;
    int seriesCatTotal = 0;

    for (final profile in providers) {
      if (!mounted || seq != _loadSeq || requestId != _providerRequestId) return;
      final results = await Future.wait([
        db.refreshVodCategoriesLazy(profile, kind: 'movie'),
        db.refreshVodCategoriesLazy(profile, kind: 'series'),
      ]);
      if (!mounted || seq != _loadSeq || requestId != _providerRequestId) return;
      final movieRes = results[0];
      final seriesRes = results[1];
      movieCatTotal += movieRes.categories.length;
      seriesCatTotal += seriesRes.categories.length;
      for (final c in movieRes.categories) {
        final key = '${profile.id}::movie::${c.name}';
        merged.add(
          _VodCategoryRef(
            id: c.id,
            name: c.name,
            kind: 'movie',
            count: _itemCountByKey[key] ?? c.count,
            source: profile,
          ),
        );
      }
      for (final c in seriesRes.categories) {
        final key = '${profile.id}::series::${c.name}';
        merged.add(
          _VodCategoryRef(
            id: c.id,
            name: c.name,
            kind: 'series',
            count: _itemCountByKey[key] ?? c.count,
            source: profile,
          ),
        );
      }
    }

    for (final c in merged) {
      if (c.count > 0) _itemCountByKey[c.uniqueKey] = c.count;
    }
    final includeAdultLocked = !ParentalControlService.instance.isKidProfile;
    setState(() {
      _isRefreshingCategories = false;
      _stalkerChallengeUrl = null;
      if (merged.isNotEmpty) {
        _allCategories = merged;
        _groups = _visibleCategoriesForKind(
          merged,
          _kind,
          includeAdultLocked: includeAdultLocked,
        );
        _rebuildAccordionEntries();
      }
      _statusText =
          'All Providers • ${_groups.length} cats (M:$movieCatTotal S:$seriesCatTotal)';
    });

    if (_isCarouselMode) {
      _primeVisibleCarouselRows(seq: seq);
    }
    unawaited(_hydrateSmartBucketsFromCache(seq: seq, requestId: requestId));
  }

  Future<void> _refreshCategoriesOnly(
    IptvPlaylistSource profile, {
    required int requestId,
    required int seq,
    bool silent = false,
  }) async {
    if (!mounted || seq != _loadSeq || requestId != _providerRequestId) return;
    if (!silent) {
      setState(() {
        _isRefreshingCategories = true;
        _statusText = 'Syncing ${profile.name} movies & series categories...';
      });
    } else {
      _isRefreshingCategories = true;
    }

    final db = FloxIptvDatabase.instance;
    final results = await Future.wait([
      db.refreshVodCategoriesLazy(profile, kind: 'movie'),
      db.refreshVodCategoriesLazy(profile, kind: 'series'),
    ]);
    if (!mounted || seq != _loadSeq || requestId != _providerRequestId) return;

    final movieRes = results[0];
    final seriesRes = results[1];
    final merged = <_VodCategoryRef>[
      for (final c in movieRes.categories)
        _VodCategoryRef(
          id: c.id,
          name: c.name,
          kind: 'movie',
          count: _itemCountByKey['${profile.id}::movie::${c.name}'] ??
              _itemCountByKey['movie::${c.name}'] ??
              c.count,
          source: profile,
        ),
      for (final c in seriesRes.categories)
        _VodCategoryRef(
          id: c.id,
          name: c.name,
          kind: 'series',
          count: _itemCountByKey['${profile.id}::series::${c.name}'] ??
              _itemCountByKey['series::${c.name}'] ??
              c.count,
          source: profile,
        ),
    ];
    for (final c in merged) {
      if (c.count > 0) _itemCountByKey[c.uniqueKey] = c.count;
    }

    final includeAdultLocked = !ParentalControlService.instance.isKidProfile;
    final visible = _visibleCategoriesForKind(
      merged,
      _kind,
      includeAdultLocked: includeAdultLocked,
    );
    final adultFiltered =
        merged.where((c) => _kind == 'all' || c.kind == _kind).length -
            visible.length;
    debugPrint(
      '[VODHub] Phase2 profile=${profile.name} kind=$_kind '
      'movies=${movieRes.categories.length} series=${seriesRes.categories.length} '
      'merged=${merged.length} adultFiltered=$adultFiltered shown=${visible.length} '
      'movieErr=${movieRes.error} seriesErr=${seriesRes.error}',
    );

    final errText = (movieRes.error != null && seriesRes.error != null)
        ? movieRes.error
        : (movieRes.error != null && merged.isEmpty ? movieRes.error : null);

    setState(() {
      _isRefreshingCategories = false;
      if (merged.isNotEmpty) {
        _allCategories = merged;
        if (FloxIptvDatabase.isStalkerSource(profile) &&
            seriesRes.categories.isEmpty &&
            _kind != 'all') {
          _kind = 'all';
          _focusedModeIndex = 0;
        }
        _groups = _visibleCategoriesForKind(
          merged,
          _kind,
          includeAdultLocked: includeAdultLocked,
        );
        _rebuildAccordionEntries();
      }
      final isStalker = FloxIptvDatabase.isStalkerSource(profile);
      if (errText != null) {
        final isStalker403 = errText.contains('403') &&
            isStalker &&
            !kIsWeb &&
            defaultTargetPlatform == TargetPlatform.android;
        _stalkerChallengeUrl = isStalker403
            ? StalkerPortalClient.buildReferer(profile.serverOrUrl)
            : null;
        _stalkerErrorText = isStalker ? errText : null;
        _statusText = _groups.isNotEmpty
            ? '${profile.name} • Cached (${_groups.length} cats) • $errText'
            : '${profile.name} • $errText';
      } else if (isStalker && merged.isEmpty) {
        _stalkerChallengeUrl = null;
        _stalkerErrorText =
            'No VOD categories or items returned by ${profile.name}.';
        _statusText = '${profile.name} • 0 VOD categories';
      } else if (isStalker && seriesRes.categories.isEmpty) {
        _stalkerChallengeUrl = null;
        _stalkerErrorText = null;
        _statusText = '${profile.name} • ${_groups.length} VOD categories';
      } else {
        _stalkerChallengeUrl = null;
        _stalkerErrorText = null;
        _statusText =
            '${profile.name} • ${_groups.length} cats (M:${movieRes.categories.length} S:${seriesRes.categories.length})';
      }
    });

    if (_isCarouselMode) {
      _primeVisibleCarouselRows(seq: seq);
    }
    unawaited(_hydrateSmartBucketsFromCache(seq: seq, requestId: requestId));
  }

  void _primeVisibleCarouselRows({required int seq}) {
    final cats = _carouselCategories;
    for (int i = 0; i < math.min(6, cats.length); i++) {
      _scheduleCarouselLoad(cats[i], seq: seq);
    }
  }

  void _stopInlineTrailer({bool notify = true}) {
    _trailerDwellTimer?.cancel();
    _trailerDwellTimer = null;
    _trailerRequestToken++;
    final old = _inlineTrailerController;
    _inlineTrailerController = null;
    _inlineTrailerTargetKey = null;
    _inlineTrailerReady = false;
    if (old != null) {
      unawaited(() async {
        try {
          await old.pause();
        } catch (_) {}
        try {
          await old.dispose();
        } catch (_) {}
      }());
    }
    if (notify && mounted) {
      setState(() {});
    }
  }

  void _scheduleInlineTrailer(FloxVodItem item) {
    if (kIsWeb || !mounted) return;
    if (_inlineTrailerTargetKey == item.id &&
        (_inlineTrailerController != null || _trailerDwellTimer != null)) {
      return;
    }
    _stopInlineTrailer(notify: false);
    if (_zone != _BrowserZone.grid || item.tmdbId.trim().isEmpty) return;
    final route = ModalRoute.of(context);
    if (route != null && !route.isCurrent) return;

    final targetKey = item.id;
    _inlineTrailerTargetKey = targetKey;
    final token = _trailerRequestToken;
    _trailerDwellTimer = Timer(_inlineTrailerDwell, () async {
      if (!mounted || token != _trailerRequestToken || _zone != _BrowserZone.grid) {
        return;
      }
      final ytId = await FloxTrailerService.instance
          .resolveTrailerKey(mediaId: item.tmdbId, isTv: item.isSeries)
          .timeout(const Duration(seconds: 3), onTimeout: () => null);
      if (!mounted ||
          token != _trailerRequestToken ||
          ytId == null ||
          ytId.isEmpty) {
        return;
      }
      final streamUrl = await FloxTrailerService.instance.resolveDirectStreamUrl(
        ytId,
        timeout: const Duration(seconds: 4),
        allowVideoOnly: true,
      );
      if (!mounted ||
          token != _trailerRequestToken ||
          streamUrl == null ||
          streamUrl.isEmpty) {
        return;
      }
      final uri = Uri.tryParse(streamUrl.trim());
      if (uri == null ||
          (uri.scheme != 'http' && uri.scheme != 'https') ||
          uri.host.isEmpty) {
        return;
      }
      VideoPlayerController? vc;
      try {
        vc = VideoPlayerController.networkUrl(
          uri,
          httpHeaders: const {
            'User-Agent':
                'Mozilla/5.0 (Linux; Android 11; AFTMM) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
          },
        );
        await vc.initialize().timeout(const Duration(seconds: 6));
        if (!mounted ||
            token != _trailerRequestToken ||
            _zone != _BrowserZone.grid) {
          unawaited(vc.dispose());
          return;
        }
        await vc.setLooping(true);
        await vc.setVolume(0.0);
        _inlineTrailerController = vc;
        _inlineTrailerReady = true;
        await vc.play();
        if (mounted && token == _trailerRequestToken) {
          setState(() {});
        }
      } catch (e) {
        debugPrint('[VODTrailer] inline preview failed: $e');
        if (vc != null) {
          if (_inlineTrailerController == vc) {
            _stopInlineTrailer(notify: false);
          } else {
            unawaited(vc.dispose());
          }
        }
      }
    });
  }

  void _setFocusedItem(FloxVodItem? item) {
    final prevId = _focusedItemKey;
    _focusedItemKey = item?.id ?? '';
    if (item == null || _zone != _BrowserZone.grid) {
      _stopInlineTrailer(notify: false);
    } else if (item.id != prevId) {
      _scheduleInlineTrailer(item);
    }
  }

  /// Categories shown as stacked horizontal poster rows on the right.
  List<_VodCategoryRef> get _carouselCategories {
    if (_selectedGroup == 'All') return _groups;
    if (_selectedGroup.startsWith('__GROUP__:')) {
      final key = _selectedGroup.substring('__GROUP__:'.length);
      return _groupChildrenMap[key] ?? const [];
    }
    final exact = _findCategoryByKey(_selectedGroup);
    if (exact != null) return [exact];
    return const [];
  }

  bool get _isCarouselMode =>
      !_expandGridView &&
      !_selectedGroup.startsWith('__SMART__:') &&
      _filterMode == 'all' &&
      _searchQuery.isEmpty &&
      _selectedGenre == 'All' &&
      _selectedYear == 'All' &&
      _minRating == 0 &&
      _selectedRatingFilter == 'All' &&
      _selectedLanguage == 'All' &&
      _carouselCategories.isNotEmpty;

  ScrollController _carouselRowScroll(int rowIdx) {
    return _carouselRowScrolls.putIfAbsent(rowIdx, ScrollController.new);
  }

  String _rowCacheKey(_VodCategoryRef cat) =>
      '${cat.source?.id ?? ''}::${cat.kind}::${_sortBy}::${cat.name}';

  void _scheduleCarouselLoad(
    _VodCategoryRef cat, {
    int? seq,
    bool force = false,
  }) {
    final targetSeq = seq ?? _loadSeq;
    final key = _rowCacheKey(cat);
    if (!force &&
        (_carouselItemsCache.containsKey(key) ||
            _carouselLoading.contains(key) ||
            _carouselQueued.contains(key) ||
            _carouselFailed.contains(key))) {
      return;
    }
    if (force) {
      _carouselFailed.remove(key);
      _carouselErrors.remove(key);
    }
    _carouselQueued.add(key);
    _lazyQueue.add((cat: cat, seq: targetSeq, force: force));
    _drainLazyQueue();
  }

  void _drainLazyQueue() {
    while (_activeLazyFetches < _maxConcurrentLazyFetches &&
        _lazyQueue.isNotEmpty) {
      final job = _lazyQueue.removeAt(0);
      final key = _rowCacheKey(job.cat);
      _carouselQueued.remove(key);
      if (job.seq != _loadSeq) continue;
      if (!job.force && _carouselItemsCache.containsKey(key)) continue;
      if (_carouselLoading.contains(key)) continue;
      _activeLazyFetches++;
      _carouselLoading.add(key);
      unawaited(_runCarouselFetch(job.cat, key: key, seq: job.seq, force: job.force));
    }
  }

  Future<void> _runCarouselFetch(
    _VodCategoryRef cat, {
    required String key,
    required int seq,
    required bool force,
  }) async {
    final reqId = _providerRequestId;
    final db = FloxIptvDatabase.instance;
    final profile = cat.source ?? _primeProfile;

    try {
      List<FloxVodItem> items = const [];
      int totalCount = 0;
      String? error;

      if (profile != null && cat.id.isNotEmpty) {
        if (!force) {
          final cached = await db.getCachedVodCategoryItems(
            profile,
            kind: cat.kind,
            categoryId: cat.id,
            categoryName: cat.name,
            sortBy: _sortBy,
            limit: 60,
          );
          if (cached.isNotEmpty) {
            items = cached;
            totalCount = cached.length;
          }
        }
        if (items.isEmpty || force) {
          final lazy = await db.fetchVodCategoryItemsLazy(
            profile,
            kind: cat.kind,
            categoryId: cat.id,
            categoryName: cat.name,
            force: force,
            sortBy: _sortBy,
            limit: 60,
          );
          items = lazy.items;
          totalCount = lazy.totalCount;
          error = lazy.error;
        }
      } else {
        final local = await db.queryVodItems(
          kind: cat.kind,
          group: cat.name,
          sourceName: profile?.name ?? _activeSourceName,
          filterMode: 'all',
          sortBy: _sortBy,
          limit: 60,
          offset: 0,
        );
        items = local.items;
        totalCount = local.total;
      }

      if (!mounted || seq != _loadSeq || reqId != _providerRequestId) return;
      final parentKey = _classifyLanguageGroup(cat.name);
      final smartChanged = items.isNotEmpty &&
          _ingestSmartSourceItems(parentKey, items) &&
          _recomputeSmartBuckets();
      setState(() {
        _carouselItemsCache[key] = items;
        if (totalCount > 0) {
          _itemCountByKey[cat.uniqueKey] = totalCount;
        }
        if (totalCount > 0 || smartChanged) {
          _rebuildAccordionEntries();
        }
        if (items.isEmpty && error != null) {
          _carouselFailed.add(key);
          _carouselErrors[key] = error;
        } else {
          _carouselFailed.remove(key);
          _carouselErrors.remove(key);
        }
        if (_zone == _BrowserZone.grid && _isCarouselMode) {
          final cats = _carouselCategories;
          if (_focusedCarouselRow >= 0 &&
              _focusedCarouselRow < cats.length &&
              cats[_focusedCarouselRow].uniqueKey == cat.uniqueKey &&
              items.isNotEmpty) {
            final safeCol = _focusedCarouselCol.clamp(0, items.length - 1);
            _setFocusedItem(items[safeCol]);
          }
        }
      });
    } catch (e) {
      if (mounted && seq == _loadSeq && reqId == _providerRequestId) {
        setState(() {
          _carouselItemsCache[key] = const [];
          _carouselFailed.add(key);
          _carouselErrors[key] = '$e';
        });
      }
    } finally {
      _carouselLoading.remove(key);
      _activeLazyFetches = math.max(0, _activeLazyFetches - 1);
      if (mounted) _drainLazyQueue();
    }
  }

  void _scrollCarouselTo(int rowIdx, int colIdx) {
    if (_carouselVerticalScroll.hasClients) {
      final pos = _carouselVerticalScroll.position;
      final rowTop = 10.0 + rowIdx * _carouselRowHeight;
      final rowBottom = rowTop + _carouselRowHeight;
      if (rowTop < pos.pixels) {
        _carouselVerticalScroll.jumpTo(rowTop.clamp(0.0, pos.maxScrollExtent));
      } else if (rowBottom > pos.pixels + pos.viewportDimension) {
        _carouselVerticalScroll.jumpTo(
          (rowBottom - pos.viewportDimension).clamp(0.0, pos.maxScrollExtent),
        );
      }
    }
    final hCtrl = _carouselRowScrolls[rowIdx];
    if (hCtrl != null && hCtrl.hasClients) {
      final pos = hCtrl.position;
      final left = colIdx * _carouselCardExtent;
      final right = left + _carouselCardExtent;
      if (left < pos.pixels) {
        hCtrl.jumpTo(left.clamp(0.0, pos.maxScrollExtent));
      } else if (right > pos.pixels + pos.viewportDimension) {
        hCtrl.jumpTo(
          (right - pos.viewportDimension).clamp(0.0, pos.maxScrollExtent),
        );
      }
    }
  }

  List<FloxVodItem> _sortMergedVodItems(List<FloxVodItem> list) {
    final copy = List<FloxVodItem>.of(list);
    switch (_sortBy) {
      case 'title_asc':
        copy.sort((a, b) => a.name.toLowerCase().compareTo(b.name.toLowerCase()));
        break;
      case 'title_desc':
        copy.sort((a, b) => b.name.toLowerCase().compareTo(a.name.toLowerCase()));
        break;
      case 'rating_desc':
        copy.sort((a, b) {
          final ra = double.tryParse(a.rating) ?? 0.0;
          final rb = double.tryParse(b.rating) ?? 0.0;
          return rb.compareTo(ra);
        });
        break;
      case 'year_desc':
        copy.sort((a, b) => b.releaseDate.compareTo(a.releaseDate));
        break;
      default:
        break;
    }
    return copy;
  }

  bool _matchesSmartFilters(FloxVodItem item) {
    if (_filterMode == 'favorites' && !_favoriteIds.contains(item.id)) {
      return false;
    }
    if (_filterMode == 'hidden') {
      if (!item.isHidden) return false;
    } else if (item.isHidden) {
      return false;
    }
    if (_searchQuery.isNotEmpty) {
      final q = _searchQuery.toLowerCase();
      final hay = '${item.name} ${item.genre} ${item.plot} ${item.group}'.toLowerCase();
      if (!hay.contains(q)) return false;
    }
    if (_selectedGenre != 'All') {
      final g = _selectedGenre.toLowerCase();
      if (!item.genre.toLowerCase().contains(g) &&
          !item.group.toLowerCase().contains(g)) {
        return false;
      }
    }
    if (_selectedYear != 'All') {
      final y = _extractSmartYear(item);
      if (y == null) return false;
      if (_selectedYear == 'Classic') {
        if (y >= 2000) return false;
      } else if (_selectedYear == '2010s') {
        if (y < 2010 || y > 2019) return false;
      } else if (_selectedYear == '2000s') {
        if (y < 2000 || y > 2009) return false;
      } else {
        final targetYear = int.tryParse(_selectedYear);
        if (targetYear != null && y != targetYear) return false;
      }
    }
    if (_adultOnly && !_matchesRatingCertification(item, '18+')) {
      return false;
    }
    if (_minRating < 0) {
      final parsed = _parseVodNumericRating(item.rating);
      if (parsed > 0) return false;
    } else if (_minRating > 0) {
      final parsed = _parseVodNumericRating(item.rating);
      if (parsed < _minRating) return false;
    } else if (!_matchesRatingCertification(item, _selectedRatingFilter)) {
      return false;
    }
    if (_selectedLanguage != 'All') {
      final lang = _selectedLanguage.toLowerCase();
      final hay = '${item.group} ${item.name} ${item.genre}'.toLowerCase();
      final groupedFromGroup = _classifyLanguageGroup(item.group).toLowerCase();
      final groupedFromName = _classifyLanguageGroup(item.name).toLowerCase();
      final isHindiMatch = lang == 'hindi' &&
          (hay.contains('bollywood') ||
              hay.contains('bwood') ||
              hay.contains('hin dub') ||
              hay.contains('desi'));
      if (!hay.contains(lang) &&
          groupedFromGroup != lang &&
          groupedFromName != lang &&
          !isHindiMatch) {
        return false;
      }
    }
    return true;
  }

  static double _parseVodNumericRating(String raw) {
    final cleaned = raw.trim();
    if (cleaned.isEmpty) return 0.0;
    final lower = cleaned.toLowerCase();
    if (lower == 'n/a' || lower == 'na' || lower == 'none' || lower == '-') {
      return 0.0;
    }
    final pctMatch = RegExp(r'(\d{1,3}(?:\.\d+)?)\s*%').firstMatch(cleaned);
    if (pctMatch != null) {
      final pct = double.tryParse(pctMatch.group(1)!) ?? 0.0;
      if (pct > 0 && pct <= 100) return pct / 10.0;
    }
    final direct = double.tryParse(cleaned);
    if (direct != null) {
      if (direct > 10 && direct <= 100) return direct / 10.0;
      return direct > 0 && direct <= 10 ? direct : 0.0;
    }
    final numMatch = RegExp(r'(\d+(?:\.\d+)?)').firstMatch(cleaned);
    if (numMatch != null) {
      final val = double.tryParse(numMatch.group(1)!) ?? 0.0;
      if (val > 10 && val <= 100) return val / 10.0;
      return val > 0 && val <= 10 ? val : 0.0;
    }
    return 0.0;
  }

  bool _matchesRatingCertification(FloxVodItem item, String filter) {
    if (filter == 'All') return true;
    final hay = '${item.rating} ${item.genre} ${item.group} ${item.name}'.toUpperCase();
    switch (filter) {
      case '18+':
        return ParentalControlService.instance.isAdultIptvText(
              '${item.name} ${item.group} ${item.genre}',
            ) ||
            RegExp(
              r'(^|[^A-Z0-9])(18\+|NC-17|TV-MA|ADULT|XXX|EROTIC|RATED\s*R|A)([^A-Z0-9]|$)',
            ).hasMatch(hay);
      case 'UA':
        return RegExp(r'\b(U/A|UA|PG-13|TV-14|13\+|14\+|16\+)\b').hasMatch(hay);
      case 'U / PG':
        if (RegExp(r'\b(18\+|NC-17|TV-MA|ADULT|XXX)\b').hasMatch(hay)) {
          return false;
        }
        return RegExp(r'\b(U|G|PG|TV-G|TV-Y|TV-PG|KIDS|FAMILY)\b').hasMatch(hay);
      default:
        return true;
    }
  }

  List<String> _availableLanguageOptions() {
    final seen = <String>{};
    final out = <String>[];
    void addLang(String label) {
      final clean = label.trim();
      if (clean.isEmpty) return;
      final key = clean.toLowerCase();
      if (seen.add(key)) out.add(clean);
    }

    for (final lang in _languageOptions) {
      addLang(lang);
    }
    for (final cat in _allCategories) {
      final upper = cat.name.toUpperCase();
      for (final g in _languageGroupOrder) {
        if (g == 'Other' || g == 'MULTI-LANG' || g == 'SOUTH INDIAN') continue;
        if (upper.contains(g)) {
          final pretty = g[0] + g.substring(1).toLowerCase();
          addLang(pretty);
        }
      }
    }
    return out;
  }

  Future<void> _reloadItems({bool resetOffset = true, int? seq}) async {
    final targetSeq = seq ?? ++_loadSeq;
    final reqId = _providerRequestId;
    if (_isCarouselMode) {
      final cats = _carouselCategories;
      setState(() {
        _loading = false;
        _loadingMore = false;
        if (resetOffset) {
          _focusedCarouselRow = 0;
          _focusedCarouselCol = 0;
        } else if (cats.isNotEmpty) {
          _focusedCarouselRow = _focusedCarouselRow.clamp(0, cats.length - 1);
        }
      });
      if (resetOffset && _carouselVerticalScroll.hasClients) {
        _carouselVerticalScroll.jumpTo(0);
      }
      _primeVisibleCarouselRows(seq: targetSeq);
      return;
    }

    if (_selectedGroup.startsWith('__SMART__:')) {
      final bucket = _smartBucketByKey[_selectedGroup];
      var rawItems = bucket?.items ?? const <FloxVodItem>[];
      if (rawItems.isEmpty && bucket == null) {
        final smartTail = _selectedGroup.substring('__SMART__:'.length);
        final sepIdx = smartTail.indexOf('::');
        if (sepIdx > 0) {
          final parentKey = smartTail.substring(0, sepIdx);
          final bucketId = smartTail.substring(sepIdx + 2);
          final children =
              _groupChildrenMap[parentKey] ?? const <_VodCategoryRef>[];
          if (children.isNotEmpty) {
            final db = FloxIptvDatabase.instance;
            final fetched = <FloxVodItem>[];
            for (final child in children) {
              if (_kind != 'all' && child.kind != _kind) continue;
              final res = await db.queryVodItems(
                kind: child.kind,
                group: child.name,
                sourceName: _activeSourceName,
                filterMode: _filterMode,
                sortBy: _sortBy,
                limit: 500,
                offset: 0,
              );
              fetched.addAll(res.items);
            }
            if (!mounted ||
                targetSeq != _loadSeq ||
                reqId != _providerRequestId) {
              return;
            }
            if (fetched.isNotEmpty) {
              _ingestSmartSourceItems(parentKey, fetched);
              _recomputeSmartBuckets();
              rawItems = _smartBucketByKey[_selectedGroup]?.items ??
                  (bucketId == 'all' ? fetched : const <FloxVodItem>[]);
            }
          }
        }
      }
      var filtered = rawItems.where(_matchesSmartFilters).toList();
      if (_sortBy == 'recent' && bucket?.bucketId == 'latest') {
        filtered = _sortSmartItemsByNewest(filtered);
      } else {
        filtered = _sortMergedVodItems(filtered);
      }
      setState(() {
        _items = filtered;
        _totalCount = filtered.length;
        _loading = false;
        _loadingMore = false;
        if (resetOffset) {
          _focusedGridIndex = 0;
        } else if (_items.isNotEmpty) {
          _focusedGridIndex = _focusedGridIndex.clamp(0, _items.length - 1);
        } else {
          _focusedGridIndex = 0;
        }
        _setFocusedItem(
          _items.isNotEmpty
              ? _items[_focusedGridIndex.clamp(0, _items.length - 1)]
              : null,
        );
      });
      if (resetOffset && _gridScroll.hasClients) {
        _gridScroll.jumpTo(0);
      }
      return;
    }

    final selectedCat = _findCategoryByKey(_selectedGroup);
    final profile = selectedCat?.source ?? _primeProfile;

    // If viewing a single category grid and it hasn't been lazily fetched yet, trigger it now.
    if (profile != null &&
        selectedCat != null &&
        selectedCat.id.isNotEmpty &&
        _filterMode == 'all' &&
        _searchQuery.isEmpty) {
      setState(() => _loading = true);
      final lazy = await FloxIptvDatabase.instance.fetchVodCategoryItemsLazy(
        profile,
        kind: selectedCat.kind,
        categoryId: selectedCat.id,
        categoryName: selectedCat.name,
        sortBy: _sortBy,
        limit: 250,
      );
      if (!mounted || targetSeq != _loadSeq || reqId != _providerRequestId) {
        return;
      }
      if (lazy.totalCount > 0) {
        _itemCountByKey[selectedCat.uniqueKey] = lazy.totalCount;
        _rebuildAccordionEntries();
      }
    }

    if ((profile != null || _allProvidersMode) &&
        _selectedGroup.startsWith('__GROUP__:') &&
        _filterMode == 'all' &&
        _searchQuery.isEmpty) {
      final groupKey = _selectedGroup.substring('__GROUP__:'.length);
      final children = _groupChildrenMap[groupKey] ?? const <_VodCategoryRef>[];
      if (children.isNotEmpty) {
        setState(() => _loading = true);
        for (final child in children.take(6)) {
          final childProfile = child.source ?? profile;
          if (childProfile != null && child.id.isNotEmpty) {
            await FloxIptvDatabase.instance.fetchVodCategoryItemsLazy(
              childProfile,
              kind: child.kind,
              categoryId: child.id,
              categoryName: child.name,
              sortBy: _sortBy,
              limit: 120,
            );
          }
        }
        if (!mounted || targetSeq != _loadSeq || reqId != _providerRequestId) {
          return;
        }
      }
    }

    final db = FloxIptvDatabase.instance;
    final queryGroup = selectedCat != null
        ? selectedCat.name
        : (_selectedGroup.startsWith('__GROUP__:')
            ? 'All'
            : _selectedGroup);

    List<FloxVodItem> filteredItems;
    int filteredTotal;

    if (selectedCat != null) {
      final res = await db.queryVodItems(
        kind: selectedCat.kind,
        group: selectedCat.name,
        sourceName: selectedCat.source?.name ?? _activeSourceName,
        filterMode: _filterMode,
        sortBy: _sortBy,
        genre: _selectedGenre,
        year: _selectedYear,
        minRating: _minRating,
        language: _selectedLanguage,
        search: _searchQuery,
        limit: 120,
        offset: 0,
      );
      filteredItems = res.items;
      filteredTotal = res.total;
    } else if (_kind == 'all') {
      final both = await Future.wait([
        db.queryVodItems(
          kind: 'movie',
          group: queryGroup,
          sourceName: _activeSourceName,
          filterMode: _filterMode,
          sortBy: _sortBy,
          genre: _selectedGenre,
          year: _selectedYear,
          minRating: _minRating,
          language: _selectedLanguage,
          search: _searchQuery,
          limit: 120,
          offset: 0,
        ),
        db.queryVodItems(
          kind: 'series',
          group: queryGroup,
          sourceName: _activeSourceName,
          filterMode: _filterMode,
          sortBy: _sortBy,
          genre: _selectedGenre,
          year: _selectedYear,
          minRating: _minRating,
          language: _selectedLanguage,
          search: _searchQuery,
          limit: 120,
          offset: 0,
        ),
      ]);
      filteredItems = _sortMergedVodItems([...both[0].items, ...both[1].items]);
      filteredTotal = both[0].total + both[1].total;
    } else {
      final res = await db.queryVodItems(
        kind: _kind,
        group: queryGroup,
        sourceName: _activeSourceName,
        filterMode: _filterMode,
        sortBy: _sortBy,
        genre: _selectedGenre,
        year: _selectedYear,
        minRating: _minRating,
        language: _selectedLanguage,
        search: _searchQuery,
        limit: 120,
        offset: 0,
      );
      filteredItems = res.items;
      filteredTotal = res.total;
    }
    if (!mounted || targetSeq != _loadSeq || reqId != _providerRequestId) {
      return;
    }

    if (_adultOnly ||
        _selectedRatingFilter == 'U / PG' ||
        _selectedRatingFilter == 'UA' ||
        _selectedRatingFilter == '18+') {
      final effectiveRating = _adultOnly ? '18+' : _selectedRatingFilter;
      filteredItems = filteredItems
          .where((it) => _matchesRatingCertification(it, effectiveRating))
          .toList();
      filteredTotal = filteredItems.length;
    }

    // When a parent language group is selected with a filter active, narrow client-side
    // to that language bucket's (kind, categoryName) pairs so results strictly match.
    if (_selectedGroup.startsWith('__GROUP__:')) {
      final parentKey = _selectedGroup.substring('__GROUP__:'.length);
      final allowed = (_groupChildrenMap[parentKey] ?? const <_VodCategoryRef>[])
          .map((c) => '${c.kind}::${c.name.toLowerCase()}')
          .toSet();
      filteredItems = filteredItems
          .where((it) => allowed.contains('${it.kind}::${it.group.toLowerCase()}'))
          .toList();
      filteredTotal = filteredItems.length;
    }

    setState(() {
      _items = filteredItems;
      _totalCount = filteredTotal;
      _loading = false;
      _loadingMore = false;
      if (resetOffset) {
        _focusedGridIndex = 0;
      } else if (_items.isNotEmpty) {
        _focusedGridIndex = _focusedGridIndex.clamp(0, _items.length - 1);
      } else {
        _focusedGridIndex = 0;
      }
      _setFocusedItem(
        _items.isNotEmpty
            ? _items[_focusedGridIndex.clamp(0, _items.length - 1)]
            : null,
      );
    });
    if (resetOffset && _gridScroll.hasClients) {
      _gridScroll.jumpTo(0);
    }
  }

  Future<void> _loadMore() async {
    if (_loadingMore || _items.length >= _totalCount) return;
    if (_selectedGroup.startsWith('__GROUP__:') ||
        _selectedGroup.startsWith('__SMART__:')) {
      return;
    }
    final selectedCat = _findCategoryByKey(_selectedGroup);
    if (selectedCat == null && _kind == 'all') return;
    final seq = _loadSeq;
    final reqId = _providerRequestId;
    setState(() => _loadingMore = true);
    final res = await FloxIptvDatabase.instance.queryVodItems(
      kind: selectedCat?.kind ?? _kind,
      group: selectedCat?.name ?? _selectedGroup,
      sourceName: selectedCat?.source?.name ?? _activeSourceName,
      filterMode: _filterMode,
      sortBy: _sortBy,
      genre: _selectedGenre,
      year: _selectedYear,
      minRating: _minRating,
      language: _selectedLanguage,
      search: _searchQuery,
      limit: 120,
      offset: _items.length,
    );
    if (!mounted || seq != _loadSeq || reqId != _providerRequestId) return;
    setState(() {
      _items = [..._items, ...res.items];
      _totalCount = res.total;
      _loadingMore = false;
    });
  }

  Future<void> _switchKind(String nextKind) async {
    final normalized = nextKind == 'series'
        ? 'series'
        : (nextKind == 'movie' ? 'movie' : 'all');
    if (_kind == normalized) return;
    debugPrint('[VODHub] switchKind $_kind -> $normalized');
    _stopInlineTrailer(notify: false);
    final includeAdultLocked = !ParentalControlService.instance.isKidProfile;
    setState(() {
      _kind = normalized;
      _focusedModeIndex = _modeIndexForKind(normalized);
      _filterMode = 'all';
      _selectedGroup = 'All';
      _expandGridView = false;
      _expandedGroups.clear();
      _selectedSidebarIndex = 0;
      _focusedSidebarIndex = 0;
      _focusedCarouselRow = 0;
      _focusedCarouselCol = 0;
      _focusedGridIndex = 0;
      _setFocusedItem(null);
      _groups = _visibleCategoriesForKind(
        _allCategories,
        _kind,
        includeAdultLocked: includeAdultLocked,
      );
      _recomputeSmartBuckets();
      _rebuildAccordionEntries();
      _statusText = _primeProfile != null
          ? '${_primeProfile!.name} • ${_groups.length} categories'
          : _statusText;
    });
    if (_allCategories.isEmpty) {
      await _loadInitial(forceCategoryRefresh: true);
      return;
    }
    if (_isCarouselMode) {
      _primeVisibleCarouselRows(seq: _loadSeq);
    } else {
      await _reloadItems(resetOffset: true);
    }
  }

  Future<void> _refreshPrimeReserveCatalog() async {
    final reqId = ++_providerRequestId;
    final seq = _loadSeq;
    if (_allProvidersMode) {
      final providers = _enabledVodProviders();
      if (providers.isEmpty) {
        setState(() => _statusText = 'No enabled VOD providers configured');
        return;
      }
      await _refreshCategoriesForAllProviders(
        providers,
        requestId: reqId,
        seq: seq,
      );
      if (!mounted || seq != _loadSeq || reqId != _providerRequestId) return;
      final cats = _carouselCategories;
      for (int i = 0; i < math.min(4, cats.length); i++) {
        _scheduleCarouselLoad(cats[i], seq: seq, force: true);
      }
      return;
    }

    final profile =
        _primeProfile ?? _resolveSelectedProfile(FloxIptvDatabase.instance);
    if (profile == null) {
      setState(() => _statusText = 'No primary Xtream profile configured');
      return;
    }
    _primeProfile = profile;
    _selectedProviderId = profile.id;
    _activeSourceName = profile.name;
    await _refreshCategoriesOnly(profile, requestId: reqId, seq: seq);
    if (!mounted || seq != _loadSeq || reqId != _providerRequestId) return;
    // Force-refresh visible rows for current selection (still lazy — max 4 rows).
    final cats = _carouselCategories;
    for (int i = 0; i < math.min(4, cats.length); i++) {
      _scheduleCarouselLoad(cats[i], seq: seq, force: true);
    }
  }

  Future<void> _openVodProviderPicker() async {
    final providers = _enabledVodProviders();
    if (providers.isEmpty) {
      setState(() => _statusText = 'No enabled VOD providers configured');
      return;
    }

    final options = <FloxTvOption<String>>[];
    if (providers.length > 1) {
      options.add(
        FloxTvOption<String>(
          value: '__ALL__',
          label: 'All Providers',
          subtitle:
              'Combine categories across ${providers.length} enabled VOD providers',
        ),
      );
    }
    for (final s in providers) {
      final typeLabel = FloxIptvDatabase.isStalkerSource(s)
          ? 'Stalker Portal'
          : 'Xtream Portal';
      final primaryTag = s.isPrimary ? 'Primary • ' : '';
      final isActive = !_allProvidersMode && _primeProfile?.id == s.id;
      options.add(
        FloxTvOption<String>(
          value: 'pl:${s.id}',
          label: isActive ? '${s.name} (Active)' : s.name,
          subtitle: '$primaryTag$typeLabel',
        ),
      );
    }

    final currentKey = _allProvidersMode
        ? '__ALL__'
        : (_primeProfile != null ? 'pl:${_primeProfile!.id}' : '__ALL__');

    final chosen = await showFloxTvPickerModal<String>(
      context: context,
      title: 'Switch VOD Provider',
      currentValue: currentKey,
      returnFocusNode: _rootFocus,
      options: options,
    );
    if (chosen == null || chosen == currentKey || !mounted) return;

    unawaited(
      SharedPreferences.getInstance()
          .then((prefs) => prefs.setString(_prefSelectedProviderKey, chosen))
          .catchError((_) => false),
    );

    _stopInlineTrailer(notify: false);
    _setFocusedItem(null);
    final reqId = ++_providerRequestId;
    setState(() {
      if (chosen == '__ALL__') {
        _allProvidersMode = true;
        _selectedProviderId = null;
        _primeProfile = null;
        _activeSourceName = '';
      } else if (chosen.startsWith('pl:')) {
        final targetId = chosen.substring(3);
        final target = providers.where((s) => s.id == targetId).firstOrNull;
        if (target != null) {
          _allProvidersMode = false;
          _selectedProviderId = target.id;
          _primeProfile = target;
          _activeSourceName = target.name;
        }
      }
      _loading = true;
      _loadingMore = false;
      _isRefreshingCategories = false;
      _stalkerChallengeUrl = null;
      _stalkerErrorText = null;
      _allCategories = const [];
      _groups = const [];
      _accordionEntries = const [];
      _expandedGroups.clear();
      _groupChildrenMap.clear();
      _items = const [];
      _totalCount = 0;
      _cachedMovieCount = 0;
      _cachedSeriesCount = 0;
      _kind = 'all';
      _focusedModeIndex = 0;
      _selectedGroup = 'All';
      _filterMode = 'all';
      _expandGridView = false;
      _sortBy = 'recent';
      _selectedGenre = 'All';
      _selectedYear = 'All';
      _minRating = 0.0;
      _selectedRatingFilter = 'All';
      _selectedLanguage = 'All';
      _searchQuery = '';
      _showSearchBar = false;
      _searchCtrl.clear();
      _selectedSidebarIndex = 0;
      _focusedSidebarIndex = 0;
      _focusedCarouselRow = 0;
      _focusedCarouselCol = 0;
      _focusedGridIndex = 0;
      _carouselItemsCache.clear();
      _carouselLoading.clear();
      _carouselQueued.clear();
      _carouselFailed.clear();
      _carouselErrors.clear();
      _lazyQueue.clear();
      _itemCountByKey.clear();
      _smartSourceItemsByGroup.clear();
      _smartBucketsByGroup.clear();
      _smartBucketByKey.clear();
      _statusText = _allProvidersMode
          ? 'All Providers • Loading categories...'
          : '${_primeProfile?.name ?? 'Provider'} • Loading categories...';
    });
    if (_sidebarScroll.hasClients) _sidebarScroll.jumpTo(0);
    if (_gridScroll.hasClients) _gridScroll.jumpTo(0);
    if (_carouselVerticalScroll.hasClients) _carouselVerticalScroll.jumpTo(0);
    for (final c in _carouselRowScrolls.values) {
      if (c.hasClients) c.jumpTo(0);
    }

    await _loadInitial(requestId: reqId);
  }

  void _returnToPreviousScreen([String? result]) {
    if (!mounted || _isPopping) return;
    if (widget.onBack != null) {
      _isPopping = true;
      _stopInlineTrailer(notify: false);
      widget.onBack!();
      return;
    }
    final nav = Navigator.of(context);
    if (!nav.canPop()) return;
    _isPopping = true;
    _stopInlineTrailer(notify: false);
    nav.pop(result);
  }

  void _resetAllFilters() {
    setState(() {
      _filterMode = 'all';
      _selectedGroup = 'All';
      _expandGridView = false;
      _sortBy = 'recent';
      _selectedGenre = 'All';
      _selectedYear = 'All';
      _minRating = 0.0;
      _selectedRatingFilter = 'All';
      _selectedLanguage = 'All';
      _adultOnly = false;
      _searchQuery = '';
      _showSearchBar = false;
      _searchCtrl.clear();
      _selectedSidebarIndex = 0;
      _focusedSidebarIndex = 0;
      _focusedCarouselRow = 0;
      _focusedCarouselCol = 0;
      _focusedGridIndex = 0;
    });
    unawaited(_reloadItems(resetOffset: true));
  }

  Future<void> _activateHeaderIndex(int idx) async {
    switch (idx) {
      case 0: // Back
        _returnToPreviousScreen();
        break;
      case 1: // Search
        _enterSearchEditing();
        break;
      case 2: // All
        setState(() {
          _filterMode = 'all';
          _selectedGroup = 'All';
          _expandGridView = false;
          _selectedSidebarIndex = 0;
          _focusedSidebarIndex = 0;
          _zone = _BrowserZone.sidebar;
        });
        unawaited(_reloadItems(resetOffset: true));
        break;
      case 3: // Provider switcher
        await _openVodProviderPicker();
        break;
      case 4: // Recently added
        setState(() {
          _filterMode = 'recent';
          _selectedGroup = 'All';
          _expandGridView = false;
          _zone = _BrowserZone.grid;
        });
        unawaited(_reloadItems(resetOffset: true));
        break;
      case 5: // Favorites
        setState(() {
          _filterMode = 'favorites';
          _selectedGroup = 'All';
          _expandGridView = false;
          _zone = _BrowserZone.grid;
        });
        unawaited(_reloadItems(resetOffset: true));
        break;
      case 6: // Refresh
        await _refreshPrimeReserveCatalog();
        break;
      case 7: // Language dropdown
        final langs = _availableLanguageOptions();
        final chosen = await showFloxTvPickerModal<String>(
          context: context,
          title: 'Filter by Language',
          currentValue: _selectedLanguage,
          returnFocusNode: _rootFocus,
          options: [
            for (final lang in langs)
              FloxTvOption<String>(
                value: lang,
                label: lang == 'All' ? 'All Languages' : lang,
              ),
          ],
        );
        if (chosen != null && chosen != _selectedLanguage && mounted) {
          setState(() => _selectedLanguage = chosen);
          await _reloadItems(resetOffset: true);
        }
        break;
      case 8: // Rating dropdown
        final chosen = await showFloxTvPickerModal<String>(
          context: context,
          title: 'Filter by Rating',
          currentValue: _selectedRatingFilter,
          returnFocusNode: _rootFocus,
          options: [
            for (final r in _ratingFilterOptions)
              FloxTvOption<String>(
                value: r,
                label: r == 'All' ? 'All Ratings' : r,
              ),
          ],
        );
        if (chosen != null && chosen != _selectedRatingFilter && mounted) {
          setState(() {
            _selectedRatingFilter = chosen;
            _minRating = switch (chosen) {
              '8+ ★' => 8.0,
              '7+ ★' => 7.0,
              '6+ ★' => 6.0,
              'Unrated' => -1.0,
              _ => 0.0,
            };
          });
          await _reloadItems(resetOffset: true);
        }
        break;
    }
    if (mounted && !_isEditingSearch) {
      _requestRootFocus();
    }
  }

  Future<void> _activateSidebarIndex(int index) async {
    if (index < 0 || index >= _accordionEntries.length) return;
    final entry = _accordionEntries[index];

    if (entry.isAdult && !ParentalControlService.instance.isAdultUnlocked) {
      final ok = await ParentalControlService.instance.ensureParentalAccess(
        context,
        isAdultFlag: true,
        group: entry.label,
      );
      if (!ok || !mounted) return;
    }

    setState(() {
      _expandGridView = false;
      _filterMode = 'all';
      _focusedCarouselRow = 0;
      _focusedCarouselCol = 0;
      _focusedGridIndex = 0;

      if (entry.isAll) {
        _selectedGroup = 'All';
        _selectedSidebarIndex = 0;
        _focusedSidebarIndex = 0;
      } else if (entry.isParentGroup) {
        if (_expandedGroups.contains(entry.parentKey)) {
          _expandedGroups.remove(entry.parentKey);
        } else {
          _expandedGroups.add(entry.parentKey);
        }
        _rebuildAccordionEntries();
        final newPos = _accordionEntries.indexWhere(
          (e) => e.isParentGroup && e.parentKey == entry.parentKey,
        );
        final resolved = newPos >= 0 ? newPos : index;
        _selectedSidebarIndex = resolved;
        _focusedSidebarIndex = resolved;
        _selectedGroup = entry.groupQuery;
      } else {
        _selectedSidebarIndex = index;
        _focusedSidebarIndex = index;
        _selectedGroup = entry.groupQuery;
      }
    });

    unawaited(_reloadItems(resetOffset: true));
  }

  void _enterSearchEditing() {
    setState(() {
      _showSearchBar = true;
      _isEditingSearch = true;
      _searchFocusNode.canRequestFocus = true;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_searchFocusNode.context != null && _searchFocusNode.canRequestFocus) {
        _searchFocusNode.requestFocus();
        SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      }
    });
  }

  void _exitSearchEditing() {
    if (!_isEditingSearch && !_searchFocusNode.canRequestFocus) return;
    setState(() {
      _isEditingSearch = false;
      _searchFocusNode.canRequestFocus = false;
      _zone = _BrowserZone.sidebar;
      _focusedSidebarIndex =
          _selectedSidebarIndex.clamp(0, math.max(0, _sidebarCount - 1));
    });
    _searchFocusNode.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    _requestRootFocus();
  }

  void _scrollSidebarTo(int index) {
    if (!_sidebarScroll.hasClients) return;
    final pos = _sidebarScroll.position;
    final itemTop = index * _sidebarRowHeight;
    final itemBottom = itemTop + _sidebarRowHeight;
    final current = pos.pixels;
    final viewport = pos.viewportDimension;
    double? target;
    if (itemTop < current) {
      target = itemTop;
    } else if (itemBottom > current + viewport) {
      target = itemBottom - viewport;
    }
    if (target != null) {
      _sidebarScroll.jumpTo(target.clamp(0.0, pos.maxScrollExtent));
    }
  }

  void _scrollGridTo(int index) {
    if (!_gridScroll.hasClients || _gridViewportWidth <= 0) return;
    final pos = _gridScroll.position;
    final gridWidth = math.max(100.0, _gridViewportWidth - 36.0);
    final cardWidth = (gridWidth - (14.0 * (_gridColumns - 1))) / _gridColumns;
    final cardHeight = cardWidth / (16 / 9);
    final rowExtent = cardHeight + 14.0;
    final row = index ~/ _gridColumns;
    final rowTop = 10.0 + row * rowExtent;
    final rowBottom = rowTop + cardHeight;
    final current = pos.pixels;
    final viewport = pos.viewportDimension;
    double? target;
    if (rowTop < current) {
      target = rowTop;
    } else if (rowBottom > current + viewport) {
      target = rowBottom - viewport;
    }
    if (target != null) {
      _gridScroll.jumpTo(target.clamp(0.0, pos.maxScrollExtent));
    }
    if (index >= _items.length - 10 && _items.length < _totalCount) {
      unawaited(_loadMore());
    }
  }

  Future<void> _showItemActionMenu(FloxVodItem item) async {
    final isFav = _favoriteIds.contains(item.id);
    await showFloxDialogWithFocusRestore<void>(
      context: context,
      returnFocusNode: _rootFocus,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF121A2B),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: _accentCyan.withValues(alpha: 0.45)),
        ),
        title: Text(
          item.name,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            ListTile(
              leading: Icon(
                isFav ? Icons.star_border : Icons.star,
                color: _accentCyan,
              ),
              title: Text(
                isFav ? 'Remove from Favorites' : 'Add to Favorites',
                style: const TextStyle(color: Colors.white),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                await FloxIptvDatabase.instance.toggleFavorite(
                  itemId: item.id,
                  kind: item.kind,
                  name: item.name,
                  groupName: item.group,
                  logo: item.posterUrl,
                );
                final favs = await FloxIptvDatabase.instance.getFavoriteIds(_kind);
                if (mounted) setState(() => _favoriteIds = favs);
              },
            ),
            ListTile(
              leading: Icon(
                item.isHidden ? Icons.visibility : Icons.visibility_off,
                color: _accentPink,
              ),
              title: Text(
                item.isHidden ? 'Unhide from Catalog' : 'Hide Item',
                style: const TextStyle(color: Colors.white),
              ),
              onTap: () async {
                Navigator.pop(ctx);
                await FloxIptvDatabase.instance.setVodHidden(
                  item.id,
                  item.kind,
                  !item.isHidden,
                );
                await _reloadItems(resetOffset: false);
              },
            ),
          ],
        ),
      ),
    );
    if (mounted) _requestRootFocus();
  }

  void _openItemDetails(
    FloxVodItem item, {
    int? rowIndex,
    int? colIndex,
    int? gridIndex,
  }) {
    _stopInlineTrailer(notify: false);
    setState(() {
      _zone = _BrowserZone.grid;
      if (rowIndex != null) _focusedCarouselRow = rowIndex;
      if (colIndex != null) _focusedCarouselCol = colIndex;
      if (gridIndex != null) _focusedGridIndex = gridIndex;
      _setFocusedItem(item);
    });
    Navigator.of(context)
        .push(
          MaterialPageRoute(
            builder: (_) => FloxVodDetailsScreen(item: item),
          ),
        )
        .then((_) {
          if (!mounted) return;
          setState(() {
            _zone = _BrowserZone.grid;
            if (!_isCarouselMode && _items.isNotEmpty) {
              _focusedGridIndex = _focusedGridIndex.clamp(0, _items.length - 1);
              _setFocusedItem(_items[_focusedGridIndex]);
            }
          });
          _requestRootFocus();
        });
  }

  /// Step 1 for [TvBackScope]: dismiss search editing or expanded grid view.
  bool _dismissVodOverlay() {
    if (!mounted || _isPopping) return true;
    if (_isEditingSearch) {
      _exitSearchEditing();
      return true;
    }
    if (_expandGridView) {
      setState(() {
        _expandGridView = false;
        _zone = _BrowserZone.grid;
      });
      unawaited(_reloadItems(resetOffset: false));
      return true;
    }
    return false;
  }

  /// Step 2 for [TvBackScope]: return focus from content zones to the top bar.
  bool _returnVodToTopBar() {
    if (!mounted || _isPopping) return true;
    if (_zone == _BrowserZone.grid ||
        _zone == _BrowserZone.filters ||
        _zone == _BrowserZone.modeToggle ||
        _zone == _BrowserZone.sidebar) {
      _stopInlineTrailer(notify: false);
      setState(() {
        _zone = _BrowserZone.header;
        _focusedHeaderIndex = 0;
      });
      return true;
    }
    return false;
  }

  Future<void> _activateFilterChip(int index) async {
    switch (index) {
      case 0: // Sort
        final chosen = await showFloxTvPickerModal<String>(
          context: context,
          title: 'Sort ${_kind == 'series' ? 'Series' : 'Movies'}',
          currentValue: _sortBy,
          returnFocusNode: _rootFocus,
          options: [
            for (final s in _sortOptions)
              FloxTvOption<String>(value: s.id, label: s.label),
          ],
        );
        if (chosen != null && chosen != _sortBy && mounted) {
          setState(() => _sortBy = chosen);
          await _reloadItems(resetOffset: true);
        }
        break;
      case 1: // Genre
        final visibleGenres = FloxGenres.visibleForProfile(
          isKid: ParentalControlService.instance.isKidProfile,
          explicitBlockedGenres: ParentalControlService.instance.blockedGenres,
        );
        final chosen = await showFloxTvPickerModal<String>(
          context: context,
          title: 'Filter by Genre',
          currentValue: _selectedGenre,
          returnFocusNode: _rootFocus,
          options: [
            for (final g in visibleGenres)
              FloxTvOption<String>(
                value: g.isAll ? 'All' : g.label,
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
        if (chosen != null && chosen != _selectedGenre && mounted) {
          if (chosen != 'All' &&
              FloxRatingsFilterChip.isGenreNameLocked(chosen)) {
            final ok = await FloxRatingsFilterChip.ensureGenreUnlocked(
              context,
              chosen,
            );
            if (!ok || !mounted) break;
          }
          setState(() => _selectedGenre = chosen);
          await _reloadItems(resetOffset: true);
        }
        break;
      case 2: // Year
        final chosen = await showFloxTvPickerModal<String>(
          context: context,
          title: 'Filter by Year',
          currentValue: _selectedYear,
          returnFocusNode: _rootFocus,
          options: [
            for (final y in _yearOptions)
              FloxTvOption<String>(
                value: y,
                label: y == 'All' ? 'All Years' : y,
              ),
          ],
        );
        if (chosen != null && chosen != _selectedYear && mounted) {
          setState(() => _selectedYear = chosen);
          await _reloadItems(resetOffset: true);
        }
        break;
      case 3: // Reset
        _resetAllFilters();
        break;
      case 4: // Ratings (PIN-based)
        await FloxRatingsFilterChip.openPicker(
          context,
          returnFocusNode: _rootFocus,
          onChanged: () {
            if (!mounted) return;
            if (!ParentalControlService.instance.isAdultUnlocked &&
                _selectedGenre != 'All' &&
                ParentalControlService.instance.isAdultLabel(_selectedGenre)) {
              setState(() => _selectedGenre = 'All');
            }
            unawaited(_loadInitial());
          },
        );
        break;
      case 5: // Adult (18+) toggle
        if (!_adultOnly && !ParentalControlService.instance.isAdultUnlocked) {
          final ok = await ParentalControlService.instance.ensureParentalAccess(
            context,
            isAdultFlag: true,
            group: 'Adult (18+)',
          );
          if (!ok || !mounted) break;
        }
        setState(() {
          _adultOnly = !_adultOnly;
        });
        await _reloadItems(resetOffset: true);
        break;
      case 6: // Font Size
        await FloxFontSizeFilterChip.openPicker(
          context,
          returnFocusNode: _rootFocus,
        );
        if (mounted) setState(() {});
        break;
      case 7: // Hidden toggle
        setState(() {
          _filterMode = _filterMode == 'hidden' ? 'all' : 'hidden';
          _selectedGroup = 'All';
          _expandGridView = false;
          _zone = _BrowserZone.grid;
        });
        await _reloadItems(resetOffset: true);
        break;
      case 8: // Back to Poster Rows
        setState(() {
          _expandGridView = false;
          _filterMode = 'all';
          _selectedGroup = 'All';
          _selectedSidebarIndex = 0;
          _focusedSidebarIndex = 0;
          _focusedFilterIndex = 0;
          _focusedCarouselRow = 0;
          _focusedCarouselCol = 0;
        });
        await _reloadItems(resetOffset: true);
        break;
    }
    if (mounted && !_isEditingSearch) {
      _requestRootFocus();
    }
  }

  void _ensureHeaderItemVisible(int index) {
    if (index < 0 || index >= _headerItemKeys.length) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final ctx = _headerItemKeys[index].currentContext;
      if (ctx != null) {
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.5,
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
        );
      }
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    if (!mounted || _isPopping) return KeyEventResult.ignored;
    if (event is KeyUpEvent) return KeyEventResult.ignored;
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }

    final key = event.logicalKey;

    if (_isEditingSearch) {
      if (isTvBackKey(key) || key == LogicalKeyboardKey.arrowDown) {
        if (event is KeyDownEvent) {
          _exitSearchEditing();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    if (isTvBackKey(key)) {
      return KeyEventResult.ignored;
    }

    final isSelect = isTvSelectKey(key) || key == LogicalKeyboardKey.space;
    final isMenu = isTvMenuKey(key);
    final isArrowLeft = key == LogicalKeyboardKey.arrowLeft;
    final isArrowRight = key == LogicalKeyboardKey.arrowRight;
    final isArrowUp = key == LogicalKeyboardKey.arrowUp;
    final isArrowDown = key == LogicalKeyboardKey.arrowDown;

    if (!isSelect &&
        !isMenu &&
        !isArrowLeft &&
        !isArrowRight &&
        !isArrowUp &&
        !isArrowDown) {
      return KeyEventResult.ignored;
    }

    switch (_zone) {
      case _BrowserZone.header:
        if (isArrowLeft) {
          if (_focusedHeaderIndex > 0) {
            final next = _focusedHeaderIndex - 1;
            setState(() => _focusedHeaderIndex = next);
            _ensureHeaderItemVisible(next);
          } else {
            final targetSide = _selectedSidebarIndex
                .clamp(0, math.max<int>(0, _sidebarCount - 1))
                .toInt();
            setState(() {
              _zone = _BrowserZone.sidebar;
              _focusedSidebarIndex = targetSide;
            });
            _scrollSidebarTo(targetSide);
          }
          return KeyEventResult.handled;
        }
        if (isArrowRight) {
          if (_focusedHeaderIndex < _headerItemCount - 1) {
            final next = _focusedHeaderIndex + 1;
            setState(() => _focusedHeaderIndex = next);
            _ensureHeaderItemVisible(next);
          }
          return KeyEventResult.handled;
        }
        if (isArrowDown) {
          if (_focusedHeaderIndex <= 3) {
            setState(() {
              _zone = _BrowserZone.modeToggle;
              _focusedModeIndex = _modeIndexForKind(_kind);
            });
          } else {
            setState(() {
              _zone = _BrowserZone.filters;
              _focusedFilterIndex = 0;
            });
          }
          return KeyEventResult.handled;
        }
        if (isSelect && event is KeyDownEvent) {
          unawaited(_activateHeaderIndex(_focusedHeaderIndex));
          return KeyEventResult.handled;
        }
        return KeyEventResult.handled;

      case _BrowserZone.sidebar:
        if (isArrowUp) {
          if (_focusedSidebarIndex <= 0) {
            setState(() {
              _zone = _BrowserZone.header;
              _focusedHeaderIndex = 0;
            });
          } else {
            final next = _focusedSidebarIndex - 1;
            setState(() => _focusedSidebarIndex = next);
            _scrollSidebarTo(next);
          }
          return KeyEventResult.handled;
        }
        if (isArrowDown) {
          final maxIdx = math.max(0, _sidebarCount - 1);
          final next = math.min(maxIdx, _focusedSidebarIndex + 1);
          setState(() => _focusedSidebarIndex = next);
          _scrollSidebarTo(next);
          return KeyEventResult.handled;
        }
        if (isArrowLeft) {
          // Universal Back/Left Contract: Left never pops the route.
          return KeyEventResult.handled;
        }
        if (isArrowRight) {
          if (_isCarouselMode) {
            final cats = _carouselCategories;
            final targetRow = _focusedCarouselRow.clamp(0, cats.length - 1);
            final key = _rowCacheKey(cats[targetRow]);
            final rowItems = _carouselItemsCache[key] ?? const <FloxVodItem>[];
            final targetCol = rowItems.isNotEmpty
                ? _focusedCarouselCol.clamp(0, rowItems.length - 1)
                : 0;
            _scheduleCarouselLoad(cats[targetRow]);
            setState(() {
              _zone = _BrowserZone.grid;
              _focusedCarouselRow = targetRow;
              _focusedCarouselCol = targetCol;
              if (rowItems.isNotEmpty) _setFocusedItem(rowItems[targetCol]);
            });
            _scrollCarouselTo(targetRow, targetCol);
          } else if (_items.isNotEmpty) {
            final targetGrid = _focusedGridIndex.clamp(0, _items.length - 1);
            setState(() {
              _zone = _BrowserZone.grid;
              _focusedGridIndex = targetGrid;
              _setFocusedItem(_items[targetGrid]);
            });
            _scrollGridTo(targetGrid);
          } else {
            setState(() {
              _zone = _BrowserZone.modeToggle;
              _focusedModeIndex = _modeIndexForKind(_kind);
            });
          }
          return KeyEventResult.handled;
        }
        if (isSelect && event is KeyDownEvent) {
          unawaited(_activateSidebarIndex(_focusedSidebarIndex));
          return KeyEventResult.handled;
        }
        return KeyEventResult.handled;

      case _BrowserZone.modeToggle:
        if (isArrowUp) {
          setState(() {
            _zone = _BrowserZone.header;
            _focusedHeaderIndex = 0;
          });
          return KeyEventResult.handled;
        }
        if (isArrowLeft) {
          if (_focusedModeIndex > 0) {
            setState(() => _focusedModeIndex--);
          } else {
            final targetSide = _selectedSidebarIndex
                .clamp(0, math.max<int>(0, _sidebarCount - 1))
                .toInt();
            setState(() {
              _zone = _BrowserZone.sidebar;
              _focusedSidebarIndex = targetSide;
            });
            _scrollSidebarTo(targetSide);
          }
          return KeyEventResult.handled;
        }
        if (isArrowRight) {
          if (_focusedModeIndex < 2) {
            setState(() => _focusedModeIndex++);
          } else {
            setState(() {
              _zone = _BrowserZone.filters;
              _focusedFilterIndex = 0;
            });
          }
          return KeyEventResult.handled;
        }
        if (isArrowDown) {
          if (_isCarouselMode && _carouselCategories.isNotEmpty) {
            setState(() => _zone = _BrowserZone.grid);
            _scrollCarouselTo(_focusedCarouselRow, _focusedCarouselCol);
          } else if (_items.isNotEmpty) {
            setState(() => _zone = _BrowserZone.grid);
            _scrollGridTo(_focusedGridIndex);
          } else {
            setState(() => _zone = _BrowserZone.sidebar);
          }
          return KeyEventResult.handled;
        }
        if (isSelect && event is KeyDownEvent) {
          final targetKind = _focusedModeIndex == 1
              ? 'movie'
              : (_focusedModeIndex == 2 ? 'series' : 'all');
          unawaited(_switchKind(targetKind));
          return KeyEventResult.handled;
        }
        return KeyEventResult.handled;

      case _BrowserZone.filters:
        if (isArrowUp) {
          setState(() {
            _zone = _BrowserZone.header;
            _focusedHeaderIndex = 2;
          });
          return KeyEventResult.handled;
        }
        if (isArrowLeft) {
          if (_focusedFilterIndex > 0) {
            setState(() => _focusedFilterIndex--);
          } else {
            setState(() {
              _zone = _BrowserZone.modeToggle;
              _focusedModeIndex = 2;
            });
          }
          return KeyEventResult.handled;
        }
        if (isArrowRight) {
          if (_focusedFilterIndex < _activeFilterChipCount - 1) {
            setState(() => _focusedFilterIndex++);
          }
          return KeyEventResult.handled;
        }
        if (isArrowDown) {
          if (_isCarouselMode && _carouselCategories.isNotEmpty) {
            setState(() => _zone = _BrowserZone.grid);
            _scrollCarouselTo(_focusedCarouselRow, _focusedCarouselCol);
          } else if (_items.isNotEmpty) {
            setState(() => _zone = _BrowserZone.grid);
            _scrollGridTo(_focusedGridIndex);
          }
          return KeyEventResult.handled;
        }
        if (isSelect && event is KeyDownEvent) {
          unawaited(_activateFilterChip(_focusedFilterIndex));
          return KeyEventResult.handled;
        }
        return KeyEventResult.handled;

      case _BrowserZone.grid:
        if (_isCarouselMode) {
          final cats = _carouselCategories;
          if (cats.isEmpty) {
            setState(() => _zone = _BrowserZone.sidebar);
            return KeyEventResult.handled;
          }
          final row = _focusedCarouselRow.clamp(0, cats.length - 1);
          final cat = cats[row];
          final key = _rowCacheKey(cat);
          final rowItems = _carouselItemsCache[key] ?? const <FloxVodItem>[];
          final col = rowItems.isNotEmpty
              ? _focusedCarouselCol.clamp(0, rowItems.length - 1)
              : 0;

          if (isArrowLeft) {
            if (_focusedCarouselViewAll || col == 0) {
              _stopInlineTrailer(notify: false);
              final targetSide = _selectedSidebarIndex
                  .clamp(0, math.max<int>(0, _sidebarCount - 1))
                  .toInt();
              setState(() {
                _focusedCarouselViewAll = false;
                _zone = _BrowserZone.sidebar;
                _focusedSidebarIndex = targetSide;
              });
              _scrollSidebarTo(targetSide);
            } else {
              final nextCol = col - 1;
              setState(() {
                _focusedCarouselCol = nextCol;
                _setFocusedItem(rowItems[nextCol]);
              });
              _scrollCarouselTo(row, nextCol);
            }
            return KeyEventResult.handled;
          }
          if (isArrowRight) {
            if (_focusedCarouselViewAll) {
              return KeyEventResult.handled;
            }
            if (col + 1 < rowItems.length) {
              final nextCol = col + 1;
              setState(() {
                _focusedCarouselCol = nextCol;
                _setFocusedItem(rowItems[nextCol]);
              });
              _scrollCarouselTo(row, nextCol);
            }
            return KeyEventResult.handled;
          }
          if (isArrowUp) {
            if (!_focusedCarouselViewAll) {
              setState(() => _focusedCarouselViewAll = true);
              return KeyEventResult.handled;
            }
            if (row > 0) {
              final nextRow = row - 1;
              final nextCat = cats[nextRow];
              final nextItems =
                  _carouselItemsCache[_rowCacheKey(nextCat)] ?? const <FloxVodItem>[];
              final nextCol = nextItems.isNotEmpty
                  ? col.clamp(0, nextItems.length - 1)
                  : 0;
              _scheduleCarouselLoad(nextCat);
              setState(() {
                _focusedCarouselViewAll = false;
                _focusedCarouselRow = nextRow;
                _focusedCarouselCol = nextCol;
                if (nextItems.isNotEmpty) _setFocusedItem(nextItems[nextCol]);
              });
              _scrollCarouselTo(nextRow, nextCol);
            } else {
              _stopInlineTrailer(notify: false);
              setState(() {
                _focusedCarouselViewAll = false;
                _zone = _BrowserZone.modeToggle;
                _focusedModeIndex = _modeIndexForKind(_kind);
              });
            }
            return KeyEventResult.handled;
          }
          if (isArrowDown) {
            if (_focusedCarouselViewAll) {
              setState(() => _focusedCarouselViewAll = false);
              _scrollCarouselTo(row, col);
              return KeyEventResult.handled;
            }
            if (row + 1 < cats.length) {
              final nextRow = row + 1;
              final nextCat = cats[nextRow];
              final nextItems =
                  _carouselItemsCache[_rowCacheKey(nextCat)] ?? const <FloxVodItem>[];
              final nextCol = nextItems.isNotEmpty
                  ? col.clamp(0, nextItems.length - 1)
                  : 0;
              _scheduleCarouselLoad(nextCat);
              if (nextRow + 1 < cats.length) {
                _scheduleCarouselLoad(cats[nextRow + 1]);
              }
              setState(() {
                _focusedCarouselRow = nextRow;
                _focusedCarouselCol = nextCol;
                if (nextItems.isNotEmpty) _setFocusedItem(nextItems[nextCol]);
              });
              _scrollCarouselTo(nextRow, nextCol);
            }
            return KeyEventResult.handled;
          }
          if (isMenu && event is KeyDownEvent && rowItems.isNotEmpty) {
            unawaited(_showItemActionMenu(rowItems[col]));
            return KeyEventResult.handled;
          }
          if (isSelect && event is KeyDownEvent) {
            if (_focusedCarouselViewAll) {
              setState(() {
                _focusedCarouselViewAll = false;
                _selectedGroup = cat.uniqueKey;
                _expandGridView = true;
                _filterMode = 'all';
                _focusedGridIndex = 0;
              });
              unawaited(_reloadItems(resetOffset: true));
              return KeyEventResult.handled;
            }
            if (rowItems.isNotEmpty) {
              _openItemDetails(rowItems[col], rowIndex: row, colIndex: col);
            } else {
              _scheduleCarouselLoad(cat, force: true);
            }
            return KeyEventResult.handled;
          }
          return KeyEventResult.handled;
        }

        final gridCount = _items.length;
        if (gridCount == 0) {
          setState(() {
            _zone = _BrowserZone.sidebar;
            _focusedSidebarIndex =
                _selectedSidebarIndex.clamp(0, math.max(0, _sidebarCount - 1));
          });
          return KeyEventResult.handled;
        }
        final idx = _focusedGridIndex.clamp(0, gridCount - 1);
        final col = idx % _gridColumns;
        if (isArrowLeft) {
          if (col == 0) {
            _stopInlineTrailer(notify: false);
            final targetSide = _selectedSidebarIndex
                .clamp(0, math.max<int>(0, _sidebarCount - 1))
                .toInt();
            setState(() {
              _zone = _BrowserZone.sidebar;
              _focusedSidebarIndex = targetSide;
            });
            _scrollSidebarTo(targetSide);
          } else {
            final next = idx - 1;
            setState(() {
              _focusedGridIndex = next;
              _setFocusedItem(_items[next]);
            });
            _scrollGridTo(next);
          }
          return KeyEventResult.handled;
        }
        if (isArrowRight) {
          if (col < _gridColumns - 1 && idx + 1 < gridCount) {
            final next = idx + 1;
            setState(() {
              _focusedGridIndex = next;
              _setFocusedItem(_items[next]);
            });
            _scrollGridTo(next);
          }
          return KeyEventResult.handled;
        }
        if (isArrowUp) {
          if (idx - _gridColumns >= 0) {
            final next = idx - _gridColumns;
            setState(() {
              _focusedGridIndex = next;
              _setFocusedItem(_items[next]);
            });
            _scrollGridTo(next);
          } else {
            _stopInlineTrailer(notify: false);
            setState(() {
              _zone = _BrowserZone.modeToggle;
              _focusedModeIndex = _modeIndexForKind(_kind);
            });
          }
          return KeyEventResult.handled;
        }
        if (isArrowDown) {
          if (idx + _gridColumns < gridCount) {
            final next = idx + _gridColumns;
            setState(() {
              _focusedGridIndex = next;
              _setFocusedItem(_items[next]);
            });
            _scrollGridTo(next);
          } else if (idx < gridCount - 1 &&
              (idx ~/ _gridColumns) < ((gridCount - 1) ~/ _gridColumns)) {
            final next = gridCount - 1;
            setState(() {
              _focusedGridIndex = next;
              _setFocusedItem(_items[next]);
            });
            _scrollGridTo(next);
          }
          return KeyEventResult.handled;
        }
        if (isMenu && event is KeyDownEvent) {
          unawaited(_showItemActionMenu(_items[idx]));
          return KeyEventResult.handled;
        }
        if (isSelect && event is KeyDownEvent) {
          _openItemDetails(_items[idx], gridIndex: idx);
          return KeyEventResult.handled;
        }
        return KeyEventResult.handled;
    }
  }

  @override
  Widget build(BuildContext context) {
    return TvBackScope(
      canPop: false,
      onDismissOverlay: _dismissVodOverlay,
      onReturnToTopBar: _returnVodToTopBar,
      onBeforePop: () {
        _isPopping = true;
        _stopInlineTrailer(notify: false);
      },
      onPop: widget.onBack,
      child: Focus(
        focusNode: _rootFocus,
        autofocus: true,
        onKeyEvent: _handleKeyEvent,
        child: Scaffold(
          backgroundColor: _bgDark,
          body: SafeArea(
            child: Row(
              children: [
                _buildCategoryAccordion(),
                Expanded(child: _buildMainContent()),
              ],
            ),
          ),
        ),
      ),
    );
  }

  /// Column 2: Collapsible language/region category accordion.
  Widget _buildCategoryAccordion() {
    final screenW = MediaQuery.sizeOf(context).width;
    final accordionWidth = (screenW * 0.25).clamp(245.0, 315.0);

    return ExcludeFocus(
      excluding: true,
      child: Container(
        width: accordionWidth,
        decoration: BoxDecoration(
          color: _accordionDark,
          border: Border(
            right: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(14, 14, 12, 10),
              child: Row(
                children: [
                  const Icon(
                    Icons.video_library_rounded,
                    size: 18,
                    color: _accentCyan,
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      _kind == 'series'
                          ? 'VOD • SERIES'
                          : (_kind == 'movie' ? 'VOD • MOVIES' : 'VOD • ALL'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _accentCyan,
                        fontSize: FloxTypography.sectionHeaderSize,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 1.0,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
                    decoration: BoxDecoration(
                      color: const Color(0x1E00D4FF),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: _accentCyan.withValues(alpha: 0.35),
                      ),
                    ),
                    child: Text(
                      '${_groups.length}',
                      style: const TextStyle(
                        color: _accentCyan,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
            Expanded(
              child: _accordionEntries.isEmpty && _loading
                  ? const Center(
                      child: SizedBox(
                        width: 24,
                        height: 24,
                        child: CircularProgressIndicator(
                          strokeWidth: 2.4,
                          color: _accentCyan,
                        ),
                      ),
                    )
                  : ListView.builder(
                      controller: _sidebarScroll,
                      padding: const EdgeInsets.fromLTRB(10, 2, 10, 12),
                      itemCount: _accordionEntries.length,
                      itemBuilder: (context, idx) {
                        final entry = _accordionEntries[idx];
                        final isFocused = !_isEditingSearch &&
                            _zone == _BrowserZone.sidebar &&
                            _focusedSidebarIndex == idx;
                        final isSelected = _selectedSidebarIndex == idx ||
                            (entry.isAll &&
                                _selectedGroup == 'All' &&
                                _filterMode == 'all');
                        return SizedBox(
                          height: _sidebarRowHeight,
                          child: _AccordionCategoryRow(
                            entry: entry,
                            selected: isSelected,
                            focused: isFocused,
                            isLoading: entry.isChild &&
                                _carouselLoading.any(
                                  (k) => k.endsWith(
                                    '::${entry.kind}::${_sortBy}::${entry.label}',
                                  ),
                                ),
                            onTap: () {
                              setState(() {
                                _zone = _BrowserZone.sidebar;
                                _focusedSidebarIndex = idx;
                              });
                              unawaited(_activateSidebarIndex(idx));
                              _requestRootFocus();
                            },
                          ),
                        );
                      },
                    ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildStatusBar() {
    final selectedCat = _findCategoryByKey(_selectedGroup);
    final activeLabel = _selectedGroup == 'All'
        ? 'All Categories'
        : (_selectedGroup.startsWith('__SMART__:')
            ? (_smartBucketByKey[_selectedGroup]?.label ??
                _selectedGroup.substring('__SMART__:'.length))
            : (_selectedGroup.startsWith('__GROUP__:')
                ? _selectedGroup.substring('__GROUP__:'.length)
                : (selectedCat?.name ?? _selectedGroup)));
    return Container(
      padding: const EdgeInsets.fromLTRB(16, 5, 16, 5),
      decoration: BoxDecoration(
        color: const Color(0xFF080E1A),
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.05)),
        ),
      ),
      child: Row(
        children: [
          Icon(
            _isRefreshingCategories ? Icons.sync_rounded : Icons.bolt_rounded,
            size: 13,
            color: _isRefreshingCategories
                ? _accentCyan
                : _accentCyan.withValues(alpha: 0.72),
          ),
          const SizedBox(width: 6),
          Expanded(
            child: Text(
              '$_statusText  •  $activeLabel',
              maxLines: _statusText.contains('403') ? 3 : 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: _statusText.contains('403')
                    ? const Color(0xFFFFB74D)
                    : Colors.white.withValues(alpha: 0.65),
                fontSize: 11.5,
                fontWeight: FontWeight.w600,
              ),
            ),
          ),
          if (_stalkerChallengeUrl != null &&
              _stalkerChallengeUrl!.isNotEmpty) ...[
            const SizedBox(width: 10),
            Focus(
              focusNode: _verifyBrowserFocusNode,
              onKeyEvent: (_, event) {
                if (event is KeyDownEvent &&
                    (event.logicalKey == LogicalKeyboardKey.select ||
                        event.logicalKey == LogicalKeyboardKey.enter)) {
                  unawaited(
                    _openVisibleStalkerWebViewPrompt(_stalkerChallengeUrl!),
                  );
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: Builder(
                builder: (ctx) {
                  final focused = Focus.of(ctx).hasFocus;
                  return InkWell(
                    borderRadius: BorderRadius.circular(999),
                    onTap: () => unawaited(
                      _openVisibleStalkerWebViewPrompt(_stalkerChallengeUrl!),
                    ),
                    child: Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 4,
                      ),
                      decoration: BoxDecoration(
                        color: focused
                            ? kFloxTvFocusFill
                            : kFloxTvFocusFill.withValues(alpha: 0.16),
                        borderRadius: BorderRadius.circular(999),
                        border: Border.all(
                          color: kFloxTvFocusFill,
                          width: focused ? 2 : 1,
                        ),
                      ),
                      child: Text(
                        'Verify in Browser',
                        style: TextStyle(
                          color: focused ? kFloxTvInvertedText : _accentCyan,
                          fontSize: 11,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  );
                },
              ),
            ),
          ],
        ],
      ),
    );
  }

  Future<void> _openVisibleStalkerWebViewPrompt(String url) async {
    final controller = WebViewController()
      ..setJavaScriptMode(JavaScriptMode.unrestricted)
      ..loadRequest(Uri.parse(url));

    final retry = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (dialogCtx) {
        final doneFocus = FocusNode(debugLabel: 'stalker_wv_done');
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (doneFocus.canRequestFocus) doneFocus.requestFocus();
        });
        return Dialog(
          backgroundColor: const Color(0xFF0A1220),
          insetPadding: const EdgeInsets.all(24),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: BorderSide(color: _accentCyan.withValues(alpha: 0.45)),
          ),
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: SizedBox(
              width: 900,
              height: 560,
              child: Column(
                children: [
                  Padding(
                    padding: const EdgeInsets.fromLTRB(16, 12, 16, 10),
                    child: Row(
                      children: [
                        const Icon(
                          Icons.verified_user_rounded,
                          color: _accentCyan,
                          size: 18,
                        ),
                        const SizedBox(width: 8),
                        const Expanded(
                          child: Text(
                            'Complete Verification & Retry VOD',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: 14,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        FocusTraversalOrder(
                          order: const NumericFocusOrder(1),
                          child: Focus(
                            focusNode: doneFocus,
                            onKeyEvent: (_, ev) {
                              if (ev is KeyDownEvent &&
                                  (ev.logicalKey == LogicalKeyboardKey.select ||
                                      ev.logicalKey ==
                                          LogicalKeyboardKey.enter)) {
                                Navigator.of(dialogCtx).pop(true);
                                return KeyEventResult.handled;
                              }
                              return KeyEventResult.ignored;
                            },
                            child: Builder(
                              builder: (c) {
                                final f = Focus.of(c).hasFocus;
                                return FilledButton(
                                  style: FilledButton.styleFrom(
                                    backgroundColor: f
                                        ? kFloxTvFocusFill
                                        : _accentCyan.withValues(alpha: 0.2),
                                    foregroundColor:
                                        f ? kFloxTvInvertedText : _accentCyan,
                                  ),
                                  onPressed: () =>
                                      Navigator.of(dialogCtx).pop(true),
                                  child: const Text('Done — Retry VOD'),
                                );
                              },
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FocusTraversalOrder(
                          order: const NumericFocusOrder(2),
                          child: TextButton(
                            onPressed: () => Navigator.of(dialogCtx).pop(false),
                            child: const Text(
                              'Close',
                              style: TextStyle(color: Colors.white70),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: ClipRRect(
                      borderRadius: const BorderRadius.vertical(
                        bottom: Radius.circular(14),
                      ),
                      child: WebViewWidget(controller: controller),
                    ),
                  ),
                ],
              ),
            ),
          ),
        );
      },
    );
    if (retry == true && mounted) {
      StalkerPortalClient.clearHandshakeCache();
      await _loadInitial(forceCategoryRefresh: true);
    }
  }

  void _openVodOmAiOverlay() {
    unawaited(
      showOmAiOverlay(
        context: context,
        currentScreenContext: OmAiScreenContext.vod,
        activeProfileId: FloxProfileStorage.activeProfileId,
        returnFocusNode: _omAiFocusNode,
        onAction: (action) {
          if (!mounted) return;
          switch (action.kind) {
            case OmAiAction.kindGenre:
              setState(() {
                _selectedGenre = action.value;
                _expandGridView = true;
                if (action.secondaryValue == 'Top Rated') {
                  _sortBy = 'rating';
                }
              });
              unawaited(_reloadItems(resetOffset: true));
            case OmAiAction.kindEra:
              final low = action.value.toLowerCase();
              setState(() {
                if (low.contains('2026')) {
                  _selectedYear = '2026';
                  _sortBy = 'recent';
                } else if (low.contains('top rated')) {
                  _sortBy = 'rating';
                } else if (low.contains('kannada') ||
                    low.contains('telugu') ||
                    low.contains('hindi')) {
                  _selectedLanguage = 'Hindi';
                }
                _expandGridView = true;
              });
              unawaited(_reloadItems(resetOffset: true));
            case OmAiAction.kindSearch:
              setState(() {
                _searchQuery = action.value;
                _searchCtrl.text = action.value;
                _expandGridView = true;
              });
              unawaited(_reloadItems(resetOffset: true));
            case OmAiAction.kindOpenSort:
              unawaited(_activateFilterChip(0));
            case OmAiAction.kindOpenYear:
              unawaited(_activateFilterChip(2));
            case OmAiAction.kindOpenRatings:
              unawaited(_activateFilterChip(4));
            case OmAiAction.kindToggleAdult:
              unawaited(_activateFilterChip(5));
            case OmAiAction.kindOpenTextSize:
              unawaited(_activateFilterChip(6));
            case OmAiAction.kindToggleHidden:
              unawaited(_activateFilterChip(7));
            case OmAiAction.kindResetFilters:
              _resetAllFilters();
          }
        },
      ),
    );
  }

  /// Top VOD header bar consolidating Back, Search, All, Provider, Recent,
  /// Favorites, Refresh, Language dropdown, and Rating dropdown as compact #00D4FF pills.
  Widget _buildVodHeaderBar() {
    final providerLabel = _allProvidersMode
        ? 'All'
        : (_primeProfile?.name ?? 'None');
    final headerItems = <({IconData icon, String label, bool active, bool isDropdown})>[
      (icon: Icons.arrow_back_rounded, label: 'Back', active: false, isDropdown: false),
      (
        icon: Icons.search_rounded,
        label: 'Search',
        active: _showSearchBar || _searchQuery.isNotEmpty,
        isDropdown: false,
      ),
      (
        icon: Icons.apps_rounded,
        label: 'All',
        active: _filterMode == 'all' && _selectedGroup == 'All',
        isDropdown: false,
      ),
      (
        icon: Icons.dns_outlined,
        label: 'Provider: $providerLabel',
        active: _allProvidersMode || _primeProfile != null,
        isDropdown: true,
      ),
      (
        icon: Icons.schedule_rounded,
        label: 'Recent',
        active: _filterMode == 'recent',
        isDropdown: false,
      ),
      (
        icon: Icons.star_rounded,
        label: 'Favorites',
        active: _filterMode == 'favorites',
        isDropdown: false,
      ),
      (
        icon: _isRefreshingCategories ? Icons.sync_rounded : Icons.refresh_rounded,
        label: _isRefreshingCategories ? 'Syncing' : 'Refresh',
        active: _isRefreshingCategories,
        isDropdown: false,
      ),
      (
        icon: Icons.translate_rounded,
        label: 'Language: $_selectedLanguage',
        active: _selectedLanguage != 'All',
        isDropdown: true,
      ),
      (
        icon: Icons.star_half_rounded,
        label: 'Rating: $_selectedRatingFilter',
        active: _selectedRatingFilter != 'All',
        isDropdown: true,
      ),
    ];

    return Container(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 6),
      decoration: BoxDecoration(
        color: const Color(0xFF0A1120),
        border: Border(
          bottom: BorderSide(color: Colors.white.withValues(alpha: 0.06)),
        ),
      ),
      child: Row(
        children: [
          Expanded(
            child: ExcludeFocus(
              excluding: true,
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: [
                    for (int i = 0; i < headerItems.length; i++) ...[
                      KeyedSubtree(
                        key: _headerItemKeys[i],
                        child: _VodFilterChip(
                          icon: headerItems[i].icon,
                          label: headerItems[i].isDropdown
                              ? '${headerItems[i].label} ▾'
                              : (i == 0 || i == 1 || i == 6
                                  ? ''
                                  : headerItems[i].label),
                          active: headerItems[i].active,
                          focused: !_isEditingSearch &&
                              _zone == _BrowserZone.header &&
                              _focusedHeaderIndex == i,
                          onTap: () {
                            if (!mounted || _isPopping) return;
                            if (i == 0) {
                              _returnToPreviousScreen();
                              return;
                            }
                            setState(() {
                              _zone = _BrowserZone.header;
                              _focusedHeaderIndex = i;
                            });
                            _ensureHeaderItemVisible(i);
                            unawaited(_activateHeaderIndex(i));
                            if (i != 1) _requestRootFocus();
                          },
                        ),
                      ),
                      if (i < headerItems.length - 1) const SizedBox(width: 8),
                    ],
                  ],
                ),
              ),
            ),
          ),
          const SizedBox(width: 10),
          OmAiOrbPillButton(
            focusNode: _omAiFocusNode,
            height: 36,
            onTap: _openVodOmAiOverlay,
            onMoveRight: () => _avatarFocusNode.requestFocus(),
          ),
          const SizedBox(width: 8),
          OmAiProfileAvatarButton(
            focusNode: _avatarFocusNode,
            size: 36,
            onMoveLeft: () => _omAiFocusNode.requestFocus(),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar() {
    final sortLabel = _sortOptions
        .firstWhere((s) => s.id == _sortBy, orElse: () => _sortOptions.first)
        .label;
    final hasNonDefaultFilter = _sortBy != 'recent' ||
        _selectedGenre != 'All' ||
        _selectedYear != 'All' ||
        _minRating != 0 ||
        _selectedRatingFilter != 'All' ||
        _selectedLanguage != 'All' ||
        _adultOnly ||
        _selectedGroup != 'All' ||
        _filterMode != 'all' ||
        _searchQuery.isNotEmpty;

    final chips = <({String label, bool active, IconData? icon})>[
      (label: 'Sort: $sortLabel', active: _sortBy != 'recent', icon: Icons.sort),
      (
        label: _selectedGenre == 'All' ? 'Genre' : _selectedGenre,
        active: _selectedGenre != 'All',
        icon: Icons.category_outlined,
      ),
      (
        label: _selectedYear == 'All' ? 'Year' : _selectedYear,
        active: _selectedYear != 'All',
        icon: Icons.calendar_today_outlined,
      ),
      (label: 'Reset', active: hasNonDefaultFilter, icon: Icons.restart_alt),
      (
        label: FloxRatingsFilterChip.currentLabel(),
        active: ParentalControlService.instance.effectiveMaxRating.isNotEmpty,
        icon: FloxRatingsFilterChip.isMatureTierLocked()
            ? Icons.lock_outline_rounded
            : Icons.shield_outlined,
      ),
      (
        label: 'Adult (18+)',
        active: _adultOnly,
        icon: Icons.explicit_rounded,
      ),
      (
        label: 'Text: ${FloxExtendedSettingsStore.appFontSize}',
        active: FloxExtendedSettingsStore.appFontSize != 10,
        icon: Icons.format_size_rounded,
      ),
      (
        label: 'Hidden',
        active: _filterMode == 'hidden',
        icon: Icons.visibility_off_outlined,
      ),
      if (_hasBackToRowsChip)
        (label: 'Back to Rows', active: true, icon: Icons.view_carousel_outlined),
    ];

    return ExcludeFocus(
      excluding: true,
      child: Container(
        padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
        decoration: BoxDecoration(
          color: const Color(0xFF0A1120),
          border: Border(
            bottom: BorderSide(color: Colors.white.withValues(alpha: 0.08)),
          ),
        ),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: Row(
            children: [
              _VodModeTogglePill(
                kind: _kind,
                moviesCount: _cachedMovieCount,
                seriesCount: _cachedSeriesCount,
                unifiedVodOnly: _isUnifiedStalker,
                zoneFocused: !_isEditingSearch && _zone == _BrowserZone.modeToggle,
                focusedIndex: _focusedModeIndex,
                onSelectAll: () {
                  setState(() {
                    _zone = _BrowserZone.modeToggle;
                    _focusedModeIndex = 0;
                  });
                  unawaited(_switchKind('all'));
                  _requestRootFocus();
                },
                onSelectMovies: () {
                  setState(() {
                    _zone = _BrowserZone.modeToggle;
                    _focusedModeIndex = 1;
                  });
                  unawaited(_switchKind('movie'));
                  _requestRootFocus();
                },
                onSelectSeries: () {
                  setState(() {
                    _zone = _BrowserZone.modeToggle;
                    _focusedModeIndex = 2;
                  });
                  unawaited(_switchKind('series'));
                  _requestRootFocus();
                },
              ),
              const SizedBox(width: 12),
              for (int i = 0; i < chips.length; i++) ...[
                _VodFilterChip(
                  icon: chips[i].icon,
                  label: chips[i].label,
                  active: chips[i].active,
                  focused: !_isEditingSearch &&
                      _zone == _BrowserZone.filters &&
                      _focusedFilterIndex == i,
                  onTap: () {
                    setState(() {
                      _zone = _BrowserZone.filters;
                      _focusedFilterIndex = i;
                    });
                    unawaited(_activateFilterChip(i));
                  },
                ),
                if (i < chips.length - 1) const SizedBox(width: 7),
              ],
            ],
          ),
        ),
      ),
    );
  }

  Future<void> _openStalkerDiagnosticFromVod() async {
    final profile = _primeProfile;
    if (profile == null || !mounted) return;
    await showStalkerDiagnosticModal(context, sources: [profile]);
    if (!mounted) return;
    await _refreshPrimeReserveCatalog();
  }

  Widget _buildStalkerDiagnosticBanner() {
    final profile = _primeProfile;
    final err = _stalkerErrorText;
    if (profile == null ||
        !FloxIptvDatabase.isStalkerSource(profile) ||
        err == null ||
        err.isEmpty ||
        _loading) {
      return const SizedBox.shrink();
    }
    return Container(
      margin: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
      decoration: BoxDecoration(
        color: const Color(0xFF2B1810),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: const Color(0xFFF59E0B).withValues(alpha: 0.65),
        ),
      ),
      child: Row(
        children: [
          const Icon(
            Icons.warning_amber_rounded,
            size: 18,
            color: Color(0xFFFBBF24),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              '${profile.name} VOD unavailable: $err',
              maxLines: 2,
              overflow: TextOverflow.ellipsis,
              style: const TextStyle(
                color: Color(0xFFFDE68A),
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
          const SizedBox(width: 10),
          GestureDetector(
            onTap: () => unawaited(_openStalkerDiagnosticFromVod()),
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
              decoration: BoxDecoration(
                color: kFloxTvFocusFill,
                borderRadius: BorderRadius.circular(8),
              ),
              child: const Text(
                'Run Diagnostic (TEST)',
                style: TextStyle(
                  color: kFloxTvInvertedText,
                  fontSize: 11.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildMainContent() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildVodHeaderBar(),
        _buildTopBar(),
        _buildStatusBar(),
        _buildStalkerDiagnosticBanner(),
        if (_showSearchBar)
          ExcludeFocus(
            excluding: !_isEditingSearch,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 10, 16, 0),
              child: Container(
                height: 40,
                padding: const EdgeInsets.symmetric(horizontal: 12),
                decoration: BoxDecoration(
                  color: const Color(0xFF141D2F),
                  borderRadius: BorderRadius.circular(10),
                  border: Border.all(
                    color: _isEditingSearch
                        ? _accentCyan
                        : Colors.white.withValues(alpha: 0.16),
                    width: _isEditingSearch ? 2.0 : 1.0,
                  ),
                ),
                child: Row(
                  children: [
                    Icon(
                      Icons.search,
                      size: 18,
                      color: _isEditingSearch ? _accentCyan : Colors.white60,
                    ),
                    const SizedBox(width: 8),
                    Expanded(
                      child: TvClickToEditField(
                        controller: _searchCtrl,
                        focusNode: _searchFocusNode,
                        hint: 'Search ${_kind == 'series' ? 'series' : 'movies'}...',
                        isDense: true,
                        fillColor: Colors.transparent,
                        style: const TextStyle(color: Colors.white, fontSize: 14),
                        textInputAction: TextInputAction.search,
                        onChanged: (val) {
                          setState(() => _searchQuery = val.trim());
                          unawaited(_reloadItems(resetOffset: true));
                        },
                        onSubmitted: (val) {
                          setState(() => _searchQuery = val.trim());
                          unawaited(_reloadItems(resetOffset: true));
                          _exitSearchEditing();
                        },
                      ),
                    ),
                    if (_searchCtrl.text.isNotEmpty)
                      GestureDetector(
                        onTap: () {
                          _searchCtrl.clear();
                          setState(() {
                            _searchQuery = '';
                            _showSearchBar = false;
                          });
                          unawaited(_reloadItems(resetOffset: true));
                          _exitSearchEditing();
                        },
                        child: const Icon(Icons.close, size: 18, color: Colors.white60),
                      ),
                  ],
                ),
              ),
            ),
          ),
        Expanded(
          child: ExcludeFocus(
            excluding: true,
            child: _loading
                ? const Center(
                    child: CircularProgressIndicator(color: _accentCyan),
                  )
                : _isCarouselMode
                    ? _buildCarouselPane()
                    : _items.isEmpty
                        ? _buildEmptyState()
                        : _buildPosterGrid(),
          ),
        ),
      ],
    );
  }

  Widget _buildEmptyState() {
    final hasProfile = _primeProfile != null;
    return Center(
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 28),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(
              Icons.video_library_outlined,
              size: 46,
              color: Colors.white.withValues(alpha: 0.32),
            ),
            const SizedBox(height: 12),
            Text(
              hasProfile
                  ? 'No ${_kind == 'series' ? 'series' : 'movies'} match this selection'
                  : 'No active VOD provider found',
              textAlign: TextAlign.center,
              style: const TextStyle(
                color: Colors.white70,
                fontSize: 15,
                fontWeight: FontWeight.w700,
              ),
            ),
            const SizedBox(height: 6),
            Text(
              hasProfile
                  ? 'Select a category from the left accordion or tap Refresh.'
                  : 'Add or enable an Xtream or Stalker playlist in Settings → Sources.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.45),
                fontSize: 12,
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildPosterGrid() {
    return LayoutBuilder(
      builder: (context, constraints) {
        _gridViewportWidth = constraints.maxWidth;
        return GridView.builder(
          controller: _gridScroll,
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 26),
          gridDelegate: const SliverGridDelegateWithFixedCrossAxisCount(
            crossAxisCount: _gridColumns,
            childAspectRatio: 16 / 9,
            crossAxisSpacing: 14,
            mainAxisSpacing: 14,
          ),
          itemCount: _items.length,
          itemBuilder: (context, idx) {
            final item = _items[idx];
            final isFocused = !_isEditingSearch &&
                _zone == _BrowserZone.grid &&
                _focusedGridIndex == idx;
            return FloxVodPosterCard(
              item: item,
              isFavorite: _favoriteIds.contains(item.id),
              focused: isFocused,
              inlineTrailerController: isFocused &&
                      _inlineTrailerReady &&
                      _inlineTrailerTargetKey == item.id
                  ? _inlineTrailerController
                  : null,
              onTap: () => _openItemDetails(item, gridIndex: idx),
              onLongPress: () {
                setState(() {
                  _zone = _BrowserZone.grid;
                  _focusedGridIndex = idx;
                  _setFocusedItem(item);
                });
                unawaited(_showItemActionMenu(item));
              },
            );
          },
        );
      },
    );
  }

  /// Stacked horizontal 16:9 poster rows for the selected group or sub-category.
  Widget _buildCarouselPane() {
    final cats = _carouselCategories;
    if (cats.isEmpty) return _buildEmptyState();

    return ListView.builder(
      controller: _carouselVerticalScroll,
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 28),
      itemCount: cats.length,
      itemBuilder: (context, rowIdx) {
        final cat = cats[rowIdx];
        final cacheKey = _rowCacheKey(cat);
        final rowItems = _carouselItemsCache[cacheKey];
        final isRowLoading = _carouselLoading.contains(cacheKey);
        final rowError = _carouselErrors[cacheKey];
        final displayCount = _itemCountByKey[cat.uniqueKey] ?? cat.count;

        if (rowItems == null &&
            !isRowLoading &&
            !_carouselQueued.contains(cacheKey) &&
            !_carouselFailed.contains(cacheKey)) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (mounted) _scheduleCarouselLoad(cat);
          });
        }

        final hCtrl = _carouselRowScroll(rowIdx);
        final isRowFocused = !_isEditingSearch &&
            _zone == _BrowserZone.grid &&
            _focusedCarouselRow == rowIdx;

        return SizedBox(
          height: _carouselRowHeight,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.only(bottom: 6),
                child: Row(
                  children: [
                    Container(
                      width: 3,
                      height: 15,
                      margin: const EdgeInsets.only(right: 8),
                      decoration: BoxDecoration(
                        color: isRowFocused
                            ? _accentCyan
                            : _accentCyan.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(2),
                      ),
                    ),
                    Flexible(
                      child: Text(
                        cat.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: isRowFocused ? Colors.white : Colors.white.withValues(alpha: 0.9),
                          fontSize: 14.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.2,
                        ),
                      ),
                    ),
                    if (cat.isSeries) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 6,
                          vertical: 1.5,
                        ),
                        decoration: BoxDecoration(
                          color: _accentPink.withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(5),
                          border: Border.all(
                            color: _accentPink.withValues(alpha: 0.55),
                            width: 0.8,
                          ),
                        ),
                        child: const Text(
                          'SERIES',
                          style: TextStyle(
                            color: Color(0xFFFF8AB4),
                            fontSize: 9.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 0.6,
                          ),
                        ),
                      ),
                    ],
                    const Spacer(),
                    if (displayCount > 0) ...[
                      const SizedBox(width: 8),
                      Container(
                        padding: const EdgeInsets.symmetric(
                          horizontal: 8,
                          vertical: 2,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0x2200D4FF),
                          borderRadius: BorderRadius.circular(999),
                          border: Border.all(color: const Color(0x5500D4FF)),
                        ),
                        child: Text(
                          '$displayCount',
                          style: const TextStyle(
                            color: _accentCyan,
                            fontSize: 11,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                    const SizedBox(width: 10),
                    Builder(
                      builder: (context) {
                        final isViewAllFocused = !_isEditingSearch &&
                            _zone == _BrowserZone.grid &&
                            _focusedCarouselRow == rowIdx &&
                            _focusedCarouselViewAll;
                        return GestureDetector(
                          onTap: () {
                            setState(() {
                              _focusedCarouselViewAll = false;
                              _selectedGroup = cat.uniqueKey;
                              _expandGridView = true;
                              _filterMode = 'all';
                              _focusedGridIndex = 0;
                            });
                            unawaited(_reloadItems(resetOffset: true));
                          },
                          child: AnimatedContainer(
                            duration: kFloxFocusDuration,
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 4,
                            ),
                            decoration: BoxDecoration(
                              color: isViewAllFocused
                                  ? kFloxTvFocusFill
                                  : Colors.white.withValues(alpha: 0.05),
                              borderRadius: BorderRadius.circular(999),
                              border: Border.all(
                                color: isViewAllFocused
                                    ? kFloxTvAccent
                                    : const Color(0x4400D4FF),
                                width: isViewAllFocused ? 2.0 : 1.0,
                              ),
                              boxShadow: isViewAllFocused
                                  ? kFloxTvDoubleRingShadows
                                  : null,
                            ),
                            child: Text(
                              'View All →',
                              style: TextStyle(
                                color: isViewAllFocused
                                    ? kFloxTvInvertedText
                                    : _accentCyan,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        );
                      },
                    ),
                  ],
                ),
              ),
              Expanded(
                child: (rowItems == null || isRowLoading) && (rowItems?.isEmpty ?? true)
                    ? const Align(
                        alignment: Alignment.centerLeft,
                        child: Padding(
                          padding: EdgeInsets.only(left: 14),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SizedBox(
                                width: 18,
                                height: 18,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2.0,
                                  color: _accentCyan,
                                ),
                              ),
                              SizedBox(width: 10),
                              Text(
                                'Loading category...',
                                style: TextStyle(
                                  color: Colors.white54,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      )
                    : (rowItems == null || rowItems.isEmpty)
                        ? Align(
                            alignment: Alignment.centerLeft,
                            child: GestureDetector(
                              onTap: () => _scheduleCarouselLoad(cat, force: true),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: Colors.white.withValues(alpha: 0.04),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: Colors.white.withValues(alpha: 0.1),
                                  ),
                                ),
                                child: Text(
                                  rowError != null
                                      ? '$rowError • Tap to retry'
                                      : 'No titles in this category',
                                  style: const TextStyle(
                                    color: Colors.white60,
                                    fontSize: 12,
                                  ),
                                ),
                              ),
                            ),
                          )
                        : ListView.builder(
                            controller: hCtrl,
                            scrollDirection: Axis.horizontal,
                            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
                            itemCount: rowItems.length,
                            itemBuilder: (context, colIdx) {
                              final item = rowItems[colIdx];
                              final isFocused = !_isEditingSearch &&
                                  _zone == _BrowserZone.grid &&
                                  _focusedCarouselRow == rowIdx &&
                                  _focusedCarouselCol == colIdx;
                              return Padding(
                                padding: const EdgeInsets.only(right: _carouselCardGap),
                                child: Center(
                                  child: SizedBox(
                                    width: _carouselCardWidth,
                                    height: _carouselCardHeight,
                                    child: FloxVodPosterCard(
                                      item: item,
                                      isFavorite: _favoriteIds.contains(item.id),
                                      focused: isFocused,
                                      inlineTrailerController: isFocused &&
                                              _inlineTrailerReady &&
                                              _inlineTrailerTargetKey == item.id
                                          ? _inlineTrailerController
                                          : null,
                                      onTap: () => _openItemDetails(
                                        item,
                                        rowIndex: rowIdx,
                                        colIndex: colIdx,
                                      ),
                                      onLongPress: () {
                                        setState(() {
                                          _zone = _BrowserZone.grid;
                                          _focusedCarouselRow = rowIdx;
                                          _focusedCarouselCol = colIdx;
                                          _setFocusedItem(item);
                                        });
                                        unawaited(_showItemActionMenu(item));
                                      },
                                    ),
                                  ),
                                ),
                              );
                            },
                          ),
              ),
              const SizedBox(height: 8),
            ],
          ),
        );
      },
    );
  }
}

class _VodModeTogglePill extends StatelessWidget {
  final String kind;
  final int moviesCount;
  final int seriesCount;
  final bool unifiedVodOnly;
  final bool zoneFocused;
  final int focusedIndex;
  final VoidCallback onSelectAll;
  final VoidCallback onSelectMovies;
  final VoidCallback onSelectSeries;

  const _VodModeTogglePill({
    required this.kind,
    required this.moviesCount,
    required this.seriesCount,
    this.unifiedVodOnly = false,
    required this.zoneFocused,
    required this.focusedIndex,
    required this.onSelectAll,
    required this.onSelectMovies,
    required this.onSelectSeries,
  });

  Widget _segment({
    required String label,
    required IconData icon,
    required bool selected,
    required bool focused,
    required VoidCallback onTap,
  }) {
    final fg = focused
        ? kFloxTvInvertedText
        : (selected ? kFloxTvAccent : Colors.white70);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        Icon(icon, size: 14, color: fg),
        const SizedBox(width: 5),
        Text(
          label,
          style: TextStyle(
            color: fg,
            fontSize: 12,
            fontWeight: focused || selected ? FontWeight.w800 : FontWeight.w600,
          ),
        ),
      ],
    );
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: onTap,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 90),
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: focused
              ? kFloxTvFocusFill
              : (selected ? const Color(0x2800D4FF) : Colors.transparent),
          borderRadius: BorderRadius.circular(16),
          border: focused
              ? Border.all(color: kFloxTvAccent, width: 1.8)
              : null,
          boxShadow: focused ? kFloxTvDoubleRingShadows : const [],
        ),
        child: focused
            ? IconTheme.merge(
                data: const IconThemeData(color: kFloxTvInvertedText),
                child: DefaultTextStyle.merge(
                  style: const TextStyle(
                    color: kFloxTvInvertedText,
                    fontWeight: FontWeight.w800,
                  ),
                  child: content,
                ),
              )
            : content,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    if (unifiedVodOnly) {
      return Container(
        padding: const EdgeInsets.all(3),
        decoration: BoxDecoration(
          color: const Color(0xFF101A2D),
          borderRadius: BorderRadius.circular(20),
          border: Border.all(
            color: kFloxTvAccent.withValues(alpha: 0.35),
            width: 1.1,
          ),
        ),
        child: _segment(
          label: moviesCount > 0 ? 'VOD Hub ($moviesCount)' : 'VOD Hub',
          icon: Icons.video_library_rounded,
          selected: true,
          focused: zoneFocused,
          onTap: onSelectAll,
        ),
      );
    }
    final isAll = kind == 'all';
    final isMovies = kind == 'movie';
    final isSeries = kind == 'series';
    return Container(
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: const Color(0xFF101A2D),
        borderRadius: BorderRadius.circular(20),
        border: Border.all(
          color: kFloxTvAccent.withValues(alpha: 0.35),
          width: 1.1,
        ),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          _segment(
            label: 'All',
            icon: Icons.apps_rounded,
            selected: isAll,
            focused: zoneFocused && focusedIndex == 0,
            onTap: onSelectAll,
          ),
          const SizedBox(width: 2),
          _segment(
            label: moviesCount > 0 ? 'Movies ($moviesCount)' : 'Movies',
            icon: Icons.movie_outlined,
            selected: isMovies,
            focused: zoneFocused && focusedIndex == 1,
            onTap: onSelectMovies,
          ),
          const SizedBox(width: 2),
          _segment(
            label: seriesCount > 0 ? 'Series ($seriesCount)' : 'Series',
            icon: Icons.tv_rounded,
            selected: isSeries,
            focused: zoneFocused && focusedIndex == 2,
            onTap: onSelectSeries,
          ),
        ],
      ),
    );
  }
}

class _VodFilterChip extends StatefulWidget {
  final IconData? icon;
  final String label;
  final bool active;
  final bool focused;
  final VoidCallback onTap;

  const _VodFilterChip({
    this.icon,
    required this.label,
    required this.active,
    required this.focused,
    required this.onTap,
  });

  @override
  State<_VodFilterChip> createState() => _VodFilterChipState();
}

class _VodFilterChipState extends State<_VodFilterChip> {
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    final focused = widget.focused;
    final active = widget.active;
    final fg = focused
        ? kFloxTvInvertedText
        : (active || _hovered ? const Color(0xFF8BE9FF) : Colors.white70);
    final content = Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (!focused && active) ...[
          Container(
            width: 5,
            height: 5,
            decoration: BoxDecoration(
              color: kFloxTvFocusFill.withValues(alpha: 0.85),
              shape: BoxShape.circle,
            ),
          ),
          const SizedBox(width: 5),
        ],
        if (widget.icon != null) ...[
          Icon(widget.icon, size: 13.5, color: fg),
          if (widget.label.isNotEmpty) const SizedBox(width: 5),
        ],
        if (widget.label.isNotEmpty)
          ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 220),
            child: Text(
              widget.label,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: fg,
                fontSize: 11.5,
                fontWeight: focused ? FontWeight.w800 : FontWeight.w700,
              ),
            ),
          ),
      ],
    );

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        child: AnimatedScale(
          scale: focused ? 1.04 : 1.0,
          duration: kFloxFocusDuration,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 13, vertical: 7),
            decoration: ShapeDecoration(
              color: focused
                  ? kFloxTvFocusFill
                  : active
                      ? const Color(0xFF0C1D2E)
                      : _hovered
                          ? Colors.white.withValues(alpha: 0.11)
                          : kFloxGlassSurfaceSubtle,
              shape: FloxSlantedRoundedBorder(
                radius: 12,
                slant: kFloxSlantFactor,
                side: BorderSide(
                  color: focused
                      ? Colors.white
                      : active
                          ? kFloxTvFocusFill.withValues(alpha: 0.45)
                          : _hovered
                              ? kFloxTvFocusFill.withValues(alpha: 0.55)
                              : kFloxHairlineBorder,
                  width: focused ? 2.0 : 1.0,
                ),
              ),
              shadows: focused ? const [kFloxTvFocusGlow] : null,
            ),
            child: focused
                ? IconTheme.merge(
                    data: const IconThemeData(color: kFloxTvInvertedText),
                    child: DefaultTextStyle.merge(
                      style: const TextStyle(
                        color: kFloxTvInvertedText,
                        fontWeight: FontWeight.w800,
                      ),
                      child: content,
                    ),
                  )
                : content,
          ),
        ),
      ),
    );
  }
}

class _VodAccordionEntry {
  final String label;
  final String groupQuery;
  final int badgeCount;
  final String kind; // '' | 'movie' | 'series'
  final bool isAll;
  final bool isAdult;
  final bool isParentGroup;
  final bool isExpanded;
  final bool isChild;
  final bool isSmartBucket;
  final String smartBucketId;
  final String parentKey;
  final List<_VodCategoryRef> subCategories;

  const _VodAccordionEntry({
    required this.label,
    required this.groupQuery,
    required this.badgeCount,
    this.kind = '',
    this.isAll = false,
    this.isAdult = false,
    this.isParentGroup = false,
    this.isExpanded = false,
    this.isChild = false,
    this.isSmartBucket = false,
    this.smartBucketId = '',
    this.parentKey = '',
    this.subCategories = const [],
  });
}

class _AccordionCategoryRow extends StatelessWidget {
  final _VodAccordionEntry entry;
  final bool selected;
  final bool focused;
  final bool isLoading;
  final VoidCallback onTap;

  const _AccordionCategoryRow({
    required this.entry,
    required this.selected,
    required this.focused,
    required this.isLoading,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    final fg = focused
        ? kFloxTvInvertedText
        : selected
            ? kFloxTvAccent
            : Colors.white.withValues(alpha: entry.isChild ? 0.8 : 0.92);

    final IconData leadingIcon;
    if (entry.isAll) {
      leadingIcon = Icons.apps_rounded;
    } else if (entry.isParentGroup) {
      leadingIcon = entry.isExpanded
          ? Icons.keyboard_arrow_up_rounded
          : Icons.keyboard_arrow_down_rounded;
    } else if (entry.isSmartBucket) {
      switch (entry.smartBucketId) {
        case 'all':
          leadingIcon = Icons.layers_rounded;
          break;
        case 'latest':
          leadingIcon = Icons.new_releases_rounded;
          break;
        case '4k':
          leadingIcon = Icons.four_k_rounded;
          break;
        case 'classics':
          leadingIcon = Icons.history_rounded;
          break;
        case 'series':
          leadingIcon = Icons.tv_rounded;
          break;
        default:
          leadingIcon = Icons.auto_awesome_rounded;
      }
    } else {
      leadingIcon = Icons.subdirectory_arrow_right_rounded;
    }

    final showBadge = entry.badgeCount > 0 || entry.isParentGroup || entry.isAll;

    final rowContent = Row(
      children: [
        Icon(leadingIcon, size: entry.isParentGroup ? 18 : 15, color: fg),
        const SizedBox(width: 8),
        Expanded(
          child: Text(
            entry.label,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: fg,
              fontSize: entry.isChild ? 12 : 12.5,
              fontWeight: focused || entry.isParentGroup || entry.isAll || selected
                  ? FontWeight.w800
                  : FontWeight.w600,
              letterSpacing: entry.isParentGroup ? 0.4 : 0.1,
            ),
          ),
        ),
        if (entry.isChild && entry.kind == 'series')
          Container(
            margin: const EdgeInsets.only(right: 5),
            padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
            decoration: BoxDecoration(
              color: focused
                  ? kFloxTvInvertedText.withValues(alpha: 0.16)
                  : const Color(0x28FF4D8D),
              borderRadius: BorderRadius.circular(4),
              border: Border.all(
                color: focused
                    ? kFloxTvInvertedText.withValues(alpha: 0.3)
                    : const Color(0x88FF4D8D),
                width: 0.7,
              ),
            ),
            child: Text(
              'SERIES',
              style: TextStyle(
                color: focused ? kFloxTvInvertedText : const Color(0xFFFF8AB4),
                fontSize: 8.5,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.4,
              ),
            ),
          ),
        if (entry.isAdult && !ParentalControlService.instance.isAdultUnlocked) ...[
          Padding(
            padding: const EdgeInsets.only(right: 5),
            child: Icon(
              Icons.lock_rounded,
              size: 13,
              color: focused ? kFloxTvInvertedText : const Color(0xFFEF4444),
            ),
          ),
        ],
        if (isLoading)
          Padding(
            padding: const EdgeInsets.only(left: 4),
            child: SizedBox(
              width: 12,
              height: 12,
              child: CircularProgressIndicator(
                strokeWidth: 1.8,
                color: focused ? kFloxTvInvertedText : kFloxTvAccent,
              ),
            ),
          )
        else if (showBadge)
          Container(
            constraints: const BoxConstraints(minWidth: 22),
            padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
            alignment: Alignment.center,
            decoration: BoxDecoration(
              color: focused
                  ? kFloxTvInvertedText.withValues(alpha: 0.16)
                  : selected
                      ? kFloxTvAccent.withValues(alpha: 0.2)
                      : const Color(0xFF152947),
              borderRadius: BorderRadius.circular(999),
              border: Border.all(
                color: focused
                    ? kFloxTvInvertedText.withValues(alpha: 0.28)
                    : (entry.isParentGroup
                        ? kFloxTvAccent.withValues(alpha: 0.35)
                        : Colors.white12),
                width: 0.8,
              ),
            ),
            child: Text(
              '${entry.badgeCount}',
              style: TextStyle(
                color: focused
                    ? kFloxTvInvertedText
                    : selected
                        ? kFloxTvAccent
                        : Colors.white70,
                fontSize: 10.5,
                fontWeight: FontWeight.w800,
              ),
            ),
          ),
      ],
    );

    return Padding(
      padding: EdgeInsets.only(bottom: 5, left: entry.isChild ? 16 : 0),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: onTap,
        child: AnimatedScale(
          scale: focused ? 1.02 : 1.0,
          duration: const Duration(milliseconds: 100),
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 7),
            decoration: BoxDecoration(
              color: focused
                  ? kFloxTvFocusFill
                  : selected
                      ? const Color(0x2200D4FF)
                      : entry.isSmartBucket
                          ? const Color(0xFF0C1C34)
                          : entry.isChild
                              ? const Color(0xFF091324)
                              : const Color(0xFF0E1B31),
              borderRadius: BorderRadius.circular(entry.isChild ? 10 : 12),
              border: Border.all(
                color: focused
                    ? kFloxTvAccent
                    : selected
                        ? kFloxTvAccent.withValues(alpha: 0.5)
                        : entry.isSmartBucket
                            ? kFloxTvAccent.withValues(alpha: 0.24)
                            : const Color(0xFF1C304E),
                width: focused ? 2.0 : 1.0,
              ),
              boxShadow: focused ? kFloxTvDoubleRingShadows : const [],
            ),
            child: focused
                ? IconTheme.merge(
                    data: const IconThemeData(color: kFloxTvInvertedText),
                    child: DefaultTextStyle.merge(
                      style: const TextStyle(
                        color: kFloxTvInvertedText,
                        fontWeight: FontWeight.w800,
                      ),
                      child: rowContent,
                    ),
                  )
                : rowContent,
          ),
        ),
      ),
    );
  }
}

class FloxVodPosterCard extends StatefulWidget {
  final FloxVodItem item;
  final bool isFavorite;
  final bool focused;
  final VideoPlayerController? inlineTrailerController;
  final VoidCallback onTap;
  final VoidCallback? onLongPress;

  const FloxVodPosterCard({
    super.key,
    required this.item,
    this.isFavorite = false,
    required this.focused,
    this.inlineTrailerController,
    required this.onTap,
    this.onLongPress,
  });

  @override
  State<FloxVodPosterCard> createState() => _FloxVodPosterCardState();
}

class _FloxVodPosterCardState extends State<FloxVodPosterCard> {
  bool _hovered = false;

  String _extractYear(String raw) {
    final m = RegExp(r'\b(19|20)\d{2}\b').firstMatch(raw);
    return m?.group(0) ?? '';
  }

  String _formatScoreBadge(String raw) {
    final parsed = _FloxVodScreenState._parseVodNumericRating(raw);
    if (parsed <= 0) return '';
    return '★ ${parsed.toStringAsFixed(1)}';
  }

  @override
  Widget build(BuildContext context) {
    const cyan = kFloxTvAccent;
    final item = widget.item;
    final focused = widget.focused;
    final rawBackdrop = item.backdropUrl.trim();
    final rawPoster = item.posterUrl.trim();
    final hasRealBackdrop = rawBackdrop.isNotEmpty && rawBackdrop != rawPoster;
    final yearText = _extractYear(item.releaseDate);
    final scoreLabel = _formatScoreBadge(item.rating);
    final trailerReady = widget.inlineTrailerController != null &&
        widget.inlineTrailerController!.value.isInitialized;
    final trailerSize =
        trailerReady ? widget.inlineTrailerController!.value.size : Size.zero;

    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: widget.onTap,
        onLongPress: widget.onLongPress,
        child: AnimatedScale(
          scale: focused ? 1.04 : (_hovered ? 1.02 : 1.0),
          duration: const Duration(milliseconds: 140),
          curve: Curves.easeOutCubic,
          child: AnimatedContainer(
            duration: const Duration(milliseconds: 140),
            curve: Curves.easeOutCubic,
            decoration: BoxDecoration(
              color: const Color(0xFF121826),
              borderRadius: BorderRadius.circular(15),
              border: Border.all(
                color: focused
                    ? cyan
                    : (_hovered
                        ? cyan.withValues(alpha: 0.72)
                        : Colors.white.withValues(alpha: 0.12)),
                width: focused ? 3.5 : (_hovered ? 2.0 : 1.0),
              ),
              boxShadow: focused
                  ? const [
                      BoxShadow(
                        color: Color(0x8C00D4FF),
                        blurRadius: 16,
                        spreadRadius: 1,
                      ),
                    ]
                  : (_hovered
                      ? const [
                          BoxShadow(
                            color: Color(0x4400D4FF),
                            blurRadius: 10,
                            spreadRadius: 0.5,
                          ),
                        ]
                      : const []),
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(12),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  if (hasRealBackdrop)
                    FloxPosterArtwork(
                      primaryUrl: rawBackdrop,
                      secondaryUrl: rawPoster,
                      title: item.name,
                      fit: BoxFit.cover,
                      alignment: const Alignment(0.0, -0.35),
                      isBackdrop: true,
                      cacheWidth: 560,
                      showTitleInFallback: false,
                    )
                  else ...[
                    ImageFiltered(
                      imageFilter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                      child: FloxPosterArtwork(
                        primaryUrl: rawPoster,
                        title: item.name,
                        fit: BoxFit.cover,
                        alignment: const Alignment(0.0, -0.35),
                        cacheWidth: 160,
                        showTitleInFallback: false,
                      ),
                    ),
                    ColoredBox(color: Colors.black.withValues(alpha: 0.36)),
                    FloxPosterArtwork(
                      primaryUrl: rawPoster,
                      title: item.name,
                      fit: BoxFit.contain,
                      alignment: Alignment.center,
                      cacheWidth: 400,
                      showTitleInFallback: false,
                    ),
                  ],
                  if (trailerReady &&
                      trailerSize.width > 0 &&
                      trailerSize.height > 0)
                    Positioned.fill(
                      child: FittedBox(
                        fit: BoxFit.cover,
                        alignment: const Alignment(0.0, -0.35),
                        child: SizedBox(
                          width: trailerSize.width,
                          height: trailerSize.height,
                          child: VideoPlayer(widget.inlineTrailerController!),
                        ),
                      ),
                    ),
                  if (scoreLabel.isNotEmpty || item.isSeries)
                    Positioned(
                      top: 8,
                      left: 8,
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (scoreLabel.isNotEmpty)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.72),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: cyan.withValues(alpha: 0.55),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                scoreLabel,
                                style: const TextStyle(
                                  color: cyan,
                                  fontSize: 10,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          if (scoreLabel.isNotEmpty && item.isSeries)
                            const SizedBox(width: 5),
                          if (item.isSeries)
                            Container(
                              padding: const EdgeInsets.symmetric(
                                  horizontal: 6, vertical: 2),
                              decoration: BoxDecoration(
                                color: const Color(0xCC3B0F26),
                                borderRadius: BorderRadius.circular(6),
                                border: Border.all(
                                  color: const Color(0xBBFF4D8D),
                                  width: 0.8,
                                ),
                              ),
                              child: const Text(
                                'SERIES',
                                style: TextStyle(
                                  color: Color(0xFFFFA3C6),
                                  fontSize: 9,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 0.5,
                                ),
                              ),
                            ),
                        ],
                      ),
                    ),
                  Positioned(
                    top: 8,
                    right: 8,
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (trailerReady)
                          Container(
                            margin: const EdgeInsets.only(right: 4),
                            padding: const EdgeInsets.symmetric(
                                horizontal: 5, vertical: 2),
                            decoration: BoxDecoration(
                              color: Colors.black.withValues(alpha: 0.72),
                              borderRadius: BorderRadius.circular(5),
                              border: Border.all(
                                  color: cyan.withValues(alpha: 0.5),
                                  width: 0.7),
                            ),
                            child: const Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Icon(Icons.volume_off_rounded,
                                    size: 10, color: cyan),
                                SizedBox(width: 2),
                                Text(
                                  'PREVIEW',
                                  style: TextStyle(
                                    color: cyan,
                                    fontSize: 8.5,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 0.4,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        FloxPosterMaturityOverlay(
                          mediaId: item.tmdbId,
                          isTv: item.kind == 'series',
                          fallbackRating: ParentalControlService.instance
                                  .isAdultIptvText(item.group)
                              ? '18+'
                              : null,
                        ),
                        if (widget.isFavorite) ...[
                          const SizedBox(width: 4),
                          const Icon(Icons.star, size: 16, color: cyan),
                        ],
                      ],
                    ),
                  ),
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: 0,
                    child: Container(
                      padding: const EdgeInsets.fromLTRB(10, 26, 10, 8),
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          colors: [
                            Colors.transparent,
                            Colors.black.withValues(alpha: 0.55),
                            Colors.black.withValues(alpha: 0.92),
                          ],
                          stops: const [0.0, 0.48, 1.0],
                          begin: Alignment.topCenter,
                          end: Alignment.bottomCenter,
                        ),
                      ),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              item.name,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          if (yearText.isNotEmpty) ...[
                            const SizedBox(width: 8),
                            Text(
                              yearText,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.72),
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

class VodMetaBadge extends StatelessWidget {
  final String text;
  final bool highlight;

  const VodMetaBadge(this.text, {this.highlight = false});

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
      decoration: BoxDecoration(
        color: highlight
            ? const Color(0xFF00D4FF).withValues(alpha: 0.2)
            : Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(
          color: highlight
              ? const Color(0xFF00D4FF).withValues(alpha: 0.6)
              : Colors.white12,
        ),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: highlight ? const Color(0xFF00D4FF) : Colors.white70,
          fontSize: 11.5,
          fontWeight: FontWeight.w700,
        ),
      ),
    );
  }
}
