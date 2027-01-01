import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'flox_media_engine.dart';
import 'iptv_ingestion.dart';
import 'iptv_screen.dart';
import 'iptv_service.dart';
import 'player_screen.dart';
import 'profile_storage.dart';
import 'services/om_ai_global_controller.dart';
import 'services/om_ai_profile_memory.dart';
import 'services/sports_channel_matcher.dart';
import 'services/sports_service.dart';
import 'services/sports_stream_verifier.dart';
import 'tv_focus.dart';
import 'widgets/flox_channel_action_row.dart';
import 'widgets/flox_slanted_ui.dart';
import 'widgets/live_clock_widget.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';
import 'widgets/team_logo_widget.dart';

class SportsMatchDetailScreen extends StatefulWidget {
  final SportsFixture fixture;

  const SportsMatchDetailScreen({
    super.key,
    required this.fixture,
  });

  @override
  State<SportsMatchDetailScreen> createState() =>
      _SportsMatchDetailScreenState();
}

class _SportsMatchDetailScreenState extends State<SportsMatchDetailScreen>
    with WidgetsBindingObserver {
  static const Color _bg = Color(0xFF070A12);
  static const Color _frameBg = Color(0xFF0C1222);
  static const Color _accentCyan = Color(0xFF00D4FF);
  static const Color _accentPink = Color(0xFFFF4D8D);
  static const Color _accentGreen = Color(0xFF22C55E);
  static const String _previewOwnerId = 'sports_match_detail_preview';

  final FloxPlayerService _player = FloxPlayerService.instance;

  SportsMatchDetailData? _detail;
  bool _loadingDetails = true;

  bool _verifyingChannels = true;
  List<VerifiedIptvChannel> _verifiedChannels = const [];
  Set<String> _favoriteIds = const {};

  VerifiedIptvChannel? _activePreviewChannel;
  bool _previewMuted = false;
  bool _launchingFullscreen = false;
  bool _previewClosing = false;
  bool _isExiting = false;
  bool _appInBackground = false;
  bool _initialChannelFocused = false;
  bool _showOfflineChannels = false;
  int _rightFrameTab = 0; // 0 = Standings, 1 = Scores

  Timer? _countdownTimer;
  DateTime _now = DateTime.now();

  final FocusScopeNode _topHeaderScopeNode =
      FocusScopeNode(debugLabel: 'match_detail_top_header_scope');
  final FocusNode _backFocus = FocusNode(debugLabel: 'match_detail_back');
  final FocusNode _menuFocus = FocusNode(debugLabel: 'match_detail_menu');
  final FocusNode _omAiFocus = FocusNode(debugLabel: 'match_detail_om_ai');
  final FocusNode _recheckFocus = FocusNode(debugLabel: 'match_detail_recheck');
  final FocusNode _searchLiveFocus =
      FocusNode(debugLabel: 'match_detail_search_live');
  final FocusNode _firstChannelFocus =
      FocusNode(debugLabel: 'match_detail_first_channel');
  final FocusNode _muteFocus = FocusNode(debugLabel: 'match_detail_mute');
  final FocusNode _stopFocus = FocusNode(debugLabel: 'match_detail_stop');
  final FocusNode _fullscreenFocus =
      FocusNode(debugLabel: 'match_detail_fullscreen');
  final FocusNode _standingsTabFocus =
      FocusNode(debugLabel: 'match_detail_standings_tab');
  final FocusNode _scoresTabFocus =
      FocusNode(debugLabel: 'match_detail_scores_tab');
  final FocusNode _offlineToggleFocus =
      FocusNode(debugLabel: 'match_detail_offline_toggle');

  final List<FocusNode> _channelNodes = [];
  final List<FocusNode> _channelFavNodes = [];

  @override
  void initState() {
    super.initState();
    OmAiGlobalController.instance.enterSportsSurface();
    WidgetsBinding.instance.addObserver(this);
    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (_) {
      if (!mounted) return;
      setState(() => _now = DateTime.now());
    });
    FloxIptvDatabase.instance.revision.addListener(_onDbRevision);
    _player.videoSize.addListener(_onPreviewVideoSizeChanged);
    unawaited(_loadFavoriteIds());
    _loadDetailsAndVerifyChannels();
  }

  void _onPreviewVideoSizeChanged() {
    if (!mounted || _isExiting) return;
    final active = _activePreviewChannel;
    if (active == null) return;
    final sz = _player.videoSize.value;
    final w = sz.width.round();
    final h = sz.height.round();
    if (w <= 16 || h <= 9) return;
    SportsStreamVerifier.instance.recordPlaybackMetadata(
      url: active.channel.streamUrl,
      width: w,
      height: h,
    );
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    final bg = state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused ||
        state == AppLifecycleState.hidden;
    if (bg != _appInBackground && mounted) {
      setState(() => _appInBackground = bg);
    } else {
      _appInBackground = bg;
    }
  }

  @override
  void dispose() {
    OmAiGlobalController.instance.leaveSportsSurface();
    WidgetsBinding.instance.removeObserver(this);
    FloxIptvDatabase.instance.revision.removeListener(_onDbRevision);
    _player.videoSize.removeListener(_onPreviewVideoSizeChanged);
    _countdownTimer?.cancel();
    _previewClosing = true;
    if (!_launchingFullscreen && _player.isSessionActive) {
      unawaited(_player.safeStopAndRelease(ifOwnerId: _previewOwnerId));
    }
    _topHeaderScopeNode.dispose();
    _backFocus.dispose();
    _menuFocus.dispose();
    _omAiFocus.dispose();
    _recheckFocus.dispose();
    _searchLiveFocus.dispose();
    _firstChannelFocus.dispose();
    _muteFocus.dispose();
    _stopFocus.dispose();
    _fullscreenFocus.dispose();
    _standingsTabFocus.dispose();
    _scoresTabFocus.dispose();
    _offlineToggleFocus.dispose();
    for (final n in _channelNodes) {
      if (n != _firstChannelFocus) n.dispose();
    }
    _channelNodes.clear();
    for (final n in _channelFavNodes) {
      n.dispose();
    }
    _channelFavNodes.clear();
    super.dispose();
  }

  void _onDbRevision() {
    unawaited(_loadFavoriteIds());
  }

  Future<void> _loadFavoriteIds() async {
    final favs = await FloxIptvDatabase.instance.getFavoriteIds('live');
    if (!mounted) return;
    setState(() => _favoriteIds = favs);
  }

  Future<void> _toggleChannelFavorite(IptvChannelEntry ch) async {
    await FloxIptvDatabase.instance.toggleFavorite(
      itemId: ch.id,
      kind: 'live',
      name: ch.name,
      groupName: ch.group,
      logo: ch.backdropUrl,
    );
    await _loadFavoriteIds();
  }

  void _syncChannelFocusNodes(int count) {
    for (int i = 1; i < _channelNodes.length; i++) {
      _channelNodes[i].dispose();
    }
    _channelNodes.clear();
    for (final n in _channelFavNodes) {
      n.dispose();
    }
    _channelFavNodes.clear();
    if (count <= 0) return;
    _channelNodes.add(_firstChannelFocus);
    for (int i = 1; i < count; i++) {
      _channelNodes.add(FocusNode(debugLabel: 'match_detail_channel_$i'));
    }
    for (int i = 0; i < count; i++) {
      _channelFavNodes.add(FocusNode(debugLabel: 'match_detail_ch_fav_$i'));
    }
  }

  String _preferredGlobalSearchTerm() {
    final away = SportsChannelMatcher.buildTeamAliases(widget.fixture.awayTeam);
    final home = SportsChannelMatcher.buildTeamAliases(widget.fixture.homeTeam);
    final candidate = away.length > 1
        ? away.last
        : (home.length > 1 ? home.last : widget.fixture.league);
    return candidate.trim().isNotEmpty
        ? candidate.trim()
        : widget.fixture.sport;
  }

  Future<void> _openGlobalLiveSearch() async {
    if (_isExiting) return;
    _launchingFullscreen = true;
    await _stopPreview();
    if (!mounted) {
      _launchingFullscreen = false;
      return;
    }
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FloxIptvScreen(
          initialTabIndex: 0,
          initialSearch: _preferredGlobalSearchTerm(),
        ),
      ),
    );
    _launchingFullscreen = false;
    if (mounted && !_isExiting) {
      unawaited(_runChannelVerification());
    }
  }

  void _focusFirstChannelOrRecheck() {
    if (!mounted) return;
    if (_verifiedChannels.isNotEmpty &&
        _firstChannelFocus.context != null &&
        _firstChannelFocus.canRequestFocus) {
      _firstChannelFocus.requestFocus();
    } else if (_recheckFocus.context != null &&
        _recheckFocus.canRequestFocus) {
      _recheckFocus.requestFocus();
    }
  }

  Future<void> _loadDetailsAndVerifyChannels() async {
    setState(() {
      _loadingDetails = true;
      _verifyingChannels = true;
    });

    final detail =
        await FloxSportsService.instance.fetchMatchDetails(widget.fixture);
    if (!mounted) return;
    setState(() {
      _detail = detail;
      _loadingDetails = false;
    });

    await _runChannelVerification(
      extraNetworks: detail.broadcastNetworks,
    );
  }

  Future<void> _runChannelVerification({
    List<String> extraNetworks = const [],
    bool forceProbe = false,
  }) async {
    if (mounted) {
      setState(() => _verifyingChannels = true);
    }
    final verified =
        await FloxSportsService.instance.verifyLiveChannelsForFixture(
      widget.fixture,
      extraBroadcastNetworks: extraNetworks.isNotEmpty
          ? extraNetworks
          : (_detail?.broadcastNetworks ?? const []),
      forceProbe: forceProbe,
    );
    if (!mounted) return;
    _syncChannelFocusNodes(verified.length);
    setState(() {
      _verifiedChannels = verified;
      _verifyingChannels = false;
    });
    if (!_initialChannelFocused) {
      _initialChannelFocused = true;
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusFirstChannelOrRecheck();
      });
    }
    final topLive = verified.cast<VerifiedIptvChannel?>().firstWhere(
          (v) => v != null && v.isVerifiedLiveTier,
          orElse: () => null,
        );
    if (_activePreviewChannel == null &&
        topLive != null &&
        !_isExiting &&
        !_launchingFullscreen) {
      unawaited(_startPreview(topLive));
    }
  }

  Future<void> _startPreview(VerifiedIptvChannel item) async {
    if (_isExiting) return;
    final ch = item.channel;
    unawaited(FloxPlayerService.recordExitBreadcrumb('match_detail_preview_switch'));
    setState(() {
      _previewClosing = true;
      _activePreviewChannel = item;
    });
    await _player.safeStopAndRelease();
    if (!mounted || _isExiting) return;
    setState(() => _previewClosing = false);
    final auth = FloxIptvIngestionService.extractUrlAuthAndHeaders(
      ch.streamUrl,
      customHeader: ch.customHeader,
      useStreamHeaders: true,
    );
    final headers = FloxPlayerService.buildPlaybackHeaders(
      headers: auth.headers,
      customHeader: ch.customHeader,
    );
    await _player.openStream(
      rawUrl: ch.streamUrl,
      ownerId: _previewOwnerId,
      channelId: ch.id,
      isLive: true,
      profile: FloxPlaybackProfile.liveIptv,
      headers: headers,
      customHeader: ch.customHeader,
      autoPlay: true,
    );
    if (!mounted || _isExiting) return;
    await _player.setVolume(_previewMuted ? 0.0 : 1.0);
  }

  Future<void> _stopPreview() async {
    _player.cancelPendingOpens();
    if (mounted) {
      setState(() {
        _previewClosing = true;
        _activePreviewChannel = null;
      });
    } else {
      _previewClosing = true;
      _activePreviewChannel = null;
    }
    await _player.safeStopAndRelease(ifOwnerId: _previewOwnerId);
    if (mounted) {
      setState(() => _previewClosing = false);
    } else {
      _previewClosing = false;
    }
  }

  Future<void> _togglePreviewMute() async {
    final nextMuted = !_previewMuted;
    setState(() => _previewMuted = nextMuted);
    await _player.setVolume(nextMuted ? 0.0 : 1.0);
  }

  Future<void> _launchChannel(VerifiedIptvChannel item) async {
    final ch = item.channel;
    final entries = _verifiedChannels.map((e) => e.channel).toList();
    final queue = entries.map((e) => e.streamUrl).toList();
    final ids = entries.map((e) => e.id).toList();
    final titles = entries.map((e) => e.name).toList();
    final subs = _verifiedChannels
        .map((e) => e.epgProgramTitle.isNotEmpty
            ? e.epgProgramTitle
            : '${widget.fixture.awayTeam} vs ${widget.fixture.homeTeam}')
        .toList();
    final backupCandidate = _verifiedChannels
        .map((e) => e.channel)
        .cast<IptvChannelEntry?>()
        .firstWhere(
          (c) =>
              c != null &&
              c.id != ch.id &&
              c.streamUrl.trim() != ch.streamUrl.trim(),
          orElse: () => null,
        );
    final auth = FloxIptvIngestionService.extractUrlAuthAndHeaders(
      ch.streamUrl,
      customHeader: ch.customHeader,
      useStreamHeaders: true,
    );
    final playbackHeaders = FloxPlayerService.buildPlaybackHeaders(
      headers: auth.headers,
      customHeader: ch.customHeader,
    );
    final backupHeaders = backupCandidate != null
        ? FloxPlayerService.buildPlaybackHeaders(
            customHeader: backupCandidate.customHeader,
          )
        : const <String, String>{};

    if (_isExiting) return;
    unawaited(FloxPlayerService.recordExitBreadcrumb('match_detail_fullscreen_push'));
    _launchingFullscreen = true;
    await _stopPreview();
    if (!mounted) {
      _launchingFullscreen = false;
      return;
    }
    final fallbackKey = (_detail?.broadcastNetworks.isNotEmpty == true)
        ? _detail!.broadcastNetworks.first
        : (widget.fixture.broadcastNetworks.isNotEmpty
            ? widget.fixture.broadcastNetworks.first
            : widget.fixture.broadcastHint.split(RegExp(r'[,|/]+')).first);
    final resolvedBroadcasterKey = item.broadcasterKey.isNotEmpty
        ? item.broadcasterKey
        : SportsChannelMatcher.canonicalBroadcasterKey(fallbackKey);

    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (_) => FloxPlayerScreen(
          title: ch.name,
          subtitle: item.epgProgramTitle.isNotEmpty
              ? item.epgProgramTitle
              : '${widget.fixture.awayTeam} vs ${widget.fixture.homeTeam}',
          streamUrl: ch.streamUrl,
          isLive: true,
          mediaId: ch.id,
          mediaType: 'iptv',
          sources: queue,
          channelQueue: queue,
          channelIds: ids,
          channelTitles: titles,
          channelSubtitles: subs,
          customHeader: ch.customHeader,
          httpHeaders: playbackHeaders,
          fallbackStreamUrl: backupCandidate?.streamUrl,
          fallbackHttpHeaders: backupHeaders,
          iptvChannel: ch,
          channelEntries: entries,
          sportsBroadcasterKey: resolvedBroadcasterKey,
          sportsProviderName: item.displayProvider,
        ),
      ),
    );
    _launchingFullscreen = false;
    if (!mounted) return;
    await _stopPreview();
    await Future<void>.delayed(const Duration(milliseconds: 300));
    if (!mounted) return;
    // Refresh matching so any auto-learned or manually pinned Verified Match pops to #1.
    unawaited(_runChannelVerification());
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusFirstChannelOrRecheck();
    });
  }

  Future<void> _handleExit() async {
    if (_isExiting) return;
    _isExiting = true;
    unawaited(FloxPlayerService.recordExitBreadcrumb('match_detail_back'));
    _countdownTimer?.cancel();
    await _stopPreview();
    unawaited(FloxPlayerService.recordExitBreadcrumb('match_detail_back_done'));
    if (mounted && Navigator.of(context).canPop()) {
      Navigator.of(context).pop();
    }
  }

  Color _parseTeamColor(String hex, Color fallback) {
    final clean = hex.replaceAll('#', '').trim();
    if (clean.length == 6) {
      final val = int.tryParse('FF$clean', radix: 16);
      if (val != null) return Color(val);
    }
    return fallback;
  }

  String _formatTeamScore(
    String raw,
    String other, {
    required bool isCricket,
    bool forCard = false,
  }) {
    final s = raw.trim();
    final o = other.trim();
    final unstarted = s.isEmpty || s == '0';
    final otherHasInnings = o.isNotEmpty && o != '0';
    if (isCricket && unstarted && otherHasInnings) {
      return forCard ? 'Yet to bat' : '-';
    }
    return s.isEmpty ? (forCard ? '-' : '0') : s;
  }

  String _formatCountdownOrStatus() {
    final f = widget.fixture;
    if (f.isLive) return 'LIVE NOW';
    if (f.isFinal) return 'FINAL';
    if (f.kickoffMs <= 0) return f.periodClock;
    final kickoff = DateTime.fromMillisecondsSinceEpoch(f.kickoffMs).toLocal();
    final diff = kickoff.difference(_now);
    if (diff.isNegative || diff.inSeconds <= 0) return 'LIVE';
    if (diff.inSeconds <= 10) return 'STARTS IN ${diff.inSeconds}s';
    if (diff.inHours >= 24) {
      return '${diff.inDays}d ${diff.inHours % 24}h';
    }
    final hh = diff.inHours.toString().padLeft(2, '0');
    final mm = (diff.inMinutes % 60).toString().padLeft(2, '0');
    final ss = (diff.inSeconds % 60).toString().padLeft(2, '0');
    return '$hh:$mm:$ss';
  }

  String _formatResolutionBadge(Size sz) {
    final h = sz.height.round();
    final w = sz.width.round();
    if (w <= 16 || h <= 9) return '';
    if (h >= 2000 || w >= 3600) return '4K';
    if (h >= 1000) return '1080p';
    if (h >= 700) return '720p';
    if (h >= 540) return '576p';
    if (h >= 460) return '480p';
    return 'SD';
  }

  void _openMatchOmAiOverlay(SportsFixture f) {
    final networks = <String>{
      ...f.broadcastNetworks,
      ...?_detail?.broadcastNetworks,
    }.toList();
    final netTag = networks.isNotEmpty ? ' • ${networks.join(', ')}' : '';
    unawaited(
      showOmAiOverlay(
        context: context,
        currentScreenContext: OmAiScreenContext.sportsHub,
        routeLabel:
            'Match: ${f.awayTeam} vs ${f.homeTeam} (${f.league})$netTag',
        activeProfileId: FloxProfileStorage.activeProfileId,
        returnFocusNode: _omAiFocus,
        onAction: (action) {
          if (!mounted) return;
          if (action.kind == OmAiAction.kindBestStream) {
            final topLive = _verifiedChannels.cast<VerifiedIptvChannel?>().firstWhere(
                  (v) => v != null && v.isVerifiedLiveTier,
                  orElse: () => null,
                );
            if (topLive != null) {
              unawaited(_startPreview(topLive));
            }
          }
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final f = widget.fixture;
    final awayColor = _parseTeamColor(f.awayColor, _accentCyan);
    final homeColor = _parseTeamColor(f.homeColor, _accentPink);
    final awayAltColor = _parseTeamColor(f.awayAlternateColor, awayColor);
    final homeAltColor = _parseTeamColor(f.homeAlternateColor, homeColor);
    final networks = <String>{
      ...f.broadcastNetworks,
      ...?_detail?.broadcastNetworks,
    }.toList();

    return PopScope(
      canPop: false,
      onPopInvokedWithResult: (didPop, _) {
        if (didPop) {
          if (!_isExiting) {
            unawaited(_stopPreview());
          }
          return;
        }
        unawaited(_handleExit());
      },
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
            unawaited(_handleExit());
            return KeyEventResult.handled;
          }
          if (event is KeyDownEvent &&
              event.logicalKey == LogicalKeyboardKey.contextMenu) {
            _openMatchOmAiOverlay(f);
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        },
        child: Scaffold(
          backgroundColor: _bg,
          body: SafeArea(
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: Column(
                children: [
                  _buildTopHeader(f),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.fromLTRB(16, 4, 16, 14),
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          // LEFT COLUMN: Top-Left Match Banner + Bottom-Left Verified IPTV Channels
                          Expanded(
                            flex: 11,
                            child: Column(
                              children: [
                                Expanded(
                                  flex: 4,
                                  child: _buildMatchBannerFrame(
                                    f: f,
                                    awayColor: awayColor,
                                    homeColor: homeColor,
                                    awayAltColor: awayAltColor,
                                    homeAltColor: homeAltColor,
                                    networks: networks,
                                  ),
                                ),
                                const SizedBox(height: 12),
                                Expanded(
                                  flex: 6,
                                  child: _buildVerifiedChannelsFrame(),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 12),
                          // RIGHT COLUMN: Top-Right Live Preview + Bottom-Right Standings & Scores
                          Expanded(
                            flex: 13,
                            child: Column(
                              children: [
                                Expanded(
                                  flex: 5,
                                  child: _buildPreviewPlayerFrame(),
                                ),
                                const SizedBox(height: 12),
                                Expanded(
                                  flex: 5,
                                  child: _buildStandingsScoresFrame(),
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
        ),
      ),
    );
  }

  Widget _buildTopHeader(SportsFixture f) {
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 10, 16, 8),
      child: FocusScope(
        node: _topHeaderScopeNode,
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: Focus(
            canRequestFocus: false,
            onKeyEvent: (_, event) {
              if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                  event.logicalKey == LogicalKeyboardKey.arrowUp) {
                // Clamp strictly on top header bar — never lose cursor.
                return KeyEventResult.handled;
              }
              return KeyEventResult.ignored;
            },
            child: Row(
              children: [
                FloxInnerBackHomeHeader(
                  backFocusNode: _backFocus,
                  homeFocusNode: _menuFocus,
                  onBack: () => unawaited(_handleExit()),
                  onMoveLeft: () {},
                  onMoveDown: _focusFirstChannelOrRecheck,
                  onMoveRight: () {
                    if (_omAiFocus.context != null &&
                        _omAiFocus.canRequestFocus) {
                      _omAiFocus.requestFocus();
                    }
                  },
                ),
                const SizedBox(width: 14),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        '${f.awayTeam} vs ${f.homeTeam}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 16.5,
                          fontWeight: FontWeight.w900,
                        ),
                      ),
                      Text(
                        '${f.sport}  •  ${f.league}',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: _accentCyan.withValues(alpha: 0.85),
                          fontSize: 11.5,
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(width: 12),
                OmAiOrbPillButton(
                  focusNode: _omAiFocus,
                  height: 34,
                  onTap: () => _openMatchOmAiOverlay(f),
                  onMoveUp: () {},
                  onMoveLeft: () {
                    if (_menuFocus.context != null &&
                        _menuFocus.canRequestFocus) {
                      _menuFocus.requestFocus();
                    } else if (_backFocus.context != null &&
                        _backFocus.canRequestFocus) {
                      _backFocus.requestFocus();
                    }
                  },
                  onMoveRight: () {},
                  onMoveDown: _focusFirstChannelOrRecheck,
                ),
                const SizedBox(width: 10),
                const LiveClockWidget(compact: true),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildFrameShell({
    required Widget child,
    Color? borderColor,
    EdgeInsets padding = const EdgeInsets.all(14),
  }) {
    return Container(
      padding: padding,
      decoration: BoxDecoration(
        color: _frameBg,
        borderRadius: BorderRadius.circular(14),
        border: Border.all(
          color: borderColor ?? Colors.white.withValues(alpha: 0.10),
          width: 1.2,
        ),
      ),
      child: child,
    );
  }

  Widget _buildMatchBannerFrame({
    required SportsFixture f,
    required Color awayColor,
    required Color homeColor,
    required Color awayAltColor,
    required Color homeAltColor,
    required List<String> networks,
  }) {
    final statusText = _formatCountdownOrStatus();
    final isLive = f.isLive;
    final statusColor = isLive
        ? _accentPink
        : (f.isFinal ? Colors.white54 : _accentCyan);
    final awayBadge = (_detail?.resolvedAwayBadge.isNotEmpty == true)
        ? _detail!.resolvedAwayBadge
        : f.awayBadge;
    final homeBadge = (_detail?.resolvedHomeBadge.isNotEmpty == true)
        ? _detail!.resolvedHomeBadge
        : f.homeBadge;
    final venue = (_detail?.venue.isNotEmpty == true) ? _detail!.venue : f.venue;
    final subStatus = (_detail?.statusDetail.isNotEmpty == true)
        ? _detail!.statusDetail
        : f.periodClock;
    final showScores = isLive || f.isFinal;

    return _buildFrameShell(
      borderColor: awayColor.withValues(alpha: 0.28),
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [
          // Top row: Tournament + LIVE NOW/Status badge
          Row(
            children: [
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.white.withValues(alpha: 0.08),
                  borderRadius: BorderRadius.circular(6),
                ),
                child: Text(
                  f.league.toUpperCase(),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: _accentCyan.withValues(alpha: 0.92),
                    fontSize: 10.5,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              if (venue.isNotEmpty)
                Expanded(
                  child: Text(
                    venue,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 11,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                )
              else
                const Spacer(),
              const SizedBox(width: 8),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 3),
                decoration: BoxDecoration(
                  color: statusColor.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                  border: Border.all(color: statusColor.withValues(alpha: 0.7)),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (isLive) ...[
                      Container(
                        width: 6,
                        height: 6,
                        decoration: const BoxDecoration(
                          color: _accentPink,
                          shape: BoxShape.circle,
                        ),
                      ),
                      const SizedBox(width: 5),
                    ],
                    Text(
                      statusText,
                      style: TextStyle(
                        color: statusColor,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),

          // Center row: AWAY vs HOME crests + score pill
          Row(
            children: [
              Expanded(
                child: _buildBannerTeam(
                  teamName: f.awayTeam,
                  logoUrl: awayBadge,
                  role: 'AWAY',
                  accent: awayColor,
                  altAccent: awayAltColor,
                ),
              ),
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 10),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(
                          horizontal: 12, vertical: 6),
                      decoration: BoxDecoration(
                        color: Colors.black.withValues(alpha: 0.45),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: Colors.white.withValues(alpha: 0.14),
                        ),
                      ),
                      child: Text(
                        showScores
                            ? '${_formatTeamScore(f.awayScore, f.homeScore, isCricket: f.sport.toLowerCase() == 'cricket')}  -  ${_formatTeamScore(f.homeScore, f.awayScore, isCricket: f.sport.toLowerCase() == 'cricket')}'
                            : 'VS',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 17,
                          fontWeight: FontWeight.w900,
                          letterSpacing: 0.8,
                        ),
                      ),
                    ),
                    if (subStatus.isNotEmpty) ...[
                      const SizedBox(height: 4),
                      ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 130),
                        child: Text(
                          subStatus,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          textAlign: TextAlign.center,
                          style: TextStyle(
                            color: _accentCyan.withValues(alpha: 0.88),
                            fontSize: 10.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              Expanded(
                child: _buildBannerTeam(
                  teamName: f.homeTeam,
                  logoUrl: homeBadge,
                  role: 'HOME',
                  accent: homeColor,
                  altAccent: homeAltColor,
                ),
              ),
            ],
          ),

          // Bottom row: Broadcaster network chips
          if (networks.isNotEmpty)
            SizedBox(
              height: 26,
              child: ListView.separated(
                scrollDirection: Axis.horizontal,
                itemCount: networks.length,
                separatorBuilder: (_, _) => const SizedBox(width: 6),
                itemBuilder: (_, idx) => BroadcasterLogoBadge(
                  network: networks[idx],
                  compact: true,
                ),
              ),
            )
          else
            const SizedBox(height: 4),
        ],
      ),
    );
  }

  Widget _buildBannerTeam({
    required String teamName,
    required String logoUrl,
    required String role,
    required Color accent,
    required Color altAccent,
  }) {
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        TeamLogoWidget(
          logoUrl: logoUrl,
          teamName: teamName,
          accentColor: accent,
          alternateColor: altAccent,
          size: 52,
          padding: 5,
        ),
        const SizedBox(height: 6),
        Text(
          teamName,
          maxLines: 1,
          overflow: TextOverflow.ellipsis,
          textAlign: TextAlign.center,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 12.5,
            fontWeight: FontWeight.w800,
          ),
        ),
        Text(
          role,
          style: TextStyle(
            color: accent.withValues(alpha: 0.85),
            fontSize: 9.5,
            fontWeight: FontWeight.w900,
            letterSpacing: 0.8,
          ),
        ),
      ],
    );
  }

  Widget _buildVerifiedChannelsFrame() {
    return _buildFrameShell(
      padding: const EdgeInsets.fromLTRB(14, 12, 14, 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.verified_rounded,
                  color: _accentGreen, size: 17),
              const SizedBox(width: 7),
              const Expanded(
                child: Text(
                  'VERIFIED LIVE IPTV CHANNELS',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.6,
                  ),
                ),
              ),
              Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 7, vertical: 2),
                decoration: BoxDecoration(
                  color: _accentGreen.withValues(alpha: 0.18),
                  borderRadius: BorderRadius.circular(999),
                ),
                child: Text(
                  '${_verifiedChannels.length}',
                  style: const TextStyle(
                    color: _accentGreen,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
              const SizedBox(width: 8),
              FloxTvFocusable(
                focusNode: _recheckFocus,
                onTap: () => unawaited(_runChannelVerification(forceProbe: true)),
                onKeyEvent: (_, event) {
                  if (event is KeyDownEvent) {
                    if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
                        _backFocus.canRequestFocus) {
                      _backFocus.requestFocus();
                      return KeyEventResult.handled;
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                      if (_verifiedChannels.isNotEmpty &&
                          _firstChannelFocus.canRequestFocus) {
                        _firstChannelFocus.requestFocus();
                        return KeyEventResult.handled;
                      }
                      if (_verifiedChannels.isEmpty &&
                          _searchLiveFocus.context != null &&
                          _searchLiveFocus.canRequestFocus) {
                        _searchLiveFocus.requestFocus();
                        return KeyEventResult.handled;
                      }
                    }
                    if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                      if (_activePreviewChannel != null &&
                          _fullscreenFocus.canRequestFocus) {
                        _fullscreenFocus.requestFocus();
                        return KeyEventResult.handled;
                      }
                      if (_standingsTabFocus.canRequestFocus) {
                        _standingsTabFocus.requestFocus();
                        return KeyEventResult.handled;
                      }
                    }
                  }
                  return KeyEventResult.ignored;
                },
                borderRadius: BorderRadius.circular(8),
                padding:
                    const EdgeInsets.symmetric(horizontal: 9, vertical: 5),
                idleFillColor: Colors.white.withValues(alpha: 0.06),
                focusBorderColor: _accentCyan,
                child: const Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(Icons.refresh_rounded,
                        color: Colors.white70, size: 14),
                    SizedBox(width: 4),
                    Text(
                      'Re-check',
                      style: TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ],
          ),
          const SizedBox(height: 10),
          Expanded(
            child: _verifyingChannels
                ? const Center(
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        SizedBox(
                          width: 24,
                          height: 24,
                          child: CircularProgressIndicator(
                            strokeWidth: 2.5,
                            color: _accentCyan,
                          ),
                        ),
                        SizedBox(height: 10),
                        Text(
                          'Probing live IPTV & EPG channels...',
                          style: TextStyle(
                            color: Colors.white70,
                            fontSize: 12.5,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  )
                : _verifiedChannels.isEmpty
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Text(
                              'No live IPTV feeds matched this fixture yet.\nTry Re-check or search across all live channels.',
                              textAlign: TextAlign.center,
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.65),
                                fontSize: 12.5,
                              ),
                            ),
                            const SizedBox(height: 12),
                            FloxTvFocusable(
                              focusNode: _searchLiveFocus,
                              onTap: () => unawaited(_openGlobalLiveSearch()),
                              onKeyEvent: (_, event) {
                                if (event is KeyDownEvent &&
                                    event.logicalKey ==
                                        LogicalKeyboardKey.arrowUp &&
                                    _recheckFocus.canRequestFocus) {
                                  _recheckFocus.requestFocus();
                                  return KeyEventResult.handled;
                                }
                                return KeyEventResult.ignored;
                              },
                              borderRadius: BorderRadius.circular(9),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 8,
                              ),
                              idleFillColor:
                                  _accentCyan.withValues(alpha: 0.14),
                              idleBorderColor:
                                  _accentCyan.withValues(alpha: 0.55),
                              focusFillColor: const Color(0xFF152238),
                              focusBorderColor: _accentCyan,
                              child: const Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  Icon(
                                    Icons.search_rounded,
                                    color: _accentCyan,
                                    size: 16,
                                  ),
                                  SizedBox(width: 6),
                                  Text(
                                    'Search Live Channels',
                                    style: TextStyle(
                                      color: Colors.white,
                                      fontSize: 12,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      )
                    : _buildCategorizedChannelList(),
          ),
        ],
      ),
    );
  }

  Widget _buildCategorizedChannelList() {
    final liveItems = <({int index, VerifiedIptvChannel item})>[];
    final offlineItems = <({int index, VerifiedIptvChannel item})>[];
    for (int i = 0; i < _verifiedChannels.length; i++) {
      final item = _verifiedChannels[i];
      if (item.isVerifiedLiveTier) {
        liveItems.add((index: i, item: item));
      } else {
        offlineItems.add((index: i, item: item));
      }
    }

    final rankMap = FloxSportsService.providerPriorityRankMap();

    int compareEntries(
      ({int index, VerifiedIptvChannel item}) a,
      ({int index, VerifiedIptvChannel item}) b,
    ) {
      final ai = a.item;
      final bi = b.item;
      final pinCmp =
          (bi.isVerifiedMatch ? 1 : 0).compareTo(ai.isVerifiedMatch ? 1 : 0);
      if (pinCmp != 0) return pinCmp;
      final aProv =
          ai.providerName.isNotEmpty ? ai.providerName : ai.channel.sourceName;
      final bProv =
          bi.providerName.isNotEmpty ? bi.providerName : bi.channel.sourceName;
      final provCmp =
          FloxSportsService.providerPriorityRank(aProv, rankMap: rankMap)
              .compareTo(
        FloxSportsService.providerPriorityRank(bProv, rankMap: rankMap),
      );
      if (provCmp != 0) return provCmp;
      final resCmp = bi.resolutionRank.compareTo(ai.resolutionRank);
      if (resCmp != 0) return resCmp;
      final bitCmp = bi.bitrateBps.compareTo(ai.bitrateBps);
      if (bitCmp != 0) return bitCmp;
      if (ai.latencyMs > 0 && bi.latencyMs > 0) {
        final latCmp = ai.latencyMs.compareTo(bi.latencyMs);
        if (latCmp != 0) return latCmp;
      } else if (ai.latencyMs > 0 || bi.latencyMs > 0) {
        return ai.latencyMs > 0 ? -1 : 1;
      }
      return bi.score.compareTo(ai.score);
    }

    List<Widget> buildGroupedSection(
      List<({int index, VerifiedIptvChannel item})> items, {
      required bool allowFirstRowFocus,
      required bool dimmed,
      VoidCallback? onArrowUpFromFirst,
      VoidCallback? onArrowDownFromLast,
    }) {
      final grouped = <String,
          ({
            String label,
            List<({int index, VerifiedIptvChannel item})> entries,
          })>{};
      for (final entry in items) {
        final ch = entry.item.channel;
        final cleaned = cleanChannelDisplayName(
          ch.name,
          group: ch.group,
          sourceName: ch.sourceName,
        );
        final label = cleaned.isNotEmpty ? cleaned : ch.name.trim();
        final key = label.toLowerCase();
        final bucket = grouped.putIfAbsent(
          key,
          () => (
            label: label,
            entries: <({int index, VerifiedIptvChannel item})>[],
          ),
        );
        bucket.entries.add(entry);
      }

      final groups = grouped.values.toList();
      for (final g in groups) {
        g.entries.sort(compareEntries);
      }
      groups.sort((ga, gb) => compareEntries(ga.entries.first, gb.entries.first));

      final sectionWidgets = <Widget>[];
      int totalEntries = 0;
      for (final g in groups) {
        totalEntries += g.entries.length;
      }
      int renderedCount = 0;
      for (final g in groups) {
        if (g.entries.length > 1) {
          final distinctProviders = <String>{
            for (final e in g.entries) e.item.displayProvider.toLowerCase(),
          }.length;
          sectionWidgets.add(
            Padding(
              padding: const EdgeInsets.fromLTRB(4, 4, 4, 5),
              child: Row(
                children: [
                  const Icon(
                    Icons.layers_rounded,
                    size: 13,
                    color: _accentCyan,
                  ),
                  const SizedBox(width: 6),
                  Expanded(
                    child: Text(
                      g.label,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: const TextStyle(
                        color: Colors.white70,
                        fontSize: 11,
                        fontWeight: FontWeight.w800,
                        letterSpacing: 0.2,
                      ),
                    ),
                  ),
                  Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 6,
                      vertical: 2,
                    ),
                    decoration: BoxDecoration(
                      color: _accentCyan.withValues(alpha: 0.14),
                      borderRadius: BorderRadius.circular(5),
                    ),
                    child: Text(
                      distinctProviders > 1
                          ? '$distinctProviders providers • ${g.entries.length} feeds'
                          : '${g.entries.length} feeds',
                      style: const TextStyle(
                        color: _accentCyan,
                        fontSize: 9.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
          );
        }
        for (final entry in g.entries) {
          renderedCount++;
          final isSectionFirst = renderedCount == 1;
          final isSectionLast = renderedCount == totalEntries;
          final isFirst = allowFirstRowFocus && isSectionFirst;
          final row = _buildChannelRowItem(
            entry.index,
            entry.item,
            isFirstRow: isFirst,
            displayTitle: g.label,
            onArrowUpOverride: isSectionFirst ? onArrowUpFromFirst : null,
            onArrowDownOverride: isSectionLast ? onArrowDownFromLast : null,
          );
          sectionWidgets.add(
            Padding(
              padding: const EdgeInsets.only(bottom: 7),
              child: dimmed ? Opacity(opacity: 0.62, child: row) : row,
            ),
          );
        }
      }
      return sectionWidgets;
    }

    int? findEdgeChannelIndex(
      List<({int index, VerifiedIptvChannel item})> items, {
      required bool wantLast,
    }) {
      if (items.isEmpty) return null;
      final grouped = <String, List<({int index, VerifiedIptvChannel item})>>{};
      for (final entry in items) {
        final ch = entry.item.channel;
        final cleaned = cleanChannelDisplayName(
          ch.name,
          group: ch.group,
          sourceName: ch.sourceName,
        );
        final key = (cleaned.isNotEmpty ? cleaned : ch.name.trim()).toLowerCase();
        grouped.putIfAbsent(key, () => []).add(entry);
      }
      final groups = grouped.values.toList();
      for (final g in groups) {
        g.sort(compareEntries);
      }
      groups.sort((ga, gb) => compareEntries(ga.first, gb.first));
      return wantLast ? groups.last.last.index : groups.first.first.index;
    }

    final lastLiveIdx = findEdgeChannelIndex(liveItems, wantLast: true);
    final firstOfflineIdx = findEdgeChannelIndex(offlineItems, wantLast: false);

    void focusNodeWithScroll(FocusNode? target) {
      if (!mounted || target == null) return;
      if (target.context != null && target.canRequestFocus) {
        target.requestFocus();
        Scrollable.ensureVisible(
          target.context!,
          alignment: 0.35,
          duration: const Duration(milliseconds: 110),
          curve: Curves.easeOut,
        );
      }
    }

    final children = <Widget>[];
    if (liveItems.isEmpty) {
      children.add(
        Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          margin: const EdgeInsets.only(bottom: 8),
          decoration: BoxDecoration(
            color: Colors.amber.withValues(alpha: 0.1),
            borderRadius: BorderRadius.circular(9),
            border: Border.all(color: Colors.amber.withValues(alpha: 0.35)),
          ),
          child: const Text(
            'No live-verified feeds responded right now. Expand Offline / Unavailable below or tap Re-check.',
            style: TextStyle(color: Colors.amberAccent, fontSize: 11.5),
          ),
        ),
      );
    } else {
      children.addAll(
        buildGroupedSection(
          liveItems,
          allowFirstRowFocus: true,
          dimmed: false,
          onArrowDownFromLast: offlineItems.isNotEmpty
              ? () => focusNodeWithScroll(_offlineToggleFocus)
              : null,
        ),
      );
    }

    if (offlineItems.isNotEmpty) {
      children.add(
        Padding(
          padding: const EdgeInsets.only(top: 4, bottom: 6),
          child: FloxTvFocusable(
            focusNode: _offlineToggleFocus,
            onTap: () =>
                setState(() => _showOfflineChannels = !_showOfflineChannels),
            onKeyEvent: (_, event) {
              if (event is! KeyDownEvent) return KeyEventResult.ignored;
              final key = event.logicalKey;
              if (key == LogicalKeyboardKey.select ||
                  key == LogicalKeyboardKey.enter ||
                  key == LogicalKeyboardKey.gameButtonA ||
                  isTvSelectKey(key)) {
                setState(() => _showOfflineChannels = !_showOfflineChannels);
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowUp) {
                if (lastLiveIdx != null && lastLiveIdx < _channelNodes.length) {
                  focusNodeWithScroll(_channelNodes[lastLiveIdx]);
                } else {
                  focusNodeWithScroll(_recheckFocus);
                }
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowDown) {
                if (_showOfflineChannels &&
                    firstOfflineIdx != null &&
                    firstOfflineIdx < _channelNodes.length) {
                  focusNodeWithScroll(_channelNodes[firstOfflineIdx]);
                  return KeyEventResult.handled;
                }
                return KeyEventResult.handled;
              }
              if (key == LogicalKeyboardKey.arrowRight) {
                if (_activePreviewChannel != null &&
                    _fullscreenFocus.context != null &&
                    _fullscreenFocus.canRequestFocus) {
                  _fullscreenFocus.requestFocus();
                  return KeyEventResult.handled;
                }
                if (_standingsTabFocus.context != null &&
                    _standingsTabFocus.canRequestFocus) {
                  _standingsTabFocus.requestFocus();
                  return KeyEventResult.handled;
                }
              }
              return KeyEventResult.ignored;
            },
            borderRadius: BorderRadius.circular(8),
            padding: EdgeInsets.zero,
            idleFillColor: Colors.white.withValues(alpha: 0.04),
            idleBorderColor: Colors.white.withValues(alpha: 0.12),
            builder: (context, focused) {
              final fg = focused ? kFloxTvInvertedText : Colors.white70;
              return Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 10, vertical: 8),
                decoration: BoxDecoration(
                  gradient: focused ? kTvFocusGradient : null,
                  color: focused ? kFloxTvFocusFill : Colors.white.withValues(alpha: 0.04),
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: focused
                        ? _accentCyan
                        : Colors.white.withValues(alpha: 0.12),
                    width: focused ? 2.0 : 1.0,
                  ),
                  boxShadow: focused ? kFloxTvDoubleRingShadows : null,
                ),
                child: Row(
                  children: [
                    Text(
                      _showOfflineChannels ? '▾' : '▸',
                      style: TextStyle(
                        color: fg,
                        fontSize: 13,
                        fontWeight: FontWeight.w900,
                      ),
                    ),
                    const SizedBox(width: 7),
                    Expanded(
                      child: Text(
                        'Offline / Unavailable (${offlineItems.length})',
                        style: TextStyle(
                          color: fg,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Text(
                      _showOfflineChannels ? 'Hide' : 'Show',
                      style: TextStyle(
                        color: fg,
                        fontSize: 10.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      );
      if (_showOfflineChannels) {
        children.addAll(
          buildGroupedSection(
            offlineItems,
            allowFirstRowFocus: false,
            dimmed: true,
            onArrowUpFromFirst: () => focusNodeWithScroll(_offlineToggleFocus),
          ),
        );
      }
    }

    return ListView(children: children);
  }

  Widget _buildChannelRowItem(
    int idx,
    VerifiedIptvChannel item, {
    required bool isFirstRow,
    String? displayTitle,
    VoidCallback? onArrowUpOverride,
    VoidCallback? onArrowDownOverride,
  }) {
    final ch = item.channel;
    final resolvedTitle = (displayTitle != null && displayTitle.isNotEmpty)
        ? displayTitle
        : cleanChannelDisplayName(
            ch.name,
            group: ch.group,
            sourceName: ch.sourceName,
          );
    final isPrimary = FloxSportsService.isPrimaryProvider(
      item.providerName.isNotEmpty ? item.providerName : ch.sourceName,
    );
    final isPreviewing = _activePreviewChannel != null &&
        (_activePreviewChannel!.channel.id == ch.id ||
            (_activePreviewChannel!.channel.streamUrl.isNotEmpty &&
                _activePreviewChannel!.channel.streamUrl == ch.streamUrl));
    final isFavorite = _favoriteIds.contains(ch.id);
    final node = idx < _channelNodes.length ? _channelNodes[idx] : null;
    final favNode = idx < _channelFavNodes.length ? _channelFavNodes[idx] : null;
    final qualLabel = item.effectiveQualityLabel;
    final bitLabel = item.bitrateLabel;

    return Row(
      children: [
        Expanded(
          child: FloxTvFocusable(
            focusNode: node,
            onTap: () => unawaited(_startPreview(item)),
            onKeyEvent: (_, event) {
              if (event is KeyDownEvent) {
                if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                  if (onArrowUpOverride != null) {
                    onArrowUpOverride();
                    return KeyEventResult.handled;
                  }
                  if (isFirstRow &&
                      _recheckFocus.context != null &&
                      _recheckFocus.canRequestFocus) {
                    _recheckFocus.requestFocus();
                    return KeyEventResult.handled;
                  }
                }
                if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
                    onArrowDownOverride != null) {
                  onArrowDownOverride();
                  return KeyEventResult.handled;
                }
                if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                  if (favNode != null &&
                      favNode.context != null &&
                      favNode.canRequestFocus) {
                    favNode.requestFocus();
                    return KeyEventResult.handled;
                  }
                }
              }
              return KeyEventResult.ignored;
            },
            borderRadius: BorderRadius.circular(10),
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 9),
            idleFillColor: isPreviewing
                ? _accentCyan.withValues(alpha: 0.14)
                : Colors.white.withValues(alpha: 0.04),
            idleBorderColor: isPreviewing
                ? _accentCyan.withValues(alpha: 0.85)
                : Colors.white.withValues(alpha: 0.08),
            focusFillColor: const Color(0xFF152238),
            focusBorderColor: _accentCyan,
            child: Row(
              children: [
                _buildChannelAvatar(ch),
                const SizedBox(width: 10),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        resolvedTitle.isNotEmpty ? resolvedTitle : ch.name,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: 13,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                      const SizedBox(height: 3),
                      ExcludeFocus(
                        child: SingleChildScrollView(
                          scrollDirection: Axis.horizontal,
                          physics: const ClampingScrollPhysics(),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            crossAxisAlignment: CrossAxisAlignment.center,
                            children: [
                              if (item.isVerifiedLiveTier)
                                _statusPill(
                                  dotColor: isPreviewing
                                      ? _accentCyan
                                      : _accentGreen,
                                  label: isPreviewing ? 'Previewing' : 'Live',
                                  bgColor: (isPreviewing
                                          ? _accentCyan
                                          : _accentGreen)
                                      .withValues(alpha: 0.18),
                                  fgColor: isPreviewing
                                      ? _accentCyan
                                      : _accentGreen,
                                )
                              else
                                _statusPill(
                                  label: 'Offline',
                                  bgColor:
                                      Colors.redAccent.withValues(alpha: 0.18),
                                  fgColor: Colors.redAccent,
                                ),
                              if (item.isVerifiedMatch) ...[
                                const SizedBox(width: 4),
                                _statusPill(
                                  icon: Icons.verified_rounded,
                                  label: 'Pinned',
                                  bgColor: _accentCyan.withValues(alpha: 0.20),
                                  fgColor: _accentCyan,
                                ),
                              ],
                              if (qualLabel.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                _statusPill(
                                  label: qualLabel,
                                  bgColor: (qualLabel == '4K'
                                          ? const Color(0xFFF59E0B)
                                          : _accentCyan)
                                      .withValues(alpha: 0.20),
                                  fgColor: qualLabel == '4K'
                                      ? const Color(0xFFFBBF24)
                                      : _accentCyan,
                                ),
                              ],
                              if (bitLabel.isNotEmpty) ...[
                                const SizedBox(width: 4),
                                _statusPill(
                                  label: bitLabel,
                                  bgColor: Colors.white.withValues(alpha: 0.10),
                                  fgColor: Colors.white.withValues(alpha: 0.90),
                                ),
                              ],
                              const SizedBox(width: 4),
                              _statusPill(
                                icon: isPrimary ? Icons.push_pin_rounded : null,
                                label: item.displayProvider,
                                bgColor: isPrimary
                                    ? _accentCyan.withValues(alpha: 0.22)
                                    : const Color(0xFF38BDF8)
                                        .withValues(alpha: 0.14),
                                fgColor: isPrimary
                                    ? _accentCyan
                                    : Colors.white.withValues(alpha: 0.90),
                              ),
                              if (item.latencyMs > 0) ...[
                                const SizedBox(width: 4),
                                _statusPill(
                                  label: '${item.latencyMs}ms',
                                  bgColor: (item.latencyMs < 500
                                          ? _accentGreen
                                          : (item.latencyMs <= 1200
                                              ? const Color(0xFFF59E0B)
                                              : const Color(0xFFEF4444)))
                                      .withValues(alpha: 0.18),
                                  fgColor: item.latencyMs < 500
                                      ? _accentGreen
                                      : (item.latencyMs <= 1200
                                          ? const Color(0xFFFBBF24)
                                          : const Color(0xFFF87171)),
                                ),
                              ],
                            ],
                          ),
                        ),
                      ),
                      if (item.epgProgramTitle.isNotEmpty) ...[
                        const SizedBox(height: 2),
                        Text(
                          item.epgProgramTitle,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.6),
                            fontSize: 10.5,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
              ],
            ),
          ),
        ),
        const SizedBox(width: 6),
        FloxChannelActionRow(
          isFavorite: isFavorite,
          isPlaying: isPreviewing,
          favoriteFocusNode: favNode,
          onToggleFavorite: () => unawaited(_toggleChannelFavorite(ch)),
          onPlayTap: () => unawaited(_startPreview(item)),
          onFullscreenTap: () => unawaited(_launchChannel(item)),
          onArrowLeftFromFirst: () {
            if (mounted &&
                node != null &&
                node.context != null &&
                node.canRequestFocus) {
              node.requestFocus();
            }
          },
          onArrowRightFromLast: () {
            if (!mounted) return;
            if (_activePreviewChannel != null &&
                _fullscreenFocus.context != null &&
                _fullscreenFocus.canRequestFocus) {
              _fullscreenFocus.requestFocus();
            } else if (_standingsTabFocus.context != null &&
                _standingsTabFocus.canRequestFocus) {
              _standingsTabFocus.requestFocus();
            }
          },
          onArrowUp: isFirstRow
              ? () {
                  if (mounted &&
                      _recheckFocus.context != null &&
                      _recheckFocus.canRequestFocus) {
                    _recheckFocus.requestFocus();
                  }
                }
              : null,
        ),
      ],
    );
  }

  Widget _statusPill({
    IconData? icon,
    Color? dotColor,
    required String label,
    required Color bgColor,
    required Color fgColor,
  }) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 5, vertical: 1.5),
      decoration: BoxDecoration(
        color: bgColor,
        borderRadius: BorderRadius.circular(4),
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          if (dotColor != null) ...[
            Container(
              width: 5.5,
              height: 5.5,
              decoration: BoxDecoration(
                color: dotColor,
                shape: BoxShape.circle,
              ),
            ),
            const SizedBox(width: 4),
          ] else if (icon != null) ...[
            Icon(icon, color: fgColor, size: 9.5),
            const SizedBox(width: 3),
          ],
          Text(
            label,
            style: TextStyle(
              color: fgColor,
              fontSize: 9.5,
              fontWeight: FontWeight.w800,
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildChannelAvatar(IptvChannelEntry ch) {
    final logo = ch.backdropUrl.trim();
    final initials = ch.name
        .trim()
        .split(RegExp(r'\s+'))
        .where((w) => w.isNotEmpty)
        .take(2)
        .map((w) => w[0].toUpperCase())
        .join();
    return Container(
      width: 34,
      height: 34,
      padding: const EdgeInsets.all(3),
      decoration: BoxDecoration(
        color: Colors.white.withValues(alpha: 0.08),
        borderRadius: BorderRadius.circular(8),
      ),
      child: logo.startsWith('http')
          ? Image.network(
              logo,
              key: ValueKey('match_ch_logo_${ch.id}_$logo'),
              fit: BoxFit.contain,
              gaplessPlayback: false,
              errorBuilder: (_, _, _) => Center(
                child: Text(
                  initials.isEmpty ? 'TV' : initials,
                  style: const TextStyle(
                    color: Colors.white70,
                    fontSize: 11,
                    fontWeight: FontWeight.w900,
                  ),
                ),
              ),
            )
          : Center(
              child: Text(
                initials.isEmpty ? 'TV' : initials,
                style: const TextStyle(
                  color: Colors.white70,
                  fontSize: 11,
                  fontWeight: FontWeight.w900,
                ),
              ),
            ),
    );
  }

  Widget _buildPreviewPlayerFrame() {
    final active = _activePreviewChannel;
    return _buildFrameShell(
      padding: EdgeInsets.zero,
      borderColor: active != null
          ? _accentCyan.withValues(alpha: 0.5)
          : Colors.white.withValues(alpha: 0.10),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(13),
        child: Column(
          children: [
            // Compact Preview Header
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 7),
              color: Colors.black.withValues(alpha: 0.45),
              child: Row(
                children: [
                  Icon(
                    Icons.live_tv_rounded,
                    color: active != null ? _accentCyan : Colors.white54,
                    size: 16,
                  ),
                  const SizedBox(width: 7),
                  Expanded(
                    child: Text(
                      active != null
                          ? '${cleanChannelDisplayName(active.channel.name, group: active.channel.group, sourceName: active.channel.sourceName)}  •  ${active.displayProvider}'
                          : 'LIVE STREAM PREVIEW',
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: active != null ? Colors.white : Colors.white70,
                        fontSize: 12,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  if (active != null) ...[
                    ValueListenableBuilder<Size>(
                      valueListenable: _player.videoSize,
                      builder: (_, sz, _) {
                        final res = _formatResolutionBadge(sz);
                        if (res.isEmpty) return const SizedBox.shrink();
                        return Container(
                          margin: const EdgeInsets.only(right: 8),
                          padding: const EdgeInsets.symmetric(
                              horizontal: 6, vertical: 2),
                          decoration: BoxDecoration(
                            color: _accentCyan.withValues(alpha: 0.18),
                            borderRadius: BorderRadius.circular(5),
                            border: Border.all(
                              color: _accentCyan.withValues(alpha: 0.55),
                            ),
                          ),
                          child: Text(
                            res,
                            style: const TextStyle(
                              color: _accentCyan,
                              fontSize: 10,
                              fontWeight: FontWeight.w900,
                            ),
                          ),
                        );
                      },
                    ),
                    _previewActionBtn(
                      focusNode: _muteFocus,
                      icon: _previewMuted
                          ? Icons.volume_off_rounded
                          : Icons.volume_up_rounded,
                      label: _previewMuted ? 'Unmute' : 'Mute',
                      onTap: () => unawaited(_togglePreviewMute()),
                      onLeft: _focusFirstChannelOrRecheck,
                      onRight: () {
                        if (_stopFocus.canRequestFocus) {
                          _stopFocus.requestFocus();
                        }
                      },
                      onDown: () {
                        if (_standingsTabFocus.canRequestFocus) {
                          _standingsTabFocus.requestFocus();
                        }
                      },
                    ),
                    const SizedBox(width: 6),
                    _previewActionBtn(
                      focusNode: _stopFocus,
                      icon: Icons.stop_rounded,
                      label: 'Stop',
                      onTap: () => unawaited(_stopPreview()),
                      onLeft: () {
                        if (_muteFocus.canRequestFocus) {
                          _muteFocus.requestFocus();
                        }
                      },
                      onRight: () {
                        if (_fullscreenFocus.canRequestFocus) {
                          _fullscreenFocus.requestFocus();
                        }
                      },
                      onDown: () {
                        if (_standingsTabFocus.canRequestFocus) {
                          _standingsTabFocus.requestFocus();
                        }
                      },
                    ),
                    const SizedBox(width: 6),
                    _previewActionBtn(
                      focusNode: _fullscreenFocus,
                      icon: Icons.fullscreen_rounded,
                      label: 'Fullscreen',
                      accent: _accentCyan,
                      onTap: () => unawaited(_launchChannel(active)),
                      onLeft: () {
                        if (_stopFocus.canRequestFocus) {
                          _stopFocus.requestFocus();
                        } else {
                          _focusFirstChannelOrRecheck();
                        }
                      },
                      onDown: () {
                        if (_standingsTabFocus.canRequestFocus) {
                          _standingsTabFocus.requestFocus();
                        }
                      },
                    ),
                  ],
                ],
              ),
            ),

            // Video / Placeholder Area
            Expanded(
              child: Container(
                color: Colors.black,
                child: active == null || _isExiting || _previewClosing || _appInBackground
                    ? Center(
                        child: Column(
                          mainAxisSize: MainAxisSize.min,
                          children: [
                            Icon(
                              Icons.live_tv_rounded,
                              size: 40,
                              color: Colors.white.withValues(alpha: 0.25),
                            ),
                            const SizedBox(height: 8),
                            Text(
                              'Select a verified channel to preview',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.68),
                                fontSize: 13,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      )
                    : Stack(
                        fit: StackFit.expand,
                        children: [
                          _player.buildVideoSurface(
                            aspectMode: FloxVideoAspectMode.fit,
                            surfaceKey: ValueKey(
                              'match_preview_${_player.currentGeneration}_${active.channel.id}',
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
                          ValueListenableBuilder<bool>(
                            valueListenable: _player.isBuffering,
                            builder: (_, buffering, _) {
                              return ValueListenableBuilder<String?>(
                                valueListenable: _player.errorMessage,
                                builder: (_, err, _) {
                                  if (err != null) {
                                    return Center(
                                      child: Container(
                                        margin: const EdgeInsets.all(16),
                                        padding: const EdgeInsets.symmetric(
                                            horizontal: 12, vertical: 8),
                                        decoration: BoxDecoration(
                                          color: Colors.black
                                              .withValues(alpha: 0.8),
                                          borderRadius:
                                              BorderRadius.circular(8),
                                        ),
                                        child: Text(
                                          'Stream currently offline — select another verified channel',
                                          textAlign: TextAlign.center,
                                          maxLines: 2,
                                          style: const TextStyle(
                                            color: Colors.white70,
                                            fontSize: 12,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    );
                                  }
                                  if (!buffering) {
                                    return const SizedBox.shrink();
                                  }
                                  return const Center(
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.5,
                                      color: _accentCyan,
                                    ),
                                  );
                                },
                              );
                            },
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

  Widget _previewActionBtn({
    required FocusNode focusNode,
    required IconData icon,
    required String label,
    Color accent = Colors.white,
    required VoidCallback onTap,
    VoidCallback? onLeft,
    VoidCallback? onRight,
    VoidCallback? onDown,
  }) {
    return FloxTvFocusable(
      focusNode: focusNode,
      onTap: onTap,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent) {
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
              onLeft != null) {
            onLeft();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
              onRight != null) {
            onRight();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown &&
              onDown != null) {
            onDown();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      borderRadius: BorderRadius.circular(7),
      padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
      idleFillColor: accent.withValues(alpha: 0.12),
      idleBorderColor: accent.withValues(alpha: 0.35),
      focusBorderColor: _accentCyan,
      builder: (context, focused) {
        final fg = focused ? kFloxTvInvertedText : accent;
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 5),
          decoration: BoxDecoration(
            gradient: focused ? kTvFocusGradient : null,
            color: focused ? null : accent.withValues(alpha: 0.12),
            borderRadius: BorderRadius.circular(7),
            border: Border.all(
              color: focused ? _accentCyan : accent.withValues(alpha: 0.35),
              width: focused ? 2.0 : 1.0,
            ),
            boxShadow: focused ? kFloxTvDoubleRingShadows : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, color: fg, size: 14),
              const SizedBox(width: 4),
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: 10.5,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  Widget _buildStandingsScoresFrame() {
    final detail = _detail;
    return _buildFrameShell(
      padding: const EdgeInsets.fromLTRB(14, 10, 14, 10),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              const Icon(Icons.leaderboard_rounded,
                  color: _accentCyan, size: 16),
              const SizedBox(width: 7),
              Expanded(
                child: Text(
                  _rightFrameTab == 0
                      ? (detail?.standingsTitle.isNotEmpty == true
                          ? detail!.standingsTitle
                          : '${widget.fixture.league} Standings')
                      : 'Match Scores & Stats',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: 12,
                    fontWeight: FontWeight.w900,
                    letterSpacing: 0.4,
                  ),
                ),
              ),
              _tabPill(
                focusNode: _standingsTabFocus,
                label: 'Standings',
                selected: _rightFrameTab == 0,
                onTap: () => setState(() => _rightFrameTab = 0),
                onLeft: _focusFirstChannelOrRecheck,
                onRight: () {
                  if (_scoresTabFocus.canRequestFocus) {
                    _scoresTabFocus.requestFocus();
                  }
                },
                onUp: () {
                  if (_activePreviewChannel != null &&
                      _fullscreenFocus.canRequestFocus) {
                    _fullscreenFocus.requestFocus();
                  } else if (_menuFocus.canRequestFocus) {
                    _menuFocus.requestFocus();
                  }
                },
              ),
              const SizedBox(width: 6),
              _tabPill(
                focusNode: _scoresTabFocus,
                label: 'Scores',
                selected: _rightFrameTab == 1,
                onTap: () => setState(() => _rightFrameTab = 1),
                onLeft: () {
                  if (_standingsTabFocus.canRequestFocus) {
                    _standingsTabFocus.requestFocus();
                  }
                },
                onUp: () {
                  if (_activePreviewChannel != null &&
                      _fullscreenFocus.canRequestFocus) {
                    _fullscreenFocus.requestFocus();
                  } else if (_menuFocus.canRequestFocus) {
                    _menuFocus.requestFocus();
                  }
                },
              ),
            ],
          ),
          const SizedBox(height: 8),
          Expanded(
            child: _loadingDetails
                ? const Center(
                    child: CircularProgressIndicator(
                      strokeWidth: 2.2,
                      color: _accentCyan,
                    ),
                  )
                : _rightFrameTab == 0
                    ? _buildStandingsContent(detail)
                    : _buildScoresContent(detail),
          ),
        ],
      ),
    );
  }

  Widget _tabPill({
    required FocusNode focusNode,
    required String label,
    required bool selected,
    required VoidCallback onTap,
    VoidCallback? onLeft,
    VoidCallback? onRight,
    VoidCallback? onUp,
  }) {
    return FloxTvFocusable(
      focusNode: focusNode,
      onTap: onTap,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent) {
          if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
              onLeft != null) {
            onLeft();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
              onRight != null) {
            onRight();
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp && onUp != null) {
            onUp();
            return KeyEventResult.handled;
          }
        }
        return KeyEventResult.ignored;
      },
      borderRadius: BorderRadius.circular(999),
      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
      idleFillColor: selected
          ? _accentCyan.withValues(alpha: 0.2)
          : Colors.white.withValues(alpha: 0.06),
      idleBorderColor: selected
          ? _accentCyan
          : Colors.white.withValues(alpha: 0.12),
      focusBorderColor: _accentCyan,
      builder: (context, focused) {
        final fg = focused
            ? kFloxTvInvertedText
            : (selected ? _accentCyan : Colors.white70);
        return Container(
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
          decoration: BoxDecoration(
            gradient: focused ? kTvFocusGradient : null,
            color: focused
                ? null
                : (selected
                    ? _accentCyan.withValues(alpha: 0.2)
                    : Colors.white.withValues(alpha: 0.06)),
            borderRadius: BorderRadius.circular(999),
            border: Border.all(
              color: focused
                  ? _accentCyan
                  : (selected
                      ? _accentCyan
                      : Colors.white.withValues(alpha: 0.12)),
              width: focused ? 2.0 : 1.0,
            ),
            boxShadow: focused ? kFloxTvDoubleRingShadows : null,
          ),
          child: Text(
            label,
            style: TextStyle(
              color: fg,
              fontSize: 11,
              fontWeight: FontWeight.w800,
            ),
          ),
        );
      },
    );
  }

  Widget _buildStandingsContent(SportsMatchDetailData? detail) {
    final rows = detail?.standings ?? const <SportsStandingRow>[];
    if (rows.isEmpty) {
      // Fallback for UFC/knockout/unranked fixtures: show records/stats/info cleanly
      return _buildScoresContent(detail);
    }
    final homeL = widget.fixture.homeTeam.toLowerCase();
    final awayL = widget.fixture.awayTeam.toLowerCase();

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 3),
          child: Row(
            children: [
              SizedBox(
                width: 24,
                child: Text('#', style: _hdrStyle),
              ),
              Expanded(
                flex: 5,
                child: Text('TEAM', style: _hdrStyle),
              ),
              SizedBox(
                width: 30,
                child: Text('P', textAlign: TextAlign.center, style: _hdrStyle),
              ),
              SizedBox(
                width: 44,
                child:
                    Text('W-L', textAlign: TextAlign.center, style: _hdrStyle),
              ),
              SizedBox(
                width: 40,
                child:
                    Text('PTS', textAlign: TextAlign.center, style: _hdrStyle),
              ),
              SizedBox(
                width: 44,
                child:
                    Text('DIFF', textAlign: TextAlign.right, style: _hdrStyle),
              ),
            ],
          ),
        ),
        const Divider(height: 1, color: Colors.white12),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (_, idx) {
              final r = rows[idx];
              final tL = r.teamName.toLowerCase();
              final highlighted = r.isHighlighted ||
                  (homeL.isNotEmpty && tL.contains(homeL)) ||
                  (awayL.isNotEmpty && tL.contains(awayL));
              return Container(
                margin: const EdgeInsets.symmetric(vertical: 1.5),
                padding:
                    const EdgeInsets.symmetric(horizontal: 6, vertical: 5),
                decoration: BoxDecoration(
                  color: highlighted
                      ? _accentCyan.withValues(alpha: 0.14)
                      : Colors.transparent,
                  borderRadius: BorderRadius.circular(6),
                  border: highlighted
                      ? Border.all(
                          color: _accentCyan.withValues(alpha: 0.45),
                          width: 0.8,
                        )
                      : null,
                ),
                child: Row(
                  children: [
                    SizedBox(
                      width: 24,
                      child: Text(
                        '${r.rank}',
                        style: TextStyle(
                          color: highlighted ? _accentCyan : Colors.white60,
                          fontSize: 11,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    Expanded(
                      flex: 5,
                      child: Row(
                        children: [
                          if (r.teamBadge.startsWith('http')) ...[
                            Image.network(
                              r.teamBadge,
                              width: 16,
                              height: 16,
                              fit: BoxFit.contain,
                              errorBuilder: (_, _, _) =>
                                  const SizedBox(width: 16),
                            ),
                            const SizedBox(width: 6),
                          ],
                          Expanded(
                            child: Text(
                              r.teamName,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color:
                                    highlighted ? Colors.white : Colors.white70,
                                fontSize: 11.5,
                                fontWeight: highlighted
                                    ? FontWeight.w800
                                    : FontWeight.w600,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    SizedBox(
                      width: 30,
                      child: Text(
                        r.played,
                        textAlign: TextAlign.center,
                        style: _cellStyle,
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        '${r.won}-${r.lost}',
                        textAlign: TextAlign.center,
                        style: _cellStyle,
                      ),
                    ),
                    SizedBox(
                      width: 40,
                      child: Text(
                        r.points,
                        textAlign: TextAlign.center,
                        style: TextStyle(
                          color: highlighted ? _accentCyan : Colors.white,
                          fontSize: 11.5,
                          fontWeight: FontWeight.w800,
                        ),
                      ),
                    ),
                    SizedBox(
                      width: 44,
                      child: Text(
                        r.nrrOrDiff,
                        textAlign: TextAlign.right,
                        style: _cellStyle,
                      ),
                    ),
                  ],
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildScoresContent(SportsMatchDetailData? detail) {
    final f = widget.fixture;
    final stats = detail?.teamStats ?? const <SportsTeamStat>[];
    final infoLines = <String>[
      if (detail?.headline.isNotEmpty == true) detail!.headline,
      if (detail?.tossInfo.isNotEmpty == true) detail!.tossInfo,
      if (detail?.sessionInfo.isNotEmpty == true) detail!.sessionInfo,
      if (detail?.statusDetail.isNotEmpty == true) detail!.statusDetail,
    ];

    return ListView(
      children: [
        Container(
          padding: const EdgeInsets.all(10),
          decoration: BoxDecoration(
            color: Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(color: Colors.white.withValues(alpha: 0.08)),
          ),
          child: Row(
            mainAxisAlignment: MainAxisAlignment.spaceBetween,
            children: [
              Expanded(
                child: Text(
                  '${f.awayTeam}: ${_formatTeamScore(f.awayScore, f.homeScore, isCricket: f.sport.toLowerCase() == 'cricket', forCard: true)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: const TextStyle(
                    color: _accentCyan,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  '${f.homeTeam}: ${_formatTeamScore(f.homeScore, f.awayScore, isCricket: f.sport.toLowerCase() == 'cricket', forCard: true)}',
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  textAlign: TextAlign.right,
                  style: const TextStyle(
                    color: _accentPink,
                    fontSize: 12.5,
                    fontWeight: FontWeight.w800,
                  ),
                ),
              ),
            ],
          ),
        ),
        if (infoLines.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final line in infoLines)
            Padding(
              padding: const EdgeInsets.only(bottom: 4),
              child: Text(
                line,
                style: TextStyle(
                  color: Colors.white.withValues(alpha: 0.78),
                  fontSize: 11.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
        ],
        if (stats.isNotEmpty) ...[
          const SizedBox(height: 8),
          for (final st in stats.take(8))
            Padding(
              padding: const EdgeInsets.symmetric(vertical: 4),
              child: Row(
                children: [
                  SizedBox(
                    width: 64,
                    child: Text(
                      st.awayValue,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                  Expanded(
                    child: Text(
                      st.label,
                      textAlign: TextAlign.center,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: 11,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 64,
                    child: Text(
                      st.homeValue,
                      textAlign: TextAlign.right,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: 11.5,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ),
                ],
              ),
            ),
        ] else if (infoLines.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 16),
            child: Text(
              'Detailed scores & standings will appear once the match feed updates.',
              textAlign: TextAlign.center,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 12,
              ),
            ),
          ),
      ],
    );
  }

  TextStyle get _hdrStyle => TextStyle(
        color: Colors.white.withValues(alpha: 0.5),
        fontSize: 10,
        fontWeight: FontWeight.w900,
        letterSpacing: 0.5,
      );

  TextStyle get _cellStyle => const TextStyle(
        color: Colors.white70,
        fontSize: 11.5,
        fontWeight: FontWeight.w600,
      );
}
