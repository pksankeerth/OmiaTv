import 'dart:async';
import '../flox_media_engine.dart';
import '../iptv_ingestion.dart';
import '../iptv_service.dart';
import '../settings_theme_store.dart';
import 'settings_store.dart';
import 'sports_channel_matcher.dart';
import 'sports_stream_verifier.dart';

enum LiveChannelHealth { verified, slow, unknown, failed }

class LiveChannelMetadata {
  final LiveChannelHealth health;
  final int latencyMs;
  final int resolutionRank;
  final String resolutionLabel;
  final double frameRate;

  const LiveChannelMetadata({
    required this.health,
    required this.latencyMs,
    required this.resolutionRank,
    required this.resolutionLabel,
    required this.frameRate,
  });

  String get fpsLabel {
    if (frameRate >= 48) return '${frameRate.round()}fps';
    return '';
  }
}

class AggregatedLiveChannelsResult {
  final String primaryProviderName;
  final List<IptvChannelEntry> primaryChannels;
  final List<IptvChannelEntry> otherChannels;
  final List<IptvChannelEntry> deadChannels;
  final int rawTotal;

  const AggregatedLiveChannelsResult({
    required this.primaryProviderName,
    required this.primaryChannels,
    required this.otherChannels,
    required this.deadChannels,
    required this.rawTotal,
  });

  bool get hasOtherSources => otherChannels.isNotEmpty;
  int get visibleCount => primaryChannels.length + otherChannels.length;
}

/// Shared multi-provider Live TV & Sports Hub aggregator and health verifier.
/// Queries matching channels from the #1 prioritized provider and all remaining
/// enabled providers, probes stream health concurrently with TTL caching, and
/// orders each tier with Green/verified before Amber/slow and Red/failed.
class LiveChannelAggregator {
  LiveChannelAggregator._();
  static final LiveChannelAggregator instance = LiveChannelAggregator._();

  static const int slowLatencyThresholdMs = 1800;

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

    if (probe == null) {
      return LiveChannelMetadata(
        health: LiveChannelHealth.unknown,
        latencyMs: 0,
        resolutionRank: resRank,
        resolutionLabel: resLabel,
        frameRate: fps,
      );
    }
    if (!probe.isLive) {
      return LiveChannelMetadata(
        health: LiveChannelHealth.failed,
        latencyMs: probe.latencyMs,
        resolutionRank: resRank,
        resolutionLabel: resLabel,
        frameRate: fps,
      );
    }
    final isSlow = probe.latencyMs > slowLatencyThresholdMs;
    return LiveChannelMetadata(
      health: isSlow ? LiveChannelHealth.slow : LiveChannelHealth.verified,
      latencyMs: probe.latencyMs,
      resolutionRank: resRank,
      resolutionLabel: resLabel,
      frameRate: fps,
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
  }) {
    final copy = List<IptvChannelEntry>.of(input);
    copy.sort((a, b) {
      final ma = inspectChannel(a);
      final mb = inspectChannel(b);
      final healthCmp =
          _healthOrder(ma.health).compareTo(_healthOrder(mb.health));
      if (healthCmp != 0) return healthCmp;

      if (ma.health == LiveChannelHealth.verified ||
          ma.health == LiveChannelHealth.slow) {
        final latCmp = ma.latencyMs.compareTo(mb.latencyMs);
        if (latCmp != 0) return latCmp;
      }

      final resCmp = mb.resolutionRank.compareTo(ma.resolutionRank);
      if (resCmp != 0) return resCmp;

      if (providerRanks != null) {
        final ra =
            providerRanks[a.sourceName.trim().toLowerCase()] ?? 999;
        final rb =
            providerRanks[b.sourceName.trim().toLowerCase()] ?? 999;
        if (ra != rb) return ra.compareTo(rb);
      }
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return copy;
  }

  /// Queries matching channels across the #1 prioritized provider and all
  /// remaining enabled providers using identical cascading filters.
  Future<AggregatedLiveChannelsResult> aggregateCascadingChannels({
    required String preferredProvider,
    required String group,
    required String country,
    required bool favoritesOnly,
    required bool sportsOnly,
    required String sportsRegion,
    required String sportsLeague,
    required String search,
    bool hideDeadWhenVerified = false,
    bool showUnavailable = false,
    bool Function(IptvChannelEntry ch)? extraFilter,
    int limitPerQuery = 400,
  }) async {
    final db = FloxIptvDatabase.instance;
    final primaryName = resolvePrimaryProviderName(preferredProvider);
    final providerRanks = enabledProviderPriorityRanks();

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

    final sortedPrimary = sortByHealth(primaryRaw);
    final sortedOther = sortByHealth(otherRaw, providerRanks: providerRanks);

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
        rawTotal: allPage.total,
      );
    }

    return AggregatedLiveChannelsResult(
      primaryProviderName: primaryName,
      primaryChannels: sortedPrimary,
      otherChannels: sortedOther,
      deadChannels: const <IptvChannelEntry>[],
      rawTotal: allPage.total,
    );
  }

  /// Lightweight concurrent health probe (max 5 in parallel, 2.5s timeout,
  /// 4-minute cache in [SportsStreamVerifier]) for matching live channels.
  Future<Map<String, SportsStreamProbeResult>> probeChannels(
    List<IptvChannelEntry> channels, {
    int maxToProbe = 24,
    bool forceRefresh = false,
  }) async {
    if (channels.isEmpty) return const {};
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
