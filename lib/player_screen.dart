import 'dart:async';
import 'dart:convert';
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:url_launcher/url_launcher.dart';
import 'package:video_player/video_player.dart';
import 'flox_media_engine.dart';
import 'iptv_ingestion.dart';
import 'iptv_service.dart';
import 'playback_provider_service.dart';
import 'profile_storage.dart';
import 'services/content_rating_service.dart';
import 'services/flox_nav_shell.dart';
import 'services/hybrid_source_engine.dart';
import 'services/live_channel_aggregator.dart';
import 'services/om_ai_profile_memory.dart';
import 'services/parental_control_service.dart';
import 'services/playback_context_store.dart';
import 'services/seek_thumbnail_service.dart';
import 'services/sports_channel_matcher.dart';
import 'services/sports_stream_verifier.dart';
import 'widgets/tv_click_to_edit_field.dart';
import 'services/subtitle_autoselect_service.dart';
import 'services/verified_sports_match_store.dart';
import 'services/watchlist_repository.dart';
import 'settings_screen.dart';
import 'settings_theme_store.dart';
import 'tv_focus.dart';
import 'widgets/flox_seek_bar.dart';
import 'widgets/flox_slanted_ui.dart';
import 'widgets/live_clock_widget.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';
import 'widgets/seek_preview_card.dart';

class FloxPlayerEpisodeItem {
  final String historyId;
  final String title;
  final String streamUrl;
  final int seasonNum;
  final int episodeNum;

  const FloxPlayerEpisodeItem({
    required this.historyId,
    required this.title,
    required this.streamUrl,
    this.seasonNum = 1,
    this.episodeNum = 1,
  });
}

/// Unified edge-to-edge full-screen FLOX player powered exclusively by
/// [FloxPlayerService] (`Media3 ExoPlayer` singleton on Android, HLS.js on Web,
/// `VideoPlayerController` on Windows) with seamless surface reparenting,
/// SQLite `watch_history` persistence every 10s, Audio/Subtitles/Aspect OSD,
/// and D-pad channel zapping / episode auto-advance.
class FloxPlayerScreen extends StatefulWidget {
  final String title;
  final String subtitle;
  final String streamUrl;
  final bool? isLive;
  final String mediaId;
  final String imdbId;
  final String mediaType; // 'movie' | 'series' | 'iptv'
  final List<String> sources;
  final List<String> channelQueue;
  final List<String> channelIds;
  final List<String> channelTitles;
  final List<String> channelSubtitles;
  final List<String> externalSubtitles;
  final Map<String, String> httpHeaders;
  final Map<String, String> customHeaders;
  final String? fallbackStreamUrl;
  final Map<String, String> fallbackHttpHeaders;
  final String customHeader;
  final IptvChannelEntry? iptvChannel;
  final List<IptvChannelEntry> channelEntries;
  final String? guideSummary;
  final String sportsBroadcasterKey;
  final String sportsProviderName;
  final bool promoteActivePreview;
  final bool forceInternalPlayer;
  final String? returnToPreviewOwnerId;
  final bool pausePreviewOnExit;
  final ValueChanged<int>? onChannelIndexChanged;
  final Future<void> Function(int delta)? onChannelZap;

  // VOD Resume & Series Queue metadata
  final String? historyId;
  final String historyKind;
  final String historyParentId;
  final int seasonNumber;
  final int episodeNumber;
  final String posterUrl;
  final Duration? initialPosition;
  final List<FloxPlayerEpisodeItem> episodeQueue;
  final int initialQueueIndex;
  final String initialProviderId;
  final String initialQuality;
  final String initialAudioLang;
  final int initialAudioIndex;
  final String initialSubtitleLang;
  final bool? initialSubtitleEnabled;
  final Map<String, dynamic> initialFilterSnapshot;
  final String hybridSourceType;
  final String hybridTmdbId;
  final String hybridReleaseYear;
  final String hybridCleanTitle;

  // Legacy migration placeholders kept signature-compatible (routed via FloxPlayerService)
  final Object? sharedPlayer;
  final Object? sharedVideoController;
  final String? initialBufferedUrl;
  final Future<void> Function(Future<void> Function())? sharedOpRunner;

  const FloxPlayerScreen({
    super.key,
    required this.title,
    this.subtitle = '',
    required this.streamUrl,
    this.isLive,
    this.mediaId = '',
    this.imdbId = '',
    this.mediaType = 'movie',
    this.sources = const [],
    this.channelQueue = const [],
    this.channelIds = const [],
    this.channelTitles = const [],
    this.channelSubtitles = const [],
    this.externalSubtitles = const [],
    this.httpHeaders = const {},
    this.customHeaders = const {},
    this.fallbackStreamUrl,
    this.fallbackHttpHeaders = const {},
    this.customHeader = '',
    this.iptvChannel,
    this.channelEntries = const [],
    this.guideSummary,
    this.sportsBroadcasterKey = '',
    this.sportsProviderName = '',
    this.promoteActivePreview = false,
    this.forceInternalPlayer = false,
    this.returnToPreviewOwnerId,
    this.pausePreviewOnExit = false,
    this.onChannelIndexChanged,
    this.onChannelZap,
    this.historyId,
    this.historyKind = 'vod',
    this.historyParentId = '',
    this.seasonNumber = 0,
    this.episodeNumber = 0,
    this.posterUrl = '',
    this.initialPosition,
    this.episodeQueue = const [],
    this.initialQueueIndex = 0,
    this.initialProviderId = '',
    this.initialQuality = '',
    this.initialAudioLang = '',
    this.initialAudioIndex = -1,
    this.initialSubtitleLang = '',
    this.initialSubtitleEnabled,
    this.initialFilterSnapshot = const {},
    this.hybridSourceType = '',
    this.hybridTmdbId = '',
    this.hybridReleaseYear = '',
    this.hybridCleanTitle = '',
    this.sharedPlayer,
    this.sharedVideoController,
    this.initialBufferedUrl,
    this.sharedOpRunner,
  });

  @override
  State<FloxPlayerScreen> createState() => _FloxPlayerScreenState();
}

class _FloxPlayerScreenState extends State<FloxPlayerScreen>
    with RouteAware, WidgetsBindingObserver {
  static const Color _accentCyan = Color(0xFF00E5FF);

  final FloxPlayerService _player = FloxPlayerService.instance;
  late final String _ownerId = 'fullscreen_${identityHashCode(this)}';
  ModalRoute<void>? _subscribedRoute;

  late String _activeTitle;
  late String _activeSubtitle;
  late String _activeUrl;
  late String _activeHistoryId;
  late int _activeSeason;
  late int _activeEpisode;
  late int _channelIdx;
  IptvChannelEntry? _activeChannelEntry;
  late int _episodeQueueIdx;
  late List<FloxPlayerEpisodeItem> _episodeQueue;
  int _totalEpisodesInSeason = 0;
  bool _hasNextSeason = false;
  bool _resolvingEpisode = false;
  List<String> _episodeSources = const [];

  bool _showOsd = true;
  bool _showingModalSheet = false;
  FloxVideoAspectMode _aspectMode = FloxVideoAspectMode.fit;
  String? _selectedExternalSubUrl;
  bool _triedFallbackUrl = false;
  bool _triedHdSiblingFallback = false;
  bool _triedContainerCompatRetry = false;
  bool _triedHybridAutoFailover = false;
  bool _isHybridFailoverInProgress = false;
  String? _hybridBannerMessage;
  Timer? _hybridBannerTimer;
  bool _upNextTriggered = false;
  bool _exiting = false;
  bool _appInBackground = false;
  final ValueNotifier<String> _clockNotifier = ValueNotifier<String>('');
  int? _resumePromptMs;
  bool _resumePromptResolved = false;
  int _openGeneration = 0;
  double _volume = 1.0;
  double _preMuteVolume = 1.0;

  // Skip segments state (Recaps, Intros, Credits / Next Episode)
  String? _activeSkipSegment; // 'recap' | 'intro' | 'credits'
  int _activeSkipTargetMs = 0;
  final Set<String> _dismissedSkipSegments = <String>{};
  final Set<String> _autoSkippedSegments = <String>{};
  int _lastSkipCheckSec = -1;
  bool _restoredTracksForStream = false;
  String _activeProviderId = '';
  String _activeQuality = '';
  Map<String, dynamic> _activeFilterSnapshot = const {};
  String _pendingAudioLang = '';
  int _pendingAudioIndex = -1;
  String _pendingSubtitleLang = '';
  bool? _pendingSubtitleEnabled;
  bool _isMuted = false;

  Timer? _osdTimer;
  Timer? _clockTimer;
  Timer? _historyTimer;
  Timer? _upNextCountdownTimer;
  Timer? _stallWatchdogTimer;
  Timer? _liveRetryTimer;
  Completer<void>? _liveRetryCompleter;
  Timer? _actionBadgeTimer;
  Timer? _seekDebounceTimer;
  Timer? _sportsVerifyTimer;
  Duration? _pendingSeekTarget;
  Duration _pendingSeekDelta = Duration.zero;
  Duration _lastSeekPreviewTarget = Duration.zero;
  final SeekThumbnailController _seekThumbnailController =
      SeekThumbnailController();
  FloxSeekPreview? _seekBarPreview;
  bool _sportsAutoLearnedCurrent = false;
  Set<String> _favoriteLiveIds = <String>{};
  final Map<String, Duration> _subtitleOffsetByKey = <String, Duration>{};
  bool _showQuickSyncHud = false;
  int _upNextSecondsLeft = 0;
  String? _actionBadgeText;
  IconData? _actionBadgeIcon;

  static const int _maxVodStallRetries = 3;
  static const int _maxLiveStallRetries = 1;
  static const int _vodStallThresholdTicks = 4; // 12s (4 * 3s) for seekable VOD
  static const int _liveStallThresholdTicks = 3; // ~9s live stall threshold
  IptvChannelEntry? _liveStallBackup;
  final FocusNode _switchBackupFocusNode =
      FocusNode(debugLabel: 'player_switch_backup');
  static const Map<String, String> _liveDemuxerReconnectFlags = {
    'reconnect': '1',
    'reconnect_streamed': '1',
    'reconnect_delay_max': '5',
  };
  Duration _lastWatchdogPos = Duration.zero;
  int _frozenWatchdogTicks = 0;
  int _stallRetryCount = 0;
  bool _userPaused = false;
  bool _isAutoRecovering = false;

  static const MethodChannel _systemChannel =
      MethodChannel('com.flox.app.flox/system');

  // Phone/Tablet Picture-in-Picture state (always hidden on Android TV / Fire TV Leanback)
  bool _isTvDevice = true;
  bool _isPipSupported = false;
  bool _inPipMode = false;

  // Split View state (Movie/Series primary decoder + at most 1 secondary Live TV decoder)
  bool _splitViewActive = false;
  IptvChannelEntry? _splitLiveChannel;
  VideoPlayerController? _splitLiveController;
  bool _splitLiveReady = false;
  bool _splitLiveLoading = false;
  String? _splitLiveError;
  int _splitLiveRequestToken = 0;
  int _splitAudioPane = 0; // 0 = Movie/Series, 1 = Live TV channel
  int _splitFocusPane = 0; // 0 = Left pane, 1 = Right pane
  int _splitLayoutMode = 0; // 0 = 50/50, 1 = 70/30 left, 2 = 30/70 right
  bool _splitSwapped = false; // false = Movie left / Live right

  final FocusNode _rootFocus = FocusNode();
  final FocusNode _errorVlcFocusNode = FocusNode(debugLabel: 'ErrorVlcButton');
  final FocusNode _osdPlayFocusNode = FocusNode(debugLabel: 'OsdPlayButton');
  final FocusNode _osdSeekBarFocusNode = FocusNode(debugLabel: 'OsdSeekBar');
  final FocusNode _osdPrevFocusNode = FocusNode(debugLabel: 'OsdPrevButton');
  final FocusNode _osdNextFocusNode = FocusNode(debugLabel: 'OsdNextButton');
  final FocusNode _osdPrevEpFocusNode = FocusNode(debugLabel: 'OsdPrevEpButton');
  final FocusNode _osdNextEpFocusNode = FocusNode(debugLabel: 'OsdNextEpButton');
  final FocusNode _osdMuteFocusNode = FocusNode(debugLabel: 'OsdMuteButton');
  final FocusNode _osdSourcesFocusNode = FocusNode(debugLabel: 'OsdSourcesButton');
  final FocusNode _osdPinVerifyFocusNode =
      FocusNode(debugLabel: 'OsdPinVerifyButton');
  final FocusNode _osdFavFocusNode = FocusNode(debugLabel: 'OsdFavButton');
  final FocusNode _osdWatchlistFocusNode = FocusNode(debugLabel: 'OsdWatchlistButton');
  final FocusNode _osdAudioFocusNode = FocusNode(debugLabel: 'OsdAudioButton');
  final FocusNode _osdSubFocusNode = FocusNode(debugLabel: 'OsdSubButton');
  final FocusNode _osdAspectFocusNode = FocusNode(debugLabel: 'OsdAspectButton');
  final FocusNode _osdSplitViewFocusNode = FocusNode(debugLabel: 'OsdSplitViewButton');
  final FocusNode _osdPipFocusNode = FocusNode(debugLabel: 'OsdPipButton');
  final FocusNode _osdOmAiFocusNode = FocusNode(debugLabel: 'OsdOmAiButton');
  final FocusNode _osdVlcFocusNode = FocusNode(debugLabel: 'OsdVlcButton');
  final FocusNode _topLeftBackFocus = FocusNode(debugLabel: 'TopLeftBackButton');
  final FocusNode _quickSyncHudFocusNode = FocusNode(debugLabel: 'QuickSyncHud');
  final FocusScopeNode _resumeFocusScopeNode =
      FocusScopeNode(debugLabel: 'ResumePromptScope');
  final FocusNode _resumeBtnFocusNode = FocusNode(debugLabel: 'ResumeButton');
  final FocusNode _dismissBtnFocusNode = FocusNode(debugLabel: 'DismissButton');
  final FocusScopeNode _skipFocusScopeNode =
      FocusScopeNode(debugLabel: 'SkipPromptScope');
  final FocusNode _skipActionFocusNode = FocusNode(debugLabel: 'SkipActionButton');
  final FocusNode _skipDismissFocusNode = FocusNode(debugLabel: 'SkipDismissButton');

  bool get _isLiveMode =>
      widget.isLive ??
      (widget.iptvChannel?.isLive == true ||
          widget.mediaType.trim().toLowerCase() == 'iptv');

  bool get _isCatchupPlayback {
    final type = widget.mediaType.trim().toLowerCase();
    final sub = widget.subtitle.trim().toLowerCase();
    return type == 'catchup' || sub.endsWith('• catch-up');
  }

  bool get _showSeekBar => !_isLiveMode || _isCatchupPlayback;

  bool get _isLiveStreamUrl {
    final lower = _activeUrl.trim().toLowerCase();
    final isHlsOrTs = lower.contains('.m3u8') ||
        lower.contains('.ts') ||
        RegExp(r'/live/').hasMatch(lower);
    return isHlsOrTs && _player.duration.value == Duration.zero;
  }

  bool get _isLiveWatchdogTarget => _isLiveMode || _isLiveStreamUrl;

  String get _activeCustomHeader {
    final entryHeader = _activeChannelEntry?.customHeader.trim() ?? '';
    if (entryHeader.isNotEmpty) return entryHeader;
    return widget.customHeader;
  }

  bool get _isSeriesContent {
    if (_isLiveMode) return false;
    final t = widget.mediaType.trim().toLowerCase();
    return t == 'series' || t == 'tv' || _episodeQueue.isNotEmpty;
  }

  bool get _isFirstEpisode =>
      (_activeSeason <= 1) && (_activeEpisode <= 1);

  bool get _canPrevEpisode =>
      _isSeriesContent &&
      !_isFirstEpisode &&
      (_episodeQueueIdx > 0 || _activeEpisode > 1 || _activeSeason > 1);

  bool get _canNextEpisode =>
      _isSeriesContent &&
      ((_episodeQueueIdx + 1 < _episodeQueue.length) ||
          (_totalEpisodesInSeason > 0 &&
              _activeEpisode < _totalEpisodesInSeason) ||
          _hasNextSeason);

  String get _watchlistId {
    final parent = widget.historyParentId.trim();
    if (parent.isNotEmpty) return parent;
    final media = widget.mediaId.trim().split(':').first.trim();
    if (media.isNotEmpty) return media;
    return widget.imdbId.trim();
  }

  String get _watchlistMediaType => _isSeriesContent ? 'series' : 'movie';

  Map<String, String> get _mergedHeaders {
    final headers = <String, String>{
      if (_activeChannelEntry != null &&
          _activeChannelEntry!.customHeader.trim().isNotEmpty)
        ...FloxPlayerService.buildPlaybackHeaders(
          customHeader: _activeChannelEntry!.customHeader,
        ),
      ...widget.httpHeaders,
      ...widget.customHeaders,
    };
    if (_isLiveWatchdogTarget) {
      headers.putIfAbsent('Connection', () => 'keep-alive');
      headers.addAll(_liveDemuxerReconnectFlags);
    }
    return headers;
  }

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    FloxNavShell.instance.pushFullScreenVideo(
      isLive: _isLiveMode && !_isCatchupPlayback,
    );
    _activeTitle = sanitizeFloxDisplayText(widget.title);
    _activeSubtitle = sanitizeFloxDisplayText(widget.subtitle);
    _activeUrl = widget.streamUrl;
    _activeHistoryId = widget.historyId?.trim().isNotEmpty == true
        ? widget.historyId!.trim()
        : (widget.mediaId.trim().isNotEmpty
            ? widget.mediaId.trim()
            : 'vod_${widget.streamUrl.hashCode}');
    _activeSeason = widget.seasonNumber;
    _activeEpisode = widget.episodeNumber;
    _episodeQueue = List<FloxPlayerEpisodeItem>.from(widget.episodeQueue);
    _episodeQueueIdx = widget.initialQueueIndex;
    _channelIdx = widget.channelQueue.indexOf(widget.streamUrl);
    if (_channelIdx < 0) _channelIdx = 0;
    _activeChannelEntry = widget.iptvChannel ??
        (_channelIdx < widget.channelEntries.length
            ? widget.channelEntries[_channelIdx]
            : null);

    _aspectMode = switch (FloxExtendedSettingsStore.defaultAspectRatio.toLowerCase()) {
      'fill' => FloxVideoAspectMode.fill,
      'zoom' => FloxVideoAspectMode.zoom,
      _ => FloxVideoAspectMode.fit,
    };

    _activeProviderId = widget.initialProviderId;
    _activeQuality = widget.initialQuality;
    _activeFilterSnapshot = widget.initialFilterSnapshot;
    _pendingAudioLang = widget.initialAudioLang;
    _pendingAudioIndex = widget.initialAudioIndex;
    _pendingSubtitleLang = widget.initialSubtitleLang;
    _pendingSubtitleEnabled = widget.initialSubtitleEnabled;

    _updateClock();
    _clockTimer = Timer.periodic(const Duration(seconds: 30), (_) => _updateClock());
    if (!_isLiveMode) {
      _historyTimer =
          Timer.periodic(const Duration(seconds: 10), (_) => _persistWatchProgress());
    }

    _player.isCompleted.addListener(_onPlayerCompleted);
    _player.errorMessage.addListener(_onPlayerError);
    _player.isPlaying.addListener(_onPlayingChangedForSportsVerify);
    _player.videoSize.addListener(_onVideoSizeForVerifier);
    _player.position.addListener(_onPositionForSkipSegments);
    if (_isLiveMode) {
      FloxIptvDatabase.instance.revision.addListener(_onIptvDbRevisionChanged);
      unawaited(_refreshFavoriteLiveIds());
      unawaited(
        VerifiedSportsMatchStore.instance.ensureLoaded().then((_) {
          if (mounted) setState(() {});
        }),
      );
      if (_hasExplicitSportsTarget) {
        _scheduleSportsAutoLearn();
      }
    }
    if (!FloxWatchlistRepository.instance.isLoaded) {
      unawaited(FloxWatchlistRepository.instance.load());
    }
    if (_isSeriesContent) {
      unawaited(_hydrateSeriesEpisodesIfNeeded());
    }
    final cachedCert = widget.mediaId.trim().isNotEmpty
        ? FloxContentRatingService.instance
            .getCachedSync(widget.mediaId, isTv: _isSeriesContent)
        : null;
    if (ParentalControlService.instance.shouldBlockPlayback(
      title: widget.title,
      group: '${widget.subtitle} ${widget.guideSummary ?? ''}',
      certification: cachedCert ?? '',
    )) {
      _exiting = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            backgroundColor: Color(0xFF7F1D1D),
            content: Text(
              'Blocked by Parental Controls. Enter a PIN-locked profile to play restricted content.',
            ),
          ),
        );
        if (Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      });
      return;
    }

    _scheduleOsdHide();
    if (_showOsd) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_showOsd ||
            _showingModalSheet ||
            _resumePromptMs != null ||
            _player.errorMessage.value != null) {
          return;
        }
        _focusBottomBarPrimary();
      });
    }
    _applySavedSubtitleOffsetForActiveMedia();
    _startStallWatchdog(resetPosition: true);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _systemChannel.setMethodCallHandler(_handleSystemMethodCall);
      unawaited(_detectPipCapability());
    }
    _bootPlayback();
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
  void didPushNext() {
    // Only stop if a new full-page route was pushed over the player (not an in-player modal sheet/dialog).
    if (!_showingModalSheet && !_exiting) {
      _player.cancelPendingOpens();
      if (mounted) {
        setState(() {
          _activeUrl = '';
          _activeChannelEntry = null;
        });
      } else {
        _activeUrl = '';
        _activeChannelEntry = null;
      }
      unawaited(_player.stop());
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bg = state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden;
    if (bg != _appInBackground) {
      if (mounted) {
        setState(() => _appInBackground = bg);
      } else {
        _appInBackground = bg;
      }
      if (bg) {
        _clockTimer?.cancel();
        _clockTimer = null;
        _historyTimer?.cancel();
        _historyTimer = null;
        _osdTimer?.cancel();
      } else {
        _updateClock();
        _clockTimer ??= Timer.periodic(
          const Duration(seconds: 30),
          (_) => _updateClock(),
        );
        if (!_isLiveMode) {
          _historyTimer ??= Timer.periodic(
            const Duration(seconds: 10),
            (_) => _persistWatchProgress(),
          );
        }
      }
    }
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    if (_subscribedRoute != null) {
      floxRouteObserver.unsubscribe(this);
      _subscribedRoute = null;
    }
    FloxNavShell.instance.popFullScreenVideo();
    _osdTimer?.cancel();
    _osdTimer = null;
    _clockTimer?.cancel();
    _clockTimer = null;
    _historyTimer?.cancel();
    _historyTimer = null;
    _upNextCountdownTimer?.cancel();
    _upNextCountdownTimer = null;
    _stallWatchdogTimer?.cancel();
    _stallWatchdogTimer = null;
    _cancelLiveRetryWait();
    _sportsVerifyTimer?.cancel();
    _sportsVerifyTimer = null;
    _actionBadgeTimer?.cancel();
    _actionBadgeTimer = null;
    _seekDebounceTimer?.cancel();
    _seekDebounceTimer = null;
    _seekThumbnailController.dispose();
    _hybridBannerTimer?.cancel();
    _hybridBannerTimer = null;
    _stopStallWatchdog();
    _player.isCompleted.removeListener(_onPlayerCompleted);
    _player.errorMessage.removeListener(_onPlayerError);
    _player.isPlaying.removeListener(_onPlayingChangedForSportsVerify);
    _player.videoSize.removeListener(_onVideoSizeForVerifier);
    _player.position.removeListener(_onPositionForSkipSegments);
    FloxIptvDatabase.instance.revision.removeListener(_onIptvDbRevisionChanged);
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      _systemChannel.setMethodCallHandler(null);
    }
    _closeSplitView(notify: false);
    _player.cancelPendingOpens();
    _activeUrl = '';
    _activeChannelEntry = null;
    unawaited(_player.safeStopAndRelease());
    _rootFocus.dispose();
    _errorVlcFocusNode.dispose();
    _switchBackupFocusNode.dispose();
    _osdPlayFocusNode.dispose();
    _osdSeekBarFocusNode.dispose();
    _osdPrevFocusNode.dispose();
    _osdNextFocusNode.dispose();
    _osdPrevEpFocusNode.dispose();
    _osdNextEpFocusNode.dispose();
    _osdMuteFocusNode.dispose();
    _osdSourcesFocusNode.dispose();
    _osdPinVerifyFocusNode.dispose();
    _osdFavFocusNode.dispose();
    _osdWatchlistFocusNode.dispose();
    _osdAudioFocusNode.dispose();
    _osdSubFocusNode.dispose();
    _osdAspectFocusNode.dispose();
    _osdSplitViewFocusNode.dispose();
    _osdPipFocusNode.dispose();
    _osdOmAiFocusNode.dispose();
    _osdVlcFocusNode.dispose();
    _topLeftBackFocus.dispose();
    _quickSyncHudFocusNode.dispose();
    _resumeFocusScopeNode.dispose();
    _resumeBtnFocusNode.dispose();
    _dismissBtnFocusNode.dispose();
    _skipFocusScopeNode.dispose();
    _skipActionFocusNode.dispose();
    _skipDismissFocusNode.dispose();
    _clockNotifier.dispose();
    super.dispose();
  }

  void _updateClock() {
    if (_appInBackground) return;
    if (!_isLiveMode &&
        !FloxExtendedSettingsStore.alwaysShowClockWhileWatching &&
        !_showOsd) {
      return;
    }
    final now = DateTime.now();
    final hour12 = now.hour == 0 ? 12 : (now.hour > 12 ? now.hour - 12 : now.hour);
    final hh = hour12.toString().padLeft(2, '0');
    final mm = now.minute.toString().padLeft(2, '0');
    final suffix = now.hour >= 12 ? 'PM' : 'AM';
    _clockNotifier.value = '$hh:$mm $suffix';
  }

  void _onPositionForSkipSegments() {
    if (!mounted || _isLiveMode || _exiting) return;
    final posMs = _player.position.value.inMilliseconds;
    final durMs = _player.duration.value.inMilliseconds;
    final sec = posMs ~/ 1000;
    if (sec == _lastSkipCheckSec) return;
    _lastSkipCheckSec = sec;

    if (!_restoredTracksForStream && posMs > 500) {
      _restoredTracksForStream = true;
      unawaited(_restorePreferredTracksIfNeeded());
    }

    if (!FloxExtendedSettingsStore.playbackSkipIntrosCredits) {
      if (_activeSkipSegment != null) {
        setState(() => _activeSkipSegment = null);
      }
      return;
    }

    final isEp2Plus = _isSeriesContent && _activeEpisode >= 2;
    const recapStartMs = 0;
    const recapEndMs = 50000; // ~50s recap window (Ep 2+ only)
    final introStartMs = isEp2Plus ? recapEndMs : 0;
    final introEndMs = introStartMs + 85000; // ~85s intro window
    final creditsStartMs = durMs >= 120000 ? durMs - 75000 : -1;
    final creditsEndMs = durMs;

    String? nextSegment;
    int targetMs = 0;

    // 1. Recaps (Episode 2+ only — never on Episode 1 or Movies)
    if (isEp2Plus &&
        recapEndMs > recapStartMs &&
        durMs > recapEndMs + 30000 &&
        posMs >= recapStartMs &&
        posMs < recapEndMs) {
      final mode = FloxExtendedSettingsStore.skipRecapMode;
      if (mode == 'Skip by itself' &&
          !_autoSkippedSegments.contains('recap')) {
        _autoSkippedSegments.add('recap');
        unawaited(_player.seekTo(const Duration(milliseconds: recapEndMs)));
        _player.toastMessage.value = 'Skipped recap';
        return;
      }
      if (mode == 'Button' && !_dismissedSkipSegments.contains('recap')) {
        nextSegment = 'recap';
        targetMs = recapEndMs;
      }
    }
    // 2. Intros (strictly after any active Recap window has ended)
    else if (introEndMs > introStartMs &&
        (!isEp2Plus || posMs >= recapEndMs) &&
        durMs > introEndMs + 45000 &&
        posMs >= introStartMs &&
        posMs < introEndMs) {
      final mode = FloxExtendedSettingsStore.skipIntroMode;
      if (mode == 'Skip by itself' &&
          !_autoSkippedSegments.contains('intro')) {
        _autoSkippedSegments.add('intro');
        unawaited(_player.seekTo(Duration(milliseconds: introEndMs)));
        _player.toastMessage.value = 'Skipped intro';
        return;
      }
      if (mode == 'Button' && !_dismissedSkipSegments.contains('intro')) {
        nextSegment = 'intro';
        targetMs = introEndMs;
      }
    }
    // 3. Credits / Next Episode (strictly hidden on final episode!)
    else if (_canNextEpisode &&
        durMs >= 120000 &&
        creditsStartMs >= 0 &&
        creditsEndMs > creditsStartMs &&
        posMs >= creditsStartMs &&
        posMs < creditsEndMs) {
      final mode = FloxExtendedSettingsStore.skipCreditsMode;
      if (mode == 'Skip by itself' &&
          !_autoSkippedSegments.contains('credits')) {
        _autoSkippedSegments.add('credits');
        unawaited(_playNextInQueue());
        return;
      }
      if (mode == 'Button' && !_dismissedSkipSegments.contains('credits')) {
        nextSegment = 'credits';
        targetMs = durMs;
      }
    }

    if (nextSegment != _activeSkipSegment || targetMs != _activeSkipTargetMs) {
      final prevSegment = _activeSkipSegment;
      setState(() {
        _activeSkipSegment = nextSegment;
        _activeSkipTargetMs = targetMs;
      });
      if (nextSegment == null && prevSegment != null) {
        if (_skipActionFocusNode.hasFocus || _skipDismissFocusNode.hasFocus) {
          _restoreFocusAfterSkipPrompt();
        }
      }
    }
  }

  void _triggerSkipPrimaryAction() {
    final seg = _activeSkipSegment;
    final target = _activeSkipTargetMs;
    if (seg == null) return;
    setState(() {
      _dismissedSkipSegments.add(seg);
      _activeSkipSegment = null;
    });
    if (seg == 'credits') {
      unawaited(_playNextInQueue());
    } else {
      unawaited(_player.seekTo(Duration(milliseconds: target)));
      _restoreFocusAfterSkipPrompt();
    }
  }

  void _dismissSkipPrompt() {
    final seg = _activeSkipSegment;
    if (seg == null) return;
    setState(() {
      _dismissedSkipSegments.add(seg);
      _activeSkipSegment = null;
    });
    _restoreFocusAfterSkipPrompt();
  }

  void _restoreFocusAfterSkipPrompt() {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _showingModalSheet || _player.errorMessage.value != null) {
        return;
      }
      if (_showOsd &&
          _firstUtilityFocusNode.canRequestFocus &&
          _firstUtilityFocusNode.context != null) {
        _firstUtilityFocusNode.requestFocus();
        return;
      }
      if (_rootFocus.canRequestFocus && _rootFocus.context != null) {
        _rootFocus.requestFocus();
      }
    });
  }

  bool _isContainerUnsupportedError(String raw) {
    final low = raw.toLowerCase();
    return low.contains('error_code_parsing_container_unsupported') ||
        low.contains('parsing_container_unsupported') ||
        low.contains('container_unsupported') ||
        low.contains('container unsupported');
  }

  Future<void> _restorePreferredTracksIfNeeded() async {
    try {
      await _player.refreshTracks();
      final audioTracks = _player.audioTracks.value;
      if (audioTracks.isNotEmpty) {
        FloxAudioTrack? match;
        final wantLang = _pendingAudioLang.trim().toLowerCase();
        if (wantLang.isNotEmpty) {
          match = audioTracks.where((t) {
            final tl = t.language.trim().toLowerCase();
            final lbl = t.displayLabel.toLowerCase();
            return tl == wantLang ||
                tl.startsWith(wantLang) ||
                lbl.contains(wantLang);
          }).firstOrNull;
        }
        if (match == null &&
            _pendingAudioIndex >= 0 &&
            _pendingAudioIndex < audioTracks.length) {
          match = audioTracks[_pendingAudioIndex];
        }
        if (match != null && !match.selected) {
          await _player.selectAudioTrack(match.groupIndex, match.trackIndex);
        }
      }

      if (_pendingSubtitleEnabled == true &&
          _pendingSubtitleLang.trim().isNotEmpty) {
        final wantSub = _pendingSubtitleLang.trim().toLowerCase();
        final subTracks = _player.subtitleTracks.value;
        final subMatch = subTracks.where((s) {
          final sl = s.language.trim().toLowerCase();
          return sl == wantSub ||
              sl.startsWith(wantSub) ||
              s.displayLabel.toLowerCase().contains(wantSub);
        }).firstOrNull;
        if (subMatch != null && !subMatch.selected) {
          await _player.selectSubtitleTrack(
            subMatch.groupIndex,
            subMatch.trackIndex,
          );
        }
      }
    } catch (e) {
      debugPrint('[PlayerScreen] restore preferred tracks warning: $e');
    }
  }

  bool _canFocusMounted(FocusNode? node) =>
      node != null && node.context != null && node.canRequestFocus;

  List<FocusNode> get _allBottomBarFocusNodes => <FocusNode>[
        _osdPlayFocusNode,
        _osdPrevFocusNode,
        _osdNextFocusNode,
        _osdPrevEpFocusNode,
        _osdNextEpFocusNode,
        _osdMuteFocusNode,
        _osdSourcesFocusNode,
        _osdPinVerifyFocusNode,
        _osdFavFocusNode,
        _osdWatchlistFocusNode,
        _osdAudioFocusNode,
        _osdSubFocusNode,
        _osdAspectFocusNode,
        _osdSplitViewFocusNode,
        _osdVlcFocusNode,
      ];

  bool get _isFocusInBottomBar =>
      _allBottomBarFocusNodes.any((n) => n.hasFocus);

  FocusNode get _primaryBottomBarFocusNode {
    final showLiveZap = _isLiveMode &&
        (widget.channelQueue.length > 1 || widget.onChannelZap != null);
    final candidates = <FocusNode>[
      _osdPlayFocusNode,
      if (showLiveZap) _osdPrevFocusNode,
      if (_isSeriesContent) _osdPrevEpFocusNode,
      _osdMuteFocusNode,
      _osdSourcesFocusNode,
      _osdPinVerifyFocusNode,
      _osdFavFocusNode,
      _osdWatchlistFocusNode,
      _osdAudioFocusNode,
      _osdSubFocusNode,
      _osdAspectFocusNode,
      _osdSplitViewFocusNode,
      _osdVlcFocusNode,
      _topLeftBackFocus,
    ];
    for (final node in candidates) {
      if (_canFocusMounted(node)) return node;
    }
    return _rootFocus;
  }

  void _focusBottomBarPrimary() {
    final target = _primaryBottomBarFocusNode;
    if (_canFocusMounted(target)) {
      target.requestFocus();
    }
  }

  FocusNode get _firstUtilityFocusNode => _primaryBottomBarFocusNode;

  String get _rawExplicitSportsKey => widget.sportsBroadcasterKey.trim();

  bool get _hasExplicitSportsTarget =>
      _isLiveMode &&
      SportsChannelMatcher.canonicalBroadcasterKey(_rawExplicitSportsKey)
          .isNotEmpty;

  String get _sportsBroadcasterKey {
    final explicit =
        SportsChannelMatcher.canonicalBroadcasterKey(_rawExplicitSportsKey);
    if (explicit.isNotEmpty) return explicit;
    final titleCandidate = _activeTitle.trim().isNotEmpty
        ? _activeTitle.trim()
        : (_activeChannelEntry?.name.trim().isNotEmpty == true
            ? _activeChannelEntry!.name.trim()
            : widget.title.trim());
    final inferred =
        SportsChannelMatcher.canonicalBroadcasterKey(titleCandidate);
    if (inferred.isNotEmpty) return inferred;
    final normalized = SportsChannelMatcher.normalize(titleCandidate);
    return normalized.isNotEmpty ? normalized : 'channel';
  }

  bool get _hasSportsVerifyTarget => _isLiveMode;

  String _formatPinVerifyLabel({
    required String key,
    required bool isPinned,
  }) {
    final prefix = isPinned ? 'Verified' : 'Pin';
    if (key.isEmpty || key == 'channel' || key.length > 14) {
      return prefix;
    }
    return '$prefix ${key.toUpperCase()}';
  }

  String get _activeChannelIdForVerify {
    final entryId = _activeChannelEntry?.id.trim() ?? '';
    if (entryId.isNotEmpty) return entryId;
    if (_channelIdx >= 0 && _channelIdx < widget.channelIds.length) {
      return widget.channelIds[_channelIdx].trim();
    }
    return widget.mediaId.trim();
  }

  String get _activeProviderForVerify {
    final entryProv = _activeChannelEntry?.sourceName.trim() ?? '';
    if (entryProv.isNotEmpty) return entryProv;
    return widget.sportsProviderName.trim();
  }

  void _onIptvDbRevisionChanged() {
    if (!mounted || !_isLiveMode) return;
    unawaited(_refreshFavoriteLiveIds());
  }

  Future<void> _refreshFavoriteLiveIds() async {
    if (!_isLiveMode) return;
    try {
      final ids = await FloxIptvDatabase.instance.getFavoriteIds('live');
      if (!mounted) return;
      setState(() {
        _favoriteLiveIds = ids;
      });
    } catch (e) {
      debugPrint('[PlayerScreen] load live favorites warning: $e');
    }
  }

  Future<void> _toggleChannelFavorite() async {
    if (!_isLiveMode) return;
    final channelId = _activeChannelIdForVerify;
    if (channelId.isEmpty) return;
    final added = await FloxIptvDatabase.instance.toggleFavorite(
      itemId: channelId,
      kind: 'live',
      name: _activeChannelEntry?.name.isNotEmpty == true
          ? _activeChannelEntry!.name
          : _activeTitle,
      groupName: _activeChannelEntry?.group ?? '',
      logo: _activeChannelEntry?.backdropUrl.isNotEmpty == true
          ? _activeChannelEntry!.backdropUrl
          : widget.posterUrl,
    );
    if (!mounted) return;
    setState(() {
      if (added) {
        _favoriteLiveIds.add(channelId);
      } else {
        _favoriteLiveIds.remove(channelId);
      }
    });
    _showActionBadge(
      added ? 'Added to Favourites' : 'Removed from Favourites',
      added ? Icons.star_rounded : Icons.star_outline_rounded,
    );
    _scheduleOsdHide();
  }

  void _onVideoSizeForVerifier() {
    if (!mounted || _exiting || !_isLiveMode || _activeUrl.trim().isEmpty) {
      return;
    }
    final sz = _player.videoSize.value;
    final w = sz.width.round();
    final h = sz.height.round();
    if (w <= 16 || h <= 9) return;
    SportsStreamVerifier.instance.recordPlaybackMetadata(
      url: _activeUrl,
      width: w,
      height: h,
    );
  }

  void _onPlayingChangedForSportsVerify() {
    if (!_hasExplicitSportsTarget) return;
    if (_player.isPlaying.value &&
        !_userPaused &&
        _player.errorMessage.value == null) {
      _scheduleSportsAutoLearn();
    } else {
      _sportsVerifyTimer?.cancel();
      _sportsVerifyTimer = null;
    }
  }

  void _scheduleSportsAutoLearn() {
    _sportsVerifyTimer?.cancel();
    _sportsVerifyTimer = null;
    if (!_hasExplicitSportsTarget ||
        _sportsAutoLearnedCurrent ||
        _exiting ||
        _userPaused ||
        _player.errorMessage.value != null) {
      return;
    }
    _sportsVerifyTimer = Timer(const Duration(seconds: 15), () {
      if (!mounted ||
          _exiting ||
          _userPaused ||
          !_player.isPlaying.value ||
          _player.errorMessage.value != null ||
          _sportsAutoLearnedCurrent) {
        return;
      }
      _sportsAutoLearnedCurrent = true;
      unawaited(
        VerifiedSportsMatchStore.instance.saveMatch(
          rawBroadcasterKey: _sportsBroadcasterKey,
          channelId: _activeChannelIdForVerify,
          providerName: _activeProviderForVerify,
          channelTitle: _activeTitle,
          manualPin: false,
        ),
      );
    });
  }

  Future<void> _togglePinSportsMatch() async {
    if (!_hasSportsVerifyTarget) return;
    final store = VerifiedSportsMatchStore.instance;
    await store.ensureLoaded();
    final key = _sportsBroadcasterKey;
    final toastLabel = (key.isEmpty || key == 'channel' || key.length > 18)
        ? _activeTitle
        : key.toUpperCase();
    final currentlyPinned = store.isPinned(
      key,
      channelId: _activeChannelIdForVerify,
      providerName: _activeProviderForVerify,
      channelTitle: _activeTitle,
    );
    if (currentlyPinned) {
      await store.removeMatch(key);
      _showActionBadge('Unpinned from $toastLabel', Icons.push_pin_outlined);
    } else {
      await store.saveMatch(
        rawBroadcasterKey: key,
        channelId: _activeChannelIdForVerify,
        providerName: _activeProviderForVerify,
        channelTitle: _activeTitle,
        manualPin: true,
      );
      _sportsAutoLearnedCurrent = true;
      _showActionBadge('Verified for $toastLabel', Icons.push_pin_rounded);
    }
    _scheduleOsdHide();
  }

  void _showActionBadge(String text, IconData icon) {
    _actionBadgeTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _actionBadgeText = text;
      _actionBadgeIcon = icon;
    });
    _actionBadgeTimer = Timer(const Duration(milliseconds: 1400), () {
      if (!mounted) return;
      setState(() {
        _actionBadgeText = null;
        _actionBadgeIcon = null;
      });
    });
  }

  void _accumulateSeek(Duration step) {
    if (_isLiveWatchdogTarget) return;
    final dur = _player.duration.value;
    final base = _pendingSeekTarget ?? _player.position.value;
    var nextTarget = base + step;
    if (nextTarget < Duration.zero) nextTarget = Duration.zero;
    if (dur > Duration.zero && nextTarget > dur) nextTarget = dur;

    final actualStep = nextTarget - base;
    final nextDelta = _pendingSeekDelta + actualStep;

    if (!mounted) return;
    setState(() {
      _pendingSeekTarget = nextTarget;
      _pendingSeekDelta = nextDelta;
      _lastSeekPreviewTarget = nextTarget;
    });

    if (_showOsd) {
      _scheduleOsdHide();
      FloxNavShell.instance.pulseBottomHint();
    }

    _seekDebounceTimer?.cancel();
    _seekDebounceTimer = Timer(
      const Duration(milliseconds: 900),
      _commitPendingSeek,
    );
  }

  void _commitPendingSeek() {
    _seekDebounceTimer?.cancel();
    _seekDebounceTimer = null;
    _seekThumbnailController.dispose();
    final target = _pendingSeekTarget;
    if (target == null) return;
    _lastWatchdogPos = target;
    _frozenWatchdogTicks = 0;
    if (mounted) {
      setState(() {
        _pendingSeekTarget = null;
        _pendingSeekDelta = Duration.zero;
      });
    } else {
      _pendingSeekTarget = null;
      _pendingSeekDelta = Duration.zero;
    }
    _player.seekTo(target);
    if (!_userPaused && !_player.isPlaying.value) {
      _player.play();
    }
  }

  void _cancelPendingSeek() {
    _seekDebounceTimer?.cancel();
    _seekDebounceTimer = null;
    _seekThumbnailController.dispose();
    if (_pendingSeekTarget != null && mounted) {
      setState(() {
        _pendingSeekTarget = null;
        _pendingSeekDelta = Duration.zero;
      });
    } else {
      _pendingSeekTarget = null;
      _pendingSeekDelta = Duration.zero;
    }
  }

  void _togglePlayPause() {
    if (_player.isPlaying.value) {
      _userPaused = true;
      _stopStallWatchdog();
      _player.pause();
    } else {
      _userPaused = false;
      _startStallWatchdog();
      _player.play();
    }
  }

  Future<void> _openPlayerOmAiOverlay() async {
    _osdTimer?.cancel();
    _showingModalSheet = true;
    final prevVolume = _isMuted ? 0.0 : _volume;
    final wasPlaying = !_userPaused && _player.isPlaying.value;
    try {
      if (_isLiveMode) {
        await _player.setVolume(0.0);
      } else if (wasPlaying) {
        await _player.pause();
      }
      if (!mounted) return;
      await showOmAiOverlay(
        context: context,
        currentScreenContext:
            _isLiveMode ? OmAiScreenContext.liveTv : OmAiScreenContext.vod,
        routeLabel: _isLiveMode ? 'Live TV Player' : 'Video Player',
        returnFocusNode: _osdOmAiFocusNode,
      );
    } finally {
      _showingModalSheet = false;
      if (mounted) {
        if (_isLiveMode) {
          await _player.setVolume(prevVolume);
        } else if (wasPlaying && !_userPaused) {
          await _player.play();
        }
        _scheduleOsdHide();
      }
    }
  }

  void _hideOsdNow() {
    _osdTimer?.cancel();
    if (_showOsd && mounted) {
      setState(() {
        _showOsd = false;
        _seekBarPreview = null;
      });
    }
    FloxNavShell.instance.setPlayerControlsVisible(false);
    _seekThumbnailController.cancelPending();
    FloxNavShell.instance.hideBottomHint();
    if (_rootFocus.canRequestFocus) {
      _rootFocus.requestFocus();
    }
  }

  void _scheduleOsdHide() {
    _osdTimer?.cancel();
    if (_showingModalSheet || _resumePromptMs != null) return;
    _osdTimer = Timer(const Duration(milliseconds: 3500), () {
      if (mounted &&
          !_showingModalSheet &&
          _resumePromptMs == null &&
          _player.errorMessage.value == null) {
        _hideOsdNow();
      }
    });
  }

  void _revealOsd({bool requestControlsFocus = false}) {
    if (_showingModalSheet) return;
    final wasHidden = !_showOsd;
    if (!_showOsd && mounted) {
      setState(() => _showOsd = true);
    }
    FloxNavShell.instance.setPlayerControlsVisible(true);
    FloxNavShell.instance.pulseBottomHint();
    if ((wasHidden || requestControlsFocus) && _resumePromptMs == null) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted ||
            !_showOsd ||
            _showingModalSheet ||
            _resumePromptMs != null) {
          return;
        }
        _focusBottomBarPrimary();
      });
    }
    _scheduleOsdHide();
  }

  void _showResumePrompt(int positionMs) {
    if (_resumePromptResolved || !mounted || _exiting) return;
    _osdTimer?.cancel();
    _upNextCountdownTimer?.cancel();
    setState(() {
      _resumePromptMs = positionMs;
      _activeSkipSegment = null;
      _upNextSecondsLeft = 0;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted &&
          _resumePromptMs != null &&
          _resumeBtnFocusNode.canRequestFocus &&
          _resumeBtnFocusNode.context != null) {
        _resumeBtnFocusNode.requestFocus();
      }
    });
  }

  Future<void> _acceptResumePrompt() async {
    final ms = _resumePromptMs;
    if (ms == null) return;
    if (mounted) {
      setState(() {
        _resumePromptMs = null;
        _resumePromptResolved = true;
      });
    } else {
      _resumePromptMs = null;
      _resumePromptResolved = true;
    }
    try {
      final target = Duration(milliseconds: ms);
      _lastWatchdogPos = target;
      _frozenWatchdogTicks = 0;
      await _player.seekTo(target);
      if (!_player.isPlaying.value) {
        await _player.play();
      }
    } catch (e) {
      debugPrint('[PlayerScreen] Resume seek failed: $e');
    }
    _restoreFocusAfterResumePrompt();
  }

  void _dismissResumePrompt() {
    if (_resumePromptMs == null && _resumePromptResolved) return;
    if (mounted) {
      setState(() {
        _resumePromptMs = null;
        _resumePromptResolved = true;
      });
    } else {
      _resumePromptMs = null;
      _resumePromptResolved = true;
    }
    _restoreFocusAfterResumePrompt();
  }

  void _restoreFocusAfterResumePrompt() {
    _scheduleOsdHide();
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _showingModalSheet) return;
      if (_showOsd) {
        final target = _firstUtilityFocusNode;
        if (target.canRequestFocus && target.context != null) {
          target.requestFocus();
          return;
        }
      }
      if (_rootFocus.canRequestFocus && _rootFocus.context != null) {
        _rootFocus.requestFocus();
      }
    });
  }

  Future<FloxMediaOpenResult> _stopAndOpenStream({
    required String rawUrl,
    required String ownerId,
    String channelId = '',
    bool isLive = false,
    Map<String, String>? headers,
    String customHeader = '',
    Duration? startPosition,
    String? subtitleUrl,
    String? subtitleMimeType,
    String? subtitleLabel,
    bool autoPlay = true,
    String imdbId = '',
    String tmdbId = '',
    bool isSeriesContent = false,
    int season = 0,
    int episode = 0,
    List<String> initialExternalSubtitles = const [],
  }) async {
    final gen = ++_openGeneration;
    _cancelLiveRetryWait();
    if (!(isLive && _player.isAndroidNative)) {
      try {
        await _player.stop();
      } catch (e) {
        debugPrint('[PlayerScreen] stop() error: $e');
      }
    }
    if (gen != _openGeneration || !mounted || _exiting) {
      return FloxMediaOpenResult.cancelled();
    }
    try {
      unawaited(
        _seekThumbnailController.prepareForStream(
          streamUrl: rawUrl,
          headers: headers ?? const {},
          isLive: isLive,
        ),
      );
      return await _player.openStream(
        rawUrl: rawUrl,
        ownerId: ownerId,
        channelId: channelId,
        isLive: isLive,
        headers: headers,
        customHeader: customHeader,
        startPosition: startPosition,
        subtitleUrl: subtitleUrl,
        subtitleMimeType: subtitleMimeType,
        subtitleLabel: subtitleLabel,
        autoPlay: autoPlay,
        imdbId: imdbId,
        tmdbId: tmdbId,
        isSeriesContent: isSeriesContent,
        season: season,
        episode: episode,
        initialExternalSubtitles: initialExternalSubtitles,
      );
    } catch (e) {
      debugPrint('[PlayerScreen] openStream() error: $e');
      if (mounted && gen == _openGeneration && !_exiting) {
        _player.isBuffering.value = false;
        _player.errorMessage.value = 'Unable to open stream: $e';
      }
      return const FloxMediaOpenResult(opened: false);
    }
  }

  Future<void> _bootPlayback() async {
    Duration? startPos = widget.initialPosition;

    if (!_isLiveMode && (startPos == null || startPos <= Duration.zero)) {
      final hist = await FloxIptvDatabase.instance.getWatchHistory(_activeHistoryId);
      if (hist != null && !hist.watched && hist.positionMs > 10000) {
        if (mounted) {
          _showResumePrompt(hist.positionMs);
        }
      }
    }

    if (widget.promoteActivePreview &&
        _player.canPromoteActiveStream(url: _activeUrl)) {
      unawaited(
        _seekThumbnailController.prepareForStream(
          streamUrl: _activeUrl,
          headers: _mergedHeaders,
          isLive: _isLiveMode,
        ),
      );
      _player.transferOwnership(_ownerId);
      await _player.play();
      await _player.refreshTracks();
      return;
    }

    await _stopAndOpenStream(
      rawUrl: _activeUrl,
      ownerId: _ownerId,
      channelId: _channelIdx < widget.channelIds.length
          ? widget.channelIds[_channelIdx]
          : '',
      isLive: _isLiveMode,
      headers: _mergedHeaders,
      customHeader: _activeCustomHeader,
      startPosition: startPos,
      autoPlay: true,
      imdbId: widget.imdbId,
      tmdbId: widget.historyParentId.isNotEmpty
          ? widget.historyParentId
          : widget.mediaId,
      isSeriesContent: _isSeriesContent,
      season: _activeSeason,
      episode: _activeEpisode,
      initialExternalSubtitles: widget.externalSubtitles,
    );
  }

  Future<void> _persistWatchProgress({bool forceWatched = false}) async {
    if (_isLiveMode || _activeHistoryId.isEmpty) return;
    final posMs = _player.position.value.inMilliseconds;
    final durMs = _player.duration.value.inMilliseconds;
    if (posMs <= 2000 && !forceWatched) return;

    await FloxIptvDatabase.instance.upsertWatchHistory(
      itemId: _activeHistoryId,
      kind: widget.historyKind.isNotEmpty
          ? widget.historyKind
          : (widget.mediaType == 'series' ? 'vod_series' : 'vod_movie'),
      title: _activeTitle,
      subtitle: _activeSubtitle,
      poster: widget.posterUrl,
      streamUrl: _activeUrl,
      parentId: widget.historyParentId,
      seasonNum: _activeSeason,
      episodeNum: _activeEpisode,
      positionMs: forceWatched && durMs > 0 ? durMs : posMs,
      durationMs: durMs,
      watched: forceWatched || (durMs > 0 && (posMs / durMs) >= 0.92),
    );

    final selectedAudio =
        _player.audioTracks.value.where((t) => t.selected).firstOrNull;
    final selectedSub =
        _player.subtitleTracks.value.where((t) => t.selected).firstOrNull;
    final extSubActive = _player.selectedExternalSubtitleId.value != null &&
        _player.selectedExternalSubtitleId.value!.isNotEmpty;
    final audioLang = selectedAudio?.language.trim().isNotEmpty == true
        ? selectedAudio!.language.trim()
        : _pendingAudioLang;
    final audioIdx = selectedAudio?.trackIndex ?? _pendingAudioIndex;
    final subEnabled = selectedSub != null || extSubActive;
    final subLang = selectedSub?.language.trim().isNotEmpty == true
        ? selectedSub!.language.trim()
        : (extSubActive
            ? (_pendingSubtitleLang.isNotEmpty ? _pendingSubtitleLang : 'en')
            : _pendingSubtitleLang);

    unawaited(
      FloxPlaybackContextStore.instance.saveRecord(
        FloxPlaybackContextRecord(
          itemId: _activeHistoryId,
          parentId: widget.historyParentId,
          seasonNum: _activeSeason,
          episodeNum: _activeEpisode,
          positionMs: forceWatched && durMs > 0 ? durMs : posMs,
          durationMs: durMs,
          lastStreamUrl: _activeUrl,
          lastStreamProviderId: _activeProviderId,
          lastStreamTitle: _activeSubtitle,
          lastStreamQuality: _activeQuality,
          lastAudioTrackLang: audioLang,
          lastAudioTrackIndex: audioIdx,
          lastSubtitleLang: subLang,
          lastSubtitleEnabled: subEnabled,
          lastFilterSnapshot: _activeFilterSnapshot,
          updatedAtMs: DateTime.now().millisecondsSinceEpoch,
        ),
      ),
    );
  }

  void _startStallWatchdog({bool resetPosition = false}) {
    _stallWatchdogTimer?.cancel();
    if (resetPosition) {
      _lastWatchdogPos = Duration.zero;
      _frozenWatchdogTicks = 0;
    }
    _stallWatchdogTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _checkStallWatchdog(),
    );
  }

  void _stopStallWatchdog() {
    _stallWatchdogTimer?.cancel();
    _stallWatchdogTimer = null;
    _frozenWatchdogTicks = 0;
  }

  void _cancelLiveRetryWait() {
    _liveRetryTimer?.cancel();
    _liveRetryTimer = null;
    final c = _liveRetryCompleter;
    _liveRetryCompleter = null;
    if (c != null && !c.isCompleted) {
      c.complete();
    }
  }

  Future<void> _waitForLiveRetryBackoff(Duration delay) async {
    _cancelLiveRetryWait();
    final completer = Completer<void>();
    _liveRetryCompleter = completer;
    _liveRetryTimer = Timer(delay, () {
      _liveRetryTimer = null;
      if (!completer.isCompleted) completer.complete();
    });
    await completer.future;
  }

  String get _activeSubtitleSessionKey {
    if (_isLiveMode) {
      final chId = _activeChannelIdForVerify;
      if (chId.isNotEmpty) return 'live:$chId';
    } else if (_activeHistoryId.isNotEmpty) {
      return 'vod:$_activeHistoryId';
    }
    final t = _activeTitle.trim().toLowerCase();
    return t.isNotEmpty ? 'title:$t' : _activeUrl;
  }

  void _applySavedSubtitleOffsetForActiveMedia() {
    final saved = _subtitleOffsetByKey[_activeSubtitleSessionKey] ?? Duration.zero;
    _player.setSubtitleSyncOffset(saved);
  }

  String _formatSubtitleSyncOffset(Duration d) {
    if (d.inMilliseconds == 0) return '0.0s';
    final sec = d.inMilliseconds / 1000.0;
    return '${sec > 0 ? '+' : ''}${sec.toStringAsFixed(1)}s';
  }

  void _setSubtitleSyncOffset(Duration next, {bool showBadge = true}) {
    final clampedMs = next.inMilliseconds.clamp(-10000, 10000);
    final clamped = Duration(milliseconds: clampedMs);
    final key = _activeSubtitleSessionKey;
    if (clamped == Duration.zero) {
      _subtitleOffsetByKey.remove(key);
    } else {
      _subtitleOffsetByKey[key] = clamped;
    }
    _player.setSubtitleSyncOffset(clamped);
    if (showBadge) {
      _showActionBadge(
        'Subtitle Sync: ${_formatSubtitleSyncOffset(clamped)}',
        Icons.subtitles_rounded,
      );
    }
  }

  void _openQuickSyncHud() {
    _osdTimer?.cancel();
    if (!mounted) return;
    setState(() {
      _showQuickSyncHud = true;
      _showOsd = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted && _showQuickSyncHud && _quickSyncHudFocusNode.canRequestFocus && _quickSyncHudFocusNode.context != null) {
        _quickSyncHudFocusNode.requestFocus();
      }
    });
  }

  void _closeQuickSyncHud() {
    if (!mounted) return;
    setState(() {
      _showQuickSyncHud = false;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      if (_rootFocus.canRequestFocus && _rootFocus.context != null) {
        _rootFocus.requestFocus();
      }
    });
  }

  void _resetWatchdogForNewStream() {
    _cancelLiveRetryWait();
    _stopStallWatchdog();
    _userPaused = false;
    _isAutoRecovering = false;
    _stallRetryCount = 0;
    _liveStallBackup = null;
    _startStallWatchdog(resetPosition: true);
  }

  void _checkStallWatchdog() {
    if (!mounted ||
        _exiting ||
        _userPaused ||
        _isAutoRecovering ||
        _player.isCompleted.value ||
        _player.errorMessage.value != null ||
        _activeUrl.trim().isEmpty) {
      return;
    }

    final isLiveTarget = _isLiveWatchdogTarget;
    if (isLiveTarget && _player.isReconnectingNative.value) {
      return;
    }

    final currentPos = _player.position.value;
    if (currentPos > Duration.zero &&
        (currentPos - _lastWatchdogPos).abs() >=
            const Duration(milliseconds: 250)) {
      _lastWatchdogPos = currentPos;
      _frozenWatchdogTicks = 0;
      _stallRetryCount = 0;
      return;
    }

    if (_player.isPlaying.value ||
        (_player.isBuffering.value && _lastWatchdogPos > Duration.zero)) {
      _frozenWatchdogTicks++;
      final threshold =
          isLiveTarget ? _liveStallThresholdTicks : _vodStallThresholdTicks;
      if (_frozenWatchdogTicks >= threshold) {
        if (!isLiveTarget) {
          _player.recordVodStall('watchdog_triggered');
        }
        final reason = isLiveTarget
            ? 'Live stream stalled for 18s'
            : 'Playback stalled for 12s';
        unawaited(_attemptAutoRecovery(reason: reason));
      }
    }
  }

  Future<void> _attemptAutoRecovery({required String reason}) async {
    if (!mounted ||
        _exiting ||
        _userPaused ||
        _isAutoRecovering ||
        _activeUrl.trim().isEmpty) {
      return;
    }
    final isLiveTarget = _isLiveWatchdogTarget;
    final maxRetries = isLiveTarget ? 1 : _maxVodStallRetries;
    if (_stallRetryCount >= maxRetries) {
      _stopStallWatchdog();
      _cancelLiveRetryWait();
      _player.reconnectingStatus.value = null;
      if (isLiveTarget) {
        final backup = LiveChannelAggregator.instance.nextVerifiedBackupFor(
          currentUrl: _activeUrl,
          channelName: _activeTitle,
        );
        if (backup != null && mounted) {
          setState(() => _liveStallBackup = backup);
          return;
        }
      }
      if (_player.errorMessage.value == null) {
        _player.errorMessage.value = reason;
      }
      return;
    }

    _isAutoRecovering = true;
    _stallRetryCount++;
    _frozenWatchdogTicks = 0;
    final resumePos = isLiveTarget
        ? null
        : (_player.position.value > _lastWatchdogPos
            ? _player.position.value
            : _lastWatchdogPos);

    if (!isLiveTarget) {
      _player.reconnectingStatus.value =
          'Reconnecting stream ($_stallRetryCount/$maxRetries)...';
    } else {
      // Keep live reconnect silent without jarring error/reconnect banners.
      _player.reconnectingStatus.value = null;
    }
    _player.errorMessage.value = null;
    _player.isCompleted.value = false;

    try {
      String targetUrl = _activeUrl;
      final channelId = _channelIdx < widget.channelIds.length
          ? widget.channelIds[_channelIdx]
          : (_activeChannelEntry?.id ?? '');

      if (isLiveTarget) {
        final backoffDelay = _stallRetryCount <= 1
            ? const Duration(milliseconds: 1500)
            : const Duration(seconds: 2);
        await _waitForLiveRetryBackoff(backoffDelay);
        if (!mounted || _exiting || _userPaused) return;
        // Refresh the stream URL from the local catalog if the token changed.
        if (channelId.trim().isNotEmpty) {
          try {
            final refreshed =
                await FloxIptvDatabase.instance.getLiveChannelById(channelId);
            if (refreshed != null && refreshed.streamUrl.trim().isNotEmpty) {
              targetUrl = refreshed.streamUrl.trim();
              _activeUrl = targetUrl;
              _activeChannelEntry = refreshed;
            }
          } catch (e) {
            debugPrint('[PlayerScreen] live URL refresh skipped: $e');
          }
        }
        if (!mounted || _exiting || _userPaused) return;
      }

      if (kIsWeb) {
        await _player.stop(ifOwnerId: _ownerId);
        if (!mounted || _exiting || _userPaused) return;
      }
      await _stopAndOpenStream(
        rawUrl: targetUrl,
        ownerId: _ownerId,
        channelId: channelId,
        isLive: isLiveTarget,
        headers: _mergedHeaders,
        customHeader: _activeCustomHeader,
        startPosition: (!isLiveTarget &&
                resumePos != null &&
                resumePos > Duration.zero)
            ? resumePos
            : null,
        autoPlay: true,
        imdbId: widget.imdbId,
        tmdbId: widget.historyParentId.isNotEmpty
            ? widget.historyParentId
            : widget.mediaId,
        isSeriesContent: _isSeriesContent,
        season: _activeSeason,
        episode: _activeEpisode,
      );
    } finally {
      _isAutoRecovering = false;
      if (mounted && _player.errorMessage.value == null) {
        _player.reconnectingStatus.value = null;
      }
      if (mounted &&
          !_exiting &&
          !_userPaused &&
          !_player.isCompleted.value) {
        _startStallWatchdog(resetPosition: isLiveTarget);
      }
    }
  }

  void _onPlayerCompleted() {
    try {
      if (!mounted || _exiting || !_player.isCompleted.value) return;
      if (!_userPaused &&
          !_isAutoRecovering &&
          _activeUrl.trim().isNotEmpty &&
          _stallRetryCount <
              (_isLiveWatchdogTarget
                  ? _maxLiveStallRetries
                  : _maxVodStallRetries)) {
        if (_isLiveMode) {
          _player.isCompleted.value = false;
          unawaited(_attemptAutoRecovery(reason: 'Live stream interrupted'));
          return;
        }
        final dur = _player.duration.value;
        final pos = _player.position.value > _lastWatchdogPos
            ? _player.position.value
            : _lastWatchdogPos;
        if (dur > const Duration(seconds: 30) &&
            pos < dur - const Duration(seconds: 15)) {
          _player.isCompleted.value = false;
          unawaited(_attemptAutoRecovery(reason: 'Unexpected mid-stream stop'));
          return;
        }
      }

      _stopStallWatchdog();
      if (_isLiveMode || _upNextTriggered) return;
      _upNextTriggered = true;
      unawaited(_persistWatchProgress(forceWatched: true));

      if (_canNextEpisode) {
        setState(() {
          _upNextSecondsLeft = 5;
          _showOsd = true;
        });
        _upNextCountdownTimer?.cancel();
        _upNextCountdownTimer =
            Timer.periodic(const Duration(seconds: 1), (timer) {
          if (!mounted) {
            timer.cancel();
            return;
          }
          if (_upNextSecondsLeft <= 1) {
            timer.cancel();
            _playNextInQueue();
          } else {
            setState(() => _upNextSecondsLeft--);
          }
        });
      }
    } catch (e) {
      debugPrint('[PlayerScreen] _onPlayerCompleted error: $e');
    }
  }

  void _onPlayerError() {
    try {
      if (!mounted || _exiting) return;
      final err = _player.errorMessage.value;
      if (err == null) return;

      // Handle unsupported container errors (e.g. 4K DV/HDR MKV) immediately:
      // try fallback URL or a single secondary compatible mode instead of
      // burning through generic stall retries, then surface External Player.
      if (_isContainerUnsupportedError(err)) {
        _stopStallWatchdog();
        if (!_triedFallbackUrl &&
            widget.fallbackStreamUrl != null &&
            widget.fallbackStreamUrl!.trim().isNotEmpty &&
            widget.fallbackStreamUrl!.trim() != _activeUrl) {
          _triedFallbackUrl = true;
          _triedContainerCompatRetry = false;
          _activeUrl = widget.fallbackStreamUrl!.trim();
          _player.errorMessage.value = null;
          unawaited(
            _stopAndOpenStream(
              rawUrl: _activeUrl,
              ownerId: _ownerId,
              isLive: _isLiveMode,
              headers: widget.fallbackHttpHeaders.isNotEmpty
                  ? widget.fallbackHttpHeaders
                  : _mergedHeaders,
              customHeader: widget.customHeader,
            ),
          );
          return;
        }
        if (!_triedContainerCompatRetry && !kIsWeb) {
          _triedContainerCompatRetry = true;
          _player.errorMessage.value = null;
          _player.toastMessage.value = 'Trying compatible playback mode...';
          final resumePos = _isLiveMode ? null : _player.position.value;
          unawaited(() async {
            try {
              await _player.setAudioCompatibilityMode('pcm');
            } catch (_) {}
            if (!mounted || _exiting) return;
            await _stopAndOpenStream(
              rawUrl: _activeUrl,
              ownerId: _ownerId,
              isLive: _isLiveMode,
              headers: _mergedHeaders,
              customHeader: widget.customHeader,
              startPosition:
                  (resumePos != null && resumePos > Duration.zero)
                      ? resumePos
                      : null,
            );
          }());
          return;
        }
        if (_canAttemptHybridAutoFailover) {
          unawaited(_attemptHybridAutoFailover(err));
          return;
        }
        if (mounted) {
          setState(() => _showOsd = true);
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || _player.errorMessage.value == null) return;
            if (_errorVlcFocusNode.canRequestFocus && _errorVlcFocusNode.context != null) {
              _errorVlcFocusNode.requestFocus();
            }
          });
        }
        return;
      }

      if (!_userPaused &&
          !_isAutoRecovering &&
          _activeUrl.trim().isNotEmpty &&
          _stallRetryCount <
              (_isLiveWatchdogTarget
                  ? _maxLiveStallRetries
                  : _maxVodStallRetries)) {
        _player.errorMessage.value = null;
        unawaited(_attemptAutoRecovery(reason: err));
        return;
      }
      _stopStallWatchdog();
      if (!_triedFallbackUrl &&
          widget.fallbackStreamUrl != null &&
          widget.fallbackStreamUrl!.trim().isNotEmpty &&
          widget.fallbackStreamUrl!.trim() != _activeUrl) {
        _triedFallbackUrl = true;
        _activeUrl = widget.fallbackStreamUrl!.trim();
        unawaited(
          _stopAndOpenStream(
            rawUrl: _activeUrl,
            ownerId: _ownerId,
            isLive: _isLiveMode,
            headers: widget.fallbackHttpHeaders.isNotEmpty
                ? widget.fallbackHttpHeaders
                : _mergedHeaders,
            customHeader: widget.customHeader,
          ),
        );
        return;
      }

      // Web-only RAW / 50FPS fragParsingError recovery -> auto-switch to sibling FHD/HD channel
      if (kIsWeb && _isLiveMode && !_triedHdSiblingFallback) {
        final errLow = err.toLowerCase();
        final titleLow = _activeTitle.toLowerCase();
        final isFragOrCodecErr = errLow.contains('fragparsingerror') ||
            errLow.contains('bufferaddcodecerror') ||
            errLow.contains('media_element_error') ||
            titleLow.contains('raw') ||
            titleLow.contains('50fps');
        if (isFragOrCodecErr) {
          _triedHdSiblingFallback = true;
          final currentChId = _channelIdx < widget.channelIds.length
              ? widget.channelIds[_channelIdx]
              : widget.mediaId;
          unawaited(() async {
            final sibling =
                await FloxIptvDatabase.instance.findSiblingHdFallback(
              channelId: currentChId,
              channelName: _activeTitle,
              groupName: _activeSubtitle,
            );
            if (!mounted || sibling == null) return;
            _player.errorMessage.value = null;
            setState(() {
              _activeTitle = sibling.name;
              _activeSubtitle = sibling.group;
              _activeUrl = sibling.streamUrl;
            });
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (!mounted) return;
              unawaited(
                _stopAndOpenStream(
                  rawUrl: sibling.streamUrl,
                  ownerId: _ownerId,
                  channelId: sibling.id,
                  isLive: true,
                  headers: _mergedHeaders,
                  customHeader: sibling.customHeader,
                ),
              );
            });
          }());
          return;
        }
      }

      if (_canAttemptHybridAutoFailover) {
        unawaited(_attemptHybridAutoFailover(err));
        return;
      }

      if (mounted) {
        _sportsVerifyTimer?.cancel();
        _sportsVerifyTimer = null;
        setState(() => _showOsd = true);
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _player.errorMessage.value == null) return;
          if (_errorVlcFocusNode.canRequestFocus && _errorVlcFocusNode.context != null) {
            _errorVlcFocusNode.requestFocus();
          }
        });
      }
    } catch (e) {
      debugPrint('[PlayerScreen] _onPlayerError error: $e');
    }
  }

  bool get _canAttemptHybridAutoFailover =>
      widget.hybridSourceType.trim().isNotEmpty &&
      !_triedHybridAutoFailover &&
      !_isHybridFailoverInProgress &&
      !_isLiveMode &&
      !FloxHybridSourceEngine.isDirectOnly;

  Future<void> _attemptHybridAutoFailover(String originalError) async {
    if (!_canAttemptHybridAutoFailover || !mounted || _exiting) return;
    _triedHybridAutoFailover = true;
    _isHybridFailoverInProgress = true;
    _stopStallWatchdog();
    _player.errorMessage.value = null;
    if (mounted) {
      setState(() {
        _hybridBannerMessage =
            'Direct source unavailable — checking backup sources…';
      });
    }

    try {
      final backup = await FloxHybridSourceEngine.resolveAutoBackupStream(
        sourceType: widget.hybridSourceType,
        title: widget.hybridCleanTitle.isNotEmpty
            ? widget.hybridCleanTitle
            : _activeTitle,
        mediaType: widget.mediaType == 'series' || _activeSeason > 0
            ? 'series'
            : 'movie',
        failedUrl: _activeUrl,
        providerTmdbId: widget.hybridTmdbId,
        providerImdbId: widget.imdbId,
        releaseYear: widget.hybridReleaseYear,
        season: _activeSeason > 0 ? _activeSeason : null,
        episode: _activeEpisode > 0 ? _activeEpisode : null,
      );

      if (!mounted || _exiting) return;
      if (backup != null && backup.url.trim().isNotEmpty) {
        _activeUrl = backup.url.trim();
        _stallRetryCount = 0;
        setState(() {
          _activeSubtitle = '${backup.providerLabel} • Backup Source';
          _hybridBannerMessage =
              'Switched to backup: ${backup.providerLabel}';
        });
        _hybridBannerTimer?.cancel();
        _hybridBannerTimer = Timer(const Duration(seconds: 4), () {
          if (mounted) setState(() => _hybridBannerMessage = null);
        });
        final resumePos = _player.position.value;
        await _stopAndOpenStream(
          rawUrl: _activeUrl,
          ownerId: _ownerId,
          isLive: false,
          headers: {..._mergedHeaders, ...backup.headers},
          startPosition: resumePos > const Duration(seconds: 3)
              ? resumePos
              : widget.initialPosition,
        );
        return;
      }
    } catch (e) {
      debugPrint('[PlayerScreen] Hybrid failover error: $e');
    } finally {
      _isHybridFailoverInProgress = false;
    }

    if (!mounted || _exiting) return;
    setState(() {
      _hybridBannerMessage = null;
      _showOsd = true;
    });
    _player.errorMessage.value = originalError;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || _player.errorMessage.value == null) return;
      if (_errorVlcFocusNode.canRequestFocus && _errorVlcFocusNode.context != null) {
        _errorVlcFocusNode.requestFocus();
      }
    });
  }

  String get _seriesShowBaseTitle {
    final sep = _activeTitle.indexOf(' • S');
    if (sep > 0) return _activeTitle.substring(0, sep).trim();
    return _activeTitle.trim();
  }

  String _extractNumericTmdbId() {
    for (final raw in [widget.historyParentId, widget.mediaId]) {
      var clean = raw.trim();
      if (clean.startsWith('tmdb:')) {
        clean = clean.substring(5).trim();
      } else if (clean.contains(':')) {
        clean = clean.split(':').first.trim();
      }
      if (RegExp(r'^\d+$').hasMatch(clean)) return clean;
    }
    return '';
  }

  Future<String> _resolveSeriesTmdbId() async {
    final direct = _extractNumericTmdbId();
    if (direct.isNotEmpty) return direct;
    final imdb = widget.imdbId.trim();
    final tmdbKey = FloxSettingsStore.tmdbApiKey.trim();
    if (!RegExp(r'^tt\d+$').hasMatch(imdb) || tmdbKey.isEmpty) return '';
    final isV4 = tmdbKey.startsWith('eyJ');
    final uri = isV4
        ? 'https://api.themoviedb.org/3/find/$imdb?external_source=imdb_id'
        : 'https://api.themoviedb.org/3/find/$imdb?external_source=imdb_id&api_key=$tmdbKey';
    try {
      final res = await FloxIptvIngestionService.resilientGet(
        uri,
        extraHeaders: isV4 ? {'Authorization': 'Bearer $tmdbKey'} : null,
        retryOnAuthFailure: false,
        timeout: const Duration(seconds: 6),
      );
      if (res.statusCode == 200) {
        final dec = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        if (dec is Map && dec['tv_results'] is List) {
          final list = dec['tv_results'] as List;
          if (list.isNotEmpty && list.first is Map) {
            return (list.first['id'] ?? '').toString();
          }
        }
      }
    } catch (_) {}
    return '';
  }

  Future<List<FloxPlayerEpisodeItem>> _fetchSeasonEpisodesFromTmdb(
    String tmdbId,
    int seasonNum,
  ) async {
    final tmdbKey = FloxSettingsStore.tmdbApiKey.trim();
    if (tmdbId.isEmpty || tmdbKey.isEmpty || seasonNum <= 0) return const [];
    final isV4 = tmdbKey.startsWith('eyJ');
    final uri = isV4
        ? 'https://api.themoviedb.org/3/tv/$tmdbId/season/$seasonNum'
        : 'https://api.themoviedb.org/3/tv/$tmdbId/season/$seasonNum?api_key=$tmdbKey';
    try {
      final res = await FloxIptvIngestionService.resilientGet(
        uri,
        extraHeaders: isV4 ? {'Authorization': 'Bearer $tmdbKey'} : null,
        retryOnAuthFailure: false,
        timeout: const Duration(seconds: 7),
      );
      if (res.statusCode != 200) return const [];
      final dec = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
      if (dec is! Map || dec['episodes'] is! List) return const [];
      final showTitle = _seriesShowBaseTitle;
      final out = <FloxPlayerEpisodeItem>[];
      for (final raw in dec['episodes'] as List) {
        if (raw is! Map) continue;
        final epNum = (raw['episode_number'] as num?)?.toInt() ?? 0;
        if (epNum <= 0) continue;
        final epName = sanitizeFloxDisplayText(
          (raw['name'] ?? 'Episode $epNum').toString().trim(),
        );
        out.add(
          FloxPlayerEpisodeItem(
            historyId: 'tmdb:$tmdbId:$seasonNum:$epNum',
            title: '$showTitle • S${seasonNum}E$epNum: $epName',
            streamUrl: '',
            seasonNum: seasonNum,
            episodeNum: epNum,
          ),
        );
      }
      out.sort((a, b) => a.episodeNum.compareTo(b.episodeNum));
      return out;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _hydrateSeriesEpisodesIfNeeded() async {
    if (!_isSeriesContent) return;
    final season = _activeSeason > 0 ? _activeSeason : 1;
    final ep = _activeEpisode > 0 ? _activeEpisode : 1;

    if (_episodeQueue.isNotEmpty) {
      final idx = _episodeQueue.indexWhere(
        (e) => e.seasonNum == season && e.episodeNum == ep,
      );
      if (idx >= 0 && mounted) {
        setState(() {
          _episodeQueueIdx = idx;
          _totalEpisodesInSeason = _episodeQueue
              .where((e) => e.seasonNum == season)
              .length;
          _hasNextSeason = _episodeQueue.any((e) => e.seasonNum > season);
        });
      }
      return;
    }

    final tmdbId = await _resolveSeriesTmdbId();
    if (!mounted) return;
    if (tmdbId.isNotEmpty) {
      final eps = await _fetchSeasonEpisodesFromTmdb(tmdbId, season);
      if (!mounted) return;
      bool nextSeasonExists = false;
      final tmdbKey = FloxSettingsStore.tmdbApiKey.trim();
      if (tmdbKey.isNotEmpty) {
        try {
          final isV4 = tmdbKey.startsWith('eyJ');
          final showUri = isV4
              ? 'https://api.themoviedb.org/3/tv/$tmdbId'
              : 'https://api.themoviedb.org/3/tv/$tmdbId?api_key=$tmdbKey';
          final res = await FloxIptvIngestionService.resilientGet(
            showUri,
            extraHeaders: isV4 ? {'Authorization': 'Bearer $tmdbKey'} : null,
            retryOnAuthFailure: false,
            timeout: const Duration(seconds: 6),
          );
          if (res.statusCode == 200) {
            final dec =
                jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
            if (dec is Map) {
              final numSeasons =
                  (dec['number_of_seasons'] as num?)?.toInt() ?? 0;
              nextSeasonExists = numSeasons > season;
            }
          }
        } catch (_) {}
      }
      if (!mounted) return;
      if (eps.isNotEmpty) {
        final idx = eps.indexWhere((e) => e.episodeNum == ep);
        setState(() {
          _episodeQueue = eps;
          _episodeQueueIdx = idx >= 0 ? idx : 0;
          _totalEpisodesInSeason = eps.length;
          _hasNextSeason = nextSeasonExists;
        });
        return;
      }
    }

    // Cinemeta fallback when TMDB key is unavailable
    final imdb = widget.imdbId.trim();
    if (RegExp(r'^tt\d+$').hasMatch(imdb)) {
      try {
        final res = await FloxIptvIngestionService.resilientGet(
          'https://v3-cinemeta.strem.io/meta/series/$imdb.json',
          retryOnAuthFailure: false,
          timeout: const Duration(seconds: 7),
        );
        if (!mounted || res.statusCode != 200) return;
        final dec = jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
        final meta = dec is Map ? dec['meta'] : null;
        final videos = meta is Map ? meta['videos'] : null;
        if (videos is List) {
          final showTitle = _seriesShowBaseTitle;
          final parsed = <FloxPlayerEpisodeItem>[];
          for (final v in videos) {
            if (v is! Map) continue;
            final sNum = (v['season'] as num?)?.toInt() ?? 0;
            final eNum = (v['episode'] as num?)?.toInt() ?? 0;
            if (sNum <= 0 || eNum <= 0) continue;
            final epTitle = sanitizeFloxDisplayText(
              (v['title'] ?? v['name'] ?? 'Episode $eNum').toString().trim(),
            );
            parsed.add(
              FloxPlayerEpisodeItem(
                historyId: (v['id'] ?? '$imdb:$sNum:$eNum').toString(),
                title: '$showTitle • S${sNum}E$eNum: $epTitle',
                streamUrl: '',
                seasonNum: sNum,
                episodeNum: eNum,
              ),
            );
          }
          parsed.sort((a, b) {
            final c = a.seasonNum.compareTo(b.seasonNum);
            return c != 0 ? c : a.episodeNum.compareTo(b.episodeNum);
          });
          if (parsed.isNotEmpty && mounted) {
            final idx = parsed.indexWhere(
              (e) => e.seasonNum == season && e.episodeNum == ep,
            );
            setState(() {
              _episodeQueue = parsed;
              _episodeQueueIdx = idx >= 0 ? idx : 0;
              _totalEpisodesInSeason =
                  parsed.where((e) => e.seasonNum == season).length;
              _hasNextSeason = parsed.any((e) => e.seasonNum > season);
            });
          }
        }
      } catch (_) {}
    }
  }

  Future<void> _playEpisodeItem(FloxPlayerEpisodeItem ep, int queueIdx) async {
    _upNextCountdownTimer?.cancel();
    if (_resolvingEpisode) return;
    final prevSubtitleHint = _activeSubtitle.toLowerCase();

    setState(() {
      _upNextTriggered = false;
      _upNextSecondsLeft = 0;
      _episodeQueueIdx = queueIdx;
      _activeTitle = sanitizeFloxDisplayText(ep.title);
      _activeHistoryId = ep.historyId;
      _activeSeason = ep.seasonNum;
      _activeEpisode = ep.episodeNum;
      _selectedExternalSubUrl = null;
      _triedFallbackUrl = false;
      _triedContainerCompatRetry = false;
      _resumePromptMs = null;
      _resumePromptResolved = false;
      _activeSkipSegment = null;
      _activeSkipTargetMs = 0;
      _dismissedSkipSegments.clear();
      _autoSkippedSegments.clear();
      _lastSkipCheckSec = -1;
      _restoredTracksForStream = false;
    });
    _applySavedSubtitleOffsetForActiveMedia();
    _scheduleOsdHide();
    _resetWatchdogForNewStream();

    // Carry over series-level provider/quality/audio/subtitle/filter preferences.
    final seriesPref = widget.historyParentId.isNotEmpty
        ? await FloxPlaybackContextStore.instance
            .getSeriesPref(widget.historyParentId)
        : null;
    if (seriesPref != null) {
      if (seriesPref.providerId.isNotEmpty) {
        _activeProviderId = seriesPref.providerId;
      }
      if (seriesPref.quality.isNotEmpty) {
        _activeQuality = seriesPref.quality;
      }
      if (seriesPref.audioLang.isNotEmpty) {
        _pendingAudioLang = seriesPref.audioLang;
      }
      if (seriesPref.subtitleLang.isNotEmpty) {
        _pendingSubtitleLang = seriesPref.subtitleLang;
      }
      _pendingSubtitleEnabled = seriesPref.subtitleEnabled;
      if (seriesPref.filterSnapshot.isNotEmpty) {
        _activeFilterSnapshot = seriesPref.filterSnapshot;
      }
    }

    if (ep.streamUrl.trim().isNotEmpty) {
      setState(() => _activeUrl = ep.streamUrl.trim());
      await _stopAndOpenStream(
        rawUrl: ep.streamUrl.trim(),
        ownerId: _ownerId,
        isLive: false,
        headers: _mergedHeaders,
        customHeader: widget.customHeader,
        imdbId: widget.imdbId,
        tmdbId: widget.historyParentId.isNotEmpty
            ? widget.historyParentId
            : widget.mediaId,
        isSeriesContent: true,
        season: ep.seasonNum,
        episode: ep.episodeNum,
      );
      return;
    }

    setState(() => _resolvingEpisode = true);
    _player.toastMessage.value =
        'Resolving S${ep.seasonNum}E${ep.episodeNum}...';
    try {
      final candidates =
          await FloxPlaybackProviderService.discoverUnifiedMultiSourceStreams(
        title: _seriesShowBaseTitle,
        mediaType: 'series',
        mediaId: widget.historyParentId.isNotEmpty
            ? widget.historyParentId
            : widget.mediaId,
        imdbId: widget.imdbId,
        season: ep.seasonNum,
        episode: ep.episodeNum,
      );
      if (!mounted) return;

      final httpUrls = candidates
          .map((c) => c.url.trim())
          .where((u) => u.startsWith('http'))
          .toList(growable: false);
      setState(() {
        _episodeSources = httpUrls;
      });

      FloxUnifiedStreamCandidate? chosen;
      if (candidates.isNotEmpty) {
        // Prefer closest matching provider / quality from previous episode
        final wantProv = (_activeProviderId.isNotEmpty
                ? _activeProviderId
                : prevSubtitleHint)
            .toLowerCase();
        final wantQual = _activeQuality.toLowerCase();
        for (final c in candidates) {
          final prov = c.providerName.toLowerCase();
          final badgeStr = c.qualityBadges.join(' ').toLowerCase();
          final matchesProv = prov.isNotEmpty && wantProv.contains(prov);
          final matchesQual = (wantQual.contains('4k') ||
                  wantQual.contains('2160') ||
                  prevSubtitleHint.contains('4k'))
              ? (badgeStr.contains('4k') || badgeStr.contains('2160'))
              : ((wantQual.contains('1080') ||
                      prevSubtitleHint.contains('1080')) &&
                  badgeStr.contains('1080'));
          if (c.url.startsWith('http') && (matchesProv || matchesQual)) {
            chosen = c;
            break;
          }
        }
        chosen ??= candidates.where((c) => c.url.startsWith('http')).firstOrNull ??
            candidates.first;
      }

      String? playUrl = chosen?.url.trim();
      Map<String, String> playHeaders = {
        ..._mergedHeaders,
        ...?chosen?.httpHeaders,
      };
      if (chosen != null &&
          (playUrl == null || !playUrl.startsWith('http')) &&
          (chosen.infoHash.isNotEmpty || playUrl?.startsWith('magnet:') == true)) {
        final resolvedDebrid =
            await FloxPlaybackProviderService.discoverAndResolveDebridStream(
          context,
          title: _seriesShowBaseTitle,
          mediaType: 'series',
          mediaId: widget.historyParentId.isNotEmpty
              ? widget.historyParentId
              : widget.mediaId,
          imdbId: widget.imdbId,
          season: ep.seasonNum,
          episode: ep.episodeNum,
          initialMagnetOrHash: playUrl?.startsWith('magnet:') == true
              ? playUrl!
              : chosen.infoHash,
          initialFileIdx: chosen.fileIdx,
        );
        if (resolvedDebrid != null && resolvedDebrid.url.startsWith('http')) {
          playUrl = resolvedDebrid.url;
          playHeaders = {...playHeaders, ...resolvedDebrid.headers};
        }
      }

      if (!mounted) return;
      if (playUrl != null && playUrl.startsWith('http')) {
        final resolvedPlayUrl = playUrl;
        setState(() {
          _activeUrl = resolvedPlayUrl;
          if (chosen != null) {
            _activeSubtitle = sanitizeFloxDisplayText(
              '${chosen.providerName} • ${chosen.qualityBadges.join(' • ')}',
            );
          }
        });
        await _stopAndOpenStream(
          rawUrl: playUrl,
          ownerId: _ownerId,
          isLive: false,
          headers: playHeaders,
          customHeader: widget.customHeader,
          imdbId: widget.imdbId,
          tmdbId: widget.historyParentId.isNotEmpty
              ? widget.historyParentId
              : widget.mediaId,
          isSeriesContent: true,
          season: ep.seasonNum,
          episode: ep.episodeNum,
        );
      } else {
        await _openSourcesPicker();
      }
    } finally {
      if (mounted) {
        setState(() => _resolvingEpisode = false);
      }
    }
  }

  Future<void> _playPrevInQueue() async {
    _upNextCountdownTimer?.cancel();
    if (!_canPrevEpisode) return;
    if (_episodeQueueIdx > 0 && _episodeQueueIdx - 1 < _episodeQueue.length) {
      final prevIdx = _episodeQueueIdx - 1;
      await _playEpisodeItem(_episodeQueue[prevIdx], prevIdx);
      return;
    }
    final targetSeason = _activeEpisode > 1 ? _activeSeason : (_activeSeason - 1).clamp(1, 999);
    final targetEp = _activeEpisode > 1 ? _activeEpisode - 1 : 1;
    await _playEpisodeItem(
      FloxPlayerEpisodeItem(
        historyId: '$_watchlistId:$targetSeason:$targetEp',
        title: '$_seriesShowBaseTitle • S${targetSeason}E$targetEp: Episode $targetEp',
        streamUrl: '',
        seasonNum: targetSeason,
        episodeNum: targetEp,
      ),
      0,
    );
  }

  Future<void> _playNextInQueue() async {
    _upNextCountdownTimer?.cancel();
    if (!_canNextEpisode) return;
    if (_episodeQueueIdx + 1 < _episodeQueue.length) {
      final nextIdx = _episodeQueueIdx + 1;
      await _playEpisodeItem(_episodeQueue[nextIdx], nextIdx);
      return;
    }
    final nextEpInSeason =
        _totalEpisodesInSeason > 0 && _activeEpisode < _totalEpisodesInSeason;
    final targetSeason = nextEpInSeason ? _activeSeason : _activeSeason + 1;
    final targetEp = nextEpInSeason ? _activeEpisode + 1 : 1;
    if (!nextEpInSeason && _hasNextSeason) {
      final tmdbId = await _resolveSeriesTmdbId();
      if (tmdbId.isNotEmpty) {
        final nextSeasonEps =
            await _fetchSeasonEpisodesFromTmdb(tmdbId, targetSeason);
        if (nextSeasonEps.isNotEmpty && mounted) {
          setState(() {
            _episodeQueue = nextSeasonEps;
            _totalEpisodesInSeason = nextSeasonEps.length;
          });
          await _playEpisodeItem(nextSeasonEps.first, 0);
          return;
        }
      }
    }
    await _playEpisodeItem(
      FloxPlayerEpisodeItem(
        historyId: '$_watchlistId:$targetSeason:$targetEp',
        title: '$_seriesShowBaseTitle • S${targetSeason}E$targetEp: Episode $targetEp',
        streamUrl: '',
        seasonNum: targetSeason,
        episodeNum: targetEp,
      ),
      0,
    );
  }

  Future<void> _zapChannel(int delta) async {
    _resetWatchdogForNewStream();
    _player.errorMessage.value = null;
    _player.isBuffering.value = true;
    if (widget.onChannelZap != null) {
      _revealOsd(requestControlsFocus: true);
      await widget.onChannelZap!(delta);
      return;
    }
    if (widget.channelQueue.isEmpty) return;
    final nextIdx =
        (_channelIdx + delta + widget.channelQueue.length) %
            widget.channelQueue.length;
    setState(() {
      _channelIdx = nextIdx;
      _activeChannelEntry = nextIdx < widget.channelEntries.length
          ? widget.channelEntries[nextIdx]
          : null;
      _activeUrl = widget.channelQueue[nextIdx];
      _activeTitle = nextIdx < widget.channelTitles.length
          ? widget.channelTitles[nextIdx]
          : _activeTitle;
      _activeSubtitle = nextIdx < widget.channelSubtitles.length
          ? widget.channelSubtitles[nextIdx]
          : _activeSubtitle;
      _triedFallbackUrl = false;
      _triedHdSiblingFallback = false;
      _sportsAutoLearnedCurrent = false;
    });
    _applySavedSubtitleOffsetForActiveMedia();
    _scheduleSportsAutoLearn();
    widget.onChannelIndexChanged?.call(nextIdx);
    _revealOsd(requestControlsFocus: true);
    if (kIsWeb) {
      await _player.stop(ifOwnerId: _ownerId);
      if (!mounted) return;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (!mounted) return;
        unawaited(
          _stopAndOpenStream(
            rawUrl: _activeUrl,
            ownerId: _ownerId,
            channelId: nextIdx < widget.channelIds.length
                ? widget.channelIds[nextIdx]
                : '',
            isLive: true,
            headers: _mergedHeaders,
            customHeader: _activeCustomHeader,
          ),
        );
      });
      return;
    }
    await _stopAndOpenStream(
      rawUrl: _activeUrl,
      ownerId: _ownerId,
      channelId:
          nextIdx < widget.channelIds.length ? widget.channelIds[nextIdx] : '',
      isLive: true,
      headers: _mergedHeaders,
      customHeader: _activeCustomHeader,
    );
  }

  Future<void> _exitPlayer() async {
    if (_exiting) return;
    _exiting = true;
    unawaited(FloxPlayerService.recordExitBreadcrumb(
      _isLiveMode ? 'player_live_back' : 'player_movie_back',
    ));
    _osdTimer?.cancel();
    _clockTimer?.cancel();
    _historyTimer?.cancel();
    _actionBadgeTimer?.cancel();
    _stopStallWatchdog();
    _upNextCountdownTimer?.cancel();
    _player.cancelPendingOpens();
    _closeSplitView(notify: false);

    if (mounted) {
      setState(() {
        _activeUrl = '';
        _activeChannelEntry = null;
      });
    } else {
      _activeUrl = '';
      _activeChannelEntry = null;
    }

    try {
      await _persistWatchProgress().timeout(const Duration(milliseconds: 450));
    } catch (_) {}

    await _player.safeStopAndRelease();
    unawaited(FloxPlayerService.recordExitBreadcrumb('player_back_done'));

    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Future<void> _showStickyOptionDialog({
    required Widget Function(BuildContext dialogCtx) builder,
    FocusNode? returnFocusNode,
  }) async {
    _osdTimer?.cancel();
    _showingModalSheet = true;
    try {
      await showDialog<void>(
        context: context,
        barrierDismissible: true,
        builder: (ctx) => _StickyPlayerOptionDialogShell(
          child: builder(ctx),
        ),
      );
    } finally {
      _showingModalSheet = false;
      if (mounted) {
        if (_showOsd) {
          _scheduleOsdHide();
        }
        WidgetsBinding.instance.addPostFrameCallback((_) {
          if (!mounted || _showingModalSheet || _showQuickSyncHud) return;
          final target = returnFocusNode != null &&
                  returnFocusNode.canRequestFocus
              ? returnFocusNode
              : (_showOsd ? _firstUtilityFocusNode : _rootFocus);
          if (target.canRequestFocus && target.context != null) {
            target.requestFocus();
          }
        });
      }
    }
  }

  Future<void> _openAudioTrackPicker() async {
    _osdTimer?.cancel();
    _showingModalSheet = true;
    // Open instantly from cached track lists; refresh in the background only if
    // tracks have not been cached for this stream yet.
    if (!_player.hasCachedTracksForStream && _player.audioTracks.value.isEmpty) {
      unawaited(
        _player.refreshTracks().catchError((Object e) {
          debugPrint('[PlayerScreen] refreshTracks (audio) error: $e');
        }),
      );
    }
    if (!mounted) {
      _showingModalSheet = false;
      return;
    }
    await _showStickyOptionDialog(
      returnFocusNode: _osdAudioFocusNode,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0E1A26),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: _accentCyan.withValues(alpha: 0.45)),
        ),
        title: Row(
          children: [
            const Expanded(
              child: Text(
                'Audio Track',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
              tooltip: 'Close',
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
        content: SizedBox(
          width: 380,
          child: ValueListenableBuilder<List<FloxAudioTrack>>(
            valueListenable: _player.audioTracks,
            builder: (_, tracks, _) => ListView(
              shrinkWrap: true,
              children: [
                _StickyOptionTile(
                  autofocus: tracks.every((t) => !t.selected),
                  title: 'Auto (HDMI Passthrough / PCM)',
                  selected: tracks.every((t) => !t.selected),
                  onActivate: () async {
                    Navigator.pop(ctx);
                    try {
                      await _player.selectAudioTrack(-1, 0);
                    } catch (e) {
                      debugPrint('[PlayerScreen] selectAudioTrack error: $e');
                    }
                  },
                ),
                for (final t in tracks)
                  _StickyOptionTile(
                    autofocus: t.selected,
                    title: sanitizeFloxDisplayText(t.displayLabel),
                    selected: t.selected,
                    onActivate: () async {
                      Navigator.pop(ctx);
                      try {
                        await _player.selectAudioTrackByUser(
                          t.groupIndex,
                          t.trackIndex,
                        );
                      } catch (e) {
                        debugPrint('[PlayerScreen] selectAudioTrackByUser error: $e');
                      }
                    },
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Future<void> _openSubtitlePicker() async {
    _osdTimer?.cancel();
    _showingModalSheet = true;
    // Open instantly from cached track lists; refresh in the background only if
    // tracks have not been cached for this stream yet.
    if (!_player.hasCachedTracksForStream &&
        _player.subtitleTracks.value.isEmpty) {
      unawaited(
        _player.refreshTracks().catchError((Object e) {
          debugPrint('[PlayerScreen] refreshTracks (subs) error: $e');
        }),
      );
    }
    if (_player.externalSubtitles.value.isEmpty &&
        !_isLiveMode &&
        (widget.imdbId.isNotEmpty || widget.mediaId.isNotEmpty)) {
      unawaited(_player.discoverExternalSubtitles(forceRefresh: true));
    }
    if (!mounted) {
      _showingModalSheet = false;
      return;
    }
    bool openQuickSyncAfter = false;
    await _showStickyOptionDialog(
      returnFocusNode: _osdSubFocusNode,
      builder: (ctx) => _SubtitlesPickerDialog(
        player: _player,
        activeUrl: _activeUrl,
        mergedHeaders: _mergedHeaders,
        selectedExternalSubUrl: _selectedExternalSubUrl,
        onSelectedExternalSubUrlChanged: (url) =>
            _selectedExternalSubUrl = url,
        onSetSubtitleSyncOffset: (offset) =>
            _setSubtitleSyncOffset(offset, showBadge: true),
        onOpenQuickSyncHud: () {
          openQuickSyncAfter = true;
          Navigator.pop(ctx);
        },
        formatSyncOffset: _formatSubtitleSyncOffset,
        accentCyan: _accentCyan,
      ),
    );
    if (openQuickSyncAfter && mounted) {
      _openQuickSyncHud();
    }
  }

  void _cycleAspectMode() {
    setState(() {
      _aspectMode = switch (_aspectMode) {
        FloxVideoAspectMode.fit => FloxVideoAspectMode.fill,
        FloxVideoAspectMode.fill => FloxVideoAspectMode.zoom,
        FloxVideoAspectMode.zoom => FloxVideoAspectMode.fit,
      };
    });
    _scheduleOsdHide();
  }

  Future<void> _toggleMute() async {
    if (_isMuted || _volume <= 0.0) {
      final restored = _preMuteVolume > 0.05 ? _preMuteVolume : 1.0;
      setState(() {
        _isMuted = false;
        _volume = restored;
      });
      await _player.setVolume(restored);
      _showActionBadge('Unmuted', Icons.volume_up_rounded);
    } else {
      setState(() {
        _preMuteVolume = _volume > 0.05 ? _volume : 1.0;
        _isMuted = true;
        _volume = 0.0;
      });
      await _player.setVolume(0.0);
      _showActionBadge('Muted', Icons.volume_off_rounded);
    }
  }

  List<String> _collectResolvedSources() {
    final seen = <String>{};
    final out = <String>[];
    void addCandidate(String? raw) {
      final u = (raw ?? '').trim();
      if (u.isEmpty || seen.contains(u)) return;
      seen.add(u);
      out.add(u);
    }

    addCandidate(_activeUrl);
    addCandidate(widget.streamUrl);
    addCandidate(widget.fallbackStreamUrl);
    for (final s in _episodeSources) {
      addCandidate(s);
    }
    for (final s in widget.sources) {
      addCandidate(s);
    }
    return out;
  }

  String _classifySourceLabel(String url, int index) {
    final lower = url.toLowerCase();
    final provider = lower.contains('real-debrid') || lower.contains('rd.')
        ? 'RD+'
        : lower.contains('torbox') || lower.contains('tb.')
            ? 'TB+'
            : _isLiveMode
                ? 'IPTV'
                : 'Addon';
    final quality = lower.contains('2160') || lower.contains('4k')
        ? ' • 4K'
        : lower.contains('1080')
            ? ' • 1080p'
            : lower.contains('720')
                ? ' • 720p'
                : '';
    final host = Uri.tryParse(url)?.host ?? '';
    final hostSuffix = host.isNotEmpty ? ' ($host)' : '';
    return 'Source ${index + 1} • $provider$quality$hostSuffix';
  }

  Future<void> _openSourcesPicker() async {
    final candidates = _collectResolvedSources();
    if (!mounted) return;
    await _showStickyOptionDialog(
      returnFocusNode: _osdSourcesFocusNode,
      builder: (ctx) => AlertDialog(
        backgroundColor: const Color(0xFF0E1A26),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: BorderSide(color: _accentCyan.withValues(alpha: 0.45)),
        ),
        title: Row(
          children: [
            const Expanded(
              child: Text(
                'Select Stream Source',
                style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
              ),
            ),
            IconButton(
              icon: const Icon(Icons.close_rounded, color: Colors.white70, size: 20),
              tooltip: 'Close',
              onPressed: () => Navigator.of(ctx).pop(),
            ),
          ],
        ),
        content: SizedBox(
          width: 440,
          child: candidates.isEmpty
              ? const Text(
                  'No alternate streams available for this title.',
                  style: TextStyle(color: Colors.white70),
                )
              : ListView.builder(
                  shrinkWrap: true,
                  itemCount: candidates.length,
                  itemBuilder: (_, idx) {
                    final url = candidates[idx];
                    final isCurrent = url == _activeUrl;
                    return _StickyOptionTile(
                      autofocus: isCurrent || (idx == 0 && !candidates.contains(_activeUrl)),
                      title: _classifySourceLabel(url, idx),
                      subtitle: url,
                      selected: isCurrent,
                      onActivate: () async {
                        Navigator.pop(ctx);
                        if (isCurrent) return;
                        final resumePos =
                            _isLiveMode ? null : _player.position.value;
                        setState(() {
                          _activeUrl = url;
                          _triedFallbackUrl = false;
                          _triedContainerCompatRetry = false;
                        });
                        _resetWatchdogForNewStream();
                        await _stopAndOpenStream(
                          rawUrl: url,
                          ownerId: _ownerId,
                          isLive: _isLiveMode,
                          headers: _mergedHeaders,
                          customHeader: widget.customHeader,
                          imdbId: widget.imdbId,
                          isSeriesContent: _isSeriesContent,
                          season: _activeSeason,
                          episode: _activeEpisode,
                          startPosition: resumePos,
                        );
                      },
                    );
                  },
                ),
        ),
      ),
    );
  }

  Future<void> _toggleWatchlist() async {
    final id = _watchlistId;
    if (id.isEmpty) return;
    final repo = FloxWatchlistRepository.instance;
    final type = _watchlistMediaType;
    if (repo.contains(id, type)) {
      await repo.removeItem(id, type);
    } else {
      await repo.addItem(
        FloxWatchlistItem(
          tmdbId: id,
          mediaType: type,
          title: _activeTitle,
          posterPath: widget.posterUrl,
          releaseYear: '',
          addedAt: DateTime.now().toUtc(),
        ),
      );
    }
    _scheduleOsdHide();
  }

  Future<dynamic> _handleSystemMethodCall(MethodCall call) async {
    if (call.method == 'onPipModeChanged') {
      final args = call.arguments;
      final inPip = (args is Map && args['inPip'] == true);
      if (!mounted) return;
      setState(() {
        _inPipMode = inPip;
        if (inPip) {
          _showOsd = false;
        }
      });
    }
    return null;
  }

  Future<void> _detectPipCapability() async {
    try {
      final isTv = await _systemChannel.invokeMethod<bool>('isTvDevice') ?? true;
      final pipOk = isTv
          ? false
          : (await _systemChannel.invokeMethod<bool>('isPipSupported') ?? false);
      if (!mounted) return;
      setState(() {
        _isTvDevice = isTv;
        _isPipSupported = pipOk;
      });
    } catch (_) {
      if (!mounted) return;
      setState(() {
        _isTvDevice = true;
        _isPipSupported = false;
      });
    }
  }

  Future<void> _enterPipMode() async {
    if (kIsWeb || defaultTargetPlatform != TargetPlatform.android) return;
    if (_isTvDevice || !_isPipSupported) {
      _showActionBadge('PiP not supported on this device', Icons.picture_in_picture_alt_rounded);
      return;
    }
    if (_splitViewActive) {
      _closeSplitView(notify: true);
    }
    try {
      final sz = _player.videoSize.value;
      final w = sz.width > 0 ? sz.width.round() : 16;
      final h = sz.height > 0 ? sz.height.round() : 9;
      final entered = await _systemChannel.invokeMethod<bool>(
            'enterPipMode',
            {'width': w, 'height': h},
          ) ??
          false;
      if (!entered && mounted) {
        _showActionBadge('Unable to enter PiP mode', Icons.picture_in_picture_alt_rounded);
      }
    } catch (_) {
      if (mounted) {
        _showActionBadge('PiP unavailable on this device', Icons.picture_in_picture_alt_rounded);
      }
    }
  }

  void _disposeSplitControllerAsync(VideoPlayerController? ctrl) {
    if (ctrl == null) return;
    unawaited(() async {
      try {
        await ctrl.pause();
      } catch (_) {}
      try {
        await ctrl.dispose();
      } catch (_) {}
    }());
  }

  void _applySplitAudio() {
    if (!_splitViewActive) {
      final targetPrimary = _isMuted ? 0.0 : (_preMuteVolume > 0.05 ? _preMuteVolume : 1.0);
      unawaited(_player.setVolume(targetPrimary));
      return;
    }
    final liveCtrl = _splitLiveController;
    if (_splitAudioPane == 0) {
      unawaited(_player.setVolume(1.0));
      if (liveCtrl != null && liveCtrl.value.isInitialized) {
        unawaited(liveCtrl.setVolume(0.0));
      }
    } else {
      unawaited(_player.setVolume(0.0));
      if (liveCtrl != null && liveCtrl.value.isInitialized) {
        unawaited(liveCtrl.setVolume(1.0));
      }
    }
  }

  void _closeSplitView({bool notify = true}) {
    _splitLiveRequestToken++;
    final oldCtrl = _splitLiveController;
    _splitLiveController = null;
    _splitViewActive = false;
    _splitLiveChannel = null;
    _splitLiveReady = false;
    _splitLiveLoading = false;
    _splitLiveError = null;
    _splitAudioPane = 0;
    _splitFocusPane = 0;
    _splitSwapped = false;
    _splitLayoutMode = 0;
    _disposeSplitControllerAsync(oldCtrl);
    if (!_exiting) {
      _applySplitAudio();
    }
    if (notify && mounted) {
      setState(() {});
      _showActionBadge('Split View closed', Icons.fullscreen_rounded);
    }
  }

  Future<void> _openSplitViewWithChannel(IptvChannelEntry channel) async {
    final streamUrl = channel.streamUrl.trim();
    final uri = Uri.tryParse(streamUrl);
    if (uri == null ||
        (uri.scheme != 'http' && uri.scheme != 'https') ||
        uri.host.isEmpty) {
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF7F1D1D),
            content: Text('Split View: "${channel.name}" has an invalid stream URL.'),
          ),
        );
      }
      return;
    }

    // Cap strictly at 2 simultaneous decoders: asynchronously dispose any previous live controller.
    final prevCtrl = _splitLiveController;
    _splitLiveController = null;
    _disposeSplitControllerAsync(prevCtrl);

    final token = ++_splitLiveRequestToken;
    setState(() {
      _splitViewActive = true;
      _splitLiveChannel = channel;
      _splitLiveReady = false;
      _splitLiveLoading = true;
      _splitLiveError = null;
      _splitAudioPane = 0; // Keep movie audio active until user switches
      _splitFocusPane = _splitSwapped ? 0 : 1;
    });

    VideoPlayerController? ctrl;
    try {
      ctrl = VideoPlayerController.networkUrl(
        uri,
        httpHeaders: FloxPlayerService.buildPlaybackHeaders(
          customHeader: channel.customHeader,
        ),
      );
      await ctrl.initialize().timeout(const Duration(seconds: 12));
      if (!mounted || token != _splitLiveRequestToken || _exiting) {
        _disposeSplitControllerAsync(ctrl);
        return;
      }
      await ctrl.setVolume(_splitAudioPane == 1 ? 1.0 : 0.0);
      await ctrl.play();
      if (!mounted || token != _splitLiveRequestToken || _exiting) {
        _disposeSplitControllerAsync(ctrl);
        return;
      }
      setState(() {
        _splitLiveController = ctrl;
        _splitLiveReady = true;
        _splitLiveLoading = false;
        _splitLiveError = null;
      });
      _applySplitAudio();
      _showActionBadge('Split View: ${channel.name}', Icons.view_column_rounded);
    } catch (e) {
      _disposeSplitControllerAsync(ctrl);
      if (!mounted || token != _splitLiveRequestToken || _exiting) return;
      _closeSplitView(notify: false);
      if (mounted) {
        setState(() {});
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF7F1D1D),
            content: Text(
              'Split View could not start "${channel.name}" (decoder unavailable).',
            ),
          ),
        );
      }
    }
  }

  Future<void> _openSplitViewChannelPicker() async {
    List<IptvChannelEntry> channels = const [];
    try {
      final res = await FloxIptvDatabase.instance.queryLiveChannels(
        group: 'All',
        limit: 120,
        offset: 0,
      );
      final allowAdult = ParentalControlService.instance.isAdultUnlocked;
      channels = res.channels.where((ch) {
        if (ch.streamUrl.trim().isEmpty) return false;
        if (!allowAdult &&
            (ch.isRestricted ||
                ParentalControlService.instance
                    .isAdultIptvText('${ch.name} ${ch.group}'))) {
          return false;
        }
        return true;
      }).toList(growable: false);
    } catch (_) {}

    if (!mounted) return;
    if (channels.isEmpty) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          backgroundColor: Color(0xFF1E293B),
          content: Text(
            'No cached Live TV channels found. Open Live TV first to load channels.',
          ),
        ),
      );
      return;
    }

    String query = '';
    IptvChannelEntry? picked;
    await _showStickyOptionDialog(
      returnFocusNode: _osdSplitViewFocusNode,
      builder: (dialogCtx) => StatefulBuilder(
        builder: (ctx, setModalState) {
          final filtered = query.trim().isEmpty
              ? channels
              : channels
                  .where((c) =>
                      c.name.toLowerCase().contains(query.toLowerCase()) ||
                      c.group.toLowerCase().contains(query.toLowerCase()))
                  .toList(growable: false);
          return AlertDialog(
            backgroundColor: const Color(0xFF0E131F),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: BorderSide(color: _accentCyan.withValues(alpha: 0.5)),
            ),
            title: const Row(
              children: [
                Icon(Icons.view_column_rounded, color: kFloxTvAccent, size: 20),
                SizedBox(width: 8),
                Expanded(
                  child: Text(
                    'Split View — Add a Live Channel',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: 16,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ],
            ),
            content: SizedBox(
              width: 460,
              height: 360,
              child: Column(
                children: [
                  TvClickToEditField(
                    hint: 'Filter live channels...',
                    icon: Icons.search_rounded,
                    isDense: true,
                    fillColor: const Color(0xFF151E30),
                    style: const TextStyle(color: Colors.white, fontSize: 13.5),
                    onChanged: (v) => setModalState(() => query = v),
                  ),
                  const SizedBox(height: 10),
                  Expanded(
                    child: filtered.isEmpty
                        ? const Center(
                            child: Text(
                              'No channels match your filter.',
                              style: TextStyle(color: Colors.white54),
                            ),
                          )
                        : ListView.separated(
                            itemCount: filtered.length,
                            separatorBuilder: (_, _) => const SizedBox(height: 6),
                            itemBuilder: (_, idx) {
                              final ch = filtered[idx];
                              return FloxTvFocusable(
                                autofocus: idx == 0,
                                borderRadius: BorderRadius.circular(10),
                                onTap: () {
                                  picked = ch;
                                  Navigator.of(dialogCtx).pop();
                                },
                                builder: (_, focused) => Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 12,
                                    vertical: 9,
                                  ),
                                  decoration: BoxDecoration(
                                    color: focused
                                        ? kFloxTvFocusFill
                                        : const Color(0xFF141D2F),
                                    borderRadius: BorderRadius.circular(10),
                                    border: Border.all(
                                      color: focused
                                          ? kFloxTvAccent
                                          : Colors.white12,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      Icon(
                                        Icons.live_tv_rounded,
                                        size: 16,
                                        color: focused
                                            ? kFloxTvInvertedText
                                            : kFloxTvAccent,
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Column(
                                          crossAxisAlignment:
                                              CrossAxisAlignment.start,
                                          children: [
                                            Text(
                                              ch.name,
                                              maxLines: 1,
                                              overflow: TextOverflow.ellipsis,
                                              style: TextStyle(
                                                color: focused
                                                    ? kFloxTvInvertedText
                                                    : Colors.white,
                                                fontSize: 13.5,
                                                fontWeight: FontWeight.w700,
                                              ),
                                            ),
                                            if (ch.group.trim().isNotEmpty)
                                              Text(
                                                ch.group,
                                                maxLines: 1,
                                                overflow: TextOverflow.ellipsis,
                                                style: TextStyle(
                                                  color: focused
                                                      ? kFloxTvInvertedText
                                                          .withValues(alpha: 0.72)
                                                      : Colors.white54,
                                                  fontSize: 11,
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
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.of(dialogCtx).pop(),
                child: const Text('Cancel', style: TextStyle(color: Colors.white70)),
              ),
            ],
          );
        },
      ),
    );

    if (picked != null && mounted) {
      await _openSplitViewWithChannel(picked!);
    }
  }

  Future<void> _openSplitViewMenu() async {
    if (!_splitViewActive) {
      await _openSplitViewChannelPicker();
      return;
    }
    final sizeLabel = switch (_splitLayoutMode) {
      1 => '70/30 Left',
      2 => '30/70 Right',
      _ => '50/50',
    };
    final audioLabel = _splitAudioPane == 0
        ? 'Movie / Series'
        : (_splitLiveChannel?.name ?? 'Live Channel');
    await _showStickyOptionDialog(
      returnFocusNode: _osdSplitViewFocusNode,
      builder: (dialogCtx) => AlertDialog(
        backgroundColor: const Color(0xFF0E131F),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(16),
          side: BorderSide(color: _accentCyan.withValues(alpha: 0.5)),
        ),
        title: const Text(
          'Split View Controls',
          style: TextStyle(color: Colors.white, fontWeight: FontWeight.w800),
        ),
        content: SizedBox(
          width: 380,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              _splitMenuRow(
                icon: Icons.volume_up_rounded,
                label: 'Active Audio: $audioLabel',
                autofocus: true,
                onTap: () {
                  Navigator.of(dialogCtx).pop();
                  setState(() => _splitAudioPane = _splitAudioPane == 0 ? 1 : 0);
                  _applySplitAudio();
                },
              ),
              _splitMenuRow(
                icon: Icons.aspect_ratio_rounded,
                label: 'Layout: $sizeLabel (Tap to cycle)',
                onTap: () {
                  Navigator.of(dialogCtx).pop();
                  setState(() => _splitLayoutMode = (_splitLayoutMode + 1) % 3);
                },
              ),
              _splitMenuRow(
                icon: Icons.swap_horiz_rounded,
                label: 'Swap Sides',
                onTap: () {
                  Navigator.of(dialogCtx).pop();
                  setState(() => _splitSwapped = !_splitSwapped);
                },
              ),
              _splitMenuRow(
                icon: Icons.live_tv_rounded,
                label: 'Change Live Channel',
                onTap: () {
                  Navigator.of(dialogCtx).pop();
                  unawaited(_openSplitViewChannelPicker());
                },
              ),
              _splitMenuRow(
                icon: Icons.close_fullscreen_rounded,
                label: 'Close Split View',
                isDanger: true,
                onTap: () {
                  Navigator.of(dialogCtx).pop();
                  _closeSplitView(notify: true);
                },
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _splitMenuRow({
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    bool autofocus = false,
    bool isDanger = false,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: FloxTvFocusable(
        autofocus: autofocus,
        borderRadius: BorderRadius.circular(10),
        onTap: onTap,
        builder: (_, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: focused
                ? kFloxTvFocusFill
                : (isDanger
                    ? const Color(0x28EF4444)
                    : const Color(0xFF151E30)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: focused
                  ? kFloxTvAccent
                  : (isDanger ? const Color(0x66EF4444) : Colors.white12),
            ),
          ),
          child: Row(
            children: [
              Icon(
                icon,
                size: 18,
                color: focused
                    ? kFloxTvInvertedText
                    : (isDanger ? const Color(0xFFF87171) : kFloxTvAccent),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: focused ? kFloxTvInvertedText : Colors.white,
                    fontSize: 13.5,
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

  Widget _buildPrimaryVideoSurface() {
    return ValueListenableBuilder<String>(
      valueListenable: _player.activeUrl,
      builder: (context, activeUrl, _) {
        if (_exiting ||
            (_appInBackground && !_inPipMode) ||
            _activeUrl.trim().isEmpty ||
            activeUrl.trim().isEmpty) {
          return const ColoredBox(color: Colors.black);
        }
        return Stack(
          fit: StackFit.expand,
          children: [
            _player.buildVideoSurface(
              aspectMode: _aspectMode,
              surfaceKey: ValueKey(
                'player_${_ownerId}_${_player.currentGeneration}_$_activeUrl',
              ),
            ),
            ListenableBuilder(
              listenable: Listenable.merge([
                _player.firstFrameRendered,
                _player.errorMessage,
              ]),
              builder: (context, _) {
                final ready = _player.firstFrameRendered.value &&
                    _player.errorMessage.value == null;
                if (ready) return const SizedBox.shrink();
                return const ColoredBox(color: Colors.black);
              },
            ),
          ],
        );
      },
    );
  }

  Widget _buildSecondaryLivePane() {
    final ctrl = _splitLiveController;
    final hasVideo =
        _splitLiveReady && ctrl != null && ctrl.value.isInitialized;
    return ColoredBox(
      color: Colors.black,
      child: Stack(
        fit: StackFit.expand,
        children: [
          if (hasVideo)
            Center(
              child: AspectRatio(
                aspectRatio:
                    ctrl.value.aspectRatio > 0 ? ctrl.value.aspectRatio : 16 / 9,
                child: VideoPlayer(ctrl),
              ),
            )
          else if (_splitLiveLoading)
            const Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  CircularProgressIndicator(color: kFloxTvAccent),
                  SizedBox(height: 10),
                  Text(
                    'Loading live channel...',
                    style: TextStyle(color: Colors.white70, fontSize: 12.5),
                  ),
                ],
              ),
            )
          else
            Center(
              child: Text(
                _splitLiveError ?? 'Live channel unavailable',
                style: const TextStyle(color: Colors.white60, fontSize: 12.5),
              ),
            ),
        ],
      ),
    );
  }

  Widget _buildSplitPaneWrapper({
    required int visualIndex,
    required bool isMoviePane,
    required Widget child,
  }) {
    final audioActive = isMoviePane ? _splitAudioPane == 0 : _splitAudioPane == 1;
    final focused = _splitFocusPane == visualIndex;
    final label = isMoviePane
        ? _activeTitle
        : (_splitLiveChannel?.name ?? 'Live Channel');
    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: () {
        setState(() {
          _splitFocusPane = visualIndex;
          _splitAudioPane = isMoviePane ? 0 : 1;
        });
        _applySplitAudio();
        _revealOsd();
      },
      child: Container(
        decoration: BoxDecoration(
          border: Border.all(
            color: (focused || audioActive)
                ? kFloxTvAccent
                : Colors.white.withValues(alpha: 0.14),
            width: focused ? 3.0 : (audioActive ? 2.0 : 1.0),
          ),
        ),
        child: Stack(
          fit: StackFit.expand,
          children: [
            child,
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                constraints: const BoxConstraints(maxWidth: 260),
                padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                decoration: BoxDecoration(
                  color: audioActive
                      ? kFloxTvAccent.withValues(alpha: 0.92)
                      : Colors.black.withValues(alpha: 0.72),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(
                    color: audioActive ? kFloxTvAccent : Colors.white24,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      audioActive
                          ? Icons.volume_up_rounded
                          : Icons.volume_off_rounded,
                      size: 13,
                      color: audioActive ? kFloxTvInvertedText : Colors.white70,
                    ),
                    const SizedBox(width: 5),
                    Flexible(
                      child: Text(
                        '${isMoviePane ? 'MOVIE' : 'LIVE'} • $label',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color:
                              audioActive ? kFloxTvInvertedText : Colors.white,
                          fontSize: 10.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildSplitViewSurfaces() {
    final leftFlex = switch (_splitLayoutMode) {
      1 => 70,
      2 => 30,
      _ => 50,
    };
    final rightFlex = 100 - leftFlex;
    final leftIsMovie = !_splitSwapped;
    return Row(
      children: [
        Expanded(
          flex: leftFlex,
          child: _buildSplitPaneWrapper(
            visualIndex: 0,
            isMoviePane: leftIsMovie,
            child: leftIsMovie
                ? _buildPrimaryVideoSurface()
                : _buildSecondaryLivePane(),
          ),
        ),
        Expanded(
          flex: rightFlex,
          child: _buildSplitPaneWrapper(
            visualIndex: 1,
            isMoviePane: !leftIsMovie,
            child: leftIsMovie
                ? _buildSecondaryLivePane()
                : _buildPrimaryVideoSurface(),
          ),
        ),
      ],
    );
  }

  Future<void> _openInVlc() async {
    final url = _activeUrl.trim();
    if (url.isEmpty) return;
    _userPaused = true;
    _stopStallWatchdog();
    await _player.pause(ifOwnerId: _ownerId);

    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        final ok = await _systemChannel.invokeMethod<bool>('openExternalPlayer', {
          'url': url,
          'title': _activeTitle,
          'headers': _mergedHeaders,
        });
        if (ok == true) {
          _scheduleOsdHide();
          return;
        }
      } catch (_) {}
    }

    final parsed = Uri.tryParse(url);
    final scheme = (parsed?.scheme ?? 'https').isNotEmpty ? parsed!.scheme : 'https';
    final withoutScheme = url.replaceFirst(RegExp(r'^https?://'), '');
    final encodedTitle = Uri.encodeComponent(_activeTitle);

    final candidates = <Uri>[
      if (kIsWeb) ...[
        Uri.parse('vlc://$url'),
        Uri.parse(
          'intent://$withoutScheme#Intent;action=android.intent.action.VIEW;scheme=$scheme;type=video/*;S.title=$encodedTitle;end',
        ),
        if (parsed != null) parsed,
      ] else ...[
        Uri.parse('vlc://$url'),
        Uri.parse(
          'intent://$withoutScheme#Intent;action=android.intent.action.VIEW;scheme=$scheme;type=video/*;S.title=$encodedTitle;end',
        ),
        if (parsed != null) parsed,
      ],
    ];

    var launched = false;
    for (final uri in candidates) {
      try {
        if (await launchUrl(uri, mode: LaunchMode.externalApplication)) {
          launched = true;
          break;
        }
      } catch (_) {}
    }

    if (!launched && mounted) {
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(
          content: Text('No compatible external player found for this stream.'),
          duration: Duration(seconds: 3),
        ),
      );
    }
    _scheduleOsdHide();
  }

  String _formatDuration(Duration d) {
    final total = d.inSeconds;
    final h = total ~/ 3600;
    final m = (total % 3600) ~/ 60;
    final s = total % 60;
    if (h > 0) {
      return '$h:${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
    }
    return '${m.toString().padLeft(2, '0')}:${s.toString().padLeft(2, '0')}';
  }

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) return;
        if (_showQuickSyncHud) {
          _closeQuickSyncHud();
          return;
        }
        if (_resumePromptMs != null) {
          _dismissResumePrompt();
          return;
        }
        if (_splitViewActive) {
          _closeSplitView(notify: true);
          return;
        }
        if (_showOsd && _player.errorMessage.value == null) {
          _hideOsdNow();
          return;
        }
        _exitPlayer();
      },
      child: Scaffold(
        backgroundColor: Colors.black,
        body: MouseRegion(
          onHover: (_) => _revealOsd(),
          child: GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTap: () {
              if (_showOsd) {
                _hideOsdNow();
              } else {
                _revealOsd();
              }
            },
            child: Focus(
              focusNode: _rootFocus,
              autofocus: true,
              onKeyEvent: (node, event) {
                final key = event.logicalKey;
                if (event is! KeyDownEvent) {
                  if (_showOsd &&
                    (key == LogicalKeyboardKey.arrowUp ||
                        key == LogicalKeyboardKey.arrowDown ||
                        key == LogicalKeyboardKey.arrowLeft ||
                        key == LogicalKeyboardKey.arrowRight ||
                        isTvSelectKey(key) ||
                        isTvMenuKey(key))) {
                  _scheduleOsdHide();
                  FloxNavShell.instance.pulseBottomHint();
                }
                if (isTvBackKey(key)) {
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                }
                if (key == LogicalKeyboardKey.audioVolumeUp ||
                    key == LogicalKeyboardKey.audioVolumeDown) {
                  return KeyEventResult.ignored;
                }
                if (key == LogicalKeyboardKey.audioVolumeMute ||
                    key == LogicalKeyboardKey.keyM) {
                  unawaited(_toggleMute());
                  return KeyEventResult.handled;
                }
                if (_resumePromptMs != null) {
                  if (_showOsd &&
                    (key == LogicalKeyboardKey.arrowUp ||
                        key == LogicalKeyboardKey.arrowDown ||
                        key == LogicalKeyboardKey.arrowLeft ||
                        key == LogicalKeyboardKey.arrowRight ||
                        isTvSelectKey(key) ||
                        isTvMenuKey(key))) {
                  _scheduleOsdHide();
                  FloxNavShell.instance.pulseBottomHint();
                }
                if (isTvBackKey(key)) {
                    _dismissResumePrompt();
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowLeft) {
                    if (_resumeBtnFocusNode.canRequestFocus) {
                      _resumeBtnFocusNode.requestFocus();
                    }
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowRight) {
                    if (_dismissBtnFocusNode.canRequestFocus) {
                      _dismissBtnFocusNode.requestFocus();
                    }
                    return KeyEventResult.handled;
                  }
                  if (isTvSelectKey(key)) {
                    if (_dismissBtnFocusNode.hasFocus) {
                      _dismissResumePrompt();
                    } else {
                      unawaited(_acceptResumePrompt());
                    }
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowUp ||
                      key == LogicalKeyboardKey.arrowDown) {
                    return KeyEventResult.handled;
                  }
                }
                final skipPromptVisible = _activeSkipSegment != null &&
                    _upNextSecondsLeft <= 0 &&
                    (_activeSkipSegment != 'credits' || _canNextEpisode);
                if (skipPromptVisible &&
                    (!_showOsd ||
                        _skipActionFocusNode.hasFocus ||
                        _skipDismissFocusNode.hasFocus)) {
                  if (_showOsd &&
                    (key == LogicalKeyboardKey.arrowUp ||
                        key == LogicalKeyboardKey.arrowDown ||
                        key == LogicalKeyboardKey.arrowLeft ||
                        key == LogicalKeyboardKey.arrowRight ||
                        isTvSelectKey(key) ||
                        isTvMenuKey(key))) {
                  _scheduleOsdHide();
                  FloxNavShell.instance.pulseBottomHint();
                }
                if (isTvBackKey(key)) {
                    _dismissSkipPrompt();
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowLeft) {
                    if (_skipActionFocusNode.canRequestFocus && _skipActionFocusNode.context != null) {
                      _skipActionFocusNode.requestFocus();
                    }
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowRight) {
                    if (_skipDismissFocusNode.canRequestFocus) {
                      _skipDismissFocusNode.requestFocus();
                    }
                    return KeyEventResult.handled;
                  }
                  if (isTvSelectKey(key)) {
                    if (_skipDismissFocusNode.hasFocus) {
                      _dismissSkipPrompt();
                    } else {
                      _triggerSkipPrimaryAction();
                    }
                    return KeyEventResult.handled;
                  }
                }
                if (_showOsd &&
                    (key == LogicalKeyboardKey.arrowUp ||
                        key == LogicalKeyboardKey.arrowDown ||
                        key == LogicalKeyboardKey.arrowLeft ||
                        key == LogicalKeyboardKey.arrowRight ||
                        isTvSelectKey(key) ||
                        isTvMenuKey(key))) {
                  _scheduleOsdHide();
                  FloxNavShell.instance.pulseBottomHint();
                }
                if (isTvBackKey(key)) {
                  if (_splitViewActive) {
                    _closeSplitView(notify: true);
                  } else if (_showOsd && _player.errorMessage.value == null) {
                    _hideOsdNow();
                  } else {
                    _exitPlayer();
                  }
                  return KeyEventResult.handled;
                }
                if (_splitViewActive && !_showOsd) {
                  if (key == LogicalKeyboardKey.arrowLeft) {
                    setState(() => _splitFocusPane = 0);
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowRight) {
                    setState(() => _splitFocusPane = 1);
                    return KeyEventResult.handled;
                  }
                  if (isTvSelectKey(key)) {
                    final targetIsMovie =
                        (_splitFocusPane == 0 && !_splitSwapped) ||
                        (_splitFocusPane == 1 && _splitSwapped);
                    setState(() => _splitAudioPane = targetIsMovie ? 0 : 1);
                    _applySplitAudio();
                    return KeyEventResult.handled;
                  }
                }
                if (key == LogicalKeyboardKey.arrowDown) {
                  if (!_showOsd) {
                    _revealOsd(requestControlsFocus: true);
                    return KeyEventResult.handled;
                  }
                  if (!_isFocusInBottomBar &&
                      !_osdSeekBarFocusNode.hasFocus &&
                      !_topLeftBackFocus.hasFocus &&
                      !_osdOmAiFocusNode.hasFocus &&
                      !_osdPipFocusNode.hasFocus) {
                    _focusBottomBarPrimary();
                    return KeyEventResult.handled;
                  }
                }
                if (key == LogicalKeyboardKey.arrowUp) {
                  if (!_showOsd || _rootFocus.hasPrimaryFocus) {
                    _revealOsd(requestControlsFocus: true);
                    return KeyEventResult.handled;
                  }
                }
                if (isTvMenuKey(key)) {
                  _revealOsd(requestControlsFocus: true);
                  return KeyEventResult.handled;
                }
                if (key == LogicalKeyboardKey.mediaPlayPause ||
                    key == LogicalKeyboardKey.space) {
                  _togglePlayPause();
                  return KeyEventResult.handled;
                }
                if (isTvSelectKey(key)) {
                  if (_pendingSeekTarget != null &&
                      (!_showOsd || _rootFocus.hasPrimaryFocus)) {
                    _commitPendingSeek();
                    return KeyEventResult.handled;
                  }
                  if (!_showOsd || _rootFocus.hasPrimaryFocus) {
                    _togglePlayPause();
                    return KeyEventResult.handled;
                  }
                }
                if (!_isLiveMode &&
                    !_isLiveWatchdogTarget &&
                    !_isFocusInBottomBar &&
                    !_osdSeekBarFocusNode.hasFocus &&
                    (!_showOsd || _rootFocus.hasPrimaryFocus)) {
                  if (key == LogicalKeyboardKey.arrowRight) {
                    _accumulateSeek(const Duration(seconds: 10));
                    return KeyEventResult.handled;
                  }
                  if (key == LogicalKeyboardKey.arrowLeft) {
                    _accumulateSeek(const Duration(seconds: -10));
                    return KeyEventResult.handled;
                  }
                }
                return KeyEventResult.ignored;
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  // Edge-to-edge Video Surface (never traps D-pad focus)
                  ExcludeFocus(
                    child: Focus(
                      canRequestFocus: false,
                      descendantsAreFocusable: false,
                      child: _splitViewActive && !_inPipMode
                          ? _buildSplitViewSurfaces()
                          : _buildPrimaryVideoSurface(),
                    ),
                  ),

                  // Subtitle Cues Overlay
                  ValueListenableBuilder<String?>(
                    valueListenable: _player.toastMessage,
                    builder: (context, msg, _) {
                      if (msg == null || msg.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return Positioned(
                        top: 18,
                        left: 0,
                        right: 0,
                        child: ExcludeFocus(
                          child: IgnorePointer(
                            child: Center(
                              child: Container(
                                padding: const EdgeInsets.symmetric(
                                    horizontal: 16, vertical: 8),
                                decoration: BoxDecoration(
                                  color: const Color(0xEB141923),
                                  borderRadius: BorderRadius.circular(20),
                                  border: Border.all(color: _accentCyan, width: 1.2),
                                ),
                                child: Row(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    const Icon(Icons.subtitles_rounded,
                                        size: 16, color: _accentCyan),
                                    const SizedBox(width: 8),
                                    Text(
                                      msg,
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w700,
                                        fontSize: 13,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),

                  // OM AI background update toast (non-focus-stealing, 6s auto-dismiss)
                  Positioned(
                    top: _showOsd
                        ? 82
                        : (FloxExtendedSettingsStore
                                    .alwaysShowClockWhileWatching &&
                                !_isLiveMode
                            ? 56
                            : 20),
                    right: 22,
                    child: const OmAiPlayerUpdateToast(),
                  ),

                  // Subtitle Cues Overlay (Top Below Clock by default, configurable to Bottom)
                  ListenableBuilder(
                    listenable: Listenable.merge([
                      _player.activeCues,
                      FloxExtendedSettingsStore.revision,
                    ]),
                    builder: (context, _) {
                      final rawLines = _player.activeCues.value
                          .map((l) => l.trim())
                          .where((l) => l.isNotEmpty)
                          .toList(growable: false);
                      if (rawLines.isEmpty) return const SizedBox.shrink();
                      final isTop =
                          FloxExtendedSettingsStore.subtitlePosition != 'bottom';
                      final maxLines = FloxExtendedSettingsStore.subtitleMaxLines
                          .clamp(1, 2);
                      final displayText = maxLines == 1
                          ? rawLines
                              .join(' ')
                              .replaceAll(RegExp(r'\s+'), ' ')
                              .trim()
                          : rawLines.join('\n');
                      final topOffset = _isLiveMode
                          ? (_showOsd ? 88.0 : 74.0)
                          : (_showOsd ? 86.0 : 58.0);
                      final bottomOffset = _showOsd
                          ? (_showSeekBar ? 132.0 : 104.0)
                          : 34.0;
                      final bgAlpha = FloxExtendedSettingsStore.subtitleBgOpacity
                          .clamp(0.55, 0.90);
                      return Positioned(
                        left: 48,
                        right: 48,
                        top: isTop ? topOffset : null,
                        bottom: isTop ? null : bottomOffset,
                        child: IgnorePointer(
                          child: Center(
                            child: Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: bgAlpha),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: Colors.white.withValues(alpha: 0.14),
                                  width: 0.8,
                                ),
                              ),
                              child: Text(
                                displayText,
                                textAlign: TextAlign.center,
                                maxLines: maxLines,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white,
                                  fontSize: FloxExtendedSettingsStore
                                      .subtitleFontSize,
                                  fontWeight: FloxExtendedSettingsStore
                                          .subtitleBold
                                      ? FontWeight.w700
                                      : FontWeight.w500,
                                  shadows: const [
                                    Shadow(
                                      color: Colors.black,
                                      blurRadius: 4,
                                      offset: Offset(0, 1),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        ),
                      );
                    },
                  ),

                  // Quick Subtitle Sync Nudge HUD (Fire TV D-pad)
                  if (_showQuickSyncHud)
                    Positioned(
                      left: 28,
                      right: 28,
                      bottom: 36,
                      child: Center(
                        child: Focus(
                          focusNode: _quickSyncHudFocusNode,
                          autofocus: true,
                          onKeyEvent: (_, event) {
                            if (event is! KeyDownEvent &&
                                event is! KeyRepeatEvent) {
                              return KeyEventResult.ignored;
                            }
                            final key = event.logicalKey;
                            final cur = _player.subtitleSyncOffset.value;
                            if (key == LogicalKeyboardKey.arrowLeft) {
                              _setSubtitleSyncOffset(
                                cur - const Duration(milliseconds: 100),
                                showBadge: false,
                              );
                              return KeyEventResult.handled;
                            }
                            if (key == LogicalKeyboardKey.arrowRight) {
                              _setSubtitleSyncOffset(
                                cur + const Duration(milliseconds: 100),
                                showBadge: false,
                              );
                              return KeyEventResult.handled;
                            }
                            if (key == LogicalKeyboardKey.arrowUp) {
                              _setSubtitleSyncOffset(
                                cur + const Duration(milliseconds: 500),
                                showBadge: false,
                              );
                              return KeyEventResult.handled;
                            }
                            if (key == LogicalKeyboardKey.arrowDown) {
                              _setSubtitleSyncOffset(
                                cur - const Duration(milliseconds: 500),
                                showBadge: false,
                              );
                              return KeyEventResult.handled;
                            }
                            if (event is KeyDownEvent &&
                                isTvSelectKey(key)) {
                              _setSubtitleSyncOffset(
                                Duration.zero,
                                showBadge: false,
                              );
                              return KeyEventResult.handled;
                            }
                            if (event is KeyDownEvent &&
                                (key == LogicalKeyboardKey.escape ||
                                    key == LogicalKeyboardKey.goBack ||
                                    key == LogicalKeyboardKey.browserBack)) {
                              _closeQuickSyncHud();
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          child: ValueListenableBuilder<Duration>(
                            valueListenable: _player.subtitleSyncOffset,
                            builder: (_, offset, __) {
                              return Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 18,
                                  vertical: 12,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xEB0E131F),
                                  borderRadius: BorderRadius.circular(18),
                                  border: Border.all(
                                    color: const Color(0xFF00D4FF),
                                    width: 1.8,
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFF00D4FF)
                                          .withValues(alpha: 0.25),
                                      blurRadius: 16,
                                    ),
                                  ],
                                ),
                                child: Column(
                                  mainAxisSize: MainAxisSize.min,
                                  children: [
                                    Row(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        const Icon(
                                          Icons.sync_rounded,
                                          size: 18,
                                          color: Color(0xFF00D4FF),
                                        ),
                                        const SizedBox(width: 8),
                                        Text(
                                          'Subtitle Sync: ${_formatSubtitleSyncOffset(offset)}',
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize: 14,
                                            fontWeight: FontWeight.w800,
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 6),
                                    const Text(
                                      '←/→ ±0.1s  •  ↑/↓ ±0.5s  •  OK Reset  •  Back Done',
                                      style: TextStyle(
                                        color: Colors.white70,
                                        fontSize: 11.5,
                                        fontWeight: FontWeight.w600,
                                      ),
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                        ),
                      ),
                    ),

                  // Live Clock Pill: Top-Center for IPTV/Live TV (keeps top-right broadcaster watermarks clear), Top-Right HH:mm for VOD
                  if (_isLiveMode)
                    const Positioned(
                      top: 18,
                      left: 0,
                      right: 0,
                      child: IgnorePointer(
                        child: Align(
                          alignment: Alignment.topCenter,
                          child: LiveClockWidget(compact: true),
                        ),
                      ),
                    )
                  else if (FloxExtendedSettingsStore
                      .alwaysShowClockWhileWatching)
                    Positioned(
                      top: 18,
                      right: 22,
                      child: IgnorePointer(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 11,
                            vertical: 5,
                          ),
                          decoration: BoxDecoration(
                            color: Colors.black.withValues(alpha: 0.48),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.14),
                            ),
                          ),
                          child: ValueListenableBuilder<String>(
                            valueListenable: _clockNotifier,
                            builder: (_, clockText, __) => Text(
                              clockText,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.90),
                                fontSize: 12.5,
                                fontWeight: FontWeight.w700,
                                letterSpacing: 0.3,
                              ),
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Buffering / Reconnecting indicator (hidden while error modal is visible)
                  ValueListenableBuilder<String?>(
                    valueListenable: _player.errorMessage,
                    builder: (context, err, _) {
                      if (err != null && err.isNotEmpty) {
                        return const SizedBox.shrink();
                      }
                      return ValueListenableBuilder<bool>(
                        valueListenable: _player.isBuffering,
                        builder: (context, buffering, _) {
                          return ValueListenableBuilder<String?>(
                            valueListenable: _player.reconnectingStatus,
                            builder: (context, reconnectMsg, __) {
                              if (!buffering && reconnectMsg == null) {
                                return const SizedBox.shrink();
                              }
                              return Center(
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                      horizontal: 18, vertical: 12),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.72),
                                    borderRadius: BorderRadius.circular(12),
                                  ),
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      const SizedBox(
                                        width: 22,
                                        height: 22,
                                        child: CircularProgressIndicator(
                                          strokeWidth: 2.5,
                                          color: _accentCyan,
                                        ),
                                      ),
                                      if (reconnectMsg != null) ...[
                                        const SizedBox(width: 12),
                                        Text(
                                          reconnectMsg,
                                          style: const TextStyle(
                                              color: Colors.white,
                                              fontWeight: FontWeight.w700),
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              );
                            },
                          );
                        },
                      );
                    },
                  ),

                  // Resume Prompt Toast (mutually exclusive with skip/auto-next/error overlays)
                  if (_resumePromptMs != null && _upNextSecondsLeft <= 0)
                    Positioned(
                      left: 28,
                      bottom: _showOsd ? 168 : 36,
                      child: ValueListenableBuilder<String?>(
                        valueListenable: _player.errorMessage,
                        builder: (_, err, child) =>
                            (err != null && err.isNotEmpty)
                                ? const SizedBox.shrink()
                                : child!,
                        child: FocusScope(
                        node: _resumeFocusScopeNode,
                        autofocus: true,
                        onKeyEvent: (node, event) {
                          if (event is! KeyDownEvent) {
                            return KeyEventResult.ignored;
                          }
                          final k = event.logicalKey;
                          if (k == LogicalKeyboardKey.arrowRight) {
                            if (_dismissBtnFocusNode.canRequestFocus) {
                              _dismissBtnFocusNode.requestFocus();
                            }
                            return KeyEventResult.handled;
                          }
                          if (k == LogicalKeyboardKey.arrowLeft) {
                            if (_resumeBtnFocusNode.canRequestFocus) {
                              _resumeBtnFocusNode.requestFocus();
                            }
                            return KeyEventResult.handled;
                          }
                          if (isTvBackKey(k)) {
                            _dismissResumePrompt();
                            return KeyEventResult.handled;
                          }
                          if (k == LogicalKeyboardKey.arrowUp ||
                              k == LogicalKeyboardKey.arrowDown) {
                            return KeyEventResult.handled;
                          }
                          return KeyEventResult.ignored;
                        },
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 16, vertical: 11),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0E1A26).withValues(alpha: 0.92),
                            borderRadius: BorderRadius.circular(12),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.18),
                              width: 1.0,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Resume from ${_formatDuration(Duration(milliseconds: _resumePromptMs!))}?',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(width: 14),
                              _ResumePromptActionButton(
                                focusNode: _resumeBtnFocusNode,
                                autofocus: true,
                                label: 'Resume',
                                onPressed: () => unawaited(_acceptResumePrompt()),
                              ),
                              const SizedBox(width: 8),
                              _ResumePromptActionButton(
                                focusNode: _dismissBtnFocusNode,
                                label: 'Dismiss',
                                onPressed: _dismissResumePrompt,
                              ),
                            ],
                          ),
                        ),
                      ),
                      ),
                    ),

                  // Skip Recap / Skip Intro / Next Episode Segment Prompt (mutually exclusive)
                  if (_activeSkipSegment != null &&
                      _resumePromptMs == null &&
                      _upNextSecondsLeft <= 0 &&
                      (_activeSkipSegment != 'credits' || _canNextEpisode))
                    Positioned(
                      right: MediaQuery.sizeOf(context).width < 600 ? 16 : 28,
                      bottom: _showOsd
                          ? (MediaQuery.sizeOf(context).width < 600 ? 132 : 168)
                          : (MediaQuery.sizeOf(context).width < 600 ? 28 : 40),
                      child: ValueListenableBuilder<String?>(
                        valueListenable: _player.errorMessage,
                        builder: (_, err, child) =>
                            (err != null && err.isNotEmpty)
                                ? const SizedBox.shrink()
                                : child!,
                        child: FocusScope(
                        node: _skipFocusScopeNode,
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: const Color(0xEC0E1624),
                            borderRadius: BorderRadius.circular(14),
                            border: Border.all(
                              color: _accentCyan.withValues(alpha: 0.85),
                              width: 1.8,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.55),
                                blurRadius: 18,
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _OsdChipButton(
                                focusNode: _skipActionFocusNode,
                                label: _activeSkipSegment == 'recap'
                                    ? 'Skip Recap'
                                    : (_activeSkipSegment == 'intro'
                                        ? 'Skip Intro'
                                        : 'Next Episode'),
                                highlight: true,
                                onKeyEvent: (_, event) {
                                  if (event is! KeyDownEvent &&
                                      event is! KeyRepeatEvent) {
                                    return KeyEventResult.ignored;
                                  }
                                  if (event.logicalKey ==
                                      LogicalKeyboardKey.arrowRight) {
                                    if (_skipDismissFocusNode.canRequestFocus) {
                                      _skipDismissFocusNode.requestFocus();
                                    }
                                    return KeyEventResult.handled;
                                  }
                                  if (event.logicalKey ==
                                      LogicalKeyboardKey.arrowLeft) {
                                    return KeyEventResult.handled;
                                  }
                                  if (isTvSelectKey(event.logicalKey)) {
                                    _triggerSkipPrimaryAction();
                                    return KeyEventResult.handled;
                                  }
                                  if (isTvBackKey(event.logicalKey)) {
                                    _dismissSkipPrompt();
                                    return KeyEventResult.handled;
                                  }
                                  return KeyEventResult.ignored;
                                },
                                onPressed: _triggerSkipPrimaryAction,
                              ),
                              const SizedBox(width: 8),
                              _OsdChipButton(
                                focusNode: _skipDismissFocusNode,
                                label: _activeSkipSegment == 'credits'
                                    ? 'Stay'
                                    : 'Dismiss',
                                onKeyEvent: (_, event) {
                                  if (event is! KeyDownEvent &&
                                      event is! KeyRepeatEvent) {
                                    return KeyEventResult.ignored;
                                  }
                                  if (event.logicalKey ==
                                      LogicalKeyboardKey.arrowLeft) {
                                    if (_skipActionFocusNode.canRequestFocus && _skipActionFocusNode.context != null) {
                                      _skipActionFocusNode.requestFocus();
                                    }
                                    return KeyEventResult.handled;
                                  }
                                  if (event.logicalKey ==
                                      LogicalKeyboardKey.arrowRight) {
                                    return KeyEventResult.handled;
                                  }
                                  if (isTvSelectKey(event.logicalKey)) {
                                    _dismissSkipPrompt();
                                    return KeyEventResult.handled;
                                  }
                                  if (isTvBackKey(event.logicalKey)) {
                                    _dismissSkipPrompt();
                                    return KeyEventResult.handled;
                                  }
                                  return KeyEventResult.ignored;
                                },
                                onPressed: _dismissSkipPrompt,
                              ),
                            ],
                          ),
                        ),
                      ),
                      ),
                    ),

                  // Auto-Next Episode Countdown Banner (mutually exclusive with resume/skip/error)
                  if (_upNextSecondsLeft > 0 &&
                      _canNextEpisode &&
                      _resumePromptMs == null)
                    Positioned(
                      right: 28,
                      bottom: 136,
                      child: ValueListenableBuilder<String?>(
                        valueListenable: _player.errorMessage,
                        builder: (_, err, child) =>
                            (err != null && err.isNotEmpty)
                                ? const SizedBox.shrink()
                                : child!,
                        child: Container(
                        padding: const EdgeInsets.all(14),
                        decoration: BoxDecoration(
                          color: const Color(0xFF101828).withValues(alpha: 0.95),
                          borderRadius: BorderRadius.circular(12),
                          border: Border.all(color: _accentCyan, width: 1.5),
                        ),
                        child: Row(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Next Episode in ${_upNextSecondsLeft}s',
                                  style: const TextStyle(
                                    color: _accentCyan,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w800,
                                  ),
                                ),
                                const SizedBox(height: 2),
                                Text(
                                  _episodeQueueIdx + 1 < _episodeQueue.length
                                      ? _episodeQueue[_episodeQueueIdx + 1].title
                                      : 'S${_activeSeason}E${_activeEpisode + 1}',
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(width: 14),
                            _OsdChipButton(
                              label: 'Play Now',
                              highlight: true,
                              onPressed: _playNextInQueue,
                            ),
                            const SizedBox(width: 8),
                            _OsdChipButton(
                              label: 'Cancel',
                              onPressed: () {
                                _upNextCountdownTimer?.cancel();
                                setState(() => _upNextSecondsLeft = 0);
                              },
                            ),
                          ],
                        ),
                      ),
                      ),
                    ),

                  // Non-crashing Error Retry Banner (exclusive full-screen backdrop so nothing overlaps it)
                  ValueListenableBuilder<String?>(
                    valueListenable: _player.errorMessage,
                    builder: (context, err, _) {
                      if (err == null || err.isEmpty) {
                        return const SizedBox.shrink();
                      }
                      return SizedBox.expand(
                        child: ColoredBox(
                          color: Colors.black.withValues(alpha: 0.72),
                          child: FloxStreamInterruptedModal(
                            errorMessage: err,
                            isLive: _isLiveMode,
                            vlcFocusNode: _errorVlcFocusNode,
                            onTryNextChannel: (_isLiveMode &&
                                    (widget.channelQueue.length > 1 ||
                                        widget.onChannelZap != null))
                                ? () {
                                    _player.errorMessage.value = null;
                                    unawaited(_zapChannel(1));
                                  }
                                : null,
                            onOpenInVlc: _openInVlc,
                            onSwitchSource: _openSourcesPicker,
                            onRetry: () {
                              _triedContainerCompatRetry = false;
                              _resetWatchdogForNewStream();
                              _player.errorMessage.value = null;
                              _player.isBuffering.value = true;
                              if (kIsWeb) {
                                unawaited(() async {
                                  await _player.stop(ifOwnerId: _ownerId);
                                  if (!mounted) return;
                                  WidgetsBinding.instance
                                      .addPostFrameCallback((_) {
                                    if (!mounted) return;
                                    unawaited(
                                      _stopAndOpenStream(
                                        rawUrl: _activeUrl,
                                        ownerId: _ownerId,
                                        isLive: _isLiveMode,
                                        headers: _mergedHeaders,
                                        customHeader: widget.customHeader,
                                      ),
                                    );
                                  });
                                }());
                                return;
                              }
                              unawaited(
                                _stopAndOpenStream(
                                  rawUrl: _activeUrl,
                                  ownerId: _ownerId,
                                  isLive: _isLiveMode,
                                  headers: _mergedHeaders,
                                  customHeader: widget.customHeader,
                                ),
                              );
                            },
                            onClose: _exitPlayer,
                          ),
                        ),
                      );
                    },
                  ),

                  // One-tap Live TV Verified Backup Switcher on mid-stream stall
                  if (_liveStallBackup != null)
                    Positioned(
                      right: 28,
                      bottom: _showOsd ? 168 : 40,
                      child: _OsdChipButton(
                        focusNode: _switchBackupFocusNode,
                        label:
                            'Switch to Next Verified Source (${_liveStallBackup!.sourceName.isNotEmpty ? _liveStallBackup!.sourceName : 'Backup'})',
                        highlight: true,
                        onPressed: () {
                          final next = _liveStallBackup!;
                          setState(() => _liveStallBackup = null);
                          _resetWatchdogForNewStream();
                          _activeUrl = next.streamUrl.trim();
                          _activeTitle = next.name;
                          _activeChannelEntry = next;
                          unawaited(
                            _stopAndOpenStream(
                              rawUrl: _activeUrl,
                              ownerId: _ownerId,
                              channelId: next.id,
                              isLive: true,
                              headers: _mergedHeaders,
                              customHeader: next.customHeader,
                            ),
                          );
                        },
                      ),
                    ),

                  // Non-blocking Hybrid Auto-Failover Banner
                  if (_hybridBannerMessage != null)
                    IgnorePointer(
                      child: Positioned(
                        top: 24,
                        left: 0,
                        right: 0,
                        child: Center(
                          child: Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF0E131F)
                                  .withValues(alpha: 0.92),
                              borderRadius: BorderRadius.circular(14),
                              border: Border.all(
                                color: _accentCyan.withValues(alpha: 0.8),
                                width: 1.4,
                              ),
                              boxShadow: const [
                                BoxShadow(
                                  color: Color(0xAA000000),
                                  blurRadius: 18,
                                ),
                              ],
                            ),
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                if (_isHybridFailoverInProgress) ...[
                                  const SizedBox(
                                    width: 15,
                                    height: 15,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2,
                                      color: _accentCyan,
                                    ),
                                  ),
                                  const SizedBox(width: 10),
                                ] else ...[
                                  const Icon(
                                    Icons.hub_rounded,
                                    color: _accentCyan,
                                    size: 18,
                                  ),
                                  const SizedBox(width: 8),
                                ],
                                Text(
                                  _hybridBannerMessage!,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: 13.5,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                      ),
                    ),

                  // Transient Seek / Mute Action OSD Badge
                  if (_actionBadgeText != null)
                    IgnorePointer(
                      child: Center(
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                              horizontal: 20, vertical: 12),
                          decoration: BoxDecoration(
                            color: const Color(0xFF0E131F).withValues(alpha: 0.88),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: _accentCyan.withValues(alpha: 0.7),
                              width: 1.2,
                            ),
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              if (_actionBadgeIcon != null) ...[
                                Icon(_actionBadgeIcon,
                                    color: _accentCyan, size: 22),
                                const SizedBox(width: 8),
                              ],
                              Text(
                                _actionBadgeText!,
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: 16,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),

                  // Floating Seek-Preview Thumbnail Card (Netflix/YouTube-style scrubbing)
                  Positioned(
                    left: 0,
                    right: 0,
                    bottom: _showOsd ? (_showSeekBar ? 156 : 120) : 96,
                    height: 168,
                    child: IgnorePointer(
                      child: LayoutBuilder(
                        builder: (context, constraints) {
                          return ValueListenableBuilder<Duration>(
                            valueListenable: _player.duration,
                            builder: (context, dur, _) {
                              final barPreview = _seekBarPreview;
                              final isActive =
                                  barPreview != null || _pendingSeekTarget != null;
                              final target = barPreview?.targetPosition ??
                                  _pendingSeekTarget ??
                                  _lastSeekPreviewTarget;
                              final currentPos = _player.position.value;
                              final hasDur = dur > Duration.zero;
                              final fraction = barPreview?.fraction ??
                                  (hasDur
                                      ? (target.inMilliseconds /
                                              dur.inMilliseconds)
                                          .clamp(0.0, 1.0)
                                      : 0.5);
                              return AnimatedOpacity(
                                opacity: isActive ? 1.0 : 0.0,
                                duration: const Duration(milliseconds: 140),
                                curve: Curves.easeOut,
                                child: isActive
                                    ? ListenableBuilder(
                                        listenable: _seekThumbnailController,
                                        builder: (context, _) {
                                          final frame = _seekThumbnailController
                                              .requestFrame(target);
                                          return SeekPreviewCard(
                                            targetPosition: target,
                                            currentPosition: currentPos,
                                            totalDuration: dur,
                                            thumbFraction: fraction,
                                            availableWidth: constraints.maxWidth,
                                            horizontalTrackInset:
                                                _showOsd && _showSeekBar
                                                    ? 92.0
                                                    : 36.0,
                                            thumbnail: frame,
                                            speedMultiplier:
                                                barPreview?.speedMultiplier ?? 0,
                                            scrubDirection:
                                                barPreview?.scrubDirection ?? 0,
                                            isLive: _isLiveMode,
                                            accentColor: _accentCyan,
                                          );
                                        },
                                      )
                                    : const SizedBox.shrink(),
                              );
                            },
                          );
                        },
                      ),
                    ),
                  ),

                  // Centered Paused Pill Badge + Top-Left Back Button when Paused & OSD Hidden
                  if (!_showOsd)
                    ValueListenableBuilder<bool>(
                      valueListenable: _player.isPlaying,
                      builder: (context, playing, _) {
                        return ValueListenableBuilder<bool>(
                          valueListenable: _player.isBuffering,
                          builder: (context, buffering, __) {
                            return ValueListenableBuilder<String?>(
                              valueListenable: _player.errorMessage,
                              builder: (context, err, ___) {
                                final showPaused = err == null &&
                                    !buffering &&
                                    (_userPaused || !playing);
                                if (!showPaused) {
                                  return const SizedBox.shrink();
                                }
                                return Stack(
                                  children: [
                                    Positioned(
                                      top: 20,
                                      left: 26,
                                      child: _OsdChipButton(
                                        focusNode: _topLeftBackFocus,
                                        icon: Icons.arrow_back_rounded,
                                        label: 'Back',
                                        highlight: true,
                                        onPressed: _exitPlayer,
                                      ),
                                    ),
                                    if (_actionBadgeText == null && !_showOsd)
                                      IgnorePointer(
                                        child: Center(
                                          child: Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 22,
                                              vertical: 12,
                                            ),
                                            decoration: BoxDecoration(
                                              color: const Color(0xFF0E131F)
                                                  .withValues(alpha: 0.88),
                                              borderRadius:
                                                  BorderRadius.circular(24),
                                              border: Border.all(
                                                color: Colors.white
                                                    .withValues(alpha: 0.18),
                                                width: 1.0,
                                              ),
                                            ),
                                            child: const Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.pause_rounded,
                                                  color: _accentCyan,
                                                  size: 22,
                                                ),
                                                SizedBox(width: 8),
                                                Text(
                                                  'Paused • Press OK to Play',
                                                  style: TextStyle(
                                                    color: Colors.white,
                                                    fontSize: 15,
                                                    fontWeight: FontWeight.w800,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ),
                                  ],
                                );
                              },
                            );
                          },
                        );
                      },
                    ),

                  // D-pad OSD Controls Overlay (hidden while in floating PiP window)
                  ValueListenableBuilder<String?>(
                    valueListenable: _player.errorMessage,
                    builder: (_, err, __) {
                      if (!_showOsd ||
                          _inPipMode ||
                          (err != null && err.isNotEmpty)) {
                        return const SizedBox.shrink();
                      }
                      return _buildOsdOverlay();
                    },
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildOsdOverlay() {
    final aspectLabel = switch (_aspectMode) {
      FloxVideoAspectMode.fit => 'Fit',
      FloxVideoAspectMode.fill => 'Fill',
      FloxVideoAspectMode.zoom => 'Zoom',
    };

    return SizedBox.expand(
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: Column(
          mainAxisAlignment: MainAxisAlignment.spaceBetween,
          children: [
            // Top Header Bar
            Container(
              padding: EdgeInsets.fromLTRB(
                26,
                20,
                (!kIsWeb &&
                        defaultTargetPlatform == TargetPlatform.android &&
                        !_isTvDevice &&
                        _isPipSupported)
                    ? 26
                    : 90,
                24,
              ),
              decoration: BoxDecoration(
                gradient: LinearGradient(
                  colors: [Colors.black.withValues(alpha: 0.8), Colors.transparent],
                  begin: Alignment.topCenter,
                  end: Alignment.bottomCenter,
                ),
              ),
              child: Row(
                children: [
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(0),
                    child: _OsdChipButton(
                      focusNode: _topLeftBackFocus,
                      icon: Icons.arrow_back_rounded,
                      label: 'Back',
                      highlight: true,
                      onKeyEvent: (_, event) {
                        if (event is! KeyDownEvent) return KeyEventResult.ignored;
                        _scheduleOsdHide();
                        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                          final target = (_showSeekBar &&
                                  _player.duration.value > Duration.zero &&
                                  _canFocusMounted(_osdSeekBarFocusNode))
                              ? _osdSeekBarFocusNode
                              : _primaryBottomBarFocusNode;
                          if (target != _topLeftBackFocus &&
                              _canFocusMounted(target)) {
                            target.requestFocus();
                          }
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      onPressed: _exitPlayer,
                    ),
                  ),
                const SizedBox(width: 14),
                Expanded(
                  child: FloxCurvedPanel(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    radius: 16,
                    backgroundColor: kFloxGlassSurface,
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Text(
                          'HOME > NOW PLAYING',
                          style: TextStyle(
                            color: kFloxTvAccent.withValues(alpha: 0.90),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w800,
                            letterSpacing: 1.0,
                          ),
                        ),
                        const SizedBox(height: 2),
                        Text(
                          _activeTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 18,
                            fontWeight: FontWeight.w900,
                          ),
                        ),
                        if (_activeSubtitle.isNotEmpty)
                          Text(
                            _activeSubtitle,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 12,
                            ),
                          ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                FocusTraversalOrder(
                  order: const NumericFocusOrder(0.5),
                  child: OmAiOrbPillButton(
                    focusNode: _osdOmAiFocusNode,
                    height: 36,
                    onTap: _openPlayerOmAiOverlay,
                    onMoveLeft: () {
                      if (_topLeftBackFocus.canRequestFocus) {
                        _topLeftBackFocus.requestFocus();
                      }
                    },
                    onMoveDown: () {
                      final target = (_showSeekBar &&
                              _player.duration.value > Duration.zero &&
                              _canFocusMounted(_osdSeekBarFocusNode))
                          ? _osdSeekBarFocusNode
                          : _primaryBottomBarFocusNode;
                      if (_canFocusMounted(target)) {
                        target.requestFocus();
                      }
                    },
                  ),
                ),
                const SizedBox(width: 10),
                if (!kIsWeb &&
                    defaultTargetPlatform == TargetPlatform.android &&
                    !_isTvDevice &&
                    _isPipSupported) ...[
                  _OsdChipButton(
                    focusNode: _osdPipFocusNode,
                    icon: Icons.picture_in_picture_alt_rounded,
                    label: 'PiP',
                    highlight: true,
                    onPressed: _enterPipMode,
                  ),
                  const SizedBox(width: 8),
                ],
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 9,
                  ),
                  decoration: ShapeDecoration(
                    color: kFloxGlassSurface,
                    shape: const FloxSlantedRoundedBorder(
                      radius: 12,
                      slant: kFloxSlantFactor,
                      side: BorderSide(color: kFloxHairlineBorder, width: 1.0),
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const Icon(
                        Icons.speed_rounded,
                        size: 14,
                        color: kFloxTvAccent,
                      ),
                      const SizedBox(width: 6),
                      Text(
                        _showSeekBar ? 'VOD • STREAM' : 'LIVE • STREAM',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                          letterSpacing: 0.5,
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),

          // Keep video center unobstructed (no floating -10s / Play / +10s popup box).
          const Spacer(),

          // Bottom Control Bar (Curved-rectangle glass container)
          Center(
            child: Container(
              margin: EdgeInsets.fromLTRB(
                28,
                0,
                28,
                _showSeekBar ? 22 : 28,
              ),
              padding: EdgeInsets.symmetric(
                horizontal: _showSeekBar ? 20 : 14,
                vertical: _showSeekBar ? 14 : 10,
              ),
            decoration: BoxDecoration(
              color: kFloxGlassSurface,
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: kFloxHairlineBorder,
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.45),
                  blurRadius: 24,
                  offset: const Offset(0, 8),
                ),
              ],
            ),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                if (_showSeekBar)
                  ValueListenableBuilder<Duration>(
                    valueListenable: _player.position,
                    builder: (context, pos, _) {
                      return ValueListenableBuilder<Duration>(
                        valueListenable: _player.duration,
                        builder: (context, dur, _) {
                          if (dur <= Duration.zero) {
                            return const SizedBox.shrink();
                          }
                          return Padding(
                            padding: const EdgeInsets.only(bottom: 8),
                            child: FloxSeekBar(
                              position: _pendingSeekTarget ?? pos,
                              duration: dur,
                              focusNode: _osdSeekBarFocusNode,
                              accentColor: _accentCyan,
                              suppressInlineBadge: true,
                              onPreviewChanged: (preview) {
                                if (!mounted) return;
                                setState(() {
                                  _seekBarPreview = preview;
                                });
                                if (preview == null) {
                                  _seekThumbnailController.cancelPending();
                                } else {
                                  _scheduleOsdHide();
                                }
                              },
                              onInteraction: _scheduleOsdHide,
                              onMoveUp: () {
                                if (_canFocusMounted(_topLeftBackFocus)) {
                                  _topLeftBackFocus.requestFocus();
                                }
                              },
                              onMoveDown: () {
                                _focusBottomBarPrimary();
                              },
                              onSeekCommit: (target) {
                                _cancelPendingSeek();
                                _lastWatchdogPos = target;
                                _frozenWatchdogTicks = 0;
                                _player.seekTo(target);
                                _scheduleOsdHide();
                              },
                            ),
                          );
                        },
                      );
                    },
                  ),
                ValueListenableBuilder<bool>(
                  valueListenable: _player.isPlaying,
                  builder: (context, playing, _) => ListenableBuilder(
                    listenable: Listenable.merge([
                      FloxWatchlistRepository.instance,
                      VerifiedSportsMatchStore.instance.revision,
                    ]),
                    builder: (context, _) {
                      final showWatchlist =
                          !_isLiveMode && _watchlistId.isNotEmpty;
                      final inWatchlist = showWatchlist &&
                          FloxWatchlistRepository.instance
                              .contains(_watchlistId, _watchlistMediaType);
                      final showPinVerify = _hasSportsVerifyTarget;
                      final broadcasterKey = _sportsBroadcasterKey;
                      final isPinnedForNetwork = showPinVerify &&
                          VerifiedSportsMatchStore.instance.isPinned(
                            broadcasterKey,
                            channelId: _activeChannelIdForVerify,
                            providerName: _activeProviderForVerify,
                            channelTitle: _activeTitle,
                          );
                      final pinVerifyLabel = showPinVerify
                          ? _formatPinVerifyLabel(
                              key: broadcasterKey,
                              isPinned: isPinnedForNetwork,
                            )
                          : '';
                      final favChannelId = _activeChannelIdForVerify;
                      final showFavorite =
                          _isLiveMode && favChannelId.isNotEmpty;
                      final isFavorite = showFavorite &&
                          _favoriteLiveIds.contains(favChannelId);
                      return FloxPlayerBottomControlBar(
                        isLiveMode: _isLiveMode,
                        showLiveZap: _isLiveMode &&
                            (widget.channelQueue.length > 1 ||
                                widget.onChannelZap != null),
                        isSeriesContent: _isSeriesContent,
                        canPrevEpisode: _canPrevEpisode,
                        canNextEpisode: _canNextEpisode,
                        isPlaying: playing,
                        isMuted: _isMuted,
                        showWatchlist: showWatchlist,
                        inWatchlist: inWatchlist,
                        showPinVerify: showPinVerify,
                        isPinnedForNetwork: isPinnedForNetwork,
                        pinVerifyLabel: pinVerifyLabel,
                        showFavorite: showFavorite,
                        isFavorite: isFavorite,
                        aspectLabel: aspectLabel,
                        showTransportAndVolume: true,
                        playFocusNode: _osdPlayFocusNode,
                        prevFocusNode: _osdPrevFocusNode,
                        nextFocusNode: _osdNextFocusNode,
                        prevEpFocusNode: _osdPrevEpFocusNode,
                        nextEpFocusNode: _osdNextEpFocusNode,
                        muteFocusNode: _osdMuteFocusNode,
                        sourcesFocusNode: _osdSourcesFocusNode,
                        pinVerifyFocusNode: _osdPinVerifyFocusNode,
                        favoriteFocusNode: _osdFavFocusNode,
                        watchlistFocusNode: _osdWatchlistFocusNode,
                        audioFocusNode: _osdAudioFocusNode,
                        subFocusNode: _osdSubFocusNode,
                        aspectFocusNode: _osdAspectFocusNode,
                        showSplitView: !_isLiveMode,
                        splitViewActive: _splitViewActive,
                        splitViewFocusNode: _osdSplitViewFocusNode,
                        vlcFocusNode: _osdVlcFocusNode,
                        backFocusNode: _topLeftBackFocus,
                        seekBarFocusNode:
                            _showSeekBar ? _osdSeekBarFocusNode : null,
                        onInteraction: _scheduleOsdHide,
                        onPlayPause: () {
                          if (playing) {
                            _userPaused = true;
                            _stopStallWatchdog();
                            _sportsVerifyTimer?.cancel();
                            _player.pause();
                          } else {
                            _userPaused = false;
                            _startStallWatchdog();
                            _scheduleSportsAutoLearn();
                            _player.play();
                          }
                          _scheduleOsdHide();
                        },
                        onPrevChannel: () => _zapChannel(-1),
                        onNextChannel: () => _zapChannel(1),
                        onSeekBackward: () =>
                            _accumulateSeek(const Duration(seconds: -10)),
                        onSeekForward: () =>
                            _accumulateSeek(const Duration(seconds: 10)),
                        onPrevEpisode: _playPrevInQueue,
                        onNextEpisode: _playNextInQueue,
                        onToggleMute: _toggleMute,
                        onOpenSources: _openSourcesPicker,
                        onTogglePinVerify: () => unawaited(_togglePinSportsMatch()),
                        onToggleFavorite: () => unawaited(_toggleChannelFavorite()),
                        onToggleWatchlist: _toggleWatchlist,
                        onOpenAudio: _openAudioTrackPicker,
                        onOpenSubtitles: _openSubtitlePicker,
                        onCycleAspect: _cycleAspectMode,
                        onOpenSplitView: _openSplitViewMenu,
                        onOpenInVlc: _openInVlc,
                      );
                    },
                  ),
                ),
              ],
            ),
          ),
          ),
        ],
      ),
      ),
    );
  }
}

class FloxPlayerBottomControlBar extends StatelessWidget {
  final bool isLiveMode;
  final bool showLiveZap;
  final bool isSeriesContent;
  final bool canPrevEpisode;
  final bool canNextEpisode;
  final bool isPlaying;
  final bool isMuted;
  final bool showWatchlist;
  final bool inWatchlist;
  final bool showPinVerify;
  final bool isPinnedForNetwork;
  final String pinVerifyLabel;
  final bool showFavorite;
  final bool isFavorite;
  final String aspectLabel;
  final bool showTransportAndVolume;

  final FocusNode playFocusNode;
  final FocusNode prevFocusNode;
  final FocusNode nextFocusNode;
  final FocusNode prevEpFocusNode;
  final FocusNode nextEpFocusNode;
  final FocusNode muteFocusNode;
  final FocusNode? volDownFocusNode;
  final FocusNode? volUpFocusNode;
  final FocusNode sourcesFocusNode;
  final FocusNode? pinVerifyFocusNode;
  final FocusNode? favoriteFocusNode;
  final FocusNode watchlistFocusNode;
  final FocusNode audioFocusNode;
  final FocusNode subFocusNode;
  final FocusNode aspectFocusNode;
  final bool showSplitView;
  final bool splitViewActive;
  final FocusNode? splitViewFocusNode;
  final FocusNode vlcFocusNode;
  final FocusNode backFocusNode;
  final FocusNode? seekBarFocusNode;

  final VoidCallback onInteraction;
  final VoidCallback onPlayPause;
  final VoidCallback onPrevChannel;
  final VoidCallback onNextChannel;
  final VoidCallback onSeekBackward;
  final VoidCallback onSeekForward;
  final VoidCallback onPrevEpisode;
  final VoidCallback onNextEpisode;
  final VoidCallback onToggleMute;
  final VoidCallback? onVolumeDown;
  final VoidCallback? onVolumeUp;
  final VoidCallback onOpenSources;
  final VoidCallback? onTogglePinVerify;
  final VoidCallback? onToggleFavorite;
  final VoidCallback onToggleWatchlist;
  final VoidCallback onOpenAudio;
  final VoidCallback onOpenSubtitles;
  final VoidCallback onCycleAspect;
  final VoidCallback? onOpenSplitView;
  final VoidCallback onOpenInVlc;

  const FloxPlayerBottomControlBar({
    super.key,
    required this.isLiveMode,
    required this.showLiveZap,
    required this.isSeriesContent,
    required this.canPrevEpisode,
    required this.canNextEpisode,
    required this.isPlaying,
    required this.isMuted,
    required this.showWatchlist,
    required this.inWatchlist,
    this.showPinVerify = false,
    this.isPinnedForNetwork = false,
    this.pinVerifyLabel = 'Pin',
    this.showFavorite = false,
    this.isFavorite = false,
    required this.aspectLabel,
    this.showTransportAndVolume = true,
    required this.playFocusNode,
    required this.prevFocusNode,
    required this.nextFocusNode,
    required this.prevEpFocusNode,
    required this.nextEpFocusNode,
    required this.muteFocusNode,
    this.volDownFocusNode,
    this.volUpFocusNode,
    required this.sourcesFocusNode,
    this.pinVerifyFocusNode,
    this.favoriteFocusNode,
    required this.watchlistFocusNode,
    required this.audioFocusNode,
    required this.subFocusNode,
    required this.aspectFocusNode,
    this.showSplitView = false,
    this.splitViewActive = false,
    this.splitViewFocusNode,
    required this.vlcFocusNode,
    required this.backFocusNode,
    this.seekBarFocusNode,
    required this.onInteraction,
    required this.onPlayPause,
    required this.onPrevChannel,
    required this.onNextChannel,
    required this.onSeekBackward,
    required this.onSeekForward,
    required this.onPrevEpisode,
    required this.onNextEpisode,
    required this.onToggleMute,
    this.onVolumeDown,
    this.onVolumeUp,
    required this.onOpenSources,
    this.onTogglePinVerify,
    this.onToggleFavorite,
    required this.onToggleWatchlist,
    required this.onOpenAudio,
    required this.onOpenSubtitles,
    required this.onCycleAspect,
    this.onOpenSplitView,
    required this.onOpenInVlc,
  });

  @override
  Widget build(BuildContext context) {
    final showSeriesEp = isSeriesContent;
    final hasSplitView =
        showSplitView && splitViewFocusNode != null && onOpenSplitView != null;

    // Strictly matches the exact rendered chips in visual left-to-right order
    // so D-pad Left/Right never targets an unmounted FocusNode.
    final deckOrder = <FocusNode>[
      if (showTransportAndVolume) playFocusNode,
      if (showLiveZap) prevFocusNode,
      if (showLiveZap) nextFocusNode,
      if (showSeriesEp) prevEpFocusNode,
      if (showSeriesEp) nextEpFocusNode,
      if (showTransportAndVolume) muteFocusNode,
      sourcesFocusNode,
      if (showPinVerify && pinVerifyFocusNode != null) pinVerifyFocusNode!,
      if (showFavorite && favoriteFocusNode != null) favoriteFocusNode!,
      if (showWatchlist) watchlistFocusNode,
      audioFocusNode,
      subFocusNode,
      aspectFocusNode,
      if (hasSplitView) splitViewFocusNode!,
      vlcFocusNode,
    ];

    bool isMountedFocusable(FocusNode n) =>
        n.context != null && n.canRequestFocus;

    KeyEventResult handleDeckKey(FocusNode node, KeyEvent event) {
      if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
        return KeyEventResult.ignored;
      }
      onInteraction();
      final idx = deckOrder.indexOf(node);
      if (idx < 0) return KeyEventResult.ignored;
      final key = event.logicalKey;
      if (key == LogicalKeyboardKey.arrowRight) {
        for (int i = idx + 1; i < deckOrder.length; i++) {
          if (isMountedFocusable(deckOrder[i])) {
            deckOrder[i].requestFocus();
            break;
          }
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft) {
        bool moved = false;
        for (int i = idx - 1; i >= 0; i--) {
          if (isMountedFocusable(deckOrder[i])) {
            deckOrder[i].requestFocus();
            moved = true;
            break;
          }
        }
        if (!moved && isMountedFocusable(backFocusNode)) {
          backFocusNode.requestFocus();
        }
        return KeyEventResult.handled;
      }
      if (event is KeyDownEvent && key == LogicalKeyboardKey.arrowUp) {
        final seekNode = seekBarFocusNode;
        if (seekNode != null && isMountedFocusable(seekNode)) {
          seekNode.requestFocus();
          return KeyEventResult.handled;
        }
        if (isMountedFocusable(backFocusNode)) {
          backFocusNode.requestFocus();
        }
        return KeyEventResult.handled;
      }
      return KeyEventResult.ignored;
    }

    int orderCounter = 1;
    Widget wrapOrder(Widget child) => FocusTraversalOrder(
          order: NumericFocusOrder((orderCounter++).toDouble()),
          child: child,
        );

    final chips = <Widget>[
      if (showTransportAndVolume)
        wrapOrder(
          _OsdChipButton(
            focusNode: playFocusNode,
            icon: isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            label: isPlaying ? 'Pause' : 'Play',
            highlight: true,
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onPlayPause,
          ),
        ),
      if (showLiveZap) ...[
        wrapOrder(
          _OsdChipButton(
            focusNode: prevFocusNode,
            icon: Icons.skip_previous,
            label: 'Prev Ch',
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onPrevChannel,
          ),
        ),
        wrapOrder(
          _OsdChipButton(
            focusNode: nextFocusNode,
            icon: Icons.skip_next,
            label: 'Next Ch',
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onNextChannel,
          ),
        ),
      ],
      if (showSeriesEp) ...[
        wrapOrder(
          _OsdChipButton(
            focusNode: prevEpFocusNode,
            icon: Icons.skip_previous_rounded,
            label: 'Prev Ep',
            enabled: canPrevEpisode,
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onPrevEpisode,
          ),
        ),
        wrapOrder(
          _OsdChipButton(
            focusNode: nextEpFocusNode,
            icon: Icons.skip_next_rounded,
            label: 'Next Ep',
            enabled: canNextEpisode,
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onNextEpisode,
          ),
        ),
      ],
      if (showTransportAndVolume)
        wrapOrder(
          _OsdChipButton(
            focusNode: muteFocusNode,
            icon: isMuted ? Icons.volume_off : Icons.volume_up,
            label: isMuted ? 'Unmute' : 'Mute',
            highlight: isMuted,
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onToggleMute,
          ),
        ),
      wrapOrder(
        _OsdChipButton(
          focusNode: sourcesFocusNode,
          icon: Icons.dns_outlined,
          label: 'Sources',
          onFocusGained: onInteraction,
          onKeyEvent: (n, ev) => handleDeckKey(n, ev),
          onPressed: onOpenSources,
        ),
      ),
      if (showPinVerify && pinVerifyFocusNode != null)
        wrapOrder(
          _OsdChipButton(
            focusNode: pinVerifyFocusNode,
            icon: isPinnedForNetwork
                ? Icons.push_pin_rounded
                : Icons.push_pin_outlined,
            iconColor: isPinnedForNetwork ? const Color(0xFF00D4FF) : null,
            label: pinVerifyLabel,
            highlight: isPinnedForNetwork,
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onTogglePinVerify ?? () {},
          ),
        ),
      if (showFavorite && favoriteFocusNode != null)
        wrapOrder(
          _OsdChipButton(
            focusNode: favoriteFocusNode,
            icon: isFavorite ? Icons.star_rounded : Icons.star_outline_rounded,
            iconColor: isFavorite ? const Color(0xFFFACC15) : null,
            label: 'Favourite',
            highlight: isFavorite,
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onToggleFavorite ?? () {},
          ),
        ),
      if (showWatchlist)
        wrapOrder(
          _OsdChipButton(
            focusNode: watchlistFocusNode,
            icon: inWatchlist
                ? Icons.bookmark_added
                : Icons.bookmark_add_outlined,
            label: inWatchlist ? 'In Watchlist' : '+ Watchlist',
            highlight: inWatchlist,
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onToggleWatchlist,
          ),
        ),
      wrapOrder(
        _OsdChipButton(
          focusNode: audioFocusNode,
          icon: Icons.audiotrack,
          label: 'Audio',
          onFocusGained: onInteraction,
          onKeyEvent: (n, ev) => handleDeckKey(n, ev),
          onPressed: onOpenAudio,
        ),
      ),
      wrapOrder(
        _OsdChipButton(
          focusNode: subFocusNode,
          icon: Icons.subtitles,
          label: 'Subtitles',
          onFocusGained: onInteraction,
          onKeyEvent: (n, ev) => handleDeckKey(n, ev),
          onPressed: onOpenSubtitles,
        ),
      ),
      wrapOrder(
        _OsdChipButton(
          focusNode: aspectFocusNode,
          icon: Icons.aspect_ratio,
          label: 'Aspect: $aspectLabel',
          onFocusGained: onInteraction,
          onKeyEvent: (n, ev) => handleDeckKey(n, ev),
          onPressed: onCycleAspect,
        ),
      ),
      if (hasSplitView)
        wrapOrder(
          _OsdChipButton(
            focusNode: splitViewFocusNode,
            icon: splitViewActive
                ? Icons.view_column_rounded
                : Icons.splitscreen_rounded,
            label: splitViewActive ? 'Split View: ON' : 'Split View',
            highlight: splitViewActive,
            onFocusGained: onInteraction,
            onKeyEvent: (n, ev) => handleDeckKey(n, ev),
            onPressed: onOpenSplitView!,
          ),
        ),
      wrapOrder(
        _OsdChipButton(
          focusNode: vlcFocusNode,
          icon: Icons.open_in_new,
          label: 'Open in External',
          highlight: true,
          onFocusGained: onInteraction,
          onKeyEvent: (n, ev) => handleDeckKey(n, ev),
          onPressed: onOpenInVlc,
        ),
      ),
    ];

    final singleRow = Row(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.center,
      children: [
        for (int i = 0; i < chips.length; i++) ...[
          if (i > 0) const SizedBox(width: 6),
          chips[i],
        ],
      ],
    );

    return FocusTraversalGroup(
      policy: OrderedTraversalPolicy(),
      child: LayoutBuilder(
        builder: (context, constraints) {
          if (constraints.maxWidth < 560) {
            return SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              child: singleRow,
            );
          }
          return FittedBox(
            fit: BoxFit.scaleDown,
            alignment: Alignment.center,
            child: singleRow,
          );
        },
      ),
    );
  }
}

class _OsdChipButton extends StatefulWidget {
  final FocusNode? focusNode;
  final bool autofocus;
  final IconData? icon;
  final Color? iconColor;
  final String label;
  final bool highlight;
  final bool enabled;
  final VoidCallback? onFocusGained;
  final KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent;
  final VoidCallback onPressed;

  const _OsdChipButton({
    this.focusNode,
    this.autofocus = false,
    this.icon,
    this.iconColor,
    required this.label,
    this.highlight = false,
    this.enabled = true,
    this.onFocusGained,
    this.onKeyEvent,
    required this.onPressed,
  });

  @override
  State<_OsdChipButton> createState() => _OsdChipButtonState();
}

class _OsdChipButtonState extends State<_OsdChipButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Opacity(
      opacity: widget.enabled ? 1.0 : 0.42,
      child: FloxTvFocusable(
        focusNode: widget.focusNode,
        autofocus: widget.autofocus,
        scaleOnFocus: 1.0,
        onFocusChange: (f) {
          if (mounted) setState(() => _focused = f);
          if (f) widget.onFocusGained?.call();
        },
        onKeyEvent: widget.onKeyEvent,
        onTap: widget.enabled ? widget.onPressed : () {},
        child: AnimatedScale(
          duration: kFloxFocusDuration,
          scale: _focused ? 1.04 : 1.0,
          child: AnimatedContainer(
            duration: kFloxFocusDuration,
            height: 40,
            padding: const EdgeInsets.symmetric(horizontal: 14),
            decoration: ShapeDecoration(
              color: _focused
                  ? kFloxTvFocusFill
                  : widget.highlight
                      ? kFloxTvAccent.withValues(alpha: 0.18)
                      : kFloxGlassSurfaceSubtle,
              shape: FloxSlantedRoundedBorder(
                radius: 12,
                slant: kFloxSlantFactor,
                side: BorderSide(
                  color: _focused
                      ? kFloxTvAccent
                      : widget.highlight
                          ? kFloxTvAccent.withValues(alpha: 0.65)
                          : kFloxHairlineBorder,
                  width: _focused ? 2.4 : 1.0,
                ),
              ),
              shadows: _focused
                  ? const [
                      BoxShadow(
                        color: Color(0x6600D4FF),
                        blurRadius: 14,
                        spreadRadius: 4,
                      ),
                      BoxShadow(
                        color: kFloxTvAccent,
                        blurRadius: 0,
                        spreadRadius: 3.5,
                      ),
                      BoxShadow(
                        color: kFloxTvGapColor,
                        blurRadius: 0,
                        spreadRadius: 2.0,
                      ),
                    ]
                  : null,
            ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.center,
            children: [
              if (widget.icon != null) ...[
                Icon(
                  widget.icon,
                  size: 16,
                  color: _focused
                      ? kFloxTvInvertedText
                      : (widget.iconColor ??
                          (widget.highlight ? kFloxTvAccent : Colors.white)),
                ),
                const SizedBox(width: 6),
              ],
              Text(
                widget.label,
                maxLines: 1,
                softWrap: false,
                style: TextStyle(
                  color: _focused
                      ? kFloxTvInvertedText
                      : (widget.highlight ? kFloxTvAccent : Colors.white),
                  fontSize: 12.5,
                  fontWeight: _focused ? FontWeight.w700 : FontWeight.w800,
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

/// Actionable error recovery modal shown when stream playback fails or stalls.
class FloxStreamInterruptedModal extends StatelessWidget {
  final String errorMessage;
  final bool isWeb;
  final bool isLive;
  final FocusNode? vlcFocusNode;
  final VoidCallback? onTryNextChannel;
  final VoidCallback onOpenInVlc;
  final VoidCallback onRetry;
  final VoidCallback onSwitchSource;
  final VoidCallback onClose;

  const FloxStreamInterruptedModal({
    super.key,
    required this.errorMessage,
    this.isWeb = kIsWeb,
    this.isLive = false,
    this.vlcFocusNode,
    this.onTryNextChannel,
    required this.onOpenInVlc,
    required this.onRetry,
    required this.onSwitchSource,
    required this.onClose,
  });

  static String formatErrorDetails(
    String raw, {
    bool isWeb = kIsWeb,
    bool isLive = false,
  }) {
    final cleaned = sanitizeFloxDisplayText(raw).trim();
    final low = cleaned.toLowerCase();
    final isCodecOrContainer =
        low.contains('error_code_parsing_container_unsupported') ||
        low.contains('parsing_container_unsupported') ||
        low.contains('container_unsupported') ||
        low.contains('container unsupported') ||
        low.contains('decoder') ||
        low.contains('codec') ||
        low.contains('unsupported format') ||
        low.contains('mediacodec') ||
        low.contains('dolby vision') ||
        low.contains('mkv');
    final isIoOrTimeout =
        low.contains('error_code_io_unspecified') ||
        low.contains('error_code_io_') ||
        low.contains('source error') ||
        low.contains('timeout') ||
        low.contains('timed out') ||
        low.contains('unreachable') ||
        low.contains('expired') ||
        low.contains('403') ||
        low.contains('404') ||
        low.contains('410') ||
        low.contains('failed to load');

    if (isLive) {
      if (isIoOrTimeout || low.contains('playback error')) {
        return 'This live stream is currently offline or unreachable.';
      }
      if (isCodecOrContainer) {
        return 'This live channel uses a codec or container unsupported by the built-in player. Try another channel or Open in External Player.';
      }
    } else {
      if (isCodecOrContainer) {
        return 'This video or audio codec/container is unsupported by the built-in player. Try Switch Source or Open in External Player.';
      }
      if (isIoOrTimeout) {
        return 'The stream URL failed to load or timed out (the link may have expired or the server is unreachable). Try Retry Stream or Switch Source.';
      }
      if (!isWeb &&
          (low.contains('browser playback blocked') ||
              low.contains('cors policy'))) {
        return 'Stream playback failed: expired link, server timeout, or unsupported codec. Try Retry Stream, Switch Source, or Open in External Player.';
      }
    }
    return cleaned.isEmpty
        ? (isLive
            ? 'This live stream is currently offline or unreachable.'
            : 'Stream playback error. Try Retry Stream, Switch Source, or Open in External Player.')
        : cleaned;
  }

  @override
  Widget build(BuildContext context) {
    final displayError =
        formatErrorDetails(errorMessage, isWeb: isWeb, isLive: isLive);
    return Center(
      child: Container(
        constraints: const BoxConstraints(maxWidth: 580),
        margin: const EdgeInsets.symmetric(horizontal: 20),
        padding: const EdgeInsets.all(22),
        decoration: BoxDecoration(
          color: const Color(0xFF111827).withValues(alpha: 0.96),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.redAccent, width: 1.5),
        ),
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                isLive ? 'Channel Offline' : 'Stream Playback Interrupted',
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 17,
                  fontWeight: FontWeight.w800,
                ),
              ),
              const SizedBox(height: 8),
              Text(
                displayError,
                textAlign: TextAlign.center,
                maxLines: 3,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 12.5,
                ),
              ),
              const SizedBox(height: 16),
              Wrap(
                alignment: WrapAlignment.center,
                spacing: 10,
                runSpacing: 10,
                children: isLive && onTryNextChannel != null
                    ? [
                        _OsdChipButton(
                          focusNode: vlcFocusNode,
                          autofocus: true,
                          icon: Icons.skip_next_rounded,
                          label: 'Try Next Verified Channel',
                          highlight: true,
                          onPressed: onTryNextChannel!,
                        ),
                        _OsdChipButton(
                          icon: Icons.refresh_rounded,
                          label: 'Retry',
                          onPressed: onRetry,
                        ),
                      ]
                    : [
                        _OsdChipButton(
                          focusNode: vlcFocusNode,
                          autofocus: true,
                          icon: Icons.refresh_rounded,
                          label: 'Retry Stream',
                          highlight: true,
                          onPressed: onRetry,
                        ),
                        _OsdChipButton(
                          icon: Icons.swap_horiz_rounded,
                          label: 'Switch Source',
                          onPressed: onSwitchSource,
                        ),
                        _OsdChipButton(
                          icon: Icons.open_in_new_rounded,
                          label: 'Open in External Player',
                          onPressed: onOpenInVlc,
                        ),
                        _OsdChipButton(
                          icon: Icons.close_rounded,
                          label: 'Close',
                          onPressed: onClose,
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

class _ResumePromptActionButton extends StatefulWidget {
  final FocusNode focusNode;
  final bool autofocus;
  final String label;
  final VoidCallback onPressed;

  const _ResumePromptActionButton({
    required this.focusNode,
    this.autofocus = false,
    required this.label,
    required this.onPressed,
  });

  @override
  State<_ResumePromptActionButton> createState() =>
      _ResumePromptActionButtonState();
}

class _ResumePromptActionButtonState extends State<_ResumePromptActionButton> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      onFocusChange: (f) => setState(() => _focused = f),
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
          widget.onPressed();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: GestureDetector(
        onTap: widget.onPressed,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 100),
          height: 36,
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 6),
          alignment: Alignment.center,
          decoration: BoxDecoration(
            color: _focused
                ? const Color(0xFF16344A)
                : const Color(0xFF162436),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(
              color: _focused
                  ? const Color(0xFF00E5FF)
                  : Colors.white.withValues(alpha: 0.24),
              width: _focused ? 2.0 : 1.2,
            ),
          ),
          child: Text(
            widget.label,
            maxLines: 1,
            softWrap: false,
            style: const TextStyle(
              color: Colors.white,
              fontSize: 12.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ),
      ),
    );
  }
}

class _StickyPlayerOptionDialogShell extends StatefulWidget {
  final Widget child;

  const _StickyPlayerOptionDialogShell({required this.child});

  @override
  State<_StickyPlayerOptionDialogShell> createState() =>
      _StickyPlayerOptionDialogShellState();
}

class _StickyPlayerOptionDialogShellState
    extends State<_StickyPlayerOptionDialogShell> {
  final FocusScopeNode _scopeNode = FocusScopeNode(
    debugLabel: 'StickyPlayerOptionScope',
    traversalEdgeBehavior: TraversalEdgeBehavior.closedLoop,
  );
  late final DateTime _openedAt;

  @override
  void initState() {
    super.initState();
    _openedAt = DateTime.now();
  }

  @override
  void dispose() {
    _scopeNode.dispose();
    super.dispose();
  }

  bool get _inCooldown =>
      DateTime.now().difference(_openedAt).inMilliseconds < 380;

  @override
  Widget build(BuildContext context) {
    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (!didPop && !_inCooldown && Navigator.of(context).canPop()) {
          Navigator.of(context).pop();
        }
      },
      child: FocusScope(
        node: _scopeNode,
        autofocus: true,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              if (_inCooldown) {
                if (event is KeyUpEvent ||
                    isTvSelectKey(event.logicalKey) ||
                    isTvBackKey(event.logicalKey)) {
                  return KeyEventResult.handled;
                }
              }
              if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
                if (Navigator.of(context).canPop()) {
                  Navigator.of(context).pop();
                }
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: widget.child,
          ),
        ),
      ),
    );
  }
}

class _SubtitlesPickerDialog extends StatefulWidget {
  final FloxPlayerService player;
  final String activeUrl;
  final Map<String, String> mergedHeaders;
  final String? selectedExternalSubUrl;
  final ValueChanged<String?> onSelectedExternalSubUrlChanged;
  final ValueChanged<Duration> onSetSubtitleSyncOffset;
  final VoidCallback onOpenQuickSyncHud;
  final String Function(Duration) formatSyncOffset;
  final Color accentCyan;

  const _SubtitlesPickerDialog({
    required this.player,
    required this.activeUrl,
    required this.mergedHeaders,
    required this.selectedExternalSubUrl,
    required this.onSelectedExternalSubUrlChanged,
    required this.onSetSubtitleSyncOffset,
    required this.onOpenQuickSyncHud,
    required this.formatSyncOffset,
    required this.accentCyan,
  });

  @override
  State<_SubtitlesPickerDialog> createState() => _SubtitlesPickerDialogState();
}

class _SubtitlesPickerDialogState extends State<_SubtitlesPickerDialog> {
  final ScrollController _scrollController = ScrollController();
  final FocusNode _syncQuickFocusNode = FocusNode(debugLabel: 'SubSyncQuickBtn');
  final FocusNode _reloadFocusNode = FocusNode(debugLabel: 'SubReloadBtn');
  final Map<String, FocusNode> _tileNodes = <String, FocusNode>{};

  String? _aiStatus;
  String? _aiError;
  bool _aiBusy = false;
  bool _didInitialFocus = false;

  FocusNode _nodeForKey(String key) => _tileNodes.putIfAbsent(
        key,
        () => FocusNode(debugLabel: 'SubTile_$key'),
      );

  @override
  void dispose() {
    _scrollController.dispose();
    _syncQuickFocusNode.dispose();
    _reloadFocusNode.dispose();
    for (final node in _tileNodes.values) {
      node.dispose();
    }
    _tileNodes.clear();
    super.dispose();
  }

  void _focusNodeSafely(FocusNode? node) {
    if (!mounted || node == null) return;
    try {
      final ctx = node.context;
      if (ctx != null && ctx.mounted && node.canRequestFocus) {
        node.requestFocus();
        Scrollable.ensureVisible(
          ctx,
          alignment: 0.35,
          duration: const Duration(milliseconds: 90),
          curve: Curves.easeOut,
        );
      }
    } catch (_) {}
  }

  KeyEventResult _handleVerticalKey(
    KeyEvent event, {
    required List<FocusNode> orderedNodes,
    required int index,
    required VoidCallback? onActivate,
  }) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
      if (index + 1 < orderedNodes.length) {
        _focusNodeSafely(orderedNodes[index + 1]);
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
      if (index - 1 >= 0) {
        _focusNodeSafely(orderedNodes[index - 1]);
      }
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft ||
        event.logicalKey == LogicalKeyboardKey.arrowRight) {
      return KeyEventResult.handled;
    }
    if (onActivate != null &&
        event is KeyDownEvent &&
        isTvSelectKey(event.logicalKey)) {
      onActivate();
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _runTranslateToEnglish(
    FloxExternalSubtitleOption sourceOpt,
  ) async {
    final apiKey = FloxSettingsStore.geminiApiKey.trim();
    setState(() {
      _aiBusy = true;
      _aiError = null;
      _aiStatus = 'Translating ${sourceOpt.label} to English...';
    });
    try {
      final rawText = sourceOpt.rawContent ??
          await FloxSubtitleAutoSelect.downloadSubtitleText(sourceOpt.url);
      if (rawText == null || rawText.trim().isEmpty) {
        throw Exception('Unable to download subtitle file.');
      }
      final sourceCues = FloxSubtitleCueParser.parseSrtOrVtt(rawText);
      if (sourceCues.isEmpty) {
        throw Exception('No subtitle cues found to translate.');
      }
      final translated =
          await FloxSubtitleAutoSelect.translateCuesToEnglishWithGemini(
        sourceCues: sourceCues,
        apiKey: apiKey,
      );
      await widget.player.applyAiGeneratedCues(
        id: 'ai_translated_${sourceOpt.id}',
        label: 'English (AI Translated)',
        cues: translated,
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _aiBusy = false;
          _aiStatus = null;
          _aiError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  Future<void> _runGenerateAiEnglishSubtitles() async {
    final apiKey = FloxSettingsStore.geminiApiKey.trim();
    setState(() {
      _aiBusy = true;
      _aiError = null;
      _aiStatus = 'Generating AI subtitles...';
    });
    try {
      final generated =
          await FloxSubtitleAutoSelect.generateAiEnglishSubtitlesFromAudio(
        streamUrl: widget.activeUrl,
        apiKey: apiKey,
        headers: widget.mergedHeaders,
      );
      if (generated.isEmpty) {
        throw Exception(
          'AI transcription returned no timestamped cues for this stream.',
        );
      }
      await widget.player.applyAiGeneratedCues(
        id: 'ai_generated_en',
        label: 'English (AI Generated)',
        cues: generated,
      );
      if (mounted) Navigator.pop(context);
    } catch (e) {
      if (mounted) {
        setState(() {
          _aiBusy = false;
          _aiStatus = null;
          _aiError = e.toString().replaceFirst('Exception: ', '');
        });
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<List<FloxSubtitleTrack>>(
      valueListenable: widget.player.subtitleTracks,
      builder: (_, embedded, _) =>
          ValueListenableBuilder<List<FloxExternalSubtitleOption>>(
        valueListenable: widget.player.externalSubtitles,
        builder: (_, externalOpts, _) => ValueListenableBuilder<String?>(
          valueListenable: widget.player.selectedExternalSubtitleId,
          builder: (_, activeExtId, _) => ValueListenableBuilder<bool>(
            valueListenable: widget.player.isLoadingExternalSubtitles,
            builder: (_, isLoadingSubs, _) {
              final hasEnglish =
                  FloxSubtitleAutoSelect.hasEnglishSubtitle(embedded) ||
                      externalOpts.any((e) => e.isEnglish);
              final nonEnglishOpts = externalOpts
                  .where((e) => !e.isEnglish && e.url.isNotEmpty)
                  .toList(growable: false);
              final activeNonEnglish = nonEnglishOpts
                      .where((e) => e.id == activeExtId)
                      .firstOrNull ??
                  nonEnglishOpts.firstOrNull;

              final activeKeys = <String>{
                'off',
                for (final t in embedded) 'emb_${t.groupIndex}_${t.trackIndex}',
                for (final opt in externalOpts) 'ext_${opt.id}',
                'sync_m5',
                'sync_m1',
                'sync_0',
                'sync_p1',
                'sync_p5',
                'sub_pos',
                'sub_lines',
                if (activeNonEnglish != null) 'ai_translate',
                'ai_generate',
              };
              final syncNodes = <FocusNode>[
                _nodeForKey('sync_m5'),
                _nodeForKey('sync_m1'),
                _nodeForKey('sync_0'),
                _nodeForKey('sync_p1'),
                _nodeForKey('sync_p5'),
              ];
              final orderedTileNodes = <FocusNode>[
                _nodeForKey('off'),
                for (final t in embedded)
                  _nodeForKey('emb_${t.groupIndex}_${t.trackIndex}'),
                for (final opt in externalOpts) _nodeForKey('ext_${opt.id}'),
                _nodeForKey('sync_0'),
                _nodeForKey('sub_pos'),
                _nodeForKey('sub_lines'),
                if (activeNonEnglish != null) _nodeForKey('ai_translate'),
                _nodeForKey('ai_generate'),
              ];
              final allNodes = <FocusNode>[
                _reloadFocusNode,
                ...orderedTileNodes,
              ];

              // Prune unused FocusNodes safely only after no widget holds them.
              final staleKeys = _tileNodes.keys
                  .where((k) => !activeKeys.contains(k))
                  .toList(growable: false);
              for (final k in staleKeys) {
                final node = _tileNodes.remove(k);
                if (node != null && node.context == null) {
                  node.dispose();
                } else if (node != null) {
                  WidgetsBinding.instance.addPostFrameCallback((_) {
                    node.dispose();
                  });
                }
              }

              final offSelected = activeExtId == null &&
                  widget.selectedExternalSubUrl == null &&
                  embedded.every((t) => !t.selected);

              if (!_didInitialFocus) {
                _didInitialFocus = true;
                FocusNode initial = _nodeForKey('off');
                if (!offSelected) {
                  final selEmb = embedded
                      .where((t) => activeExtId == null && t.selected)
                      .firstOrNull;
                  if (selEmb != null) {
                    initial = _nodeForKey(
                      'emb_${selEmb.groupIndex}_${selEmb.trackIndex}',
                    );
                  } else if (activeExtId != null &&
                      externalOpts.any((o) => o.id == activeExtId)) {
                    initial = _nodeForKey('ext_$activeExtId');
                  }
                }
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  _focusNodeSafely(initial);
                });
              }

              final offIdx = 1;
              final embeddedBaseIdx = 2;
              final externalBaseIdx = embeddedBaseIdx + embedded.length;
              final syncRowIdx = externalBaseIdx + externalOpts.length;
              final subPosIdx = syncRowIdx + 1;
              final subLinesIdx = subPosIdx + 1;
              final aiTranslateIdx = subLinesIdx + 1;
              final aiGenerateIdx =
                  aiTranslateIdx + (activeNonEnglish != null ? 1 : 0);

              Future<void> activateOff() async {
                Navigator.pop(context);
                widget.onSelectedExternalSubUrlChanged(null);
                try {
                  await widget.player.selectSubtitleTrack(-1, 0);
                } catch (e) {
                  debugPrint('[PlayerScreen] selectSubtitleTrack error: $e');
                }
              }

              return AlertDialog(
                backgroundColor: const Color(0xFF0E1A26),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(14),
                  side: BorderSide(
                    color: widget.accentCyan.withValues(alpha: 0.45),
                  ),
                ),
                title: Row(
                  children: [
                    const Expanded(
                      child: Text(
                        'Subtitles',
                        style: TextStyle(
                          color: Colors.white,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Focus(
                      canRequestFocus: false,
                      onKeyEvent: (_, event) {
                        if (event is! KeyDownEvent &&
                            event is! KeyRepeatEvent) {
                          return KeyEventResult.ignored;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                          _focusNodeSafely(_reloadFocusNode);
                          return KeyEventResult.handled;
                        }
                        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                          _focusNodeSafely(_nodeForKey('off'));
                          return KeyEventResult.handled;
                        }
                        if (event is KeyDownEvent &&
                            isTvSelectKey(event.logicalKey)) {
                          widget.onOpenQuickSyncHud();
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      child: TextButton.icon(
                        focusNode: _syncQuickFocusNode,
                        onPressed: widget.onOpenQuickSyncHud,
                        icon: const Icon(
                          Icons.sync_rounded,
                          size: 16,
                          color: Color(0xFF00D4FF),
                        ),
                        label: const Text(
                          'Sync',
                          style: TextStyle(
                            color: Color(0xFF00D4FF),
                            fontSize: 12,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ),
                    Focus(
                      canRequestFocus: false,
                      onKeyEvent: (_, event) {
                        if (event is KeyDownEvent &&
                            event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                          _focusNodeSafely(_syncQuickFocusNode);
                          return KeyEventResult.handled;
                        }
                        return _handleVerticalKey(
                          event,
                          orderedNodes: allNodes,
                          index: 0,
                          onActivate: _aiBusy
                              ? null
                              : () async {
                                  await widget.player.refreshTracks();
                                  await widget.player.discoverExternalSubtitles(
                                    forceRefresh: true,
                                  );
                                },
                        );
                      },
                      child: TextButton.icon(
                        focusNode: _reloadFocusNode,
                        onPressed: _aiBusy
                            ? null
                            : () async {
                                await widget.player.refreshTracks();
                                await widget.player.discoverExternalSubtitles(
                                  forceRefresh: true,
                                );
                              },
                        icon: Icon(
                          Icons.refresh_rounded,
                          size: 16,
                          color: widget.accentCyan,
                        ),
                        label: Text(
                          'Reload',
                          style: TextStyle(
                            color: widget.accentCyan,
                            fontSize: 12,
                          ),
                        ),
                      ),
                    ),
                    const SizedBox(width: 4),
                    IconButton(
                      tooltip: 'Close',
                      onPressed: () => Navigator.of(context).pop(),
                      icon: const Icon(
                        Icons.close_rounded,
                        color: Colors.white70,
                        size: 20,
                      ),
                    ),
                  ],
                ),
                content: ConstrainedBox(
                  constraints: const BoxConstraints(
                    minWidth: 280,
                    maxWidth: 440,
                    maxHeight: 380,
                  ),
                  child: ListView(
                    controller: _scrollController,
                    shrinkWrap: true,
                    children: [
                      if (isLoadingSubs)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: widget.accentCyan,
                                ),
                              ),
                              const SizedBox(width: 8),
                              const Text(
                                'Searching subtitle sources...',
                                style: TextStyle(
                                  color: Colors.white70,
                                  fontSize: 12,
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_aiStatus != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 8),
                          child: Row(
                            children: [
                              SizedBox(
                                width: 14,
                                height: 14,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                  color: widget.accentCyan,
                                ),
                              ),
                              const SizedBox(width: 8),
                              Expanded(
                                child: Text(
                                  _aiStatus!,
                                  style: TextStyle(
                                    color: widget.accentCyan,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                              ),
                            ],
                          ),
                        ),
                      if (_aiError != null)
                        Container(
                          margin: const EdgeInsets.only(bottom: 8),
                          padding: const EdgeInsets.all(10),
                          decoration: BoxDecoration(
                            color: const Color(0x33FF5252),
                            borderRadius: BorderRadius.circular(8),
                            border: Border.all(
                              color: Colors.redAccent.withValues(alpha: 0.5),
                            ),
                          ),
                          child: Text(
                            _aiError!,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: 12,
                            ),
                          ),
                        ),
                      _StickyOptionTile(
                        focusNode: _nodeForKey('off'),
                        autofocus: offSelected,
                        title: 'Off',
                        selected: offSelected,
                        enabled: !_aiBusy,
                        onKeyEvent: (_, event) => _handleVerticalKey(
                          event,
                          orderedNodes: allNodes,
                          index: offIdx,
                          onActivate: _aiBusy ? null : activateOff,
                        ),
                        onActivate: activateOff,
                      ),
                      for (var i = 0; i < embedded.length; i++)
                        Builder(
                          builder: (_) {
                            final t = embedded[i];
                            final idx = embeddedBaseIdx + i;
                            final key = 'emb_${t.groupIndex}_${t.trackIndex}';
                            Future<void> activateEmb() async {
                              Navigator.pop(context);
                              widget.onSelectedExternalSubUrlChanged(null);
                              try {
                                await widget.player.selectSubtitleTrack(
                                  t.groupIndex,
                                  t.trackIndex,
                                );
                              } catch (e) {
                                debugPrint(
                                  '[PlayerScreen] selectSubtitleTrack error: $e',
                                );
                              }
                            }

                            return _StickyOptionTile(
                              focusNode: _nodeForKey(key),
                              autofocus: activeExtId == null && t.selected,
                              title: sanitizeFloxDisplayText(t.displayLabel),
                              subtitle: 'Embedded Track',
                              selected: activeExtId == null && t.selected,
                              enabled: !_aiBusy,
                              onKeyEvent: (_, event) => _handleVerticalKey(
                                event,
                                orderedNodes: allNodes,
                                index: idx,
                                onActivate: _aiBusy ? null : activateEmb,
                              ),
                              onActivate: activateEmb,
                            );
                          },
                        ),
                      for (var i = 0; i < externalOpts.length; i++)
                        Builder(
                          builder: (_) {
                            final opt = externalOpts[i];
                            final idx = externalBaseIdx + i;
                            final key = 'ext_${opt.id}';
                            Future<void> activateExt() async {
                              Navigator.pop(context);
                              widget.onSelectedExternalSubUrlChanged(opt.url);
                              try {
                                await widget.player
                                    .selectExternalSubtitleOption(
                                  opt,
                                  showToast: true,
                                );
                              } catch (e) {
                                debugPrint(
                                  '[PlayerScreen] selectExternalSubtitleOption error: $e',
                                );
                              }
                            }

                            return _StickyOptionTile(
                              focusNode: _nodeForKey(key),
                              autofocus: activeExtId == opt.id,
                              title: opt.label,
                              subtitle: opt.isAiGenerated
                                  ? 'Gemini AI Subtitles'
                                  : 'External (${opt.source})',
                              selected: activeExtId == opt.id,
                              enabled: !_aiBusy,
                              onKeyEvent: (_, event) => _handleVerticalKey(
                                event,
                                orderedNodes: allNodes,
                                index: idx,
                                onActivate: _aiBusy ? null : activateExt,
                              ),
                              onActivate: activateExt,
                            );
                          },
                        ),
                      const Divider(color: Colors.white12),
                      ValueListenableBuilder<Duration>(
                        valueListenable: widget.player.subtitleSyncOffset,
                        builder: (_, curOffset, __) {
                          final syncSteps = <(String, String, VoidCallback)>[
                            (
                              'sync_m5',
                              '-0.5s',
                              () => widget.onSetSubtitleSyncOffset(
                                    curOffset -
                                        const Duration(milliseconds: 500),
                                  ),
                            ),
                            (
                              'sync_m1',
                              '-0.1s',
                              () => widget.onSetSubtitleSyncOffset(
                                    curOffset -
                                        const Duration(milliseconds: 100),
                                  ),
                            ),
                            (
                              'sync_0',
                              'Reset (0.0s)',
                              () =>
                                  widget.onSetSubtitleSyncOffset(Duration.zero),
                            ),
                            (
                              'sync_p1',
                              '+0.1s',
                              () => widget.onSetSubtitleSyncOffset(
                                    curOffset +
                                        const Duration(milliseconds: 100),
                                  ),
                            ),
                            (
                              'sync_p5',
                              '+0.5s',
                              () => widget.onSetSubtitleSyncOffset(
                                    curOffset +
                                        const Duration(milliseconds: 500),
                                  ),
                            ),
                          ];
                          return Padding(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 6,
                              vertical: 6,
                            ),
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                Text(
                                  'Subtitle Delay / Sync: ${widget.formatSyncOffset(curOffset)}',
                                  style: const TextStyle(
                                    color: Colors.white70,
                                    fontSize: 12,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                const SizedBox(height: 6),
                                FittedBox(
                                  fit: BoxFit.scaleDown,
                                  alignment: Alignment.centerLeft,
                                  child: Row(
                                    mainAxisSize: MainAxisSize.min,
                                    children: [
                                      for (int i = 0;
                                          i < syncSteps.length;
                                          i++) ...[
                                        if (i > 0) const SizedBox(width: 6),
                                        _OsdChipButton(
                                          focusNode: syncNodes[i],
                                          label: syncSteps[i].$2,
                                          highlight: i == 2 &&
                                              curOffset != Duration.zero,
                                          onKeyEvent: (_, event) {
                                            if (event is! KeyDownEvent &&
                                                event is! KeyRepeatEvent) {
                                              return KeyEventResult.ignored;
                                            }
                                            final k = event.logicalKey;
                                            if (k ==
                                                LogicalKeyboardKey.arrowRight) {
                                              if (i + 1 < syncNodes.length) {
                                                _focusNodeSafely(
                                                  syncNodes[i + 1],
                                                );
                                              }
                                              return KeyEventResult.handled;
                                            }
                                            if (k ==
                                                LogicalKeyboardKey.arrowLeft) {
                                              if (i - 1 >= 0) {
                                                _focusNodeSafely(
                                                  syncNodes[i - 1],
                                                );
                                              }
                                              return KeyEventResult.handled;
                                            }
                                            if (k ==
                                                LogicalKeyboardKey.arrowUp) {
                                              if (syncRowIdx - 1 >= 0) {
                                                _focusNodeSafely(
                                                  allNodes[syncRowIdx - 1],
                                                );
                                              }
                                              return KeyEventResult.handled;
                                            }
                                            if (k ==
                                                LogicalKeyboardKey.arrowDown) {
                                              if (syncRowIdx + 1 <
                                                  allNodes.length) {
                                                _focusNodeSafely(
                                                  allNodes[syncRowIdx + 1],
                                                );
                                              }
                                              return KeyEventResult.handled;
                                            }
                                            if (event is KeyDownEvent &&
                                                isTvSelectKey(k)) {
                                              syncSteps[i].$3();
                                              return KeyEventResult.handled;
                                            }
                                            return KeyEventResult.ignored;
                                          },
                                          onPressed: syncSteps[i].$3,
                                        ),
                                      ],
                                    ],
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
                      ),
                      ListenableBuilder(
                        listenable: FloxExtendedSettingsStore.revision,
                        builder: (_, __) {
                          final isTop =
                              FloxExtendedSettingsStore.subtitlePosition !=
                                  'bottom';
                          final maxLines =
                              FloxExtendedSettingsStore.subtitleMaxLines == 1
                                  ? 1
                                  : 2;
                          void togglePos() {
                            FloxExtendedSettingsStore.subtitlePosition =
                                isTop ? 'bottom' : 'top';
                            FloxExtendedSettingsStore.notifyChanged();
                            FloxProfileStorage.saveExtendedSettings();
                          }

                          void toggleMaxLines() {
                            FloxExtendedSettingsStore.subtitleMaxLines =
                                maxLines == 1 ? 2 : 1;
                            FloxExtendedSettingsStore.notifyChanged();
                            FloxProfileStorage.saveExtendedSettings();
                          }

                          return Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _StickyOptionTile(
                                focusNode: _nodeForKey('sub_pos'),
                                leadingIcon: Icons.vertical_align_top_rounded,
                                title:
                                    'Position: ${isTop ? 'Top (Below Clock)' : 'Bottom'}',
                                subtitle: 'Press OK to switch Top / Bottom',
                                onKeyEvent: (_, event) => _handleVerticalKey(
                                  event,
                                  orderedNodes: allNodes,
                                  index: subPosIdx,
                                  onActivate: togglePos,
                                ),
                                onActivate: togglePos,
                              ),
                              _StickyOptionTile(
                                focusNode: _nodeForKey('sub_lines'),
                                leadingIcon: Icons.short_text_rounded,
                                title:
                                    'Max Lines: $maxLines ${maxLines == 1 ? 'Line' : 'Lines'}',
                                subtitle: 'Press OK to switch 1 / 2 lines',
                                onKeyEvent: (_, event) => _handleVerticalKey(
                                  event,
                                  orderedNodes: allNodes,
                                  index: subLinesIdx,
                                  onActivate: toggleMaxLines,
                                ),
                                onActivate: toggleMaxLines,
                              ),
                            ],
                          );
                        },
                      ),
                      const Divider(color: Colors.white12),
                      if (activeNonEnglish != null)
                        _StickyOptionTile(
                          focusNode: _nodeForKey('ai_translate'),
                          leadingIcon: Icons.translate_rounded,
                          title: 'Translate to English with AI',
                          subtitle:
                              'Translate ${activeNonEnglish.label} via Gemini',
                          enabled: !_aiBusy,
                          onKeyEvent: (_, event) => _handleVerticalKey(
                            event,
                            orderedNodes: allNodes,
                            index: aiTranslateIdx,
                            onActivate: _aiBusy
                                ? null
                                : () =>
                                    _runTranslateToEnglish(activeNonEnglish),
                          ),
                          onActivate: () =>
                              _runTranslateToEnglish(activeNonEnglish),
                        ),
                      _StickyOptionTile(
                        focusNode: _nodeForKey('ai_generate'),
                        leadingIcon: Icons.auto_awesome_rounded,
                        title: 'Generate AI English Subtitles',
                        subtitle: hasEnglish
                            ? 'Transcribe stream audio via Gemini AI'
                            : 'No English subtitles found • Generate from stream audio',
                        enabled: !_aiBusy,
                        onKeyEvent: (_, event) => _handleVerticalKey(
                          event,
                          orderedNodes: allNodes,
                          index: aiGenerateIdx,
                          onActivate: _aiBusy
                              ? null
                              : _runGenerateAiEnglishSubtitles,
                        ),
                        onActivate: _runGenerateAiEnglishSubtitles,
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ),
    );
  }
}

class _StickyOptionTile extends StatefulWidget {
  final FocusNode? focusNode;
  final bool autofocus;
  final IconData? leadingIcon;
  final String title;
  final String? subtitle;
  final bool selected;
  final bool enabled;
  final KeyEventResult Function(FocusNode, KeyEvent)? onKeyEvent;
  final VoidCallback onActivate;

  const _StickyOptionTile({
    this.focusNode,
    this.autofocus = false,
    this.leadingIcon,
    required this.title,
    this.subtitle,
    this.selected = false,
    this.enabled = true,
    this.onKeyEvent,
    required this.onActivate,
  });

  @override
  State<_StickyOptionTile> createState() => _StickyOptionTileState();
}

class _StickyOptionTileState extends State<_StickyOptionTile> {
  bool _focused = false;

  @override
  Widget build(BuildContext context) {
    return Focus(
      focusNode: widget.focusNode,
      autofocus: widget.autofocus,
      canRequestFocus: widget.enabled,
      onFocusChange: (f) {
        if (!mounted) return;
        setState(() => _focused = f);
        if (f) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !_focused) return;
            Scrollable.ensureVisible(
              context,
              alignment: 0.35,
              duration: const Duration(milliseconds: 90),
              curve: Curves.easeOut,
            );
          });
        }
      },
      onKeyEvent: (node, event) {
        final custom = widget.onKeyEvent?.call(node, event);
        if (custom == KeyEventResult.handled) {
          return KeyEventResult.handled;
        }
        if (widget.enabled &&
            event is KeyDownEvent &&
            isTvSelectKey(event.logicalKey)) {
          widget.onActivate();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: InkWell(
        onTap: widget.enabled ? widget.onActivate : null,
        borderRadius: BorderRadius.circular(10),
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 90),
          margin: const EdgeInsets.symmetric(vertical: 2),
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: _focused
                ? const Color(0xFF16344A)
                : widget.selected
                    ? const Color(0xFF132638)
                    : Colors.transparent,
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: _focused
                  ? const Color(0xFF00E5FF)
                  : Colors.transparent,
              width: 1.8,
            ),
          ),
          child: Row(
            children: [
              if (widget.leadingIcon != null) ...[
                Icon(
                  widget.leadingIcon,
                  size: 18,
                  color: const Color(0xFF00E5FF),
                ),
                const SizedBox(width: 10),
              ],
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      widget.title,
                      maxLines: 2,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: widget.enabled ? Colors.white : Colors.white54,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    if (widget.subtitle != null &&
                        widget.subtitle!.isNotEmpty) ...[
                      const SizedBox(height: 2),
                      Text(
                        widget.subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white54,
                          fontSize: 11,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (widget.selected) ...[
                const SizedBox(width: 8),
                const Icon(
                  Icons.check_rounded,
                  color: Color(0xFF00E5FF),
                  size: 18,
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }
}
