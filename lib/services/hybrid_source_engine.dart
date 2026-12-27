import 'dart:async';
import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../flox_typography.dart';
import '../iptv_ingestion.dart';
import '../playback_provider_service.dart';
import '../settings_screen.dart';
import '../settings_theme_store.dart';
import '../tv_focus.dart';

enum FloxHybridSourceMode {
  directFirst,
  bestQualityAuto,
  directOnly,
}

class FloxResolvedIds {
  final String tmdbId;
  final String imdbId;
  final String mediaType; // 'movie' | 'series'
  final String cleanTitle;
  final String year;
  final String source; // 'provider' | 'cache' | 'tmdb_search' | 'cinemeta'

  const FloxResolvedIds({
    this.tmdbId = '',
    this.imdbId = '',
    required this.mediaType,
    required this.cleanTitle,
    this.year = '',
    this.source = '',
  });

  bool get hasAnyId => imdbId.isNotEmpty || tmdbId.isNotEmpty;
}

class FloxHybridDirectSource {
  final String url;
  final String sourceType; // 'iptv' | 'emby' | 'jellyfin' | 'silo'
  final String serverLabel;
  final String qualityLabel;
  final Map<String, String> headers;
  final String? fallbackUrl;
  final Map<String, String> fallbackHeaders;
  final String customHeader;

  const FloxHybridDirectSource({
    required this.url,
    required this.sourceType,
    required this.serverLabel,
    this.qualityLabel = '',
    this.headers = const {},
    this.fallbackUrl,
    this.fallbackHeaders = const {},
    this.customHeader = '',
  });

  bool get hasPlayableUrl => url.trim().isNotEmpty;
}

class FloxHybridProbeResult {
  final FloxResolvedIds ids;
  final List<FloxUnifiedStreamCandidate> addonStreams;
  final String? upgradeBadge;
  final FloxUnifiedStreamCandidate? bestAddonCandidate;

  const FloxHybridProbeResult({
    required this.ids,
    this.addonStreams = const [],
    this.upgradeBadge,
    this.bestAddonCandidate,
  });
}

class FloxHybridPickedSource {
  final bool isDirect;
  final String url;
  final String providerLabel;
  final String qualityLabel;
  final Map<String, String> headers;
  final List<String> subtitles;
  final String? fallbackUrl;
  final Map<String, String> fallbackHeaders;
  final String customHeader;

  const FloxHybridPickedSource({
    required this.isDirect,
    required this.url,
    required this.providerLabel,
    this.qualityLabel = '',
    this.headers = const {},
    this.subtitles = const [],
    this.fallbackUrl,
    this.fallbackHeaders = const {},
    this.customHeader = '',
  });
}

/// Universal Metadata Resolver & Hybrid Source Engine for OmiaTV.
/// Unifies direct IPTV / Emby / Jellyfin / Silo playback with Debrid & Add-ons.
class FloxHybridSourceEngine {
  FloxHybridSourceEngine._();

  static const String _cachePrefsKey = 'flox_hybrid_id_cache_v1';
  static const int _maxCacheEntries = 500;
  static final Map<String, Map<String, String>> _memoryCache = {};
  static bool _cacheLoaded = false;

  static FloxHybridSourceMode get currentMode {
    switch (FloxExtendedSettingsStore.hybridSourceMode) {
      case 'best_quality':
        return FloxHybridSourceMode.bestQualityAuto;
      case 'direct_only':
        return FloxHybridSourceMode.directOnly;
      default:
        return FloxHybridSourceMode.directFirst;
    }
  }

  static bool get isDirectOnly =>
      currentMode == FloxHybridSourceMode.directOnly;

  static bool get isBestQualityAuto =>
      currentMode == FloxHybridSourceMode.bestQualityAuto;

  static String serverLabelForSourceType(String sourceType) {
    switch (sourceType.trim().toLowerCase()) {
      case 'emby':
        return 'Emby Server';
      case 'jellyfin':
        return 'Jellyfin Server';
      case 'silo':
        return 'Silo Server';
      case 'iptv':
      default:
        return 'IPTV Direct';
    }
  }

  static ({String cleanTitle, String year}) cleanTitleAndYear(
    String rawTitle, {
    String? hintYear,
  }) {
    final yearFromHint =
        RegExp(r'\b(19\d{2}|20\d{2})\b').firstMatch(hintYear ?? '')?.group(1) ??
            '';
    final yearFromTitle =
        RegExp(r'\b(19\d{2}|20\d{2})\b').firstMatch(rawTitle)?.group(1) ?? '';
    final year = yearFromHint.isNotEmpty ? yearFromHint : yearFromTitle;

    var cleaned = rawTitle.trim();
    // Strip common IPTV / VOD provider prefixes like "EN | ", "VOD | ", "SRS | ", "IN | "
    cleaned = cleaned.replaceFirst(
      RegExp(
        r'^(?:[A-Z]{2,4}|VOD|SRS|4K|UHD|FHD|HD|SD|MULTI|DUAL)\s*[:|\-]\s*',
        caseSensitive: false,
      ),
      '',
    );
    // Strip file extensions and release/resolution noise
    cleaned = cleaned
        .replaceAll(
          RegExp(r'\.(mkv|mp4|avi|mov|webm|m3u8|ts)$', caseSensitive: false),
          '',
        )
        .replaceAll(
          RegExp(r'\bS\d{1,2}E\d{1,2}\b.*$', caseSensitive: false),
          '',
        )
        .replaceAll(RegExp(r'[\(\[]\s*(?:19|20)\d{2}\s*[\)\]]'), ' ')
        .replaceAll(
          RegExp(
            r'[\(\[]\s*(?:4K|UHD|FHD|HD|2160p|1080p|720p|480p|HEVC|x264|x265|WEB-?DL|WEBRip|BluRay|HDR|DV)\s*[\)\]]',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'[\._]+'), ' ')
        .replaceAll(
          RegExp(
            r'\b(?:2160p|1080p|720p|480p|4K|UHD|FHD|x264|x265|hevc|bluray|webrip|web-dl|hdrip|brrip|remux|10bit|hdr10|dolby|atmos|aac|dts)\b',
            caseSensitive: false,
          ),
          ' ',
        )
        .replaceAll(RegExp(r'\s+'), ' ')
        .trim();

    if (cleaned.isEmpty) {
      cleaned = rawTitle.trim();
    }
    return (cleanTitle: cleaned, year: year);
  }

  static String detectDirectQualityLabel({
    String? title,
    String? url,
    String? container,
  }) {
    final combined = '${title ?? ''} ${url ?? ''} ${container ?? ''}'.trim();
    if (combined.isEmpty) return '';
    return FloxPlaybackProviderService.detectResolutionBadge(combined).label;
  }

  static int resolutionRank(String text) =>
      FloxPlaybackProviderService.resolutionRankOf(text);

  static Future<void> _ensureCacheLoaded() async {
    if (_cacheLoaded) return;
    _cacheLoaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_cachePrefsKey);
      if (raw == null || raw.isEmpty) return;
      final dec = jsonDecode(raw);
      if (dec is Map) {
        for (final entry in dec.entries) {
          final v = entry.value;
          if (v is Map) {
            _memoryCache[entry.key.toString()] = {
              'tmdbId': (v['tmdbId'] ?? '').toString(),
              'imdbId': (v['imdbId'] ?? '').toString(),
            };
          }
        }
      }
    } catch (_) {}
  }

  static Future<void> _saveCacheEntry(
    String key,
    String tmdbId,
    String imdbId,
  ) async {
    if (tmdbId.isEmpty && imdbId.isEmpty) return;
    await _ensureCacheLoaded();
    _memoryCache[key] = {'tmdbId': tmdbId, 'imdbId': imdbId};
    if (_memoryCache.length > _maxCacheEntries) {
      final excess = _memoryCache.length - _maxCacheEntries;
      final keysToRemove = _memoryCache.keys.take(excess).toList();
      for (final k in keysToRemove) {
        _memoryCache.remove(k);
      }
    }
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_cachePrefsKey, jsonEncode(_memoryCache));
    } catch (_) {}
  }

  static String _cacheKey(String mediaType, String cleanTitle, String year) {
    final normTitle =
        cleanTitle.toLowerCase().replaceAll(RegExp(r'[^a-z0-9]'), '');
    return '${mediaType}_${normTitle}_$year';
  }

  /// Universal Metadata Resolver: maps any IPTV, Emby, Jellyfin, or Silo
  /// movie or episode to its `tmdbId` / `imdbId` using provider metadata first,
  /// then falling back to clean title + year lookup with local caching.
  static Future<FloxResolvedIds> resolveUniversalIds({
    required String sourceType,
    required String mediaType,
    required String title,
    String? providerTmdbId,
    String? providerImdbId,
    String? releaseYear,
    int? season,
    int? episode,
  }) async {
    final normType = FloxPlaybackProviderService.normalizeMediaType(mediaType);
    final parsed = cleanTitleAndYear(title, hintYear: releaseYear);
    final cKey = _cacheKey(normType, parsed.cleanTitle, parsed.year);

    final directImdb =
        FloxPlaybackProviderService.normalizeValidImdbId(providerImdbId) ??
            '';
    final directTmdb =
        FloxPlaybackProviderService.normalizeNumericTmdbId(providerTmdbId) ??
            '';

    if (directImdb.isNotEmpty) {
      if (directTmdb.isNotEmpty) {
        unawaited(_saveCacheEntry(cKey, directTmdb, directImdb));
      }
      return FloxResolvedIds(
        tmdbId: directTmdb,
        imdbId: directImdb,
        mediaType: normType,
        cleanTitle: parsed.cleanTitle,
        year: parsed.year,
        source: 'provider',
      );
    }

    await _ensureCacheLoaded();
    final cached = _memoryCache[cKey];
    if (cached != null) {
      final cachedImdb = FloxPlaybackProviderService.normalizeValidImdbId(
            cached['imdbId'],
          ) ??
          '';
      final cachedTmdb = FloxPlaybackProviderService.normalizeNumericTmdbId(
            cached['tmdbId'],
          ) ??
          directTmdb;
      if (cachedImdb.isNotEmpty) {
        return FloxResolvedIds(
          tmdbId: cachedTmdb,
          imdbId: cachedImdb,
          mediaType: normType,
          cleanTitle: parsed.cleanTitle,
          year: parsed.year,
          source: 'cache',
        );
      }
    }

    // 1. Provider TMDB ID -> IMDb ID
    if (directTmdb.isNotEmpty) {
      final resolvedImdb = await FloxPlaybackProviderService.resolveImdbId(
        mediaId: directTmdb,
        title: parsed.cleanTitle,
        mediaType: normType,
        releaseYear: parsed.year,
        season: season,
        episode: episode,
      );
      final validImdb =
          FloxPlaybackProviderService.normalizeValidImdbId(resolvedImdb) ?? '';
      if (validImdb.isNotEmpty) {
        unawaited(_saveCacheEntry(cKey, directTmdb, validImdb));
        return FloxResolvedIds(
          tmdbId: directTmdb,
          imdbId: validImdb,
          mediaType: normType,
          cleanTitle: parsed.cleanTitle,
          year: parsed.year,
          source: 'provider',
        );
      }
    }

    // 2. Clean title + year TMDB search (if TMDB API key is available)
    var foundTmdb = directTmdb;
    final tmdbKey = FloxSettingsStore.tmdbApiKey.trim();
    if (foundTmdb.isEmpty &&
        tmdbKey.isNotEmpty &&
        parsed.cleanTitle.isNotEmpty) {
      try {
        final tmdbEndpoint =
            normType == 'series' ? '/3/search/tv' : '/3/search/movie';
        final queryParams = <String, String>{
          'query': parsed.cleanTitle,
          'include_adult': 'false',
          if (parsed.year.isNotEmpty)
            (normType == 'series' ? 'first_air_date_year' : 'year'):
                parsed.year,
        };
        final req = FloxIptvIngestionService.buildTmdbRequest(
          tmdbEndpoint,
          apiKeyOrToken: tmdbKey,
          queryParameters: queryParams,
        );
        final res = await FloxIptvIngestionService.resilientGet(
          req.uri.toString(),
          extraHeaders: req.headers,
          timeout: const Duration(seconds: 6),
        );
        if (res.statusCode == 200) {
          final dec =
              jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
          final results =
              (dec is Map ? dec['results'] as List? : null) ?? const [];
          if (results.isNotEmpty && results.first is Map) {
            final top = results.first as Map;
            foundTmdb = FloxPlaybackProviderService.normalizeNumericTmdbId(
                  top['id']?.toString(),
                ) ??
                '';
          }
        }
      } catch (_) {}
    }

    // 3. Resolve IMDb ID via TMDB external_ids or Cinemeta search
    final resolvedImdb = await FloxPlaybackProviderService.resolveImdbId(
      mediaId: foundTmdb,
      title: parsed.cleanTitle,
      mediaType: normType,
      releaseYear: parsed.year,
      season: season,
      episode: episode,
    );
    final validImdb =
        FloxPlaybackProviderService.normalizeValidImdbId(resolvedImdb) ?? '';
    if (validImdb.isNotEmpty || foundTmdb.isNotEmpty) {
      unawaited(_saveCacheEntry(cKey, foundTmdb, validImdb));
    }

    return FloxResolvedIds(
      tmdbId: foundTmdb,
      imdbId: validImdb,
      mediaType: normType,
      cleanTitle: parsed.cleanTitle,
      year: parsed.year,
      source: foundTmdb.isNotEmpty ? 'tmdb_search' : 'cinemeta',
    );
  }

  static bool _isVerifiedCandidate(FloxUnifiedStreamCandidate c) {
    return c.isCachedDebrid ||
        (!c.needsDebridResolution && c.url.trim().isNotEmpty);
  }

  /// Background non-blocking probe for higher-quality verified Debrid / Add-on streams.
  static Future<FloxHybridProbeResult?> probeHigherQualityStreams({
    required String sourceType,
    required String mediaType,
    required String title,
    required String directQualityLabel,
    String? providerTmdbId,
    String? providerImdbId,
    String? releaseYear,
    int? season,
    int? episode,
  }) async {
    if (isDirectOnly) return null;
    final ids = await resolveUniversalIds(
      sourceType: sourceType,
      mediaType: mediaType,
      title: title,
      providerTmdbId: providerTmdbId,
      providerImdbId: providerImdbId,
      releaseYear: releaseYear,
      season: season,
      episode: episode,
    );
    final candidates =
        await FloxPlaybackProviderService.discoverUnifiedMultiSourceStreams(
      title: ids.cleanTitle,
      mediaType: ids.mediaType,
      mediaId: ids.tmdbId,
      imdbId: ids.imdbId.isNotEmpty ? ids.imdbId : null,
      releaseYear: ids.year.isNotEmpty ? ids.year : null,
      season: season,
      episode: episode,
    );
    if (candidates.isEmpty) {
      return FloxHybridProbeResult(ids: ids);
    }

    final sorted = _sortCandidates(candidates);
    final directRank = resolutionRank(directQualityLabel);
    FloxUnifiedStreamCandidate? bestVerified;
    for (final c in sorted) {
      if (_isVerifiedCandidate(c)) {
        bestVerified = c;
        break;
      }
    }
    bestVerified ??= sorted.first;

    final bestRank = resolutionRank(
      '${bestVerified.qualityBadges.join(' ')} ${bestVerified.title}',
    );
    String? upgradeBadge;
    if (bestRank >= 400 && directRank < 400) {
      upgradeBadge = '4K Available';
    } else if (bestRank >= 300 && directRank < 300) {
      upgradeBadge = '1080p Available';
    }

    return FloxHybridProbeResult(
      ids: ids,
      addonStreams: sorted,
      upgradeBadge: upgradeBadge,
      bestAddonCandidate: bestVerified,
    );
  }

  static List<FloxUnifiedStreamCandidate> _sortCandidates(
    List<FloxUnifiedStreamCandidate> items,
  ) {
    final copy = List<FloxUnifiedStreamCandidate>.from(items);
    copy.sort((a, b) {
      final resA = resolutionRank('${a.qualityBadges.join(' ')} ${a.title}');
      final resB = resolutionRank('${b.qualityBadges.join(' ')} ${b.title}');
      if (resA != resB) return resB.compareTo(resA);

      final verA = _isVerifiedCandidate(a) ? 1 : 0;
      final verB = _isVerifiedCandidate(b) ? 1 : 0;
      if (verA != verB) return verB.compareTo(verA);

      return b.score.compareTo(a.score);
    });
    return copy;
  }

  /// Automatic Failover for `FloxPlayerScreen` when an IPTV / Emby / Jellyfin / Silo
  /// direct stream fails.
  static Future<FloxResolvedPlayback?> resolveAutoBackupStream({
    required String sourceType,
    required String title,
    required String mediaType,
    required String failedUrl,
    String? providerTmdbId,
    String? providerImdbId,
    String? releaseYear,
    int? season,
    int? episode,
  }) async {
    if (isDirectOnly) return null;
    final ids = await resolveUniversalIds(
      sourceType: sourceType,
      mediaType: mediaType,
      title: title,
      providerTmdbId: providerTmdbId,
      providerImdbId: providerImdbId,
      releaseYear: releaseYear,
      season: season,
      episode: episode,
    );

    final candidates =
        await FloxPlaybackProviderService.discoverUnifiedMultiSourceStreams(
      title: ids.cleanTitle,
      mediaType: ids.mediaType,
      mediaId: ids.tmdbId,
      imdbId: ids.imdbId.isNotEmpty ? ids.imdbId : null,
      releaseYear: ids.year.isNotEmpty ? ids.year : null,
      season: season,
      episode: episode,
    );
    if (candidates.isEmpty) return null;

    final sorted = _sortCandidates(candidates);
    final streamUa =
        FloxIptvIngestionService.buildRequestHeaders()['User-Agent'] ??
            FloxIptvIngestionService.defaultStreamUserAgent;

    for (final c in sorted) {
      if (c.url.trim().isEmpty) continue;
      if (c.url.trim() == failedUrl.trim()) continue;
      if (!c.needsDebridResolution) {
        return FloxResolvedPlayback(
          url: c.url,
          providerId: c.providerName.toLowerCase(),
          providerLabel: '${c.providerName} (${c.addonName})',
          title: c.title,
          headers: {'User-Agent': streamUa, ...c.httpHeaders},
          subtitles: c.subtitles,
        );
      }
      if (c.isCachedDebrid) {
        final hashOrMagnet =
            c.url.startsWith('magnet:') ? c.url : c.infoHash;
        if (hashOrMagnet.trim().isNotEmpty) {
          final resolvedUrl =
              await FloxPlaybackProviderService.resolveMagnetViaProvider(
            providerId: _inferDebridProviderId(c),
            magnetOrHash: hashOrMagnet,
            fileIdx: c.fileIdx,
          );
          if (resolvedUrl != null &&
              resolvedUrl.trim().isNotEmpty &&
              resolvedUrl.trim() != failedUrl.trim()) {
            return FloxResolvedPlayback(
              url: resolvedUrl,
              providerId: c.providerName.toLowerCase(),
              providerLabel: c.providerName,
              title: c.title,
              headers: {'User-Agent': streamUa, ...c.httpHeaders},
              subtitles: c.subtitles,
            );
          }
        }
      }
    }
    return null;
  }

  static String _inferDebridProviderId(FloxUnifiedStreamCandidate c) {
    final p = c.providerName.toUpperCase();
    if (p.contains('TB') || p.contains('TORBOX')) return 'torbox';
    if (p.contains('AD') || p.contains('ALLDEBRID')) return 'alldebrid';
    if (p.contains('PM') || p.contains('PREMIUMIZE')) return 'premiumize';
    if (p.contains('RD') ||
        p.contains('REAL-DEBRID') ||
        p.contains('REALDEBRID')) {
      return 'real_debrid';
    }
    final pref = FloxExtendedSettingsStore.preferredDebridProvider.trim();
    if (pref == 'torbox' || pref == 'real_debrid') return pref;
    if (FloxSettingsStore.connectionById('real_debrid')
        .apiKey
        .trim()
        .isNotEmpty) {
      return 'real_debrid';
    }
    if (FloxSettingsStore.connectionById('torbox').apiKey.trim().isNotEmpty) {
      return 'torbox';
    }
    return 'real_debrid';
  }

  /// Unified Source Picker combining the Direct Server stream with Debrid API
  /// (`RD` / `TB` / Cloud) and External Add-ons sorted by resolution, verification, and priority.
  static Future<FloxHybridPickedSource?> showUnifiedSourcePicker(
    BuildContext context, {
    required String title,
    required String mediaType,
    required FloxHybridDirectSource directSource,
    FloxResolvedIds? resolvedIds,
    List<FloxUnifiedStreamCandidate>? preloadedAddons,
    int? season,
    int? episode,
  }) async {
    final directCandidate = FloxUnifiedStreamCandidate(
      providerName: directSource.serverLabel,
      addonName: 'Direct Server',
      title: directSource.qualityLabel.isNotEmpty
          ? '$title (${directSource.qualityLabel} Direct)'
          : '$title (Direct Stream)',
      description: 'Instant direct server playback',
      url: directSource.url,
      qualityBadges: [
        if (directSource.qualityLabel.isNotEmpty) directSource.qualityLabel,
        'Direct',
      ],
      httpHeaders: directSource.headers,
      sourceCategory: directSource.sourceType.toUpperCase(),
      isCachedDebrid: true,
      score: 10000,
    );

    List<FloxUnifiedStreamCandidate> buildMerged(
      List<FloxUnifiedStreamCandidate> addons,
    ) {
      final sortedAddons = _sortCandidates(addons);
      return [
        if (directSource.hasPlayableUrl) directCandidate,
        ...sortedAddons,
      ];
    }

    final streamsNotifier = ValueNotifier<List<FloxUnifiedStreamCandidate>>(
      buildMerged(preloadedAddons ?? const []),
    );
    final loadingNotifier = ValueNotifier<bool>(
      !isDirectOnly && preloadedAddons == null,
    );
    bool disposed = false;

    if (!isDirectOnly && preloadedAddons == null) {
      unawaited(() async {
        try {
          final ids = resolvedIds ??
              await resolveUniversalIds(
                sourceType: directSource.sourceType,
                mediaType: mediaType,
                title: title,
                season: season,
                episode: episode,
              );
          final finalList = await FloxPlaybackProviderService
              .discoverUnifiedMultiSourceStreams(
            title: ids.cleanTitle,
            mediaType: ids.mediaType,
            mediaId: ids.tmdbId,
            imdbId: ids.imdbId.isNotEmpty ? ids.imdbId : null,
            releaseYear: ids.year.isNotEmpty ? ids.year : null,
            season: season,
            episode: episode,
            onProgress: (partial) {
              if (!disposed) streamsNotifier.value = buildMerged(partial);
            },
          );
          if (!disposed) {
            streamsNotifier.value = buildMerged(finalList);
            loadingNotifier.value = false;
          }
        } catch (_) {
          if (!disposed) loadingNotifier.value = false;
        }
      }());
    }

    final picked =
        await showFloxDialogWithFocusRestore<FloxUnifiedStreamCandidate>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => PopScope(
        canPop: true,
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
              Navigator.pop(ctx);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Center(
            child: Material(
              color: Colors.transparent,
              child: FocusTraversalGroup(
                policy: OrderedTraversalPolicy(),
                child: Container(
                  width: 620,
                  constraints: const BoxConstraints(maxHeight: 560),
                  padding: const EdgeInsets.fromLTRB(24, 22, 24, 20),
                  decoration: BoxDecoration(
                    color: const Color(0xFF131824),
                    borderRadius: BorderRadius.circular(20),
                    border: Border.all(
                      color: kFloxTvAccent.withValues(alpha: 0.45),
                      width: 1.4,
                    ),
                    boxShadow: const [
                      BoxShadow(
                        color: Color(0xD0000000),
                        blurRadius: 34,
                        spreadRadius: 6,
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
                            width: 36,
                            height: 36,
                            decoration: BoxDecoration(
                              color: kFloxTvAccent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.layers_rounded,
                              color: kFloxTvAccent,
                              size: 19,
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                const Text(
                                  'All Sources',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: FloxTypography.sectionHeaderSize,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                Text(
                                  isDirectOnly
                                      ? '$title • Direct Only mode active'
                                      : '$title • Direct + Debrid + External Add-ons',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.65),
                                    fontSize: FloxTypography.badgeSize,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          ValueListenableBuilder<bool>(
                            valueListenable: loadingNotifier,
                            builder: (_, loading, _) => loading
                                ? const SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: kFloxTvAccent,
                                    ),
                                  )
                                : const SizedBox.shrink(),
                          ),
                        ],
                      ),
                      const SizedBox(height: 14),
                      Flexible(
                        child: ValueListenableBuilder<
                            List<FloxUnifiedStreamCandidate>>(
                          valueListenable: streamsNotifier,
                          builder: (_, list, _) {
                            if (list.isEmpty) {
                              return Padding(
                                padding:
                                    const EdgeInsets.symmetric(vertical: 28),
                                child: Center(
                                  child: Text(
                                    loadingNotifier.value
                                        ? 'Searching Debrid & External Add-ons...'
                                        : 'No playable sources found.',
                                    style: const TextStyle(
                                      color: Colors.white70,
                                      fontSize: FloxTypography.bodyTitleSize,
                                    ),
                                  ),
                                ),
                              );
                            }
                            return ListView.separated(
                              shrinkWrap: true,
                              itemCount: list.length,
                              separatorBuilder: (_, _) =>
                                  const SizedBox(height: 8),
                              itemBuilder: (_, idx) {
                                final item = list[idx];
                                final isDirectItem =
                                    item.addonName == 'Direct Server';
                                final qBadges = item.qualityBadges
                                    .where((b) => b.trim().isNotEmpty)
                                    .take(3)
                                    .join(' • ');
                                final meta = [
                                  item.providerName,
                                  if (qBadges.isNotEmpty) qBadges,
                                  if (item.fileSizeLabel.isNotEmpty)
                                    item.fileSizeLabel,
                                  if (item.isCachedDebrid && !isDirectItem)
                                    'Verified',
                                ].join(' • ');
                                return _HybridSourceRow(
                                  autofocus: idx == 0,
                                  title: item.title,
                                  meta: meta,
                                  isDirect: isDirectItem,
                                  isVerified: _isVerifiedCandidate(item),
                                  onTap: () => Navigator.pop(ctx, item),
                                );
                              },
                            );
                          },
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ),
      ),
    );

    disposed = true;
    streamsNotifier.dispose();
    loadingNotifier.dispose();

    if (picked == null || !context.mounted) return null;

    if (picked.addonName == 'Direct Server') {
      return FloxHybridPickedSource(
        isDirect: true,
        url: directSource.url,
        providerLabel: directSource.serverLabel,
        qualityLabel: directSource.qualityLabel,
        headers: directSource.headers,
        fallbackUrl: directSource.fallbackUrl,
        fallbackHeaders: directSource.fallbackHeaders,
        customHeader: directSource.customHeader,
      );
    }

    final ids = resolvedIds ??
        await resolveUniversalIds(
          sourceType: directSource.sourceType,
          mediaType: mediaType,
          title: title,
          season: season,
          episode: episode,
        );
    if (!context.mounted) return null;

    if (picked.needsDebridResolution) {
      final hashOrMagnet = picked.url.startsWith('magnet:')
          ? picked.url
          : picked.infoHash;
      final resolved =
          await FloxPlaybackProviderService.discoverAndResolveDebridStream(
        context,
        title: ids.cleanTitle,
        mediaType: ids.mediaType,
        mediaId: ids.tmdbId,
        imdbId: ids.imdbId.isNotEmpty ? ids.imdbId : null,
        season: season,
        episode: episode,
        initialMagnetOrHash: hashOrMagnet,
        initialFileIdx: picked.fileIdx,
      );
      if (resolved == null) return null;
      return FloxHybridPickedSource(
        isDirect: false,
        url: resolved.url,
        providerLabel: '${picked.providerName} (${resolved.providerLabel})',
        qualityLabel: FloxPlaybackProviderService.detectResolutionBadge(
          '${picked.qualityBadges.join(' ')} ${picked.title}',
        ).label,
        headers: {...picked.httpHeaders, ...resolved.headers},
        subtitles: picked.subtitles,
      );
    }

    final streamUa =
        FloxIptvIngestionService.buildRequestHeaders()['User-Agent'] ??
            FloxIptvIngestionService.defaultStreamUserAgent;
    return FloxHybridPickedSource(
      isDirect: false,
      url: picked.url,
      providerLabel: picked.providerName,
      qualityLabel: FloxPlaybackProviderService.detectResolutionBadge(
        '${picked.qualityBadges.join(' ')} ${picked.title}',
      ).label,
      headers: {'User-Agent': streamUa, ...picked.httpHeaders},
      subtitles: picked.subtitles,
    );
  }
}

class _HybridSourceRow extends StatelessWidget {
  final bool autofocus;
  final String title;
  final String meta;
  final bool isDirect;
  final bool isVerified;
  final VoidCallback onTap;

  const _HybridSourceRow({
    this.autofocus = false,
    required this.title,
    required this.meta,
    required this.isDirect,
    required this.isVerified,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      autofocus: autofocus,
      onTap: onTap,
      borderRadius: BorderRadius.circular(12),
      builder: (_, focused) {
        final fg = focused ? kFloxTvInvertedText : Colors.white;
        final subFg = focused
            ? kFloxTvInvertedText.withValues(alpha: 0.78)
            : Colors.white.withValues(alpha: 0.65);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
          decoration: BoxDecoration(
            color: focused ? kFloxTvFocusFill : const Color(0xFF1A2233),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: focused
                  ? kFloxTvAccent
                  : isDirect
                      ? kFloxTvAccent.withValues(alpha: 0.4)
                      : Colors.white.withValues(alpha: 0.08),
              width: focused ? 2.0 : 1.0,
            ),
            boxShadow: focused ? kFloxTvDoubleRingShadows : const [],
          ),
          child: Row(
            children: [
              Icon(
                isDirect
                    ? Icons.dns_rounded
                    : isVerified
                        ? Icons.bolt_rounded
                        : Icons.layers_rounded,
                size: 18,
                color: focused
                    ? kFloxTvInvertedText
                    : isDirect || isVerified
                        ? kFloxTvAccent
                        : Colors.white70,
              ),
              const SizedBox(width: 12),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: fg,
                        fontSize: FloxTypography.bodyTitleSize,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      meta,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: subFg,
                        fontSize: FloxTypography.badgeSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ],
                ),
              ),
              if (isDirect)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 8,
                    vertical: 3,
                  ),
                  decoration: BoxDecoration(
                    color: focused
                        ? kFloxTvInvertedText.withValues(alpha: 0.14)
                        : kFloxTvAccent.withValues(alpha: 0.16),
                    borderRadius: BorderRadius.circular(6),
                  ),
                  child: Text(
                    'DIRECT',
                    style: TextStyle(
                      color: focused ? kFloxTvInvertedText : kFloxTvAccent,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
