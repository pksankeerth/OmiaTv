import 'dart:async';
import 'dart:collection';
import 'package:flutter/foundation.dart' show debugPrint;
import '../flox_media_engine.dart';
import '../iptv_ingestion.dart';
import '../iptv_service.dart';
import '../settings_theme_store.dart';
import 'settings_store.dart';
import 'sports_channel_matcher.dart';
import 'sports_stream_verifier.dart';

enum LiveChannelHealth { verified, slow, unknown, failed }

enum LiveSortMode { bestQuality, providerOrder }

class LiveChannelMetadata {
  final LiveChannelHealth health;
  final SportsProbeStatus probeStatus;
  final String statusReason;
  final int latencyMs;
  final int resolutionRank;
  final String resolutionLabel;
  final double frameRate;
  final int parsedFps;

  const LiveChannelMetadata({
    required this.health,
    this.probeStatus = SportsProbeStatus.unverified,
    this.statusReason = '',
    required this.latencyMs,
    required this.resolutionRank,
    required this.resolutionLabel,
    required this.frameRate,
    this.parsedFps = 0,
  });

  String get fpsLabel {
    if (frameRate >= 48) return '${frameRate.round()}fps';
    if (parsedFps >= 48) return '${parsedFps}fps';
    return '';
  }

  int get effectiveFps =>
      frameRate >= 48 ? frameRate.round() : (parsedFps >= 48 ? parsedFps : 0);

  /// Composite quality score preferring probed resolution & 50/60fps.
  int get qualityScore =>
      (resolutionRank * 100) + (effectiveFps >= 48 ? 20 : 0);
}

class AggregatedLiveChannelsResult {
  final String primaryProviderName;
  final List<IptvChannelEntry> primaryChannels;
  final List<IptvChannelEntry> otherChannels;
  final List<IptvChannelEntry> deadChannels;
  final Set<String> promotedChannelIds;
  final int rawTotal;

  const AggregatedLiveChannelsResult({
    required this.primaryProviderName,
    required this.primaryChannels,
    required this.otherChannels,
    required this.deadChannels,
    this.promotedChannelIds = const {},
    required this.rawTotal,
  });

  bool get hasOtherSources => otherChannels.isNotEmpty;
  int get visibleCount => primaryChannels.length + otherChannels.length;
}

class _CachedFilterEntry {
  final AggregatedLiveChannelsResult result;
  final DateTime cachedAt;
  const _CachedFilterEntry(this.result, this.cachedAt);
}

/// Shared multi-provider Live TV & Sports Hub aggregator and health verifier.
/// Queries matching channels from the #1 prioritized provider and all remaining
/// enabled providers, probes stream health concurrently with TTL caching,
/// ranks by Stability -> Quality (probed res/FPS > title tags) -> Provider
/// Priority, and caches recent filter results for instant back-switching.
class LiveChannelAggregator {
  LiveChannelAggregator._();
  static final LiveChannelAggregator instance = LiveChannelAggregator._();

  static const int slowLatencyThresholdMs = 1800;
  static const Duration _filterCacheTtl = Duration(seconds: 45);
  static const int _maxFilterCacheEntries = 25;

  static final RegExp _fpsTagRe =
      RegExp(r'\b(50|60)\s*fps\b|\b(1080p|720p|4k)(50|60)\b', caseSensitive: false);

  final LinkedHashMap<String, _CachedFilterEntry> _filterCache =
      LinkedHashMap<String, _CachedFilterEntry>();
  List<IptvChannelEntry> _lastAggregatedPool = const [];

  void invalidateFilterCache() {
    _filterCache.clear();
  }

  String _profileOrderKey() {
    final sorted = FloxSettingsStore.sortedIptvSources(
      sortMode: FloxExtendedSettingsStore.iptvPlaylistSortMode,
      enabledOnly: true,
    );
    return sorted.map((s) => s.name.trim()).join(',');
  }

  String resolvePrimaryProviderName(String preferredProvider) {
    final trimmed = preferredProvider.trim();
    if (trimmed.isNotEmpty && trimmed != 'All') return trimmed;
    final sorted = FloxSettingsStore.sortedIptvSources(
      sortMode: FloxExtendedSettingsStore.iptvPlaylistSortMode,
      enabledOnly: true,
    );
    return sorted.isNotEmpty ? sorted.first.name.trim() : '';
  }

  Map<String, int> enabledProviderPriorityRanks() {
    final sorted = FloxSettingsStore.sortedIptvSources(
      sortMode: FloxExtendedSettingsStore.iptvPlaylistSortMode,
      enabledOnly: true,
    );
    final ranks = <String, int>{};
    for (int i = 0; i < sorted.length; i++) {
      final raw = sorted[i].name.trim().toLowerCase();
      final san = SportsChannelMatcher.sanitizeProviderLabel(sorted[i].name)
          .trim()
          .toLowerCase();
      if (raw.isNotEmpty) ranks.putIfAbsent(raw, () => i);
      if (san.isNotEmpty) ranks.putIfAbsent(san, () => i);
    }
    return ranks;
  }

  bool isFromEnabledProvider(String sourceName) {
    final enabled =
        FloxSettingsStore.iptvSources.where((s) => s.isEnabled).toList();
    if (enabled.isEmpty) {
      return FloxSettingsStore.iptvSources.isEmpty;
    }
    final raw = sourceName.trim().toLowerCase();
    if (raw.isEmpty) return true;
    final san =
        SportsChannelMatcher.sanitizeProviderLabel(sourceName).trim().toLowerCase();
    for (final s in enabled) {
      final sRaw = s.name.trim().toLowerCase();
      final sSan =
          SportsChannelMatcher.sanitizeProviderLabel(s.name).trim().toLowerCase();
      if (sRaw == raw || sSan == raw || (san.isNotEmpty && (sRaw == san || sSan == san))) {
        return true;
      }
    }
    return false;
  }

  bool _sameProvider(String sourceName, String primaryName) {
    final a = sourceName.trim().toLowerCase();
    final b = primaryName.trim().toLowerCase();
    if (a.isEmpty || b.isEmpty) return false;
    if (a == b) return true;
    return SportsChannelMatcher.sanitizeProviderLabel(sourceName)
            .trim()
            .toLowerCase() ==
        SportsChannelMatcher.sanitizeProviderLabel(primaryName)
            .trim()
            .toLowerCase();
  }

  int _parseTitleFps(String title) {
    final m = _fpsTagRe.firstMatch(title);
    if (m == null) return 0;
    final val = int.tryParse(m.group(1) ?? m.group(3) ?? '');
    return val ?? 0;
  }

  LiveChannelMetadata inspectChannel(IptvChannelEntry ch) {
    final probe = SportsStreamVerifier.instance.getCached(ch.streamUrl);
    final labelRes = SportsStreamVerifier.resolutionFromLabelHint(ch.name);
    final resRank = (probe != null && probe.resolutionRank > 0)
        ? probe.resolutionRank
        : labelRes.rank;
    final resLabel = (probe != null && probe.resolutionLabel.isNotEmpty)
        ? probe.resolutionLabel
        : labelRes.label;
    final fps = probe?.frameRate ?? 0;
    final parsedFps = _parseTitleFps(ch.name);

    if (probe == null) {
      return LiveChannelMetadata(
        health: LiveChannelHealth.unknown,
        probeStatus: SportsProbeStatus.unverified,
        statusReason: 'Not checked',
        latencyMs: 0,
        resolutionRank: resRank,
        resolutionLabel: resLabel,
        frameRate: fps,
        parsedFps: parsedFps,
      );
    }
    if (probe.status == SportsProbeStatus.checkFailed) {
      return LiveChannelMetadata(
        health: LiveChannelHealth.unknown,
        probeStatus: SportsProbeStatus.checkFailed,
        statusReason: probe.statusReason.isNotEmpty
            ? probe.statusReason
            : 'Check failed',
        latencyMs: probe.latencyMs,
        resolutionRank: resRank,
        resolutionLabel: resLabel,
        frameRate: fps,
        parsedFps: parsedFps,
      );
    }
    if (!probe.isLive) {
      return LiveChannelMetadata(
        health: LiveChannelHealth.failed,
        probeStatus: probe.status,
        statusReason: probe.statusReason.isNotEmpty
            ? probe.statusReason
            : 'Offline',
        latencyMs: probe.latencyMs,
        resolutionRank: resRank,
        resolutionLabel: resLabel,
        frameRate: fps,
        parsedFps: parsedFps,
      );
    }
    final isSlow = probe.latencyMs > slowLatencyThresholdMs;
    return LiveChannelMetadata(
      health: isSlow ? LiveChannelHealth.slow : LiveChannelHealth.verified,
      probeStatus: SportsProbeStatus.verified,
      statusReason: probe.statusReason,
      latencyMs: probe.latencyMs,
      resolutionRank: resRank,
      resolutionLabel: resLabel,
      frameRate: fps,
      parsedFps: parsedFps,
    );
  }

  int _healthOrder(LiveChannelHealth h) => switch (h) {
        LiveChannelHealth.verified => 0,
        LiveChannelHealth.slow => 1,
        LiveChannelHealth.unknown => 2,
        LiveChannelHealth.failed => 3,
      };

  List<IptvChannelEntry> sortByHealth(
    List<IptvChannelEntry> input, {
    Map<String, int>? providerRanks,
    LiveSortMode sortMode = LiveSortMode.bestQuality,
  }) {
    final copy = List<IptvChannelEntry>.of(input);
    copy.sort((a, b) {
      final ma = inspectChannel(a);
      final mb = inspectChannel(b);

      if (sortMode == LiveSortMode.providerOrder && providerRanks != null) {
        final ra = providerRanks[a.sourceName.trim().toLowerCase()] ?? 999;
        final rb = providerRanks[b.sourceName.trim().toLowerCase()] ?? 999;
        if (ra != rb) return ra.compareTo(rb);
      }

      // 1. Stability / Health (highest weight)
      final healthCmp =
          _healthOrder(ma.health).compareTo(_healthOrder(mb.health));
      if (healthCmp != 0) return healthCmp;

      // 2. Quality (probed res/FPS > title tags)
      final qCmp = mb.qualityScore.compareTo(ma.qualityScore);
      if (qCmp != 0) return qCmp;

      // 3. Latency tie-breaker among live streams
      if ((ma.health == LiveChannelHealth.verified ||
              ma.health == LiveChannelHealth.slow) &&
          ma.latencyMs > 0 &&
          mb.latencyMs > 0) {
        final latCmp = ma.latencyMs.compareTo(mb.latencyMs);
        if (latCmp != 0) return latCmp;
      }

      // 4. Configured provider priority tie-breaker
      if (providerRanks != null) {
        final ra = providerRanks[a.sourceName.trim().toLowerCase()] ?? 999;
        final rb = providerRanks[b.sourceName.trim().toLowerCase()] ?? 999;
        if (ra != rb) return ra.compareTo(rb);
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return copy;
  }

  String _normalizedChannelKey(String name) =>
      SportsChannelMatcher.normalize(name);

  /// Queries matching channels across the #1 prioritized provider and all
  /// remaining enabled providers using identical cascading filters, with
  /// short-TTL in-memory caching and Smart Quality auto-promotion.
  Future<AggregatedLiveChannelsResult> aggregateCascadingChannels({
    required String preferredProvider,
    required String group,
    required String country,
    required bool favoritesOnly,
    required bool sportsOnly,
    required String sportsRegion,
    required String sportsLeague,
    required String search,
    LiveSortMode sortMode = LiveSortMode.bestQuality,
    bool hideDeadWhenVerified = false,
    bool showUnavailable = false,
    bool bypassCache = false,
    bool Function(IptvChannelEntry ch)? extraFilter,
    int limitPerQuery = 400,
  }) async {
    final cacheKey =
        '${_profileOrderKey()}|$preferredProvider|$group|$country|$favoritesOnly|'
        '$sportsOnly|$sportsRegion|$sportsLeague|$search|$sortMode|'
        '$hideDeadWhenVerified|$showUnavailable';
    if (!bypassCache) {
      final cached = _filterCache[cacheKey];
      if (cached != null &&
          DateTime.now().difference(cached.cachedAt) <= _filterCacheTtl) {
        // Re-sort cached entries quickly in case new probe data arrived.
        final res = _applyRankingAndFilter(
          primaryName: cached.result.primaryProviderName,
          primaryRaw: cached.result.primaryChannels,
          otherRaw: [
            ...cached.result.otherChannels,
            ...cached.result.deadChannels,
          ],
          sortMode: sortMode,
          hideDeadWhenVerified: hideDeadWhenVerified,
          showUnavailable: showUnavailable,
          rawTotal: cached.result.rawTotal,
        );
        _lastAggregatedPool = [...res.primaryChannels, ...res.otherChannels];
        return res;
      }
    }

    final db = FloxIptvDatabase.instance;
    final primaryName = resolvePrimaryProviderName(preferredProvider);

    final allPage = await db.queryLiveChannels(
      group: group,
      providerName: 'All',
      country: country,
      favoritesOnly: favoritesOnly,
      sportsOnly: sportsOnly,
      sportsRegion: sportsRegion,
      sportsLeague: sportsLeague,
      search: search,
      limit: limitPerQuery,
      offset: 0,
    );

    final seenKeys = <String>{};
    final primaryRaw = <IptvChannelEntry>[];
    final otherRaw = <IptvChannelEntry>[];

    for (final ch in allPage.channels) {
      if (!isFromEnabledProvider(ch.sourceName)) continue;
      if (extraFilter != null && !extraFilter(ch)) continue;
      final dedupKey =
          '${ch.sourceName.trim().toLowerCase()}::${ch.streamUrl.trim()}::${ch.id}';
      if (!seenKeys.add(dedupKey)) continue;

      if (primaryName.isNotEmpty && _sameProvider(ch.sourceName, primaryName)) {
        primaryRaw.add(ch);
      } else {
        otherRaw.add(ch);
      }
    }

    final result = _applyRankingAndFilter(
      primaryName: primaryName,
      primaryRaw: primaryRaw,
      otherRaw: otherRaw,
      sortMode: sortMode,
      hideDeadWhenVerified: hideDeadWhenVerified,
      showUnavailable: showUnavailable,
      rawTotal: allPage.total,
    );

    if (_filterCache.length >= _maxFilterCacheEntries) {
      _filterCache.remove(_filterCache.keys.first);
    }
    _filterCache[cacheKey] = _CachedFilterEntry(result, DateTime.now());
    _lastAggregatedPool = [...result.primaryChannels, ...result.otherChannels];
    return result;
  }

  AggregatedLiveChannelsResult _applyRankingAndFilter({
    required String primaryName,
    required List<IptvChannelEntry> primaryRaw,
    required List<IptvChannelEntry> otherRaw,
    required LiveSortMode sortMode,
    required bool hideDeadWhenVerified,
    required bool showUnavailable,
    required int rawTotal,
  }) {
    final providerRanks = enabledProviderPriorityRanks();
    final promotedIds = <String>{};

    // Detect when a secondary provider channel strictly outranks a matching
    // primary channel in Best Quality mode (stability -> qualityScore).
    if (sortMode == LiveSortMode.bestQuality && primaryRaw.isNotEmpty) {
      final primaryByNorm = <String, LiveChannelMetadata>{};
      for (final p in primaryRaw) {
        final key = _normalizedChannelKey(p.name);
        if (key.isEmpty) continue;
        final meta = inspectChannel(p);
        final prev = primaryByNorm[key];
        if (prev == null ||
            _healthOrder(meta.health) < _healthOrder(prev.health) ||
            (_healthOrder(meta.health) == _healthOrder(prev.health) &&
                meta.qualityScore > prev.qualityScore)) {
          primaryByNorm[key] = meta;
        }
      }
      for (final o in otherRaw) {
        final key = _normalizedChannelKey(o.name);
        final pMeta = primaryByNorm[key];
        if (pMeta == null) continue;
        final oMeta = inspectChannel(o);
        final betterHealth =
            _healthOrder(oMeta.health) < _healthOrder(pMeta.health);
        final sameHealthBetterQuality =
            _healthOrder(oMeta.health) == _healthOrder(pMeta.health) &&
                oMeta.qualityScore > pMeta.qualityScore &&
                oMeta.health != LiveChannelHealth.failed;
        if (betterHealth || sameHealthBetterQuality) {
          promotedIds.add(o.id);
        }
      }
    }

    final sortedPrimary = sortByHealth(
      primaryRaw,
      providerRanks: providerRanks,
      sortMode: sortMode,
    );
    final sortedOther = sortByHealth(
      otherRaw,
      providerRanks: providerRanks,
      sortMode: sortMode,
    );

    if (hideDeadWhenVerified && !showUnavailable) {
      final dead = <IptvChannelEntry>[];
      final livePrimary = <IptvChannelEntry>[];
      final liveOther = <IptvChannelEntry>[];

      for (final ch in sortedPrimary) {
        if (inspectChannel(ch).health == LiveChannelHealth.failed) {
          dead.add(ch);
        } else {
          livePrimary.add(ch);
        }
      }
      for (final ch in sortedOther) {
        if (inspectChannel(ch).health == LiveChannelHealth.failed) {
          dead.add(ch);
        } else {
          liveOther.add(ch);
        }
      }
      return AggregatedLiveChannelsResult(
        primaryProviderName: primaryName,
        primaryChannels: livePrimary,
        otherChannels: liveOther,
        deadChannels: dead,
        promotedChannelIds: promotedIds,
        rawTotal: rawTotal,
      );
    }

    return AggregatedLiveChannelsResult(
      primaryProviderName: primaryName,
      primaryChannels: sortedPrimary,
      otherChannels: sortedOther,
      deadChannels: const <IptvChannelEntry>[],
      promotedChannelIds: promotedIds,
      rawTotal: rawTotal,
    );
  }

  /// Returns the next best verified/non-failed backup channel for [currentUrl]
  /// from the aggregated pool, for one-tap player stall switching.
  IptvChannelEntry? nextVerifiedBackupFor({
    required String currentUrl,
    String channelName = '',
  }) {
    if (_lastAggregatedPool.isEmpty) return null;
    final normTarget = _normalizedChannelKey(channelName);
    final candidates = <IptvChannelEntry>[];
    for (final ch in _lastAggregatedPool) {
      if (ch.streamUrl.trim().isEmpty || ch.streamUrl.trim() == currentUrl.trim()) {
        continue;
      }
      final meta = inspectChannel(ch);
      if (meta.health == LiveChannelHealth.failed) continue;
      if (normTarget.isNotEmpty &&
          _normalizedChannelKey(ch.name) == normTarget) {
        candidates.insert(0, ch);
      } else {
        candidates.add(ch);
      }
    }
    if (candidates.isEmpty) return null;
    final sorted = sortByHealth(
      candidates,
      providerRanks: enabledProviderPriorityRanks(),
    );
    return sorted.first;
  }

  /// Lightweight concurrent health probe (max 5 in parallel, 2.5s timeout,
  /// 4-minute cache in [SportsStreamVerifier]). Defers automatically while a
  /// Live TV stream is actively playing unless [allowDuringPlayback] is true.
  Future<Map<String, SportsStreamProbeResult>> probeChannels(
    List<IptvChannelEntry> channels, {
    int maxToProbe = 24,
    bool forceRefresh = false,
    bool allowDuringPlayback = false,
  }) async {
    if (channels.isEmpty) return const {};
    if (!allowDuringPlayback && FloxPlayerService.instance.isLiveStreamActive.value) {
      debugPrint(
        '[SeekrVerified] probe deferred (${channels.length} channels): live playback active',
      );
      return const {};
    }
    final candidates = <SportsProbeCandidate>[];
    for (final ch in channels.take(maxToProbe)) {
      final url = ch.streamUrl.trim();
      if (url.isEmpty) continue;
      final auth = FloxIptvIngestionService.extractUrlAuthAndHeaders(
        url,
        customHeader: ch.customHeader,
        useStreamHeaders: true,
      );
      final headers = FloxPlayerService.buildPlaybackHeaders(
        headers: auth.headers,
        customHeader: ch.customHeader,
      );
      candidates.add(SportsProbeCandidate(
        url: url,
        headers: headers,
        labelHint: ch.name,
      ));
    }
    if (candidates.isEmpty) return const {};
    return SportsStreamVerifier.instance.probeCandidates(
      candidates,
      forceRefresh: forceRefresh,
    );
  }
}
