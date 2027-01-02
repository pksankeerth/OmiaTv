import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'flox_media_engine.dart';
import 'iptv_service.dart';
import 'player_screen.dart';
import 'services/hybrid_source_engine.dart';
import 'services/parental_control_service.dart';
import 'services/stalker_portal_client.dart';
import 'services/watchlist_repository.dart';
import 'tv_focus.dart';
import 'vod_screen.dart' show FloxVodPosterCard, VodMetaBadge;
import 'widgets/flox_poster_artwork.dart';
import 'services/om_ai_profile_memory.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';

/// Two-column Series / Movie Details Screen with Poster Art on the left and
/// Title, Season/Episode Counts, Genre Tags, Synopsis, `Season X` pill selector,
/// glowing cyan episode rows (`1  Title - S01E01 - Episode 1`), and
/// `▶ Mark as watched` toggle at the bottom.
class FloxVodDetailsScreen extends StatefulWidget {
  final FloxVodItem item;

  const FloxVodDetailsScreen({super.key, required this.item});

  @override
  State<FloxVodDetailsScreen> createState() => _FloxVodDetailsScreenState();
}

class _FloxVodDetailsScreenState extends State<FloxVodDetailsScreen> {
  static const Color _accentCyan = Color(0xFF00E5FF);

  FloxVodSeriesDetails? _seriesDetails;
  FloxVodMovieDetails? _movieDetails;
  int _selectedSeasonIdx = 0;
  bool _loadingDetails = false;
  FloxWatchHistoryItem? _itemHistory;
  Map<String, FloxWatchHistoryItem> _episodeHistory = const {};
  bool _isFavorite = false;
  bool _inWatchlist = false;
  final FocusNode _primaryPlayFocusNode =
      FocusNode(debugLabel: 'vod_play_direct');
  final FocusNode _moreLikeThisFirstNode =
      FocusNode(debugLabel: 'vod_more_like_this_0');
  final FocusNode _actionFallbackFocusNode =
      FocusNode(debugLabel: 'vod_all_sources_btn');
  List<FloxVodItem> _moreLikeThis = const [];
  Set<String> _moreLikeThisFavIds = const {};
  String _directQualityLabel = '';
  FloxHybridProbeResult? _hybridProbe;

  String get _watchlistId {
    final tmdb = widget.item.tmdbId.trim();
    if (tmdb.isNotEmpty) return tmdb;
    return widget.item.id.trim();
  }

  String get _watchlistMediaType =>
      FloxWatchlistItem.normalizeMediaType(widget.item.kind);

  @override
  void initState() {
    super.initState();
    _directQualityLabel = FloxHybridSourceEngine.detectDirectQualityLabel(
      title: widget.item.name,
      url: widget.item.streamUrl,
      container: widget.item.containerExt,
    );
    _inWatchlist = _watchlistId.isNotEmpty &&
        FloxWatchlistRepository.instance
            .contains(_watchlistId, _watchlistMediaType);
    FloxWatchlistRepository.instance.addListener(_syncWatchlistState);
    if (!FloxWatchlistRepository.instance.isLoaded) {
      unawaited(FloxWatchlistRepository.instance.load());
    }
    _loadDetails();
    unawaited(_startHybridProbe());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _primaryPlayFocusNode.canRequestFocus && _primaryPlayFocusNode.context != null) {
        _primaryPlayFocusNode.requestFocus();
      }
    });
  }

  @override
  void dispose() {
    _primaryPlayFocusNode.dispose();
    _moreLikeThisFirstNode.dispose();
    _actionFallbackFocusNode.dispose();
    FloxWatchlistRepository.instance.removeListener(_syncWatchlistState);
    super.dispose();
  }

  Future<void> _startHybridProbe() async {
    if (FloxHybridSourceEngine.isDirectOnly) return;
    try {
      final probe = await FloxHybridSourceEngine.probeHigherQualityStreams(
        sourceType: 'iptv',
        mediaType: widget.item.isSeries ? 'series' : 'movie',
        title: widget.item.name,
        directQualityLabel: _directQualityLabel,
        providerTmdbId: widget.item.tmdbId,
        releaseYear: widget.item.releaseDate,
        season: widget.item.isSeries ? 1 : null,
        episode: widget.item.isSeries ? 1 : null,
      );
      if (!mounted || probe == null) return;
      setState(() => _hybridProbe = probe);
    } catch (_) {}
  }

  void _syncWatchlistState() {
    if (!mounted) return;
    final id = _watchlistId;
    final next = id.isNotEmpty &&
        FloxWatchlistRepository.instance.contains(id, _watchlistMediaType);
    if (next != _inWatchlist) {
      setState(() => _inWatchlist = next);
    }
  }

  Future<void> _loadDetails() async {
    final db = FloxIptvDatabase.instance;
    final favs = await db.getFavoriteIds(widget.item.kind);
    final hist = await db.getWatchHistory(widget.item.id);
    if (!mounted) return;
    setState(() {
      _isFavorite = favs.contains(widget.item.id);
      _inWatchlist = _watchlistId.isNotEmpty &&
          FloxWatchlistRepository.instance
              .contains(_watchlistId, _watchlistMediaType);
      _itemHistory = hist;
    });

    if (widget.item.isSeries) {
      setState(() => _loadingDetails = true);
      final details = await db.fetchSeriesDetails(widget.item);
      final epHist = await db.getWatchHistoryForParent(widget.item.id);
      if (!mounted) return;
      setState(() {
        _seriesDetails = details;
        _episodeHistory = epHist;
        _loadingDetails = false;
      });
    } else {
      setState(() => _loadingDetails = true);
      final details = await db.fetchMovieDetails(widget.item);
      if (!mounted) return;
      setState(() {
        _movieDetails = details;
        _loadingDetails = false;
      });
    }
    unawaited(_loadMoreLikeThis());
  }

  static Set<String> _tokenizeGenres(String raw) {
    return raw
        .toLowerCase()
        .split(RegExp(r'[,/|•]+'))
        .map((e) => e.trim())
        .where((e) => e.length >= 3)
        .toSet();
  }

  static String _normalizedTitleKey(String raw) {
    return raw
        .toLowerCase()
        .replaceAll(RegExp(r'\(\s*(?:19|20)\d{2}\s*\)'), '')
        .replaceAll(RegExp(r'[^a-z0-9]+'), ' ')
        .trim();
  }

  Future<void> _loadMoreLikeThis() async {
    try {
      final item = widget.item;
      final db = FloxIptvDatabase.instance;
      final sourceName = item.sourceName.trim();
      final currentTitleKey = _normalizedTitleKey(item.name);
      final currentLang = _extractLanguageLabel(item.group, item.name).toLowerCase();
      final currentGroupLower = item.group.trim().toLowerCase();
      final currentGenreRaw =
          (item.isSeries ? _seriesDetails?.genre : _movieDetails?.genre) ??
              item.genre;
      final currentGenres = _tokenizeGenres(currentGenreRaw);
      final primaryKind = item.isSeries ? 'series' : 'movie';
      final secondaryKind = item.isSeries ? 'movie' : 'series';

      final futures = await Future.wait<({List<FloxVodItem> items, int total})>([
        if (item.group.trim().isNotEmpty && item.group.trim() != 'All')
          db.queryVodItems(
            kind: primaryKind,
            group: item.group,
            sourceName: sourceName,
            limit: 40,
          ),
        db.queryVodItems(
          kind: primaryKind,
          group: 'All',
          sourceName: sourceName,
          sortBy: 'rating_desc',
          limit: 120,
        ),
        db.queryVodItems(
          kind: secondaryKind,
          group: 'All',
          sourceName: sourceName,
          sortBy: 'rating_desc',
          limit: 60,
        ),
      ]);

      final movieFavs = await db.getFavoriteIds('movie');
      final seriesFavs = await db.getFavoriteIds('series');
      final seen = <String>{};
      final scored = <({FloxVodItem item, double score})>[];

      for (final res in futures) {
        for (final cand in res.items) {
          if (cand.isHidden) continue;
          if (cand.id == item.id && cand.kind == item.kind) continue;
          final key = '${cand.kind}::${cand.id}';
          if (!seen.add(key)) continue;

          final candTitleKey = _normalizedTitleKey(cand.name);
          if (currentTitleKey.isNotEmpty && candTitleKey == currentTitleKey) {
            continue;
          }

          if (ParentalControlService.instance.isAdultIptvText(cand.group) ||
              ParentalControlService.instance.isAdultIptvText(cand.name) ||
              ParentalControlService.instance.isAdultIptvText(cand.genre)) {
            continue;
          }

          double score = 0.0;
          final candGroupLower = cand.group.trim().toLowerCase();
          if (currentGroupLower.isNotEmpty && candGroupLower == currentGroupLower) {
            score += 5.0;
          }
          if (currentLang.isNotEmpty) {
            final candLang = _extractLanguageLabel(cand.group, cand.name).toLowerCase();
            if (candLang == currentLang) {
              score += 4.0;
            }
          }
          if (currentGenres.isNotEmpty && cand.genre.trim().isNotEmpty) {
            final overlap = _tokenizeGenres(cand.genre)
                .intersection(currentGenres)
                .length;
            if (overlap > 0) score += overlap * 2.5;
          }
          if (score <= 0) continue;
          if (cand.kind == item.kind) score += 1.0;
          final ratingVal = double.tryParse(cand.rating.trim()) ?? 0.0;
          score += ratingVal * 0.1;

          scored.add((item: cand, score: score));
        }
      }

      scored.sort((a, b) {
        final sCmp = b.score.compareTo(a.score);
        if (sCmp != 0) return sCmp;
        final ra = double.tryParse(a.item.rating.trim()) ?? 0.0;
        final rb = double.tryParse(b.item.rating.trim()) ?? 0.0;
        final rCmp = rb.compareTo(ra);
        if (rCmp != 0) return rCmp;
        return b.item.addedTs.compareTo(a.item.addedTs);
      });

      final top = scored.take(15).map((e) => e.item).toList(growable: false);
      if (!mounted) return;
      setState(() {
        _moreLikeThis = top;
        _moreLikeThisFavIds = {...movieFavs, ...seriesFavs};
      });
    } catch (_) {
      // Never block or surface provider errors for client-side suggestions.
    }
  }

  void _focusActionRow() {
    if (_primaryPlayFocusNode.context != null &&
        _primaryPlayFocusNode.canRequestFocus) {
      _primaryPlayFocusNode.requestFocus();
    } else if (_actionFallbackFocusNode.context != null &&
        _actionFallbackFocusNode.canRequestFocus) {
      _actionFallbackFocusNode.requestFocus();
    }
  }

  void _focusMoreLikeThisRow() {
    if (_moreLikeThis.isEmpty) return;
    if (_moreLikeThisFirstNode.context != null &&
        _moreLikeThisFirstNode.canRequestFocus) {
      _moreLikeThisFirstNode.requestFocus();
    }
  }

  Widget _buildMoreLikeThisSection() {
    if (_moreLikeThis.isEmpty) return const SizedBox.shrink();
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SizedBox(height: 18),
        Row(
          children: [
            Container(
              width: 3,
              height: 16,
              margin: const EdgeInsets.only(right: 8),
              decoration: BoxDecoration(
                color: kFloxTvAccent,
                borderRadius: BorderRadius.circular(2),
              ),
            ),
            const Text(
              'More Like This',
              style: TextStyle(
                color: Colors.white,
                fontSize: 16,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.3,
              ),
            ),
            const SizedBox(width: 10),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 2),
              decoration: BoxDecoration(
                color: const Color(0x2200D4FF),
                borderRadius: BorderRadius.circular(999),
                border: Border.all(color: const Color(0x5500D4FF)),
              ),
              child: Text(
                '${_moreLikeThis.length}',
                style: const TextStyle(
                  color: kFloxTvAccent,
                  fontSize: 11,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 158,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 2),
            itemCount: _moreLikeThis.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, idx) {
              final cand = _moreLikeThis[idx];
              return FocusTraversalOrder(
                order: NumericFocusOrder(20.0 + idx),
                child: _MoreLikeThisVodCard(
                  focusNode: idx == 0 ? _moreLikeThisFirstNode : null,
                  item: cand,
                  isFavorite: _moreLikeThisFavIds.contains(cand.id),
                  onMoveUp: _focusActionRow,
                  onTap: () {
                    Navigator.of(context)
                        .push(
                          MaterialPageRoute(
                            builder: (_) => FloxVodDetailsScreen(item: cand),
                          ),
                        )
                        .then((_) {
                          if (mounted) unawaited(_loadDetails());
                        });
                  },
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Future<void> _playMovie({bool restart = false}) async {
    final resumePos = (!restart &&
            _itemHistory != null &&
            !_itemHistory!.watched &&
            _itemHistory!.positionMs > 10000)
        ? Duration(milliseconds: _itemHistory!.positionMs)
        : Duration.zero;

    var playUrl = widget.item.streamUrl;
    var playSubtitle = widget.item.group;
    var playHeaders = FloxPlayerService.buildPlaybackHeaders(
      customHeader: widget.item.customHeader,
    );
    List<String> playSubtitles = const [];

    if (widget.item.isStalker) {
      final resolved = await StalkerPortalClient.resolvePlaybackLink(
        endpoint: widget.item.xtreamBaseUrl,
        macAddress: widget.item.xtreamUsername,
        cmd: widget.item.streamUrl,
        type: 'vod',
        customHeader: widget.item.customHeader,
      );
      if (resolved != null && resolved.url.isNotEmpty) {
        playUrl = resolved.url;
        playHeaders = {...playHeaders, ...resolved.headers};
      }
      if (!mounted) return;
    }

    if (FloxHybridSourceEngine.isBestQualityAuto &&
        _hybridProbe?.bestAddonCandidate != null) {
      final best = _hybridProbe!.bestAddonCandidate!;
      final bestRank = FloxHybridSourceEngine.resolutionRank(
        '${best.qualityBadges.join(' ')} ${best.title}',
      );
      final directRank =
          FloxHybridSourceEngine.resolutionRank(_directQualityLabel);
      if (bestRank > directRank && !best.needsDebridResolution && best.url.isNotEmpty) {
        playUrl = best.url;
        playSubtitle = '${best.providerName} • Best Quality Auto';
        playHeaders = {...playHeaders, ...best.httpHeaders};
        playSubtitles = best.subtitles;
      }
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FloxPlayerScreen(
          title: widget.item.name,
          subtitle: playSubtitle,
          streamUrl: playUrl,
          isLive: false,
          historyId: widget.item.id,
          historyKind: 'vod_movie',
          mediaType: 'movie',
          imdbId: _hybridProbe?.ids.imdbId ?? '',
          hybridSourceType: 'iptv',
          hybridTmdbId: _hybridProbe?.ids.tmdbId.isNotEmpty == true
              ? _hybridProbe!.ids.tmdbId
              : widget.item.tmdbId,
          hybridReleaseYear: widget.item.releaseDate,
          hybridCleanTitle: _hybridProbe?.ids.cleanTitle ?? '',
          posterUrl: widget.item.posterUrl,
          initialPosition: resumePos,
          customHeaders: playHeaders,
          externalSubtitles: playSubtitles,
        ),
      ),
    );
    await _loadDetails();
  }

  Future<void> _openAllSources({int? season, int? episode, FloxVodEpisode? ep}) async {
    final directUrl = ep?.streamUrl ?? widget.item.streamUrl;
    final directHeaders = FloxPlayerService.buildPlaybackHeaders(
      customHeader: widget.item.customHeader,
    );
    final picked = await FloxHybridSourceEngine.showUnifiedSourcePicker(
      context,
      title: ep != null
          ? '${widget.item.name} - ${ep.formattedCode}'
          : widget.item.name,
      mediaType: widget.item.isSeries ? 'series' : 'movie',
      directSource: FloxHybridDirectSource(
        url: directUrl,
        sourceType: 'iptv',
        serverLabel: 'IPTV Direct',
        qualityLabel: _directQualityLabel,
        headers: directHeaders,
        customHeader: widget.item.customHeader,
      ),
      resolvedIds: _hybridProbe?.ids,
      preloadedAddons:
          ep == null ? _hybridProbe?.addonStreams : null,
      season: season,
      episode: episode,
    );
    if (!mounted || picked == null) return;
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FloxPlayerScreen(
          title: ep != null
              ? '${widget.item.name} - ${ep.formattedCode} - ${ep.title}'
              : widget.item.name,
          subtitle: '${picked.providerLabel}${picked.qualityLabel.isNotEmpty ? ' • ${picked.qualityLabel}' : ''}',
          streamUrl: picked.url,
          isLive: false,
          historyId: ep != null ? '${widget.item.id}::${ep.id}' : widget.item.id,
          historyKind: widget.item.isSeries ? 'vod_series' : 'vod_movie',
          historyParentId: widget.item.isSeries ? widget.item.id : '',
          seasonNumber: season ?? 0,
          episodeNumber: episode ?? 0,
          mediaType: widget.item.isSeries ? 'series' : 'movie',
          imdbId: _hybridProbe?.ids.imdbId ?? '',
          hybridSourceType: picked.isDirect ? 'iptv' : '',
          hybridTmdbId: _hybridProbe?.ids.tmdbId.isNotEmpty == true
              ? _hybridProbe!.ids.tmdbId
              : widget.item.tmdbId,
          hybridReleaseYear: widget.item.releaseDate,
          hybridCleanTitle: _hybridProbe?.ids.cleanTitle ?? '',
          posterUrl: widget.item.posterUrl,
          customHeaders: picked.headers,
          externalSubtitles: picked.subtitles,
        ),
      ),
    );
    await _loadDetails();
  }

  Future<void> _playEpisode(FloxVodSeason season, FloxVodEpisode ep) async {
    final epHistoryId = '${widget.item.id}::${ep.id}';
    final existing = _episodeHistory[epHistoryId];
    final resumePos = (existing != null &&
            !existing.watched &&
            existing.positionMs > 10000)
        ? Duration(milliseconds: existing.positionMs)
        : Duration.zero;

    final allSeasonEps = season.episodes;
    final currentIdx = allSeasonEps.indexWhere((e) => e.id == ep.id);
    final queue = [
      for (final e in allSeasonEps)
        FloxPlayerEpisodeItem(
          historyId: '${widget.item.id}::${e.id}',
          title: '${widget.item.name} - ${e.formattedCode} - ${e.title}',
          streamUrl: e.streamUrl,
          seasonNum: e.seasonNumber,
          episodeNum: e.episodeNumber,
        ),
    ];

    var epPlayUrl = ep.streamUrl;
    var epHeaders = FloxPlayerService.buildPlaybackHeaders(
      customHeader: widget.item.customHeader,
    );
    if (widget.item.isStalker) {
      final ref = StalkerPortalClient.decodeEpisodeRef(ep.streamUrl);
      final resolved = await StalkerPortalClient.resolvePlaybackLink(
        endpoint: widget.item.xtreamBaseUrl,
        macAddress: widget.item.xtreamUsername,
        cmd: ref.cmd,
        type: widget.item.isStalkerVodSeries || widget.item.kind != 'series'
            ? 'vod'
            : 'series',
        seriesNumber: ref.seriesNumber,
        customHeader: widget.item.customHeader,
      );
      if (resolved != null && resolved.url.isNotEmpty) {
        epPlayUrl = resolved.url;
        epHeaders = {...epHeaders, ...resolved.headers};
      } else if (ref.cmd.startsWith('http://') ||
          ref.cmd.startsWith('https://')) {
        epPlayUrl = ref.cmd;
      }
      if (!mounted) return;
    }

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FloxPlayerScreen(
          title: '${widget.item.name} - ${ep.formattedCode} - ${ep.title}',
          subtitle: season.title,
          streamUrl: epPlayUrl,
          isLive: false,
          historyId: epHistoryId,
          historyKind: 'vod_series',
          historyParentId: widget.item.id,
          seasonNumber: ep.seasonNumber,
          episodeNumber: ep.episodeNumber,
          mediaType: 'series',
          imdbId: _hybridProbe?.ids.imdbId ?? '',
          hybridSourceType: 'iptv',
          hybridTmdbId: _hybridProbe?.ids.tmdbId.isNotEmpty == true
              ? _hybridProbe!.ids.tmdbId
              : widget.item.tmdbId,
          hybridReleaseYear: widget.item.releaseDate,
          hybridCleanTitle: _hybridProbe?.ids.cleanTitle ?? '',
          posterUrl: widget.item.posterUrl,
          initialPosition: resumePos,
          episodeQueue: queue,
          initialQueueIndex: currentIdx < 0 ? 0 : currentIdx,
          customHeaders: epHeaders,
        ),
      ),
    );
    await _loadDetails();
  }

  Future<void> _toggleWatched() async {
    final nextWatched = !(_itemHistory?.watched ?? false);
    await FloxIptvDatabase.instance.upsertWatchHistory(
      itemId: widget.item.id,
      kind: widget.item.isSeries ? 'vod_series' : 'vod_movie',
      title: widget.item.name,
      subtitle: widget.item.group,
      poster: widget.item.posterUrl,
      streamUrl: widget.item.streamUrl,
      positionMs: nextWatched ? 1000 : 0,
      durationMs: 1000,
      watched: nextWatched,
    );
    await _loadDetails();
  }

  Future<void> _toggleWatchlist() async {
    final item = widget.item;
    final id = _watchlistId;
    if (id.isEmpty) return;
    final parsed = FloxHybridSourceEngine.cleanTitleAndYear(
      item.name,
      hintYear: _seriesDetails?.releaseDate ??
          _movieDetails?.releaseDate ??
          item.releaseDate,
    );
    final rawGenre =
        _seriesDetails?.genre ?? _movieDetails?.genre ?? item.genre;
    final genres = rawGenre
        .split(RegExp(r'[,/|]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .take(3)
        .toList();
    final added = await FloxWatchlistRepository.instance.toggleItem(
      FloxWatchlistItem(
        tmdbId: id,
        mediaType: _watchlistMediaType,
        title: parsed.cleanTitle,
        posterPath:
            item.posterUrl.isNotEmpty ? item.posterUrl : item.backdropUrl,
        releaseYear: parsed.year,
        addedAt: DateTime.now().toUtc(),
        voteAverage: _seriesDetails?.rating ??
            _movieDetails?.rating ??
            item.rating,
        genres: genres,
      ),
    );
    if (_isFavorite != added) {
      await FloxIptvDatabase.instance.toggleFavorite(
        itemId: item.id,
        kind: item.kind,
        name: item.name,
        groupName: item.group,
        logo: item.posterUrl,
      );
    }
    if (!mounted) return;
    setState(() {
      _inWatchlist = added;
      _isFavorite = added;
    });
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E293B),
        content: Text(
          added
              ? 'Added "${parsed.cleanTitle}" to Watchlist'
              : 'Removed "${parsed.cleanTitle}" from Watchlist',
        ),
      ),
    );
  }

  String _extractLanguageLabel(String groupName, String rawTitle) {
    final src = '$groupName $rawTitle'.toUpperCase();
    for (final lang in const [
      'MALAYALAM',
      'TAMIL',
      'TELUGU',
      'KANNADA',
      'HINDI',
      'ENGLISH',
      'PUNJABI',
      'BENGALI',
      'MARATHI',
      'KOREAN',
      'JAPANESE',
      'SPANISH',
      'FRENCH',
    ]) {
      if (src.contains(lang)) {
        return lang[0] + lang.substring(1).toLowerCase();
      }
    }
    return '';
  }

  @override
  Widget build(BuildContext context) {
    final item = widget.item;
    final seriesDetails = _seriesDetails;
    final movieDetails = _movieDetails;
    final plot = (item.isSeries ? seriesDetails?.plot : movieDetails?.plot) ??
        item.plot;
    final genre =
        (item.isSeries ? seriesDetails?.genre : movieDetails?.genre) ??
            item.genre;
    final releaseDate = (item.isSeries
            ? seriesDetails?.releaseDate
            : movieDetails?.releaseDate) ??
        item.releaseDate;
    final rating =
        (item.isSeries ? seriesDetails?.rating : movieDetails?.rating) ??
            item.rating;
    final duration = (!item.isSeries
            ? (movieDetails?.duration.isNotEmpty == true
                ? movieDetails!.duration
                : item.duration)
            : '')
        .trim();
    final cast =
        (item.isSeries ? seriesDetails?.cast : movieDetails?.cast) ?? '';
    final director =
        (item.isSeries ? seriesDetails?.director : movieDetails?.director) ??
            '';
    final maturity = (!item.isSeries ? (movieDetails?.maturityRating ?? '') : '')
        .trim();
    final parsedTitle = FloxHybridSourceEngine.cleanTitleAndYear(
      item.name,
      hintYear: releaseDate,
    );
    final displayTitle = parsedTitle.cleanTitle;
    final displayYear = parsedTitle.year.isNotEmpty
        ? parsedTitle.year
        : (RegExp(r'\b(19|20)\d{2}\b').firstMatch(releaseDate)?.group(0) ??
            releaseDate.trim());
    final languageLabel = _extractLanguageLabel(item.group, item.name);
    final isWatched = _itemHistory?.watched ?? false;

    final seasons = seriesDetails?.seasons ?? const <FloxVodSeason>[];
    final activeSeason =
        (seasons.isNotEmpty && _selectedSeasonIdx < seasons.length)
            ? seasons[_selectedSeasonIdx]
            : null;
    final firstEp =
        (activeSeason != null && activeSeason.episodes.isNotEmpty)
            ? activeSeason.episodes.first
            : null;

    return Scaffold(
      backgroundColor: const Color(0xFF080C14),
      body: SafeArea(
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 22),
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                // Left Column: Top-left Back pill + Poster with rating/maturity overlay
                SizedBox(
                  width: 260,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      FocusTraversalOrder(
                        order: const NumericFocusOrder(10),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            _DetailsActionButton(
                              icon: Icons.arrow_back_rounded,
                              label: 'Back',
                              onPressed: () {
                                final nav = Navigator.of(context);
                                if (nav.canPop()) {
                                  nav.pop();
                                  return;
                                }
                                final rootNav =
                                    Navigator.of(context, rootNavigator: true);
                                if (rootNav.canPop()) {
                                  rootNav.pop();
                                  return;
                                }
                                nav.popUntil((route) => route.isFirst);
                              },
                            ),
                            const SizedBox(width: 8),
                            OmAiOrbPillButton(
                              height: 36,
                              onTap: () => showOmAiOverlay(
                                context: context,
                                currentScreenContext: OmAiScreenContext.vod,
                                routeLabel: 'VOD Details',
                              ),
                            ),
                          ],
                        ),
                      ),
                      const SizedBox(height: 14),
                      AspectRatio(
                        aspectRatio: 0.68,
                        child: Container(
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: _accentCyan.withValues(alpha: 0.3),
                              width: 1.5,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.65),
                                blurRadius: 24,
                                offset: const Offset(0, 12),
                              ),
                            ],
                          ),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(13),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                FloxPosterArtwork(
                                  primaryUrl: item.posterUrl,
                                  title: displayTitle,
                                  cacheWidth: 360,
                                  showTitleInFallback: false,
                                ),
                                if (rating.isNotEmpty || maturity.isNotEmpty)
                                  Positioned(
                                    top: 10,
                                    left: 10,
                                    right: 10,
                                    child: Row(
                                      mainAxisAlignment:
                                          MainAxisAlignment.spaceBetween,
                                      children: [
                                        if (rating.isNotEmpty)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xD9050B14),
                                              borderRadius:
                                                  BorderRadius.circular(7),
                                              border: Border.all(
                                                color: kFloxTvAccent
                                                    .withValues(alpha: 0.55),
                                              ),
                                            ),
                                            child: Text(
                                              '★ $rating',
                                              style: const TextStyle(
                                                color: kFloxTvAccent,
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          )
                                        else
                                          const SizedBox.shrink(),
                                        if (maturity.isNotEmpty)
                                          Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xD9050B14),
                                              borderRadius:
                                                  BorderRadius.circular(7),
                                              border: Border.all(
                                                color: Colors.white24,
                                              ),
                                            ),
                                            child: Text(
                                              maturity,
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 11,
                                                fontWeight: FontWeight.w800,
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
                    ],
                  ),
                ),
                const SizedBox(width: 30),
                // Right Column: Title, Metadata, Synopsis, Cast/Director, Uniform Action Row, More Like This, Seasons & Episodes
                Expanded(
                  child: SingleChildScrollView(
                    padding: const EdgeInsets.only(bottom: 18),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          displayTitle,
                          maxLines: 2,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 28,
                            fontWeight: FontWeight.w900,
                            height: 1.15,
                          ),
                        ),
                        const SizedBox(height: 10),
                        Wrap(
                          spacing: 8,
                          runSpacing: 6,
                          children: [
                            if (displayYear.isNotEmpty) VodMetaBadge(displayYear),
                            if (duration.isNotEmpty) VodMetaBadge(duration),
                            if (languageLabel.isNotEmpty)
                              VodMetaBadge(languageLabel),
                            if (rating.isNotEmpty)
                              VodMetaBadge('★ $rating', highlight: true),
                            if (maturity.isNotEmpty) VodMetaBadge(maturity),
                            if (item.isSeries && seriesDetails != null)
                              VodMetaBadge(
                                '${seasons.length} Season${seasons.length == 1 ? '' : 's'} • ${seriesDetails.totalEpisodes} Episodes',
                                highlight: true,
                              ),
                            for (final g in genre
                                .split(',')
                                .map((e) => e.trim())
                                .where((e) => e.isNotEmpty)
                                .take(3))
                              VodMetaBadge(g),
                          ],
                        ),
                        if (plot.trim().isNotEmpty) ...[
                          const SizedBox(height: 14),
                          Text(
                            plot.trim(),
                            maxLines: 4,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.84),
                              fontSize: 14.5,
                              height: 1.5,
                            ),
                          ),
                        ] else if (_loadingDetails) ...[
                          const SizedBox(height: 14),
                          Text(
                            'Loading synopsis & metadata…',
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.45),
                              fontSize: 13.5,
                              fontStyle: FontStyle.italic,
                            ),
                          ),
                        ],
                        if (cast.trim().isNotEmpty ||
                            director.trim().isNotEmpty) ...[
                          const SizedBox(height: 10),
                          Text(
                            [
                              if (director.trim().isNotEmpty)
                                'Director: ${director.trim()}',
                              if (cast.trim().isNotEmpty) 'Cast: ${cast.trim()}',
                            ].join('   •   '),
                            maxLines: 2,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.65),
                              fontSize: 12.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                        const SizedBox(height: 16),
                        // Side-by-side equal-weight Source Buttons + Secondary Action Pills
                        Focus(
                          skipTraversal: true,
                          onKeyEvent: (_, event) {
                            if (event is KeyDownEvent &&
                                event.logicalKey == LogicalKeyboardKey.arrowDown &&
                                _moreLikeThis.isNotEmpty) {
                              _focusMoreLikeThisRow();
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.stretch,
                            children: [
                              Builder(
                                builder: (context) {
                                  final hasDirectSource = item.isSeries
                                      ? (firstEp != null &&
                                          activeSeason != null &&
                                          firstEp.streamUrl.trim().isNotEmpty)
                                      : item.streamUrl.trim().isNotEmpty;
                                  final isLoadingDirectSeries =
                                      item.isSeries &&
                                      _loadingDetails &&
                                      (item.xtreamSeriesId.trim().isNotEmpty ||
                                          item.xtreamBaseUrl.trim().isNotEmpty ||
                                          item.streamUrl.trim().isNotEmpty);
                                  final canPlayDirect =
                                      hasDirectSource && !isLoadingDirectSeries;
                                  final directBadge = canPlayDirect
                                      ? (item.isSeries && firstEp != null
                                          ? firstEp.formattedCode
                                          : (_directQualityLabel.isNotEmpty
                                              ? _directQualityLabel
                                              : null))
                                      : null;
                                  final providerSub = canPlayDirect
                                      ? (item.sourceName.trim().isNotEmpty
                                          ? item.sourceName.trim()
                                          : null)
                                      : (isLoadingDirectSeries
                                          ? 'Checking provider...'
                                          : 'Not on active provider');

                                  return Row(
                                    children: [
                                      Expanded(
                                        child: FocusTraversalOrder(
                                          order: const NumericFocusOrder(1),
                                          child: _DetailsActionButton(
                                            focusNode: _primaryPlayFocusNode,
                                            autofocus: canPlayDirect,
                                            enabled: canPlayDirect,
                                            expand: true,
                                            icon: Icons.play_arrow_rounded,
                                            label: (!item.isSeries &&
                                                    _itemHistory != null &&
                                                    !isWatched &&
                                                    _itemHistory!.positionMs > 10000)
                                                ? 'Direct Source (Resume)'
                                                : 'Direct Source',
                                            subtitleText: providerSub,
                                            badgeText: directBadge,
                                            tooltip: !canPlayDirect &&
                                                    !isLoadingDirectSeries
                                                ? 'Not on active provider'
                                                : null,
                                            highlight: canPlayDirect,
                                            onPressed: canPlayDirect
                                                ? () {
                                                    if (item.isSeries &&
                                                        activeSeason != null &&
                                                        firstEp != null) {
                                                      _playEpisode(
                                                          activeSeason, firstEp);
                                                    } else if (!item.isSeries) {
                                                      _playMovie(restart: false);
                                                    }
                                                  }
                                                : null,
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 12),
                                      Expanded(
                                        child: FocusTraversalOrder(
                                          order: const NumericFocusOrder(2),
                                          child: _DetailsActionButton(
                                            focusNode: _actionFallbackFocusNode,
                                            autofocus: !canPlayDirect,
                                            expand: true,
                                            icon: Icons.layers_rounded,
                                            label: 'External Sources',
                                            subtitleText:
                                                'Add-ons & Debrid Picker',
                                            badgeText:
                                                _hybridProbe?.upgradeBadge,
                                            highlight: !canPlayDirect,
                                            onPressed: () => _openAllSources(
                                              season: firstEp?.seasonNumber ??
                                                  (item.isSeries ? 1 : null),
                                              episode: firstEp?.episodeNumber ??
                                                  (item.isSeries ? 1 : null),
                                              ep: firstEp,
                                            ),
                                          ),
                                        ),
                                      ),
                                    ],
                                  );
                                },
                              ),
                              const SizedBox(height: 10),
                              Wrap(
                                spacing: 10,
                                runSpacing: 10,
                                children: [
                                  FocusTraversalOrder(
                                    order: const NumericFocusOrder(3),
                                    child: _DetailsActionButton(
                                      icon: _inWatchlist
                                          ? Icons.bookmark_added_rounded
                                          : Icons.bookmark_add_outlined,
                                      label: _inWatchlist
                                          ? 'In Watchlist'
                                          : '+ Watchlist',
                                      highlight: _inWatchlist,
                                      onPressed: _toggleWatchlist,
                                    ),
                                  ),
                                  FocusTraversalOrder(
                                    order: const NumericFocusOrder(4),
                                    child: _DetailsActionButton(
                                      icon: isWatched
                                          ? Icons.check_circle_rounded
                                          : Icons.check_circle_outline_rounded,
                                      label: isWatched
                                          ? 'Watched'
                                          : '✓ Mark Watched',
                                      highlight: isWatched,
                                      onPressed: _toggleWatched,
                                    ),
                                  ),
                                  if (!item.isSeries &&
                                      _itemHistory != null &&
                                      !isWatched &&
                                      _itemHistory!.positionMs > 10000)
                                    FocusTraversalOrder(
                                      order: const NumericFocusOrder(5),
                                      child: _DetailsActionButton(
                                        icon: Icons.replay_rounded,
                                        label: 'Start from Beginning',
                                        onPressed: () =>
                                            _playMovie(restart: true),
                                      ),
                                    ),
                                ],
                              ),
                            ],
                          ),
                        ),
                        _buildMoreLikeThisSection(),
                        if (item.isSeries) ...[
                          const SizedBox(height: 18),
                          if (_loadingDetails)
                            const Padding(
                              padding: EdgeInsets.symmetric(vertical: 28),
                              child: Center(
                                child: CircularProgressIndicator(
                                    color: _accentCyan),
                              ),
                            )
                          else ...[
                            if (seasons.isNotEmpty)
                              SizedBox(
                                height: 40,
                                child: ListView.separated(
                                  scrollDirection: Axis.horizontal,
                                  itemCount: seasons.length,
                                  separatorBuilder: (_, _) =>
                                      const SizedBox(width: 8),
                                  itemBuilder: (context, idx) {
                                    final s = seasons[idx];
                                    return _VodTogglePill(
                                      label: s.title,
                                      selected: _selectedSeasonIdx == idx,
                                      onPressed: () =>
                                          setState(() => _selectedSeasonIdx = idx),
                                    );
                                  },
                                ),
                              ),
                            const SizedBox(height: 12),
                            if (activeSeason == null ||
                                activeSeason.episodes.isEmpty)
                              Padding(
                                padding: const EdgeInsets.symmetric(vertical: 24),
                                child: Center(
                                  child: Text(
                                    'No episodes returned by provider for this series.',
                                    style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.55),
                                    ),
                                  ),
                                ),
                              )
                            else
                              ListView.separated(
                                shrinkWrap: true,
                                physics: const NeverScrollableScrollPhysics(),
                                itemCount: activeSeason.episodes.length,
                                separatorBuilder: (_, _) =>
                                    const SizedBox(height: 8),
                                itemBuilder: (context, idx) {
                                  final ep = activeSeason.episodes[idx];
                                  final epHist = _episodeHistory[
                                      '${item.id}::${ep.id}'];
                                  return _EpisodeFocusRow(
                                    index: idx + 1,
                                    seriesTitle: displayTitle,
                                    seriesPosterUrl:
                                        item.posterUrl.isNotEmpty
                                            ? item.posterUrl
                                            : item.backdropUrl,
                                    episode: ep,
                                    history: epHist,
                                    onPressed: () =>
                                        _playEpisode(activeSeason, ep),
                                  );
                                },
                              ),
                          ],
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
    );
  }
}

String _cleanEpisodeDisplayTitle({
  required int episodeNumber,
  required String rawTitle,
  required String seriesTitle,
}) {
  var cleaned = rawTitle.trim();
  // Strip common container extensions
  cleaned = cleaned.replaceAll(
    RegExp(r'\.(mkv|mp4|avi|mov|m4v|ts|wmv)$', caseSensitive: false),
    '',
  );
  // Strip duplicated leading series title
  final sTitle = seriesTitle.trim();
  if (sTitle.isNotEmpty &&
      cleaned.toLowerCase().startsWith(sTitle.toLowerCase())) {
    cleaned = cleaned.substring(sTitle.length).trim();
  }
  // Strip leading separators & S01E01 / E01 / 1x01 markers
  cleaned = cleaned.replaceFirst(
    RegExp(
      r'^(?:[\s\-–—:|•]+)?(?:S\d{1,2}\s*E\d{1,3}|\d{1,2}x\d{1,3}|Ep(?:isode)?\.?\s*\d{1,3}|E\d{1,3})(?:[\s\-–—:|•]+)?',
      caseSensitive: false,
    ),
    '',
  );
  cleaned = cleaned.replaceFirst(RegExp(r'^[\s\-–—:|•]+'), '').trim();
  if (cleaned.isEmpty) {
    cleaned = 'Episode $episodeNumber';
  }
  return 'E$episodeNumber • $cleaned';
}

class _EpisodeFocusRow extends StatefulWidget {
  final int index;
  final String seriesTitle;
  final String seriesPosterUrl;
  final FloxVodEpisode episode;
  final FloxWatchHistoryItem? history;
  final VoidCallback onPressed;

  const _EpisodeFocusRow({
    required this.index,
    required this.seriesTitle,
    this.seriesPosterUrl = '',
    required this.episode,
    this.history,
    required this.onPressed,
  });

  @override
  State<_EpisodeFocusRow> createState() => _EpisodeFocusRowState();
}

class _EpisodeFocusRowState extends State<_EpisodeFocusRow> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final hist = widget.history;
    final progress = hist?.progress ?? 0.0;
    final watched = hist?.watched ?? false;
    final epNum = widget.episode.episodeNumber > 0
        ? widget.episode.episodeNumber
        : widget.index;
    final cleanTitle = _cleanEpisodeDisplayTitle(
      episodeNumber: epNum,
      rawTitle: widget.episode.title,
      seriesTitle: widget.seriesTitle,
    );
    final thumbUrl = widget.episode.stillUrl.trim().isNotEmpty
        ? widget.episode.stillUrl.trim()
        : widget.seriesPosterUrl.trim();

    Widget fallbackThumb() => Container(
          color: const Color(0xFF0A0F1A),
          child: const Center(
            child: Icon(
              Icons.play_circle_outline_rounded,
              color: Color(0xFF00E5FF),
              size: 26,
            ),
          ),
        );

    return FloxTvFocusable(
      onFocusChange: (f) => setState(() => _focused = f),
      onTap: widget.onPressed,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 110),
        padding: const EdgeInsets.all(10),
        decoration: BoxDecoration(
          color: _focused ? kFloxTvFocusFill : const Color(0xFF111827),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: _focused ? kFloxTvAccent : Colors.white12,
            width: _focused ? 2.0 : 1.0,
          ),
          boxShadow: _focused ? kFloxTvDoubleRingShadows : const [],
        ),
        child: Row(
          children: [
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox(
                width: 112,
                height: 64,
                child: thumbUrl.isNotEmpty
                    ? Image.network(
                        thumbUrl,
                        fit: BoxFit.cover,
                        errorBuilder: (_, _, _) => fallbackThumb(),
                      )
                    : fallbackThumb(),
              ),
            ),
            const SizedBox(width: 14),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisAlignment: MainAxisAlignment.center,
                children: [
                    Text(
                      '${widget.episode.formattedCode} • ${cleanTitle.replaceFirst(RegExp(r'^E\d+\s*•\s*'), '')}',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: _focused
                            ? kFloxTvInvertedText
                            : Colors.white.withValues(alpha: 0.94),
                        fontSize: 14,
                        fontWeight: FontWeight.w800,
                        height: 1.2,
                      ),
                    ),
                    if (widget.episode.plot.trim().isNotEmpty) ...[
                      const SizedBox(height: 4),
                      Text(
                        widget.episode.plot.trim(),
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _focused
                              ? kFloxTvInvertedText.withValues(alpha: 0.8)
                              : Colors.white.withValues(alpha: 0.65),
                          fontSize: 12,
                          height: 1.3,
                        ),
                      ),
                    ],
                    const SizedBox(height: 5),
                    Row(
                      children: [
                        if (widget.episode.duration.isNotEmpty) ...[
                          Text(
                            widget.episode.duration,
                            style: TextStyle(
                              color: _focused
                                  ? kFloxTvInvertedText.withValues(alpha: 0.75)
                                  : Colors.white.withValues(alpha: 0.58),
                              fontSize: 11.5,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        if (watched) ...[
                          Icon(
                            Icons.check_circle,
                            size: 14,
                            color: _focused
                                ? kFloxTvInvertedText
                                : kFloxTvAccent,
                          ),
                          const SizedBox(width: 4),
                          Text(
                            'Watched',
                            style: TextStyle(
                              color: _focused
                                  ? kFloxTvInvertedText
                                  : kFloxTvAccent,
                              fontSize: 11.5,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ],
                    ),
                  if (progress > 0.02 && !watched) ...[
                    const SizedBox(height: 6),
                    ClipRRect(
                      borderRadius: BorderRadius.circular(3),
                      child: LinearProgressIndicator(
                        value: progress,
                        minHeight: 3,
                        backgroundColor: Colors.white12,
                        valueColor: const AlwaysStoppedAnimation<Color>(
                          Color(0xFF00E5FF),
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
}

class _DetailsActionButton extends StatefulWidget {
  final FocusNode? focusNode;
  final bool autofocus;
  final bool enabled;
  final bool expand;
  final IconData icon;
  final String label;
  final String? subtitleText;
  final String? badgeText;
  final String? tooltip;
  final bool highlight;
  final VoidCallback? onPressed;

  const _DetailsActionButton({
    this.focusNode,
    this.autofocus = false,
    this.enabled = true,
    this.expand = false,
    required this.icon,
    required this.label,
    this.subtitleText,
    this.badgeText,
    this.tooltip,
    this.highlight = false,
    required this.onPressed,
  });

  @override
  State<_DetailsActionButton> createState() => _DetailsActionButtonState();
}

class _DetailsActionButtonState extends State<_DetailsActionButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    final isEnabled = widget.enabled && widget.onPressed != null;
    final hasSubtitle =
        widget.subtitleText != null && widget.subtitleText!.trim().isNotEmpty;
    final fg = !isEnabled
        ? Colors.white38
        : _focused
            ? kFloxTvInvertedText
            : widget.highlight
                ? kFloxTvAccent
                : Colors.white;

    final innerContent = AnimatedContainer(
      duration: const Duration(milliseconds: 110),
      height: hasSubtitle ? 54 : 46,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      decoration: BoxDecoration(
        color: !isEnabled
            ? Colors.white.withValues(alpha: 0.03)
            : _focused
                ? kFloxTvFocusFill
                : widget.highlight
                    ? kFloxTvAccent.withValues(alpha: 0.16)
                    : Colors.white.withValues(alpha: 0.07),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(
          color: !isEnabled
              ? Colors.white10
              : _focused
                  ? kFloxTvAccent
                  : widget.highlight
                      ? kFloxTvAccent.withValues(alpha: 0.6)
                      : Colors.white12,
          width: _focused && isEnabled ? 2.0 : 1.2,
        ),
        boxShadow:
            (_focused && isEnabled) ? kFloxTvDoubleRingShadows : const [],
      ),
      child: Row(
        mainAxisSize: widget.expand ? MainAxisSize.max : MainAxisSize.min,
        mainAxisAlignment: widget.expand
            ? MainAxisAlignment.center
            : MainAxisAlignment.start,
        children: [
          Icon(
            widget.icon,
            size: 18,
            color: fg,
          ),
          const SizedBox(width: 8),
          Flexible(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  widget.label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: fg,
                    fontSize: 13.5,
                    fontWeight: _focused ? FontWeight.w700 : FontWeight.w800,
                  ),
                ),
                if (hasSubtitle)
                  Text(
                    widget.subtitleText!,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: !isEnabled
                          ? Colors.white38
                          : _focused
                              ? kFloxTvInvertedText.withValues(alpha: 0.8)
                              : Colors.white60,
                      fontSize: 10.5,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
              ],
            ),
          ),
          if (widget.badgeText != null && widget.badgeText!.isNotEmpty) ...[
            const SizedBox(width: 8),
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
              decoration: BoxDecoration(
                color: _focused
                    ? kFloxTvInvertedText.withValues(alpha: 0.16)
                    : kFloxTvAccent.withValues(alpha: 0.2),
                borderRadius: BorderRadius.circular(6),
              ),
              child: Text(
                widget.badgeText!,
                style: TextStyle(
                  color: _focused ? kFloxTvInvertedText : kFloxTvAccent,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ],
        ],
      ),
    );

    final wrapped = isEnabled
        ? FloxTvFocusable(
            focusNode: widget.focusNode,
            autofocus: widget.autofocus,
            onFocusChange: (f) => setState(() => _focused = f),
            onTap: widget.onPressed,
            child: innerContent,
          )
        : Opacity(opacity: 0.65, child: innerContent);

    if (widget.tooltip != null && widget.tooltip!.isNotEmpty) {
      return Tooltip(
        message: widget.tooltip!,
        child: wrapped,
      );
    }
    return wrapped;
  }
}

class _MoreLikeThisVodCard extends StatefulWidget {
  final FocusNode? focusNode;
  final FloxVodItem item;
  final bool isFavorite;
  final VoidCallback? onMoveUp;
  final VoidCallback onTap;

  const _MoreLikeThisVodCard({
    this.focusNode,
    required this.item,
    this.isFavorite = false,
    this.onMoveUp,
    required this.onTap,
  });

  @override
  State<_MoreLikeThisVodCard> createState() => _MoreLikeThisVodCardState();
}

class _MoreLikeThisVodCardState extends State<_MoreLikeThisVodCard> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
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
        if (event is KeyDownEvent &&
            event.logicalKey == LogicalKeyboardKey.arrowUp &&
            widget.onMoveUp != null) {
          widget.onMoveUp!();
          return KeyEventResult.handled;
        }
        if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: SizedBox(
        width: 260,
        height: 146,
        child: FloxVodPosterCard(
          item: widget.item,
          isFavorite: widget.isFavorite,
          focused: _focused,
          onTap: widget.onTap,
        ),
      ),
    );
  }
}

class _VodTogglePill extends StatefulWidget {
  final String label;
  final bool selected;
  final VoidCallback onPressed;

  const _VodTogglePill({
    required this.label,
    required this.selected,
    required this.onPressed,
  });

  @override
  State<_VodTogglePill> createState() => _VodTogglePillState();
}

class _VodTogglePillState extends State<_VodTogglePill> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      onFocusChange: (f) => setState(() => _focused = f),
      onTap: widget.onPressed,
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 120),
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
        alignment: Alignment.center,
        decoration: BoxDecoration(
          color: widget.selected
              ? const Color(0xFF00E5FF).withValues(alpha: 0.22)
              : Colors.white.withValues(alpha: 0.06),
          borderRadius: BorderRadius.circular(8),
          border: Border.all(
            color: _focused
                ? const Color(0xFF00E5FF)
                : widget.selected
                    ? const Color(0xFF00E5FF).withValues(alpha: 0.65)
                    : Colors.white12,
            width: _focused ? 2.5 : 1.2,
          ),
        ),
        child: Text(
          widget.label,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          style: TextStyle(
            color: widget.selected || _focused ? Colors.white : Colors.white70,
            fontSize: 12,
            fontWeight: FontWeight.w800,
          ),
        ),
      ),
    );
  }
}
