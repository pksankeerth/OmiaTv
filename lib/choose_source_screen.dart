import 'dart:async';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'details_screen.dart' show FloxProviderSourceStatus;
import 'flox_media_engine.dart';
import 'flox_platform_io.dart';
import 'flox_typography.dart';
import 'playback_provider_service.dart';
import 'tv_focus.dart';
import 'services/om_ai_profile_memory.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';

class ResolvedStreamOption {
  final String providerName;
  final String addonName;
  final String title;
  final String description;
  final String url;
  final String? fallbackUrl;
  final String infoHash;
  final int? fileIdx;
  final List<String> sources;
  final List<String> qualityBadges;
  final List<String> detectedLanguages;
  final List<String> inlineSubtitles;
  final String filename;
  final Map<String, String> httpHeaders;
  final bool notWebReady;
  final String sourceCategory;
  final String fileSizeLabel;
  final int? seeders;
  final int? leechers;
  final String trackerName;
  final String ageLabel;
  final double sizeBytes;
  final bool isCachedDebrid;

  const ResolvedStreamOption({
    required this.providerName,
    required this.addonName,
    required this.title,
    required this.description,
    required this.url,
    this.fallbackUrl,
    this.infoHash = '',
    this.fileIdx,
    this.sources = const [],
    this.qualityBadges = const [],
    this.detectedLanguages = const ['English'],
    this.inlineSubtitles = const [],
    this.filename = '',
    this.httpHeaders = const {},
    this.notWebReady = false,
    this.sourceCategory = '',
    this.fileSizeLabel = '',
    this.seeders,
    this.leechers,
    this.trackerName = '',
    this.ageLabel = '',
    this.sizeBytes = 0,
    this.isCachedDebrid = false,
  });

  bool get needsDebridResolution =>
      infoHash.trim().isNotEmpty &&
      (url.trim().isEmpty || url.trim().startsWith('magnet:'));

  String get effectiveSourceCategory {
    if (sourceCategory.trim().isNotEmpty) return sourceCategory;
    final p = '${providerName.toUpperCase()} ${qualityBadges.join(' ').toUpperCase()}';
    if (p.contains('RD+') || p.contains('REAL-DEBRID') || p.contains('REALDEBRID') || p.contains('(RD)')) {
      return 'RD';
    }
    if (p.contains('TB+') || p.contains('TORBOX') || p.contains('(TB)')) {
      return 'TB';
    }
    if (p.contains('AD+') || p.contains('ALLDEBRID') || p.contains('(AD)')) {
      return 'AD';
    }
    if (p.contains('PM+') || p.contains('PREMIUMIZE') || p.contains('(PM)')) {
      return 'PM';
    }
    if (p.contains('EMBY') || p.contains('JELLYFIN') || p.contains('SILO') || p.contains('SILLO') || p.contains('WEBDAV') || p.contains('PERSONAL SERVER')) {
      return 'Emby / Media';
    }
    if (p.contains('CLOUDSTREAM')) return 'CloudStream';
    if (p.contains('TORRENT') || p.contains('KNABEN') || p.contains('PIRATEBAY') || p.contains('NYAA') || p.contains('SOLIDTORRENTS') || p.contains('RARBG') || p.contains('PROWLARR') || p.contains('JACKETT') || p.contains('EASYNEWS') || p.contains('UMAX') || p.contains('FLIXSTREAMS') || p.contains('EXTERNAL')) {
      return 'Torrent / External';
    }
    return 'Stremio';
  }

  String get effectiveFileSizeLabel {
    if (fileSizeLabel.trim().isNotEmpty) return fileSizeLabel.trim();
    return FloxPlaybackProviderService.extractFileSizeLabel(
      '$title $description',
    );
  }

  double get effectiveSizeBytes {
    if (sizeBytes > 0) return sizeBytes;
    return FloxPlaybackProviderService.parseFileSizeBytes(
      effectiveFileSizeLabel.isNotEmpty
          ? effectiveFileSizeLabel
          : '$title $description',
    );
  }

  String get releaseDisplayName {
    final cleanTitle = title.trim();
    final descLines = description
        .split('\n')
        .map((l) => l.trim())
        .where((l) => l.isNotEmpty)
        .toList();
    if (cleanTitle.isNotEmpty &&
        cleanTitle.toLowerCase() != 'direct stream' &&
        (cleanTitle.length >= 16 || descLines.isEmpty)) {
      return cleanTitle;
    }
    if (descLines.isNotEmpty) {
      return descLines.first;
    }
    return cleanTitle.isNotEmpty ? cleanTitle : providerName;
  }

  int get resolutionRank =>
      FloxPlaybackProviderService.resolutionRankOf(_combinedMetaText);

  static final RegExp _kSubtitleMarkerRegex = RegExp(
    r'\b(SUB|SUBS|SUBBED|ESUB|ESUBS|MSUB|MSUBS|MULTISUB|MULTI[- ]?SUB|CC|SDH|CAPTIONS?|SOFTSUB|SOFT[- ]?SUB|HARDSUB|HC|SRT|VTT)\b',
    caseSensitive: false,
  );

  String get _combinedMetaText =>
      '$providerName $addonName $title $description $filename ${qualityBadges.join(' ')}';

  bool get hasSubtitlesOrCc =>
      inlineSubtitles.isNotEmpty ||
      _kSubtitleMarkerRegex.hasMatch(_combinedMetaText);

  ({String label, bool confirmed, int rank}) get resolutionBadge =>
      FloxPlaybackProviderService.detectResolutionBadge(_combinedMetaText);

  ({String label, bool confirmed, bool isUnknown}) get audioBadge =>
      FloxPlaybackProviderService.detectAudioBadge(_combinedMetaText);

  ({String label, bool confirmed, bool isUnknown}) get subtitleBadge =>
      FloxPlaybackProviderService.detectSubtitleBadge(
        _combinedMetaText,
        subtitles: inlineSubtitles,
      );

  bool get hasEnglishAudio => audioBadge.confirmed;

  bool get hasEnglishSubtitlesOrCc => subtitleBadge.confirmed;

  int get defaultPreferenceRank =>
      FloxPlaybackProviderService.defaultPreferenceRank(
        _combinedMetaText,
        subtitles: inlineSubtitles,
      );

  int get sourcePriorityTier =>
      FloxPlaybackProviderService.sourcePriorityTierForMetadata(
        providerName: providerName,
        addonName: addonName,
        trackerName: trackerName,
        sourceCategory: sourceCategory,
        qualityBadges: qualityBadges,
        isCachedDebrid: isCachedDebrid,
      );

  String get canonicalProviderName =>
      FloxPlaybackProviderService.canonicalSourceProviderName(
        providerName,
        addonName: addonName,
        trackerName: trackerName,
        sourceCategory: sourceCategory,
        isCachedDebrid: isCachedDebrid,
      );

  String? get providerBadgeLabel {
    final cat = effectiveSourceCategory;
    if (cat == 'RD') return isCachedDebrid ? 'RD+' : 'RD';
    if (cat == 'TB') return isCachedDebrid ? 'TB+' : 'TB';
    if (cat == 'AD') return isCachedDebrid ? 'AD+' : 'AD';
    if (cat == 'PM') return isCachedDebrid ? 'PM+' : 'PM';
    final clean = canonicalProviderName.trim();
    return clean.isNotEmpty ? clean : null;
  }

  List<String> get conciseMatchBadges {
    final pLabel = providerBadgeLabel;
    return [
      resolutionBadge.label,
      audioBadge.label,
      subtitleBadge.label,
      if (pLabel != null) pLabel,
    ];
  }

  ResolvedStreamOption copyWith({
    String? url,
    String? fallbackUrl,
    List<String>? qualityBadges,
    List<String>? inlineSubtitles,
    String? filename,
    Map<String, String>? httpHeaders,
    String? sourceCategory,
    String? fileSizeLabel,
    int? seeders,
    int? leechers,
    String? trackerName,
    String? ageLabel,
    double? sizeBytes,
    bool? isCachedDebrid,
  }) {
    return ResolvedStreamOption(
      providerName: providerName,
      addonName: addonName,
      title: title,
      description: description,
      url: url ?? this.url,
      fallbackUrl: fallbackUrl ?? this.fallbackUrl,
      infoHash: infoHash,
      fileIdx: fileIdx,
      sources: sources,
      qualityBadges: qualityBadges ?? this.qualityBadges,
      detectedLanguages: detectedLanguages,
      inlineSubtitles: inlineSubtitles ?? this.inlineSubtitles,
      filename: filename ?? this.filename,
      httpHeaders: httpHeaders ?? this.httpHeaders,
      notWebReady: notWebReady,
      sourceCategory: sourceCategory ?? this.sourceCategory,
      fileSizeLabel: fileSizeLabel ?? this.fileSizeLabel,
      seeders: seeders ?? this.seeders,
      leechers: leechers ?? this.leechers,
      trackerName: trackerName ?? this.trackerName,
      ageLabel: ageLabel ?? this.ageLabel,
      sizeBytes: sizeBytes ?? this.sizeBytes,
      isCachedDebrid: isCachedDebrid ?? this.isCachedDebrid,
    );
  }

  static List<String> detectLanguagesFromText(String combinedText) {
    final upper = ' ${combinedText.toUpperCase()} ';
    final found = <String>{};

    bool hasToken(RegExp regex) => regex.hasMatch(upper);

    if (hasToken(RegExp(r'(?<![A-Z0-9])(EN|ENG|ENGLISH)(?![A-Z0-9])'))) {
      found.add('English');
    }
    if (hasToken(RegExp(r'(?<![A-Z0-9])(FR|FRE|FRA|FRENCH)(?![A-Z0-9])'))) {
      found.add('French');
    }
    if (hasToken(RegExp(r'(?<![A-Z0-9])(DE|DEU|GER|GERMAN)(?![A-Z0-9])'))) {
      found.add('German');
    }
    if (hasToken(RegExp(r'(?<![A-Z0-9])(TE|TEL|TELUGU)(?![A-Z0-9])'))) {
      found.add('Telugu');
    }
    if (hasToken(RegExp(r'(?<![A-Z0-9])(TA|TAM|TAMIL)(?![A-Z0-9])'))) {
      found.add('Tamil');
    }
    if (hasToken(RegExp(r'(?<![A-Z0-9])(HI|HIN|HINDI)(?![A-Z0-9])'))) {
      found.add('Hindi');
    }

    if (found.isEmpty) {
      final hasNonEnglishTag = hasToken(
        RegExp(
          r'(?<![A-Z0-9])(CZ|CS|CZECH|ES|SPA|SPANISH|IT|ITA|ITALIAN|RU|RUS|RUSSIAN|JA|JPN|JAPANESE|KO|KOR|KOREAN|ZH|CHI|CHINESE|AR|ARA|ARABIC)(?![A-Z0-9])',
        ),
      );
      if (!hasNonEnglishTag) {
        found.add('English');
      }
    }

    return found.toList();
  }

  factory ResolvedStreamOption.fromUnifiedCandidate(
    FloxUnifiedStreamCandidate c,
  ) {
    return ResolvedStreamOption(
      providerName: c.providerName,
      addonName: c.addonName,
      title: c.title,
      description: c.description,
      url: c.url,
      infoHash: c.infoHash,
      fileIdx: c.fileIdx,
      sources: c.sources,
      qualityBadges: c.qualityBadges,
      detectedLanguages: detectLanguagesFromText(
        '${c.addonName} ${c.title} ${c.description} ${c.filename}',
      ),
      inlineSubtitles: c.inlineSubtitles,
      filename: c.filename,
      httpHeaders: c.httpHeaders,
      notWebReady: c.notWebReady,
      sourceCategory: c.sourceCategory,
      fileSizeLabel: c.fileSizeLabel,
      seeders: c.seeders,
      leechers: c.leechers,
      trackerName: c.trackerName,
      ageLabel: c.ageLabel,
      sizeBytes: c.sizeBytes,
      isCachedDebrid: c.isCachedDebrid,
    );
  }
}

enum _DebrifySortMode {
  addonOrder('Addon order'),
  quality('Quality'),
  size('Size'),
  seeders('Seeders');

  final String label;
  const _DebrifySortMode(this.label);
}

enum _DebrifyQualityFilter {
  all('All'),
  uhd4k('4K'),
  fhd1080('1080p'),
  cachedDebrid('Cached Debrid');

  final String label;
  const _DebrifyQualityFilter(this.label);
}

class FloxChooseSourceScreen extends StatefulWidget {
  final String title;
  final String releaseYear;
  final String metaLine;
  final String backdropUrl;
  final String? episodeLabel;
  final List<ResolvedStreamOption> streams;
  final ValueListenable<List<ResolvedStreamOption>>? streamsListenable;
  final ValueListenable<bool>? loadingListenable;
  final ValueListenable<String>? statusListenable;
  final ValueListenable<String>? diagnosticTraceListenable;
  final ValueListenable<List<FloxProviderSourceStatus>>?
      providerStatusesListenable;
  final bool isLoading;
  final ResolvedStreamOption? pinnedStream;
  final List<String> externalSubtitles;
  final ValueChanged<ResolvedStreamOption> onSelectStream;
  final ValueChanged<ResolvedStreamOption> onChoosePlayer;
  final ValueChanged<ResolvedStreamOption> onPinStream;
  final VoidCallback? onRefresh;

  const FloxChooseSourceScreen({
    super.key,
    required this.title,
    this.releaseYear = '',
    required this.metaLine,
    required this.backdropUrl,
    this.episodeLabel,
    required this.streams,
    this.streamsListenable,
    this.loadingListenable,
    this.statusListenable,
    this.diagnosticTraceListenable,
    this.providerStatusesListenable,
    this.isLoading = false,
    this.pinnedStream,
    this.externalSubtitles = const [],
    required this.onSelectStream,
    required this.onChoosePlayer,
    required this.onPinStream,
    this.onRefresh,
  });

  @override
  State<FloxChooseSourceScreen> createState() => _FloxChooseSourceScreenState();
}

enum _BestStreamProbeState { idle, checking, verified, fallback }

class _FloxChooseSourceScreenState extends State<FloxChooseSourceScreen> {
  static const List<String> languageOptions = [
    'All',
    'English',
    'French',
    'German',
    'Telugu',
    'Tamil',
    'Hindi',
  ];

  static const List<String> subtitleOptions = [
    'All',
    'English CC / Subs',
    'Has Subtitles / CC',
  ];

  String selectedSourceName = 'All';
  _DebrifySortMode selectedSort = _DebrifySortMode.addonOrder;
  _DebrifyQualityFilter selectedQualityFilter = _DebrifyQualityFilter.all;
  String selectedLanguageFilter = 'All';
  String selectedSubtitleFilter = 'All';
  bool exactTitleOnly = false;
  bool showDiagnostics = false;
  bool _showZeroStreamProviders = false;

  _BestStreamProbeState _bestProbeState = _BestStreamProbeState.idle;
  ResolvedStreamOption? _verifiedBestStream;
  String _lastProbedSignature = '';
  int _probeRunId = 0;
  FloxHttpProbeCancelToken? _activeProbeCancel;

  final FocusNode _detailsBackNode = FocusNode(debugLabel: 'choose_source_back');
  final FocusNode _diagnosticsBtnNode =
      FocusNode(debugLabel: 'choose_source_diagnostics');
  final FocusNode _sortBtnNode = FocusNode(debugLabel: 'choose_source_sort');
  final FocusNode _filterBtnNode = FocusNode(debugLabel: 'choose_source_filter');
  bool _requestedInitialCardFocus = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final currentStreams = widget.streamsListenable?.value ?? widget.streams;
      if (currentStreams.isEmpty) {
        safeRequestFocus(_detailsBackNode, isMounted: () => mounted);
      }
    });
  }

  @override
  void dispose() {
    _activeProbeCancel?.cancel();
    _detailsBackNode.dispose();
    _diagnosticsBtnNode.dispose();
    _sortBtnNode.dispose();
    _filterBtnNode.dispose();
    super.dispose();
  }

  void _scheduleBestStreamVerification(List<ResolvedStreamOption> candidates) {
    if (candidates.isEmpty) {
      if (_lastProbedSignature.isNotEmpty) {
        _activeProbeCancel?.cancel();
        _probeRunId++;
        _lastProbedSignature = '';
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted) return;
          setState(() {
            _bestProbeState = _BestStreamProbeState.idle;
            _verifiedBestStream = null;
          });
        });
      }
      return;
    }

    final ranked = List<ResolvedStreamOption>.from(candidates)
      ..sort((a, b) {
        final tierCmp = a.sourcePriorityTier.compareTo(b.sourcePriorityTier);
        if (tierCmp != 0) return tierCmp;
        if (a.sourcePriorityTier == 0) {
          final aCached = a.isCachedDebrid ? 1 : 0;
          final bCached = b.isCachedDebrid ? 1 : 0;
          if (aCached != bCached) return bCached.compareTo(aCached);
          final resCmp = b.resolutionRank.compareTo(a.resolutionRank);
          if (resCmp != 0) return resCmp;
        }
        final prefCmp = b.defaultPreferenceRank.compareTo(a.defaultPreferenceRank);
        if (prefCmp != 0) return prefCmp;
        final aCached = a.isCachedDebrid ? 1 : 0;
        final bCached = b.isCachedDebrid ? 1 : 0;
        if (aCached != bCached) return bCached.compareTo(aCached);
        final aDirect = a.url.startsWith('http') && !a.needsDebridResolution ? 1 : 0;
        final bDirect = b.url.startsWith('http') && !b.needsDebridResolution ? 1 : 0;
        if (aDirect != bDirect) return bDirect.compareTo(aDirect);
        final resCmp = b.resolutionRank.compareTo(a.resolutionRank);
        if (resCmp != 0) return resCmp;
        final sizeCmp = b.effectiveSizeBytes.compareTo(a.effectiveSizeBytes);
        if (sizeCmp != 0) return sizeCmp;
        return (b.seeders ?? -1).compareTo(a.seeders ?? -1);
      });
    final topCandidates = ranked.take(3).toList();
    final sig = topCandidates
        .map((c) => '${c.providerName}|${c.url}|${c.title}|${c.filename}|${c.inlineSubtitles.join(',')}')
        .join('||');
    if (sig == _lastProbedSignature) return;

    _lastProbedSignature = sig;
    _activeProbeCancel?.cancel();
    final cancelToken = FloxHttpProbeCancelToken();
    _activeProbeCancel = cancelToken;
    final runId = ++_probeRunId;

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || runId != _probeRunId) return;
      setState(() {
        _bestProbeState = _BestStreamProbeState.checking;
        _verifiedBestStream = topCandidates.first;
      });
      unawaited(
        _runBestStreamProbe(
          candidates: topCandidates,
          runId: runId,
          cancelToken: cancelToken,
        ),
      );
    });
  }

  Future<void> _runBestStreamProbe({
    required List<ResolvedStreamOption> candidates,
    required int runId,
    required FloxHttpProbeCancelToken cancelToken,
  }) async {
    for (final cand in candidates) {
      if (!mounted || runId != _probeRunId || cancelToken.isCancelled) return;
      final url = cand.url.trim();
      if (!url.startsWith('http') || cand.needsDebridResolution) {
        continue;
      }
      final ok = await probePlayableStreamUrl(
        url,
        headers: cand.httpHeaders.isNotEmpty ? cand.httpHeaders : null,
        timeout: const Duration(milliseconds: 2800),
        cancelToken: cancelToken,
      );
      if (!mounted || runId != _probeRunId || cancelToken.isCancelled) return;
      if (ok) {
        setState(() {
          _verifiedBestStream = cand;
          _bestProbeState = _BestStreamProbeState.verified;
        });
        return;
      }
    }

    if (!mounted || runId != _probeRunId || cancelToken.isCancelled) return;
    setState(() {
      _verifiedBestStream = candidates.first;
      _bestProbeState = _BestStreamProbeState.fallback;
    });
  }

  static String _shortProviderError(String? rawError) {
    final err = (rawError ?? '').trim();
    if (err.isEmpty) return '';
    final httpMatch = RegExp(r'HTTP\s*\d+').firstMatch(err);
    if (httpMatch != null) return httpMatch.group(0)!;
    final lower = err.toLowerCase();
    if (lower.contains('timeout')) return 'Timeout';
    if (lower.contains('skipped')) return 'Skipped';
    if (lower.contains('socket') || lower.contains('failed host')) {
      return 'Network err';
    }
    return err.length > 22 ? '${err.substring(0, 19)}...' : err;
  }

  bool get _hasActiveFilters =>
      selectedSourceName != 'All' ||
      selectedQualityFilter != _DebrifyQualityFilter.all ||
      selectedLanguageFilter != 'All' ||
      selectedSubtitleFilter != 'All' ||
      exactTitleOnly;

  void _resetAllFilters() {
    setState(() {
      selectedSourceName = 'All';
      selectedQualityFilter = _DebrifyQualityFilter.all;
      selectedLanguageFilter = 'All';
      selectedSubtitleFilter = 'All';
      exactTitleOnly = false;
    });
  }

  bool _matchesTitleFilter(ResolvedStreamOption stream) {
    if (!exactTitleOnly) return true;
    final normalizedTitle = widget.title
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ')
        .trim();
    if (normalizedTitle.isEmpty) return true;
    final hay = '${stream.title} ${stream.description}'
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9\s]'), ' ');
    return hay.contains(normalizedTitle);
  }

  bool _matchesQualityFilter(ResolvedStreamOption stream) {
    switch (selectedQualityFilter) {
      case _DebrifyQualityFilter.all:
        return true;
      case _DebrifyQualityFilter.uhd4k:
        return stream.resolutionRank >= 4;
      case _DebrifyQualityFilter.fhd1080:
        return stream.resolutionRank == 3;
      case _DebrifyQualityFilter.cachedDebrid:
        if (stream.isCachedDebrid) return true;
        final upper = stream.qualityBadges.join(' ').toUpperCase();
        return upper.contains('RD+') ||
            upper.contains('TB+') ||
            upper.contains('AD+') ||
            upper.contains('PM+') ||
            upper.contains('CACHED');
    }
  }

  bool _matchesLanguageFilter(ResolvedStreamOption stream) {
    if (selectedLanguageFilter == 'All') return true;
    return stream.detectedLanguages.contains(selectedLanguageFilter);
  }

  bool _matchesSubtitleFilter(ResolvedStreamOption stream) {
    switch (selectedSubtitleFilter) {
      case 'English CC / Subs':
        return stream.hasEnglishSubtitlesOrCc;
      case 'Has Subtitles / CC':
        return stream.hasSubtitlesOrCc;
      default:
        return true;
    }
  }

  List<ResolvedStreamOption> _deduplicateStreams(
    List<ResolvedStreamOption> input,
  ) {
    final seen = <String>{};
    final out = <ResolvedStreamOption>[];
    for (final s in input) {
      final url = s.url.trim().toLowerCase();
      final hash = s.infoHash.trim().toLowerCase();
      final prov = s.canonicalProviderName.toLowerCase();
      final key = url.startsWith('http')
          ? 'u:$prov:$url'
          : (hash.isNotEmpty
              ? 'h:$prov:$hash:${s.fileIdx ?? -1}'
              : 't:$prov:${s.title.trim().toLowerCase()}:${s.effectiveSizeBytes.round()}');
      if (seen.add(key)) {
        out.add(s);
      }
    }
    return out;
  }

  List<ResolvedStreamOption> _applySort(List<ResolvedStreamOption> input) {
    if (input.length <= 1) return input;
    final sorted = List<ResolvedStreamOption>.from(input);
    switch (selectedSort) {
      case _DebrifySortMode.addonOrder:
        final countsByGroup = <String, int>{};
        for (final s in sorted) {
          final g = s.canonicalProviderName.toLowerCase();
          countsByGroup[g] = (countsByGroup[g] ?? 0) + 1;
        }
        sorted.sort((a, b) {
          final tierCmp = a.sourcePriorityTier.compareTo(b.sourcePriorityTier);
          if (tierCmp != 0) return tierCmp;

          // Tier 1 (Debrid API): cached/instant first, then 4K > 1080p > 720p.
          if (a.sourcePriorityTier == 0) {
            final aCached = a.isCachedDebrid ? 1 : 0;
            final bCached = b.isCachedDebrid ? 1 : 0;
            if (aCached != bCached) return bCached.compareTo(aCached);

            final resCmp = b.resolutionRank.compareTo(a.resolutionRank);
            if (resCmp != 0) return resCmp;

            final prefCmp =
                b.defaultPreferenceRank.compareTo(a.defaultPreferenceRank);
            if (prefCmp != 0) return prefCmp;

            final aDirect =
                a.url.startsWith('http') && !a.needsDebridResolution ? 1 : 0;
            final bDirect =
                b.url.startsWith('http') && !b.needsDebridResolution ? 1 : 0;
            if (aDirect != bDirect) return bDirect.compareTo(aDirect);

            return b.effectiveSizeBytes.compareTo(a.effectiveSizeBytes);
          }

          // Tier 2 (External Add-ons) & Tier 3 (Public / IPTV VOD):
          // grouped strictly by canonical add-on name, ordered by most streams first.
          final aGroup = a.canonicalProviderName.toLowerCase();
          final bGroup = b.canonicalProviderName.toLowerCase();
          if (aGroup != bGroup) {
            final cntCmp = (countsByGroup[bGroup] ?? 0)
                .compareTo(countsByGroup[aGroup] ?? 0);
            if (cntCmp != 0) return cntCmp;
            final nameCmp = aGroup.compareTo(bGroup);
            if (nameCmp != 0) return nameCmp;
          }

          final prefCmp =
              b.defaultPreferenceRank.compareTo(a.defaultPreferenceRank);
          if (prefCmp != 0) return prefCmp;

          final resCmp = b.resolutionRank.compareTo(a.resolutionRank);
          if (resCmp != 0) return resCmp;

          final sizeCmp = b.effectiveSizeBytes.compareTo(a.effectiveSizeBytes);
          if (sizeCmp != 0) return sizeCmp;

          return (b.seeders ?? -1).compareTo(a.seeders ?? -1);
        });
      case _DebrifySortMode.quality:
        sorted.sort((a, b) {
          final rCmp = b.resolutionRank.compareTo(a.resolutionRank);
          if (rCmp != 0) return rCmp;
          final cCmp = (b.isCachedDebrid ? 1 : 0)
              .compareTo(a.isCachedDebrid ? 1 : 0);
          if (cCmp != 0) return cCmp;
          return b.effectiveSizeBytes.compareTo(a.effectiveSizeBytes);
        });
      case _DebrifySortMode.size:
        sorted.sort(
          (a, b) => b.effectiveSizeBytes.compareTo(a.effectiveSizeBytes),
        );
      case _DebrifySortMode.seeders:
        sorted.sort(
          (a, b) => (b.seeders ?? -1).compareTo(a.seeders ?? -1),
        );
    }
    return sorted;
  }

  void _openSortPickerDialog() {
    showFloxDialogWithFocusRestore<void>(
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
          child: Dialog(
            backgroundColor: const Color(0xFF131824),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: const BorderSide(color: Colors.white12),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 400),
              child: Padding(
                padding: const EdgeInsets.all(20),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Sort sources',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: FloxTypography.screenTitleSize,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 12),
                    for (final mode in _DebrifySortMode.values) ...[
                      _ModalOptionRow(
                        label: mode.label,
                        isSelected: selectedSort == mode,
                        autofocus: selectedSort == mode,
                        icon: switch (mode) {
                          _DebrifySortMode.addonOrder =>
                            Icons.reorder_rounded,
                          _DebrifySortMode.quality => Icons.hd_rounded,
                          _DebrifySortMode.size => Icons.sd_storage_rounded,
                          _DebrifySortMode.seeders =>
                            Icons.north_rounded,
                        },
                        onTap: () {
                          setState(() => selectedSort = mode);
                          Navigator.pop(ctx);
                        },
                      ),
                      const SizedBox(height: 6),
                    ],
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }

  void _openFilterPickerDialog() {
    showFloxDialogWithFocusRestore<void>(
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
          child: StatefulBuilder(
            builder: (context, setDlgState) => Dialog(
              backgroundColor: const Color(0xFF131824),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(18),
                side: const BorderSide(color: Colors.white12),
              ),
              child: ConstrainedBox(
                constraints: const BoxConstraints(maxWidth: 520),
                child: Padding(
                  padding: const EdgeInsets.all(22),
                  child: SingleChildScrollView(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Row(
                          children: [
                            const Expanded(
                              child: Text(
                                'Filter streams',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: FloxTypography.screenTitleSize,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                            FloxTvFocusable(
                              borderRadius: BorderRadius.circular(8),
                              onTap: () {
                                _resetAllFilters();
                                setDlgState(() {});
                              },
                              builder: (_, focused) => Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: focused
                                      ? kFloxTvFocusFill
                                      : Colors.white.withValues(alpha: 0.06),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: focused
                                        ? kFloxTvAccent
                                        : Colors.white12,
                                  ),
                                  boxShadow: focused
                                      ? kFloxTvDoubleRingShadows
                                      : null,
                                ),
                                child: Text(
                                  'Reset all',
                                  style: TextStyle(
                                    color: focused
                                        ? kFloxTvInvertedText
                                        : const Color(0xFF38BDF8),
                                    fontSize: FloxTypography.subtitleSize,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ),
                          ],
                        ),
                        const SizedBox(height: 14),
                        const Text(
                          'QUALITY & CACHE',
                          style: TextStyle(
                            color: Colors.white54,
                            fontSize: FloxTypography.badgeSize,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (int i = 0;
                                i < _DebrifyQualityFilter.values.length;
                                i++)
                              _FilterChipFocusable(
                                label: _DebrifyQualityFilter.values[i].label,
                                selected: selectedQualityFilter ==
                                    _DebrifyQualityFilter.values[i],
                                autofocus: i == 0,
                                onTap: () {
                                  setState(
                                    () => selectedQualityFilter =
                                        _DebrifyQualityFilter.values[i],
                                  );
                                  setDlgState(() {});
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'LANGUAGE',
                          style: TextStyle(
                            color: Colors.white54,
                            fontSize: FloxTypography.badgeSize,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final lang in languageOptions)
                              _FilterChipFocusable(
                                label: lang,
                                selected: selectedLanguageFilter == lang,
                                onTap: () {
                                  setState(() => selectedLanguageFilter = lang);
                                  setDlgState(() {});
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        const Text(
                          'SUBTITLES / CC (Base: English)',
                          style: TextStyle(
                            color: Colors.white54,
                            fontSize: FloxTypography.badgeSize,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 8),
                        Wrap(
                          spacing: 8,
                          runSpacing: 8,
                          children: [
                            for (final subOpt in subtitleOptions)
                              _FilterChipFocusable(
                                label: subOpt,
                                selected: selectedSubtitleFilter == subOpt,
                                onTap: () {
                                  setState(
                                    () => selectedSubtitleFilter = subOpt,
                                  );
                                  setDlgState(() {});
                                },
                              ),
                          ],
                        ),
                        const SizedBox(height: 16),
                        _ModalOptionRow(
                          label: 'Exact title match only',
                          isSelected: exactTitleOnly,
                          icon: exactTitleOnly
                              ? Icons.check_box_rounded
                              : Icons.check_box_outline_blank_rounded,
                          onTap: () {
                            setState(() => exactTitleOnly = !exactTitleOnly);
                            setDlgState(() {});
                          },
                        ),
                        const SizedBox(height: 14),
                        Align(
                          alignment: Alignment.centerRight,
                          child: FloxTvFocusable(
                            borderRadius: BorderRadius.circular(10),
                            onTap: () => Navigator.pop(ctx),
                            builder: (_, focused) => Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 18,
                                vertical: 9,
                              ),
                              decoration: BoxDecoration(
                                color: focused
                                    ? const Color(0xFF38BDF8)
                                    : const Color(0xFFF43F5E),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: focused ? Colors.white : Colors.transparent,
                                  width: 2,
                                ),
                              ),
                              child: const Text(
                                'Done',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontWeight: FontWeight.w800,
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
        ),
      ),
    );
  }

  void _openTvStreamActionDialog(ResolvedStreamOption stream, bool isPinned) {
    showDialog(
      context: context,
      builder: (ctx) => Dialog(
        backgroundColor: const Color(0xFF131824),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(18),
          side: const BorderSide(color: Colors.white12),
        ),
        child: ConstrainedBox(
          constraints: const BoxConstraints(maxWidth: 500),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 22, 24, 22),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  sanitizeFloxDisplayText(stream.releaseDisplayName),
                  maxLines: 2,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.sectionHeaderSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 4),
                Text(
                  sanitizeFloxDisplayText(
                    '${stream.providerName} • ${stream.qualityBadges.join(' • ')}',
                  ),
                  style: const TextStyle(
                    color: Color(0xFF38BDF8),
                    fontSize: FloxTypography.bodyTitleSize,
                    fontWeight: FontWeight.w700,
                  ),
                ),
                const SizedBox(height: 16),
                _PlayerOptionTile(
                  icon: Icons.smart_display_rounded,
                  iconColor: const Color(0xFF00E5FF),
                  title: 'Play in OmiaTV Player',
                  subtitle: 'Unified Media3 ExoPlayer • Audio & Subtitles',
                  autofocus: true,
                  onTap: () {
                    Navigator.pop(ctx);
                    widget.onSelectStream(stream);
                  },
                ),
                _PlayerOptionTile(
                  icon: isPinned
                      ? Icons.push_pin_rounded
                      : Icons.push_pin_outlined,
                  iconColor: const Color(0xFF34D399),
                  title: isPinned
                      ? 'Pinned as Default Source'
                      : 'Pin This Source',
                  subtitle:
                      'Use this exact stream automatically when pressing Play',
                  onTap: () {
                    Navigator.pop(ctx);
                    widget.onPinStream(stream);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFF1E293B),
                        content: Text(
                          'Pinned "${stream.releaseDisplayName}" for future plays!',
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

  List<FloxProviderSourceStatus> _buildSidebarProviders(
    List<ResolvedStreamOption> activeStreams,
    List<FloxProviderSourceStatus> statuses,
  ) {
    final byCanonicalKey = <String, FloxProviderSourceStatus>{};
    final liveCounts = <String, int>{};
    final bestTierByKey = <String, int>{};

    for (final s in activeStreams) {
      final cleanName = s.canonicalProviderName;
      final key = cleanName.toLowerCase();
      liveCounts[key] = (liveCounts[key] ?? 0) + 1;
      final t = s.sourcePriorityTier;
      final prevTier = bestTierByKey[key];
      if (prevTier == null || t < prevTier) {
        bestTierByKey[key] = t;
      }
      if (!byCanonicalKey.containsKey(key)) {
        byCanonicalKey[key] = FloxProviderSourceStatus(
          name: cleanName,
          isLoading: false,
          count: 0,
        );
      }
    }

    for (final st in statuses) {
      final cleanName = FloxPlaybackProviderService.canonicalSourceProviderName(
        st.name,
      );
      final key = cleanName.toLowerCase();
      final existing = byCanonicalKey[key];
      final liveCount = liveCounts[key] ?? 0;
      if (existing == null) {
        byCanonicalKey[key] = FloxProviderSourceStatus(
          name: cleanName,
          isLoading: st.isLoading,
          count: st.isLoading
              ? liveCount
              : (liveCount > 0 ? liveCount : st.count),
          error: st.error,
        );
      } else {
        final mergedCount = liveCount > 0
            ? liveCount
            : (existing.count > st.count ? existing.count : st.count);
        byCanonicalKey[key] = FloxProviderSourceStatus(
          name: existing.name,
          isLoading: existing.isLoading || st.isLoading,
          count: mergedCount,
          error: existing.error ?? st.error,
        );
      }
    }

    // Finalize live counts so merged duplicate add-on aliases never drift.
    final merged = byCanonicalKey.entries.map((e) {
      final live = liveCounts[e.key] ?? 0;
      return live > 0 ? e.value.copyWith(count: live) : e.value;
    }).toList();

    int providerTier(FloxProviderSourceStatus p) {
      final fromStreams = bestTierByKey[p.name.toLowerCase()];
      if (fromStreams != null) return fromStreams;
      return FloxPlaybackProviderService.sourcePriorityTierForMetadata(
        providerName: p.name,
      );
    }

    // Strict 3-tier order:
    // Tier 1 (Debrid API) -> Tier 2 (External Add-ons, most streams first) ->
    // Tier 3 (Public / IPTV VOD). 0-stream finished providers move to bottom.
    merged.sort((a, b) {
      final aHasStreams = a.count > 0 || a.isLoading;
      final bHasStreams = b.count > 0 || b.isLoading;
      if (aHasStreams != bHasStreams) return aHasStreams ? -1 : 1;

      if (aHasStreams) {
        final aTier = providerTier(a);
        final bTier = providerTier(b);
        if (aTier != bTier) return aTier.compareTo(bTier);
      }

      final countCmp = b.count.compareTo(a.count);
      if (countCmp != 0) return countCmp;
      if (a.isLoading != b.isLoading) return a.isLoading ? -1 : 1;
      return a.name.toLowerCase().compareTo(b.name.toLowerCase());
    });
    return merged;
  }

  Widget _buildLeftSidebar({
    required List<ResolvedStreamOption> activeStreams,
    required List<FloxProviderSourceStatus> providerRows,
    required bool activeLoading,
  }) {
    final completedCount = providerRows.where((p) => !p.isLoading).length;
    return Container(
      width: 260,
      decoration: BoxDecoration(
        color: const Color(0xFF0D1119),
        border: Border(
          right: BorderSide(
            color: Colors.white.withValues(alpha: 0.08),
          ),
        ),
      ),
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 16, 16, 10),
              child: Row(
                children: [
                  FloxTvFocusable(
                    focusNode: _detailsBackNode,
                    borderRadius: BorderRadius.circular(10),
                    onTap: () => Navigator.pop(context),
                    builder: (_, focused) => Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 7,
                      ),
                      decoration: BoxDecoration(
                        color: focused
                            ? kFloxTvFocusFill
                            : Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: focused ? Colors.transparent : Colors.white12,
                          width: 1.0,
                        ),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(
                            Icons.arrow_back_rounded,
                            color: focused ? kFloxTvInvertedText : Colors.white,
                            size: 16,
                          ),
                          const SizedBox(width: 6),
                          Text(
                            'Details',
                            style: TextStyle(
                              color: focused ? kFloxTvInvertedText : Colors.white,
                              fontSize: FloxTypography.bodyTitleSize,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                  const Spacer(),
                  OmAiOrbPillButton(
                    height: 34,
                    onTap: () => showOmAiOverlay(
                      context: context,
                      currentScreenContext: OmAiScreenContext.vod,
                      routeLabel: 'Choose a Source',
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  ClipRRect(
                    borderRadius: BorderRadius.circular(8),
                    child: widget.backdropUrl.isNotEmpty
                        ? Image.network(
                            widget.backdropUrl,
                            width: 52,
                            height: 74,
                            fit: BoxFit.cover,
                            webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                            errorBuilder: (_, _, _) => _posterFallback(),
                          )
                        : _posterFallback(),
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          widget.title,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w800,
                            height: 1.2,
                          ),
                        ),
                        if (widget.releaseYear.isNotEmpty) ...[
                          const SizedBox(height: 4),
                          Text(
                            widget.releaseYear,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.58),
                              fontSize: FloxTypography.subtitleSize,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
              child: Text(
                'SOURCES',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.45),
                  fontSize: FloxTypography.badgeSize,
                  fontWeight: FontWeight.w800,
                  letterSpacing: 1.2,
                ),
              ),
            ),
            Expanded(
              child: Builder(
                builder: (context) {
                  final activeRows = providerRows
                      .where((p) => p.count > 0 || p.isLoading)
                      .toList();
                  final zeroRows = providerRows
                      .where((p) => !p.isLoading && p.count == 0)
                      .toList();
                  return ListView(
                    padding: const EdgeInsets.symmetric(horizontal: 10),
                    children: [
                      _SidebarSourceRow(
                        label: 'All sources',
                        count: activeStreams.length,
                        isSelected: selectedSourceName == 'All',
                        isLoading: false,
                        leadingIcon: Icons.layers_rounded,
                        onTap: () => setState(() => selectedSourceName = 'All'),
                      ),
                      const SizedBox(height: 4),
                      for (final prov in activeRows) ...[
                        _SidebarSourceRow(
                          label: prov.name,
                          count: prov.count,
                          isSelected: selectedSourceName == prov.name,
                          isLoading: prov.isLoading,
                          hasError: prov.isRealError,
                          errorText: prov.isNotFound ? null : prov.error,
                          onTap: () =>
                              setState(() => selectedSourceName = prov.name),
                        ),
                        const SizedBox(height: 3),
                      ],
                      if (zeroRows.isNotEmpty) ...[
                        const SizedBox(height: 6),
                        FloxTvFocusable(
                          borderRadius: BorderRadius.circular(10),
                          onTap: () => setState(
                            () => _showZeroStreamProviders =
                                !_showZeroStreamProviders,
                          ),
                          builder: (_, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 11,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: focused
                                  ? const Color(0x2400D4FF)
                                  : Colors.white.withValues(alpha: 0.03),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: focused
                                    ? kFloxTvAccent
                                    : Colors.white.withValues(alpha: 0.06),
                                width: focused ? 2.5 : 1.0,
                              ),
                            ),
                            child: Row(
                              children: [
                                Icon(
                                  _showZeroStreamProviders
                                      ? Icons.expand_less_rounded
                                      : Icons.expand_more_rounded,
                                  size: 16,
                                  color: Colors.white54,
                                ),
                                const SizedBox(width: 6),
                                Expanded(
                                  child: Text(
                                    'No streams returned (${zeroRows.length})',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white54,
                                      fontSize: FloxTypography.badgeSize,
                                      fontWeight: FontWeight.w700,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                        if (_showZeroStreamProviders) ...[
                          const SizedBox(height: 4),
                          for (final prov in zeroRows) ...[
                            _SidebarSourceRow(
                              label: prov.name,
                              count: prov.count,
                              isSelected: selectedSourceName == prov.name,
                              isLoading: prov.isLoading,
                              hasError: prov.isRealError,
                              errorText: prov.isNotFound ? null : prov.error,
                              onTap: () => setState(
                                () => selectedSourceName = prov.name,
                              ),
                            ),
                            const SizedBox(height: 3),
                          ],
                        ],
                      ],
                    ],
                  );
                },
              ),
            ),
            Container(
              width: double.infinity,
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 16),
              decoration: BoxDecoration(
                border: Border(
                  top: BorderSide(
                    color: Colors.white.withValues(alpha: 0.08),
                  ),
                ),
              ),
              child: Row(
                children: [
                  if (activeLoading) ...[
                    const SizedBox(
                      width: 14,
                      height: 14,
                      child: CircularProgressIndicator(
                        strokeWidth: 2,
                        color: Color(0xFF38BDF8),
                      ),
                    ),
                    const SizedBox(width: 9),
                    Expanded(
                      child: Text(
                        providerRows.isNotEmpty
                            ? 'Searching... ($completedCount/${providerRows.length})'
                            : 'Searching...',
                        style: const TextStyle(
                          color: Color(0xFF7DD3FC),
                          fontSize: FloxTypography.subtitleSize,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ] else ...[
                    const Icon(
                      Icons.check_circle_rounded,
                      size: 16,
                      color: Color(0xFF34D399),
                    ),
                    const SizedBox(width: 8),
                    const Expanded(
                      child: Text(
                        'Search complete',
                        style: TextStyle(
                          color: Color(0xFF34D399),
                          fontSize: FloxTypography.subtitleSize,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _posterFallback() {
    return Container(
      width: 52,
      height: 74,
      decoration: BoxDecoration(
        color: const Color(0xFF161D2E),
        borderRadius: BorderRadius.circular(8),
      ),
      child: const Icon(
        Icons.movie_creation_outlined,
        color: Colors.white38,
        size: 24,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final List<Listenable> listenables = [
      if (widget.streamsListenable != null) widget.streamsListenable!,
      if (widget.loadingListenable != null) widget.loadingListenable!,
      if (widget.statusListenable != null) widget.statusListenable!,
      if (widget.diagnosticTraceListenable != null)
        widget.diagnosticTraceListenable!,
      if (widget.providerStatusesListenable != null)
        widget.providerStatusesListenable!,
    ];

    Widget buildContent() {
      final activeStreams = widget.streamsListenable?.value ?? widget.streams;
      final activeLoading = widget.loadingListenable?.value ?? widget.isLoading;
      final activeStatus = widget.statusListenable?.value ?? '';
      final diagnosticTrace = widget.diagnosticTraceListenable?.value ?? '';
      final rawStatuses =
          widget.providerStatusesListenable?.value ?? const [];
      final providerRows = _buildSidebarProviders(activeStreams, rawStatuses);

      final effectiveSource = (selectedSourceName == 'All' ||
              providerRows.any((p) => p.name == selectedSourceName))
          ? selectedSourceName
          : 'All';

      final filteredStreams = activeStreams.where((s) {
        if (effectiveSource != 'All' &&
            s.canonicalProviderName.toLowerCase() !=
                effectiveSource.toLowerCase()) {
          return false;
        }
        return _matchesTitleFilter(s) &&
            _matchesQualityFilter(s) &&
            _matchesLanguageFilter(s) &&
            _matchesSubtitleFilter(s);
      }).toList();

      final visibleStreams = _applySort(_deduplicateStreams(filteredStreams));
      _scheduleBestStreamVerification(visibleStreams);
      if (!_requestedInitialCardFocus && visibleStreams.isNotEmpty) {
        _requestedInitialCardFocus = true;
      }

      final screenWidth = MediaQuery.of(context).size.width;
      final isWideLayout = screenWidth >= 720;
      final filterSummaryParts = <String>[
        if (selectedQualityFilter != _DebrifyQualityFilter.all)
          selectedQualityFilter.label,
        if (selectedLanguageFilter != 'All') selectedLanguageFilter,
        if (selectedSubtitleFilter != 'All')
          selectedSubtitleFilter == 'English CC / Subs' ? 'EN CC' : 'CC/Subs',
        if (exactTitleOnly) 'Exact',
      ];
      final filterLabel = filterSummaryParts.isEmpty
          ? 'Filter'
          : 'Filter (${filterSummaryParts.join(' Â· ')})';
      final titleWithYear = widget.releaseYear.isNotEmpty
          ? '${widget.title} (${widget.releaseYear})'
          : widget.title;

      return PopScope(
        canPop: true,
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
              if (FloxTvBackCoordinator.tryDismissActiveTextInput(context)) {
                return KeyEventResult.handled;
              }
              if (_hasActiveFilters) {
                _resetAllFilters();
                return KeyEventResult.handled;
              }
              Navigator.pop(context);
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Scaffold(
            backgroundColor: const Color(0xFF090B10),
            body: SafeArea(
              child: Row(
                children: [
                  if (isWideLayout)
                    _buildLeftSidebar(
                      activeStreams: activeStreams,
                      providerRows: providerRows,
                      activeLoading: activeLoading,
                    ),
                  Expanded(
                    child: FocusTraversalGroup(
                      policy: OrderedTraversalPolicy(),
                      child: Padding(
                        padding: EdgeInsets.fromLTRB(
                          isWideLayout ? 26 : 16,
                          20,
                          isWideLayout ? 28 : 16,
                          20,
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              children: [
                                if (!isWideLayout) ...[
                                  FloxTvFocusable(
                                    focusNode: _detailsBackNode,
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: () => Navigator.pop(context),
                                    builder: (_, focused) => Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: focused
                                            ? kFloxTvFocusFill
                                            : const Color(0xFF131824),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: focused
                                              ? kFloxTvAccent
                                              : Colors.white12,
                                        ),
                                        boxShadow: focused
                                            ? kFloxTvDoubleRingShadows
                                            : null,
                                      ),
                                      child: Icon(
                                        Icons.arrow_back_rounded,
                                        color: focused
                                            ? kFloxTvInvertedText
                                            : Colors.white,
                                        size: 18,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 12),
                                ],
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment:
                                        CrossAxisAlignment.start,
                                    children: [
                                      const Text(
                                        'Choose a source',
                                        style: TextStyle(
                                          color: Colors.white,
                                          fontSize:
                                              FloxTypography.screenTitleSize,
                                          fontWeight: FontWeight.w900,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        sanitizeFloxDisplayText(
                                          widget.episodeLabel != null
                                              ? '$titleWithYear • ${widget.episodeLabel}'
                                              : titleWithYear,
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.62),
                                          fontSize:
                                              FloxTypography.bodyTitleSize,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(width: 12),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 8,
                                  ),
                                  decoration: BoxDecoration(
                                    color: const Color(0xFF131824),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(color: Colors.white12),
                                  ),
                                  child: Text(
                                    '${visibleStreams.length} sources',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: FloxTypography.subtitleSize,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                FloxTvFocusable(
                                  focusNode: _diagnosticsBtnNode,
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: () => setState(
                                    () => showDiagnostics = !showDiagnostics,
                                  ),
                                  builder: (_, focused) => Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: showDiagnostics
                                          ? const Color(0xFF38BDF8)
                                              .withValues(alpha: 0.16)
                                          : (focused
                                              ? kFloxTvFocusFill
                                              : const Color(0xFF131824)),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: focused || showDiagnostics
                                            ? const Color(0xFF38BDF8)
                                            : Colors.white12,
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
                                          Icons.bug_report_outlined,
                                          size: 16,
                                          color: focused && !showDiagnostics
                                              ? kFloxTvInvertedText
                                              : (showDiagnostics
                                                  ? const Color(0xFF38BDF8)
                                                  : Colors.white70),
                                        ),
                                        const SizedBox(width: 5),
                                        Text(
                                          'Diagnostics',
                                          style: TextStyle(
                                            color: focused || showDiagnostics
                                                ? const Color(0xFF38BDF8)
                                                : Colors.white,
                                            fontSize:
                                                FloxTypography.subtitleSize,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                FloxTvFocusable(
                                  focusNode: _sortBtnNode,
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: _openSortPickerDialog,
                                  builder: (_, focused) => Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: focused
                                          ? kFloxTvFocusFill
                                          : const Color(0xFF131824),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: focused
                                            ? kFloxTvAccent
                                            : Colors.white12,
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
                                          Icons.swap_vert_rounded,
                                          size: 16,
                                          color: focused
                                              ? kFloxTvInvertedText
                                              : Colors.white70,
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          'Sort: ${selectedSort.label}',
                                          style: TextStyle(
                                            color: focused
                                                ? kFloxTvInvertedText
                                                : Colors.white,
                                            fontSize:
                                                FloxTypography.subtitleSize,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                FloxTvFocusable(
                                  focusNode: _filterBtnNode,
                                  borderRadius: BorderRadius.circular(10),
                                  onTap: _openFilterPickerDialog,
                                  builder: (_, focused) => Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 12,
                                      vertical: 8,
                                    ),
                                    decoration: BoxDecoration(
                                      color: filterSummaryParts.isNotEmpty
                                          ? const Color(0xFF38BDF8)
                                              .withValues(alpha: 0.16)
                                          : (focused
                                              ? kFloxTvFocusFill
                                              : const Color(0xFF131824)),
                                      borderRadius: BorderRadius.circular(10),
                                      border: Border.all(
                                        color: focused ||
                                                filterSummaryParts.isNotEmpty
                                            ? const Color(0xFF38BDF8)
                                            : Colors.white12,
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
                                          Icons.tune_rounded,
                                          size: 16,
                                          color: focused &&
                                                  filterSummaryParts.isEmpty
                                              ? kFloxTvInvertedText
                                              : (filterSummaryParts.isNotEmpty
                                                  ? const Color(0xFF38BDF8)
                                                  : Colors.white70),
                                        ),
                                        const SizedBox(width: 6),
                                        Text(
                                          filterLabel,
                                          style: TextStyle(
                                            color: focused &&
                                                    filterSummaryParts.isEmpty
                                                ? kFloxTvInvertedText
                                                : (filterSummaryParts.isNotEmpty
                                                    ? const Color(0xFF38BDF8)
                                                    : Colors.white),
                                            fontSize:
                                                FloxTypography.subtitleSize,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),
                                ),
                                if (widget.onRefresh != null) ...[
                                  const SizedBox(width: 10),
                                  FloxTvFocusable(
                                    borderRadius: BorderRadius.circular(10),
                                    onTap: widget.onRefresh!,
                                    builder: (_, focused) => Container(
                                      padding: const EdgeInsets.all(8),
                                      decoration: BoxDecoration(
                                        color: focused
                                            ? kFloxTvFocusFill
                                            : const Color(0xFF131824),
                                        borderRadius: BorderRadius.circular(10),
                                        border: Border.all(
                                          color: focused
                                              ? kFloxTvAccent
                                              : Colors.white12,
                                          width: focused ? 2.0 : 1.0,
                                        ),
                                      ),
                                      child: Icon(
                                        Icons.refresh_rounded,
                                        size: 18,
                                        color: focused
                                            ? kFloxTvAccent
                                            : Colors.white70,
                                      ),
                                    ),
                                  ),
                                ],
                              ],
                            ),
                            if (!isWideLayout && providerRows.isNotEmpty) ...[
                              const SizedBox(height: 10),
                              SizedBox(
                                height: 34,
                                child: ListView(
                                  scrollDirection: Axis.horizontal,
                                  children: [
                                    _FilterChipFocusable(
                                      label:
                                          'All sources (${activeStreams.length})',
                                      selected: effectiveSource == 'All',
                                      onTap: () => setState(
                                        () => selectedSourceName = 'All',
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    for (final prov in providerRows) ...[
                                      _FilterChipFocusable(
                                        label: prov.isLoading
                                            ? '${prov.name} ...'
                                            : '${prov.name} (${prov.count})',
                                        selected: effectiveSource == prov.name,
                                        onTap: () => setState(
                                          () => selectedSourceName = prov.name,
                                        ),
                                      ),
                                      const SizedBox(width: 8),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                            if (showDiagnostics) ...[
                              const SizedBox(height: 10),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF0E1420),
                                  borderRadius: BorderRadius.circular(10),
                                  border: Border.all(
                                    color: diagnosticTrace.contains('IMDb: NONE') ||
                                            diagnosticTrace.contains(
                                                'Addons loaded: 0')
                                        ? const Color(0xFFF43F5E)
                                            .withValues(alpha: 0.45)
                                        : Colors.white12,
                                  ),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      children: [
                                        Icon(
                                          diagnosticTrace
                                                  .contains('IMDb: NONE')
                                              ? Icons.warning_amber_rounded
                                              : Icons.monitor_heart_outlined,
                                          size: 14,
                                          color: diagnosticTrace
                                                  .contains('IMDb: NONE')
                                              ? const Color(0xFFFBBF24)
                                              : const Color(0xFF38BDF8),
                                        ),
                                        const SizedBox(width: 7),
                                        Expanded(
                                          child: Text(
                                            diagnosticTrace.isNotEmpty
                                                ? diagnosticTrace
                                                : (activeStatus.isNotEmpty
                                                    ? activeStatus
                                                    : 'Addons loaded: ${providerRows.length}'),
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Color(0xFFCBD5E1),
                                              fontSize: 12,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 7),
                                    if (providerRows.isEmpty)
                                      const Text(
                                        'Manifest 0 addons enabled/loaded — verify addons in Settings > Addons & Extensions.',
                                        style: TextStyle(
                                          color: Color(0xFFFCA5A5),
                                          fontSize: 11.5,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      )
                                    else
                                      Wrap(
                                        spacing: 6,
                                        runSpacing: 5,
                                        children: [
                                          for (final prov in providerRows)
                                            Container(
                                              padding:
                                                  const EdgeInsets.symmetric(
                                                horizontal: 8,
                                                vertical: 3,
                                              ),
                                              decoration: BoxDecoration(
                                                color: prov.isLoading
                                                    ? const Color(0xFF38BDF8)
                                                        .withValues(alpha: 0.12)
                                                    : (prov.count > 0
                                                        ? const Color(
                                                                0xFF34D399)
                                                            .withValues(
                                                                alpha: 0.14)
                                                        : (prov.isRealError
                                                            ? const Color(
                                                                    0xFFF43F5E)
                                                                .withValues(
                                                                    alpha: 0.14)
                                                            : Colors.white
                                                                .withValues(
                                                                    alpha:
                                                                        0.06))),
                                                borderRadius:
                                                    BorderRadius.circular(6),
                                              ),
                                              child: Text(
                                                prov.isLoading
                                                    ? '${prov.name}: querying...'
                                                    : (prov.isNotFound &&
                                                            prov.count == 0
                                                        ? '${prov.name}: 0 streams (Not found)'
                                                        : (prov.isRealError
                                                            ? '${prov.name}: ${_shortProviderError(prov.error)}'
                                                            : '${prov.name}: ${prov.count} streams')),
                                                style: TextStyle(
                                                  color: prov.isLoading
                                                      ? const Color(0xFF7DD3FC)
                                                      : (prov.count > 0
                                                          ? const Color(
                                                              0xFF34D399)
                                                          : (prov.isRealError
                                                              ? const Color(
                                                                  0xFFFDA4AF)
                                                              : Colors
                                                                  .white60)),
                                                  fontSize: 11.5,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ),
                                        ],
                                      ),
                                  ],
                                ),
                              ),
                            ],
                            const SizedBox(height: 12),
                            Expanded(
                              child: visibleStreams.isEmpty
                                  ? Center(
                                      child: activeLoading
                                          ? const Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                CircularProgressIndicator(
                                                  color: Color(0xFF38BDF8),
                                                ),
                                                SizedBox(height: 14),
                                                Text(
                                                  'Querying Debrid, Stremio addons, Torrent engines, CloudStream & personal servers...',
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    color: Colors.white70,
                                                    fontSize: FloxTypography
                                                        .bodyTitleSize,
                                                    fontWeight: FontWeight.w600,
                                                  ),
                                                ),
                                              ],
                                            )
                                          : Column(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Text(
                                                  activeStreams.isEmpty
                                                      ? 'No streams returned by enabled providers.'
                                                      : 'No streams match the active filter.',
                                                  textAlign: TextAlign.center,
                                                  style: TextStyle(
                                                    color: Colors.white
                                                        .withValues(alpha: 0.72),
                                                    fontSize: FloxTypography
                                                        .sectionHeaderSize,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                                if (activeStreams.isEmpty) ...[
                                                  const SizedBox(height: 12),
                                                  Container(
                                                    constraints:
                                                        const BoxConstraints(
                                                            maxWidth: 500),
                                                    padding: const EdgeInsets
                                                        .symmetric(
                                                      horizontal: 16,
                                                      vertical: 12,
                                                    ),
                                                    decoration: BoxDecoration(
                                                      color: const Color(
                                                          0xFF0E1420),
                                                      borderRadius:
                                                          BorderRadius.circular(
                                                              12),
                                                      border: Border.all(
                                                        color: const Color(
                                                                0xFF38BDF8)
                                                            .withValues(
                                                                alpha: 0.35),
                                                      ),
                                                    ),
                                                    child: const Text(
                                                      'Tip: Install a Stremio addon that carries Indian streams in Settings → Addons & Extensions. Connecting Real-Debrid or TorBox in Settings → Connections can also make uncached titles playable.',
                                                      textAlign:
                                                          TextAlign.center,
                                                      style: TextStyle(
                                                        color:
                                                            Color(0xFFCBD5E1),
                                                        fontSize: 13,
                                                        height: 1.45,
                                                        fontWeight:
                                                            FontWeight.w500,
                                                      ),
                                                    ),
                                                  ),
                                                ],
                                                if (activeStatus.isNotEmpty) ...[
                                                  const SizedBox(height: 8),
                                                  Text(
                                                    activeStatus,
                                                    maxLines: 3,
                                                    overflow:
                                                        TextOverflow.ellipsis,
                                                    textAlign: TextAlign.center,
                                                    style: TextStyle(
                                                      color: Colors.white
                                                          .withValues(
                                                              alpha: 0.45),
                                                      fontSize: FloxTypography
                                                          .subtitleSize,
                                                    ),
                                                  ),
                                                ],
                                                const SizedBox(height: 14),
                                                Wrap(
                                                  spacing: 12,
                                                  children: [
                                                    if (_hasActiveFilters)
                                                      TextButton(
                                                        onPressed:
                                                            _resetAllFilters,
                                                        child: const Text(
                                                          'Reset Filters',
                                                          style: TextStyle(
                                                            color: Color(
                                                                0xFF38BDF8),
                                                            fontWeight:
                                                                FontWeight.w700,
                                                          ),
                                                        ),
                                                      ),
                                                    if (widget.onRefresh !=
                                                        null)
                                                      ElevatedButton.icon(
                                                        style: ElevatedButton
                                                            .styleFrom(
                                                          backgroundColor:
                                                              const Color(
                                                                  0xFF38BDF8),
                                                          foregroundColor:
                                                              const Color(
                                                                  0xFF090B10),
                                                        ),
                                                        onPressed:
                                                            widget.onRefresh,
                                                        icon: const Icon(
                                                          Icons.refresh_rounded,
                                                          size: 18,
                                                        ),
                                                        label: const Text(
                                                          'Retry / Refresh',
                                                          style: TextStyle(
                                                            fontWeight:
                                                                FontWeight.w800,
                                                          ),
                                                        ),
                                                      ),
                                                  ],
                                                ),
                                              ],
                                            ),
                                    )
                                  : Builder(
                                      builder: (context) {
                                        final bestStream =
                                            _verifiedBestStream ??
                                                visibleStreams.first;
                                        final bestPinned =
                                            widget.pinnedStream?.url ==
                                                    bestStream.url &&
                                                widget.pinnedStream?.title ==
                                                    bestStream.title;
                                        final showGroupHeaders =
                                            effectiveSource == 'All' &&
                                                selectedSort ==
                                                    _DebrifySortMode.addonOrder;
                                        return Column(
                                          children: [
                                            RepaintBoundary(
                                              child: _PinnedBestStreamCard(
                                                stream: bestStream,
                                                probeState: _bestProbeState,
                                                autofocus: true,
                                                onPlay: () => widget
                                                    .onSelectStream(bestStream),
                                                onOpenOptions: () =>
                                                    _openTvStreamActionDialog(
                                                  bestStream,
                                                  bestPinned,
                                                ),
                                              ),
                                            ),
                                            const SizedBox(height: 12),
                                            Expanded(
                                              child: ListView.separated(
                                                itemCount:
                                                    visibleStreams.length,
                                                separatorBuilder: (ctx, idx) =>
                                                    const SizedBox(height: 10),
                                                itemBuilder: (context, index) {
                                                  final stream =
                                                      visibleStreams[index];
                                                  final isPinned = widget
                                                              .pinnedStream
                                                              ?.url ==
                                                          stream.url &&
                                                      widget.pinnedStream
                                                              ?.title ==
                                                          stream.title;
                                                  String? groupHeader;
                                                  if (showGroupHeaders) {
                                                    final tier = stream
                                                        .sourcePriorityTier;
                                                    final groupKey = tier == 0
                                                        ? 't0'
                                                        : 't${tier}_${stream.canonicalProviderName.toLowerCase()}';
                                                    String? prevKey;
                                                    if (index > 0) {
                                                      final prev =
                                                          visibleStreams[
                                                              index - 1];
                                                      final pt = prev
                                                          .sourcePriorityTier;
                                                      prevKey = pt == 0
                                                          ? 't0'
                                                          : 't${pt}_${prev.canonicalProviderName.toLowerCase()}';
                                                    }
                                                    if (groupKey != prevKey) {
                                                      groupHeader = switch (
                                                          tier) {
                                                        0 =>
                                                          'TIER 1 • DEBRID API (REAL-DEBRID / TORBOX / CLOUD)',
                                                        1 =>
                                                          'TIER 2 • ${stream.canonicalProviderName.toUpperCase()}',
                                                        _ =>
                                                          'TIER 3 • PUBLIC / IPTV VOD • ${stream.canonicalProviderName.toUpperCase()}',
                                                      };
                                                    }
                                                  }
                                                  final card = RepaintBoundary(
                                                    child: _TvStreamSourceCard(
                                                      stream: stream,
                                                      isPinned: isPinned,
                                                      showProviderName:
                                                          effectiveSource ==
                                                              'All',
                                                      autofocus: false,
                                                      onPlay: () =>
                                                          widget.onSelectStream(
                                                              stream),
                                                      onOpenOptions: () =>
                                                          _openTvStreamActionDialog(
                                                        stream,
                                                        isPinned,
                                                      ),
                                                    ),
                                                  );
                                                  if (groupHeader == null) {
                                                    return card;
                                                  }
                                                  return Column(
                                                    crossAxisAlignment:
                                                        CrossAxisAlignment
                                                            .start,
                                                    children: [
                                                      Padding(
                                                        padding:
                                                            EdgeInsets.fromLTRB(
                                                          4,
                                                          index == 0 ? 0 : 8,
                                                          4,
                                                          6,
                                                        ),
                                                        child: Text(
                                                          groupHeader,
                                                          style: TextStyle(
                                                            color: Colors.white
                                                                .withValues(
                                                                    alpha:
                                                                        0.56),
                                                            fontSize: 11,
                                                            fontWeight:
                                                                FontWeight.w800,
                                                            letterSpacing: 0.9,
                                                          ),
                                                        ),
                                                      ),
                                                      card,
                                                    ],
                                                  );
                                                },
                                              ),
                                            ),
                                          ],
                                        );
                                      },
                                    ),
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
        ),
      );
    }

    if (listenables.isEmpty) {
      return buildContent();
    }

    return AnimatedBuilder(
      animation: Listenable.merge(listenables),
      builder: (context, _) => buildContent(),
    );
  }
}

class _SidebarSourceRow extends StatelessWidget {
  final String label;
  final int count;
  final bool isSelected;
  final bool isLoading;
  final bool hasError;
  final String? errorText;
  final IconData? leadingIcon;
  final VoidCallback onTap;

  const _SidebarSourceRow({
    required this.label,
    required this.count,
    required this.isSelected,
    required this.isLoading,
    this.hasError = false,
    this.errorText,
    this.leadingIcon,
    required this.onTap,
  });

  String? get _shortErr {
    if (!hasError || errorText == null || errorText!.trim().isEmpty) return null;
    final err = errorText!.trim();
    final httpMatch = RegExp(r'HTTP\s*\d+').firstMatch(err);
    if (httpMatch != null) return httpMatch.group(0)!;
    final lower = err.toLowerCase();
    if (lower.contains('timeout')) return 'Timeout';
    if (lower.contains('skipped')) return 'Skipped';
    if (lower.contains('socket') || lower.contains('failed host')) return 'NetErr';
    return 'Err';
  }

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      builder: (_, focused) => AnimatedContainer(
        duration: const Duration(milliseconds: 100),
        padding: const EdgeInsets.symmetric(horizontal: 11, vertical: 9),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF1A253A)
              : (focused ? kFloxTvFocusFill : Colors.transparent),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: focused
                ? kFloxTvAccent
                : (isSelected
                    ? const Color(0xFF38BDF8).withValues(alpha: 0.45)
                    : Colors.transparent),
            width: focused ? 2.0 : 1.0,
          ),
        ),
        child: Row(
          children: [
            if (leadingIcon != null) ...[
              Icon(
                leadingIcon,
                size: 15,
                color: focused && !isSelected
                    ? kFloxTvInvertedText
                    : (isSelected
                        ? const Color(0xFF38BDF8)
                        : Colors.white60),
              ),
              const SizedBox(width: 8),
            ] else ...[
              Container(
                width: 7,
                height: 7,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: isLoading
                      ? const Color(0xFF38BDF8)
                      : (count > 0
                          ? const Color(0xFF34D399)
                          : (hasError
                              ? const Color(0xFFF43F5E)
                              : Colors.white24)),
                ),
              ),
              const SizedBox(width: 9),
            ],
            Expanded(
              child: Text(
                label,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: TextStyle(
                  color: isSelected || focused
                      ? Colors.white
                      : (count > 0 || isLoading
                          ? Colors.white.withValues(alpha: 0.85)
                          : Colors.white38),
                  fontSize: FloxTypography.bodyTitleSize,
                  fontWeight:
                      isSelected || focused ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ),
            const SizedBox(width: 6),
            if (isLoading)
              const SizedBox(
                width: 12,
                height: 12,
                child: CircularProgressIndicator(
                  strokeWidth: 1.8,
                  color: Color(0xFF38BDF8),
                ),
              )
            else
              Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 7,
                  vertical: 2,
                ),
                decoration: BoxDecoration(
                  color: isSelected
                      ? const Color(0xFF38BDF8).withValues(alpha: 0.22)
                      : (_shortErr != null && count == 0
                          ? const Color(0xFFF43F5E).withValues(alpha: 0.16)
                          : Colors.white.withValues(alpha: 0.07)),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  _shortErr != null && count == 0 ? _shortErr! : '$count',
                  style: TextStyle(
                    color: isSelected
                        ? const Color(0xFF7DD3FC)
                        : (_shortErr != null && count == 0
                            ? const Color(0xFFFDA4AF)
                            : (count > 0 ? Colors.white70 : Colors.white38)),
                    fontSize: FloxTypography.badgeSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

class _ModalOptionRow extends StatelessWidget {
  final String label;
  final bool isSelected;
  final bool autofocus;
  final IconData icon;
  final VoidCallback onTap;

  const _ModalOptionRow({
    required this.label,
    required this.isSelected,
    this.autofocus = false,
    required this.icon,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      autofocus: autofocus,
      borderRadius: BorderRadius.circular(10),
      onTap: onTap,
      builder: (_, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
        decoration: BoxDecoration(
          color: isSelected
              ? const Color(0xFF1A253A)
              : (focused ? kFloxTvFocusFill : Colors.white.withValues(alpha: 0.04)),
          borderRadius: BorderRadius.circular(10),
          border: Border.all(
            color: focused
                ? kFloxTvAccent
                : (isSelected ? const Color(0xFF38BDF8) : Colors.white12),
            width: focused ? 2.0 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Icon(
              icon,
              size: 18,
              color: focused && !isSelected
                  ? kFloxTvInvertedText
                  : (isSelected ? const Color(0xFF38BDF8) : Colors.white60),
            ),
            const SizedBox(width: 10),
            Expanded(
              child: Text(
                label,
                style: TextStyle(
                  color: focused && !isSelected
                      ? kFloxTvInvertedText
                      : Colors.white,
                  fontSize: FloxTypography.bodyTitleSize,
                  fontWeight:
                      isSelected ? FontWeight.w800 : FontWeight.w600,
                ),
              ),
            ),
            if (isSelected)
              const Icon(
                Icons.check_rounded,
                size: 18,
                color: Color(0xFF38BDF8),
              ),
          ],
        ),
      ),
    );
  }
}

class _FilterChipFocusable extends StatelessWidget {
  final String label;
  final bool selected;
  final bool autofocus;
  final VoidCallback onTap;

  const _FilterChipFocusable({
    required this.label,
    required this.selected,
    this.autofocus = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      autofocus: autofocus,
      borderRadius: BorderRadius.circular(18),
      onTap: onTap,
      builder: (_, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
        decoration: BoxDecoration(
          color: selected
              ? const Color(0xFF38BDF8)
              : (focused ? kFloxTvFocusFill : const Color(0xFF101520)),
          borderRadius: BorderRadius.circular(18),
          border: Border.all(
            color: focused || selected
                ? const Color(0xFF38BDF8)
                : Colors.white12,
            width: focused ? 2.0 : 1.0,
          ),
          boxShadow: focused ? kFloxTvDoubleRingShadows : null,
        ),
        child: Text(
          label,
          style: TextStyle(
            color: selected
                ? Colors.black
                : (focused ? kFloxTvInvertedText : Colors.white70),
            fontSize: FloxTypography.subtitleSize,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }
}

class _PinnedBestStreamCard extends StatefulWidget {
  final ResolvedStreamOption stream;
  final _BestStreamProbeState probeState;
  final bool autofocus;
  final VoidCallback onPlay;
  final VoidCallback onOpenOptions;

  const _PinnedBestStreamCard({
    required this.stream,
    required this.probeState,
    this.autofocus = true,
    required this.onPlay,
    required this.onOpenOptions,
  });

  @override
  State<_PinnedBestStreamCard> createState() => _PinnedBestStreamCardState();
}

class _PinnedBestStreamCardState extends State<_PinnedBestStreamCard> {
  bool isFocused = false;

  @override
  Widget build(BuildContext context) {
    final isChecking = widget.probeState == _BestStreamProbeState.checking;
    final isVerified = widget.probeState == _BestStreamProbeState.verified;
    final statusColor = isVerified
        ? const Color(0xFF34D399)
        : (isChecking ? const Color(0xFF00D4FF) : const Color(0xFF7DD3FC));

    final resBadge = widget.stream.resolutionBadge;
    final audioBadge = widget.stream.audioBadge;
    final subBadge = widget.stream.subtitleBadge;
    final providerLabel = widget.stream.providerBadgeLabel;
    final sizeLabel = widget.stream.effectiveFileSizeLabel;

    final Color resBg = resBadge.rank >= 4
        ? const Color(0xFFA855F7).withValues(alpha: 0.22)
        : resBadge.rank == 3
            ? const Color(0xFF06B6D4).withValues(alpha: 0.20)
            : resBadge.rank == 2
                ? const Color(0xFF3B82F6).withValues(alpha: 0.20)
                : Colors.white.withValues(alpha: 0.08);
    final Color resFg = resBadge.rank >= 4
        ? const Color(0xFFD8B4FE)
        : resBadge.rank == 3
            ? const Color(0xFF67E8F9)
            : resBadge.rank == 2
                ? const Color(0xFF93C5FD)
                : resBadge.confirmed
                    ? Colors.white
                    : Colors.white60;
    final Color resBorder = resBadge.confirmed
        ? resFg.withValues(alpha: 0.45)
        : Colors.white.withValues(alpha: 0.14);

    final Color audioBg = audioBadge.confirmed
        ? const Color(0xFF34D399).withValues(alpha: 0.20)
        : audioBadge.isUnknown
            ? Colors.white.withValues(alpha: 0.07)
            : const Color(0xFFF59E0B).withValues(alpha: 0.20);
    final Color audioFg = audioBadge.confirmed
        ? const Color(0xFF34D399)
        : audioBadge.isUnknown
            ? Colors.white60
            : const Color(0xFFFBBF24);
    final Color audioBorder = audioBadge.confirmed
        ? const Color(0xFF34D399).withValues(alpha: 0.55)
        : audioBadge.isUnknown
            ? Colors.white.withValues(alpha: 0.14)
            : const Color(0xFFF59E0B).withValues(alpha: 0.45);

    final Color subBg = subBadge.confirmed
        ? const Color(0xFF00D4FF).withValues(alpha: 0.18)
        : subBadge.isUnknown
            ? Colors.white.withValues(alpha: 0.07)
            : const Color(0xFFFB7185).withValues(alpha: 0.18);
    final Color subFg = subBadge.confirmed
        ? const Color(0xFF00D4FF)
        : subBadge.isUnknown
            ? Colors.white60
            : const Color(0xFFFDA4AF);
    final Color subBorder = subBadge.confirmed
        ? const Color(0xFF00D4FF).withValues(alpha: 0.55)
        : subBadge.isUnknown
            ? Colors.white.withValues(alpha: 0.14)
            : const Color(0xFFFB7185).withValues(alpha: 0.45);

    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) {
        setState(() => isFocused = f);
        if (f) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted ||
                !isFocused ||
                Focus.maybeOf(context)?.hasFocus != true) {
              return;
            }
            Scrollable.ensureVisible(
              context,
              alignment: 0.25,
              duration: const Duration(milliseconds: 100),
              curve: Curves.easeOut,
            );
          });
        }
      },
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (isTvSelectKey(key)) {
          widget.onPlay();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.contextMenu ||
            key == LogicalKeyboardKey.info ||
            key == LogicalKeyboardKey.keyM) {
          widget.onOpenOptions();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onPlay,
        onLongPress: widget.onOpenOptions,
        onSecondaryTap: widget.onOpenOptions,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            gradient: LinearGradient(
              colors: isFocused
                  ? const [Color(0xFF162844), Color(0xFF102438)]
                  : const [Color(0xFF0F1B2E), Color(0xFF0B1524)],
              begin: Alignment.topLeft,
              end: Alignment.bottomRight,
            ),
            borderRadius: BorderRadius.circular(14),
            border: Border.all(
              color: isFocused
                  ? const Color(0xFF00D4FF)
                  : statusColor.withValues(alpha: isVerified ? 0.72 : 0.45),
              width: isFocused ? 2.2 : 1.5,
            ),
            boxShadow: isFocused
                ? [
                    BoxShadow(
                      color: const Color(0xFF00D4FF).withValues(alpha: 0.32),
                      blurRadius: 16,
                      offset: const Offset(0, 4),
                    ),
                  ]
                : null,
          ),
          child: Row(
            children: [
              Container(
                width: 44,
                height: 44,
                decoration: BoxDecoration(
                  color: isFocused
                      ? statusColor
                      : statusColor.withValues(alpha: 0.16),
                  borderRadius: BorderRadius.circular(11),
                ),
                child: Icon(
                  isVerified
                      ? Icons.verified_rounded
                      : Icons.play_arrow_rounded,
                  color: isFocused ? const Color(0xFF090B10) : statusColor,
                  size: 26,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Text(
                          isVerified
                              ? 'Best Stream Available • Verified'
                              : (isChecking
                                  ? 'Best Stream Available • Checking…'
                                  : 'Best Stream Available'),
                          style: TextStyle(
                            color: statusColor,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w900,
                            letterSpacing: 0.3,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: statusColor.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                            border: Border.all(
                              color: statusColor.withValues(alpha: 0.45),
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (isChecking) ...[
                                SizedBox(
                                  width: 10,
                                  height: 10,
                                  child: CircularProgressIndicator(
                                    strokeWidth: 1.6,
                                    color: statusColor,
                                  ),
                                ),
                                const SizedBox(width: 5),
                              ] else if (isVerified) ...[
                                Icon(
                                  Icons.check_circle_rounded,
                                  size: 12,
                                  color: statusColor,
                                ),
                                const SizedBox(width: 4),
                              ],
                              Text(
                                isVerified
                                    ? 'Verified'
                                    : (isChecking ? 'Checking…' : 'Best Match'),
                                style: TextStyle(
                                  color: statusColor,
                                  fontSize: 11,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 5),
                    Text(
                      sanitizeFloxDisplayText(widget.stream.releaseDisplayName),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Wrap(
                      spacing: 6,
                      runSpacing: 4,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        _buildCriteriaPill(
                          label: resBadge.label,
                          bg: resBg,
                          fg: resFg,
                          border: resBorder,
                        ),
                        _buildCriteriaPill(
                          label: audioBadge.label,
                          bg: audioBg,
                          fg: audioFg,
                          border: audioBorder,
                          icon: audioBadge.confirmed
                              ? Icons.volume_up_rounded
                              : (audioBadge.isUnknown
                                  ? Icons.help_outline_rounded
                                  : Icons.translate_rounded),
                        ),
                        _buildCriteriaPill(
                          label: subBadge.label,
                          bg: subBg,
                          fg: subFg,
                          border: subBorder,
                          icon: subBadge.confirmed
                              ? Icons.subtitles_rounded
                              : (subBadge.isUnknown
                                  ? Icons.help_outline_rounded
                                  : Icons.subtitles_off_outlined),
                        ),
                        if (providerLabel != null)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(6),
                            ),
                            child: Text(
                              providerLabel,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 11,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        if (sizeLabel.isNotEmpty)
                          Text(
                            sizeLabel,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.68),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              Icon(
                Icons.play_circle_filled_rounded,
                size: 28,
                color: isFocused ? const Color(0xFF00D4FF) : statusColor,
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildCriteriaPill({
    required String label,
    required Color bg,
    required Color fg,
    required Color border,
    IconData? icon,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2.5),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: border, width: 1.0),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (icon != null) ...[
            Icon(icon, size: 11.5, color: fg),
            const SizedBox(width: 3.5),
          ],
          Text(
            label,
            style: TextStyle(
              color: fg,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }
}

class _TvStreamSourceCard extends StatefulWidget {
  final ResolvedStreamOption stream;
  final bool isPinned;
  final bool showProviderName;
  final bool autofocus;
  final VoidCallback onPlay;
  final VoidCallback onOpenOptions;

  const _TvStreamSourceCard({
    required this.stream,
    required this.isPinned,
    this.showProviderName = true,
    this.autofocus = false,
    required this.onPlay,
    required this.onOpenOptions,
  });

  @override
  State<_TvStreamSourceCard> createState() => _TvStreamSourceCardState();
}

class _TvStreamSourceCardState extends State<_TvStreamSourceCard> {
  bool isFocused = false;

  static ({Color bg, Color fg}) _tagColors(String rawTag) {
    final t = rawTag.toUpperCase();
    if (t.contains('RD+') ||
        t.contains('TB+') ||
        t.contains('AD+') ||
        t.contains('PM+') ||
        t.contains('CACHED') ||
        t.contains('INSTANT')) {
      return (
        bg: const Color(0xFF34D399).withValues(alpha: 0.16),
        fg: const Color(0xFF34D399),
      );
    }
    if (t.contains('REMUX')) {
      return (
        bg: const Color(0xFFF59E0B).withValues(alpha: 0.18),
        fg: const Color(0xFFFBBF24),
      );
    }
    if (t.contains('4K') || t.contains('2160')) {
      return (
        bg: const Color(0xFFA855F7).withValues(alpha: 0.18),
        fg: const Color(0xFFD8B4FE),
      );
    }
    if (t.contains('1080')) {
      return (
        bg: const Color(0xFF06B6D4).withValues(alpha: 0.18),
        fg: const Color(0xFF67E8F9),
      );
    }
    if (t.contains('DOLBY VISION') || t == 'DV' || t.contains('HDR')) {
      return (
        bg: const Color(0xFFE879F9).withValues(alpha: 0.16),
        fg: const Color(0xFFF0ABFC),
      );
    }
    if (t.contains('BLURAY') || t.contains('WEB-DL') || t.contains('WEBRIP')) {
      return (
        bg: const Color(0xFF3B82F6).withValues(alpha: 0.16),
        fg: const Color(0xFF93C5FD),
      );
    }
    if (t.contains('IMAX')) {
      return (
        bg: const Color(0xFF818CF8).withValues(alpha: 0.18),
        fg: const Color(0xFFA5B4FC),
      );
    }
    if (t.contains('ATMOS') || t.contains('DTS') || t.contains('DD+')) {
      return (
        bg: const Color(0xFFFB7185).withValues(alpha: 0.16),
        fg: const Color(0xFFFDA4AF),
      );
    }
    if (t.contains('HEVC') || t.contains('AV1')) {
      return (
        bg: const Color(0xFF2DD4BF).withValues(alpha: 0.14),
        fg: const Color(0xFF5EEAD4),
      );
    }
    if (t.contains('NATIVE ONLY')) {
      return (
        bg: const Color(0xFFF97316).withValues(alpha: 0.16),
        fg: const Color(0xFFFDBA74),
      );
    }
    return (
      bg: Colors.white.withValues(alpha: 0.08),
      fg: Colors.white70,
    );
  }

  String _buildMetadataLine() {
    final parts = <String>[];
    final size = widget.stream.effectiveFileSizeLabel;
    if (size.isNotEmpty) parts.add(size);
    if (widget.stream.seeders != null) {
      parts.add('â†‘ ${widget.stream.seeders}');
    }
    if (widget.stream.leechers != null) {
      parts.add('â†“ ${widget.stream.leechers}');
    }
    if (widget.stream.trackerName.isNotEmpty) {
      parts.add(widget.stream.trackerName);
    } else if (widget.stream.addonName.isNotEmpty &&
        widget.stream.addonName != widget.stream.providerName) {
      parts.add(widget.stream.addonName);
    }
    if (widget.stream.ageLabel.isNotEmpty) {
      parts.add(widget.stream.ageLabel);
    }
    if (parts.isEmpty) {
      parts.add(widget.stream.isCachedDebrid ? 'Instant Debrid' : widget.stream.providerName);
    }
    return parts.join(' Â· ');
  }

  @override
  Widget build(BuildContext context) {
    final visibleTags = widget.stream.qualityBadges
        .where(
          (b) =>
              b != '[STREMIO]' &&
              b != '[EXTERNAL]' &&
              b != '[TORRENT]' &&
              b != '[CLOUDSTREAM]',
        )
        .toList();
    final resBadge = widget.stream.resolutionBadge;
    final audioBadge = widget.stream.audioBadge;
    final subBadge = widget.stream.subtitleBadge;
    final hasResTagInVisible = visibleTags.any((t) {
      final u = t.toUpperCase();
      return u == '4K' ||
          u.contains('2160') ||
          u.contains('1080') ||
          u.contains('720') ||
          u == '480P' ||
          u == 'SD';
    });

    return Focus(
      autofocus: widget.autofocus,
      onFocusChange: (f) {
        setState(() => isFocused = f);
        if (f) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted ||
                !isFocused ||
                Focus.maybeOf(context)?.hasFocus != true) {
              return;
            }
            Scrollable.ensureVisible(
              context,
              alignment: 0.45,
              duration: const Duration(milliseconds: 100),
              curve: Curves.easeOut,
            );
          });
        }
      },
      onKeyEvent: (node, event) {
        if (event is! KeyDownEvent) return KeyEventResult.ignored;
        final key = event.logicalKey;
        if (isTvSelectKey(key)) {
          widget.onPlay();
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.contextMenu ||
            key == LogicalKeyboardKey.info ||
            key == LogicalKeyboardKey.keyM) {
          widget.onOpenOptions();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onPlay,
        onLongPress: widget.onOpenOptions,
        onSecondaryTap: widget.onOpenOptions,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          curve: Curves.easeOut,
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 14),
          decoration: BoxDecoration(
            color: isFocused
                ? const Color(0xFF1A2234)
                : const Color(0xFF111622),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: isFocused
                  ? const Color(0xFF00D4FF)
                  : widget.isPinned
                      ? const Color(0xFF34D399)
                      : Colors.white12,
              width: isFocused ? 2.0 : (widget.isPinned ? 1.5 : 1.0),
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              Container(
                width: 40,
                height: 40,
                decoration: BoxDecoration(
                  color: isFocused
                      ? const Color(0xFF38BDF8)
                      : (widget.stream.isCachedDebrid
                          ? const Color(0xFF34D399).withValues(alpha: 0.16)
                          : const Color(0xFFF43F5E).withValues(alpha: 0.14)),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(
                  widget.stream.isCachedDebrid
                      ? Icons.bolt_rounded
                      : Icons.play_arrow_rounded,
                  color: isFocused
                      ? const Color(0xFF090B10)
                      : (widget.stream.isCachedDebrid
                          ? const Color(0xFF34D399)
                          : const Color(0xFFF43F5E)),
                  size: 24,
                ),
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      sanitizeFloxDisplayText(widget.stream.releaseDisplayName),
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 14.5,
                        fontWeight: FontWeight.w700,
                        height: 1.25,
                      ),
                    ),
                    const SizedBox(height: 5),
                    Text(
                      sanitizeFloxDisplayText(_buildMetadataLine()),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.62),
                        fontSize: FloxTypography.subtitleSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 8),
                    Wrap(
                      spacing: 6,
                      runSpacing: 5,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      children: [
                        if (widget.showProviderName)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF38BDF8)
                                  .withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              widget.stream.providerName,
                              style: const TextStyle(
                                color: Color(0xFF7DD3FC),
                                fontSize: FloxTypography.badgeSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        if (!hasResTagInVisible)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              resBadge.label,
                              style: TextStyle(
                                color: resBadge.confirmed
                                    ? Colors.white
                                    : Colors.white54,
                                fontSize: FloxTypography.badgeSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: audioBadge.confirmed
                                ? const Color(0xFF34D399)
                                    .withValues(alpha: 0.18)
                                : audioBadge.isUnknown
                                    ? Colors.white.withValues(alpha: 0.07)
                                    : const Color(0xFFF59E0B)
                                        .withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            audioBadge.label,
                            style: TextStyle(
                              color: audioBadge.confirmed
                                  ? const Color(0xFF34D399)
                                  : audioBadge.isUnknown
                                      ? Colors.white54
                                      : const Color(0xFFFBBF24),
                              fontSize: FloxTypography.badgeSize,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 7,
                            vertical: 2,
                          ),
                          decoration: BoxDecoration(
                            color: subBadge.confirmed
                                ? const Color(0xFF00D4FF)
                                    .withValues(alpha: 0.16)
                                : subBadge.isUnknown
                                    ? Colors.white.withValues(alpha: 0.07)
                                    : const Color(0xFFFB7185)
                                        .withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(5),
                          ),
                          child: Text(
                            subBadge.label,
                            style: TextStyle(
                              color: subBadge.confirmed
                                  ? const Color(0xFF00D4FF)
                                  : subBadge.isUnknown
                                      ? Colors.white54
                                      : const Color(0xFFFDA4AF),
                              fontSize: FloxTypography.badgeSize,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        for (final b in visibleTags)
                          Builder(
                            builder: (_) {
                              final c = _tagColors(b);
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 7,
                                  vertical: 2,
                                ),
                                decoration: BoxDecoration(
                                  color: c.bg,
                                  borderRadius: BorderRadius.circular(5),
                                ),
                                child: Text(
                                  b,
                                  style: TextStyle(
                                    color: c.fg,
                                    fontSize: FloxTypography.badgeSize,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                              );
                            },
                          ),
                        for (final lang in widget.stream.detectedLanguages
                            .where((l) => l != 'English'))
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: Text(
                              lang.toUpperCase(),
                              style: const TextStyle(
                                color: Colors.white70,
                                fontSize: FloxTypography.badgeSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        if (widget.isPinned)
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 2,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF34D399)
                                  .withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(5),
                            ),
                            child: const Text(
                              'PINNED',
                              style: TextStyle(
                                color: Color(0xFF34D399),
                                fontSize: FloxTypography.badgeSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              IconButton(
                tooltip: 'Options (Pin / External Player)',
                onPressed: widget.onOpenOptions,
                icon: Icon(
                  Icons.more_vert_rounded,
                  color: isFocused ? Colors.white : Colors.white54,
                  size: 20,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }
}

class _PlayerOptionTile extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String title;
  final String subtitle;
  final bool autofocus;
  final VoidCallback onTap;

  const _PlayerOptionTile({
    required this.icon,
    required this.iconColor,
    required this.title,
    required this.subtitle,
    this.autofocus = false,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return ListTile(
      autofocus: autofocus,
      contentPadding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
      leading: Container(
        width: 40,
        height: 40,
        decoration: BoxDecoration(
          color: iconColor.withValues(alpha: 0.16),
          borderRadius: BorderRadius.circular(10),
        ),
        child: Icon(icon, color: iconColor, size: 22),
      ),
      title: Text(
        title,
        style: const TextStyle(
          color: Colors.white,
          fontSize: FloxTypography.sectionHeaderSize,
          fontWeight: FontWeight.w700,
        ),
      ),
      subtitle: Text(
        subtitle,
        style: TextStyle(
          color: Colors.white.withValues(alpha: 0.55),
          fontSize: FloxTypography.bodyTitleSize,
        ),
      ),
      onTap: onTap,
    );
  }
}
