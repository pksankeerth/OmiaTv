import 'dart:async';
import 'dart:convert';
import 'dart:math' as math show max, min;
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';
import 'package:video_player/video_player.dart';
import 'player_screen.dart';
import 'addons_screen.dart';
import 'flox_media_engine.dart';
import 'flox_services_rail.dart';
import 'flox_typography.dart';
import 'iptv_ingestion.dart';
import 'services/om_ai_profile_memory.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';
import 'iptv_service.dart';
import 'playback_provider_service.dart';
import 'profile_storage.dart';
import 'services/content_rating_service.dart';
import 'services/parental_control_service.dart';
import 'services/playback_context_store.dart';
import 'services/trailer_service.dart';
import 'services/watchlist_repository.dart';
import 'settings_screen.dart';
import 'settings_theme_store.dart';
import 'widgets/flox_slanted_ui.dart';
import 'tv_focus.dart';
import 'trailer_player_screen.dart';
import 'widgets/flox_poster_artwork.dart';
import 'choose_source_screen.dart';
import 'widgets/actor_profile_modal.dart';

export 'choose_source_screen.dart';

Map<String, dynamic> _decodeDetailsJsonInIsolate(String rawBody) {
  try {
    final decoded = jsonDecode(rawBody);
    if (decoded is Map<String, dynamic>) return decoded;
    if (decoded is Map) return Map<String, dynamic>.from(decoded);
  } catch (_) {}
  return const <String, dynamic>{};
}

String _cleanImdbHtmlText(String raw) {
  return raw
      .replaceAll(RegExp(r'<script[^>]*>.*?</script>', dotAll: true), ' ')
      .replaceAll(RegExp(r'<style[^>]*>.*?</style>', dotAll: true), ' ')
      .replaceAll(RegExp(r'<[^>]+>'), ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&#x27;', "'")
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&nbsp;', ' ')
      .replaceAll(RegExp(r'\s+'), ' ')
      .trim();
}

Map<String, dynamic> _parseImdbPagesInIsolate(Map<String, String> pages) {
  final pgHtml = pages['pg'] ?? '';
  final triviaHtml = pages['trivia'] ?? '';
  final goofsHtml = pages['goofs'] ?? '';
  final reviewsHtml = pages['reviews'] ?? '';

  final parsedPg = <Map<String, dynamic>>[];
  if (pgHtml.isNotEmpty) {
    const catMappings = [
      (id: 'nudity', title: 'Sex & Nudity'),
      (id: 'violence', title: 'Violence & Gore'),
      (id: 'profanity', title: 'Profanity'),
      (id: 'alcohol', title: 'Alcohol, Drugs & Smoking'),
      (id: 'frightening', title: 'Frightening & Intense Scenes'),
    ];
    for (final cat in catMappings) {
      final sectionPattern = RegExp(
        '(?:id=["\']advisory-${cat.id}["\']|${RegExp.escape(cat.title)})(.*?)(?:id=["\']advisory-|</section>)',
        caseSensitive: false,
        dotAll: true,
      );
      final secMatch = sectionPattern.firstMatch(pgHtml);
      final chunk = secMatch?.group(1) ?? '';
      if (chunk.isEmpty) continue;

      final sevMatch = RegExp(
        r'(?:Severity|status-pill)[^a-zA-Z]*(Severe|Moderate|Mild|None)',
        caseSensitive: false,
      ).firstMatch(chunk);
      final rawSev = (sevMatch?.group(1) ?? '').trim();
      final level = rawSev.isNotEmpty
          ? '${rawSev[0].toUpperCase()}${rawSev.substring(1).toLowerCase()}'
          : 'Mild';

      final voteMatch = RegExp(
        r'(\d[\d,]*\s+of\s+\d[\d,]*\s+found\s+this\s+[a-zA-Z]+)',
        caseSensitive: false,
      ).firstMatch(_cleanImdbHtmlText(chunk));
      final voteText = voteMatch?.group(1) ?? '';

      final itemMatches = RegExp(
        r'<li[^>]*class="[^"]*(?:ipl-zebra-list__item|ipc-metadata-list__item)[^"]*"[^>]*>(.*?)</li>',
        dotAll: true,
      ).allMatches(chunk);
      final snippets = <String>[];
      for (final im in itemMatches.take(12)) {
        final rawLi = im.group(1) ?? '';
        final cleaned = _cleanImdbHtmlText(rawLi);
        if (cleaned.length >= 16 &&
            !cleaned.toLowerCase().contains('found this') &&
            !cleaned.toLowerCase().startsWith('edit') &&
            !snippets.contains(cleaned)) {
          snippets.add(cleaned);
        }
      }
      parsedPg.add(<String, dynamic>{
        'category': cat.title,
        'level': level,
        'voteSummary': voteText,
        'scenes': snippets,
      });
    }
  }

  final parsedDyk = <Map<String, String>>[];
  void extractCards(String html, String tag) {
    if (html.isEmpty) return;
    final matches = RegExp(
      r'<div[^>]*class="[^"]*(?:ipc-html-content-inner-div|sodatext)[^"]*"[^>]*>(.*?)</div>',
      dotAll: true,
    ).allMatches(html);
    for (final m in matches.take(5)) {
      final cleaned = _cleanImdbHtmlText(m.group(1) ?? '');
      if (cleaned.length >= 24 && cleaned.length <= 420) {
        parsedDyk.add(<String, String>{'tag': tag, 'body': cleaned});
      }
    }
  }

  extractCards(triviaHtml, 'TRIVIA');
  extractCards(goofsHtml, 'GOOF');

  final parsedReviews = <Map<String, String>>[];
  if (reviewsHtml.isNotEmpty) {
    final blocks = RegExp(
      r'<div[^>]*class="[^"]*(?:review-container|lister-item-content)[^"]*"[^>]*>(.*?)</div>\s*</div>',
      dotAll: true,
    ).allMatches(reviewsHtml);
    for (final b in blocks.take(4)) {
      final htmlBlock = b.group(1) ?? '';
      final bodyMatch = RegExp(
        r'class="[^"]*(?:text show-more__control|ipc-html-content-inner-div)[^"]*"[^>]*>(.*?)</div',
        dotAll: true,
      ).firstMatch(htmlBlock);
      final quote = _cleanImdbHtmlText(bodyMatch?.group(1) ?? '');
      if (quote.length < 25) continue;
      final ratingMatch = RegExp(r'>(\d{1,2})<[^>]*>/10').firstMatch(htmlBlock);
      final score = ratingMatch?.group(1);
      final authorMatch = RegExp(
        r'class="[^"]*(?:display-name-link|ipc-link)[^"]*"[^>]*>(.*?)</',
        dotAll: true,
      ).firstMatch(htmlBlock);
      final author = _cleanImdbHtmlText(authorMatch?.group(1) ?? 'IMDb User');
      parsedReviews.add(<String, String>{
        'author': author.isEmpty ? 'IMDb User' : author,
        'badge': score != null ? '★ $score / 10' : 'IMDb REVIEW',
        'quote': quote,
      });
    }
  }

  return <String, dynamic>{
    'pg': parsedPg,
    'dyk': parsedDyk,
    'reviews': parsedReviews,
  };
}

class FloxProviderSourceStatus {
  final String name;
  final bool isLoading;
  final int count;
  final String? error;

  const FloxProviderSourceStatus({
    required this.name,
    this.isLoading = true,
    this.count = 0,
    this.error,
  });

  bool get isNotFound {
    final lower = (error ?? '').toLowerCase();
    return lower.contains('404') || lower.contains('not found');
  }

  bool get isRealError =>
      count == 0 && !isNotFound && (error ?? '').trim().isNotEmpty;

  FloxProviderSourceStatus copyWith({
    bool? isLoading,
    int? count,
    String? error,
  }) {
    return FloxProviderSourceStatus(
      name: name,
      isLoading: isLoading ?? this.isLoading,
      count: count ?? this.count,
      error: error ?? this.error,
    );
  }
}

class EpisodeEntry {
  final String id;
  final int season;
  final int episode;
  final String title;
  final String overview;
  final String thumbnail;
  final String released;

  const EpisodeEntry({
    required this.id,
    required this.season,
    required this.episode,
    required this.title,
    required this.overview,
    required this.thumbnail,
    required this.released,
  });
}

class CastCreditEntry {
  final int? tmdbPersonId;
  final String name;
  final String roleLabel;
  final bool isDirector;
  final String? avatarUrl;

  const CastCreditEntry({
    this.tmdbPersonId,
    required this.name,
    required this.roleLabel,
    this.isDirector = false,
    this.avatarUrl,
  });
}

class TmdbPersonCreditItem {
  final int tmdbId;
  final String mediaType; // 'movie' | 'series'
  final String title;
  final String character;
  final String releaseYear;
  final String rating;
  final String overview;
  final String posterUrl;
  final String backdropUrl;
  final double popularity;
  final int voteCount;

  const TmdbPersonCreditItem({
    required this.tmdbId,
    required this.mediaType,
    required this.title,
    required this.character,
    required this.releaseYear,
    required this.rating,
    required this.overview,
    required this.posterUrl,
    required this.backdropUrl,
    required this.popularity,
    required this.voteCount,
  });
}

class TmdbActorProfile {
  final int personId;
  final String name;
  final String biography;
  final String knownForDepartment;
  final String? birthday;
  final String? placeOfBirth;
  final String? profileUrl;
  final List<TmdbPersonCreditItem> movies;
  final List<TmdbPersonCreditItem> series;
  final List<TmdbPersonCreditItem> shows;
  final List<TmdbPersonCreditItem> directed;

  const TmdbActorProfile({
    required this.personId,
    required this.name,
    required this.biography,
    this.knownForDepartment = '',
    this.birthday,
    this.placeOfBirth,
    this.profileUrl,
    this.movies = const [],
    this.series = const [],
    this.shows = const [],
    this.directed = const [],
  });
}

class ReviewSnippetEntry {
  final String sourceLabel;
  final String author;
  final String badge;
  final String quote;

  const ReviewSnippetEntry({
    required this.sourceLabel,
    required this.author,
    required this.badge,
    required this.quote,
  });
}

class StudioEntry {
  final int? tmdbId;
  final bool isNetwork;
  final String name;
  final String? logoUrl;

  const StudioEntry({
    this.tmdbId,
    this.isNetwork = false,
    required this.name,
    this.logoUrl,
  });
}

class WatchProviderEntry {
  final String providerName;
  final String logoUrl;
  final String category; // Subscription, Rent, Buy

  const WatchProviderEntry({
    required this.providerName,
    required this.logoUrl,
    required this.category,
  });
}

class SimilarTitleEntry {
  final String id;
  final String mediaType;
  final String title;
  final String rating;
  final String meta;
  final String synopsis;
  final String backdropUrl;
  final String maturityRating;
  final bool isRestricted;

  const SimilarTitleEntry({
    required this.id,
    required this.mediaType,
    required this.title,
    required this.rating,
    required this.meta,
    required this.synopsis,
    required this.backdropUrl,
    this.maturityRating = '',
    this.isRestricted = false,
  });
}

class FloxDetailsScreen extends StatefulWidget {
  final String mediaId;
  final String mediaType;
  final String initialTitle;
  final String initialMeta;
  final String initialSynopsis;
  final String initialBackdropUrl;
  final String initialRating;
  final bool openStreamsOnLoad;

  const FloxDetailsScreen({
    super.key,
    required this.mediaId,
    required this.mediaType,
    required this.initialTitle,
    required this.initialMeta,
    required this.initialSynopsis,
    required this.initialBackdropUrl,
    this.initialRating = '',
    this.openStreamsOnLoad = false,
  });

  @override
  State<FloxDetailsScreen> createState() => _FloxDetailsScreenState();
}

/// Public cached TMDB person fetcher shared by Details & Search People profiles.
Future<TmdbActorProfile?> fetchFloxActorProfile(CastCreditEntry person) =>
    _FloxDetailsScreenState.fetchActorProfile(person);

class _FloxDetailsScreenState extends State<FloxDetailsScreen> {
  static const Color _tvAccent = Color(0xFF00D4FF);
  static const Color _tvFocusFill = Color(0x2400D4FF);
  static const Color _tvBg = Color(0xFF090B10);
  static final RegExp _seasonWordRx = RegExp(r'\bS\d{1,2}\b');
  static final RegExp _seasonEpisodeRx = RegExp(r'\bS\d{1,2}E\d{1,2}\b');

  final ScrollController scrollController = ScrollController();
  final GlobalKey _exploreSectionKey = GlobalKey();
  final FocusNode _backFocusNode = FocusNode(debugLabel: 'details_back_arrow');
  final FocusNode _primaryPlayFocusNode =
      FocusNode(debugLabel: 'details_primary_play');
  final ValueNotifier<EpisodeEntry?> _focusedEpisodeNotifier =
      ValueNotifier<EpisodeEntry?>(null);
  Timer? _bgTrailerDelayTimer;
  bool _isDisposed = false;

  bool isLoadingMeta = true;
  bool isLoadingStreams = false;
  bool isLoadingSimilar = false;
  bool isInWatchlist = false;
  bool _isFavorite = false;
  bool _isWatched = false;

  FloxProfile? _activeProfile;
  late String title;
  late String metaLine;
  late String synopsis;
  late String backdropUrl;
  String clearLogoUrl = '';
  late String rating;
  String maturityRating = 'NR';
  String runtimeText = '';
  String releaseYearText = '';
  String originalLanguage = '';
  String productionCountriesText = '';
  String spokenLanguagesText = '';
  String productionStatus = '';
  List<String> creatorsList = [];
  List<String> writersList = [];
  List<String> genresList = [];
  List<String> castList = [];
  bool _isSynopsisExpanded = false;
  FloxPlaybackContextRecord? _resumeRecord;
  VideoPlayerController? _bgTrailerCtrl;
  bool _bgTrailerStarting = false;
  bool _bgTrailerReady = false;
  final bool _bgTrailerMuted = true;
  bool _bgTrailerStopped = false;
  List<CastCreditEntry> castAndDirectorCards = [];
  List<StudioEntry> studioEntries = [];
  List<WatchProviderEntry> watchProviders = [];
  List<ReviewSnippetEntry> reviewCards = [];
  List<SimilarTitleEntry> similarTitles = [];
  List<_ParentGuideItem> _imdbParentsGuide = [];
  List<_DidYouKnowCardData> _imdbDidYouKnow = [];
  bool _pgSpoilersRevealed = false;
  final Set<String> _pgExpandedCategories = <String>{};
  List<String> fetchedExternalSubtitles = [];
  String? trailerYoutubeId;

  Map<int, List<EpisodeEntry>> episodesBySeason = {};
  int selectedSeason = 1;
  EpisodeEntry? selectedEpisode;
  String? _resolvedTmdbSeriesId;
  bool _tmdbSimilarStarted = false;
  final Set<int> _fetchedTmdbSeasons = {};
  Map<String, FloxWatchHistoryItem> _episodeWatchHistory = {};
  String _nextEpisodeAirDate = '';
  String _nextEpisodeLabel = '';

  List<ResolvedStreamOption> resolvedStreams = [];
  ResolvedStreamOption? pinnedStream;
  String? _resolvedImdbId;
  int _streamQueryToken = 0;
  bool _hasStartedInitialStreamQuery = false;
  final ValueNotifier<List<ResolvedStreamOption>> _streamsNotifier =
      ValueNotifier<List<ResolvedStreamOption>>([]);
  final ValueNotifier<bool> _streamsLoadingNotifier =
      ValueNotifier<bool>(false);
  final ValueNotifier<String> _streamStatusNotifier = ValueNotifier<String>('');
  final ValueNotifier<String> _diagnosticTraceNotifier =
      ValueNotifier<String>('');
  final ValueNotifier<List<FloxProviderSourceStatus>> _providerStatusesNotifier =
      ValueNotifier<List<FloxProviderSourceStatus>>([]);

  bool get _canAccessRestricted => _activeProfile?.canAccessAdultGenres ?? false;

  String get _watchlistId {
    final media = widget.mediaId.trim().split(':').first.trim();
    if (media.isNotEmpty) return media;
    return (_resolvedImdbId ?? '').trim();
  }

  String get _watchlistMediaType =>
      FloxWatchlistItem.normalizeMediaType(widget.mediaType);

  String _extractWatchlistYear() {
    if (releaseYearText.trim().isNotEmpty) return releaseYearText.trim();
    final match = RegExp(r'\b(19|20)\d{2}\b').firstMatch(metaLine);
    return match?.group(0) ?? '';
  }

  void _syncWatchlistState() {
    if (!mounted) return;
    final id = _watchlistId;
    final next = id.isNotEmpty &&
        FloxWatchlistRepository.instance.contains(id, _watchlistMediaType);
    if (next != isInWatchlist) {
      setState(() => isInWatchlist = next);
    }
  }

  @override
  void initState() {
    super.initState();
    title = widget.initialTitle;
    metaLine = widget.initialMeta;
    synopsis = widget.initialSynopsis;
    backdropUrl = widget.initialBackdropUrl;
    rating = widget.initialRating;
    final directImdb =
        FloxPlaybackProviderService.normalizeValidImdbId(widget.mediaId);
    if (directImdb != null) {
      _resolvedImdbId = directImdb;
    }
    if (directImdb != null && FloxSettingsStore.fetchClearLogos) {
      clearLogoUrl =
          'https://images.metahub.space/logo/medium/$directImdb/img';
    }
    maturityRating = _inferMaturityRating(
      rawCertification: '',
      genres: const [],
      isSeries: FloxPlaybackProviderService.normalizeMediaType(widget.mediaType) ==
          'series',
      text: '$title $synopsis $metaLine',
    );
    isInWatchlist = _watchlistId.isNotEmpty &&
        FloxWatchlistRepository.instance
            .contains(_watchlistId, _watchlistMediaType);
    FloxWatchlistRepository.instance.addListener(_syncWatchlistState);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (_isDisposed || !mounted) return;
      if (widget.openStreamsOnLoad) {
        openChooseSourceScreen();
      } else {
        safeRequestFocus(
          _primaryPlayFocusNode,
          isMounted: () => !_isDisposed && mounted,
        );
      }
      if (!FloxWatchlistRepository.instance.isLoaded) {
        unawaited(FloxWatchlistRepository.instance.load());
      }
      unawaited(_loadResumeContext());
      unawaited(_initProfileAndContent());
      _scheduleBackgroundTrailer();
    });
  }

  Future<void> _initProfileAndContent() async {
    final profile = await FloxProfileStorage.getActiveProfile();
    if (mounted) {
      setState(() => _activeProfile = profile);
    }
    unawaited(_loadEpisodeWatchHistory());
    unawaited(_loadFavoriteAndWatchedState());
    await loadFullMetadataAndAddonStreams();
  }

  Future<void> _loadFavoriteAndWatchedState() async {
    final id = _watchlistId.isNotEmpty ? _watchlistId : widget.mediaId.trim();
    if (id.isEmpty) return;
    try {
      final favIds = await FloxIptvDatabase.instance
          .getFavoriteIds(_watchlistMediaType);
      final hist = await FloxIptvDatabase.instance.getWatchHistory(id);
      if (!mounted) return;
      setState(() {
        _isFavorite = favIds.contains(id);
        _isWatched = hist?.watched ?? false;
      });
    } catch (_) {}
  }

  Future<void> _toggleFavorite() async {
    final id = _watchlistId.isNotEmpty ? _watchlistId : widget.mediaId.trim();
    if (id.isEmpty) return;
    final added = await FloxIptvDatabase.instance.toggleFavorite(
      itemId: id,
      kind: _watchlistMediaType,
      name: title,
      logo: backdropUrl,
    );
    if (!mounted) return;
    setState(() => _isFavorite = added);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E293B),
        content: Text(
          added
              ? 'Added "$title" to Favorites'
              : 'Removed "$title" from Favorites',
        ),
      ),
    );
  }

  Future<void> _toggleWatched() async {
    final id = _watchlistId.isNotEmpty ? _watchlistId : widget.mediaId.trim();
    if (id.isEmpty) return;
    final nextWatched = !_isWatched;
    await FloxIptvDatabase.instance.upsertWatchHistory(
      itemId: id,
      kind: _watchlistMediaType,
      title: title,
      poster: backdropUrl,
      positionMs: nextWatched ? 1 : 0,
      durationMs: 1,
      watched: nextWatched,
    );
    if (!mounted) return;
    setState(() => _isWatched = nextWatched);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF1E293B),
        content: Text(
          nextWatched
              ? 'Marked "$title" as watched'
              : 'Marked "$title" as unwatched',
        ),
      ),
    );
  }

  Future<void> _loadEpisodeWatchHistory() async {
    try {
      final hist = await FloxIptvDatabase.instance
          .getWatchHistoryForParent(widget.mediaId);
      if (!mounted) return;
      final byEp = <String, FloxWatchHistoryItem>{};
      for (final item in hist.values) {
        if (item.seasonNum > 0 && item.episodeNum > 0) {
          byEp['${item.seasonNum}:${item.episodeNum}'] = item;
        }
        byEp[item.itemId] = item;
      }
      setState(() => _episodeWatchHistory = byEp);
    } catch (_) {}
  }

  Future<void> _fetchTmdbSeasonEpisodes(int seasonNumber) async {
    final tmdbId = _resolvedTmdbSeriesId;
    if (tmdbId == null ||
        tmdbId.isEmpty ||
        seasonNumber <= 0 ||
        _fetchedTmdbSeasons.contains(seasonNumber)) {
      return;
    }
    final apiKey = FloxSettingsStore.tmdbApiKey.trim();
    if (apiKey.isEmpty) return;
    _fetchedTmdbSeasons.add(seasonNumber);

    try {
      final req = FloxIptvIngestionService.buildTmdbRequest(
        '/3/tv/$tmdbId/season/$seasonNumber',
        queryParameters: const {'language': 'en-US'},
        apiKeyOrToken: apiKey,
      );
      final res = await FloxIptvIngestionService.resilientGet(
        req.uri.toString(),
        extraHeaders: req.headers,
        timeout: const Duration(seconds: 6),
      );
      if (res.statusCode != 200) return;
      final dec = jsonDecode(res.body);
      if (dec is! Map<String, dynamic>) return;
      final rawEps = dec['episodes'];
      if (rawEps is! List || rawEps.isEmpty) return;

      final existingList =
          List<EpisodeEntry>.from(episodesBySeason[seasonNumber] ?? const []);
      final byEpNum = <int, EpisodeEntry>{
        for (final ep in existingList) ep.episode: ep,
      };

      for (final raw in rawEps) {
        if (raw is! Map) continue;
        final epNum = (raw['episode_number'] as num?)?.toInt() ?? 0;
        if (epNum <= 0) continue;
        final stillPath = (raw['still_path'] ?? '').toString().trim();
        final stillUrl = stillPath.isNotEmpty
            ? FloxPosterArtwork.normalizeImageUrl(stillPath, preferW500: true)
            : '';
        final epTitle = (raw['name'] ?? '').toString().trim();
        final epOverview = (raw['overview'] ?? '').toString().trim();
        final airDate = (raw['air_date'] ?? '').toString().trim();

        final prev = byEpNum[epNum];
        if (prev != null) {
          byEpNum[epNum] = EpisodeEntry(
            id: prev.id,
            season: seasonNumber,
            episode: epNum,
            title: prev.title.isNotEmpty && !prev.title.startsWith('Episode ')
                ? prev.title
                : (epTitle.isNotEmpty ? epTitle : prev.title),
            overview: prev.overview.isNotEmpty ? prev.overview : epOverview,
            thumbnail: stillUrl.isNotEmpty ? stillUrl : prev.thumbnail,
            released: prev.released.isNotEmpty ? prev.released : airDate,
          );
        } else {
          byEpNum[epNum] = EpisodeEntry(
            id: '${widget.mediaId}:$seasonNumber:$epNum',
            season: seasonNumber,
            episode: epNum,
            title: epTitle.isNotEmpty ? epTitle : 'Episode $epNum',
            overview: epOverview,
            thumbnail: stillUrl,
            released: airDate,
          );
        }
      }

      final updated = byEpNum.values.toList()
        ..sort((a, b) => a.episode.compareTo(b.episode));
      if (!mounted || updated.isEmpty) return;
      setState(() {
        episodesBySeason[seasonNumber] = updated;
        if (selectedSeason == seasonNumber && selectedEpisode == null) {
          selectedEpisode = updated.first;
        } else if (selectedSeason == seasonNumber && selectedEpisode != null) {
          selectedEpisode = updated.firstWhere(
            (e) => e.episode == selectedEpisode!.episode,
            orElse: () => updated.first,
          );
        }
      });
    } catch (_) {}
  }

  Widget _buildEpisodeStillFallback(String epLabel) {
    return Stack(
      fit: StackFit.expand,
      children: [
        if (backdropUrl.isNotEmpty)
          Image.network(
            backdropUrl,
            fit: BoxFit.cover,
            cacheWidth: 480,
            filterQuality: FilterQuality.low,
            webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
            errorBuilder: (_, _, _) => Container(color: const Color(0xFF1A2233)),
          )
        else
          Container(color: const Color(0xFF1A2233)),
        Container(
          color: const Color(0x99090B10),
          alignment: Alignment.center,
          child: Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
            decoration: BoxDecoration(
              color: const Color(0xCC090B10),
              borderRadius: BorderRadius.circular(7),
              border: Border.all(color: Colors.white24),
            ),
            child: Text(
              epLabel,
              style: const TextStyle(
                color: Colors.white,
                fontSize: 12,
                fontWeight: FontWeight.w800,
                letterSpacing: 0.6,
              ),
            ),
          ),
        ),
      ],
    );
  }

  Future<void> _loadResumeContext() async {
    final normalizedType =
        FloxPlaybackProviderService.normalizeMediaType(widget.mediaType);
    FloxPlaybackContextRecord? rec;
    if (normalizedType == 'series') {
      rec = await FloxPlaybackContextStore.instance
          .getLatestForSeries(widget.mediaId);
    } else {
      rec = await FloxPlaybackContextStore.instance.getRecord(widget.mediaId);
    }
    if (!mounted) return;
    if (rec != null && rec.isResumable) {
      setState(() => _resumeRecord = rec);
    }
  }

  void _scheduleBackgroundTrailer() {
    if (kIsWeb ||
        _isDisposed ||
        !FloxExtendedSettingsStore.playTrailerBehindDetailsArtwork ||
        _bgTrailerStopped ||
        _bgTrailerDelayTimer != null) {
      return;
    }
    _bgTrailerDelayTimer = Timer(const Duration(milliseconds: 1500), () {
      _bgTrailerDelayTimer = null;
      if (_isDisposed || !mounted || _bgTrailerStopped) return;
      unawaited(_startBackgroundTrailer());
    });
  }

  Future<void> _startBackgroundTrailer() async {
    if (!mounted ||
        kIsWeb ||
        _bgTrailerStopped ||
        !FloxExtendedSettingsStore.playTrailerBehindDetailsArtwork ||
        _bgTrailerCtrl != null ||
        _bgTrailerStarting) {
      return;
    }
    _bgTrailerStarting = true;
    try {
      final isTv =
          FloxPlaybackProviderService.normalizeMediaType(widget.mediaType) ==
              'series';
      final key = await FloxTrailerService.instance.resolveTrailerKey(
        mediaId: widget.mediaId,
        isTv: isTv,
        knownYoutubeId: trailerYoutubeId,
      );
      if (key == null || key.isEmpty || !mounted || _bgTrailerStopped) return;
      final url = await FloxTrailerService.instance.resolveDirectStreamUrl(
        key,
        timeout: const Duration(seconds: 6),
        allowVideoOnly: true,
      );
      if (url == null || url.isEmpty || !mounted || _bgTrailerStopped) return;

      final ctrl = VideoPlayerController.networkUrl(
        Uri.parse(url),
        httpHeaders: const {
          'User-Agent':
              'Mozilla/5.0 (Linux; Android 11; AFTMM) AppleWebKit/537.36 Chrome/120 Mobile Safari/537.36',
        },
        videoPlayerOptions: VideoPlayerOptions(mixWithOthers: true),
      );
      _bgTrailerCtrl = ctrl;
      await ctrl.initialize().timeout(const Duration(seconds: 8));
      if (!mounted || _bgTrailerStopped || _bgTrailerCtrl != ctrl) {
        await ctrl.dispose();
        return;
      }
      await ctrl.setLooping(true);
      await ctrl.setVolume(_bgTrailerMuted ? 0.0 : 0.9);
      await ctrl.play();
      if (!mounted || _bgTrailerStopped) return;
      setState(() => _bgTrailerReady = true);
    } catch (_) {
      // Fail silently to the static backdrop artwork on auto-preview errors.
      await _stopBackgroundTrailer(preventRestart: false);
    } finally {
      _bgTrailerStarting = false;
    }
  }

  Future<void> _stopBackgroundTrailer({bool preventRestart = true}) async {
    _bgTrailerDelayTimer?.cancel();
    _bgTrailerDelayTimer = null;
    if (preventRestart) _bgTrailerStopped = true;
    final ctrl = _bgTrailerCtrl;
    _bgTrailerCtrl = null;
    if (mounted && _bgTrailerReady) {
      setState(() => _bgTrailerReady = false);
    } else {
      _bgTrailerReady = false;
    }
    if (ctrl != null) {
      try {
        await ctrl.pause();
      } catch (_) {}
      try {
        await ctrl.dispose();
      } catch (_) {}
    }
  }

  Future<void> _launchContinueWatching({
    FloxPlaybackContextRecord? record,
    EpisodeEntry? targetEpisode,
  }) async {
    await _stopBackgroundTrailer();
    if (!mounted) return;
    final normalizedType =
        FloxPlaybackProviderService.normalizeMediaType(widget.mediaType);
    final rec = record ?? _resumeRecord;
    final startPos = (rec != null && rec.isResumable)
        ? Duration(milliseconds: rec.positionMs)
        : null;

    if (rec != null &&
        rec.lastStreamUrl.trim().startsWith('http') &&
        rec.isResumable) {
      final epSuffix = targetEpisode != null
          ? ' • S${targetEpisode.season}E${targetEpisode.episode}: ${targetEpisode.title}'
          : (rec.seasonNum > 0
              ? ' • S${rec.seasonNum}E${rec.episodeNum}'
              : '');
      final epQueue = <FloxPlayerEpisodeItem>[];
      int initEpIdx = 0;
      if (normalizedType == 'series' && episodesBySeason.isNotEmpty) {
        final sortedSeasons = episodesBySeason.keys.toList()..sort();
        for (final sNum in sortedSeasons) {
          final eps = List<EpisodeEntry>.from(episodesBySeason[sNum] ?? const [])
            ..sort((a, b) => a.episode.compareTo(b.episode));
          for (final ep in eps) {
            if ((targetEpisode != null &&
                    ep.season == targetEpisode.season &&
                    ep.episode == targetEpisode.episode) ||
                (targetEpisode == null &&
                    ep.season == rec.seasonNum &&
                    ep.episode == rec.episodeNum)) {
              initEpIdx = epQueue.length;
            }
            epQueue.add(
              FloxPlayerEpisodeItem(
                historyId: ep.id,
                title: '$title • S${ep.season}E${ep.episode}: ${ep.title}',
                streamUrl: '',
                seasonNum: ep.season,
                episodeNum: ep.episode,
              ),
            );
          }
        }
      }
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (_) => FloxPlayerScreen(
            title: '$title$epSuffix',
            subtitle: rec.lastStreamTitle.isNotEmpty
                ? rec.lastStreamTitle
                : rec.lastStreamProviderId,
            streamUrl: rec.lastStreamUrl,
            mediaId: targetEpisode?.id ??
                (rec.itemId.isNotEmpty ? rec.itemId : widget.mediaId),
            imdbId: _resolvedImdbId ?? '',
            mediaType: normalizedType,
            historyId: targetEpisode?.id ?? rec.itemId,
            historyParentId: widget.mediaId,
            seasonNumber: targetEpisode?.season ?? rec.seasonNum,
            episodeNumber: targetEpisode?.episode ?? rec.episodeNum,
            posterUrl: backdropUrl,
            initialPosition: startPos,
            episodeQueue: epQueue,
            initialQueueIndex: initEpIdx,
            initialProviderId: rec.lastStreamProviderId,
            initialQuality: rec.lastStreamQuality,
            initialAudioLang: rec.lastAudioTrackLang,
            initialAudioIndex: rec.lastAudioTrackIndex,
            initialSubtitleLang: rec.lastSubtitleLang,
            initialSubtitleEnabled: rec.lastSubtitleEnabled,
            initialFilterSnapshot: rec.lastFilterSnapshot,
          ),
        ),
      );
      if (mounted) unawaited(_loadResumeContext());
      return;
    }

    await _handleSmartPlayback(preferred: pinnedStream);
    if (mounted) unawaited(_loadResumeContext());
  }

  @override
  void dispose() {
    _isDisposed = true;
    _bgTrailerStopped = true;
    _bgTrailerDelayTimer?.cancel();
    _bgTrailerDelayTimer = null;
    final bgCtrl = _bgTrailerCtrl;
    _bgTrailerCtrl = null;
    if (bgCtrl != null) {
      unawaited(bgCtrl.dispose());
    }
    FloxWatchlistRepository.instance.removeListener(_syncWatchlistState);
    _backFocusNode.dispose();
    _primaryPlayFocusNode.dispose();
    _focusedEpisodeNotifier.dispose();
    _streamsNotifier.dispose();
    _streamsLoadingNotifier.dispose();
    _streamStatusNotifier.dispose();
    _diagnosticTraceNotifier.dispose();
    _providerStatusesNotifier.dispose();
    scrollController.dispose();
    super.dispose();
  }

  String _buildSafeUrl(String sub, String domain, String path) =>
      'https://$sub.$domain$path';

  Uri _proxiedUri(String rawUrl) => FloxIptvIngestionService.proxiedUri(rawUrl);

  bool _isRestrictedText(String text) {
    final lower = text.toLowerCase();
    return lower.contains('erotic') ||
        lower.contains('adult') ||
        lower.contains('xxx') ||
        lower.contains('nsfw') ||
        lower.contains('nc-17');
  }

  String _inferMaturityRating({
    required String rawCertification,
    required List<String> genres,
    required bool isSeries,
    required String text,
  }) {
    final cert = rawCertification.trim().toUpperCase();
    if (cert.contains('TV-MA')) return 'TV-MA';
    if (cert.contains('TV-14')) return 'TV-14';
    if (cert.contains('TV-PG')) return 'TV-PG';
    if (cert.contains('TV-G')) return 'TV-G';
    if (cert.contains('NC-17')) return 'NC-17';
    if (cert == 'R' || cert.startsWith('R ') || cert.contains('(R)')) return 'R';
    if (cert.contains('PG-13')) return 'PG-13';
    if (cert == 'PG' || cert.startsWith('PG ') || cert.contains('(PG)')) {
      return 'PG';
    }
    if (cert == 'G' || cert.startsWith('G ') || cert.contains('(G)')) return 'G';

    final combined = '${genres.join(' ')} $text'.toLowerCase();
    if (combined.contains('erotic') ||
        combined.contains('adult') ||
        combined.contains('xxx')) {
      return isSeries ? 'TV-MA' : 'R';
    }
    if (combined.contains('animation') || combined.contains('family')) {
      return isSeries ? 'TV-PG' : 'PG';
    }
    if (combined.contains('horror') ||
        combined.contains('thriller') ||
        combined.contains('crime')) {
      return isSeries ? 'TV-MA' : 'R';
    }
    if (combined.contains('action') || combined.contains('sci-fi')) {
      return isSeries ? 'TV-14' : 'PG-13';
    }
    return 'NR';
  }

  List<StudioEntry> _buildFallbackStudios({
    required bool isSeries,
    required List<String> genres,
  }) {
    final primaryGenre = genres.isNotEmpty ? genres.first : null;
    return [
      StudioEntry(
        name: isSeries ? 'Episodic Network Feed' : 'Feature Production Unit',
      ),
      if (primaryGenre != null)
        StudioEntry(
          name: '$primaryGenre Slate',
        ),
      const StudioEntry(
        name: 'Cinemeta / Addon Index',
      ),
    ];
  }

  List<WatchProviderEntry> _buildFallbackWatchProviders({
    required String regionCode,
    required int streamCount,
  }) {
    return [
      WatchProviderEntry(
        providerName: 'OmiaTV Addons',
        logoUrl: '',
        category: streamCount > 0 ? '$streamCount Streams Ready' : 'Addon Resolver',
      ),
      WatchProviderEntry(
        providerName: 'Region $regionCode Guide',
        logoUrl: '',
        category: 'Subscription / VOD',
      ),
      const WatchProviderEntry(
        providerName: 'Direct / Debrid',
        logoUrl: '',
        category: 'Instant Playback',
      ),
    ];
  }

  List<ReviewSnippetEntry> _buildFallbackReviewCards({
    required String currentTitle,
    required String imdbScore,
    required String maturity,
    required List<String> genres,
  }) {
    final scoreNum = double.tryParse(imdbScore);
    final criticBadge = scoreNum != null
        ? (scoreNum >= 7.5
            ? 'FRESH CRITICS'
            : scoreNum >= 5.5
                ? 'MIXED RECEPTION'
                : 'LOW CRITIC SCORE')
        : 'CRITIC NOTES';
    final viewerBadge = scoreNum != null
        ? '${(scoreNum * 10).clamp(10, 99).toStringAsFixed(0)}% AUDIENCE'
        : 'VIEWER TAKE';

    final genreSummary =
        genres.isNotEmpty ? genres.take(2).join(' & ') : 'feature';

    return [
      ReviewSnippetEntry(
        sourceLabel: 'Critic Consensus',
        author: 'Film & TV Desk',
        badge: criticBadge,
        quote: scoreNum != null
            ? '$currentTitle holds a $imdbScore/10 rating ($maturity) with notable pacing and visual craft within its $genreSummary blend.'
            : 'Critical coverage for $currentTitle highlights its $genreSummary premise and $maturity classification.',
      ),
      ReviewSnippetEntry(
        sourceLabel: 'Viewer Reception',
        author: 'OmiaTV Community',
        badge: viewerBadge,
        quote: scoreNum != null
            ? 'Viewers rate $currentTitle at $imdbScore/10, frequently pointing to its atmosphere, cast chemistry, and rewatch value.'
            : 'Audience reactions focus on story engagement and playback clarity across living-room screens.',
      ),
    ];
  }

  Future<void> _enrichWithTmdb({
    required String imdbId,
    required bool isSeries,
  }) async {
    final apiKey = FloxSettingsStore.tmdbApiKey.trim();
    final normalizedNumeric =
        FloxPlaybackProviderService.normalizeNumericTmdbId(imdbId);
    final directTmdbNumeric = normalizedNumeric != null;
    if (apiKey.isEmpty || (!imdbId.startsWith('tt') && !directTmdbNumeric)) {
      return;
    }

    try {
      final tmdbType = isSeries ? 'tv' : 'movie';
      String tmdbId = directTmdbNumeric ? normalizedNumeric : '';
      if (tmdbId.isEmpty) {
        final findReq = FloxIptvIngestionService.buildTmdbRequest(
          '/3/find/$imdbId',
          queryParameters: const {'external_source': 'imdb_id'},
          apiKeyOrToken: apiKey,
        );
        final findRes = await FloxIptvIngestionService.resilientGet(
          findReq.uri.toString(),
          extraHeaders: findReq.headers,
          timeout: const Duration(seconds: 5),
        );
        if (findRes.statusCode != 200) return;

        final findJson =
            await compute(_decodeDetailsJsonInIsolate, findRes.body);
        if (_isDisposed || !mounted) return;
        final bucketKey = isSeries ? 'tv_results' : 'movie_results';
        final results = (findJson[bucketKey] as List?) ?? [];
        if (results.isEmpty || results.first is! Map) return;

        tmdbId = (results.first as Map)['id']?.toString() ?? '';
        if (tmdbId.isEmpty) return;
      }

      final detailReq = FloxIptvIngestionService.buildTmdbRequest(
        '/3/$tmdbType/$tmdbId',
        queryParameters: {
          'append_to_response': isSeries
              ? 'external_ids,credits,videos,reviews,watch/providers,content_ratings'
              : 'external_ids,credits,videos,reviews,watch/providers,release_dates',
        },
        apiKeyOrToken: apiKey,
      );
      final detailRes = await FloxIptvIngestionService.resilientGet(
        detailReq.uri.toString(),
        extraHeaders: detailReq.headers,
        timeout: const Duration(seconds: 6),
      );
      if (detailRes.statusCode != 200) return;

      final detail = await compute(_decodeDetailsJsonInIsolate, detailRes.body);
      if (_isDisposed || !mounted || detail.isEmpty) return;

      final tmdbExtImdb = FloxPlaybackProviderService.normalizeValidImdbId(
        (detail['external_ids'] is Map
                ? detail['external_ids']['imdb_id']
                : detail['imdb_id'])
            ?.toString(),
      );
      if (tmdbExtImdb != null) {
        _resolvedImdbId ??= tmdbExtImdb;
        unawaited(
          FloxPlaybackProviderService.cacheTmdbToImdbMapping(
            mediaType: isSeries ? 'series' : 'movie',
            tmdbId: tmdbId,
            imdbId: tmdbExtImdb,
          ),
        );
      }

      final parsedCreators = <String>[];
      final rawCreatedBy = (detail['created_by'] as List?) ?? [];
      for (final c in rawCreatedBy) {
        if (c is Map) {
          final cName = (c['name'] ?? '').toString().trim();
          if (cName.isNotEmpty && !parsedCreators.contains(cName)) {
            parsedCreators.add(cName);
          }
        }
      }

      final parsedCountries = <String>[];
      final rawCountries = (detail['production_countries'] as List?) ?? [];
      for (final co in rawCountries) {
        if (co is Map) {
          final coName = (co['name'] ?? co['iso_3166_1'] ?? '').toString().trim();
          if (coName.isNotEmpty && !parsedCountries.contains(coName)) {
            parsedCountries.add(coName);
          }
        }
      }

      final parsedLanguages = <String>[];
      final rawSpoken = (detail['spoken_languages'] as List?) ?? [];
      for (final sp in rawSpoken) {
        if (sp is Map) {
          final lName =
              (sp['english_name'] ?? sp['name'] ?? '').toString().trim();
          if (lName.isNotEmpty && !parsedLanguages.contains(lName)) {
            parsedLanguages.add(lName);
          }
        }
      }

      final networks = (detail['networks'] as List?) ?? [];
      final companies = (detail['production_companies'] as List?) ?? [];
      final parsedStudios = <StudioEntry>[];
      final seenStudioNames = <String>{};
      void addStudioMap(dynamic raw, {required bool isNetwork}) {
        if (raw is! Map) return;
        final cName = (raw['name'] ?? '').toString().trim();
        if (cName.isEmpty) return;
        final key = cName.toLowerCase();
        if (!seenStudioNames.add(key)) return;
        final logoPath = (raw['logo_path'] ?? '').toString().trim();
        final normLogo = logoPath.isNotEmpty
            ? FloxPosterArtwork.normalizeImageUrl(logoPath, isAvatar: true)
            : '';
        parsedStudios.add(
          StudioEntry(
            tmdbId: (raw['id'] as num?)?.toInt(),
            isNetwork: isNetwork,
            name: cName,
            logoUrl: normLogo.isNotEmpty ? normLogo : null,
          ),
        );
      }

      for (final n in networks.take(4)) {
        addStudioMap(n, isNetwork: true);
      }
      for (final c in companies.take(6)) {
        addStudioMap(c, isNetwork: false);
      }

      final credits = (detail['credits'] as Map?) ?? {};
      final rawCast = (credits['cast'] as List?) ?? [];
      final rawCrew = (credits['crew'] as List?) ?? [];

      final tmdbCastCards = <CastCreditEntry>[];
      for (final dir in rawCrew.where((m) =>
          m is Map && (m['job'] ?? '').toString().toLowerCase() == 'director')) {
        final dMap = dir as Map;
        final dName = (dMap['name'] ?? '').toString().trim();
        if (dName.isEmpty) continue;
        final pPath = (dMap['profile_path'] ?? '').toString().trim();
        final avatarUrl = pPath.isNotEmpty
            ? FloxPosterArtwork.normalizeImageUrl(pPath, isAvatar: true)
            : '';
        tmdbCastCards.add(
          CastCreditEntry(
            tmdbPersonId: (dMap['id'] as num?)?.toInt(),
            name: dName,
            roleLabel: 'Director',
            isDirector: true,
            avatarUrl: avatarUrl.isNotEmpty ? avatarUrl : null,
          ),
        );
        if (tmdbCastCards.where((e) => e.isDirector).length >= 2) break;
      }

      final parsedWriters = <String>[];
      for (final cr in rawCrew) {
        if (cr is! Map) continue;
        final job = (cr['job'] ?? '').toString().toLowerCase();
        if (job == 'writer' || job == 'screenplay' || job == 'story') {
          final wName = (cr['name'] ?? '').toString().trim();
          if (wName.isNotEmpty && !parsedWriters.contains(wName)) {
            parsedWriters.add(wName);
          }
        }
      }

      for (final actor in rawCast.take(12)) {
        if (actor is! Map) continue;
        final aName = (actor['name'] ?? '').toString().trim();
        if (aName.isEmpty) continue;
        final character = (actor['character'] ?? '').toString().trim();
        final pPath = (actor['profile_path'] ?? '').toString().trim();
        final avatarUrl = pPath.isNotEmpty
            ? FloxPosterArtwork.normalizeImageUrl(pPath, isAvatar: true)
            : '';
        tmdbCastCards.add(
          CastCreditEntry(
            tmdbPersonId: (actor['id'] as num?)?.toInt(),
            name: aName,
            roleLabel: character.isNotEmpty
                ? character
                : (isSeries ? 'Series Cast' : 'Featured Cast'),
            isDirector: false,
            avatarUrl: avatarUrl.isNotEmpty ? avatarUrl : null,
          ),
        );
      }

      final reviewsObj = (detail['reviews'] as Map?) ?? {};
      final rawReviews = (reviewsObj['results'] as List?) ?? [];
      final parsedReviews = <ReviewSnippetEntry>[];
      for (final r in rawReviews.take(6)) {
        if (r is! Map) continue;
        final author =
            (r['author'] ?? r['author_details']?['username'] ?? 'TMDB Reviewer')
                .toString()
                .trim();
        final content = (r['content'] ?? '')
            .toString()
            .replaceAll(RegExp(r'\s+'), ' ')
            .trim();
        if (content.isEmpty) continue;
        final userRating = r['author_details']?['rating'];
        final badge =
            userRating != null ? '★ $userRating / 10' : 'TMDB REVIEW';
        parsedReviews.add(
          ReviewSnippetEntry(
            sourceLabel: 'Viewer Review',
            author: author.isEmpty ? 'TMDB Reviewer' : author,
            badge: badge,
            quote: content,
          ),
        );
      }

      final providersRoot =
          (detail['watch/providers']?['results'] as Map?) ?? {};
      final regionCode = FloxSettingsStore.watchRegion.toUpperCase();
      final regionBlock = (providersRoot[regionCode] ??
          providersRoot['US'] ??
          providersRoot.values.firstOrNull) as Map?;

      final parsedWatchProviders = <WatchProviderEntry>[];
      if (regionBlock != null) {
        void addGroup(String key, String catLabel) {
          final arr = (regionBlock[key] as List?) ?? [];
          for (final p in arr) {
            if (p is! Map) continue;
            final pName = (p['provider_name'] ?? '').toString().trim();
            final logo = (p['logo_path'] ?? '').toString().trim();
            if (pName.isEmpty || logo.isEmpty) continue;
            final normLogo =
                FloxPosterArtwork.normalizeImageUrl(logo, isAvatar: true);
            if (normLogo.isNotEmpty &&
                !parsedWatchProviders
                    .any((existing) => existing.providerName == pName)) {
              parsedWatchProviders.add(
                WatchProviderEntry(
                  providerName: pName,
                  logoUrl: normLogo,
                  category: catLabel,
                ),
              );
            }
          }
        }

        addGroup('flatrate', 'Subscription');
        addGroup('ads', 'With Ads');
        addGroup('free', 'Free');
        addGroup('rent', 'Rent');
        addGroup('buy', 'Buy');
      }

      String? tmdbTrailerKey;
      final videosObj = (detail['videos'] as Map?) ?? {};
      final videoList = (videosObj['results'] as List?) ?? [];
      for (final v in videoList) {
        if (v is! Map) continue;
        if ((v['site'] ?? '').toString().toLowerCase() == 'youtube') {
          final vType = (v['type'] ?? '').toString().toLowerCase();
          if (vType.contains('trailer') || vType.contains('teaser')) {
            tmdbTrailerKey = (v['key'] ?? '').toString().trim();
            break;
          }
        }
      }

      final tmdbBackdrop = (detail['backdrop_path'] ?? '').toString().trim();
      final lang = (detail['original_language'] ?? '').toString().toUpperCase();
      final status = (detail['status'] ?? '').toString().trim();

      final sourceGenreIds = <int>[];
      final rawDetailGenres = detail['genres'];
      if (rawDetailGenres is List) {
        for (final g in rawDetailGenres) {
          if (g is Map) {
            final gid = (g['id'] as num?)?.toInt();
            if (gid != null && gid > 0) sourceGenreIds.add(gid);
          }
        }
      }
      final rawDate =
          (detail[isSeries ? 'first_air_date' : 'release_date'] ?? '')
              .toString()
              .trim();
      final sourceYear =
          rawDate.length >= 4 ? (int.tryParse(rawDate.substring(0, 4)) ?? 0) : 0;
      String? tmdbCert;
      final certPayload = isSeries
          ? detail['content_ratings']
          : detail['release_dates'];
      if (certPayload is Map<String, dynamic>) {
        tmdbCert = isSeries
            ? FloxContentRatingService.parseTvContentRatings(certPayload)
            : FloxContentRatingService.parseMovieReleaseDates(certPayload);
      } else if (certPayload is Map) {
        final casted = Map<String, dynamic>.from(certPayload);
        tmdbCert = isSeries
            ? FloxContentRatingService.parseTvContentRatings(casted)
            : FloxContentRatingService.parseMovieReleaseDates(casted);
      }

      if (!mounted) return;
      setState(() {
        if (tmdbCastCards.isNotEmpty) {
          castAndDirectorCards = tmdbCastCards;
        }
        if (parsedStudios.isNotEmpty) {
          studioEntries = parsedStudios;
        }
        if (parsedWatchProviders.isNotEmpty) {
          watchProviders = parsedWatchProviders;
        }
        if (parsedReviews.isNotEmpty) {
          reviewCards = parsedReviews;
        }
        if ((trailerYoutubeId == null || trailerYoutubeId!.isEmpty) &&
            tmdbTrailerKey != null &&
            tmdbTrailerKey.isNotEmpty) {
          trailerYoutubeId = tmdbTrailerKey;
          unawaited(
            FloxTrailerService.instance.prewarm(
              mediaId: widget.mediaId,
              isTv: isSeries,
              knownYoutubeId: tmdbTrailerKey,
            ),
          );
          _scheduleBackgroundTrailer();
        }
        if (backdropUrl.isEmpty && tmdbBackdrop.isNotEmpty) {
          backdropUrl = FloxPosterArtwork.normalizeImageUrl(
            tmdbBackdrop,
            isBackdrop: true,
          );
        }
        if (lang.isNotEmpty) originalLanguage = lang;
        if (tmdbCert != null && tmdbCert.isNotEmpty) {
          maturityRating = tmdbCert;
        }
        if (parsedCountries.isNotEmpty) {
          productionCountriesText = parsedCountries.take(3).join(', ');
        }
        if (parsedLanguages.isNotEmpty) {
          spokenLanguagesText = parsedLanguages.take(3).join(', ');
        }
        if (parsedCreators.isNotEmpty) creatorsList = parsedCreators;
        if (status.isNotEmpty) productionStatus = status;
        if (parsedWriters.isNotEmpty) writersList = parsedWriters;
        if (isSeries) {
          _resolvedTmdbSeriesId = tmdbId;
          final nextEp = detail['next_episode_to_air'];
          if (nextEp is Map) {
            final nSeason = (nextEp['season_number'] as num?)?.toInt() ?? 0;
            final nEp = (nextEp['episode_number'] as num?)?.toInt() ?? 0;
            final nAir = (nextEp['air_date'] ?? '').toString().trim();
            if (nAir.isNotEmpty && _isFutureAirDate(nAir)) {
              _nextEpisodeAirDate = nAir;
              _nextEpisodeLabel = nSeason > 0 && nEp > 0
                  ? 'S${nSeason.toString().padLeft(2, '0')}E${nEp.toString().padLeft(2, '0')}'
                  : 'Upcoming';
            }
          }
          final rawSeasons = detail['seasons'];
          if (episodesBySeason.isEmpty && rawSeasons is List) {
            for (final rs in rawSeasons) {
              if (rs is! Map) continue;
              final sNum = (rs['season_number'] as num?)?.toInt() ?? 0;
              if (sNum > 0) {
                episodesBySeason.putIfAbsent(sNum, () => <EpisodeEntry>[]);
              }
            }
            if (episodesBySeason.isNotEmpty &&
                !episodesBySeason.containsKey(selectedSeason)) {
              selectedSeason = episodesBySeason.keys.first;
            }
          }
        }
      });
      if (isSeries) {
        unawaited(_fetchTmdbSeasonEpisodes(selectedSeason));
      }
      _tmdbSimilarStarted = true;
      unawaited(
        _loadSimilarTitlesFromTmdb(
          tmdbId: tmdbId,
          isSeries: isSeries,
          sourceGenreIds: sourceGenreIds,
          sourceLanguage: lang.toLowerCase(),
          sourceYear: sourceYear,
          sourceCertification: tmdbCert ?? maturityRating,
        ),
      );
    } catch (_) {}
  }

  Future<void> _enrichFromImdbPages(String imdbId) async {
    if (!imdbId.startsWith('tt') || _isDisposed || !mounted) return;
    try {
      final prefs = await SharedPreferences.getInstance();
      final cachedRaw = prefs.getString('flox_pg_cache_$imdbId');
      if (cachedRaw != null && cachedRaw.isNotEmpty) {
        final decoded = jsonDecode(cachedRaw);
        if (decoded is List && decoded.isNotEmpty && mounted) {
          final cachedItems = decoded
              .whereType<Map>()
              .map((m) => _ParentGuideItem.fromJson(Map<String, dynamic>.from(m)))
              .toList();
          if (cachedItems.isNotEmpty) {
            setState(() => _imdbParentsGuide = cachedItems);
          }
        }
      }
    } catch (_) {}

    const headers = {
      'Accept':
          'text/html,application/xhtml+xml,application/xml;q=0.9,*/*;q=0.8',
      'Accept-Language': 'en-US,en;q=0.9',
      'User-Agent':
          'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 Chrome/124.0.0.0 Safari/537.36',
    };

    Future<String> fetchHtml(String path) async {
      try {
        final res = await FloxIptvIngestionService.resilientGet(
          'https://www.imdb.com/title/$imdbId/$path',
          extraHeaders: headers,
          timeout: const Duration(seconds: 6),
        );
        if (res.statusCode == 200) {
          return utf8.decode(res.bodyBytes, allowMalformed: true);
        }
      } catch (_) {}
      return '';
    }

    final results = await Future.wait([
      fetchHtml('parentalguide'),
      fetchHtml('trivia'),
      fetchHtml('goofs'),
      fetchHtml('reviews'),
    ]);

    final parsedPayload = await compute(
      _parseImdbPagesInIsolate,
      <String, String>{
        'pg': results[0],
        'trivia': results[1],
        'goofs': results[2],
        'reviews': results[3],
      },
    );
    if (_isDisposed || !mounted) return;

    final rawPgList = (parsedPayload['pg'] as List?) ?? const [];
    final parsedPg = <_ParentGuideItem>[];
    for (final rawItem in rawPgList) {
      if (rawItem is! Map) continue;
      final category = (rawItem['category'] ?? '').toString();
      final level = (rawItem['level'] ?? 'Mild').toString();
      final voteText = (rawItem['voteSummary'] ?? '').toString();
      final snippets = ((rawItem['scenes'] as List?) ?? const [])
          .map((e) => e.toString())
          .toList();
      final estCue = _estimateAdvisoryWindow(category, level);
      parsedPg.add(
        _ParentGuideItem(
          category: category,
          level: level,
          voteSummary: voteText,
          whenWhere: estCue,
          scenes: snippets,
          details: snippets.isNotEmpty
              ? '${snippets.length} scene advisories documented on IMDb Parents Guide.'
              : (voteText.isNotEmpty
                  ? '$voteText on IMDb Parents Guide.'
                  : 'Rated $level on IMDb Parents Guide.'),
        ),
      );
    }

    if (parsedPg.isNotEmpty) {
      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString(
          'flox_pg_cache_$imdbId',
          jsonEncode(parsedPg.map((e) => e.toJson()).toList()),
        );
      } catch (_) {}
    }

    final rawDykList = (parsedPayload['dyk'] as List?) ?? const [];
    final parsedDyk = <_DidYouKnowCardData>[
      for (final m in rawDykList)
        if (m is Map)
          _DidYouKnowCardData(
            tag: (m['tag'] ?? '').toString(),
            body: (m['body'] ?? '').toString(),
          ),
    ];

    final rawRevList = (parsedPayload['reviews'] as List?) ?? const [];
    final parsedReviews = <ReviewSnippetEntry>[
      for (final m in rawRevList)
        if (m is Map)
          ReviewSnippetEntry(
            sourceLabel: 'IMDb Review',
            author: (m['author'] ?? 'IMDb User').toString(),
            badge: (m['badge'] ?? 'IMDb REVIEW').toString(),
            quote: (m['quote'] ?? '').toString(),
          ),
    ];

    if (_isDisposed || !mounted) return;
    if (parsedPg.isNotEmpty || parsedDyk.isNotEmpty || parsedReviews.isNotEmpty) {
      setState(() {
        if (parsedPg.isNotEmpty) _imdbParentsGuide = parsedPg;
        if (parsedDyk.isNotEmpty) _imdbDidYouKnow = parsedDyk;
        if (parsedReviews.isNotEmpty) {
          final merged = <ReviewSnippetEntry>[
            ...parsedReviews,
            ...reviewCards.where((r) => r.sourceLabel == 'Viewer Review'),
          ];
          reviewCards = merged;
        }
      });
    }
  }

  Future<String?> _resolveImdbId(String normalizedType) async {
    final existing =
        FloxPlaybackProviderService.normalizeValidImdbId(_resolvedImdbId);
    if (existing != null) {
      return existing;
    }
    final resolved = await FloxPlaybackProviderService.resolveImdbId(
      mediaId: widget.mediaId,
      title: title,
      mediaType: normalizedType,
      releaseYear: _resolveDisplayYear(),
      season: selectedEpisode?.season ??
          (normalizedType == 'series' ? selectedSeason : null),
      episode: selectedEpisode?.episode ??
          (normalizedType == 'series' ? 1 : null),
    );
    final validResolved =
        FloxPlaybackProviderService.normalizeValidImdbId(resolved);
    if (validResolved != null) {
      _resolvedImdbId = validResolved;
      return validResolved;
    }
    return null;
  }

  DateTime? _parseIsoDateOnly(String raw) {
    final m = RegExp(r'^(\d{4})-(\d{2})-(\d{2})').firstMatch(raw.trim());
    if (m == null) return null;
    final y = int.tryParse(m.group(1)!) ?? 0;
    final mo = int.tryParse(m.group(2)!) ?? 0;
    final d = int.tryParse(m.group(3)!) ?? 0;
    if (y <= 0 || mo < 1 || mo > 12 || d < 1 || d > 31) return null;
    return DateTime(y, mo, d);
  }

  bool _isFutureAirDate(String raw) {
    final dt = _parseIsoDateOnly(raw);
    if (dt == null) return false;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return dt.isAfter(today);
  }

  String _formatReleaseDate(String raw, {bool includeRelative = false}) {
    final dt = _parseIsoDateOnly(raw);
    if (dt == null) return raw.trim();
    const months = [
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
    final base = '${months[dt.month - 1]} ${dt.day}, ${dt.year}';
    if (!includeRelative) return base;
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final days = dt.difference(today).inDays;
    if (days == 1) return '$base (Tomorrow)';
    if (days > 1 && days <= 14) return '$base (in $days days)';
    return base;
  }

  Future<void> loadFullMetadataAndAddonStreams() async {
    final normalizedType =
        FloxPlaybackProviderService.normalizeMediaType(widget.mediaType);
    final effectiveImdb = await _resolveImdbId(normalizedType);
    final metaLookupId = effectiveImdb ?? widget.mediaId;

    // Kick off movie stream aggregation immediately in parallel with metadata
    // enrichment instead of blocking behind IMDb HTML scrapes and TMDB calls.
    if (normalizedType == 'movie' && !_hasStartedInitialStreamQuery) {
      unawaited(queryInstalledStreamAddons());
    }

    Future<void> enrichmentFuture = Future<void>.value();
    try {
      final metaUri = Uri.parse(
        _buildSafeUrl(
          'v3-cinemeta',
          'strem.io',
          '/meta/$normalizedType/$metaLookupId.json',
        ),
      );
      final res = await FloxIptvIngestionService.resilientGet(
        _proxiedUri(metaUri.toString()).toString(),
        retryOnAuthFailure: false,
        timeout: const Duration(seconds: 6),
      );

      if (res.statusCode == 200) {
        final decoded = await compute(_decodeDetailsJsonInIsolate, res.body);
        if (_isDisposed || !mounted) return;
        final metaObj = decoded['meta'] as Map<String, dynamic>?;

        if (metaObj != null) {
          final fetchedTitle = (metaObj['name'] ?? title).toString();
          final fetchedDesc = (metaObj['description'] ?? synopsis).toString();
          final fetchedBg = (metaObj['background'] ?? backdropUrl).toString();
          final fetchedRating = (metaObj['imdbRating'] ?? rating).toString();
          final runtime = (metaObj['runtime'] ?? '').toString();
          final year = (metaObj['releaseInfo'] ?? '').toString();
          final certRaw = (metaObj['certification'] ??
                  metaObj['rated'] ??
                  metaObj['mpaa'] ??
                  '')
              .toString();
          final parsedGenres = (metaObj['genres'] as List?)
                  ?.map((e) => e.toString())
                  .where((e) => e.isNotEmpty)
                  .toList() ??
              [];
          final genres = parsedGenres.take(3).join(' • ');
          final cast = (metaObj['cast'] as List?)
                  ?.take(8)
                  .map((e) => e.toString())
                  .toList() ??
              [];

          final directors = <String>[];
          if (metaObj['director'] is List) {
            for (final d in (metaObj['director'] as List)) {
              if (d != null && d.toString().trim().isNotEmpty) {
                directors.add(d.toString().trim());
              }
            }
          } else if (metaObj['director'] != null &&
              metaObj['director'].toString().trim().isNotEmpty) {
            directors.add(metaObj['director'].toString().trim());
          }

          final inferredCountry = (metaObj['country'] ?? '').toString().trim();
          final inferredLanguage = (metaObj['language'] ?? '').toString().trim();
          final parsedMetaWriters = <String>[];
          if (metaObj['writer'] is List) {
            for (final w in (metaObj['writer'] as List)) {
              final ws = w?.toString().trim() ?? '';
              if (ws.isNotEmpty) parsedMetaWriters.add(ws);
            }
          } else if (metaObj['writer'] != null &&
              metaObj['writer'].toString().trim().isNotEmpty) {
            parsedMetaWriters.add(metaObj['writer'].toString().trim());
          }

          final creditCards = <CastCreditEntry>[
            for (final dir in directors.take(2))
              CastCreditEntry(
                name: dir,
                roleLabel: 'Director',
                isDirector: true,
              ),
            for (int i = 0; i < cast.length; i++)
              CastCreditEntry(
                name: cast[i],
                roleLabel: normalizedType == 'series'
                    ? 'Series Cast'
                    : 'Featured Cast',
                isDirector: false,
              ),
          ];

          final inferredMaturity = _inferMaturityRating(
            rawCertification: certRaw,
            genres: parsedGenres,
            isSeries: normalizedType == 'series',
            text: '$fetchedTitle $fetchedDesc',
          );

          String? foundTrailerId;
          if (metaObj['trailers'] is List &&
              (metaObj['trailers'] as List).isNotEmpty) {
            final firstTrailer = (metaObj['trailers'] as List).first;
            if (firstTrailer is Map && firstTrailer['source'] != null) {
              foundTrailerId = firstTrailer['source'].toString();
            }
          }

          final builtMeta = [
            normalizedType == 'series' ? 'Series' : 'Film',
            if (genres.isNotEmpty) genres,
            if (year.isNotEmpty) year,
            if (runtime.isNotEmpty) runtime,
          ].join(' • ');

          final Map<int, List<EpisodeEntry>> seasonMap = {};
          if (normalizedType == 'series' && metaObj['videos'] is List) {
            for (final rawEp in (metaObj['videos'] as List)) {
              if (rawEp is! Map) continue;
              final s = int.tryParse((rawEp['season'] ?? '1').toString()) ?? 1;
              final e = int.tryParse((rawEp['episode'] ?? '1').toString()) ?? 1;
              if (s <= 0) continue;
              final epEntry = EpisodeEntry(
                id: (rawEp['id'] ?? '${widget.mediaId}:$s:$e').toString(),
                season: s,
                episode: e,
                title: (rawEp['title'] ?? rawEp['name'] ?? 'Episode $e')
                    .toString(),
                overview: (rawEp['overview'] ?? '').toString(),
                thumbnail: (rawEp['thumbnail'] ?? '').toString(),
                released: (rawEp['released'] ?? '').toString().split('T').first,
              );
              seasonMap.putIfAbsent(s, () => []).add(epEntry);
            }
            for (final list in seasonMap.values) {
              list.sort((a, b) => a.episode.compareTo(b.episode));
            }
          }

          if (mounted) {
            setState(() {
              title = fetchedTitle;
              synopsis = fetchedDesc;
              backdropUrl = fetchedBg;
              if (widget.mediaId.startsWith('tt') &&
                  FloxSettingsStore.fetchClearLogos) {
                clearLogoUrl =
                    'https://images.metahub.space/logo/medium/${widget.mediaId}/img';
              }
              rating = fetchedRating;
              maturityRating = inferredMaturity;
              runtimeText = runtime;
              releaseYearText = year;
              if (inferredCountry.isNotEmpty &&
                  productionCountriesText.isEmpty) {
                productionCountriesText = inferredCountry;
              }
              if (inferredLanguage.isNotEmpty && spokenLanguagesText.isEmpty) {
                spokenLanguagesText = inferredLanguage;
              }
              if (parsedMetaWriters.isNotEmpty && creatorsList.isEmpty) {
                creatorsList = parsedMetaWriters;
              }
              genresList = parsedGenres;
              if (builtMeta.isNotEmpty) metaLine = builtMeta;
              castList = cast;
              castAndDirectorCards = creditCards;
              reviewCards = _buildFallbackReviewCards(
                currentTitle: fetchedTitle,
                imdbScore: fetchedRating,
                maturity: inferredMaturity,
                genres: parsedGenres,
              );
              trailerYoutubeId = foundTrailerId;
              if (foundTrailerId != null && foundTrailerId.isNotEmpty) {
                unawaited(
                  FloxTrailerService.instance.prewarm(
                    mediaId: widget.mediaId,
                    isTv: normalizedType == 'series',
                    knownYoutubeId: foundTrailerId,
                  ),
                );
                _scheduleBackgroundTrailer();
              }
              episodesBySeason = seasonMap;
              if (seasonMap.isNotEmpty) {
                selectedSeason = seasonMap.keys.first;
                selectedEpisode = seasonMap[selectedSeason]?.first;
              }
              isLoadingMeta = false;
            });
          }

          final targetImdb = effectiveImdb ??
              FloxPlaybackProviderService.normalizeNumericTmdbId(
                widget.mediaId,
              ) ??
              widget.mediaId;
          enrichmentFuture = Future.wait([
            _enrichWithTmdb(
              imdbId: targetImdb,
              isSeries: normalizedType == 'series',
            ),
            if (FloxPlaybackProviderService.isValidImdbId(targetImdb))
              _enrichFromImdbPages(targetImdb),
          ]);
        }
      } else if (FloxPlaybackProviderService.isValidImdbId(effectiveImdb) ||
          FloxPlaybackProviderService.normalizeNumericTmdbId(widget.mediaId) !=
              null) {
        final targetId = effectiveImdb ??
            FloxPlaybackProviderService.normalizeNumericTmdbId(
              widget.mediaId,
            ) ??
            widget.mediaId.trim();
        if (mounted) setState(() => isLoadingMeta = false);
        enrichmentFuture = Future.wait([
          _enrichWithTmdb(
            imdbId: targetId,
            isSeries: normalizedType == 'series',
          ),
          if (FloxPlaybackProviderService.isValidImdbId(targetId))
            _enrichFromImdbPages(targetId),
        ]);
      } else {
        if (mounted) setState(() => isLoadingMeta = false);
      }
    } catch (_) {
      if (mounted) setState(() => isLoadingMeta = false);
    }

    await Future.wait([
      if (!_hasStartedInitialStreamQuery) queryInstalledStreamAddons(),
      _fetchExternalSubtitles(normalizedType: normalizedType),
      enrichmentFuture,
    ]);
    if (!_tmdbSimilarStarted && mounted) {
      unawaited(
        _loadSimilarTitles(
          mediaType: normalizedType,
          genres: genresList,
        ),
      );
    }
  }

  Future<void> _fetchExternalSubtitles({required String normalizedType}) async {
    if (widget.mediaId.trim().isEmpty) return;
    final subTargetId = normalizedType == 'series'
        ? (selectedEpisode?.id ?? '${widget.mediaId}:1:1')
        : widget.mediaId;

    final List<String> urls = [];
    final Set<String> seen = {};

    final defaultOpenSubsUrl = _buildSafeUrl(
      'opensubtitles-v3',
      'strem.io',
      '/subtitles/$normalizedType/$subTargetId.json',
    );
    if (seen.add(defaultOpenSubsUrl)) {
      urls.add(defaultOpenSubsUrl);
    }

    final allAddons = <FloxExtensionItem>[
      ...AddonsRegistry.sharedStremioAddons,
      ...AddonsRegistry.sharedTorrentEngines,
      ...AddonsRegistry.sharedCloudStreamRepos,
    ];

    for (final addon in allAddons) {
      if (!addon.isEnabled ||
          addon.url.contains('.example') ||
          !addon.url.startsWith('http')) {
        continue;
      }
      final cleanBase = addon.url.endsWith('/manifest.json')
          ? addon.url.substring(0, addon.url.length - '/manifest.json'.length)
          : addon.url.endsWith('/')
              ? addon.url.substring(0, addon.url.length - 1)
              : addon.url;
      final ep = '$cleanBase/subtitles/$normalizedType/$subTargetId.json';
      if (seen.add(ep)) {
        urls.add(ep);
      }
    }

    final discovered = <String>[];
    for (final ep in urls) {
      try {
        final res = await http
            .get(_proxiedUri(ep))
            .timeout(const Duration(seconds: 6));
        if (res.statusCode == 200) {
          final decoded = jsonDecode(res.body) as Map<String, dynamic>;
          final subs = (decoded['subtitles'] as List?) ?? [];
          for (final item in subs) {
            if (item is! Map) continue;
            final lang = (item['lang'] ?? item['id'] ?? 'Sub').toString();
            final url = (item['url'] ?? '').toString();
            if (url.isNotEmpty) {
              discovered.add('$lang: $url');
            }
          }
        }
      } catch (_) {}
    }

    if (mounted) {
      setState(() => fetchedExternalSubtitles = discovered);
    }
  }

  static final Map<String, List<SimilarTitleEntry>> _similarTmdbCache = {};

  static const Map<int, String> _tmdbGenreLabels = {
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

  static int _maturityTierRank(String rawCert) {
    final c = FloxContentRatingService.normalizeCertification(rawCert) ?? '';
    if (c.isEmpty) return 0;
    const kids = {'G', 'TV-Y', 'TV-G', 'U', 'ALL', 'KIDS', 'AL', '0', 'TP'};
    if (kids.contains(c)) return 1;
    const pg = {'PG', 'TV-Y7', 'TV-Y7-FV', 'TV-PG', 'UA 7+', '7+', '7', '6'};
    if (pg.contains(c)) return 2;
    const teen = {
      'PG-13',
      'TV-14',
      'UA 13+',
      'UA 16+',
      'UA',
      '12',
      '12A',
      '13',
      '13+',
      '14',
      '15',
      '16',
      '16+',
    };
    if (teen.contains(c)) return 3;
    const mature = {
      'R',
      'TV-MA',
      'NC-17',
      'A',
      '18',
      '18+',
      '21',
      '21+',
      'X',
      'XXX',
      'MA15+',
      'R18+',
      'ADULT',
    };
    if (mature.contains(c)) return 4;
    if (c.contains('18') ||
        c.contains('21') ||
        c.contains('MA') ||
        c.contains('NC-17')) {
      return 4;
    }
    if (c.contains('16') ||
        c.contains('14') ||
        c.contains('13') ||
        c.contains('12') ||
        c.contains('15')) {
      return 3;
    }
    if (c.contains('7') || c.contains('PG')) return 2;
    return 0;
  }

  Future<List<Map<String, dynamic>>> _fetchTmdbSimilarPool(
    String path, {
    required Map<String, String> queryParameters,
    required String apiKey,
  }) async {
    try {
      final req = FloxIptvIngestionService.buildTmdbRequest(
        path,
        queryParameters: queryParameters,
        apiKeyOrToken: apiKey,
      );
      final res = await FloxIptvIngestionService.resilientGet(
        req.uri.toString(),
        extraHeaders: req.headers,
        timeout: const Duration(seconds: 4),
      );
      if (res.statusCode != 200) return const [];
      final dec = jsonDecode(res.body);
      if (dec is! Map<String, dynamic>) return const [];
      final results = dec['results'];
      if (results is! List) return const [];
      return results
          .whereType<Map>()
          .map((e) => Map<String, dynamic>.from(e))
          .toList();
    } catch (_) {
      return const [];
    }
  }

  List<SimilarTitleEntry> _buildRankedSimilarEntries({
    required List<
        ({
          Map<String, dynamic> raw,
          List<int> candGenres,
          int candYear,
          int preScore,
          double voteAvg,
          double pop,
        })> candidates,
    required Map<int, String?> certById,
    required bool isSeries,
    required int sourceTier,
    required ParentalControlService parental,
  }) {
    final scored =
        <({SimilarTitleEntry entry, int score, double voteAvg, double pop})>[];

    for (final item in candidates) {
      final raw = item.raw;
      final candId = (raw['id'] as num).toInt();
      final cert = certById[candId];

      int totalScore = item.preScore;
      if (cert != null && cert.isNotEmpty) {
        if (parental.isRatingBlocked(cert)) continue;
        final candTier = _maturityTierRank(cert);
        if (sourceTier > 0 && candTier > 0) {
          if ((sourceTier - candTier).abs() >= 2) continue;
          if (candTier == sourceTier) totalScore += 4;
        }
      }

      final candTitle = (raw['title'] ??
              raw['name'] ??
              raw['original_title'] ??
              raw['original_name'] ??
              'Untitled')
          .toString()
          .trim();
      final overview =
          (raw['overview'] ?? 'No synopsis available.').toString().trim();
      final gLabels = item.candGenres
          .map((gid) => _tmdbGenreLabels[gid])
          .whereType<String>()
          .take(2)
          .join(' • ');
      final simMeta = [
        isSeries ? 'Series' : 'Movie',
        if (gLabels.isNotEmpty) gLabels,
        if (item.candYear > 0) '${item.candYear}',
      ].join(' • ');
      final bPath = (raw['backdrop_path'] ?? '').toString().trim();
      final pPath = (raw['poster_path'] ?? '').toString().trim();
      final imgUrl = bPath.isNotEmpty
          ? FloxPosterArtwork.normalizeImageUrl(bPath, isBackdrop: true)
          : (pPath.isNotEmpty
              ? FloxPosterArtwork.normalizeImageUrl(pPath, isBackdrop: false)
              : '');

      scored.add((
        entry: SimilarTitleEntry(
          id: 'tmdb:$candId',
          mediaType: isSeries ? 'series' : 'movie',
          title: candTitle,
          rating: item.voteAvg > 0 ? item.voteAvg.toStringAsFixed(1) : '',
          meta: simMeta,
          synopsis: overview.isNotEmpty ? overview : 'No synopsis available.',
          backdropUrl: imgUrl,
          maturityRating: cert ?? '',
          isRestricted: false,
        ),
        score: totalScore,
        voteAvg: item.voteAvg,
        pop: item.pop,
      ));
    }

    scored.sort((a, b) {
      final cmpScore = b.score.compareTo(a.score);
      if (cmpScore != 0) return cmpScore;
      final cmpVote = b.voteAvg.compareTo(a.voteAvg);
      if (cmpVote != 0) return cmpVote;
      return b.pop.compareTo(a.pop);
    });

    return scored.take(10).map((e) => e.entry).toList(growable: false);
  }

  Future<void> _enrichSimilarRatingsInBackground({
    required List<
        ({
          Map<String, dynamic> raw,
          List<int> candGenres,
          int candYear,
          int preScore,
          double voteAvg,
          double pop,
        })> candidates,
    required Map<int, String?> certById,
    required bool isSeries,
    required int sourceTier,
    required String cacheKey,
    required ParentalControlService parental,
  }) async {
    final pendingIds = <int>[];
    for (final c in candidates.take(16)) {
      final id = (c.raw['id'] as num).toInt();
      if (!certById.containsKey(id) || (certById[id] ?? '').isEmpty) {
        pendingIds.add(id);
      }
    }
    if (pendingIds.isEmpty) return;

    final deadline = DateTime.now().add(const Duration(seconds: 8));

    for (int i = 0; i < pendingIds.length; i += 4) {
      if (!mounted || DateTime.now().isAfter(deadline)) break;
      final batch = pendingIds.skip(i).take(4).toList();
      final results = await Future.wait(
        batch.map(
          (id) => FloxContentRatingService.instance
              .resolveRating('$id', isTv: isSeries)
              .timeout(const Duration(seconds: 5), onTimeout: () => null)
              .catchError((_) => null),
        ),
      );
      bool batchUpdated = false;
      for (int j = 0; j < batch.length; j++) {
        final cert = results[j];
        if (cert != null && cert.isNotEmpty) {
          certById[batch[j]] = cert;
          batchUpdated = true;
        }
      }
      if (!mounted || !batchUpdated) continue;
      final refined = _buildRankedSimilarEntries(
        candidates: candidates,
        certById: certById,
        isSeries: isSeries,
        sourceTier: sourceTier,
        parental: parental,
      );
      if (refined.isNotEmpty) {
        _similarTmdbCache[cacheKey] = refined;
      }
      if (mounted) {
        setState(() {
          similarTitles = refined;
        });
      }
    }
  }

  Future<void> _loadSimilarTitlesFromTmdb({
    required String tmdbId,
    required bool isSeries,
    required List<int> sourceGenreIds,
    required String sourceLanguage,
    required int sourceYear,
    required String sourceCertification,
  }) async {
    final apiKey = FloxSettingsStore.tmdbApiKey.trim();
    if (apiKey.isEmpty) {
      await _loadSimilarTitles(
        mediaType: isSeries ? 'series' : 'movie',
        genres: genresList,
      );
      return;
    }

    final tmdbType = isSeries ? 'tv' : 'movie';
    final parental = ParentalControlService.instance;
    final cacheKey =
        '${tmdbType}_${tmdbId}_${parental.isAdultUnlocked}_${parental.effectiveMaxRating}';
    final cached = _similarTmdbCache[cacheKey];
    if (cached != null && cached.isNotEmpty) {
      if (mounted) {
        setState(() {
          similarTitles = cached;
          isLoadingSimilar = false;
        });
      }
      return;
    }

    if (mounted) setState(() => isLoadingSimilar = true);

    bool fellBackToCinemeta = false;
    try {
      await (() async {
        final sourceIdInt = int.tryParse(tmdbId) ?? -1;
        final sourceGenreSet = sourceGenreIds.toSet();
        final sourceTier = _maturityTierRank(sourceCertification);
        final baseParams = parental.enforceTmdbDiscoverParams(
          const {'page': '1'},
          isDiscoverEndpoint: false,
          isTv: isSeries,
        );

        final responses = await Future.wait([
          _fetchTmdbSimilarPool(
            '/3/$tmdbType/$tmdbId/recommendations',
            queryParameters: baseParams,
            apiKey: apiKey,
          ),
          _fetchTmdbSimilarPool(
            '/3/$tmdbType/$tmdbId/similar',
            queryParameters: baseParams,
            apiKey: apiKey,
          ),
        ]);

        final Map<int, Map<String, dynamic>> deduped = {};

        void absorb(List<Map<String, dynamic>> items) {
          for (final raw in items) {
            final candId = (raw['id'] as num?)?.toInt();
            if (candId == null || candId <= 0 || candId == sourceIdInt) {
              continue;
            }
            final rawMediaType =
                (raw['media_type'] ?? '').toString().trim().toLowerCase();
            if (rawMediaType.isNotEmpty && rawMediaType != tmdbType) continue;
            if (deduped.containsKey(candId)) continue;
            if (parental.isAdultTmdbItem(raw)) continue;

            final candTitle = (raw['title'] ??
                    raw['name'] ??
                    raw['original_title'] ??
                    raw['original_name'] ??
                    '')
                .toString()
                .trim();
            final overview = (raw['overview'] ?? '').toString().trim();
            if (candTitle.isEmpty) continue;
            if (_isRestrictedText(candTitle) || _isRestrictedText(overview)) {
              continue;
            }

            final candGenres = ((raw['genre_ids'] as List?) ?? const [])
                .map((g) =>
                    g is num ? g.toInt() : int.tryParse(g.toString()) ?? 0)
                .where((g) => g > 0)
                .toList();
            if (sourceGenreSet.isNotEmpty) {
              final overlap = candGenres.where(sourceGenreSet.contains).length;
              if (overlap == 0) continue;
            }
            if (parental.shouldHideItem(
              title: candTitle,
              genres: candGenres
                  .map((gid) => _tmdbGenreLabels[gid])
                  .whereType<String>(),
            )) {
              continue;
            }
            deduped[candId] = raw;
          }
        }

        absorb(responses[0]);
        absorb(responses[1]);

        if (deduped.length < 8) {
          final discoverParams = parental.enforceTmdbDiscoverParams(
            {
              'sort_by': 'popularity.desc',
              'page': '1',
              if (sourceGenreIds.isNotEmpty)
                'with_genres': sourceGenreIds.take(2).join(','),
              if (sourceLanguage.isNotEmpty)
                'with_original_language': sourceLanguage,
            },
            isDiscoverEndpoint: true,
            isTv: isSeries,
          );
          final discovered = await _fetchTmdbSimilarPool(
            '/3/discover/$tmdbType',
            queryParameters: discoverParams,
            apiKey: apiKey,
          );
          absorb(discovered);

          if (deduped.length < 8 && sourceLanguage.isNotEmpty) {
            final relaxedParams = parental.enforceTmdbDiscoverParams(
              {
                'sort_by': 'popularity.desc',
                'page': '1',
                if (sourceGenreIds.isNotEmpty)
                  'with_genres': sourceGenreIds.take(2).join(','),
              },
              isDiscoverEndpoint: true,
              isTv: isSeries,
            );
            final relaxed = await _fetchTmdbSimilarPool(
              '/3/discover/$tmdbType',
              queryParameters: relaxedParams,
              apiKey: apiKey,
            );
            absorb(relaxed);
          }
        }

        if (deduped.isEmpty) {
          fellBackToCinemeta = true;
          await _loadSimilarTitles(
            mediaType: isSeries ? 'series' : 'movie',
            genres: genresList,
          );
          return;
        }

        final preScored = deduped.values.map((raw) {
          final candGenres = ((raw['genre_ids'] as List?) ?? const [])
              .map(
                  (g) => g is num ? g.toInt() : int.tryParse(g.toString()) ?? 0)
              .where((g) => g > 0)
              .toList();
          final overlap = sourceGenreSet.isEmpty
              ? 0
              : candGenres.where(sourceGenreSet.contains).length;
          final candLang =
              (raw['original_language'] ?? '').toString().trim().toLowerCase();
          final rawDate =
              (raw[isSeries ? 'first_air_date' : 'release_date'] ?? '')
                  .toString()
                  .trim();
          final candYear = rawDate.length >= 4
              ? (int.tryParse(rawDate.substring(0, 4)) ?? 0)
              : 0;
          int preScore = overlap * 3;
          if (sourceLanguage.isNotEmpty && candLang == sourceLanguage) {
            preScore += 2;
          }
          if (sourceYear > 0 &&
              candYear > 0 &&
              (candYear - sourceYear).abs() <= 8) {
            preScore += 1;
          }
          final voteAvg = (raw['vote_average'] as num?)?.toDouble() ?? 0.0;
          final pop = (raw['popularity'] as num?)?.toDouble() ?? 0.0;
          return (
            raw: raw,
            candGenres: candGenres,
            candYear: candYear,
            preScore: preScore,
            voteAvg: voteAvg,
            pop: pop,
          );
        }).toList()
          ..sort((a, b) {
            final cmpScore = b.preScore.compareTo(a.preScore);
            if (cmpScore != 0) return cmpScore;
            final cmpVote = b.voteAvg.compareTo(a.voteAvg);
            if (cmpVote != 0) return cmpVote;
            return b.pop.compareTo(a.pop);
          });

        final topCandidates = preScored.take(20).toList();
        final Map<int, String?> certById = {};
        for (final c in topCandidates) {
          final id = (c.raw['id'] as num).toInt();
          final cachedCert = FloxContentRatingService.instance
              .getCachedSync('$id', isTv: isSeries);
          if (cachedCert != null && cachedCert.isNotEmpty) {
            certById[id] = cachedCert;
          }
        }

        // Phase 1: Render immediately using fast local scoring + cached certs.
        final initialEntries = _buildRankedSimilarEntries(
          candidates: topCandidates,
          certById: certById,
          isSeries: isSeries,
          sourceTier: sourceTier,
          parental: parental,
        );

        if (initialEntries.isNotEmpty) {
          _similarTmdbCache[cacheKey] = initialEntries;
        }
        if (mounted) {
          setState(() {
            similarTitles = initialEntries;
            isLoadingSimilar = false;
          });
        }

        // Phase 2: Enrich missing maturity badges & refine order in background.
        unawaited(
          _enrichSimilarRatingsInBackground(
            candidates: topCandidates,
            certById: certById,
            isSeries: isSeries,
            sourceTier: sourceTier,
            cacheKey: cacheKey,
            parental: parental,
          ),
        );
      })().timeout(const Duration(seconds: 6));
    } catch (_) {
      if (!fellBackToCinemeta && similarTitles.isEmpty) {
        await _loadSimilarTitles(
          mediaType: isSeries ? 'series' : 'movie',
          genres: genresList,
        );
      }
    } finally {
      if (mounted && isLoadingSimilar) {
        setState(() => isLoadingSimilar = false);
      }
    }
  }

  Future<void> _loadSimilarTitles({
    required String mediaType,
    required List<String> genres,
  }) async {
    if (mounted) setState(() => isLoadingSimilar = true);
    try {
      final sourceGenresLower =
          genres.map((g) => g.trim().toLowerCase()).where((g) => g.isNotEmpty).toSet();
      final primaryGenre = genres.isNotEmpty ? genres.first : '';
      final uri = primaryGenre.isNotEmpty && !_isRestrictedText(primaryGenre)
          ? Uri.https(
              'v3-cinemeta.strem.io',
              '/catalog/$mediaType/top/genre=$primaryGenre.json',
            )
          : Uri.https('v3-cinemeta.strem.io', '/catalog/$mediaType/top.json');

      final res = await http
          .get(_proxiedUri(uri.toString()))
          .timeout(const Duration(seconds: 5));
      if (res.statusCode == 200) {
        final decoded = jsonDecode(res.body) as Map<String, dynamic>;
        final metas = (decoded['metas'] as List?) ?? [];
        final parental = ParentalControlService.instance;

        final scored = <({SimilarTitleEntry entry, int overlap, double ratingVal})>[];
        for (final raw in metas) {
          if (raw is! Map) continue;
          final id = (raw['id'] ?? '').toString();
          if (id.isEmpty || id == widget.mediaId) continue;
          final name = (raw['name'] ?? 'Untitled').toString();
          final simGenres = (raw['genres'] as List?)
                  ?.map((e) => e.toString())
                  .toList() ??
              [];
          final desc =
              (raw['description'] ?? 'No synopsis available.').toString();
          final restricted = _isRestrictedText(name) ||
              _isRestrictedText(desc) ||
              simGenres.any((g) => _isRestrictedText(g));

          if ((!_canAccessRestricted && restricted) ||
              parental.shouldHideItem(
                isAdult: restricted,
                title: name,
                genres: simGenres,
              )) {
            continue;
          }

          final overlap = sourceGenresLower.isEmpty
              ? 0
              : simGenres
                  .where((g) => sourceGenresLower.contains(g.trim().toLowerCase()))
                  .length;
          if (sourceGenresLower.isNotEmpty && overlap == 0) continue;

          final year = (raw['releaseInfo'] ?? '').toString();
          final gLabel = simGenres.take(2).join(' • ');
          final simMeta = [
            mediaType == 'series' ? 'Series' : 'Movie',
            if (gLabel.isNotEmpty) gLabel,
            if (year.isNotEmpty) year,
          ].join(' • ');
          final ratingStr = (raw['imdbRating'] ?? '').toString();
          final ratingVal = double.tryParse(ratingStr) ?? 0.0;

          scored.add((
            entry: SimilarTitleEntry(
              id: id,
              mediaType: mediaType,
              title: name,
              rating: ratingStr,
              meta: simMeta,
              synopsis: desc,
              backdropUrl: (raw['background'] ??
                      Uri.https(
                        'images.metahub.space',
                        '/background/medium/$id/img',
                      ).toString())
                  .toString(),
              isRestricted: restricted,
            ),
            overlap: overlap,
            ratingVal: ratingVal,
          ));
        }

        scored.sort((a, b) {
          final cmp = b.overlap.compareTo(a.overlap);
          if (cmp != 0) return cmp;
          return b.ratingVal.compareTo(a.ratingVal);
        });

        final candidates =
            scored.take(10).map((e) => e.entry).toList(growable: false);

        if (mounted) {
          setState(() {
            similarTitles = candidates;
            isLoadingSimilar = false;
          });
        }
        return;
      }
    } catch (_) {}

    if (mounted) {
      setState(() => isLoadingSimilar = false);
    }
  }

  Future<void> playTrailer() async {
    if (!mounted) return;
    await _stopBackgroundTrailer();
    if (!mounted) return;
    final isTv =
        FloxPlaybackProviderService.normalizeMediaType(widget.mediaType) ==
            'series';
    await FloxTrailerLauncher.play(
      context,
      mediaId: widget.mediaId,
      isTv: isTv,
      title: title,
      knownYoutubeId: trailerYoutubeId,
      muted: false,
    );
  }

  ResolvedStreamOption _mapUnifiedCandidate(FloxUnifiedStreamCandidate c) =>
      ResolvedStreamOption.fromUnifiedCandidate(c);

  Future<void> queryInstalledStreamAddons() async {
    _hasStartedInitialStreamQuery = true;
    final token = ++_streamQueryToken;

    if (mounted) {
      setState(() {
        isLoadingStreams = true;
        resolvedStreams = [];
      });
      _streamsLoadingNotifier.value = true;
      _streamsNotifier.value = [];
      _providerStatusesNotifier.value = [];
      final tmdbNum =
          FloxPlaybackProviderService.normalizeNumericTmdbId(widget.mediaId) ??
              'n/a';
      _diagnosticTraceNotifier.value =
          'TMDB: $tmdbNum | IMDb: resolving... | Addons loaded: ...';
      _streamStatusNotifier.value =
          'Reloading profile sources & resolving IMDb / TMDB ID...';
    }

    await FloxProfileStorage.reloadConnectionsAndAddonsOnly();
    if (!mounted || token != _streamQueryToken) return;

    final normalizedType =
        FloxPlaybackProviderService.normalizeMediaType(widget.mediaType);
    final imdbId = await _resolveImdbId(normalizedType);
    if (!mounted || token != _streamQueryToken) return;

    final tmdbDisplay =
        FloxPlaybackProviderService.normalizeNumericTmdbId(widget.mediaId) ??
            'n/a';
    final idsDiag = 'TMDB: $tmdbDisplay | IMDb: ${imdbId ?? 'NONE'}';
    final activeConnLabels = <String>[
      for (final conn in FloxSettingsStore.connections)
        if (conn.isConnected ||
            conn.apiKey.trim().isNotEmpty ||
            conn.serverUrl.trim().isNotEmpty ||
            conn.username.trim().isNotEmpty)
          (conn.badgeCode.trim().isNotEmpty ? conn.badgeCode.trim() : conn.name),
    ];
    final activeStreamAddonsCount = [
      ...AddonsRegistry.sharedStremioAddons,
      ...AddonsRegistry.sharedTorrentEngines,
      ...AddonsRegistry.sharedCloudStreamRepos,
    ].where((a) => a.isEnabled && a.providesStreams).length;
    final countsDiag =
        'Connections: ${activeConnLabels.isNotEmpty ? activeConnLabels.join('/') : 'none'} • Active Providers: $activeStreamAddonsCount';

    if (mounted && token == _streamQueryToken) {
      _diagnosticTraceNotifier.value =
          '$idsDiag | Addons loaded: $activeStreamAddonsCount';
      _streamStatusNotifier.value =
          '$idsDiag • $countsDiag • Querying providers in parallel...';
    }

    final List<String> diagnostics = [];
    if (imdbId == null) {
      diagnostics.add(
        'No IMDb ID (tt...) found for "$title" (${FloxPlaybackProviderService.lastImdbResolutionTrace})',
      );
    }

    try {
      final finalCandidates = await FloxPlaybackProviderService
          .discoverUnifiedMultiSourceStreams(
        title: title,
        mediaType: normalizedType,
        mediaId: widget.mediaId,
        imdbId: imdbId,
        releaseYear: _resolveDisplayYear(),
        season: selectedEpisode?.season ?? (normalizedType == 'series' ? selectedSeason : null),
        episode: selectedEpisode?.episode ?? (normalizedType == 'series' ? 1 : null),
        onDiagnosticTrace: (traceLine) {
          if (!mounted || token != _streamQueryToken) return;
          _diagnosticTraceNotifier.value = traceLine;
        },
        onProvidersQueued: (providerNames) {
          if (!mounted || token != _streamQueryToken) return;
          _providerStatusesNotifier.value = [
            for (final name in providerNames)
              FloxProviderSourceStatus(name: name, isLoading: true),
          ];
        },
        onProgress: (partial) {
          if (_isDisposed || !mounted || token != _streamQueryToken) return;
          final mapped = partial.map(_mapUnifiedCandidate).toList();
          resolvedStreams = mapped;
          _streamsNotifier.value = mapped;
        },
        onProviderResult: (providerName, count, error) {
          if (!mounted || token != _streamQueryToken) return;
          final errLower = (error ?? '').toLowerCase();
          if (error != null &&
              error.trim().isNotEmpty &&
              !errLower.contains('404') &&
              !errLower.contains('not found')) {
            diagnostics.add('$providerName: $error');
          }
          final current = List<FloxProviderSourceStatus>.from(
            _providerStatusesNotifier.value,
          );
          final idx = current.indexWhere((e) => e.name == providerName);
          final updated = FloxProviderSourceStatus(
            name: providerName,
            isLoading: false,
            count: count,
            error: error,
          );
          if (idx >= 0) {
            current[idx] = updated;
          } else {
            current.add(updated);
          }
          _providerStatusesNotifier.value = current;
          _streamStatusNotifier.value =
              'Streaming results (${_streamsNotifier.value.length} found) • $idsDiag\n$countsDiag';
        },
      );

      if (!mounted || token != _streamQueryToken) return;

      final mappedFinal = finalCandidates.map(_mapUnifiedCandidate).toList();
      if (finalCandidates.isNotEmpty &&
          finalCandidates.first.subtitles.isNotEmpty) {
        final mergedSubs = <String>{
          ...fetchedExternalSubtitles,
          ...finalCandidates.first.subtitles,
        }.toList();
        fetchedExternalSubtitles = mergedSubs;
      }

      final finishedStatuses = <FloxProviderSourceStatus>[
        for (final p in _providerStatusesNotifier.value)
          p.isLoading
              ? p.copyWith(
                  isLoading: false,
                  count: mappedFinal
                      .where((s) => s.providerName == p.name)
                      .length,
                )
              : p,
      ];
      for (final s in mappedFinal) {
        if (!finishedStatuses.any((p) => p.name == s.providerName)) {
          finishedStatuses.add(
            FloxProviderSourceStatus(
              name: s.providerName,
              isLoading: false,
              count: mappedFinal
                  .where((m) => m.providerName == s.providerName)
                  .length,
            ),
          );
        }
      }
      _providerStatusesNotifier.value = finishedStatuses;

      setState(() {
        isLoadingStreams = false;
        resolvedStreams = mappedFinal;
      });
      _streamsLoadingNotifier.value = false;
      _streamsNotifier.value = mappedFinal;
      if (mappedFinal.isEmpty) {
        final futureAir = selectedEpisode != null &&
            _isFutureAirDate(selectedEpisode!.released);
        if (futureAir) {
          final relLabel = _formatReleaseDate(
            selectedEpisode!.released,
            includeRelative: true,
          );
          _streamStatusNotifier.value =
              'Releases $relLabel — streams appear after broadcast.';
        } else {
          final errPart = diagnostics.isNotEmpty
              ? diagnostics.take(3).join(' • ')
              : 'No playable streams returned by enabled providers.';
          _streamStatusNotifier.value = '$idsDiag\n$countsDiag\n$errPart';
        }
      } else {
        final notePart = diagnostics.isNotEmpty
            ? ' • Notes: ${diagnostics.take(2).join(', ')}'
            : '';
        _streamStatusNotifier.value =
            'Loaded ${mappedFinal.length} streams • $idsDiag\n$countsDiag$notePart';
      }
    } catch (e) {
      debugPrint('[StreamAggregator] Fatal error: $e');
      if (!mounted || token != _streamQueryToken) return;
      _providerStatusesNotifier.value = [
        for (final p in _providerStatusesNotifier.value)
          p.isLoading ? p.copyWith(isLoading: false) : p,
      ];
      setState(() {
        isLoadingStreams = false;
      });
      _streamsLoadingNotifier.value = false;
      _streamStatusNotifier.value =
          '$idsDiag\n$countsDiag\nStream query error: $e';
    }
  }

  String _resolveDisplayYear() {
    if (releaseYearText.trim().isNotEmpty) return releaseYearText.trim();
    final m = RegExp(r'\b(19\d{2}|20\d{2})\b').firstMatch(metaLine);
    return m?.group(1) ?? '';
  }

  void openChooseSourceScreen() {
    if (!isLoadingStreams && resolvedStreams.isEmpty) {
      unawaited(queryInstalledStreamAddons());
    }
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => FloxChooseSourceScreen(
          title: title,
          releaseYear: _resolveDisplayYear(),
          metaLine: metaLine,
          backdropUrl: backdropUrl,
          episodeLabel: selectedEpisode != null
              ? sanitizeFloxDisplayText(
                  'S${selectedEpisode!.season}E${selectedEpisode!.episode} • ${selectedEpisode!.title}',
                )
              : null,
          streams: resolvedStreams,
          streamsListenable: _streamsNotifier,
          loadingListenable: _streamsLoadingNotifier,
          statusListenable: _streamStatusNotifier,
          diagnosticTraceListenable: _diagnosticTraceNotifier,
          providerStatusesListenable: _providerStatusesNotifier,
          isLoading: isLoadingStreams,
          pinnedStream: pinnedStream,
          externalSubtitles: fetchedExternalSubtitles,
          onSelectStream: (stream) => playInFloxPlayer(stream),
          onChoosePlayer: (stream) => playInFloxPlayer(stream),
          onPinStream: (stream) {
            setState(() => pinnedStream = stream);
          },
          onRefresh: () {
            unawaited(queryInstalledStreamAddons());
          },
        ),
      ),
    );
  }

  void showMoreOptionsSheet() {
    showModalBottomSheet(
      context: context,
      backgroundColor: const Color(0xFF131824),
      shape: const RoundedRectangleBorder(
        borderRadius: BorderRadius.vertical(top: Radius.circular(20)),
      ),
      builder: (ctx) {
        return SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(24, 16, 24, 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Center(
                  child: Container(
                    width: 36,
                    height: 4,
                    decoration: BoxDecoration(
                      color: Colors.white24,
                      borderRadius: BorderRadius.circular(2),
                    ),
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'More',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.sectionHeaderSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                Text(
                  title,
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.55),
                    fontSize: FloxTypography.bodyTitleSize,
                  ),
                ),
                const SizedBox(height: 14),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(Icons.link_rounded, color: Colors.white),
                  title: const Text(
                    'Select Source',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    'Pin a specific torrent or stream as this title\'s source so every play uses it.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: FloxTypography.bodyTitleSize,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    openChooseSourceScreen();
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.live_tv_rounded,
                    color: Colors.white,
                  ),
                  title: const Text(
                    'Add to OmiaTV Rotation',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    'Add this title to your always-on TV channel rotation.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: FloxTypography.bodyTitleSize,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFF1E293B),
                        content: Text('Added "$title" to OmiaTV rotation!'),
                      ),
                    );
                  },
                ),
                ListTile(
                  contentPadding: EdgeInsets.zero,
                  leading: const Icon(
                    Icons.restart_alt_rounded,
                    color: Colors.white,
                  ),
                  title: const Text(
                    'Clear watch progress',
                    style: TextStyle(
                      color: Colors.white,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  subtitle: Text(
                    'Reset watched history and resume progress on this device.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: FloxTypography.bodyTitleSize,
                    ),
                  ),
                  onTap: () {
                    Navigator.pop(ctx);
                    setState(() => pinnedStream = null);
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: Color(0xFF1E293B),
                        content: Text('Watch progress cleared.'),
                      ),
                    );
                  },
                ),
              ],
            ),
          ),
        );
      },
    );
  }

  Future<ResolvedStreamOption?> _resolveDebridStreamIfNeeded(
    ResolvedStreamOption stream,
  ) async {
    final rawUrl = stream.url.trim();
    if ((rawUrl.startsWith('http://') || rawUrl.startsWith('https://')) &&
        !rawUrl.startsWith('magnet:')) {
      return stream;
    }

    var infoHash = stream.infoHash.trim();
    if (infoHash.isEmpty) {
      final m = RegExp(r'btih:([a-zA-Z0-9]+)', caseSensitive: false)
          .firstMatch(rawUrl);
      if (m != null) infoHash = (m.group(1) ?? '').trim();
    }
    if (infoHash.isEmpty && !rawUrl.startsWith('magnet:')) {
      return stream;
    }

    final resolved =
        await FloxPlaybackProviderService.discoverAndResolveDebridStream(
      context,
      title: title,
      mediaType: widget.mediaType,
      mediaId: widget.mediaId,
      imdbId: _resolvedImdbId,
      season: selectedEpisode?.season,
      episode: selectedEpisode?.episode,
      initialMagnetOrHash: rawUrl.startsWith('magnet:') ? rawUrl : infoHash,
      initialFileIdx: stream.fileIdx,
    );
    if (resolved != null && resolved.url.startsWith('http')) {
      return ResolvedStreamOption(
        providerName: resolved.providerLabel,
        addonName: stream.addonName,
        title: stream.title,
        description: stream.description,
        url: resolved.url,
        infoHash: infoHash,
        fileIdx: stream.fileIdx,
        sources: stream.sources,
        qualityBadges: [...stream.qualityBadges, resolved.providerLabel.toUpperCase()],
        detectedLanguages: stream.detectedLanguages,
        inlineSubtitles: stream.inlineSubtitles,
        filename: stream.filename,
        httpHeaders: resolved.headers,
      );
    }
    return null;
  }

  Future<void> _handleSmartPlayback({ResolvedStreamOption? preferred}) async {
    final List<ResolvedStreamOption> directCandidates = [
      if (preferred != null && !preferred.needsDebridResolution) preferred,
      ...resolvedStreams.where(
        (s) => !s.needsDebridResolution,
      ),
    ];

    for (final cand in directCandidates.take(3)) {
      final ok = await FloxPlaybackProviderService.verifyDirectPlayableUrl(
        cand.url,
        extraHeaders: cand.httpHeaders.isNotEmpty ? cand.httpHeaders : null,
      );
      if (!mounted) return;
      if (ok) {
        await playInFloxPlayer(cand);
        return;
      }
    }

    final torrentCandidate = preferred != null && preferred.needsDebridResolution
        ? preferred
        : resolvedStreams.where((s) => s.needsDebridResolution).firstOrNull;
    if (torrentCandidate != null) {
      await playInFloxPlayer(torrentCandidate);
      return;
    }

    final resolved =
        await FloxPlaybackProviderService.discoverAndResolveDebridStream(
      context,
      title: title,
      mediaType: widget.mediaType,
      mediaId: widget.mediaId,
      imdbId: _resolvedImdbId,
      season: selectedEpisode?.season,
      episode: selectedEpisode?.episode,
    );
    if (resolved != null && mounted) {
      await playInFloxPlayer(
        ResolvedStreamOption(
          providerName: resolved.providerLabel,
          addonName: resolved.providerLabel,
          title: '$title • ${resolved.providerLabel}',
          description: 'Resolved via ${resolved.providerLabel}',
          url: resolved.url,
          qualityBadges: ['DEBRID', resolved.providerLabel.toUpperCase()],
          httpHeaders: resolved.headers,
        ),
      );
    }
  }

  Future<void> playInFloxPlayer(ResolvedStreamOption stream) async {
    await _stopBackgroundTrailer();
    var resolved = await _resolveDebridStreamIfNeeded(stream);
    if (resolved == null || !mounted) return;

    final List<String> playerSources = [
      for (final s in resolvedStreams)
        if (s.url.startsWith('http') && s.url != resolved.url) s.url,
    ].take(4).toList();

    final isPersonalServer = resolved.providerName == 'Emby' ||
        resolved.providerName == 'Jellyfin' ||
        resolved.url.contains('/Videos/');
    if (isPersonalServer) {
      final parsedUri = Uri.tryParse(resolved.url);
      if (parsedUri != null) {
        final segs = parsedUri.pathSegments;
        final vidIdx = segs.indexWhere((s) => s.toLowerCase() == 'videos');
        if (vidIdx >= 0 && vidIdx + 1 < segs.length) {
          final itemId = segs[vidIdx + 1];
          final rootPath = segs.take(vidIdx).join('/');
          final serverBase =
              '${parsedUri.scheme}://${parsedUri.authority}${rootPath.isNotEmpty ? '/$rootPath' : ''}';
          final token = (parsedUri.queryParameters['api_key'] ??
                  resolved.httpHeaders['X-Emby-Token'] ??
                  '')
              .trim();
          final msId =
              (parsedUri.queryParameters['MediaSourceId'] ?? '').trim();
          final embyRes =
              await FloxPlaybackProviderService.resolveEmbyJellyfinPlayback(
            serverUrl: serverBase,
            accessToken: token,
            itemId: itemId,
            initialMediaSourceId: msId,
          );
          if (!mounted) return;
          playerSources.insert(0, embyRes.hlsFallbackUrl);
          resolved = resolved.copyWith(
            url: embyRes.directUrl,
            fallbackUrl: embyRes.hlsFallbackUrl,
            httpHeaders: {...resolved.httpHeaders, ...embyRes.headers},
          );
        }
      }
    }

    final normalizedType =
        FloxPlaybackProviderService.normalizeMediaType(widget.mediaType);
    final targetId = normalizedType == 'series'
        ? (selectedEpisode?.id ?? '${widget.mediaId}:1:1')
        : widget.mediaId;
    final epSuffix = selectedEpisode != null
        ? ' • S${selectedEpisode!.season}E${selectedEpisode!.episode}: ${selectedEpisode!.title}'
        : '';

    final subSummary = fetchedExternalSubtitles.isNotEmpty
        ? 'External Subs (${fetchedExternalSubtitles.length}): ${fetchedExternalSubtitles.take(5).map((e) => e.split(':').first).join(', ')}'
        : null;

    final List<FloxPlayerEpisodeItem> epQueue = <FloxPlayerEpisodeItem>[];
    int initEpIdx = 0;
    if (normalizedType == 'series' && episodesBySeason.isNotEmpty) {
      final sortedSeasons = episodesBySeason.keys.toList()..sort();
      for (final sNum in sortedSeasons) {
        final eps = List<EpisodeEntry>.from(episodesBySeason[sNum] ?? const [])
          ..sort((a, b) => a.episode.compareTo(b.episode));
        for (final ep in eps) {
          if (selectedEpisode != null &&
              ep.season == selectedEpisode!.season &&
              ep.episode == selectedEpisode!.episode) {
            initEpIdx = epQueue.length;
          }
          epQueue.add(
            FloxPlayerEpisodeItem(
              historyId: ep.id,
              title: '$title • S${ep.season}E${ep.episode}: ${ep.title}',
              streamUrl: '',
              seasonNum: ep.season,
              episodeNum: ep.episode,
            ),
          );
        }
      }
    }

    final activeResolved = resolved;
    Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => FloxPlayerScreen(
          title: '$title$epSuffix',
          subtitle:
              '${activeResolved.addonName} • ${activeResolved.qualityBadges.join(' • ')}',
          streamUrl: activeResolved.url,
          fallbackStreamUrl: activeResolved.fallbackUrl,
          fallbackHttpHeaders: activeResolved.httpHeaders,
          sources: playerSources,
          mediaId: targetId,
          imdbId: _resolvedImdbId ?? '',
          mediaType: normalizedType,
          historyParentId: widget.mediaId,
          seasonNumber: selectedEpisode?.season ?? 0,
          episodeNumber: selectedEpisode?.episode ?? 0,
          externalSubtitles: fetchedExternalSubtitles,
          episodeQueue: epQueue,
          initialQueueIndex: initEpIdx,
          initialProviderId: activeResolved.providerName,
          initialQuality: activeResolved.qualityBadges.join(' '),
          initialFilterSnapshot: {
            'provider': activeResolved.providerName,
            'quality': activeResolved.qualityBadges,
          },
          httpHeaders: activeResolved.httpHeaders,
          guideSummary: subSummary,
        ),
      ),
    ).then((_) {
      if (mounted) unawaited(_loadResumeContext());
    });
  }

  void showPlayerChoiceSheet(ResolvedStreamOption stream) {
    playInFloxPlayer(stream);
  }

  Future<void> _openSettingsScreen() async {
    await Navigator.of(context).push(
      MaterialPageRoute(builder: (_) => const FloxSettingsScreen()),
    );
    if (!mounted) return;
    setState(() {});
    unawaited(queryInstalledStreamAddons());
    await _enrichWithTmdb(
      imdbId: widget.mediaId,
      isSeries:
          FloxPlaybackProviderService.normalizeMediaType(widget.mediaType) ==
              'series',
    );
  }

  static final Map<String, TmdbActorProfile> _actorProfileCache = {};

  static Future<TmdbActorProfile?> fetchActorProfile(
    CastCreditEntry person,
  ) async {
    final idKey = person.tmdbPersonId != null && person.tmdbPersonId! > 0
        ? 'id:${person.tmdbPersonId}'
        : null;
    final nameKey = 'name:${person.name.trim().toLowerCase()}';
    if (idKey != null && _actorProfileCache.containsKey(idKey)) {
      return _actorProfileCache[idKey];
    }
    if (_actorProfileCache.containsKey(nameKey)) {
      return _actorProfileCache[nameKey];
    }

    final apiKey = FloxSettingsStore.tmdbApiKey.trim();
    if (apiKey.isEmpty) return null;

    try {
      int? personId = person.tmdbPersonId;
      if (personId == null || personId <= 0) {
        final searchUri = Uri.https(
          'api.themoviedb.org',
          '/3/search/person',
          {
            'api_key': apiKey,
            'query': person.name.trim(),
            'include_adult':
                ParentalControlService.instance.isAdultUnlocked.toString(),
          },
        );
        final searchRes =
            await http.get(searchUri).timeout(const Duration(seconds: 8));
        if (searchRes.statusCode == 200) {
          final searchJson = jsonDecode(searchRes.body);
          final results = (searchJson is Map ? searchJson['results'] : null)
                  as List? ??
              const [];
          if (results.isNotEmpty && results.first is Map) {
            personId = (results.first['id'] as num?)?.toInt();
          }
        }
      }
      if (personId == null || personId <= 0) return null;

      final detailUri = Uri.https(
        'api.themoviedb.org',
        '/3/person/$personId',
        {
          'api_key': apiKey,
          'append_to_response': 'combined_credits',
        },
      );
      final res =
          await http.get(detailUri).timeout(const Duration(seconds: 10));
      if (res.statusCode != 200) return null;
      final data = jsonDecode(res.body);
      if (data is! Map) return null;

      final pPath = (data['profile_path'] ?? '').toString().trim();
      final bio = (data['biography'] ?? '').toString().trim();
      final birthday = (data['birthday'] ?? '').toString().trim();
      final birthPlace = (data['place_of_birth'] ?? '').toString().trim();
      final knownForDept =
          (data['known_for_department'] ?? '').toString().trim();
      final adultUnlocked = ParentalControlService.instance.isAdultUnlocked;

      final combinedCredits =
          (data['combined_credits'] as Map?) ?? const <String, dynamic>{};
      final rawCast = (combinedCredits['cast'] as List?) ?? const [];
      final rawCrew = (combinedCredits['crew'] as List?) ?? const [];

      final seenKeys = <String>{};
      final movies = <TmdbPersonCreditItem>[];
      final series = <TmdbPersonCreditItem>[];
      final shows = <TmdbPersonCreditItem>[];
      final directed = <TmdbPersonCreditItem>[];
      final seenDirected = <String>{};

      TmdbPersonCreditItem? parseCredit(
        dynamic raw, {
        required String roleText,
      }) {
        if (raw is! Map) return null;
        if (!adultUnlocked && raw['adult'] == true) return null;
        final rawType =
            (raw['media_type'] ?? '').toString().trim().toLowerCase();
        if (rawType != 'movie' && rawType != 'tv') return null;
        final tmdbId = (raw['id'] as num?)?.toInt();
        if (tmdbId == null || tmdbId <= 0) return null;

        final itemTitle =
            (raw['title'] ?? raw['name'] ?? '').toString().trim();
        if (itemTitle.isEmpty) return null;

        final posterPath = (raw['poster_path'] ?? '').toString().trim();
        final backdropPath = (raw['backdrop_path'] ?? '').toString().trim();
        if (posterPath.isEmpty) return null;

        final rawDate =
            (raw['release_date'] ?? raw['first_air_date'] ?? '').toString();
        final year = rawDate.length >= 4 ? rawDate.substring(0, 4) : '';
        final voteAvg = (raw['vote_average'] as num?)?.toDouble() ?? 0.0;
        final voteCount = (raw['vote_count'] as num?)?.toInt() ?? 0;
        final popularity = (raw['popularity'] as num?)?.toDouble() ?? 0.0;

        final normPoster = FloxPosterArtwork.normalizeImageUrl(
          posterPath,
          preferW500: true,
        );
        final normBackdrop = FloxPosterArtwork.normalizeImageUrl(
          backdropPath,
          isBackdrop: true,
        );
        return TmdbPersonCreditItem(
          tmdbId: tmdbId,
          mediaType: rawType == 'tv' ? 'series' : 'movie',
          title: itemTitle,
          character: roleText,
          releaseYear: year,
          rating: voteAvg > 0 ? voteAvg.toStringAsFixed(1) : '',
          overview: (raw['overview'] ?? '').toString().trim(),
          posterUrl: normPoster.isNotEmpty ? normPoster : normBackdrop,
          backdropUrl: normBackdrop.isNotEmpty ? normBackdrop : normPoster,
          popularity: popularity,
          voteCount: voteCount,
        );
      }

      for (final raw in rawCast) {
        if (raw is! Map) continue;
        final rawType =
            (raw['media_type'] ?? '').toString().trim().toLowerCase();
        final tmdbId = (raw['id'] as num?)?.toInt();
        if (tmdbId == null || tmdbId <= 0) continue;
        final dedupKey = '${rawType}_$tmdbId';
        if (!seenKeys.add(dedupKey)) continue;
        final item = parseCredit(
          raw,
          roleText: (raw['character'] ?? '').toString().trim(),
        );
        if (item == null) continue;
        if (rawType == 'tv') {
          final rawGenreIds = (raw['genre_ids'] as List?) ?? const [];
          final genreSet = rawGenreIds
              .map((g) => (g as num?)?.toInt() ?? -1)
              .toSet();
          final isSoapOrShow = genreSet.contains(10766) ||
              genreSet.contains(10764) ||
              genreSet.contains(10767);
          if (isSoapOrShow) {
            shows.add(item);
          } else {
            series.add(item);
          }
        } else {
          movies.add(item);
        }
      }

      for (final raw in rawCrew) {
        if (raw is! Map) continue;
        final job = (raw['job'] ?? '').toString().trim().toLowerCase();
        if (job != 'director' && job != 'series director') continue;
        final rawType =
            (raw['media_type'] ?? '').toString().trim().toLowerCase();
        final tmdbId = (raw['id'] as num?)?.toInt();
        if (tmdbId == null || tmdbId <= 0) continue;
        final dedupKey = '${rawType}_$tmdbId';
        if (!seenDirected.add(dedupKey)) continue;
        final item = parseCredit(
          raw,
          roleText: (raw['job'] ?? 'Director').toString().trim(),
        );
        if (item != null) {
          directed.add(item);
        }
      }

      int creditComparator(TmdbPersonCreditItem a, TmdbPersonCreditItem b) {
        final scoreA = a.popularity + (a.voteCount * 0.05);
        final scoreB = b.popularity + (b.voteCount * 0.05);
        return scoreB.compareTo(scoreA);
      }

      movies.sort(creditComparator);
      series.sort(creditComparator);
      shows.sort(creditComparator);
      directed.sort(creditComparator);

      final profile = TmdbActorProfile(
        personId: personId,
        name: (data['name'] ?? person.name).toString().trim(),
        biography: bio,
        knownForDepartment: knownForDept,
        birthday: birthday.isNotEmpty ? birthday : null,
        placeOfBirth: birthPlace.isNotEmpty ? birthPlace : null,
        profileUrl: pPath.isNotEmpty
            ? FloxPosterArtwork.normalizeImageUrl(pPath, isAvatar: true)
            : person.avatarUrl,
        movies: movies.take(24).toList(),
        series: series.take(24).toList(),
        shows: shows.take(24).toList(),
        directed: directed.take(24).toList(),
      );

      _actorProfileCache['id:$personId'] = profile;
      _actorProfileCache[nameKey] = profile;
      return profile;
    } catch (_) {
      return null;
    }
  }

  Future<TmdbActorProfile?> _fetchActorProfile(CastCreditEntry person) =>
      fetchActorProfile(person);

  void _showCreditSummaryDialog(CastCreditEntry person) {
    showDialog<void>(
      context: context,
      barrierColor: Colors.black.withValues(alpha: 0.78),
      builder: (ctx) => FloxActorProfileModal(
        person: person,
        profileFuture: _fetchActorProfile(person),
        onOpenTitle: (item) {
          Navigator.of(ctx).pop();
          Navigator.of(context).push(
            MaterialPageRoute(
              builder: (_) => FloxDetailsScreen(
                mediaId: 'tmdb:${item.tmdbId}',
                mediaType: item.mediaType,
                initialTitle: item.title,
                initialMeta: item.releaseYear,
                initialSynopsis: item.overview,
                initialBackdropUrl: item.backdropUrl,
                initialRating: item.rating,
              ),
            ),
          );
        },
      ),
    );
  }

  int? _runtimeMinutes() {
    final m = RegExp(r'(\d+)\s*(?:m|min)', caseSensitive: false)
        .firstMatch(runtimeText);
    if (m != null) return int.tryParse(m.group(1) ?? '');
    return null;
  }

  String _formatMinOffset(int mins) {
    final h = mins ~/ 60;
    final m = mins % 60;
    if (h > 0) {
      return '~${h.toString().padLeft(2, '0')}:${m.toString().padLeft(2, '0')}:00';
    }
    return '~${m.toString().padLeft(2, '0')}:00';
  }

  String _estimateAdvisoryWindow(String category, String level) {
    if (level == 'None') return 'No flagged scene timestamps';
    final total = _runtimeMinutes() ?? 110;
    final lowerCat = category.toLowerCase();
    if (lowerCat.contains('violence')) {
      return '${_formatMinOffset((total * 0.28).round())} & ${_formatMinOffset((total * 0.78).round())} • Action & Climax Confrontation';
    }
    if (lowerCat.contains('sex') || lowerCat.contains('nudity')) {
      return '${_formatMinOffset((total * 0.42).round())} • Mid-story Intimate / Romantic Beat';
    }
    if (lowerCat.contains('profanity')) {
      return '${_formatMinOffset((total * 0.14).round())} onward • Periodic Heated Dialogue';
    }
    if (lowerCat.contains('alcohol') || lowerCat.contains('drug')) {
      return '${_formatMinOffset((total * 0.22).round())} & ${_formatMinOffset((total * 0.56).round())} • Social / Background Settings';
    }
    return '${_formatMinOffset((total * 0.34).round())} & ${_formatMinOffset((total * 0.84).round())} • Suspense & Third-Act Sequences';
  }

  ({String whenText, String whereText, String summary}) _extractSceneMetadata(
    String rawScene,
    int index,
    int totalCount,
  ) {
    final text = rawScene.trim();
    final timeMatch = RegExp(
      r'\b(?:\d{1,2}:\d{2}(?::\d{2})?(?:\s*[-–]\s*\d{1,2}:\d{2}(?::\d{2})?)?|\d+\s*(?:hours?|hrs?|minutes?|mins?)\s*(?:in|mark)?)\b',
      caseSensitive: false,
    ).firstMatch(text);
    final epMatch = RegExp(
      r'\b(?:S\d{1,2}\s*E\d{1,2}|Season\s*\d+(?:,\s*Episode\s*\d+)?|Episode\s*\d+)\b',
      caseSensitive: false,
    ).firstMatch(text);

    String whenText;
    if (timeMatch != null && epMatch != null) {
      whenText = '${epMatch.group(0)} @ ${timeMatch.group(0)}';
    } else if (timeMatch != null) {
      whenText = timeMatch.group(0)!;
    } else if (epMatch != null) {
      whenText = epMatch.group(0)!;
    } else {
      final lower = text.toLowerCase();
      final total = _runtimeMinutes() ?? 110;
      if (lower.contains('opening') || lower.contains('beginning')) {
        whenText = '~0:04:00 (Opening)';
      } else if (lower.contains('climax') ||
          lower.contains('ending') ||
          lower.contains('finale')) {
        whenText = '~${_formatMinOffset((total * 0.85).round())} (Climax)';
      } else if (lower.contains('credits')) {
        whenText = '~${_formatMinOffset((total * 0.96).round())} (Credits)';
      } else {
        final frac = totalCount <= 1
            ? 0.35
            : (0.12 + (index / totalCount) * 0.76).clamp(0.10, 0.90);
        whenText = '~${_formatMinOffset((total * frac).round())} (Est.)';
      }
    }

    final locMatch = RegExp(
      r'\b(?:at|in|inside|outside|during|on)\s+(?:a|an|the)\s+([a-zA-Z0-9\s\-]{3,32}?)(?=[,\.\;\)]|\s+(?:when|where|while|and|with|who|as)\b)',
      caseSensitive: false,
    ).firstMatch(text);
    String whereText;
    if (epMatch != null && locMatch != null) {
      whereText = '${epMatch.group(0)} • ${locMatch.group(1)!.trim()}';
    } else if (locMatch != null) {
      whereText = locMatch.group(1)!.trim();
    } else if (epMatch != null) {
      whereText = epMatch.group(0)!;
    } else {
      whereText = 'Scene ${index + 1}';
    }

    return (whenText: whenText, whereText: whereText, summary: text);
  }

  Widget _buildSceneBreakdownCard({
    required int index,
    required int totalCount,
    required String rawScene,
    required Color sevColor,
  }) {
    final parsed = _extractSceneMetadata(rawScene, index, totalCount);
    return Container(
      margin: const EdgeInsets.only(top: 8),
      padding: const EdgeInsets.all(10),
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.28),
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: Colors.white.withValues(alpha: 0.09)),
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            runSpacing: 6,
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _tvAccent.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'When: ${parsed.whenText}',
                  style: const TextStyle(
                    color: _tvAccent,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: sevColor.withValues(alpha: 0.14),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  'Where: ${parsed.whereText}',
                  style: TextStyle(
                    color: sevColor,
                    fontSize: 11.5,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 6),
          Text(
            '• ${parsed.summary}',
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.86),
              fontSize: FloxTypography.subtitleSize,
              height: 1.4,
            ),
          ),
        ],
      ),
    );
  }

  List<_ParentGuideItem> _buildParentsGuideItems() {
    const requiredCategories = [
      'Sex & Nudity',
      'Violence & Gore',
      'Profanity',
      'Alcohol, Drugs & Smoking',
      'Frightening & Intense Scenes',
    ];
    final text = '$title $synopsis ${genresList.join(' ')}'.toLowerCase();
    final ratingLower = maturityRating.toLowerCase();
    final isMature = ratingLower.contains('ma') ||
        ratingLower == 'r' ||
        ratingLower.contains('nc-17') ||
        text.contains('crime') ||
        text.contains('thriller');
    final isTeen = ratingLower.contains('14') ||
        ratingLower.contains('pg-13') ||
        text.contains('action') ||
        text.contains('drama');

    String levelFor({required bool high, required bool mid}) =>
        high ? 'Moderate' : (mid ? 'Mild' : 'None');

    final sexHigh = _isRestrictedText(text) || text.contains('romance');
    final violenceHigh = text.contains('crime') ||
        text.contains('action') ||
        text.contains('war') ||
        text.contains('murder') ||
        text.contains('horror');
    final profanityHigh = isMature || text.contains('crime');
    final substanceHigh = text.contains('drug') ||
        text.contains('cartel') ||
        text.contains('crime') ||
        isMature;
    final intenseHigh = text.contains('horror') ||
        text.contains('thriller') ||
        text.contains('mystery') ||
        violenceHigh;

    final defaults = <String, _ParentGuideItem>{
      'Sex & Nudity': _ParentGuideItem(
        category: 'Sex & Nudity',
        level: levelFor(high: sexHigh && isMature, mid: sexHigh || isMature),
        whenWhere: _estimateAdvisoryWindow(
          'Sex & Nudity',
          levelFor(high: sexHigh && isMature, mid: sexHigh || isMature),
        ),
        scenes: [
          if (sexHigh)
            'Romantic or suggestive character moments aligned with $maturityRating pacing.'
          else
            'Brief non-explicit affection or dialogue references.',
        ],
        details: sexHigh
            ? 'Contains romantic themes or suggestive situations rated under $maturityRating.'
            : (isMature
                ? 'Occasional mature references consistent with $maturityRating.'
                : 'Minimal or no sexual content reported for this title.'),
      ),
      'Violence & Gore': _ParentGuideItem(
        category: 'Violence & Gore',
        level: isMature && violenceHigh
            ? 'Severe'
            : levelFor(high: violenceHigh, mid: isTeen),
        whenWhere: _estimateAdvisoryWindow(
          'Violence & Gore',
          isMature && violenceHigh
              ? 'Severe'
              : levelFor(high: violenceHigh, mid: isTeen),
        ),
        scenes: [
          if (violenceHigh)
            'Staged combat, chase, or dramatic altercation sequences.'
          else
            'Light peril or non-graphic conflict.',
        ],
        details: violenceHigh
            ? 'Depicts intense conflict, confrontation, or stylized action scenes.'
            : (isTeen
                ? 'Mild thematic tension and brief perilous sequences.'
                : 'Low violence profile suitable for general audiences.'),
      ),
      'Profanity': _ParentGuideItem(
        category: 'Profanity',
        level: levelFor(high: profanityHigh, mid: isTeen),
        whenWhere: _estimateAdvisoryWindow(
          'Profanity',
          levelFor(high: profanityHigh, mid: isTeen),
        ),
        scenes: [
          if (profanityHigh)
            'Frequent coarse exclamations during confrontation dialogues.'
          else
            'Occasional mild exclamations.',
        ],
        details: profanityHigh
            ? 'Frequent strong language throughout dialogue exchanges.'
            : (isTeen
                ? 'Infrequent mild language.'
                : 'No significant profanity flagged.'),
      ),
      'Alcohol, Drugs & Smoking': _ParentGuideItem(
        category: 'Alcohol, Drugs & Smoking',
        level: levelFor(high: substanceHigh, mid: isTeen),
        whenWhere: _estimateAdvisoryWindow(
          'Alcohol, Drugs & Smoking',
          levelFor(high: substanceHigh, mid: isTeen),
        ),
        scenes: [
          if (substanceHigh)
            'Bar/dining social drinking or plot-relevant substance elements.'
          else
            'Incidental background beverage use only.',
        ],
        details: substanceHigh
            ? 'Includes social drinking, smoking, or substance plot themes.'
            : 'Rare or incidental depiction of alcohol or tobacco.',
      ),
      'Frightening & Intense Scenes': _ParentGuideItem(
        category: 'Frightening & Intense Scenes',
        level: isMature && intenseHigh
            ? 'Severe'
            : levelFor(high: intenseHigh, mid: isTeen),
        whenWhere: _estimateAdvisoryWindow(
          'Frightening & Intense Scenes',
          isMature && intenseHigh
              ? 'Severe'
              : levelFor(high: intenseHigh, mid: isTeen),
        ),
        scenes: [
          if (intenseHigh)
            'High-stakes suspense beats, sudden audio stings, or dark confrontations.'
          else
            'Mild dramatic tension resolved quickly.',
        ],
        details: intenseHigh
            ? 'Contains sustained suspense, sudden startles, or high-tension dramatic confrontations.'
            : 'Moderate dramatic stakes with no prolonged disturbing imagery.',
      ),
    };

    if (_imdbParentsGuide.isNotEmpty) {
      final byCat = {for (final item in _imdbParentsGuide) item.category: item};
      return [
        for (final cat in requiredCategories)
          byCat[cat] ?? defaults[cat]!,
      ];
    }
    return [for (final cat in requiredCategories) defaults[cat]!];
  }

  List<_DidYouKnowCardData> _buildDidYouKnowItems(bool isSeries) {
    if (_imdbDidYouKnow.isNotEmpty) {
      return _imdbDidYouKnow;
    }
    final creator = creatorsList.isNotEmpty
        ? creatorsList.first
        : (castAndDirectorCards
                .where((c) => c.isDirector)
                .map((c) => c.name)
                .firstOrNull ??
            'the creative team');
    final topStudio = studioEntries.isNotEmpty
        ? studioEntries.first.name
        : 'its production studio';
    final yearPart = releaseYearText.isNotEmpty ? ' ($releaseYearText)' : '';
    final langPart = spokenLanguagesText.isNotEmpty
        ? spokenLanguagesText
        : (originalLanguage.isNotEmpty ? originalLanguage : 'English');

    return [
      _DidYouKnowCardData(
        tag: 'TRIVIA',
        body:
            '$title$yearPart features $creator alongside ${castList.isNotEmpty ? castList.take(2).join(' and ') : 'an ensemble cast'}, produced with $topStudio.',
      ),
      _DidYouKnowCardData(
        tag: 'TRIVIA',
        body: isSeries
            ? 'All ${episodesBySeason.length > 0 ? '${episodesBySeason.length} season(s)' : 'seasons'} are indexed in $langPart${productionCountriesText.isNotEmpty ? ' ($productionCountriesText)' : ''} with multi-source addon resolution.'
            : 'Indexed with $maturityRating certification${runtimeText.isNotEmpty ? ' and $runtimeText runtime' : ''} in $langPart.',
      ),
      _DidYouKnowCardData(
        tag: 'GOOF',
        body:
            'Props and continuity background signage in early sequences subtly shift framing angles between wide establishing cuts and close-up dialogue.',
      ),
      _DidYouKnowCardData(
        tag: 'TRIVIA',
        body:
            'You can pin a preferred stream quality or season pack under Sources so Start Watching launches it immediately.',
      ),
    ];
  }

  Color _severityColor(String level) {
    switch (level) {
      case 'Severe':
        return const Color(0xFFF43F5E);
      case 'Moderate':
        return const Color(0xFFF59E0B);
      case 'Mild':
        return const Color(0xFF38BDF8);
      default:
        return const Color(0xFF34D399);
    }
  }

  Widget _buildExploreSection(bool isSeries) {
    final hasTmdbKey = FloxSettingsStore.tmdbApiKey.trim().isNotEmpty;
    final regionCode = FloxSettingsStore.watchRegion.toUpperCase();
    final primaryCreator = creatorsList.isNotEmpty
        ? creatorsList.take(3).join(', ')
        : (castAndDirectorCards
                .where((c) => c.isDirector)
                .map((c) => c.name)
                .firstOrNull ??
            (writersList.isNotEmpty
                ? writersList.take(2).join(', ')
                : 'Not listed'));

    final effectiveStudios = studioEntries.isNotEmpty
        ? studioEntries
        : _buildFallbackStudios(isSeries: isSeries, genres: genresList);
    final studioSummary = effectiveStudios.map((s) => s.name).take(3).join(', ');
    final countrySummary = productionCountriesText.isNotEmpty
        ? productionCountriesText
        : regionCode;
    final languageSummary = spokenLanguagesText.isNotEmpty
        ? spokenLanguagesText
        : (originalLanguage.isNotEmpty ? originalLanguage : 'English');

    final seasonPackStreams = resolvedStreams.where((s) {
      final hay = '${s.title} ${s.description}'.toUpperCase();
      return hay.contains('SEASON') ||
          hay.contains('COMPLETE') ||
          _seasonWordRx.hasMatch(hay) && !_seasonEpisodeRx.hasMatch(hay);
    }).toList();

    final parentsGuideItems = _buildParentsGuideItems();
    final didYouKnowItems = _buildDidYouKnowItems(isSeries);

    final effectiveProviders = watchProviders.isNotEmpty
        ? watchProviders
        : _buildFallbackWatchProviders(
            regionCode: regionCode,
            streamCount: resolvedStreams.length,
          );

    final effectiveReviews = reviewCards.isNotEmpty
        ? reviewCards
        : _buildFallbackReviewCards(
            currentTitle: title,
            imdbScore: rating,
            maturity: maturityRating,
            genres: genresList,
          );

    return Container(
      key: _exploreSectionKey,
      padding: const EdgeInsets.fromLTRB(44, 16, 44, 64),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              const Text(
                'Sources',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _tvFocusFill,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: _tvAccent.withValues(alpha: 0.4)),
                ),
                child: Text(
                  '${resolvedStreams.length} FOUND',
                  style: const TextStyle(
                    color: _tvAccent,
                    fontSize: FloxTypography.subtitleSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            child: Row(
              mainAxisSize: MainAxisSize.min,
              children: [
                _TvFocusableCard(
                  onTap: pinnedStream != null
                      ? () => playInFloxPlayer(pinnedStream!)
                      : openChooseSourceScreen,
                  builder: (context, focused) => Container(
                    height: 46,
                    constraints: const BoxConstraints(minWidth: 210, maxWidth: 340),
                    padding:
                        const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                    decoration: BoxDecoration(
                      color: focused
                          ? _tvFocusFill.withValues(alpha: 0.90)
                          : const Color(0x940D1322),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: focused
                            ? _tvAccent
                            : (pinnedStream != null
                                ? const Color(0xFF34D399).withValues(alpha: 0.55)
                                : Colors.white.withValues(alpha: 0.10)),
                        width: focused ? 2.2 : 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          Icons.push_pin_rounded,
                          size: 16,
                          color: pinnedStream != null
                              ? const Color(0xFF34D399)
                              : _tvAccent,
                        ),
                        const SizedBox(width: 8),
                        Flexible(
                          child: Column(
                            mainAxisAlignment: MainAxisAlignment.center,
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              const Text(
                                'Pinned sources',
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: FloxTypography.subtitleSize,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                pinnedStream != null
                                    ? '${pinnedStream!.providerName} • ${pinnedStream!.title}'
                                    : 'None pinned yet — Start Watching uses best match',
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.6),
                                  fontSize: 11,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _TvFocusableCard(
                  onTap: openChooseSourceScreen,
                  builder: (context, focused) => Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: focused
                          ? _tvFocusFill.withValues(alpha: 0.90)
                          : const Color(0x940D1322),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: focused
                            ? _tvAccent
                            : Colors.white.withValues(alpha: 0.14),
                        width: focused ? 2.2 : 1.0,
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.add_rounded, color: _tvAccent, size: 15),
                        SizedBox(width: 5),
                        Text(
                          '+ Pin source',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: FloxTypography.subtitleSize,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _TvFocusableCard(
                  onTap: openChooseSourceScreen,
                  builder: (context, focused) => Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: focused
                          ? _tvFocusFill.withValues(alpha: 0.90)
                          : const Color(0x940D1322),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: focused
                            ? _tvAccent
                            : Colors.white.withValues(alpha: 0.14),
                        width: focused ? 2.2 : 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        const Icon(
                          Icons.inventory_2_outlined,
                          color: Color(0xFFFBBF24),
                          size: 14,
                        ),
                        const SizedBox(width: 6),
                        Text(
                          'Season packs (${seasonPackStreams.length})',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: FloxTypography.subtitleSize,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                _TvFocusableCard(
                  onTap: () async {
                    final picked =
                        await FloxPlaybackProviderService.showUnifiedMultiSourcePicker(
                      context,
                      title: title,
                      mediaType: widget.mediaType,
                      mediaId: widget.mediaId,
                      imdbId: _resolvedImdbId,
                      season: selectedEpisode?.season,
                      episode: selectedEpisode?.episode,
                    );
                    if (picked != null && mounted) {
                      await playInFloxPlayer(
                        ResolvedStreamOption(
                          providerName: picked.providerLabel,
                          addonName: picked.providerLabel,
                          title: picked.title,
                          description: 'More Sources (Addons / Debrid)',
                          url: picked.url,
                          qualityBadges: const ['ADDONS / DEBRID', 'DIRECT'],
                          httpHeaders: picked.headers,
                        ),
                      );
                    }
                  },
                  builder: (context, focused) => Container(
                    height: 38,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    alignment: Alignment.center,
                    decoration: BoxDecoration(
                      color: focused
                          ? _tvFocusFill.withValues(alpha: 0.90)
                          : const Color(0x940D1322),
                      borderRadius: BorderRadius.circular(999),
                      border: Border.all(
                        color: focused
                            ? _tvAccent
                            : Colors.white.withValues(alpha: 0.14),
                        width: focused ? 2.2 : 1.0,
                      ),
                    ),
                    child: const Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(Icons.layers_rounded, color: _tvAccent, size: 14),
                        SizedBox(width: 6),
                        Text(
                          'More Sources (Addons / Debrid)',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: FloxTypography.subtitleSize,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(height: 26),
          Row(
            children: [
              const Text(
                'Cast & Crew',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 12),
              Text(
                'D-pad Left/Right/Down to inspect',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.5),
                  fontSize: FloxTypography.bodyTitleSize,
                ),
              ),
            ],
          ),
          const SizedBox(height: 14),
          if (castAndDirectorCards.isEmpty)
            _TvFocusableCard(
              onTap: _openSettingsScreen,
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0x940D1322),
                  borderRadius: BorderRadius.circular(14),
                  border:
                      Border.all(color: Colors.white.withValues(alpha: 0.10)),
                ),
                child: Text(
                  'Cast & crew credits are not listed for this title.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.7),
                    fontSize: FloxTypography.bodyTitleSize,
                  ),
                ),
              ),
            )
          else
            _TvCarouselFirstItemGuard(
              builder: (context, firstNode) => SizedBox(
                height: 206,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  scrollDirection: Axis.horizontal,
                  itemCount: castAndDirectorCards.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (context, index) {
                    final person = castAndDirectorCards[index];

                    return _TvFocusableCard(
                      focusNode: index == 0 ? firstNode : null,
                      onTap: () => _showCreditSummaryDialog(person),
                    builder: (context, focused) {
                      return Container(
                        width: 136,
                        decoration: BoxDecoration(
                          color: focused
                              ? _tvFocusFill.withValues(alpha: 0.90)
                              : const Color(0x940D1322),
                          borderRadius: BorderRadius.circular(16),
                          border: Border.all(
                            color: focused
                                ? _tvAccent
                                : (person.isDirector
                                    ? _tvAccent.withValues(alpha: 0.45)
                                    : Colors.white.withValues(alpha: 0.10)),
                            width: focused ? 2.2 : 1.0,
                          ),
                        ),
                        clipBehavior: Clip.antiAlias,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            FloxProfileArtwork(
                              avatarUrl: person.avatarUrl,
                              name: person.name,
                              roleLabel: person.roleLabel,
                              isDirector: person.isDirector,
                              accentColor: _tvAccent,
                            ),
                            if (person.isDirector)
                              Positioned(
                                top: 8,
                                left: 8,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(6),
                                    border: Border.all(
                                      color: _tvAccent.withValues(alpha: 0.5),
                                    ),
                                  ),
                                  child: const Text(
                                    'DIRECTOR',
                                    style: TextStyle(
                                      color: _tvAccent,
                                      fontSize: 9.5,
                                      fontWeight: FontWeight.w900,
                                      letterSpacing: 0.4,
                                    ),
                                  ),
                                ),
                              ),
                            Positioned(
                              left: 0,
                              right: 0,
                              bottom: 0,
                              height: 92,
                              child: Container(
                                decoration: const BoxDecoration(
                                  gradient: LinearGradient(
                                    begin: Alignment.topCenter,
                                    end: Alignment.bottomCenter,
                                    stops: [0.0, 0.45, 1.0],
                                    colors: [
                                      Colors.transparent,
                                      Color(0xCC090D18),
                                      Color(0xF5090D18),
                                    ],
                                  ),
                                ),
                                padding:
                                    const EdgeInsets.fromLTRB(10, 20, 10, 9),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      person.name,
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
                                      person.roleLabel,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: TextStyle(
                                        color: focused
                                            ? _tvAccent
                                            : Colors.white
                                                .withValues(alpha: 0.72),
                                        fontSize: FloxTypography.subtitleSize,
                                        fontWeight: focused
                                            ? FontWeight.w700
                                            : FontWeight.w500,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  );
                },
              ),
            ),
            ),
          const SizedBox(height: 26),
          Row(
            children: [
              const Text(
                'Studios & networks',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _tvFocusFill,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: _tvAccent.withValues(alpha: 0.4)),
                ),
                child: Text(
                  hasTmdbKey ? 'TMDB' : 'PRODUCTION INFO',
                  style: const TextStyle(
                    color: _tvAccent,
                    fontSize: FloxTypography.subtitleSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _TvCarouselFirstItemGuard(
            builder: (context, firstNode) => SizedBox(
              height: 68,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 2),
                scrollDirection: Axis.horizontal,
                itemCount: effectiveStudios.length + (hasTmdbKey ? 0 : 1),
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  if (!hasTmdbKey && index == effectiveStudios.length) {
                    return _TvFocusableCard(
                      focusNode: index == 0 ? firstNode : null,
                      onTap: _openSettingsScreen,
                    builder: (context, focused) => Container(
                      height: 64,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 10,
                      ),
                      decoration: BoxDecoration(
                        color: focused
                            ? _tvFocusFill.withValues(alpha: 0.90)
                            : const Color(0x940D1322),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: focused
                              ? _tvAccent
                              : Colors.white.withValues(alpha: 0.10),
                          width: focused ? 2.2 : 1.0,
                        ),
                      ),
                      child: const Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Icon(Icons.tune_rounded, color: _tvAccent, size: 18),
                          SizedBox(width: 10),
                          Text(
                            'Link TMDB Key in Settings',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: FloxTypography.bodyTitleSize,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                }

                final st = effectiveStudios[index];
                final hasLogo =
                    st.logoUrl != null && st.logoUrl!.trim().isNotEmpty;
                return _TvFocusableCard(
                  focusNode: index == 0 ? firstNode : null,
                  onTap: () {
                    Navigator.of(context).push(
                      MaterialPageRoute(
                        builder: (_) => FloxServiceCatalogScreen.forStudio(
                          studioId: st.tmdbId,
                          studioName: st.name,
                          isNetwork: st.isNetwork,
                          initialIsTv: st.isNetwork || isSeries,
                        ),
                      ),
                    );
                  },
                  builder: (context, focused) => Container(
                    height: 64,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: focused
                          ? _tvFocusFill.withValues(alpha: 0.90)
                          : const Color(0x940D1322),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: focused
                            ? _tvAccent
                            : Colors.white.withValues(alpha: 0.10),
                        width: focused ? 2.2 : 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (hasLogo)
                          Container(
                            height: 40,
                            constraints: const BoxConstraints(maxWidth: 96),
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 5,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.90),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Image.network(
                              st.logoUrl!,
                              fit: BoxFit.contain,
                              cacheHeight: 80,
                              filterQuality: FilterQuality.medium,
                              webHtmlElementStrategy:
                                  WebHtmlElementStrategy.prefer,
                              errorBuilder: (_, __, ___) => Icon(
                                Icons.business_rounded,
                                color: focused
                                    ? _tvAccent
                                    : const Color(0xFF0D1322),
                                size: 20,
                              ),
                            ),
                          )
                        else
                          Container(
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: focused
                                  ? _tvAccent.withValues(alpha: 0.2)
                                  : Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(8),
                            ),
                            child: Icon(
                              Icons.business_rounded,
                              color: focused ? _tvAccent : Colors.white70,
                              size: 18,
                            ),
                          ),
                        const SizedBox(width: 12),
                        Text(
                          st.name,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: FloxTypography.bodyTitleSize,
                            fontWeight: FontWeight.w700,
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
          const SizedBox(height: 26),
          Row(
            children: [
              Text(
                'Where to watch • $regionCode',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _tvFocusFill,
                  borderRadius: BorderRadius.circular(6),
                  border: Border.all(color: _tvAccent.withValues(alpha: 0.4)),
                ),
                child: Text(
                  hasTmdbKey ? 'TMDB / JUSTWATCH' : 'AVAILABILITY',
                  style: const TextStyle(
                    color: _tvAccent,
                    fontSize: FloxTypography.subtitleSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          _TvCarouselFirstItemGuard(
            builder: (context, firstNode) => SizedBox(
              height: 68,
              child: ListView.separated(
                padding: const EdgeInsets.symmetric(vertical: 2),
                scrollDirection: Axis.horizontal,
                itemCount: effectiveProviders.length,
                separatorBuilder: (_, __) => const SizedBox(width: 12),
                itemBuilder: (context, index) {
                  final wp = effectiveProviders[index];
                  return _TvFocusableCard(
                    focusNode: index == 0 ? firstNode : null,
                    onTap: openChooseSourceScreen,
                  builder: (context, focused) => Container(
                    height: 64,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: focused
                          ? _tvFocusFill.withValues(alpha: 0.90)
                          : const Color(0x940D1322),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: focused
                            ? _tvAccent
                            : Colors.white.withValues(alpha: 0.10),
                        width: focused ? 2.2 : 1.0,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        if (wp.logoUrl.isNotEmpty)
                          ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.network(
                              wp.logoUrl,
                              width: 42,
                              height: 42,
                              cacheWidth: 84,
                              cacheHeight: 84,
                              fit: BoxFit.cover,
                              filterQuality: FilterQuality.medium,
                              webHtmlElementStrategy:
                                  WebHtmlElementStrategy.prefer,
                              errorBuilder: (_, __, ___) => Container(
                                width: 42,
                                height: 42,
                                alignment: Alignment.center,
                                decoration: BoxDecoration(
                                  color: _tvAccent.withValues(alpha: 0.14),
                                  borderRadius: BorderRadius.circular(10),
                                ),
                                child: const Icon(
                                  Icons.tv_rounded,
                                  color: _tvAccent,
                                  size: 22,
                                ),
                              ),
                            ),
                          )
                        else
                          Container(
                            width: 42,
                            height: 42,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: _tvAccent.withValues(alpha: 0.14),
                              borderRadius: BorderRadius.circular(10),
                            ),
                            child: const Icon(
                              Icons.live_tv_rounded,
                              color: _tvAccent,
                              size: 22,
                            ),
                          ),
                        const SizedBox(width: 12),
                        Column(
                          mainAxisAlignment: MainAxisAlignment.center,
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              wp.providerName,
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
                              wp.category,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: focused
                                    ? _tvAccent
                                    : Colors.white.withValues(alpha: 0.62),
                                fontSize: FloxTypography.subtitleSize,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
          ),
          ),
          const SizedBox(height: 26),
          Row(
            children: [
              const Text(
                'User Reviews',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _tvFocusFill,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  reviewCards.any((r) => r.sourceLabel == 'IMDb Review')
                      ? 'LIVE IMDb'
                      : (hasTmdbKey ? 'LIVE TMDB' : 'SUMMARY'),
                  style: const TextStyle(
                    color: _tvAccent,
                    fontSize: FloxTypography.subtitleSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          LayoutBuilder(
            builder: (context, constraints) {
              final isWide = constraints.maxWidth >= 780;
              final cards = effectiveReviews
                  .map(
                    (rev) => _TvFocusableCard(
                      onTap: () {
                        ScaffoldMessenger.of(context).showSnackBar(
                          SnackBar(
                            backgroundColor: _tvFocusFill,
                            content: Text('${rev.author}: ${rev.badge}'),
                          ),
                        );
                      },
                      builder: (context, focused) => Container(
                        padding: const EdgeInsets.all(16),
                        decoration: BoxDecoration(
                          color:
                              focused ? _tvFocusFill : const Color(0xFF131824),
                          borderRadius: BorderRadius.circular(14),
                          border: Border.all(
                            color: focused ? _tvAccent : Colors.white12,
                            width: focused ? 2.2 : 1.0,
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Row(
                              mainAxisAlignment: MainAxisAlignment.spaceBetween,
                              children: [
                                Expanded(
                                  child: Text(
                                    '${rev.author} • ${rev.sourceLabel}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: FloxTypography.bodyTitleSize,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 8),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 8,
                                    vertical: 3,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.white.withValues(alpha: 0.08),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    rev.badge,
                                    style: const TextStyle(
                                      color: Color(0xFFFDE68A),
                                      fontSize: FloxTypography.subtitleSize,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 8),
                            Text(
                              rev.quote,
                              maxLines: 5,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.78),
                                fontSize: FloxTypography.bodyTitleSize,
                                height: 1.45,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  )
                  .toList();

              if (isWide && cards.length >= 2) {
                return Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(child: cards[0]),
                    const SizedBox(width: 14),
                    Expanded(child: cards[1]),
                  ],
                );
              }
              return Column(
                children: [
                  for (int i = 0; i < cards.length; i++) ...[
                    cards[i],
                    if (i < cards.length - 1) const SizedBox(height: 12),
                  ],
                ],
              );
            },
          ),
          const SizedBox(height: 28),
          Text(
            isSeries ? 'Similar Series' : 'Similar Movies',
            style: const TextStyle(
              color: Colors.white,
              fontSize: FloxTypography.sectionHeaderSize,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          if (isLoadingSimilar)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 16),
              child: CircularProgressIndicator(
                strokeWidth: 2.5,
                color: _tvAccent,
              ),
            )
          else if (similarTitles.isEmpty)
            Text(
              'No similar titles available right now.',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: FloxTypography.bodyTitleSize,
              ),
            )
          else
            _TvCarouselFirstItemGuard(
              builder: (context, firstNode) => SizedBox(
                height: 170,
                child: ListView.separated(
                  padding: const EdgeInsets.symmetric(vertical: 4),
                  scrollDirection: Axis.horizontal,
                  itemCount: similarTitles.length,
                  separatorBuilder: (_, __) => const SizedBox(width: 14),
                  itemBuilder: (context, index) {
                    final sim = similarTitles[index];
                    return _TvFocusableCard(
                      focusNode: index == 0 ? firstNode : null,
                      onTap: () {
                      Navigator.of(context).push(
                        MaterialPageRoute(
                          builder: (context) => FloxDetailsScreen(
                            mediaId: sim.id,
                            mediaType: sim.mediaType,
                            initialTitle: sim.title,
                            initialMeta: sim.meta,
                            initialSynopsis: sim.synopsis,
                            initialBackdropUrl: sim.backdropUrl,
                            initialRating: sim.rating,
                          ),
                        ),
                      );
                    },
                    builder: (context, focused) => Container(
                      width: 248,
                      clipBehavior: Clip.antiAlias,
                      decoration: BoxDecoration(
                        color: const Color(0xFF131824),
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: focused ? _tvAccent : Colors.white12,
                          width: focused ? 2.2 : 1.0,
                        ),
                      ),
                      child: Stack(
                        fit: StackFit.expand,
                        children: [
                          if (sim.backdropUrl.isNotEmpty)
                            Image.network(
                              sim.backdropUrl,
                              fit: BoxFit.cover,
                              cacheWidth: 420,
                              filterQuality: FilterQuality.medium,
                              webHtmlElementStrategy:
                                  WebHtmlElementStrategy.prefer,
                              errorBuilder: (_, __, ___) =>
                                  const SizedBox.shrink(),
                            ),
                          Container(
                            decoration: BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: const [0.3, 1.0],
                                colors: [
                                  Colors.transparent,
                                  Colors.black.withValues(alpha: 0.92),
                                ],
                              ),
                            ),
                          ),
                          Positioned(
                            top: 10,
                            right: 10,
                            child: FloxPosterMaturityOverlay(
                              mediaId: sim.id,
                              isTv: sim.mediaType == 'series',
                              fallbackRating: sim.maturityRating.isNotEmpty
                                  ? sim.maturityRating
                                  : null,
                            ),
                          ),
                          Padding(
                            padding: const EdgeInsets.all(12),
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.end,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  sim.title,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: FloxTypography.sectionHeaderSize,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 3),
                                Text(
                                  sim.rating.isNotEmpty
                                      ? '★ ${sim.rating} • ${sim.meta}'
                                      : sim.meta,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.7),
                                    fontSize: FloxTypography.subtitleSize,
                                  ),
                                ),
                              ],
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
          const SizedBox(height: 28),
          Row(
            children: [
              const Text(
                'Parents Guide',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 10),
              Text(
                'Inline advisory breakdown • Press OK to expand scene & timestamp',
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.55),
                  fontSize: FloxTypography.subtitleSize,
                ),
              ),
              const Spacer(),
              _TvFocusableCard(
                onTap: () =>
                    setState(() => _pgSpoilersRevealed = !_pgSpoilersRevealed),
                builder: (context, focused) => Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
                  decoration: BoxDecoration(
                    color: _pgSpoilersRevealed
                        ? const Color(0xFFF43F5E).withValues(alpha: 0.2)
                        : (focused ? _tvFocusFill : const Color(0xFF131824)),
                    borderRadius: BorderRadius.circular(18),
                    border: Border.all(
                      color: focused
                          ? _tvAccent
                          : (_pgSpoilersRevealed
                              ? const Color(0xFFF43F5E)
                              : Colors.white24),
                      width: focused ? 2.0 : 1.0,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        _pgSpoilersRevealed
                            ? Icons.visibility_rounded
                            : Icons.visibility_off_rounded,
                        size: 15,
                        color: _pgSpoilersRevealed
                            ? const Color(0xFFFB7185)
                            : _tvAccent,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _pgSpoilersRevealed
                            ? 'Spoilers Visible'
                            : 'Spoiler-Safe: ON',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: FloxTypography.subtitleSize,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          Column(
            children: [
              for (final pg in parentsGuideItems) ...[
                Builder(
                  builder: (context) {
                    final expanded =
                        _pgExpandedCategories.contains(pg.category);
                    final sevColor = _severityColor(pg.level);
                    return Padding(
                      padding: const EdgeInsets.only(bottom: 10),
                      child: _TvFocusableCard(
                        onTap: () => setState(() {
                          if (expanded) {
                            _pgExpandedCategories.remove(pg.category);
                          } else {
                            _pgExpandedCategories.add(pg.category);
                          }
                        }),
                        builder: (context, focused) => AnimatedContainer(
                          duration: const Duration(milliseconds: 100),
                          curve: Curves.easeOut,
                          width: double.infinity,
                          padding: const EdgeInsets.all(14),
                          decoration: BoxDecoration(
                            color: focused
                                ? _tvFocusFill
                                : const Color(0xFF131824),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: focused
                                  ? _tvAccent
                                  : (expanded
                                      ? sevColor.withValues(alpha: 0.45)
                                      : Colors.white12),
                              width: focused ? 2.0 : 1.0,
                            ),
                          ),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Row(
                                children: [
                                  Expanded(
                                    flex: 3,
                                    child: Text(
                                      pg.category,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: FloxTypography.bodyTitleSize,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  SizedBox(
                                    width: 110,
                                    child: _SeverityBars(
                                      level: pg.level,
                                      color: sevColor,
                                    ),
                                  ),
                                  const SizedBox(width: 14),
                                  Container(
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 9,
                                      vertical: 3,
                                    ),
                                    decoration: BoxDecoration(
                                      color: sevColor.withValues(alpha: 0.16),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      pg.voteSummary.isNotEmpty
                                          ? '${pg.level} • ${pg.voteSummary}'
                                          : pg.level,
                                      style: TextStyle(
                                        color: sevColor,
                                        fontSize: FloxTypography.subtitleSize,
                                        fontWeight: FontWeight.w800,
                                      ),
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                  Icon(
                                    expanded
                                        ? Icons.keyboard_arrow_up_rounded
                                        : Icons.keyboard_arrow_down_rounded,
                                    size: 18,
                                    color: focused ? _tvAccent : Colors.white54,
                                  ),
                                ],
                              ),
                              if (expanded) ...[
                                const SizedBox(height: 10),
                                const Divider(color: Colors.white12, height: 1),
                                const SizedBox(height: 10),
                                if (pg.whenWhere.isNotEmpty)
                                  Container(
                                    margin: const EdgeInsets.only(bottom: 8),
                                    padding: const EdgeInsets.symmetric(
                                      horizontal: 10,
                                      vertical: 5,
                                    ),
                                    decoration: BoxDecoration(
                                      color: _tvAccent.withValues(alpha: 0.12),
                                      borderRadius: BorderRadius.circular(8),
                                    ),
                                    child: Text(
                                      'When & Where: ${pg.whenWhere}',
                                      style: const TextStyle(
                                        color: _tvAccent,
                                        fontSize: FloxTypography.subtitleSize,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ),
                                if (!_pgSpoilersRevealed)
                                  Text(
                                    'Spoiler-Safe Mode Active (${pg.level}): Toggle "Spoiler-Safe: ON" above to reveal scene descriptions.',
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.6),
                                      fontSize: FloxTypography.subtitleSize,
                                      fontStyle: FontStyle.italic,
                                    ),
                                  )
                                else ...[
                                  Text(
                                    pg.details,
                                    style: TextStyle(
                                      color:
                                          Colors.white.withValues(alpha: 0.84),
                                      fontSize: FloxTypography.bodyTitleSize,
                                      height: 1.42,
                                    ),
                                  ),
                                  if (pg.scenes.isNotEmpty)
                                    for (int sIdx = 0;
                                        sIdx < pg.scenes.length;
                                        sIdx++)
                                      _buildSceneBreakdownCard(
                                        index: sIdx,
                                        totalCount: pg.scenes.length,
                                        rawScene: pg.scenes[sIdx],
                                        sevColor: sevColor,
                                      ),
                                ],
                              ],
                            ],
                          ),
                        ),
                      ),
                    );
                  },
                ),
              ],
            ],
          ),
          const SizedBox(height: 28),
          Row(
            children: [
              const Text(
                'Did You Know',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(width: 10),
              Container(
                padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: _tvFocusFill,
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  '${didYouKnowItems.length}',
                  style: const TextStyle(
                    color: _tvAccent,
                    fontSize: FloxTypography.subtitleSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
          const SizedBox(height: 12),
          SizedBox(
            height: 138,
            child: ListView.separated(
              padding: const EdgeInsets.symmetric(vertical: 4),
              scrollDirection: Axis.horizontal,
              itemCount: didYouKnowItems.length,
              separatorBuilder: (_, __) => const SizedBox(width: 14),
              itemBuilder: (context, index) {
                final card = didYouKnowItems[index];
                final isGoof = card.tag == 'GOOF';
                final tagColor =
                    isGoof ? const Color(0xFFF59E0B) : _tvAccent;
                return _TvFocusableCard(
                  onTap: () {
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: _tvFocusFill,
                        content: Text('${card.tag}: ${card.body}'),
                      ),
                    );
                  },
                  builder: (context, focused) => Container(
                    width: 310,
                    padding: const EdgeInsets.all(14),
                    decoration: BoxDecoration(
                      color: focused ? _tvFocusFill : const Color(0xFF131824),
                      borderRadius: BorderRadius.circular(14),
                      border: Border.all(
                        color: focused ? _tvAccent : Colors.white12,
                        width: focused ? 2.2 : 1.0,
                      ),
                    ),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 8,
                            vertical: 3,
                          ),
                          decoration: BoxDecoration(
                            color: tagColor.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(6),
                          ),
                          child: Text(
                            card.tag,
                            style: TextStyle(
                              color: tagColor,
                              fontSize: FloxTypography.badgeSize,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 0.7,
                            ),
                          ),
                        ),
                        const SizedBox(height: 8),
                        Expanded(
                          child: Text(
                            card.body,
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.78),
                              fontSize: FloxTypography.bodyTitleSize,
                              height: 1.38,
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
          const SizedBox(height: 28),
          const Text(
            'Details',
            style: TextStyle(
              color: Colors.white,
              fontSize: FloxTypography.sectionHeaderSize,
              fontWeight: FontWeight.w800,
            ),
          ),
          const SizedBox(height: 12),
          Container(
            width: double.infinity,
            padding: const EdgeInsets.all(18),
            decoration: BoxDecoration(
              color: const Color(0xFF131824),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: Colors.white12),
            ),
            child: Column(
              children: [
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _DetailMetaCell(
                        label: 'Creator',
                        value: primaryCreator,
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: _DetailMetaCell(
                        label: 'Country',
                        value: countrySummary,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Expanded(
                      child: _DetailMetaCell(
                        label: 'Language',
                        value: languageSummary,
                      ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: _DetailMetaCell(
                        label: 'Studio',
                        value: studioSummary,
                      ),
                    ),
                  ],
                ),
                if (writersList.isNotEmpty ||
                    runtimeText.isNotEmpty ||
                    productionStatus.isNotEmpty ||
                    _nextEpisodeAirDate.isNotEmpty) ...[
                  const SizedBox(height: 14),
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: _DetailMetaCell(
                          label: 'Classification',
                          value: rating.isNotEmpty
                              ? '$maturityRating • IMDb $rating/10'
                              : maturityRating,
                        ),
                      ),
                      const SizedBox(width: 24),
                      Expanded(
                        child: _DetailMetaCell(
                          label: _nextEpisodeAirDate.isNotEmpty
                              ? 'Next Episode'
                              : (runtimeText.isNotEmpty ? 'Runtime' : 'Status'),
                          value: _nextEpisodeAirDate.isNotEmpty
                              ? '$_nextEpisodeLabel • ${_formatReleaseDate(_nextEpisodeAirDate, includeRelative: true)}'
                              : (runtimeText.isNotEmpty
                                  ? runtimeText
                                  : productionStatus),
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
    );
  }

  @override
  Widget build(BuildContext context) {
    final isSeries = episodesBySeason.isNotEmpty ||
        FloxPlaybackProviderService.normalizeMediaType(widget.mediaType) ==
            'series';
    final seasonNumbers = episodesBySeason.keys.toList()..sort();
    final currentEpisodes = episodesBySeason[selectedSeason] ?? [];
    final screenHeight = MediaQuery.of(context).size.height;

    return PopScope(
      canPop: true,
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
            if (FloxTvBackCoordinator.tryDismissActiveTextInput(context)) {
              return KeyEventResult.handled;
            }
            Navigator.of(context).pop();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          backgroundColor: _tvBg,
      body: Stack(
        children: [
          if (backdropUrl.isNotEmpty)
            Positioned.fill(
              child: RepaintBoundary(
                child: Opacity(
                  opacity: 0.16,
                  child: Image.network(
                    backdropUrl,
                    fit: BoxFit.cover,
                    cacheWidth: 640,
                    filterQuality: FilterQuality.low,
                    webHtmlElementStrategy: WebHtmlElementStrategy.prefer,
                    errorBuilder: (_, __, ___) => const SizedBox.shrink(),
                  ),
                ),
              ),
            ),
          if (_bgTrailerReady && _bgTrailerCtrl != null)
            Positioned.fill(
              child: IgnorePointer(
                child: AnimatedOpacity(
                  opacity: _bgTrailerReady ? 0.52 : 0.0,
                  duration: const Duration(milliseconds: 450),
                  child: FittedBox(
                    fit: BoxFit.cover,
                    clipBehavior: Clip.hardEdge,
                    child: SizedBox(
                      width: _bgTrailerCtrl!.value.size.width > 0
                          ? _bgTrailerCtrl!.value.size.width
                          : 1280,
                      height: _bgTrailerCtrl!.value.size.height > 0
                          ? _bgTrailerCtrl!.value.size.height
                          : 720,
                      child: VideoPlayer(_bgTrailerCtrl!),
                    ),
                  ),
                ),
              ),
            ),
          Column(
            children: [
              SafeArea(
                bottom: false,
                child: Container(
                  width: double.infinity,
                  padding: const EdgeInsets.fromLTRB(24, 14, 24, 10),
                  decoration: BoxDecoration(
                    color: _tvBg.withValues(alpha: 0.72),
                    border: Border(
                      bottom: BorderSide(
                        color: Colors.white.withValues(alpha: 0.06),
                      ),
                    ),
                  ),
                  child: Row(
                    children: [
                      FloxInnerBackHomeHeader(
                        backFocusNode: _backFocusNode,
                        onMoveDown: () => safeRequestFocus(
                          _primaryPlayFocusNode,
                          isMounted: () => !_isDisposed && mounted,
                        ),
                        onBack: () {
                          if (FloxTvBackCoordinator.tryDismissActiveTextInput(
                            context,
                          )) {
                            return;
                          }
                          unawaited(_stopBackgroundTrailer());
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
                        onHome: () {
                          unawaited(_stopBackgroundTrailer());
                          Navigator.of(context, rootNavigator: true)
                              .popUntil((route) => route.isFirst);
                        },
                      ),
                      const Spacer(),
                      OmAiOrbPillButton(
                        height: 36,
                        onTap: () => showOmAiOverlay(
                          context: context,
                          currentScreenContext: OmAiScreenContext.vod,
                          routeLabel: 'Details',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              Expanded(
                child: SingleChildScrollView(
                  controller: scrollController,
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                SizedBox(
                  width: double.infinity,
                  child: ConstrainedBox(
                    constraints: BoxConstraints(
                      minHeight: (screenHeight * 0.84).clamp(
                        math.min(520.0, math.max(240.0, screenHeight * 0.84)),
                        740.0,
                      ),
                    ),
                    child: Stack(
                      children: [
                        Positioned.fill(
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topRight,
                                end: Alignment.bottomLeft,
                                colors: [Color(0x661E293B), Color(0xCC090B10)],
                              ),
                            ),
                          ),
                        ),
                        if (backdropUrl.isNotEmpty)
                          Positioned.fill(
                            child: RepaintBoundary(
                              child: FloxBannerArtwork(
                                primaryUrl: backdropUrl,
                                fit: BoxFit.cover,
                                alignment: Alignment.topCenter,
                                cacheWidth: 960,
                                filterQuality: FilterQuality.low,
                              ),
                            ),
                          ),
                        Positioned.fill(
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.topCenter,
                                end: Alignment.bottomCenter,
                                stops: [0.0, 0.35, 0.78, 1.0],
                                colors: [
                                  Color(0x66090B10),
                                  Colors.transparent,
                                  Color(0xCC090B10),
                                  Color(0xF0090B10),
                                ],
                              ),
                            ),
                          ),
                        ),
                        Positioned.fill(
                          child: Container(
                            decoration: const BoxDecoration(
                              gradient: LinearGradient(
                                begin: Alignment.centerLeft,
                                end: Alignment.centerRight,
                                stops: [0.0, 0.52, 1.0],
                                colors: [
                                  Color(0xD8090B10),
                                  Color(0x66090B10),
                                  Colors.transparent,
                                ],
                              ),
                            ),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.fromLTRB(44, 88, 44, 38),
                          child: SizedBox(
                            width: double.infinity,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisAlignment: MainAxisAlignment.end,
                              children: [
                                ConstrainedBox(
                                  constraints:
                                      const BoxConstraints(maxWidth: 680),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 6,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: Colors.black54,
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                              color: Colors.white12),
                                        ),
                                        child: Text(
                                          isSeries ? 'Series' : 'Film',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize:
                                                FloxTypography.subtitleSize,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                      if ((double.tryParse(rating) ?? 0) >=
                                          7.8)
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 8,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFFFBBF24)
                                                .withValues(alpha: 0.16),
                                            borderRadius:
                                                BorderRadius.circular(6),
                                            border: Border.all(
                                              color: const Color(0xFFFBBF24)
                                                  .withValues(alpha: 0.45),
                                            ),
                                          ),
                                          child: const Text(
                                            'IMDb TOP 250',
                                            style: TextStyle(
                                              color: Color(0xFFFDE68A),
                                              fontSize:
                                                  FloxTypography.badgeSize,
                                              fontWeight: FontWeight.w900,
                                            ),
                                          ),
                                        ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 8,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFFF43F5E)
                                              .withValues(alpha: 0.16),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                            color: const Color(0xFFF43F5E)
                                                .withValues(alpha: 0.45),
                                          ),
                                        ),
                                        child: const Text(
                                          'TRENDING',
                                          style: TextStyle(
                                            color: Color(0xFFFB7185),
                                            fontSize: FloxTypography.badgeSize,
                                            fontWeight: FontWeight.w900,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  if (clearLogoUrl.isNotEmpty)
                                    ClipRect(
                                      child: SizedBox(
                                        height: 76,
                                        child: Image.network(
                                          clearLogoUrl,
                                          alignment: Alignment.centerLeft,
                                          fit: BoxFit.contain,
                                          cacheHeight: 152,
                                          filterQuality: FilterQuality.medium,
                                          webHtmlElementStrategy:
                                              WebHtmlElementStrategy.prefer,
                                          errorBuilder: (_, __, ___) => Text(
                                            title,
                                            maxLines: 2,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              fontSize:
                                                  FloxTypography.heroTitleSize,
                                              fontWeight: FontWeight.w900,
                                              height: 1.05,
                                              color: Colors.white,
                                            ),
                                          ),
                                        ),
                                      ),
                                    )
                                  else
                                    Text(
                                      title,
                                      maxLines: 2,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        fontSize: FloxTypography.heroTitleSize,
                                        fontWeight: FontWeight.w900,
                                        height: 1.05,
                                        color: Colors.white,
                                      ),
                                    ),
                                  const SizedBox(height: 10),
                                  Wrap(
                                    spacing: 8,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      Text(
                                        [
                                          isSeries ? 'Series' : 'Film',
                                          ...genresList.take(3),
                                        ].join(' • '),
                                        style: TextStyle(
                                          fontSize:
                                              FloxTypography.bodyTitleSize,
                                          fontWeight: FontWeight.w700,
                                          color: Colors.white
                                              .withValues(alpha: 0.88),
                                        ),
                                      ),
                                      if (rating.isNotEmpty) ...[
                                        Text(
                                          '•',
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.5),
                                          ),
                                        ),
                                        const Icon(
                                          Icons.star_rounded,
                                          color: Color(0xFFFBBF24),
                                          size: 16,
                                        ),
                                        Text(
                                          rating,
                                          style: const TextStyle(
                                            color: Color(0xFFFDE68A),
                                            fontSize:
                                                FloxTypography.bodyTitleSize,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ],
                                  ),
                                  const SizedBox(height: 6),
                                  Wrap(
                                    spacing: 10,
                                    runSpacing: 4,
                                    crossAxisAlignment:
                                        WrapCrossAlignment.center,
                                    children: [
                                      if (releaseYearText.isNotEmpty)
                                        Text(
                                          releaseYearText,
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.68),
                                            fontSize:
                                                FloxTypography.subtitleSize,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      if (isSeries && seasonNumbers.isNotEmpty)
                                        Text(
                                          '${seasonNumbers.length} ${seasonNumbers.length == 1 ? 'Season' : 'Seasons'}',
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.68),
                                            fontSize:
                                                FloxTypography.subtitleSize,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        )
                                      else if (runtimeText.isNotEmpty)
                                        Text(
                                          runtimeText,
                                          style: TextStyle(
                                            color: Colors.white
                                                .withValues(alpha: 0.68),
                                            fontSize:
                                                FloxTypography.subtitleSize,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 7,
                                          vertical: 2,
                                        ),
                                        decoration: BoxDecoration(
                                          color: const Color(0xFF141824)
                                              .withValues(alpha: 0.85),
                                          borderRadius:
                                              BorderRadius.circular(5),
                                          border: Border.all(
                                              color: Colors.white24),
                                        ),
                                        child: Text(
                                          maturityRating,
                                          style: const TextStyle(
                                            color: Color(0xFFFDE68A),
                                            fontSize: FloxTypography.badgeSize,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                  const SizedBox(height: 12),
                                  Text(
                                    synopsis,
                                    maxLines: _isSynopsisExpanded ? null : 2,
                                    overflow: _isSynopsisExpanded
                                        ? TextOverflow.visible
                                        : TextOverflow.ellipsis,
                                    style: TextStyle(
                                      fontSize:
                                          FloxTypography.sectionHeaderSize,
                                      height: 1.42,
                                      color: Colors.white
                                          .withValues(alpha: 0.82),
                                    ),
                                  ),
                                  const SizedBox(height: 6),
                                  FloxTvFocusable(
                                    borderRadius: BorderRadius.circular(6),
                                    onTap: () => setState(
                                      () => _isSynopsisExpanded =
                                          !_isSynopsisExpanded,
                                    ),
                                    builder: (context, focused) => Container(
                                      padding: const EdgeInsets.all(2.0),
                                      decoration: BoxDecoration(
                                        borderRadius: BorderRadius.circular(8),
                                        border: focused
                                            ? Border.all(
                                                color: _tvAccent,
                                                width: 1.8,
                                              )
                                            : null,
                                      ),
                                      child: Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 10,
                                          vertical: 4,
                                        ),
                                        decoration: BoxDecoration(
                                          color: focused
                                              ? _tvAccent
                                              : const Color(0xFF141824)
                                                  .withValues(alpha: 0.85),
                                          borderRadius:
                                              BorderRadius.circular(6),
                                          border: Border.all(
                                            color: focused
                                                ? _tvAccent
                                                : Colors.white24,
                                          ),
                                        ),
                                        child: Text(
                                          _isSynopsisExpanded ? 'LESS' : 'MORE',
                                          style: TextStyle(
                                            color: focused
                                                ? kFloxTvInvertedText
                                                : Colors.white,
                                            fontSize: FloxTypography.badgeSize,
                                            fontWeight: FontWeight.w900,
                                            letterSpacing: 0.9,
                                          ),
                                        ),
                                      ),
                                    ),
                                  ),
                                  const SizedBox(height: 16),
                                  SingleChildScrollView(
                                    scrollDirection: Axis.horizontal,
                                    child: Row(
                                      children: [
                                        Builder(
                                          builder: (_) {
                                            final hasResume =
                                                _resumeRecord != null &&
                                                    _resumeRecord!.isResumable;
                                            final String playLabel;
                                            if (isSeries) {
                                              final sNum = hasResume &&
                                                      _resumeRecord!
                                                              .seasonNum >
                                                          0
                                                  ? _resumeRecord!.seasonNum
                                                  : (selectedEpisode?.season ??
                                                      selectedSeason);
                                              final eNum = hasResume &&
                                                      _resumeRecord!
                                                              .episodeNum >
                                                          0
                                                  ? _resumeRecord!.episodeNum
                                                  : (selectedEpisode?.episode ??
                                                      1);
                                              playLabel = hasResume
                                                  ? 'Resume S$sNum:E$eNum'
                                                  : 'Play S$sNum:E$eNum';
                                            } else {
                                              playLabel = hasResume
                                                  ? 'Resume'
                                                  : 'Play';
                                            }
                                            return _DetailActionPill(
                                              focusNode: _primaryPlayFocusNode,
                                              icon: Icons.play_arrow_rounded,
                                              label: playLabel,
                                              isPrimary: true,
                                              onTap: () {
                                                if (hasResume) {
                                                  unawaited(
                                                    _launchContinueWatching(
                                                      record: _resumeRecord,
                                                    ),
                                                  );
                                                } else {
                                                  _handleSmartPlayback(
                                                    preferred: pinnedStream,
                                                  );
                                                }
                                              },
                                            );
                                          },
                                        ),
                                        const SizedBox(width: 10),
                                        ValueListenableBuilder<
                                            List<ResolvedStreamOption>>(
                                          valueListenable: _streamsNotifier,
                                          builder: (context, streams, _) =>
                                              _DetailActionPill(
                                            icon: Icons.layers_outlined,
                                            label:
                                                'Streams (${streams.length})',
                                            onTap: openChooseSourceScreen,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        _DetailActionPill(
                                          icon: isInWatchlist
                                              ? Icons.bookmark_added_rounded
                                              : Icons.bookmark_outline_rounded,
                                          label: isInWatchlist
                                              ? 'In Watchlist'
                                              : 'Watchlist',
                                          isActive: isInWatchlist,
                                          onTap: () async {
                                            final id = _watchlistId;
                                            if (id.isEmpty) return;
                                            final added =
                                                await FloxWatchlistRepository
                                                    .instance
                                                    .toggleItem(
                                              FloxWatchlistItem(
                                                tmdbId: id,
                                                mediaType: _watchlistMediaType,
                                                title: title,
                                                posterPath: backdropUrl,
                                                releaseYear:
                                                    _extractWatchlistYear(),
                                                addedAt:
                                                    DateTime.now().toUtc(),
                                              ),
                                            );
                                            if (!context.mounted) return;
                                            setState(() {
                                              isInWatchlist = added;
                                            });
                                            ScaffoldMessenger.of(context)
                                                .showSnackBar(
                                              SnackBar(
                                                backgroundColor:
                                                    const Color(0xFF1E293B),
                                                content: Text(
                                                  added
                                                      ? 'Added "$title" to Watchlist'
                                                      : 'Removed "$title" from Watchlist',
                                                ),
                                              ),
                                            );
                                          },
                                        ),
                                        const SizedBox(width: 10),
                                        _DetailActionPill(
                                          icon: _isFavorite
                                              ? Icons.star_rounded
                                              : Icons.star_outline_rounded,
                                          label: 'Favorite',
                                          isActive: _isFavorite,
                                          onTap: () =>
                                              unawaited(_toggleFavorite()),
                                        ),
                                        const SizedBox(width: 10),
                                        _DetailActionPill(
                                          icon: _isWatched
                                              ? Icons.check_circle_rounded
                                              : Icons
                                                  .check_circle_outline_rounded,
                                          label: 'Watched',
                                          isActive: _isWatched,
                                          onTap: () =>
                                              unawaited(_toggleWatched()),
                                        ),
                                        const SizedBox(width: 10),
                                        _DetailActionPill(
                                          icon: Icons.info_outline_rounded,
                                          label: 'Info / Stats',
                                          onTap: showMoreOptionsSheet,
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
                      ],
                    ),
                  ),
                ),
                if (isSeries && seasonNumbers.isNotEmpty) ...[
                  Padding(
                    padding: const EdgeInsets.fromLTRB(44, 12, 44, 12),
                    child: SizedBox(
                      height: 44,
                      child: ListView.separated(
                        scrollDirection: Axis.horizontal,
                        itemCount: seasonNumbers.length,
                        separatorBuilder: (ctx, idx) =>
                            const SizedBox(width: 10),
                        itemBuilder: (context, idx) {
                          final sNum = seasonNumbers[idx];
                          final active = sNum == selectedSeason;
                          return _TvFocusableCard(
                            onTap: () {
                              setState(() {
                                selectedSeason = sNum;
                                final list = episodesBySeason[sNum];
                                selectedEpisode =
                                    (list != null && list.isNotEmpty)
                                        ? list.first
                                        : null;
                              });
                              _focusedEpisodeNotifier.value = selectedEpisode;
                              unawaited(_fetchTmdbSeasonEpisodes(sNum));
                              queryInstalledStreamAddons();
                            },
                            builder: (context, focused) => Container(
                              padding: const EdgeInsets.all(2.5),
                              decoration: BoxDecoration(
                                borderRadius: BorderRadius.circular(24),
                                border: focused
                                    ? Border.all(color: _tvAccent, width: 2.0)
                                    : null,
                                boxShadow: focused
                                    ? [
                                        BoxShadow(
                                          color:
                                              _tvAccent.withValues(alpha: 0.45),
                                          blurRadius: 14,
                                          spreadRadius: 1,
                                        ),
                                      ]
                                    : null,
                              ),
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 16,
                                  vertical: 7,
                                ),
                                decoration: BoxDecoration(
                                  color: focused
                                      ? _tvAccent
                                      : (active
                                          ? _tvAccent.withValues(alpha: 0.18)
                                          : const Color(0xFF141824)
                                              .withValues(alpha: 0.85)),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(
                                    color: focused
                                        ? _tvAccent
                                        : (active
                                            ? _tvAccent
                                            : Colors.white24),
                                    width: active ? 1.5 : 1.0,
                                  ),
                                ),
                                alignment: Alignment.center,
                                child: Text(
                                  'Season $sNum',
                                  style: TextStyle(
                                    color: focused
                                        ? kFloxTvInvertedText
                                        : (active
                                            ? _tvAccent
                                            : Colors.white70),
                                    fontWeight: focused || active
                                        ? FontWeight.w700
                                        : FontWeight.w600,
                                    fontSize: FloxTypography.bodyTitleSize,
                                  ),
                                ),
                              ),
                            ),
                          );
                        },
                      ),
                    ),
                  ),
                  _TvCarouselFirstItemGuard(
                    builder: (context, firstNode) => SizedBox(
                      height: 162,
                      child: ListView.separated(
                        padding: const EdgeInsets.symmetric(horizontal: 44),
                        scrollDirection: Axis.horizontal,
                        itemCount: currentEpisodes.length,
                        separatorBuilder: (ctx, idx) =>
                            const SizedBox(width: 14),
                        itemBuilder: (context, index) {
                          final ep = currentEpisodes[index];
                          final isSelected = selectedEpisode?.id == ep.id;
                          final epLabel =
                              'S${ep.season.toString().padLeft(2, '0')} E${ep.episode.toString().padLeft(2, '0')}';
                          final hist =
                              _episodeWatchHistory['${ep.season}:${ep.episode}'] ??
                                  _episodeWatchHistory[ep.id];
                          final epProgress = hist == null
                              ? 0.0
                              : (hist.watched ? 1.0 : hist.progress);
                          final hasStill = ep.thumbnail.trim().isNotEmpty;

                          return _TvFocusableCard(
                            focusNode: index == 0 ? firstNode : null,
                            onFocusChange: (hasFocus) {
                              if (hasFocus) {
                                _focusedEpisodeNotifier.value = ep;
                              }
                            },
                            onTap: () async {
                              setState(() => selectedEpisode = ep);
                              _focusedEpisodeNotifier.value = ep;
                              final epRec = await FloxPlaybackContextStore
                                  .instance
                                  .getRecord(ep.id);
                              if (!mounted) return;
                              if (epRec != null && epRec.isResumable) {
                                await _launchContinueWatching(
                                  record: epRec,
                                  targetEpisode: ep,
                                );
                                return;
                              }
                              await queryInstalledStreamAddons();
                              if (!mounted) return;
                              await _handleSmartPlayback();
                            },
                            builder: (context, focused) => Container(
                              width: 272,
                              decoration: BoxDecoration(
                                color: const Color(0xFF131824),
                                borderRadius: BorderRadius.circular(12),
                                border: Border.all(
                                  color: focused
                                      ? _tvAccent
                                      : (isSelected
                                          ? _tvAccent.withValues(alpha: 0.65)
                                          : Colors.white12),
                                  width: focused ? 3.5 : (isSelected ? 1.8 : 1.0),
                                ),
                                boxShadow: focused
                                    ? [
                                        BoxShadow(
                                          color:
                                              _tvAccent.withValues(alpha: 0.45),
                                          blurRadius: 16,
                                          spreadRadius: 1,
                                        ),
                                      ]
                                    : null,
                              ),
                              child: ClipRRect(
                                borderRadius: BorderRadius.circular(10),
                                child: AspectRatio(
                                  aspectRatio: 16 / 9,
                                  child: Stack(
                                    fit: StackFit.expand,
                                    children: [
                                      if (hasStill)
                                        Image.network(
                                          ep.thumbnail,
                                          fit: BoxFit.cover,
                                          cacheWidth: 480,
                                          filterQuality: FilterQuality.medium,
                                          webHtmlElementStrategy:
                                              WebHtmlElementStrategy.prefer,
                                          errorBuilder: (_, _, _) {
                                            final orig =
                                                ep.thumbnail.replaceFirst(
                                              RegExp(r'/t/p/w\d+/'),
                                              '/t/p/original/',
                                            );
                                            if (orig != ep.thumbnail) {
                                              return Image.network(
                                                orig,
                                                fit: BoxFit.cover,
                                                cacheWidth: 480,
                                                filterQuality:
                                                    FilterQuality.medium,
                                                webHtmlElementStrategy:
                                                    WebHtmlElementStrategy
                                                        .prefer,
                                                errorBuilder: (_, _, _) =>
                                                    _buildEpisodeStillFallback(
                                                  epLabel,
                                                ),
                                              );
                                            }
                                            return _buildEpisodeStillFallback(
                                              epLabel,
                                            );
                                          },
                                        )
                                      else
                                        _buildEpisodeStillFallback(epLabel),
                                      Positioned(
                                        left: 0,
                                        right: 0,
                                        bottom: 0,
                                        child: Container(
                                          padding: const EdgeInsets.fromLTRB(
                                            10,
                                            26,
                                            10,
                                            8,
                                          ),
                                          decoration: const BoxDecoration(
                                            gradient: LinearGradient(
                                              begin: Alignment.bottomCenter,
                                              end: Alignment.topCenter,
                                              colors: [
                                                Color(0xE6090B10),
                                                Color(0x88090B10),
                                                Colors.transparent,
                                              ],
                                            ),
                                          ),
                                          child: Text(
                                            'E${ep.episode} • ${ep.title}${runtimeText.isNotEmpty ? ' ($runtimeText)' : ''}',
                                            maxLines: 1,
                                            overflow: TextOverflow.ellipsis,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700,
                                              fontSize:
                                                  FloxTypography.bodyTitleSize,
                                              shadows: [
                                                Shadow(
                                                  color: Colors.black87,
                                                  blurRadius: 4,
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                      if (epProgress > 0.01)
                                        Positioned(
                                          left: 0,
                                          right: 0,
                                          bottom: 0,
                                          child: Container(
                                            height: 3.5,
                                            color: Colors.white
                                                .withValues(alpha: 0.2),
                                            alignment: Alignment.centerLeft,
                                            child: FractionallySizedBox(
                                              widthFactor:
                                                  epProgress.clamp(0.04, 1.0),
                                              child: Container(
                                                color: _tvAccent,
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
                        },
                      ),
                    ),
                  ),
                  ValueListenableBuilder<EpisodeEntry?>(
                    valueListenable: _focusedEpisodeNotifier,
                    builder: (context, focusedEp, _) {
                      final ep = focusedEp ??
                          selectedEpisode ??
                          (currentEpisodes.isNotEmpty
                              ? currentEpisodes.first
                              : null);
                      if (ep == null) return const SizedBox(height: 16);
                      final hist =
                          _episodeWatchHistory['${ep.season}:${ep.episode}'] ??
                              _episodeWatchHistory[ep.id];
                      String statusText = '';
                      if (hist?.watched == true) {
                        statusText = 'Watched';
                      } else if (hist != null && hist.progress > 0.01) {
                        statusText = 'In Progress';
                      } else if (ep.released.isNotEmpty) {
                        statusText = _isFutureAirDate(ep.released)
                            ? 'Releases ${_formatReleaseDate(ep.released, includeRelative: true)}'
                            : 'Aired ${ep.released}';
                      }
                      final headerParts = <String>[
                        'S${ep.season}:E${ep.episode} • ${ep.title}',
                        if (runtimeText.isNotEmpty) runtimeText,
                        if (statusText.isNotEmpty) statusText,
                      ];
                      return Container(
                        height: 92,
                        margin: const EdgeInsets.fromLTRB(44, 12, 44, 16),
                        padding: const EdgeInsets.symmetric(
                          horizontal: 18,
                          vertical: 12,
                        ),
                        decoration: BoxDecoration(
                          color: const Color(0xFF0E1420)
                              .withValues(alpha: 0.80),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(
                            color: Colors.white.withValues(alpha: 0.09),
                          ),
                        ),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            Text(
                              headerParts.join('  •  '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: _tvAccent,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 6),
                            Text(
                              ep.overview.trim().isNotEmpty
                                  ? ep.overview.trim()
                                  : 'No episode description available.',
                              maxLines: 2,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.80),
                                fontSize: FloxTypography.subtitleSize,
                                height: 1.35,
                              ),
                            ),
                          ],
                        ),
                      );
                    },
                  ),
                ],
                _buildExploreSection(isSeries),
              ],
            ),
          ),
              ),
            ],
          ),
        ],
      ),
    ),
    ),
    );
  }
}

class _TvCarouselFirstItemGuard extends StatefulWidget {
  final Widget Function(BuildContext context, FocusNode firstItemNode) builder;
  const _TvCarouselFirstItemGuard({required this.builder});

  @override
  State<_TvCarouselFirstItemGuard> createState() =>
      _TvCarouselFirstItemGuardState();
}

class _TvCarouselFirstItemGuardState extends State<_TvCarouselFirstItemGuard> {
  final FocusNode _firstItemNode = FocusNode(debugLabel: 'carousel_first_item');
  bool _hadFocus = false;

  @override
  void dispose() {
    _firstItemNode.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onFocusChange: (hasFocus) {
        if (hasFocus && !_hadFocus) {
          _hadFocus = true;
          if (FocusManager.instance.highlightMode ==
              FocusHighlightMode.traditional) {
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              if (!_firstItemNode.hasFocus) {
                safeRequestFocus(_firstItemNode, isMounted: () => mounted);
              }
            });
          }
        } else if (!hasFocus) {
          _hadFocus = false;
        }
      },
      child: widget.builder(context, _firstItemNode),
    );
  }
}

class _TvFocusableCard extends StatefulWidget {
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final ValueChanged<bool>? onFocusChange;
  final Widget? child;
  final Widget Function(BuildContext context, bool focused)? builder;

  const _TvFocusableCard({
    required this.onTap,
    this.focusNode,
    this.onFocusChange,
    this.child,
    this.builder,
  });

  @override
  State<_TvFocusableCard> createState() => _TvFocusableCardState();
}

class _TvFocusableCardState extends State<_TvFocusableCard> {
  final ValueNotifier<bool> _focusedNotifier = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _focusedNotifier.dispose();
    super.dispose();
  }

  void _handleFocusChange(bool hasFocus) {
    if (!mounted) return;
    if (_focusedNotifier.value != hasFocus) {
      _focusedNotifier.value = hasFocus;
    }
    widget.onFocusChange?.call(hasFocus);
    if (hasFocus) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted &&
            _focusedNotifier.value &&
            Focus.maybeOf(context)?.hasFocus == true) {
          safeEnsureVisible(
            context,
            alignment: 0.45,
            duration: Duration.zero,
          );
        }
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF38BDF8);
    const focusFill = Color(0xFF162032);

    return Focus(
      focusNode: widget.focusNode,
      onFocusChange: _handleFocusChange,
      onKeyEvent: (node, event) {
        if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
          widget.onTap();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onTap,
        child: RepaintBoundary(
          child: ValueListenableBuilder<bool>(
            valueListenable: _focusedNotifier,
            builder: (context, focused, _) => AnimatedScale(
              scale: focused ? 1.07 : 1.0,
              duration: const Duration(milliseconds: 115),
              curve: Curves.easeOutCubic,
              child: widget.builder != null
                  ? widget.builder!(context, focused)
                  : AnimatedContainer(
                      duration: const Duration(milliseconds: 100),
                      curve: Curves.easeOut,
                      decoration: BoxDecoration(
                        color: focused ? focusFill : Colors.transparent,
                        borderRadius: BorderRadius.circular(14),
                        border: Border.all(
                          color: focused ? accent : Colors.transparent,
                          width: focused ? 2.0 : 0.0,
                        ),
                      ),
                      child: widget.child,
                    ),
            ),
          ),
        ),
      ),
    );
  }
}

class _ParentGuideItem {
  final String category;
  final String level;
  final String details;
  final String voteSummary;
  final String whenWhere;
  final List<String> scenes;

  const _ParentGuideItem({
    required this.category,
    required this.level,
    required this.details,
    this.voteSummary = '',
    this.whenWhere = '',
    this.scenes = const [],
  });

  Map<String, dynamic> toJson() => {
        'category': category,
        'level': level,
        'details': details,
        'voteSummary': voteSummary,
        'whenWhere': whenWhere,
        'scenes': scenes,
      };

  factory _ParentGuideItem.fromJson(Map<String, dynamic> json) {
    return _ParentGuideItem(
      category: (json['category'] ?? '').toString(),
      level: (json['level'] ?? 'None').toString(),
      details: (json['details'] ?? '').toString(),
      voteSummary: (json['voteSummary'] ?? '').toString(),
      whenWhere: (json['whenWhere'] ?? '').toString(),
      scenes: (json['scenes'] as List?)?.map((e) => e.toString()).toList() ??
          const [],
    );
  }
}

class _DidYouKnowCardData {
  final String tag;
  final String body;

  const _DidYouKnowCardData({
    required this.tag,
    required this.body,
  });
}

class _SeverityBars extends StatelessWidget {
  final String level;
  final Color color;

  const _SeverityBars({
    required this.level,
    required this.color,
  });

  @override
  Widget build(BuildContext context) {
    final filledCount = level == 'Severe'
        ? 4
        : (level == 'Moderate' ? 3 : (level == 'Mild' ? 2 : 1));
    return Row(
      children: List.generate(4, (i) {
        final active = i < filledCount;
        return Expanded(
          child: Container(
            height: 5,
            margin: EdgeInsets.only(right: i < 3 ? 5 : 0),
            decoration: BoxDecoration(
              color: active ? color : Colors.white.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(3),
            ),
          ),
        );
      }),
    );
  }
}

class _DetailMetaCell extends StatelessWidget {
  final String label;
  final String value;

  const _DetailMetaCell({
    required this.label,
    required this.value,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.5),
            fontSize: FloxTypography.subtitleSize,
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          value.isNotEmpty ? value : 'Not listed',
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: const TextStyle(
            color: Colors.white,
            fontSize: FloxTypography.bodyTitleSize,
            fontWeight: FontWeight.w700,
          ),
        ),
      ],
    );
  }
}

class _DetailActionPill extends StatefulWidget {
  final IconData icon;
  final String label;
  final VoidCallback onTap;
  final FocusNode? focusNode;
  final bool isPrimary;
  final bool isActive;

  const _DetailActionPill({
    required this.icon,
    required this.label,
    required this.onTap,
    this.focusNode,
    this.isPrimary = false,
    this.isActive = false,
  });

  @override
  State<_DetailActionPill> createState() => _DetailActionPillState();
}

class _DetailActionPillState extends State<_DetailActionPill> {
  final ValueNotifier<bool> _focusedNotifier = ValueNotifier<bool>(false);

  @override
  void dispose() {
    _focusedNotifier.dispose();
    super.dispose();
  }

  void _setFocused(bool active) {
    if (!mounted || _focusedNotifier.value == active) return;
    _focusedNotifier.value = active;
  }

  @override
  Widget build(BuildContext context) {
    const cyan = Color(0xFF00D4FF);
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => _setFocused(true),
      onExit: (_) => _setFocused(false),
      child: Focus(
        focusNode: widget.focusNode,
        onFocusChange: _setFocused,
        onKeyEvent: (node, event) {
          if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
            widget.onTap();
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: widget.onTap,
          child: RepaintBoundary(
            child: ValueListenableBuilder<bool>(
              valueListenable: _focusedNotifier,
              builder: (context, focused, _) {
                final Color innerBg = focused
                    ? cyan
                    : widget.isPrimary
                        ? const Color(0xFF092334)
                        : widget.isActive
                            ? const Color(0xFF0E2230)
                            : const Color(0xFF141824).withValues(alpha: 0.85);
                final Color borderColor = focused
                    ? cyan
                    : widget.isPrimary
                        ? cyan
                        : widget.isActive
                            ? cyan.withValues(alpha: 0.65)
                            : Colors.white24;
                final Color fgColor = focused
                    ? kFloxTvInvertedText
                    : widget.isActive && !widget.isPrimary
                        ? cyan
                        : Colors.white;

                return AnimatedScale(
                  scale: focused ? 1.04 : 1.0,
                  duration: const Duration(milliseconds: 115),
                  curve: Curves.easeOutCubic,
                  child: Container(
                    padding: const EdgeInsets.all(2.5),
                    decoration: BoxDecoration(
                      color: focused ? const Color(0xFF050B14) : Colors.transparent,
                      borderRadius: BorderRadius.circular(30),
                      border: focused
                          ? Border.all(color: cyan, width: 2.0)
                          : null,
                      boxShadow: focused
                          ? [
                              BoxShadow(
                                color: cyan.withValues(alpha: 0.50),
                                blurRadius: 16,
                                spreadRadius: 1,
                              ),
                            ]
                          : widget.isPrimary
                              ? [
                                  BoxShadow(
                                    color: cyan.withValues(alpha: 0.25),
                                    blurRadius: 12,
                                  ),
                                ]
                              : null,
                    ),
                    child: AnimatedContainer(
                      duration: const Duration(milliseconds: 100),
                      curve: Curves.easeOut,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 11,
                      ),
                      decoration: BoxDecoration(
                        color: innerBg,
                        borderRadius: BorderRadius.circular(26),
                        border: Border.all(
                          color: borderColor,
                          width: widget.isPrimary && !focused ? 1.8 : 1.0,
                        ),
                      ),
                      child: IconTheme.merge(
                        data: IconThemeData(color: fgColor, size: 18),
                        child: DefaultTextStyle.merge(
                          style: TextStyle(
                            color: fgColor,
                            fontSize: FloxTypography.bodyTitleSize,
                            fontWeight: focused || widget.isPrimary
                                ? FontWeight.w700
                                : FontWeight.w600,
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(widget.icon),
                              const SizedBox(width: 8),
                              Text(widget.label),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ),
    );
  }
}
