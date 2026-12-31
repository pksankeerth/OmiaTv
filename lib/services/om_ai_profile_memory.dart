import 'dart:convert';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Active screen context passed into OM AI so the assistant knows whether to
/// present Step 1 (Navigation) or skip directly to Step 2 (Contextual Choices).
enum OmAiScreenContext {
  home('HOME', 'Home'),
  liveTv('LIVE_TV', 'Live TV'),
  sportsHub('SPORTS_HUB', 'SportsHub'),
  vod('VOD', 'Movies & Series');

  final String wireName;
  final String label;
  const OmAiScreenContext(this.wireName, this.label);
}

/// Destination requested from Step 1 of OM AI on the Home screen.
enum OmAiDestination {
  liveTv,
  sportsHub,
  vod,
  continueWatching,
}

/// Structured command emitted by OM AI back to the active screen.
class OmAiAction {
  final String kind;
  final String value;
  final String? secondaryValue;
  final bool openOverlayAfterNavigate;

  const OmAiAction({
    required this.kind,
    this.value = '',
    this.secondaryValue,
    this.openOverlayAfterNavigate = false,
  });

  static const String kindSearch = 'search';
  static const String kindLanguage = 'language';
  static const String kindCategory = 'category';
  static const String kindSport = 'sport';
  static const String kindGenre = 'genre';
  static const String kindEra = 'era';
  static const String kindSurpriseMe = 'surprise_me';
  static const String kindBestStream = 'best_stream';
  static const String kindToggleVerified = 'toggle_verified';
  static const String kindOpenProvider = 'open_provider';
  static const String kindOpenRatings = 'open_ratings';
  static const String kindOpenTextSize = 'open_text_size';
  static const String kindOpenSort = 'open_sort';
  static const String kindOpenYear = 'open_year';
  static const String kindOpenRegion = 'open_region';
  static const String kindToggleAdult = 'toggle_adult';
  static const String kindToggleHidden = 'toggle_hidden';
  static const String kindResetFilters = 'reset_filters';
}

class OmAiVibeSuggestion {
  final String label;
  final String subtitle;
  final OmAiAction action;

  const OmAiVibeSuggestion({
    required this.label,
    required this.subtitle,
    required this.action,
  });
}

/// Per-profile silent pattern memory for OM AI.
/// Strictly isolated by `profileId` so LAN sync and Firebase sync never leak
/// taste signals across household profiles.
class OmAiProfileMemory {
  OmAiProfileMemory._();
  static final OmAiProfileMemory instance = OmAiProfileMemory._();

  static const String _keyPrefix = 'flox_';
  static const String _keySuffix = '_om_ai_pattern_v1';

  static const List<String> liveLanguages = <String>[
    'Kannada',
    'Telugu',
    'Hindi',
    'Tamil',
    'Malayalam',
    'English',
  ];

  static const List<String> liveCategories = <String>[
    'News',
    'Entertainment',
    'Movies',
    'Sports',
    'Kids',
    'Music',
  ];

  static const List<String> sportsLeagues = <String>[
    'Cricket',
    'Football',
    'NFL / NBA',
    'Live Matches Now',
  ];

  static const List<String> vodGenres = <String>[
    'Action',
    'Sci-Fi',
    'Romance',
    'Thriller',
    'Comedy',
    'Anime',
  ];

  static const List<String> vodEras = <String>[
    '2026 Releases',
    'Kannada / Telugu / Hindi Dub',
    'Top Rated',
  ];

  final ValueNotifier<int> revision = ValueNotifier<int>(0);
  final Map<String, Map<String, dynamic>> _cache = {};

  String? _pendingWelcomeProfileName;
  OmAiScreenContext? pendingOpenContextAfterNavigate;

  /// Marks the non-blocking Home welcome speech bubble to show once after
  /// profile unlock.
  void markWelcomePending(String profileName) {
    final clean = profileName.trim();
    _pendingWelcomeProfileName = clean.isEmpty ? 'Viewer' : clean;
  }

  /// Consumes the pending Home welcome greeting, returning the profile name
  /// once and clearing it so subsequent rebuilds don't replay the bubble.
  String? consumeWelcomePending() {
    final name = _pendingWelcomeProfileName;
    _pendingWelcomeProfileName = null;
    return name;
  }

  String _storageKey(String profileId) {
    final safeId = profileId.trim().isEmpty ? 'admin' : profileId.trim();
    return '$_keyPrefix${safeId}_$_keySuffix';
  }

  Map<String, dynamic> _emptyPattern() => <String, dynamic>{
        'liveLanguages': <String, int>{},
        'liveCategories': <String, int>{},
        'sportsLeagues': <String, int>{},
        'vodGenres': <String, int>{},
        'vodEras': <String, int>{},
        'recentQueries': <String>[],
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      };

  Future<Map<String, dynamic>> _load(String profileId) async {
    final safeId = profileId.trim().isEmpty ? 'admin' : profileId.trim();
    final existing = _cache[safeId];
    if (existing != null) return existing;

    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_storageKey(safeId));
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          final normalized = _normalizeMap(Map<String, dynamic>.from(decoded));
          _cache[safeId] = normalized;
          return normalized;
        }
      }
    } catch (e) {
      debugPrint('OmAiProfileMemory load warning: $e');
    }
    final empty = _emptyPattern();
    _cache[safeId] = empty;
    return empty;
  }

  Map<String, dynamic> _normalizeMap(Map<String, dynamic> raw) {
    Map<String, int> parseCounts(dynamic value) {
      final out = <String, int>{};
      if (value is Map) {
        value.forEach((k, v) {
          final key = k.toString().trim();
          final count = v is num ? v.toInt() : int.tryParse(v.toString()) ?? 0;
          if (key.isNotEmpty && count > 0) out[key] = count;
        });
      }
      return out;
    }

    final queries = <String>[];
    if (raw['recentQueries'] is List) {
      for (final item in (raw['recentQueries'] as List)) {
        final q = item.toString().trim();
        if (q.isNotEmpty && !queries.contains(q)) {
          queries.add(q);
        }
      }
    }

    return <String, dynamic>{
      'liveLanguages': parseCounts(raw['liveLanguages']),
      'liveCategories': parseCounts(raw['liveCategories']),
      'sportsLeagues': parseCounts(raw['sportsLeagues']),
      'vodGenres': parseCounts(raw['vodGenres']),
      'vodEras': parseCounts(raw['vodEras']),
      'recentQueries': queries.take(16).toList(),
      'updatedAt':
          (raw['updatedAt'] ?? DateTime.now().toUtc().toIso8601String())
              .toString(),
    };
  }

  Future<void> _save(String profileId, Map<String, dynamic> data) async {
    final safeId = profileId.trim().isEmpty ? 'admin' : profileId.trim();
    data['updatedAt'] = DateTime.now().toUtc().toIso8601String();
    _cache[safeId] = data;
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_storageKey(safeId), jsonEncode(data));
    } catch (e) {
      debugPrint('OmAiProfileMemory save warning: $e');
    }
    revision.value = revision.value + 1;
  }

  Future<void> recordSignal({
    required String profileId,
    String? liveLanguage,
    String? liveCategory,
    String? sportsLeague,
    String? vodGenre,
    String? vodEra,
    String? query,
  }) async {
    final data = await _load(profileId);
    void bump(String bucket, String? rawVal) {
      final val = rawVal?.trim() ?? '';
      if (val.isEmpty || val.toLowerCase() == 'all') return;
      final map = Map<String, int>.from(
        (data[bucket] as Map?)?.cast<String, int>() ?? const <String, int>{},
      );
      map[val] = (map[val] ?? 0) + 1;
      data[bucket] = map;
    }

    bump('liveLanguages', liveLanguage);
    bump('liveCategories', liveCategory);
    bump('sportsLeagues', sportsLeague);
    bump('vodGenres', vodGenre);
    bump('vodEras', vodEra);

    final q = query?.trim() ?? '';
    if (q.length >= 2) {
      final list = List<String>.from(
        (data['recentQueries'] as List?)?.cast<String>() ?? const <String>[],
      );
      list.removeWhere((item) => item.toLowerCase() == q.toLowerCase());
      list.insert(0, q);
      data['recentQueries'] = list.take(16).toList();
    }

    await _save(profileId, data);
  }

  String _topKey(Map<String, int> map, String fallback) {
    if (map.isEmpty) return fallback;
    String bestKey = fallback;
    int bestCount = -1;
    map.forEach((k, v) {
      if (v > bestCount) {
        bestCount = v;
        bestKey = k;
      }
    });
    return bestKey;
  }

  String _pivotKey(
    List<String> pool,
    Map<String, int> history,
    String avoid,
  ) {
    final unused = pool
        .where((item) => item != avoid && (history[item] ?? 0) == 0)
        .toList();
    if (unused.isNotEmpty) return unused.first;
    final others = pool.where((item) => item != avoid).toList();
    if (others.isEmpty) return pool.first;
    others.sort((a, b) => (history[a] ?? 0).compareTo(history[b] ?? 0));
    return others.first;
  }

  Future<OmAiVibeSuggestion> getVibeSuggestion({
    required String profileId,
    required OmAiScreenContext context,
  }) async {
    final data = await _load(profileId);
    final langs = (data['liveLanguages'] as Map<String, int>?) ?? const {};
    final cats = (data['liveCategories'] as Map<String, int>?) ?? const {};
    final sports = (data['sportsLeagues'] as Map<String, int>?) ?? const {};
    final genres = (data['vodGenres'] as Map<String, int>?) ?? const {};
    final eras = (data['vodEras'] as Map<String, int>?) ?? const {};

    return switch (context) {
      OmAiScreenContext.liveTv => OmAiVibeSuggestion(
          label:
              'For Your Vibe: ${_topKey(langs, 'Kannada')} ${_topKey(cats, 'Entertainment')}',
          subtitle: langs.isEmpty && cats.isEmpty
              ? 'Popular Live TV pick'
              : 'Based on this profile\'s viewing pattern',
          action: OmAiAction(
            kind: OmAiAction.kindLanguage,
            value: _topKey(langs, 'Kannada'),
            secondaryValue: _topKey(cats, 'Entertainment'),
          ),
        ),
      OmAiScreenContext.sportsHub => OmAiVibeSuggestion(
          label: 'For Your Vibe: ${_topKey(sports, 'Cricket')}',
          subtitle: sports.isEmpty
              ? 'Top live league pick'
              : 'Your most-checked sport',
          action: OmAiAction(
            kind: OmAiAction.kindSport,
            value: _topKey(sports, 'Cricket'),
          ),
        ),
      OmAiScreenContext.vod => OmAiVibeSuggestion(
          label:
              'For Your Vibe: ${_topKey(genres, 'Action')} • ${_topKey(eras, 'Top Rated')}',
          subtitle: genres.isEmpty
              ? 'Top rated pick for tonight'
              : 'Tuned to this profile\'s genre taste',
          action: OmAiAction(
            kind: OmAiAction.kindGenre,
            value: _topKey(genres, 'Action'),
            secondaryValue: _topKey(eras, 'Top Rated'),
          ),
        ),
      OmAiScreenContext.home => OmAiVibeSuggestion(
          label:
              'For Your Vibe: ${_topKey(genres, 'Sci-Fi')} & ${_topKey(sports, 'Cricket')}',
          subtitle: 'Jump straight into your usual favorites',
          action: OmAiAction(
            kind: OmAiAction.kindGenre,
            value: _topKey(genres, 'Sci-Fi'),
          ),
        ),
    };
  }

  Future<OmAiVibeSuggestion> getMoodPivotSuggestion({
    required String profileId,
    required OmAiScreenContext context,
  }) async {
    final data = await _load(profileId);
    final langs = (data['liveLanguages'] as Map<String, int>?) ?? const {};
    final cats = (data['liveCategories'] as Map<String, int>?) ?? const {};
    final sports = (data['sportsLeagues'] as Map<String, int>?) ?? const {};
    final genres = (data['vodGenres'] as Map<String, int>?) ?? const {};

    return switch (context) {
      OmAiScreenContext.liveTv => () {
          final topLang = _topKey(langs, 'Kannada');
          final pivotCat = _pivotKey(
            liveCategories,
            cats,
            _topKey(cats, 'Entertainment'),
          );
          final pivotLang = _pivotKey(liveLanguages, langs, topLang);
          return OmAiVibeSuggestion(
            label: 'Mood Pivot: $pivotLang $pivotCat',
            subtitle: 'Switch things up right now',
            action: OmAiAction(
              kind: OmAiAction.kindCategory,
              value: pivotCat,
              secondaryValue: pivotLang,
            ),
          );
        }(),
      OmAiScreenContext.sportsHub => () {
          final pivotSport = _pivotKey(
            sportsLeagues,
            sports,
            _topKey(sports, 'Cricket'),
          );
          return OmAiVibeSuggestion(
            label: 'Mood Pivot: $pivotSport',
            subtitle: 'Explore a different live league',
            action: OmAiAction(
              kind: OmAiAction.kindSport,
              value: pivotSport,
            ),
          );
        }(),
      OmAiScreenContext.vod || OmAiScreenContext.home => () {
          final pivotGenre = _pivotKey(
            vodGenres,
            genres,
            _topKey(genres, 'Action'),
          );
          return OmAiVibeSuggestion(
            label: 'Mood Pivot: $pivotGenre',
            subtitle: 'Try a fresh genre tonight',
            action: OmAiAction(
              kind: OmAiAction.kindGenre,
              value: pivotGenre,
            ),
          );
        }(),
    };
  }

  /// Clears this profile's learned OM AI pattern signals.
  Future<void> resetForProfile(String profileId) async {
    final safeId = profileId.trim().isEmpty ? 'admin' : profileId.trim();
    _cache.remove(safeId);
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_storageKey(safeId));
    } catch (e) {
      debugPrint('OmAiProfileMemory reset warning: $e');
    }
    revision.value = revision.value + 1;
  }

  Future<Map<String, dynamic>> exportForProfile(String profileId) async {
    final data = await _load(profileId);
    return jsonDecode(jsonEncode(data)) as Map<String, dynamic>;
  }

  Future<void> importForProfile(
    String profileId,
    Map<String, dynamic> incoming,
  ) async {
    final normalized = _normalizeMap(incoming);
    await _save(profileId, normalized);
  }

  Future<void> mergeFromLanSync(
    String profileId,
    Map<String, dynamic> incoming,
  ) async {
    final current = await _load(profileId);
    final remote = _normalizeMap(incoming);

    Map<String, int> mergeCounts(String key) {
      final a = Map<String, int>.from(
        (current[key] as Map<String, int>?) ?? const {},
      );
      final b = (remote[key] as Map<String, int>?) ?? const {};
      b.forEach((k, v) {
        if ((a[k] ?? 0) < v) a[k] = v;
      });
      return a;
    }

    final mergedQueries = <String>[
      ...((current['recentQueries'] as List<String>?) ?? const []),
      ...((remote['recentQueries'] as List<String>?) ?? const []),
    ];
    final dedup = <String>[];
    for (final q in mergedQueries) {
      if (q.isNotEmpty && !dedup.any((x) => x.toLowerCase() == q.toLowerCase())) {
        dedup.add(q);
      }
    }

    await _save(profileId, <String, dynamic>{
      'liveLanguages': mergeCounts('liveLanguages'),
      'liveCategories': mergeCounts('liveCategories'),
      'sportsLeagues': mergeCounts('sportsLeagues'),
      'vodGenres': mergeCounts('vodGenres'),
      'vodEras': mergeCounts('vodEras'),
      'recentQueries': dedup.take(16).toList(),
    });
  }
}
