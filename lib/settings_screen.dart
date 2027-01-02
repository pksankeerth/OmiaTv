import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;
import 'package:flutter/foundation.dart'
    show TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:http/http.dart' as http;
import 'package:qr_flutter/qr_flutter.dart';
import 'addons_manager_pane.dart';
import 'devices_backup_settings_pane.dart';
import 'flox_media_engine.dart';
import 'flox_qr_import.dart';
import 'flox_typography.dart';
import 'flox_version_service.dart';
import 'widgets/om_ai_orb_button.dart';
import 'widgets/om_ai_overlay.dart';
import 'iptv_ingestion.dart';
import 'iptv_screen.dart';
import 'iptv_service.dart';
import 'iptv_settings_panel.dart';
import 'navigation/tv_back_handler.dart';
import 'profile_screen.dart';
import 'profile_storage.dart';
import 'services/firebase_vault_service.dart';
import 'services/flox_nav_shell.dart';
import 'services/om_ai_profile_memory.dart';
import 'services/om_ai_voice_service.dart';
import 'services/parental_control_service.dart';
import 'services/settings_store.dart';
import 'services/stalker_portal_client.dart';
import 'services/webdav_sync_manager.dart';
import 'settings_panes.dart';
import 'settings_theme_store.dart';
import 'sports_hub_screen.dart';
import 'tv_focus.dart';
import 'widgets/flox_poster_artwork.dart';
import 'widgets/flox_slanted_ui.dart';
import 'widgets/initial_sync_screen.dart';

export 'services/settings_store.dart';

class FloxSettingsScreen extends StatefulWidget {
  final VoidCallback? onOpenSportsHub;
  final VoidCallback? onBackToHome;
  final VoidCallback? onOpenAddons;
  final int initialCategoryIndex;

  const FloxSettingsScreen({
    super.key,
    this.onOpenSportsHub,
    this.onBackToHome,
    this.onOpenAddons,
    this.initialCategoryIndex = 0,
  });

  @override
  State<FloxSettingsScreen> createState() => _FloxSettingsScreenState();
}

class _FloxSettingsScreenState extends State<FloxSettingsScreen> {
  static const Color _tvAccent = Color(0xFF00D4FF);
  static const Color _tvFocusFill = Color(0x2400D4FF);
  static const Color _tvBg = Color(0xFF090B10);

  int selectedCategoryIndex = 0;
  int _generalSubIndex = 0;
  int _sourcesSubIndex = 0;
  int _networkSubIndex = 0;
  FloxProfile? _activeProfile;
  WebDavSyncConfig _webDavSyncConfig = const WebDavSyncConfig();
  Timer? _configSyncTimer;
  bool _isSyncChecking = false;
  String _lastSyncPayloadHash = '';
  BuildContext? _activeQrDialogContext;
  final FocusNode _watchRegionFocusNode = FocusNode();
  final FocusNode _defaultPlayerFocusNode = FocusNode();
  final FocusNode _headerBackNode = FocusNode(debugLabel: 'settings_back_pill');
  final FocusNode _headerHomeNode = FocusNode(debugLabel: 'settings_home_pill');
  final FocusNode _rightPaneScopeNode =
      FocusNode(debugLabel: 'settings_right_pane', skipTraversal: true);
  final FocusScopeNode _paneBodyScopeNode =
      FocusScopeNode(debugLabel: 'settings_pane_body_scope');
  final FocusNode _firstIptvControlNode =
      FocusNode(debugLabel: 'settings_first_iptv_control');
  final FocusNode _playbackFirstFocusNode =
      FocusNode(debugLabel: 'settings_playback_first');
  final List<FocusNode> _generalSubNodes = List<FocusNode>.generate(
    4,
    (i) => FocusNode(debugLabel: 'settings_general_sub_$i'),
  );
  final List<FocusNode> _sourcesSubNodes = List<FocusNode>.generate(
    2,
    (i) => FocusNode(debugLabel: 'settings_sources_sub_$i'),
  );
  final List<FocusNode> _networkSubNodes = List<FocusNode>.generate(
    2,
    (i) => FocusNode(debugLabel: 'settings_network_sub_$i'),
  );
  final Map<int, FocusNode> _connectionCardNodes = <int, FocusNode>{};
  final ScrollController _configScrollController = ScrollController();
  final ScrollController _iptvScrollController = ScrollController();
  final ScrollController _connectionsScrollController = ScrollController();
  final ScrollController _trackersScrollController = ScrollController();
  final ScrollController _metadataScrollController = ScrollController();
  final ScrollController _profilesScrollController = ScrollController();
  final ScrollController _playbackScrollController = ScrollController();
  late final List<FocusNode> _categoryFocusNodes;
  String _installedVersionLabel =
      FloxVersionService.instance.current.displayVersion;
  String _lastExitDiagnostic = '';

  FocusNode _connectionCardNodeAt(int index) {
    return _connectionCardNodes.putIfAbsent(
      index,
      () => FocusNode(debugLabel: 'settings_conn_card_$index'),
    );
  }

  List<_SettingsNavEntry> get navEntries => [
        _SettingsNavEntry(
          icon: Icons.tune_rounded,
          title: 'GENERAL',
          subtitle: 'Startup, theme, language, watchlist & exit',
        ),
        _SettingsNavEntry(
          icon: Icons.live_tv_outlined,
          title: 'SOURCES',
          subtitle: 'IPTV playlists, EPG & trackers',
        ),
        _SettingsNavEntry(
          icon: Icons.extension_rounded,
          title: 'ADD-ONS',
          subtitle: 'Stremio addons, catalogs & custom extensions',
        ),
        _SettingsNavEntry(
          icon: Icons.play_circle_outline_rounded,
          title: 'PLAYER',
          subtitle: 'Playback engine, HEVC/4K, trailers & audio',
        ),
        _SettingsNavEntry(
          icon: Icons.hub_outlined,
          title: 'NETWORK',
          subtitle: 'Debrid, cloud sync, metadata & cache',
        ),
        _SettingsNavEntry(
          icon: Icons.devices_other_rounded,
          title: 'DEVICES & BACKUP',
          subtitle: 'LAN Bubble Sync, QR portal & JSON backups',
        ),
        _SettingsNavEntry(
          icon: Icons.people_alt_outlined,
          title: 'PARENTAL',
          subtitle: 'PIN lock, category filters & age ratings',
        ),
        _SettingsNavEntry(
          icon: Icons.info_outline_rounded,
          title: 'ABOUT',
          subtitle: 'OmiaTV v$_installedVersionLabel, changelog & diagnostics',
        ),
      ];

  int _mapLegacyCategoryIndex(int raw) {
    return switch (raw) {
      0 || 4 || 6 || 7 => 0,
      1 || 9 => 1,
      10 => 2,
      5 => 3,
      2 || 3 => 4,
      8 => 6,
      11 => 7,
      _ => raw.clamp(0, 7),
    };
  }

  int get _safeSelectedIndex =>
      navEntries.isEmpty ? 0 : selectedCategoryIndex.clamp(0, navEntries.length - 1);

  void _ensureVisibleForNode(FocusNode node, {double alignment = 0.15}) {
    final ctx = node.context;
    if (ctx == null) return;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (ctx.mounted) {
        Scrollable.ensureVisible(
          ctx,
          alignment: alignment,
          duration: const Duration(milliseconds: 120),
          curve: Curves.easeOut,
        );
      }
    });
  }

  bool _focusNodeWithScroll(FocusNode node, {double alignment = 0.15}) {
    if (!mounted || node.context == null || !node.canRequestFocus) {
      return false;
    }
    node.requestFocus();
    _ensureVisibleForNode(node, alignment: alignment);
    return true;
  }

  bool _focusCategoryNode(int index) {
    if (!mounted || _categoryFocusNodes.isEmpty) return false;
    final safeIdx = index.clamp(0, _categoryFocusNodes.length - 1);
    return _focusNodeWithScroll(_categoryFocusNodes[safeIdx], alignment: 0.5);
  }

  bool _focusSubTabPill(int categoryIndex, int subIndex) {
    final nodes = switch (categoryIndex) {
      0 => _generalSubNodes,
      1 => _sourcesSubNodes,
      4 => _networkSubNodes,
      _ => const <FocusNode>[],
    };
    if (nodes.isEmpty) return _focusCategoryNode(categoryIndex);
    final safeSub = subIndex.clamp(0, nodes.length - 1);
    return _focusNodeWithScroll(nodes[safeSub], alignment: 0.5);
  }

  bool _focusTopOrSubTabForCurrentPane() {
    final safeIdx = _safeSelectedIndex;
    final hasSubTabs = safeIdx == 0 || safeIdx == 1 || safeIdx == 4;
    if (hasSubTabs) {
      final subIdx = switch (safeIdx) {
        0 => _generalSubIndex,
        1 => _sourcesSubIndex,
        _ => _networkSubIndex,
      };
      if (_focusSubTabPill(safeIdx, subIdx)) return true;
    }
    return _focusCategoryNode(safeIdx);
  }

  bool _focusFirstDescendantInBody() {
    if (!mounted) return false;
    final candidates = _paneBodyScopeNode.traversalDescendants
        .where((node) =>
            node.context != null &&
            node.canRequestFocus &&
            node is! FocusScopeNode)
        .toList();
    if (candidates.isEmpty) return false;
    return _focusNodeWithScroll(candidates.first, alignment: 0.1);
  }

  bool _handleSettingsInnerBack() {
    if (!mounted) return false;
    if (FloxTvBackCoordinator.tryDismissActiveTextInput(context)) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusCategoryNode(_safeSelectedIndex);
      });
      return true;
    }
    if (_rightPaneScopeNode.hasFocus || _paneBodyScopeNode.hasFocus) {
      if (_focusCategoryNode(_safeSelectedIndex)) {
        return true;
      }
    }
    return false;
  }

  bool _isDescendantOfPaneBody(FocusNode node) {
    FocusNode? current = node;
    while (current != null) {
      if (identical(current, _paneBodyScopeNode)) return true;
      current = current.parent;
    }
    return false;
  }

  void _focusRightPane() {
    if (!mounted) return;
    final safeIdx = _safeSelectedIndex;
    if (safeIdx == 0) {
      if (_focusSubTabPill(0, _generalSubIndex)) return;
    } else if (safeIdx == 1) {
      if (_focusSubTabPill(1, _sourcesSubIndex)) return;
    } else if (safeIdx == 4) {
      if (_focusSubTabPill(4, _networkSubIndex)) return;
    } else if (safeIdx == 3) {
      if (_focusNodeWithScroll(_playbackFirstFocusNode, alignment: 0.1)) {
        return;
      }
    }
    _focusFirstDescendantInBody();
  }

  @override
  void initState() {
    super.initState();
    _loadLastExitDiagnostic();
    selectedCategoryIndex =
        _mapLegacyCategoryIndex(widget.initialCategoryIndex);
    FloxTvBackCoordinator.register(_handleSettingsInnerBack);
    _categoryFocusNodes = List.generate(
      navEntries.length,
      (i) => FocusNode(debugLabel: 'settings_nav_$i'),
    );
    FloxNavShell.instance.registerTopLevelFocusAnchor(
      isAtFirstItem: () => _categoryFocusNodes.isNotEmpty && _categoryFocusNodes[0].hasFocus,
      focusFirstItem: _focusFirstSettingsRow,
    );
    FloxIptvIngestionStore.hydrateFromSources(FloxSettingsStore.iptvSources);
    _loadActiveProfile();
    unawaited(_loadWebDavSyncConfig());
    unawaited(_loadInstalledVersion());
    FloxSettingsStore.syncRevision.addListener(_onSyncRevisionChanged);
    FloxIptvIngestionStore.countsNotifier.addListener(_onSyncRevisionChanged);
    FloxProfileStorage.activeProfileNotifier.addListener(
      _onActiveProfileChanged,
    );
    _configSyncTimer = Timer.periodic(
      const Duration(seconds: 3),
      (_) => _pollVercelSyncIfVisible(),
    );
    Future.microtask(_pollVercelSyncIfVisible);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusCategoryNode(_safeSelectedIndex);
    });
  }

  @override
  void didUpdateWidget(covariant FloxSettingsScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.initialCategoryIndex != widget.initialCategoryIndex) {
      final idx = _mapLegacyCategoryIndex(widget.initialCategoryIndex);
      setState(() => selectedCategoryIndex = idx);
      WidgetsBinding.instance.addPostFrameCallback((_) {
        _focusCategoryNode(idx);
      });
    }
  }

  void _focusFirstSettingsRow() {
    if (!mounted) return;
    setState(() => selectedCategoryIndex = 0);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _focusCategoryNode(0);
    });
  }

  @override
  void dispose() {
    FloxNavShell.instance.clearTopLevelFocusAnchor(_focusFirstSettingsRow);
    FloxTvBackCoordinator.unregister(_handleSettingsInnerBack);
    _configSyncTimer?.cancel();
    _watchRegionFocusNode.dispose();
    _defaultPlayerFocusNode.dispose();
    _headerBackNode.dispose();
    _headerHomeNode.dispose();
    _rightPaneScopeNode.dispose();
    _paneBodyScopeNode.dispose();
    _firstIptvControlNode.dispose();
    _playbackFirstFocusNode.dispose();
    for (final node in _generalSubNodes) {
      node.dispose();
    }
    for (final node in _sourcesSubNodes) {
      node.dispose();
    }
    for (final node in _networkSubNodes) {
      node.dispose();
    }
    for (final node in _connectionCardNodes.values) {
      node.dispose();
    }
    _connectionCardNodes.clear();
    _configScrollController.dispose();
    _iptvScrollController.dispose();
    _connectionsScrollController.dispose();
    _trackersScrollController.dispose();
    _metadataScrollController.dispose();
    _profilesScrollController.dispose();
    _playbackScrollController.dispose();
    for (final node in _categoryFocusNodes) {
      node.dispose();
    }
    FloxSettingsStore.syncRevision.removeListener(_onSyncRevisionChanged);
    FloxIptvIngestionStore.countsNotifier.removeListener(_onSyncRevisionChanged);
    FloxProfileStorage.activeProfileNotifier.removeListener(
      _onActiveProfileChanged,
    );
    super.dispose();
  }

  void _onActiveProfileChanged() {
    final updated = FloxProfileStorage.activeProfileNotifier.value;
    if (mounted && updated != null) {
      setState(() => _activeProfile = updated);
    }
  }

  void _onSyncRevisionChanged() {
    if (mounted) setState(() {});
  }

  Future<void> _loadInstalledVersion() async {
    try {
      final info = await FloxVersionService.instance.load(forceRefresh: kIsWeb);
      if (!mounted) return;
      final formatted = info.displayVersion;
      if (formatted.isNotEmpty && _installedVersionLabel != formatted) {
        setState(() => _installedVersionLabel = formatted);
      }
    } catch (_) {}
  }

  String get _normalizedPairingCode =>
      FloxSettingsStore.profilePairingKey.replaceAll('-', '').trim().toUpperCase();

  String get _syncBaseUrl {
    final raw = FloxSettingsStore.webConfiguratorBaseUrl.trim();
    return raw.endsWith('/') ? raw.substring(0, raw.length - 1) : raw;
  }

  Future<void> _pollVercelSyncIfVisible() async {
    if (!mounted || _isSyncChecking) return;
    await _fetchAndApplyVercelSync(
      onlyIfNewer: true,
      showErrors: false,
      dialogContext: _activeQrDialogContext,
    );
  }

  Future<bool> _fetchAndApplyVercelSync({
    required bool onlyIfNewer,
    required bool showErrors,
    BuildContext? dialogContext,
  }) async {
    if (_isSyncChecking) return false;
    final code = _normalizedPairingCode;
    if (code.isEmpty) return false;
    _isSyncChecking = true;
    try {
      final url = '$_syncBaseUrl/api/sync?code=${Uri.encodeQueryComponent(code)}';
      final res = await http.get(Uri.parse(url)).timeout(const Duration(seconds: 5));
      if (res.statusCode != 200) {
        if (showErrors && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF7F1D1D),
              content: Text('Sync failed (HTTP ${res.statusCode}).'),
            ),
          );
        }
        return false;
      }

      final decoded = jsonDecode(res.body);
      if (decoded is! Map<String, dynamic> || decoded['ok'] != true) {
        if (showErrors && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            const SnackBar(
              backgroundColor: Color(0xFF7F1D1D),
              content: Text('Unexpected sync response from server.'),
            ),
          );
        }
        return false;
      }

      if (decoded['found'] != true || decoded['payload'] is! Map) {
        if (showErrors && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              backgroundColor: _tvFocusFill,
              content: Text(
                'No synced configuration found yet for code ${FloxSettingsStore.profilePairingKey}.',
              ),
            ),
          );
        }
        return false;
      }

      final payload = Map<String, dynamic>.from(decoded['payload'] as Map);
      final updatedAt = (payload['updatedAt'] ?? '').toString().trim();
      final payloadCopy = Map<String, dynamic>.from(payload)..remove('updatedAt');
      final payloadHash = jsonEncode(payloadCopy);
      if (onlyIfNewer &&
          ((updatedAt.isNotEmpty &&
                  updatedAt == FloxSettingsStore.lastSyncUpdatedAt) ||
              (payloadHash.isNotEmpty && payloadHash == _lastSyncPayloadHash))) {
        return false;
      }

      final msg = await FloxQrImportService.applyPayload(
        rawPayload: jsonEncode(payload),
        fallbackTarget: FloxQrTarget.all,
      );
      if (!mounted) return false;

      _lastSyncPayloadHash = payloadHash;
      setState(() {
        if (updatedAt.isNotEmpty) {
          FloxSettingsStore.lastSyncUpdatedAt = updatedAt;
        }
        FloxSettingsStore.lastSyncedAt = TimeOfDay.now().format(context);
      });
      await FloxProfileStorage.saveConnections();
      FloxSettingsStore.notifySyncChanged();

      if (dialogContext != null && dialogContext.mounted) {
        Navigator.pop(dialogContext);
      }
      if (!mounted) return true;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF0F2922),
          content: Row(
            children: [
              const Icon(
                Icons.check_circle_rounded,
                color: Color(0xFF34D399),
                size: 18,
              ),
              const SizedBox(width: 10),
              Expanded(
                child: Text(
                  'Synced from phone: $msg',
                  style: const TextStyle(
                    color: Colors.white,
                    fontWeight: FontWeight.w700,
                  ),
                ),
              ),
            ],
          ),
        ),
      );
      return true;
    } catch (e) {
      if (showErrors && mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF7F1D1D),
            content: Text('Sync failed: $e'),
          ),
        );
      }
      return false;
    } finally {
      _isSyncChecking = false;
    }
  }

  Future<void> _loadActiveProfile() async {
    final active = await FloxProfileStorage.getActiveProfile();
    if (!mounted) return;
    setState(() => _activeProfile = active);
  }

  String _generateShortLinkCode() {
    const chars = 'ABCDEFGHJKLMNPQRSTUVWXYZ23456789';
    final rnd = math.Random();
    final part1 = List.generate(3, (_) => chars[rnd.nextInt(chars.length)]).join();
    final part2 = List.generate(3, (_) => chars[rnd.nextInt(chars.length)]).join();
    return '$part1-$part2';
  }

  Future<void> _prepopulateQrSyncSnapshot(String pairingCode) async {
    final cleanCode = pairingCode.replaceAll('-', '').trim().toUpperCase();
    if (cleanCode.isEmpty || _syncBaseUrl.isEmpty) return;
    final hasSavedData = FloxSettingsStore.iptvSources.isNotEmpty ||
        FloxSettingsStore.connections.any(
          (c) =>
              c.isConnected ||
              c.apiKey.trim().isNotEmpty ||
              c.serverUrl.trim().isNotEmpty,
        );
    if (!hasSavedData) return;
    try {
      final activeProfile = await FloxProfileStorage.getActiveProfile();
      final master = FloxProfileStorage.exportMasterConnectionsConfig();
      final payload = <String, dynamic>{
        'code': cleanCode,
        'device': FloxSettingsStore.linkedDeviceLabel,
        'email': FloxSettingsStore.linkedAccountEmail,
        if (activeProfile != null) ...{
          'profile': FloxProfileStorage.buildSyncProfileMetadata(activeProfile),
          'profileName': activeProfile.name,
          'profileId': activeProfile.id,
        },
        'connections': master,
        'playlists': FloxSettingsStore.iptvSources
            .map((s) => {
                  'name': s.name,
                  'loginType': s.loginType.name,
                  'serverOrUrl': s.serverOrUrl,
                  'username': s.username,
                  'password': s.password,
                  'macAddress': s.macAddress,
                  'customHeader': s.customHeader,
                  'epgUrl': s.epgUrl,
                })
            .toList(),
        'updatedAt': DateTime.now().toUtc().toIso8601String(),
      };
      await FloxIptvIngestionService.resilientPost(
        '$_syncBaseUrl/api/sync',
        headers: const {'Content-Type': 'application/json'},
        body: jsonEncode(payload),
        timeout: const Duration(seconds: 6),
      );
    } catch (_) {}
  }

  Future<void> _openSignInWithQrDialog() async {
    String code = FloxSettingsStore.profilePairingKey.contains('-')
        ? FloxSettingsStore.profilePairingKey
        : _generateShortLinkCode();
    FloxSettingsStore.profilePairingKey = code;
    unawaited(_prepopulateQrSyncSnapshot(code));

    int remainingSeconds = 300;
    Timer? countdownTimer;

    await showFloxDialogWithFocusRestore<void>(
      context: context,
      barrierDismissible: false,
      builder: (ctx) => StatefulBuilder(
        builder: (context, setDlgState) {
          _activeQrDialogContext = ctx;
          countdownTimer ??= Timer.periodic(const Duration(seconds: 1), (t) {
            if (!ctx.mounted) {
              t.cancel();
              return;
            }
            if (remainingSeconds > 0) {
              setDlgState(() => remainingSeconds--);
            } else {
              code = _generateShortLinkCode();
              FloxSettingsStore.profilePairingKey = code;
              setDlgState(() => remainingSeconds = 300);
            }
          });

          final mins = (remainingSeconds ~/ 60).toString().padLeft(2, '0');
          final secs = (remainingSeconds % 60).toString().padLeft(2, '0');
          final cleanCode = code.replaceAll('-', '');
          final baseUrl = FloxSettingsStore.webConfiguratorBaseUrl.endsWith('/')
              ? FloxSettingsStore.webConfiguratorBaseUrl.substring(
                  0,
                  FloxSettingsStore.webConfiguratorBaseUrl.length - 1,
                )
              : FloxSettingsStore.webConfiguratorBaseUrl;
          final linkUrl = '$baseUrl/?code=$cleanCode&device=AFTKA';
          final displayHost = baseUrl
              .replaceFirst('https://', '')
              .replaceFirst('http://', '');

          return TvBackScope(
            canPop: true,
            onBeforePop: () => countdownTimer?.cancel(),
            child: Dialog(
            backgroundColor: const Color(0xFF0E131F),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(18),
              side: BorderSide(color: _tvAccent.withValues(alpha: 0.45)),
            ),
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 460),
              child: Padding(
                padding: const EdgeInsets.fromLTRB(26, 22, 26, 22),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      'Scan the QR code or enter the short code in your browser.',
                      textAlign: TextAlign.center,
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.85),
                        fontSize: FloxTypography.bodyTitleSize,
                        fontWeight: FontWeight.w600,
                      ),
                    ),
                    const SizedBox(height: 16),
                    Container(
                      width: 172,
                      height: 172,
                      padding: const EdgeInsets.all(6),
                      decoration: BoxDecoration(
                        color: Colors.white,
                        borderRadius: BorderRadius.circular(14),
                      ),
                      child: QrImageView(
                        data: linkUrl,
                        version: QrVersions.auto,
                        size: 160,
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.all(8),
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                      ),
                    ),
                    const SizedBox(height: 14),
                    Text(
                      'Or go to $displayHost and enter',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: FloxTypography.bodyTitleSize,
                      ),
                    ),
                    const SizedBox(height: 6),
                    Text(
                      code,
                      style: const TextStyle(
                        color: Colors.white,
                        fontSize: FloxTypography.screenTitleSize,
                        fontWeight: FontWeight.w900,
                        letterSpacing: 3.0,
                      ),
                    ),
                    const SizedBox(height: 4),
                    Text(
                      'Expires in $mins:$secs',
                      style: const TextStyle(
                        color: _tvAccent,
                        fontSize: FloxTypography.subtitleSize,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        const SizedBox(
                          width: 11,
                          height: 11,
                          child: CircularProgressIndicator(
                            strokeWidth: 1.8,
                            color: _tvAccent,
                          ),
                        ),
                        const SizedBox(width: 8),
                        Text(
                          'Waiting for approval on your phone...',
                          style: TextStyle(
                            color: Colors.white.withValues(alpha: 0.72),
                            fontSize: FloxTypography.bodyTitleSize,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.center,
                      children: [
                        _TvFocusableContainer(
                          onTap: () {
                            final next = _generateShortLinkCode();
                            FloxSettingsStore.profilePairingKey = next;
                            setDlgState(() {
                              code = next;
                              remainingSeconds = 300;
                            });
                          },
                          builder: (context, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 18,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: focused ? _tvFocusFill : const Color(0xFF182032),
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: focused ? _tvAccent : Colors.white24,
                                width: focused ? 1.8 : 1.0,
                              ),
                            ),
                            child: Text(
                              'Refresh QR',
                              style: TextStyle(
                                color: focused ? _tvAccent : Colors.white,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 12),
                        _TvFocusableContainer(
                          onTap: () {
                            countdownTimer?.cancel();
                            Navigator.pop(ctx);
                          },
                          builder: (context, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 22,
                              vertical: 9,
                            ),
                            decoration: BoxDecoration(
                              color: focused ? _tvAccent : Colors.white,
                              borderRadius: BorderRadius.circular(20),
                              border: Border.all(
                                color: focused ? Colors.white : Colors.transparent,
                                width: 1.8,
                              ),
                            ),
                            child: const Text(
                              'Back',
                              style: TextStyle(
                                color: Color(0xFF090B10),
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
      );
        },
      ),
    );

    countdownTimer?.cancel();
    _activeQrDialogContext = null;
  }

  Future<void> _syncFromCloudPairingKey() async {
    await _fetchAndApplyVercelSync(
      onlyIfNewer: false,
      showErrors: true,
    );
  }

  Future<void> _quickAddPlaylistDialog() async {
    IptvSourceLoginType selectedType = IptvSourceLoginType.fromUrl;
    final nameCtrl = TextEditingController();
    final primaryCtrl = TextEditingController();
    final userCtrl = TextEditingController();
    final passCtrl = TextEditingController();
    final macCtrl = TextEditingController();
    final headerCtrl = TextEditingController();
    final epgCtrl = TextEditingController();

    final nameFocus = FocusNode(debugLabel: 'quick_add_name');
    final primaryFocus = FocusNode(debugLabel: 'quick_add_url');
    final userFocus = FocusNode(debugLabel: 'quick_add_user');
    final passFocus = FocusNode(debugLabel: 'quick_add_pass');
    final macFocus = FocusNode(debugLabel: 'quick_add_mac');
    final headerFocus = FocusNode(debugLabel: 'quick_add_header');
    final epgFocus = FocusNode(debugLabel: 'quick_add_epg');
    final cancelFocus = FocusNode(debugLabel: 'quick_add_cancel');
    final saveFocus = FocusNode(debugLabel: 'quick_add_save');
    final modeFocusNodes = List<FocusNode>.generate(
      5,
      (i) => FocusNode(debugLabel: 'quick_add_mode_$i'),
    );
    String? stalkerError;
    bool stalkerConnecting = false;

    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) => TvBackScope(
        canPop: true,
        onDismissOverlay: () =>
            FloxTvBackCoordinator.tryDismissActiveTextInput(ctx),
        child: StatefulBuilder(
            builder: (context, setDlgState) {
              String primaryLabel = 'M3U Playlist URL';
              String primaryHint = 'https://example.com/playlist.m3u';
              if (selectedType == IptvSourceLoginType.fromFile) {
                primaryLabel = 'File Path or Raw #EXTM3U Content';
                primaryHint = '/sdcard/Download/channels.m3u or #EXTM3U...';
              } else if (selectedType == IptvSourceLoginType.xtreamLogin) {
                primaryLabel = 'Xtream Server URL';
                primaryHint = 'http://provider.com:8080';
              } else if (selectedType == IptvSourceLoginType.stalkerLogin) {
                primaryLabel = 'Stalker Portal URL';
                primaryHint = 'http://portal.com/stalker_portal/c/';
              } else if (selectedType == IptvSourceLoginType.m3u8Login) {
                primaryLabel = 'Direct M3U8 Stream URL';
                primaryHint = 'https://stream.example.com/live/index.m3u8';
              }

              final activeModeFocus = modeFocusNodes[selectedType.index];
              final primaryNext = selectedType == IptvSourceLoginType.xtreamLogin
                  ? userFocus
                  : (selectedType == IptvSourceLoginType.stalkerLogin
                      ? macFocus
                      : (selectedType == IptvSourceLoginType.m3u8Login
                          ? headerFocus
                          : epgFocus));
              final epgPrev = selectedType == IptvSourceLoginType.xtreamLogin
                  ? passFocus
                  : (selectedType == IptvSourceLoginType.stalkerLogin
                      ? macFocus
                      : (selectedType == IptvSourceLoginType.m3u8Login
                          ? headerFocus
                          : primaryFocus));
              const modeEntries = [
                (
                  IptvSourceLoginType.fromUrl,
                  'From URL',
                  Icons.link_rounded,
                ),
                (
                  IptvSourceLoginType.fromFile,
                  'From File',
                  Icons.insert_drive_file_outlined,
                ),
                (
                  IptvSourceLoginType.xtreamLogin,
                  'Xtream Codes',
                  Icons.dns_rounded,
                ),
                (
                  IptvSourceLoginType.stalkerLogin,
                  'Stalker Portal',
                  Icons.router_rounded,
                ),
                (
                  IptvSourceLoginType.m3u8Login,
                  'Direct M3U8',
                  Icons.live_tv_rounded,
                ),
              ];

              return AlertDialog(
                backgroundColor: const Color(0xFF131824),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: _tvAccent),
                ),
                title: const Text(
                  'Add IPTV Playlist (All 5 Modes)',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.sectionHeaderSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                content: SizedBox(
                  width: 480,
                  child: SingleChildScrollView(
                    child: FocusTraversalGroup(
                      policy: OrderedTraversalPolicy(),
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Wrap(
                            spacing: 6,
                            runSpacing: 6,
                            children: [
                              for (int i = 0; i < modeEntries.length; i++)
                                FocusTraversalOrder(
                                  order: NumericFocusOrder(1.0 + i * 0.1),
                                  child: FloxTvFocusable(
                                    focusNode: modeFocusNodes[i],
                                    autofocus: modeEntries[i].$1 ==
                                        IptvSourceLoginType.fromUrl,
                                    borderRadius: BorderRadius.circular(10),
                                    onKeyEvent: (_, event) {
                                      if (event is! KeyDownEvent &&
                                          event is! KeyRepeatEvent) {
                                        return KeyEventResult.ignored;
                                      }
                                      final key = event.logicalKey;
                                      if (key == LogicalKeyboardKey.arrowDown) {
                                        safeRequestFocus(nameFocus);
                                        return KeyEventResult.handled;
                                      }
                                      if (key == LogicalKeyboardKey.arrowUp) {
                                        return KeyEventResult.handled;
                                      }
                                      if (key == LogicalKeyboardKey.arrowLeft) {
                                        if (i > 0) {
                                          safeRequestFocus(
                                            modeFocusNodes[i - 1],
                                          );
                                        }
                                        return KeyEventResult.handled;
                                      }
                                      if (key ==
                                          LogicalKeyboardKey.arrowRight) {
                                        if (i < modeEntries.length - 1) {
                                          safeRequestFocus(
                                            modeFocusNodes[i + 1],
                                          );
                                        }
                                        return KeyEventResult.handled;
                                      }
                                      return KeyEventResult.ignored;
                                    },
                                    onTap: () => setDlgState(() {
                                      selectedType = modeEntries[i].$1;
                                      stalkerError = null;
                                    }),
                                    builder: (_, focused) {
                                      final isSel =
                                          selectedType == modeEntries[i].$1;
                                      final fgColor = focused
                                          ? kFloxTvInvertedText
                                          : (isSel
                                              ? kFloxTvAccent
                                              : Colors.white70);
                                      return Container(
                                        padding: const EdgeInsets.symmetric(
                                          horizontal: 11,
                                          vertical: 7,
                                        ),
                                        decoration: BoxDecoration(
                                          color: focused
                                              ? kFloxTvFocusFill
                                              : (isSel
                                                  ? const Color(0xFF13293D)
                                                  : const Color(0xFF0E131F)),
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          border: Border.all(
                                            color: focused
                                                ? kFloxTvAccent
                                                : (isSel
                                                    ? kFloxTvAccent
                                                    : Colors.white24),
                                            width: focused
                                                ? 2.0
                                                : (isSel ? 1.5 : 1.1),
                                          ),
                                          boxShadow: focused
                                              ? kFloxTvDoubleRingShadows
                                              : null,
                                        ),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            Icon(
                                              modeEntries[i].$3,
                                              size: 14,
                                              color: fgColor,
                                            ),
                                            const SizedBox(width: 6),
                                            Text(
                                              modeEntries[i].$2,
                                              style: TextStyle(
                                                color: fgColor,
                                                fontSize:
                                                    FloxTypography.subtitleSize,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ],
                                        ),
                                      );
                                    },
                                  ),
                                ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          FocusTraversalOrder(
                            order: const NumericFocusOrder(2.0),
                            child: _IptvInputField(
                              controller: nameCtrl,
                              focusNode: nameFocus,
                              prevFocusNode: activeModeFocus,
                              nextFocusNode: primaryFocus,
                              label: 'Playlist Name',
                              hint: 'Live TV / Sports',
                            ),
                          ),
                          const SizedBox(height: 10),
                          FocusTraversalOrder(
                            order: const NumericFocusOrder(3.0),
                            child: _IptvInputField(
                              controller: primaryCtrl,
                              focusNode: primaryFocus,
                              prevFocusNode: nameFocus,
                              nextFocusNode: primaryNext,
                              maxLines:
                                  selectedType == IptvSourceLoginType.fromFile
                                      ? 3
                                      : 1,
                              label: primaryLabel,
                              hint: primaryHint,
                            ),
                          ),
                          if (selectedType ==
                              IptvSourceLoginType.xtreamLogin) ...[
                            const SizedBox(height: 10),
                            Row(
                              children: [
                                Expanded(
                                  child: FocusTraversalOrder(
                                    order: const NumericFocusOrder(4.0),
                                    child: _IptvInputField(
                                      controller: userCtrl,
                                      focusNode: userFocus,
                                      prevFocusNode: primaryFocus,
                                      nextFocusNode: epgFocus,
                                      rightFocusNode: passFocus,
                                      label: 'Username',
                                    ),
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: FocusTraversalOrder(
                                    order: const NumericFocusOrder(4.1),
                                    child: _IptvInputField(
                                      controller: passCtrl,
                                      focusNode: passFocus,
                                      prevFocusNode: primaryFocus,
                                      nextFocusNode: epgFocus,
                                      leftFocusNode: userFocus,
                                      obscureText: true,
                                      label: 'Password',
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ],
                          if (selectedType ==
                              IptvSourceLoginType.stalkerLogin) ...[
                            const SizedBox(height: 10),
                            FocusTraversalOrder(
                              order: const NumericFocusOrder(4.0),
                              child: _IptvInputField(
                                controller: macCtrl,
                                focusNode: macFocus,
                                prevFocusNode: primaryFocus,
                                nextFocusNode: epgFocus,
                                label: 'MAC Address',
                                hint: '00:1A:79:XX:XX:XX',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: FloxTypography.bodyTitleSize,
                                  fontFamily: 'monospace',
                                ),
                              ),
                            ),
                            if (stalkerError != null &&
                                stalkerError!.isNotEmpty) ...[
                              const SizedBox(height: 8),
                              Container(
                                width: double.infinity,
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 10,
                                  vertical: 8,
                                ),
                                decoration: BoxDecoration(
                                  color: const Color(0xFF3B1520),
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(
                                    color: const Color(0xFFF87171)
                                        .withValues(alpha: 0.65),
                                  ),
                                ),
                                child: Row(
                                  children: [
                                    const Icon(
                                      Icons.error_outline_rounded,
                                      color: Color(0xFFFCA5A5),
                                      size: 16,
                                    ),
                                    const SizedBox(width: 8),
                                    Expanded(
                                      child: Text(
                                        stalkerError!,
                                        style: const TextStyle(
                                          color: Color(0xFFFECACA),
                                          fontSize: FloxTypography.subtitleSize,
                                          fontWeight: FontWeight.w600,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ],
                          if (selectedType ==
                              IptvSourceLoginType.m3u8Login) ...[
                            const SizedBox(height: 10),
                            FocusTraversalOrder(
                              order: const NumericFocusOrder(4.0),
                              child: _IptvInputField(
                                controller: headerCtrl,
                                focusNode: headerFocus,
                                prevFocusNode: primaryFocus,
                                nextFocusNode: epgFocus,
                                label: 'Custom User-Agent / Referer (optional)',
                                hint: 'User-Agent=OmiaTV/1.0',
                              ),
                            ),
                          ],
                          const SizedBox(height: 10),
                          FocusTraversalOrder(
                            order: const NumericFocusOrder(5.0),
                            child: _IptvInputField(
                              controller: epgCtrl,
                              focusNode: epgFocus,
                              prevFocusNode: epgPrev,
                              nextFocusNode: saveFocus,
                              textInputAction: TextInputAction.done,
                              label: 'EPG URL (XMLTV, optional)',
                              hint: 'https://example.com/epg.xml',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                actions: [
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(6.0),
                    child: FloxTvFocusable(
                      focusNode: cancelFocus,
                      borderRadius: BorderRadius.circular(10),
                      idleFillColor: const Color(0xFF182032),
                      focusFillColor: kFloxTvFocusFill,
                      idleBorderColor: Colors.white24,
                      focusBorderColor: kFloxTvAccent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 16,
                        vertical: 9,
                      ),
                      onKeyEvent: (_, event) {
                        if (event is! KeyDownEvent &&
                            event is! KeyRepeatEvent) {
                          return KeyEventResult.ignored;
                        }
                        final key = event.logicalKey;
                        if (key == LogicalKeyboardKey.arrowUp) {
                          safeRequestFocus(epgFocus);
                          return KeyEventResult.handled;
                        }
                        if (key == LogicalKeyboardKey.arrowDown) {
                          return KeyEventResult.handled;
                        }
                        if (key == LogicalKeyboardKey.arrowRight) {
                          safeRequestFocus(saveFocus);
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      onTap: () => Navigator.pop(ctx),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(
                          fontWeight: FontWeight.w700,
                        ),
                      ),
                    ),
                  ),
                  FocusTraversalOrder(
                    order: const NumericFocusOrder(6.1),
                    child: FloxTvFocusable(
                      focusNode: saveFocus,
                      borderRadius: BorderRadius.circular(10),
                      idleFillColor: const Color(0xFF14293D),
                      focusFillColor: kFloxTvFocusFill,
                      idleBorderColor: kFloxTvAccent,
                      focusBorderColor: kFloxTvAccent,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 18,
                        vertical: 9,
                      ),
                      onKeyEvent: (_, event) {
                        if (event is! KeyDownEvent &&
                            event is! KeyRepeatEvent) {
                          return KeyEventResult.ignored;
                        }
                        final key = event.logicalKey;
                        if (key == LogicalKeyboardKey.arrowUp) {
                          safeRequestFocus(epgFocus);
                          return KeyEventResult.handled;
                        }
                        if (key == LogicalKeyboardKey.arrowDown) {
                          return KeyEventResult.handled;
                        }
                        if (key == LogicalKeyboardKey.arrowLeft) {
                          safeRequestFocus(cancelFocus);
                          return KeyEventResult.handled;
                        }
                        return KeyEventResult.ignored;
                      },
                      onTap: stalkerConnecting
                          ? null
                          : () async {
                      final primary = primaryCtrl.text.trim();
                      if (primary.isEmpty) return;

                      String resolvedUrl = primary;
                      String resolvedMac = macCtrl.text.trim();
                      if (selectedType == IptvSourceLoginType.stalkerLogin) {
                        if (resolvedMac.isEmpty) {
                          setDlgState(() {
                            stalkerError = 'Please enter a valid MAC address.';
                          });
                          return;
                        }
                        setDlgState(() {
                          stalkerConnecting = true;
                          stalkerError = null;
                        });
                        final hs = await StalkerPortalClient.connectAndHandshake(
                          rawUrl: primary,
                          macAddress: resolvedMac,
                          customHeader: headerCtrl.text.trim(),
                        );
                        if (!ctx.mounted) return;
                        if (!hs.ok) {
                          setDlgState(() {
                            stalkerConnecting = false;
                            stalkerError = hs.errorMessage;
                          });
                          return;
                        }
                        resolvedUrl = hs.resolvedEndpoint;
                        resolvedMac = hs.normalizedMac;
                        setDlgState(() => stalkerConnecting = false);
                      }

                      final sanitized = selectedType ==
                              IptvSourceLoginType.xtreamLogin
                          ? FloxIptvIngestionService.sanitizeXtreamInputs(
                              serverUrl: resolvedUrl,
                              username: userCtrl.text.trim(),
                              password: passCtrl.text.trim(),
                            )
                          : (
                              serverUrl: resolvedUrl,
                              username: userCtrl.text.trim(),
                              password: passCtrl.text.trim(),
                              warning: null,
                              extractedFromInput: false,
                            );
                      if (selectedType == IptvSourceLoginType.xtreamLogin &&
                          sanitized.warning != null &&
                          (sanitized.username.isEmpty ||
                              sanitized.password.isEmpty)) {
                        if (mounted) {
                          ScaffoldMessenger.of(context)
                            ..hideCurrentSnackBar()
                            ..showSnackBar(
                              SnackBar(
                                backgroundColor: const Color(0xFF7F1D1D),
                                content: Text(sanitized.warning!),
                              ),
                            );
                        }
                        return;
                      }
                      final extracted = FloxIptvIngestionService
                          .extractXtreamCredentials(sanitized.serverUrl);
                      final cleanUrl = sanitized.serverUrl.isNotEmpty
                          ? sanitized.serverUrl
                          : resolvedUrl;
                      final name = nameCtrl.text.trim().isNotEmpty
                          ? nameCtrl.text.trim()
                          : (Uri.tryParse(cleanUrl)?.host.isNotEmpty == true
                              ? Uri.parse(cleanUrl).host
                              : 'TV Playlist');
                      final newPlaylistId =
                          'tv_pl_${DateTime.now().millisecondsSinceEpoch}';
                      FloxSettingsStore.iptvSources.add(
                        IptvPlaylistSource(
                          id: newPlaylistId,
                          loginType: selectedType,
                          name: name,
                          serverOrUrl: cleanUrl,
                          username: sanitized.username.isNotEmpty
                              ? sanitized.username
                              : (extracted?.username ?? ''),
                          password: sanitized.password.isNotEmpty
                              ? sanitized.password
                              : (extracted?.password ?? ''),
                          macAddress: resolvedMac,
                          customHeader: headerCtrl.text.trim(),
                          epgUrl: epgCtrl.text.trim(),
                          initialSyncCompleted: false,
                          lastFullSyncAt: '',
                        ),
                      );
                      FloxSettingsStore.syncIptvConnectionSummary();
                      FloxIptvIngestionService.resetSyncCooldown();
                      await FloxProfileStorage.saveConnections();
                      FloxSettingsStore.notifySyncChanged();
                      if (!ctx.mounted) return;
                      Navigator.pop(ctx);
                      if (!mounted) return;
                      setState(() {});
                      unawaited(
                        Navigator.of(context).push(
                          MaterialPageRoute(
                            builder: (syncCtx) => FloxInitialSyncScreen(
                              onlySourceIds: [newPlaylistId],
                              playlistLabel: 'Syncing "$name"',
                              onDone: () {
                                if (Navigator.of(syncCtx).canPop()) {
                                  Navigator.of(syncCtx).pop();
                                }
                              },
                            ),
                          ),
                        ),
                      );
                      ScaffoldMessenger.of(context)
                        ..hideCurrentSnackBar()
                        ..showSnackBar(
                          SnackBar(
                            backgroundColor: _tvFocusFill,
                            content: Text(
                              sanitized.warning ?? 'Added playlist "$name"!',
                            ),
                          ),
                        );
                    },
                      child: Text(
                        stalkerConnecting ? 'Connecting…' : 'Save Playlist',
                        style: const TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
      ),
    );
    nameCtrl.dispose();
    primaryCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();
    macCtrl.dispose();
    headerCtrl.dispose();
    epgCtrl.dispose();
    nameFocus.dispose();
    primaryFocus.dispose();
    userFocus.dispose();
    passFocus.dispose();
    macFocus.dispose();
    headerFocus.dispose();
    epgFocus.dispose();
    cancelFocus.dispose();
    saveFocus.dispose();
    for (final node in modeFocusNodes) {
      node.dispose();
    }
  }

  Future<void> _quickConnectMediaServerDialog() async {
    String selectedServerId = 'jellyfin';
    String serverTypeLabel = 'Jellyfin (10.9+)';
    final existing = FloxSettingsStore.connectionById(selectedServerId);
    final urlCtrl = TextEditingController(text: existing.serverUrl);
    final userCtrl = TextEditingController(text: existing.username);
    final passCtrl = TextEditingController(text: existing.password);
    final tokenCtrl = TextEditingController(text: existing.apiKey);

    final urlFocus = FocusNode();
    final userFocus = FocusNode();
    final passFocus = FocusNode();
    final tokenFocus = FocusNode();
    final cancelFocus = FocusNode();
    final connectFocus = FocusNode();

    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) => TvBackScope(
        canPop: true,
        onDismissOverlay: () {
          if (FloxTvBackCoordinator.tryDismissActiveTextInput(ctx)) {
            if (connectFocus.canRequestFocus) connectFocus.requestFocus();
            return true;
          }
          return false;
        },
        child: StatefulBuilder(
            builder: (context, setDlgState) => AlertDialog(
              backgroundColor: const Color(0xFF131824),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: _tvAccent),
              ),
              title: const Text(
                'Connect Media Server',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              content: SizedBox(
                width: 460,
                child: SingleChildScrollView(
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      DropdownButtonFormField<String>(
                        initialValue: serverTypeLabel,
                        dropdownColor: const Color(0xFF181E2E),
                        style: const TextStyle(
                            color: Colors.white,
                            fontSize: FloxTypography.bodyTitleSize),
                        decoration:
                            const InputDecoration(labelText: 'Server Type'),
                        items: const [
                          DropdownMenuItem(
                            value: 'Jellyfin (10.9+)',
                            child: Text('Jellyfin (10.9+)'),
                          ),
                          DropdownMenuItem(
                            value: 'Emby (4.7+)',
                            child: Text('Emby (4.7+)'),
                          ),
                          DropdownMenuItem(
                            value: 'Sillo Storage',
                            child: Text('Sillo Storage'),
                          ),
                          DropdownMenuItem(
                            value: 'WebDAV Storage',
                            child: Text('WebDAV Storage'),
                          ),
                          DropdownMenuItem(
                            value: 'Plex Media Server',
                            child: Text('Plex Media Server'),
                          ),
                        ],
                        onChanged: (v) {
                          if (v == null) return;
                          final nextId = switch (v) {
                            'Emby (4.7+)' => 'emby',
                            'Jellyfin (10.9+)' => 'jellyfin',
                            'Sillo Storage' => 'sillo',
                            'WebDAV Storage' => 'webdav',
                            _ => 'jellyfin_emby_plex',
                          };
                          final nextConn =
                              FloxSettingsStore.connectionById(nextId);
                          setDlgState(() {
                            serverTypeLabel = v;
                            selectedServerId = nextId;
                            urlCtrl.text = nextConn.serverUrl;
                            userCtrl.text = nextConn.username;
                            passCtrl.text = nextConn.password;
                            tokenCtrl.text = nextConn.apiKey;
                          });
                        },
                      ),
                      const SizedBox(height: 10),
                      FloxTvDialogTextField(
                        controller: urlCtrl,
                        focusNode: urlFocus,
                        nextFocusNode: userFocus,
                        autofocus: true,
                        labelText: 'Server Address (HTTP/HTTPS, port, sslip.io)',
                        hintText: 'https://192-168-1-50.sslip.io:8920',
                      ),
                      const SizedBox(height: 10),
                      Row(
                        children: [
                          Expanded(
                            child: FloxTvDialogTextField(
                              controller: userCtrl,
                              focusNode: userFocus,
                              prevFocusNode: urlFocus,
                              nextFocusNode: passFocus,
                              labelText: 'Username',
                            ),
                          ),
                          const SizedBox(width: 10),
                          Expanded(
                            child: FloxTvDialogTextField(
                              controller: passCtrl,
                              focusNode: passFocus,
                              prevFocusNode: userFocus,
                              nextFocusNode: tokenFocus,
                              obscureText: true,
                              labelText: 'Password',
                            ),
                          ),
                        ],
                      ),
                      const SizedBox(height: 10),
                      FloxTvDialogTextField(
                        controller: tokenCtrl,
                        focusNode: tokenFocus,
                        prevFocusNode: passFocus,
                        nextFocusNode: connectFocus,
                        textInputAction: TextInputAction.done,
                        labelText: 'API Key / Access Token (optional)',
                        hintText: 'Paste server token if required',
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: FloxTypography.bodyTitleSize,
                          fontFamily: 'monospace',
                        ),
                      ),
                    ],
                  ),
                ),
              ),
              actions: [
                TextButton(
                  focusNode: cancelFocus,
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
                ElevatedButton(
                  focusNode: connectFocus,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _tvAccent,
                    foregroundColor: _tvBg,
                  ),
                  onPressed: () async {
                    final rawSrv = urlCtrl.text.trim();
                    if (rawSrv.isEmpty) return;
                    final srv =
                        FloxIptvIngestionService.normalizeServerBase(rawSrv);
                    final conn =
                        FloxSettingsStore.connectionById(selectedServerId);
                    conn.serverUrl = srv;
                    conn.username = userCtrl.text.trim();
                    conn.password = passCtrl.text.trim();
                    conn.apiKey = tokenCtrl.text.trim();
                    conn.isConnected = true;
                    conn.statusText = 'Connected ($serverTypeLabel)';
                    await FloxProfileStorage.saveConnections();
                    FloxSettingsStore.notifySyncChanged();
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    setState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: _tvFocusFill,
                        content: Text('Connected $serverTypeLabel!'),
                      ),
                    );
                  },
                  child: const Text(
                    'Connect Server',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
      ),
    );
    urlCtrl.dispose();
    userCtrl.dispose();
    passCtrl.dispose();
    tokenCtrl.dispose();
    urlFocus.dispose();
    userFocus.dispose();
    passFocus.dispose();
    tokenFocus.dispose();
    cancelFocus.dispose();
    connectFocus.dispose();
  }

  Future<void> _quickAddStremioAddonDialog() async {
    final urlCtrl = TextEditingController();
    final urlFocus = FocusNode();
    final cancelFocus = FocusNode();
    final installFocus = FocusNode();
    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) => TvBackScope(
        canPop: true,
        onDismissOverlay: () {
          if (FloxTvBackCoordinator.tryDismissActiveTextInput(ctx)) {
            if (installFocus.canRequestFocus) installFocus.requestFocus();
            return true;
          }
          return false;
        },
        child: AlertDialog(
            backgroundColor: const Color(0xFF131824),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: _tvAccent),
            ),
            title: const Text(
              'Add Stream Addon (manifest.json)',
              style: TextStyle(
                color: Colors.white,
                fontSize: FloxTypography.sectionHeaderSize,
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 440,
              child: FloxTvDialogTextField(
                controller: urlCtrl,
                focusNode: urlFocus,
                nextFocusNode: installFocus,
                autofocus: true,
                textInputAction: TextInputAction.done,
                labelText: 'Manifest URL',
                hintText: 'https://addon.example.com/manifest.json',
              ),
            ),
            actions: [
              TextButton(
                focusNode: cancelFocus,
                onPressed: () => Navigator.pop(ctx),
                child: const Text('Cancel',
                    style: TextStyle(color: Colors.white70)),
              ),
              ElevatedButton(
                focusNode: installFocus,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _tvAccent,
                  foregroundColor: _tvBg,
                ),
                onPressed: () async {
                  final raw = urlCtrl.text.trim();
                  if (raw.isEmpty) return;
                  final messenger = ScaffoldMessenger.of(context);
                  final msg = await FloxQrImportService.applyPayload(
                    rawPayload: raw,
                    fallbackTarget: FloxQrTarget.addon,
                  );
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  if (!mounted) return;
                  setState(() {});
                  messenger.showSnackBar(
                    SnackBar(backgroundColor: _tvFocusFill, content: Text(msg)),
                  );
                },
                child: const Text(
                  'Install Addon',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
      ),
    );
    urlCtrl.dispose();
    urlFocus.dispose();
    cancelFocus.dispose();
    installFocus.dispose();
  }

  Future<void> _editWebCorsProxyDialog() async {
    final proxyCtrl = TextEditingController(
      text: FloxSettingsStore.webCorsProxyUrl,
    );
    final proxyFocus = FocusNode();
    final cancelFocus = FocusNode();
    final saveFocus = FocusNode();

    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) => TvBackScope(
        canPop: true,
        onDismissOverlay: () {
          if (FloxTvBackCoordinator.tryDismissActiveTextInput(ctx)) {
            if (saveFocus.canRequestFocus) saveFocus.requestFocus();
            return true;
          }
          return false;
        },
        child: AlertDialog(
            backgroundColor: const Color(0xFF131824),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: _tvAccent),
            ),
            title: const Text(
              'Web CORS Proxy URL',
              style: TextStyle(
                color: Colors.white,
                fontSize: FloxTypography.sectionHeaderSize,
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 480,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Optional prefix used only on Flutter Web to route external M3U/EPG and Stremio addon HTTP requests when CORS blocks direct browser access. Blank by default.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: FloxTypography.subtitleSize,
                      height: 1.4,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FloxTvDialogTextField(
                    controller: proxyCtrl,
                    focusNode: proxyFocus,
                    nextFocusNode: saveFocus,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    labelText: 'Web CORS Proxy URL (optional)',
                    hintText: 'https://corsproxy.io/?',
                  ),
                ],
              ),
            ),
            actions: [
              TextButton(
                focusNode: cancelFocus,
                onPressed: () => Navigator.pop(ctx),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
              TextButton(
                onPressed: () async {
                  FloxSettingsStore.webCorsProxyUrl = '';
                  await FloxProfileStorage.saveConnections();
                  FloxSettingsStore.notifySyncChanged();
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  if (!mounted) return;
                  setState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    const SnackBar(
                      backgroundColor: _tvFocusFill,
                      content: Text('Cleared Web CORS Proxy URL'),
                    ),
                  );
                },
                child: const Text(
                  'Clear',
                  style: TextStyle(color: Color(0xFFF87171)),
                ),
              ),
              ElevatedButton(
                focusNode: saveFocus,
                style: ElevatedButton.styleFrom(
                  backgroundColor: _tvAccent,
                  foregroundColor: _tvBg,
                ),
                onPressed: () async {
                  final cleaned = proxyCtrl.text.trim();
                  FloxSettingsStore.webCorsProxyUrl = cleaned;
                  await FloxProfileStorage.saveConnections();
                  FloxSettingsStore.notifySyncChanged();
                  if (!ctx.mounted) return;
                  Navigator.pop(ctx);
                  if (!mounted) return;
                  setState(() {});
                  ScaffoldMessenger.of(context).showSnackBar(
                    SnackBar(
                      backgroundColor: _tvFocusFill,
                      content: Text(
                        cleaned.isEmpty
                            ? 'Web CORS Proxy URL cleared'
                            : 'Saved Web CORS Proxy URL for this profile',
                      ),
                    ),
                  );
                },
                child: const Text(
                  'Save',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ],
          ),
      ),
    );
    proxyCtrl.dispose();
    proxyFocus.dispose();
    cancelFocus.dispose();
    saveFocus.dispose();
  }

  Future<void> _quickAddCloudStreamRepoDialog() async {
    final urlCtrl = TextEditingController();
    final urlFocus = FocusNode();
    final cancelFocus = FocusNode();
    final fetchFocus = FocusNode();
    bool isFetching = false;
    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) => TvBackScope(
        canPop: true,
        onDismissOverlay: () {
          if (FloxTvBackCoordinator.tryDismissActiveTextInput(ctx)) {
            if (fetchFocus.canRequestFocus) fetchFocus.requestFocus();
            return true;
          }
          return false;
        },
        child: StatefulBuilder(
            builder: (context, setDlgState) => AlertDialog(
              backgroundColor: const Color(0xFF131824),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: _tvAccent),
              ),
              title: const Text(
                'Add CloudStream Repo & Plugins',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              content: SizedBox(
                width: 460,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    FloxTvDialogTextField(
                      controller: urlCtrl,
                      focusNode: urlFocus,
                      nextFocusNode: fetchFocus,
                      autofocus: true,
                      textInputAction: TextInputAction.done,
                      labelText: 'Repository URL (repo.json / CS.json)',
                      hintText: 'https://raw.githubusercontent.com/.../repo.json',
                    ),
                    if (isFetching) ...[
                      const SizedBox(height: 12),
                      const LinearProgressIndicator(color: _tvAccent),
                    ],
                  ],
                ),
              ),
              actions: [
                TextButton(
                  focusNode: cancelFocus,
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel',
                      style: TextStyle(color: Colors.white70)),
                ),
                ElevatedButton(
                  focusNode: fetchFocus,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _tvAccent,
                    foregroundColor: _tvBg,
                  ),
                  onPressed: isFetching
                      ? null
                      : () async {
                          final raw = urlCtrl.text.trim();
                          if (raw.isEmpty) return;
                          setDlgState(() => isFetching = true);
                          final msg = await FloxQrImportService
                              .installCloudStreamRepoUrl(
                            raw,
                          );
                          if (!ctx.mounted) return;
                          Navigator.pop(ctx);
                          setState(() {});
                          ScaffoldMessenger.of(context).showSnackBar(
                            SnackBar(
                              backgroundColor: _tvFocusFill,
                              content: Text(msg),
                            ),
                          );
                        },
                  child: const Text(
                    'Fetch Repo & Plugins',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
      ),
    );
    urlCtrl.dispose();
    urlFocus.dispose();
    cancelFocus.dispose();
    fetchFocus.dispose();
  }

  Future<void> _quickConnectKeyDialog() async {
    String selectedId = 'real_debrid';
    final keyCtrl = TextEditingController();
    final keyFocus = FocusNode();
    final cancelFocus = FocusNode();
    final saveFocus = FocusNode();
    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) => TvBackScope(
        canPop: true,
        onDismissOverlay: () {
          if (FloxTvBackCoordinator.tryDismissActiveTextInput(ctx)) {
            if (saveFocus.canRequestFocus) saveFocus.requestFocus();
            return true;
          }
          return false;
        },
        child: StatefulBuilder(
            builder: (context, setDlgState) => AlertDialog(
              backgroundColor: const Color(0xFF131824),
              shape: RoundedRectangleBorder(
                borderRadius: BorderRadius.circular(16),
                side: const BorderSide(color: _tvAccent),
              ),
              title: const Text(
                'Connect Debrid / Metadata Key',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.sectionHeaderSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              content: SizedBox(
                width: 440,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    DropdownButtonFormField<String>(
                      initialValue: selectedId,
                      dropdownColor: const Color(0xFF181E2E),
                      style: const TextStyle(
                          color: Colors.white,
                          fontSize: FloxTypography.bodyTitleSize),
                      decoration: const InputDecoration(labelText: 'Service'),
                      items: const [
                        DropdownMenuItem(
                          value: 'real_debrid',
                          child: Text('Real-Debrid'),
                        ),
                        DropdownMenuItem(value: 'torbox', child: Text('TorBox')),
                        DropdownMenuItem(
                          value: 'alldebrid',
                          child: Text('AllDebrid'),
                        ),
                        DropdownMenuItem(
                          value: 'premiumize',
                          child: Text('Premiumize'),
                        ),
                        DropdownMenuItem(
                          value: 'tmdb',
                          child: Text('TMDB Metadata'),
                        ),
                        DropdownMenuItem(value: 'trakt', child: Text('Trakt')),
                        DropdownMenuItem(value: 'simkl', child: Text('Simkl')),
                        DropdownMenuItem(
                            value: 'mdblist', child: Text('MDBList')),
                      ],
                      onChanged: (v) {
                        if (v != null) setDlgState(() => selectedId = v);
                      },
                    ),
                    const SizedBox(height: 12),
                    FloxTvDialogTextField(
                      controller: keyCtrl,
                      focusNode: keyFocus,
                      nextFocusNode: saveFocus,
                      textInputAction: TextInputAction.done,
                      labelText: 'API Key / Private Token',
                      hintText: 'Paste key here',
                      style: const TextStyle(
                        color: Colors.white,
                        fontFamily: 'monospace',
                        fontSize: FloxTypography.bodyTitleSize,
                      ),
                    ),
                  ],
                ),
              ),
              actions: [
                TextButton(
                  focusNode: cancelFocus,
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text('Cancel',
                      style: TextStyle(color: Colors.white70)),
                ),
                ElevatedButton(
                  focusNode: saveFocus,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _tvAccent,
                    foregroundColor: _tvBg,
                  ),
                  onPressed: () async {
                    final key = keyCtrl.text.trim();
                    if (key.isEmpty) return;
                    if (selectedId == 'tmdb') {
                      FloxSettingsStore.tmdbApiKey = key;
                      await FloxProfileStorage.saveConnections();
                    } else {
                      final conn = FloxSettingsStore.connectionById(selectedId);
                      conn.apiKey = key;
                      conn.isConnected = true;
                      conn.statusText = 'Connected';
                      await FloxProfileStorage.saveConnections();
                    }
                    FloxSettingsStore.notifySyncChanged();
                    if (!ctx.mounted) return;
                    Navigator.pop(ctx);
                    setState(() {});
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        backgroundColor: _tvFocusFill,
                        content: Text('Saved API key!'),
                      ),
                    );
                  },
                  child: const Text(
                    'Save Key',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ],
            ),
          ),
      ),
    );
    keyCtrl.dispose();
    keyFocus.dispose();
    cancelFocus.dispose();
    saveFocus.dispose();
  }

  Future<void> _openIptvPlaylistsScreen() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const FloxIptvPlaylistsScreen(),
      ),
    );
    if (mounted) {
      setState(() {
        FloxSettingsStore.syncIptvConnectionSummary();
      });
    }
  }

  Future<void> _openProfilesScreen({bool startInCreate = false}) async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const ProfileSelectionScreen(),
      ),
    );
    await _loadActiveProfile();
    if (startInCreate && mounted) {
      await Navigator.of(context).push(
        MaterialPageRoute(
          builder: (context) => const ProfileSelectionScreen(),
        ),
      );
    }
  }

  Future<void> _editCurrentProfileDialog() async {
    final current = _activeProfile ??
        FloxProfile(
          id: FloxProfileStorage.activeProfileId,
          name: 'Admin',
          tag: 'Admin • Full Access',
          role: ProfileRole.admin,
          color1Value: 0xFFF43F5E,
          color2Value: 0xFFFB7185,
          iconCodePoint: Icons.person_rounded.codePoint,
        );

    final nameController = TextEditingController(text: current.name);
    final pinController = TextEditingController(text: current.pin ?? '');
    final nameFocus = FocusNode();
    final pinFocus = FocusNode();
    final saveFocus = FocusNode();
    ProfileRole selectedRole = current.role;

    final updated = await showFloxDialogWithFocusRestore<FloxProfile>(
      context: context,
      builder: (ctx) => TvBackScope(
        canPop: true,
        onDismissOverlay: () {
          if (FloxTvBackCoordinator.tryDismissActiveTextInput(ctx)) {
            if (saveFocus.canRequestFocus) saveFocus.requestFocus();
            return true;
          }
          return false;
        },
        child: StatefulBuilder(
            builder: (context, setDialogState) {
              return AlertDialog(
                backgroundColor: const Color(0xFF131824),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(16),
                  side: const BorderSide(color: Colors.white12),
                ),
                title: Text(
                  'Edit ${current.name}',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.sectionHeaderSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                content: SizedBox(
                  width: 380,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      FloxTvDialogTextField(
                        controller: nameController,
                        focusNode: nameFocus,
                        nextFocusNode: pinFocus,
                        autofocus: true,
                        labelText: 'Profile Name',
                      ),
                      const SizedBox(height: 12),
                      DropdownButtonFormField<ProfileRole>(
                        initialValue: selectedRole,
                        dropdownColor: const Color(0xFF181E2E),
                        style: const TextStyle(
                          color: Colors.white,
                          fontSize: FloxTypography.bodyTitleSize,
                        ),
                        decoration: const InputDecoration(
                          labelText: 'Role',
                          labelStyle: TextStyle(color: Colors.white70),
                        ),
                        items: const [
                          DropdownMenuItem(
                            value: ProfileRole.admin,
                            child: Text('Admin'),
                          ),
                          DropdownMenuItem(
                            value: ProfileRole.member,
                            child: Text('Member'),
                          ),
                          DropdownMenuItem(
                            value: ProfileRole.kid,
                            child: Text('Kid'),
                          ),
                        ],
                        onChanged: (val) {
                          if (val != null) {
                            setDialogState(() => selectedRole = val);
                          }
                        },
                      ),
                      const SizedBox(height: 12),
                      FloxTvDialogTextField(
                        controller: pinController,
                        focusNode: pinFocus,
                        prevFocusNode: nameFocus,
                        nextFocusNode: saveFocus,
                        obscureText: true,
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.done,
                        labelText: 'PIN (optional — unlocks adult filters)',
                      ),
                    ],
                  ),
                ),
                actions: [
                  TextButton(
                    onPressed: () => Navigator.pop(ctx),
                    child: const Text(
                      'Cancel',
                      style: TextStyle(color: Colors.white70),
                    ),
                  ),
                  Focus(
                    focusNode: saveFocus,
                    child: ElevatedButton(
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _tvAccent,
                        foregroundColor: _tvBg,
                      ),
                      onPressed: () {
                        final name = nameController.text.trim();
                        if (name.isEmpty) return;
                        final pinText = pinController.text.trim();
                        Navigator.pop(
                          ctx,
                          current.copyWith(
                            name: name,
                            role: selectedRole,
                            pin: pinText.isEmpty ? null : pinText,
                            clearPin: pinText.isEmpty,
                            isAdultUnlocked: selectedRole == ProfileRole.kid
                                ? false
                                : (pinText.isEmpty ? true : current.isAdultUnlocked),
                          ),
                        );
                      },
                      child: const Text(
                        'Save changes',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ),
                ],
              );
            },
          ),
      ),
    );
    nameController.dispose();
    pinController.dispose();
    nameFocus.dispose();
    pinFocus.dispose();
    saveFocus.dispose();

    if (updated != null) {
      final profiles = await FloxProfileStorage.loadProfiles();
      final next = [
        for (final p in profiles)
          if (p.id == updated.id) updated else p,
      ];
      await FloxProfileStorage.saveProfiles(next);
      if (mounted) {
        setState(() => _activeProfile = updated);
      }
    }
  }

  Future<void> _openWebDavLoginScreen() async {
    await Navigator.of(context).push(
      MaterialPageRoute<void>(
        settings: const RouteSettings(name: 'Settings:WebDavLogin'),
        builder: (_) => FloxWebDavLoginScreen(
          initialConfig: _webDavSyncConfig,
          onConfigChanged: () {
            unawaited(_loadWebDavSyncConfig());
            if (mounted) setState(() {});
          },
        ),
      ),
    );
    if (mounted) {
      await _loadWebDavSyncConfig();
    }
  }

  Future<void> openConnectionDialog(ServiceConnectionItem item) async {
    if (item.id == 'iptv') {
      await _openIptvPlaylistsScreen();
      return;
    }
    if (item.id == 'webdav') {
      await _openWebDavLoginScreen();
      return;
    }

    final keyController = TextEditingController(text: item.apiKey);
    final urlController = TextEditingController(text: item.serverUrl);
    final userController = TextEditingController(text: item.username);
    final passController = TextEditingController(text: item.password);
    final urlFocus = FocusNode();
    final userFocus = FocusNode();
    final passFocus = FocusNode();
    final keyFocus = FocusNode();
    final cancelFocus = FocusNode();
    final saveFocus = FocusNode();

    final needsServerUrl = [
      'emby',
      'jellyfin',
      'sillo',
      'webdav',
      'jellyfin_emby_plex',
      'jackett_prowlarr',
    ].contains(item.id);
    final needsCredentials = [
      'emby',
      'jellyfin',
      'sillo',
      'webdav',
      'jellyfin_emby_plex',
      'easynews',
    ].contains(item.id);

    bool isVerifying = false;

    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) {
        return TvBackScope(
          canPop: true,
          onDismissOverlay: () {
            if (MediaQuery.viewInsetsOf(ctx).bottom > 0) {
              FocusScope.of(ctx).unfocus();
              SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
              if (saveFocus.canRequestFocus) saveFocus.requestFocus();
              return true;
            }
            return false;
          },
          child: StatefulBuilder(
              builder: (context, setDialogState) {
                return AlertDialog(
                  backgroundColor: const Color(0xFF131824),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(16),
                    side: const BorderSide(color: _tvAccent),
                  ),
                  title: Row(
                    children: [
                      Container(
                        width: 32,
                        height: 32,
                        alignment: Alignment.center,
                        decoration: BoxDecoration(
                          color: _tvFocusFill,
                          borderRadius: BorderRadius.circular(8),
                        ),
                        child: Text(
                          item.badgeCode,
                          style: const TextStyle(
                            color: _tvAccent,
                            fontWeight: FontWeight.w800,
                            fontSize: FloxTypography.bodyTitleSize,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: Text(
                          'Connect ${item.name}',
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: FloxTypography.sectionHeaderSize,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ),
                    ],
                  ),
                  content: SizedBox(
                    width: 440,
                    child: SingleChildScrollView(
                      child: Column(
                        mainAxisSize: MainAxisSize.min,
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          if (needsServerUrl) ...[
                            Text(
                              'Server URL (HTTP/HTTPS, port, sslip.io)',
                              style: TextStyle(
                                color: Colors.white.withValues(alpha: 0.7),
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                            const SizedBox(height: 6),
                            FloxTvDialogTextField(
                              controller: urlController,
                              focusNode: urlFocus,
                              nextFocusNode:
                                  needsCredentials ? userFocus : keyFocus,
                              autofocus: true,
                              hintText: 'https://192-168-1-50.sslip.io:8920',
                            ),
                            const SizedBox(height: 12),
                          ],
                          if (needsCredentials) ...[
                            Row(
                              children: [
                                Expanded(
                                  child: FloxTvDialogTextField(
                                    controller: userController,
                                    focusNode: userFocus,
                                    prevFocusNode:
                                        needsServerUrl ? urlFocus : null,
                                    nextFocusNode: passFocus,
                                    labelText: 'Username (optional)',
                                  ),
                                ),
                                const SizedBox(width: 10),
                                Expanded(
                                  child: FloxTvDialogTextField(
                                    controller: passController,
                                    focusNode: passFocus,
                                    prevFocusNode: userFocus,
                                    nextFocusNode: keyFocus,
                                    obscureText: true,
                                    labelText: 'Password (optional)',
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 12),
                          ],
                          Text(
                            item.apiHint,
                            style: TextStyle(
                              color: Colors.white.withValues(alpha: 0.7),
                              fontSize: FloxTypography.bodyTitleSize,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                          const SizedBox(height: 6),
                          FloxTvDialogTextField(
                            controller: keyController,
                            focusNode: keyFocus,
                            prevFocusNode: needsCredentials
                                ? passFocus
                                : (needsServerUrl ? urlFocus : null),
                            nextFocusNode: saveFocus,
                            autofocus: !needsServerUrl,
                            textInputAction: TextInputAction.done,
                            style: const TextStyle(
                              color: Colors.white,
                              fontSize: FloxTypography.bodyTitleSize,
                              fontFamily: 'monospace',
                            ),
                            decoration: InputDecoration(
                              hintText: '••••••••••••••••••••••••',
                              hintStyle: TextStyle(
                                color: Colors.white.withValues(alpha: 0.3),
                              ),
                              filled: true,
                              fillColor: _tvBg,
                              enabledBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                  color: _tvAccent,
                                  width: 1.4,
                                ),
                              ),
                              focusedBorder: OutlineInputBorder(
                                borderRadius: BorderRadius.circular(10),
                                borderSide: const BorderSide(
                                  color: _tvAccent,
                                  width: 2,
                                ),
                              ),
                            ),
                          ),
                          if (item.helpUrl.isNotEmpty) ...[
                            const SizedBox(height: 8),
                            Text(
                              'Get your token at: ${item.helpUrl}',
                              style: const TextStyle(
                                color: _tvAccent,
                                fontSize: FloxTypography.subtitleSize,
                              ),
                            ),
                          ],
                          if (isVerifying) ...[
                            const SizedBox(height: 12),
                            const LinearProgressIndicator(
                              color: _tvAccent,
                              backgroundColor: Colors.white10,
                            ),
                          ],
                        ],
                      ),
                    ),
                  ),
                  actions: [
                    if (item.isConnected)
                      TextButton(
                        onPressed: () {
                          setState(() {
                            item.apiKey = '';
                            item.serverUrl = '';
                            item.username = '';
                            item.password = '';
                            item.isConnected = false;
                            item.statusText = 'Not connected';
                          });
                          FloxProfileStorage.saveConnections();
                          FloxSettingsStore.notifySyncChanged();
                          Navigator.pop(ctx);
                        },
                        child: const Text(
                          'Disconnect',
                          style: TextStyle(color: Color(0xFFF87171)),
                        ),
                      ),
                    TextButton(
                      focusNode: cancelFocus,
                      onPressed: () => Navigator.pop(ctx),
                      child: const Text(
                        'Cancel',
                        style: TextStyle(color: Colors.white70),
                      ),
                    ),
                    ElevatedButton(
                      focusNode: saveFocus,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: _tvAccent,
                        foregroundColor: _tvBg,
                      ),
                      onPressed: isVerifying
                          ? null
                          : () async {
                              final token = keyController.text.trim();
                              final rawSrv = urlController.text.trim();
                              final srv = rawSrv.isNotEmpty
                                  ? FloxIptvIngestionService
                                      .normalizeServerBase(rawSrv)
                                  : '';
                              final usr = userController.text.trim();
                              final pwd = passController.text.trim();
                              if (token.isEmpty &&
                                  srv.isEmpty &&
                                  usr.isEmpty) {
                                return;
                              }

                              setDialogState(() => isVerifying = true);
                              final verifiedLabel = await verifyProviderToken(
                                providerId: item.id,
                                token: token,
                                serverUrl: srv,
                                username: usr,
                                password: pwd,
                              );
                              setDialogState(() => isVerifying = false);

                              setState(() {
                                item.apiKey = token;
                                item.serverUrl = srv;
                                item.username = usr;
                                item.password = pwd;
                                item.isConnected = true;
                                item.statusText = verifiedLabel;
                              });
                              await FloxProfileStorage.saveConnections();
                              FloxSettingsStore.notifySyncChanged();

                              if (ctx.mounted) Navigator.pop(ctx);
                            },
                      child: const Text(
                        'Save & Verify',
                        style: TextStyle(fontWeight: FontWeight.w800),
                      ),
                    ),
                  ],
                );
              },
            ),
        );
      },
    );
    keyController.dispose();
    urlController.dispose();
    userController.dispose();
    passController.dispose();
    urlFocus.dispose();
    userFocus.dispose();
    passFocus.dispose();
    keyFocus.dispose();
    cancelFocus.dispose();
    saveFocus.dispose();
  }

  Future<String> verifyProviderToken({
    required String providerId,
    required String token,
    required String serverUrl,
    String username = '',
    String password = '',
  }) async {
    try {
      if ((providerId == 'emby' ||
              providerId == 'jellyfin' ||
              providerId == 'jellyfin_emby_plex') &&
          serverUrl.isNotEmpty) {
        final base = FloxIptvIngestionService.normalizeServerBase(serverUrl);
        final headers = <String, String>{
          'Accept': 'application/json',
          'Content-Type': 'application/json',
          'X-Emby-Authorization':
              'MediaBrowser Client="FLOX", Device="FireTV", DeviceId="flox-tv", Version="1.0.0"${token.isNotEmpty ? ', Token="$token"' : ''}',
          if (token.isNotEmpty) 'X-Emby-Token': token,
        };
        if (token.isNotEmpty) {
          final res = await FloxIptvIngestionService.resilientGet(
            '$base/System/Info',
            extraHeaders: headers,
            timeout: const Duration(seconds: 7),
          );
          if (res.statusCode == 200) {
            final info = jsonDecode(res.body);
            final srvName = (info is Map ? info['ServerName'] : null)
                    ?.toString()
                    .trim() ??
                '';
            return srvName.isNotEmpty
                ? 'Connected ($srvName)'
                : 'Connected (API Key)';
          }
        }
        if (username.isNotEmpty) {
          final authRes = await FloxIptvIngestionService.resilientPost(
            '$base/Users/AuthenticateByName',
            headers: headers,
            body: jsonEncode({'Username': username, 'Pw': password}),
            timeout: const Duration(seconds: 7),
          );
          if (authRes.statusCode == 200) {
            return 'Connected ($username)';
          }
        }
        final pubRes = await FloxIptvIngestionService.resilientGet(
          '$base/System/Info/Public',
          extraHeaders: headers,
          timeout: const Duration(seconds: 6),
        );
        if (pubRes.statusCode == 200) {
          return 'Connected (Server Reachable)';
        }
      } else if (providerId == 'real_debrid' && token.isNotEmpty) {
        final uri = Uri.https('api.real-debrid.com', '/rest/1.0/user');
        final res = await http.get(
          uri,
          headers: {'Authorization': 'Bearer $token'},
        ).timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final user = (data['username'] ?? 'Premium').toString();
          return 'Connected ($user)';
        }
      } else if (providerId == 'torbox' && token.isNotEmpty) {
        final uri = Uri.https('api.torbox.app', '/v1/api/user/me');
        final res = await http.get(
          uri,
          headers: {'Authorization': 'Bearer $token'},
        ).timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          return 'Connected (TorBox Active)';
        }
      } else if (providerId == 'alldebrid' && token.isNotEmpty) {
        final uri = Uri.https(
          'api.alldebrid.com',
          '/v4/user',
          {'agent': 'FLOX', 'apikey': token},
        );
        final res = await http.get(uri).timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          return 'Connected (AllDebrid Active)';
        }
      } else if (providerId == 'premiumize' && token.isNotEmpty) {
        final uri = Uri.https(
          'www.premiumize.me',
          '/api/account/info',
          {'apikey': token},
        );
        final res = await http.get(uri).timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body);
          if (data is Map && data['status'] == 'success') {
            return 'Connected (Premiumize Active)';
          }
        }
      } else if (providerId == 'easynews' &&
          username.trim().isNotEmpty &&
          password.trim().isNotEmpty) {
        return 'Connected (EasyNews ${username.trim()})';
      } else if (providerId == 'mdblist' && token.isNotEmpty) {
        final uri = Uri.https('api.mdblist.com', '/user', {'apikey': token});
        final res = await http.get(uri).timeout(const Duration(seconds: 4));
        if (res.statusCode == 200) {
          final data = jsonDecode(res.body) as Map<String, dynamic>;
          final user = (data['username'] ?? 'Active').toString();
          return 'Connected ($user)';
        }
      }
    } catch (_) {}
    return 'Connected';
  }

  Future<void> _openTrackingConfigScreen() async {
    await Navigator.of(context).push(
      MaterialPageRoute(
        builder: (context) => const FloxTrackingSettingsScreen(),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _openTrackerServiceScreen(ServiceConnectionItem item) async {
    final pairingKey = FloxSettingsStore.profilePairingKey;
    final cleanCode = pairingKey.replaceAll('-', '');
    final baseUrl = _syncBaseUrl;
    final trackerQrUrl =
        '$baseUrl/?code=$cleanCode&device=AFTKA&section=trackers';

    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) {
        _activeQrDialogContext = ctx;
        return TvBackScope(
          canPop: true,
          child: Dialog(
          backgroundColor: const Color(0xFF0E131F),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: const BorderSide(color: _tvAccent),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 520),
            child: Padding(
              padding: const EdgeInsets.all(22),
              child: FocusTraversalGroup(
                policy: OrderedTraversalPolicy(),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 34,
                          height: 34,
                          decoration: BoxDecoration(
                            color: _tvAccent.withValues(alpha: 0.16),
                            borderRadius: BorderRadius.circular(9),
                          ),
                          child: Center(
                            child: Text(
                              item.badgeCode,
                              style: const TextStyle(
                                color: _tvAccent,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                '${item.name} • Tracker QR Sync',
                                style: const TextStyle(
                                  color: Colors.white,
                                  fontSize: FloxTypography.sectionHeaderSize,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                              Text(
                                'Scan on phone to link Trakt, Simkl & MDBList only',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.6),
                                  fontSize: FloxTypography.subtitleSize,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        ExcludeFocus(
                          child: Container(
                            width: 152,
                            height: 152,
                            padding: const EdgeInsets.all(6),
                            decoration: BoxDecoration(
                              color: Colors.white,
                              borderRadius: BorderRadius.circular(12),
                            ),
                            child: QrImageView(
                              data: trackerQrUrl,
                              version: QrVersions.auto,
                              size: 140,
                              backgroundColor: Colors.white,
                              padding: const EdgeInsets.all(6),
                              errorCorrectionLevel: QrErrorCorrectLevel.M,
                            ),
                          ),
                        ),
                        const SizedBox(width: 16),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'LINK CODE: $pairingKey',
                                style: const TextStyle(
                                  color: _tvAccent,
                                  fontFamily: 'monospace',
                                  fontSize: FloxTypography.sectionHeaderSize,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.8,
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                item.isConnected
                                    ? 'Connected (${item.statusText})'
                                    : 'Not yet linked • auto-updates in 3s after Save Trackers on phone',
                                style: TextStyle(
                                  color: item.isConnected
                                      ? const Color(0xFF34D399)
                                      : Colors.white70,
                                  fontSize: FloxTypography.subtitleSize,
                                  fontWeight: FontWeight.w600,
                                ),
                              ),
                              const SizedBox(height: 8),
                              Text(
                                trackerQrUrl,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.48),
                                  fontSize: FloxTypography.badgeSize,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 16),
                    Row(
                      mainAxisAlignment: MainAxisAlignment.end,
                      children: [
                        FloxTvFocusable(
                          borderRadius: BorderRadius.circular(9),
                          onTap: () async {
                            Navigator.pop(ctx);
                            await Navigator.of(context).push(
                              MaterialPageRoute(
                                builder: (context) => FloxTrackerDetailScreen(
                                  service: item,
                                  onVerify: (token) => verifyProviderToken(
                                    providerId: item.id,
                                    token: token,
                                    serverUrl: '',
                                  ),
                                ),
                              ),
                            );
                            if (mounted) setState(() {});
                          },
                          builder: (c, f) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 13,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: f ? _tvFocusFill : const Color(0xFF141824),
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(
                                color: f ? _tvAccent : Colors.white24,
                              ),
                            ),
                            child: const Text(
                              'Manual Token / Status',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        FloxTvFocusable(
                          borderRadius: BorderRadius.circular(9),
                          onTap: () => Navigator.pop(ctx),
                          builder: (c, f) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 8,
                            ),
                            decoration: BoxDecoration(
                              color: f ? _tvAccent : _tvFocusFill,
                              borderRadius: BorderRadius.circular(9),
                              border: Border.all(color: _tvAccent),
                            ),
                            child: Text(
                              'Close',
                              style: TextStyle(
                                color: f ? _tvBg : Colors.white,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      );
      },
    ).whenComplete(() => _activeQrDialogContext = null);
    if (mounted) setState(() {});
  }

  Future<void> _loadLastExitDiagnostic() async {
    final breadcrumb = await FloxPlayerService.readExitBreadcrumb();
    String osReason = '';
    if (!kIsWeb && defaultTargetPlatform == TargetPlatform.android) {
      try {
        const ch = MethodChannel('com.flox.app.flox/system');
        osReason = (await ch.invokeMethod<String>('getLastExitReason')) ?? '';
      } catch (_) {}
    }
    final parts = <String>[];
    if (osReason.trim().isNotEmpty) parts.add('OS: ${osReason.trim()}');
    if (breadcrumb.trim().isNotEmpty) parts.add('Last: ${breadcrumb.trim()}');
    if (!mounted) return;
    setState(() {
      _lastExitDiagnostic = parts.isEmpty ? 'Clean / None recorded' : parts.join('  |  ');
    });
  }

  Widget _buildLastExitReasonLine() {
    final text = _lastExitDiagnostic.isEmpty
        ? 'Clean / None recorded'
        : _lastExitDiagnostic;
    return Padding(
      padding: const EdgeInsets.fromLTRB(4, 8, 4, 2),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(
            'Last Exit Reason: $text',
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: TextStyle(
              color: Colors.white.withValues(alpha: 0.55),
              fontSize: 11.5,
              fontWeight: FontWeight.w500,
            ),
          ),
          const SizedBox(height: 6),
          ValueListenableBuilder<int>(
            valueListenable: FloxPlayerService.instance.vodStallCount,
            builder: (context, _, _) => Text(
              'Last VOD Stalls: ${FloxPlayerService.instance.lastVodStallsSummary}',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.55),
                fontSize: 11.5,
                fontWeight: FontWeight.w500,
              ),
            ),
          ),
          const SizedBox(height: 6),
          ValueListenableBuilder<int>(
            valueListenable: FloxArtworkDiagnostics.revision,
            builder: (context, _, _) => Row(
              children: [
                Expanded(
                  child: Text(
                    'Artwork Health: ${FloxArtworkDiagnostics.summaryLine}',
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.55),
                      fontSize: 11.5,
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                const SizedBox(width: 8),
                TextButton(
                  onPressed: () {
                    FloxArtworkDiagnostics.clearImageCache();
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      const SnackBar(
                        content: Text('Image cache cleared'),
                        duration: Duration(seconds: 2),
                      ),
                    );
                  },
                  style: TextButton.styleFrom(
                    padding: const EdgeInsets.symmetric(
                        horizontal: 10, vertical: 4),
                    minimumSize: Size.zero,
                    tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                  ),
                  child: const Text(
                    'Clear Image Cache',
                    style: TextStyle(fontSize: 11.5),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Future<void> _openTmdbKeyDialog() async {
    final returnNode = FocusManager.instance.primaryFocus;
    final controller =
        TextEditingController(text: FloxSettingsStore.tmdbApiKey);
    final inputFocusNode = FocusNode(debugLabel: 'tmdb_key_input');
    final cancelFocusNode = FocusNode(debugLabel: 'tmdb_key_cancel');
    final saveFocusNode = FocusNode(debugLabel: 'tmdb_key_save');

    Future<void> submitSave(BuildContext dialogCtx) async {
      setState(() {
        FloxSettingsStore.tmdbApiKey = controller.text.trim();
      });
      await FloxProfileStorage.saveConnections();
      FloxSettingsStore.notifySyncChanged();
      if (dialogCtx.mounted) Navigator.pop(dialogCtx);
    }

    await showFloxDialogWithFocusRestore<void>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => TvBackScope(
        canPop: true,
        onDismissOverlay: () {
          if (FloxTvBackCoordinator.tryDismissActiveTextInput(ctx)) {
            if (saveFocusNode.canRequestFocus) {
              saveFocusNode.requestFocus();
            }
            return true;
          }
          return false;
        },
        child: AlertDialog(
            backgroundColor: const Color(0xFF131824),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(16),
              side: const BorderSide(color: _tvAccent),
            ),
            title: const Text(
              'TMDB API Key (v3 Read Access)',
              style: TextStyle(
                color: Colors.white,
                fontSize: FloxTypography.sectionHeaderSize,
                fontWeight: FontWeight.w800,
              ),
            ),
            content: SizedBox(
              width: 440,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Enables actor headshots, character names, clearlogos, studios, JustWatch availability, and real viewer reviews.',
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.65),
                      fontSize: FloxTypography.bodyTitleSize,
                    ),
                  ),
                  const SizedBox(height: 12),
                  FloxTvDialogTextField(
                    controller: controller,
                    focusNode: inputFocusNode,
                    nextFocusNode: saveFocusNode,
                    autofocus: true,
                    textInputAction: TextInputAction.done,
                    labelText: 'TMDB API Key',
                    hintText: 'Paste your 32-character TMDB API key',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: FloxTypography.bodyTitleSize,
                      fontFamily: 'monospace',
                    ),
                  ),
                  const SizedBox(height: 8),
                  const Text(
                    'Get a free key at: https://www.themoviedb.org/settings/api',
                    style: TextStyle(
                      color: _tvAccent,
                      fontSize: FloxTypography.subtitleSize,
                    ),
                  ),
                ],
              ),
            ),
            actions: [
              Focus(
                canRequestFocus: false,
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.arrowUp &&
                      inputFocusNode.canRequestFocus) {
                    inputFocusNode.requestFocus();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: TextButton(
                  focusNode: cancelFocusNode,
                  onPressed: () => Navigator.pop(ctx),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(color: Colors.white70),
                  ),
                ),
              ),
              Focus(
                canRequestFocus: false,
                onKeyEvent: (node, event) {
                  if (event is KeyDownEvent &&
                      event.logicalKey == LogicalKeyboardKey.arrowUp &&
                      inputFocusNode.canRequestFocus) {
                    inputFocusNode.requestFocus();
                    return KeyEventResult.handled;
                  }
                  return KeyEventResult.ignored;
                },
                child: ElevatedButton(
                  focusNode: saveFocusNode,
                  style: ElevatedButton.styleFrom(
                    backgroundColor: _tvAccent,
                    foregroundColor: _tvBg,
                  ),
                  onPressed: () => submitSave(ctx),
                  child: const Text(
                    'Save',
                    style: TextStyle(fontWeight: FontWeight.w800),
                  ),
                ),
              ),
            ],
          ),
      ),
    );

    controller.dispose();
    inputFocusNode.dispose();
    cancelFocusNode.dispose();
    saveFocusNode.dispose();
    if (returnNode != null && mounted) {
      WidgetsBinding.instance.addPostFrameCallback((_) {
        safeRequestFocus(returnNode, isMounted: () => mounted);
      });
    }
  }

  Widget _buildUnifiedSubPillBar(
    List<({String label, IconData icon})> items,
    int activeIndex,
    List<FocusNode> focusNodes,
    ValueChanged<int> onSelect, {
    required VoidCallback onMoveDown,
  }) {
    return Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: FocusTraversalGroup(
        policy: OrderedTraversalPolicy(),
        child: SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          clipBehavior: Clip.none,
          child: Row(
            children: [
              for (var i = 0; i < items.length; i++) ...[
                if (i > 0) const SizedBox(width: 8),
                FocusTraversalOrder(
                  order: NumericFocusOrder(i.toDouble() + 1),
                  child: FloxSlantedPill(
                    focusNode: i < focusNodes.length ? focusNodes[i] : null,
                    label: items[i].label,
                    icon: items[i].icon,
                    isSelected: activeIndex == i,
                    fontSize: 11.5,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 7,
                    ),
                    onTap: () => onSelect(i),
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent &&
                          event is! KeyRepeatEvent) {
                        return KeyEventResult.ignored;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
                        _focusCategoryNode(_safeSelectedIndex);
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowLeft) {
                        if (i > 0 && i - 1 < focusNodes.length) {
                          _focusNodeWithScroll(
                            focusNodes[i - 1],
                            alignment: 0.5,
                          );
                        }
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowRight) {
                        if (i + 1 < items.length &&
                            i + 1 < focusNodes.length) {
                          _focusNodeWithScroll(
                            focusNodes[i + 1],
                            alignment: 0.5,
                          );
                        }
                        return KeyEventResult.handled;
                      }
                      if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
                        onMoveDown();
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                  ),
                ),
              ],
            ],
          ),
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final safeIdx = _safeSelectedIndex;
    final activeCategory = navEntries[safeIdx];
    final isStandaloneRoute = widget.onOpenSportsHub == null;

    Widget content = Scaffold(
      backgroundColor: FloxExtendedSettingsStore.effectiveBackground,
      body: SafeArea(
        child: Padding(
          padding: EdgeInsets.fromLTRB(28, isStandaloneRoute ? 24 : 20, 28, 12),
          child: FocusTraversalGroup(
            policy: OrderedTraversalPolicy(),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                // Single top row: Pinned Back + Home + slanted #00D4FF cyan tabs
                SizedBox(
                  height: 44,
                  child: FocusTraversalGroup(
                    policy: OrderedTraversalPolicy(),
                    child: Row(
                      children: [
                        FloxInnerBackHomeHeader(
                          backFocusNode: _headerBackNode,
                          homeFocusNode: _headerHomeNode,
                          onBack: isStandaloneRoute
                              ? () => Navigator.of(context).maybePop()
                              : widget.onBackToHome,
                          onHome: isStandaloneRoute
                              ? () => Navigator.of(context)
                                  .popUntil((route) => route.isFirst)
                              : widget.onBackToHome,
                          onMoveRight: () => _focusCategoryNode(0),
                          onMoveDown: _focusRightPane,
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: SingleChildScrollView(
                            scrollDirection: Axis.horizontal,
                            clipBehavior: Clip.none,
                            child: Row(
                              children: [
                                for (var i = 0; i < navEntries.length; i++) ...[
                                  if (i > 0) const SizedBox(width: 10),
                                  FocusTraversalOrder(
                                    order: NumericFocusOrder(i.toDouble() + 1),
                                    child: FloxSlantedPill(
                                      focusNode: _categoryFocusNodes[i],
                                      autofocus: i == safeIdx,
                                      label: navEntries[i].title,
                                      icon: navEntries[i].icon,
                                      isSelected: safeIdx == i,
                                      fontSize: 12.0,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 16,
                                        vertical: 9,
                                      ),
                                      onTap: () {
                                        _focusCategoryNode(i);
                                        if (selectedCategoryIndex != i) {
                                          setState(
                                              () => selectedCategoryIndex = i);
                                        }
                                        if (i == 1 || i == 4) {
                                          Future.microtask(
                                            () => _fetchAndApplyVercelSync(
                                              onlyIfNewer: true,
                                              showErrors: false,
                                            ),
                                          );
                                        }
                                      },
                                      onKeyEvent: (_, event) {
                                        if (event is! KeyDownEvent &&
                                            event is! KeyRepeatEvent) {
                                          return KeyEventResult.ignored;
                                        }
                                        if (event.logicalKey ==
                                            LogicalKeyboardKey.arrowLeft) {
                                          if (i > 0) {
                                            final prev = i - 1;
                                            setState(() =>
                                                selectedCategoryIndex = prev);
                                            _focusCategoryNode(prev);
                                          } else if (_headerHomeNode
                                                  .canRequestFocus &&
                                              _headerHomeNode.context != null) {
                                            _headerHomeNode.requestFocus();
                                          }
                                          return KeyEventResult.handled;
                                        }
                                        if (event.logicalKey ==
                                                LogicalKeyboardKey.arrowRight &&
                                            i < navEntries.length - 1) {
                                          final next = i + 1;
                                          setState(() =>
                                              selectedCategoryIndex = next);
                                          _focusCategoryNode(next);
                                          return KeyEventResult.handled;
                                        }
                                        if (event.logicalKey ==
                                            LogicalKeyboardKey.arrowDown) {
                                          _focusRightPane();
                                          return KeyEventResult.handled;
                                        }
                                        return KeyEventResult.ignored;
                                      },
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(width: 10),
                        OmAiOrbPillButton(
                          height: 36,
                          onTap: () => showOmAiOverlay(
                            context: context,
                            currentScreenContext: OmAiScreenContext.home,
                            routeLabel: 'Settings',
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
                const SizedBox(height: 12),
                Expanded(
                  child: FloxCurvedPanel(
                    padding: const EdgeInsets.all(16),
                    radius: 18,
                    child: Focus(
                      focusNode: _rightPaneScopeNode,
                      canRequestFocus: false,
                      onKeyEvent: (_, event) {
                        if (event is KeyDownEvent &&
                            isTvBackKey(event.logicalKey) &&
                            (_rightPaneScopeNode.hasFocus ||
                                _paneBodyScopeNode.hasFocus)) {
                          if (FloxTvBackCoordinator.tryDismissActiveTextInput(
                            context,
                          )) {
                            return KeyEventResult.handled;
                          }
                          if (_focusCategoryNode(safeIdx)) {
                            return KeyEventResult.handled;
                          }
                        }
                        return KeyEventResult.ignored;
                      },
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          if (_buildSubTabBarForCategory(safeIdx)
                              case final subBar?)
                            subBar,
                          Expanded(
                            child: _wrapPaneBody(
                              KeyedSubtree(
                                key: ValueKey<String>(
                                  '${activeCategory.title}_${_activeSubIndexForCategory(safeIdx)}',
                                ),
                                child: switch (safeIdx) {
                                  0 => switch (_generalSubIndex) {
                                      1 => const FloxAppearancePane(),
                                      2 => const FloxHomeAndDisplayPane(),
                                      3 => const FloxCollectionsPane(),
                                      _ => buildConfigurationPane(),
                                    },
                                  1 => _sourcesSubIndex.clamp(0, 1) == 1
                                      ? buildTrackersPane()
                                      : buildLiveTvPane(),
                                  2 => FloxAddonsManagerPane(
                                      showHeaderNav: false,
                                      autofocusInitialControl: false,
                                      onMoveUpToTopTabs: () =>
                                          _focusCategoryNode(
                                              _safeSelectedIndex),
                                    ),
                                  3 => FloxPlaybackPane(
                                      firstFocusNode: _playbackFirstFocusNode,
                                      onMoveUpToTopTabs: () =>
                                          _focusCategoryNode(
                                              _safeSelectedIndex),
                                    ),
                                  4 => _networkSubIndex.clamp(0, 1) == 1
                                      ? FloxMetadataPane(
                                          onEditTmdbKey: _openTmdbKeyDialog,
                                        )
                                      : buildConnectionsPane(),
                                  5 => FloxDevicesBackupSettingsPane(
                                      onMoveUpToTopTabs: () =>
                                          _focusCategoryNode(
                                              _safeSelectedIndex),
                                    ),
                                  6 => buildProfilesPane(),
                                  7 => Column(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.stretch,
                                      children: [
                                        const Expanded(child: FloxAboutPane()),
                                        _buildLastExitReasonLine(),
                                      ],
                                    ),
                                  _ => buildConfigurationPane(),
                                },
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                  ),
                ),
                Padding(
                  padding: const EdgeInsets.only(top: 6, right: 6),
                  child: Align(
                    alignment: Alignment.centerRight,
                    child: ValueListenableBuilder<FloxAppVersionInfo>(
                      valueListenable: FloxVersionService.instance.versionNotifier,
                      builder: (_, info, _) => Text(
                        info.buildStamp,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          color: Colors.white.withValues(alpha: 0.48),
                          fontSize: FloxTypography.badgeSize,
                          fontWeight: FontWeight.w600,
                          letterSpacing: 0.35,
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
    );
    if (isStandaloneRoute) {
      return TvBackScope(
        canPop: false,
        onDismissOverlay: FloxTvBackCoordinator.dispatchTopHandler,
        child: content,
      );
    }
    return content;
  }

  Future<void> _openFirebaseVaultDialog() async {
    await showFloxDialogWithFocusRestore<void>(
      context: context,
      builder: (ctx) => FloxFirebaseVaultDialog(
        onStateChanged: () {
          if (mounted) {
            setState(() {
              _activeProfile = FloxProfileStorage.activeProfileNotifier.value;
            });
          }
        },
        onShowMessage: (ok, message) {
          if (!mounted) return;
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(
              behavior: SnackBarBehavior.floating,
              backgroundColor:
                  ok ? const Color(0xFF0F2922) : const Color(0xFF7F1D1D),
              content: Text(
                message,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  Widget buildConfigurationPane() {
    final pairingKey = FloxSettingsStore.profilePairingKey;
    final cleanCode = pairingKey.replaceAll('-', '');
    final baseUrl = FloxSettingsStore.webConfiguratorBaseUrl.endsWith('/')
        ? FloxSettingsStore.webConfiguratorBaseUrl.substring(
            0,
            FloxSettingsStore.webConfiguratorBaseUrl.length - 1,
          )
        : FloxSettingsStore.webConfiguratorBaseUrl;
    final qrPayload = '$baseUrl/?code=$cleanCode&device=AFTKA';
    final displayHost = baseUrl
        .replaceFirst('https://', '')
        .replaceFirst('http://', '');
    final isLinked = FloxSettingsStore.linkedAccountEmail.trim().isNotEmpty;
    final profileName = _activeProfile?.name ?? 'Admin';

    return Scrollbar(
      controller: _configScrollController,
      thumbVisibility: true,
      trackVisibility: true,
      thickness: 8,
      radius: const Radius.circular(6),
      child: ListView(
        controller: _configScrollController,
        padding: const EdgeInsets.only(right: 12),
        children: [
          const Text(
            'CONFIGURATION',
          style: TextStyle(
            color: _tvAccent,
            fontSize: FloxTypography.badgeSize,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 3),
        const Text(
          'Mobile QR Companion & Fire TV Keyboard',
          style: TextStyle(
            color: Colors.white,
            fontSize: FloxTypography.sectionHeaderSize,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          'Configure via your phone browser or directly with the Fire TV keyboard below.',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.58),
            fontSize: FloxTypography.bodyTitleSize,
          ),
        ),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            _TvFocusableContainer(
              onTap: _openSignInWithQrDialog,
              builder: (context, focused) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: focused ? _tvAccent : _tvFocusFill,
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: _tvAccent,
                    width: focused ? 2.0 : 1.0,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.qr_code_2_rounded,
                      size: 15,
                      color: focused ? _tvBg : _tvAccent,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Full QR Screen',
                      style: TextStyle(
                        color: focused ? _tvBg : Colors.white,
                        fontSize: FloxTypography.bodyTitleSize,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            _TvFocusableContainer(
              onTap: _syncFromCloudPairingKey,
              builder: (context, focused) => Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 14,
                  vertical: 9,
                ),
                decoration: BoxDecoration(
                  color: focused ? _tvFocusFill : const Color(0xFF141824),
                  borderRadius: BorderRadius.circular(9),
                  border: Border.all(
                    color: focused ? _tvAccent : Colors.white24,
                    width: focused ? 2.0 : 1.0,
                  ),
                ),
                child: Row(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Icon(
                      Icons.sync_rounded,
                      size: 15,
                      color: focused ? _tvAccent : Colors.white70,
                    ),
                    const SizedBox(width: 6),
                    Text(
                      'Sync Now',
                      style: TextStyle(
                        color: focused ? _tvAccent : Colors.white70,
                        fontSize: FloxTypography.bodyTitleSize,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                  ],
                ),
              ),
            ),
            ListenableBuilder(
              listenable: FloxFirebaseVaultService.instance,
              builder: (_, _) {
                final vault = FloxFirebaseVaultService.instance;
                return _TvFocusableContainer(
                  onTap: _openFirebaseVaultDialog,
                  builder: (context, focused) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 9,
                    ),
                    decoration: BoxDecoration(
                      color: focused
                          ? const Color(0xFF34D399)
                          : (vault.isSignedIn
                              ? const Color(0xFF0F2922)
                              : const Color(0xFF141824)),
                      borderRadius: BorderRadius.circular(9),
                      border: Border.all(
                        color: focused
                            ? Colors.white
                            : const Color(0xFF34D399).withValues(alpha: 0.65),
                        width: focused ? 2.0 : 1.2,
                      ),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(
                          vault.isSignedIn
                              ? Icons.cloud_done_rounded
                              : Icons.cloud_sync_rounded,
                          size: 15,
                          color: focused
                              ? const Color(0xFF0A111F)
                              : const Color(0xFF34D399),
                        ),
                        const SizedBox(width: 6),
                        Text(
                          vault.isSignedIn
                              ? 'Cloud Vault (${vault.signedInEmail})'
                              : 'Shared Cloud Vault (Firebase)',
                          style: TextStyle(
                            color: focused
                                ? const Color(0xFF0A111F)
                                : Colors.white,
                            fontSize: FloxTypography.bodyTitleSize,
                            fontWeight: FontWeight.w800,
                          ),
                        ),
                      ],
                    ),
                  ),
                );
              },
            ),
            if (isLinked || FloxFirebaseVaultService.instance.isSignedIn)
              _TvFocusableContainer(
                onTap: () async {
                  await FloxFirebaseVaultService.instance.signOut();
                  if (mounted) {
                    setState(() {
                      FloxSettingsStore.linkedAccountEmail = '';
                      FloxSettingsStore.lastSyncedAt = '';
                    });
                  }
                },
                builder: (context, focused) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 9,
                  ),
                  decoration: BoxDecoration(
                    color: focused
                        ? const Color(0xFF7F1D1D)
                        : const Color(0xFF141824),
                    borderRadius: BorderRadius.circular(9),
                    border: Border.all(
                      color: focused ? const Color(0xFFF87171) : Colors.white24,
                    ),
                  ),
                  child: const Text(
                    'Sign Out',
                    style: TextStyle(
                      color: Color(0xFFF87171),
                      fontSize: FloxTypography.bodyTitleSize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, constraints) {
            final sideBySide = constraints.maxWidth >= 680;
            final qrPanel = ExcludeFocus(
              child: Container(
                padding: const EdgeInsets.all(16),
                decoration: BoxDecoration(
                  color: const Color(0xFF111520),
                  borderRadius: BorderRadius.circular(14),
                  border: Border.all(color: _tvAccent.withValues(alpha: 0.35)),
                ),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Row(
                      children: [
                        Container(
                          width: 118,
                          height: 118,
                          padding: const EdgeInsets.all(4),
                          decoration: BoxDecoration(
                            color: Colors.white,
                            borderRadius: BorderRadius.circular(10),
                          ),
                          child: QrImageView(
                            data: qrPayload,
                            version: QrVersions.auto,
                            size: 110,
                            backgroundColor: Colors.white,
                            padding: const EdgeInsets.all(6),
                            errorCorrectionLevel: QrErrorCorrectLevel.M,
                          ),
                        ),
                        const SizedBox(width: 14),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text(
                                'OMIA TV LINK CODE',
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.5),
                                  fontSize: FloxTypography.subtitleSize,
                                  fontWeight: FontWeight.w800,
                                  letterSpacing: 1.1,
                                ),
                              ),
                              const SizedBox(height: 4),
                              Container(
                                padding: const EdgeInsets.symmetric(
                                  horizontal: 12,
                                  vertical: 6,
                                ),
                                decoration: BoxDecoration(
                                  color: _tvFocusFill,
                                  borderRadius: BorderRadius.circular(8),
                                  border: Border.all(color: _tvAccent),
                                ),
                                child: Text(
                                  pairingKey,
                                  style: const TextStyle(
                                    color: _tvAccent,
                                    fontFamily: 'monospace',
                                    fontSize: FloxTypography.sectionHeaderSize,
                                    fontWeight: FontWeight.w800,
                                    letterSpacing: 2.5,
                                  ),
                                ),
                              ),
                              const SizedBox(height: 6),
                              Text(
                                displayHost,
                                maxLines: 1,
                                overflow: TextOverflow.ellipsis,
                                style: const TextStyle(
                                  color: _tvAccent,
                                  fontSize: FloxTypography.subtitleSize,
                                  fontWeight: FontWeight.w700,
                                ),
                              ),
                              const SizedBox(height: 2),
                              Text(
                                qrPayload,
                                maxLines: 2,
                                overflow: TextOverflow.ellipsis,
                                style: TextStyle(
                                  color: Colors.white.withValues(alpha: 0.6),
                                  fontSize: FloxTypography.subtitleSize,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Text(
                      'Open $displayHost or scan QR to sync: IPTV Playlists • Media Servers • Stremio Addons • CloudStream Repos & Plugins • Debrid & Metadata Keys',
                      style: TextStyle(
                        color: Colors.white.withValues(alpha: 0.65),
                        fontSize: FloxTypography.subtitleSize,
                        height: 1.4,
                      ),
                    ),
                    const SizedBox(height: 10),
                    Container(
                      padding: const EdgeInsets.symmetric(
                        horizontal: 10,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: const Color(0xFF0E131F),
                        borderRadius: BorderRadius.circular(9),
                        border: Border.all(
                          color: isLinked
                              ? const Color(0xFF10B981).withValues(alpha: 0.45)
                              : Colors.white12,
                        ),
                      ),
                      child: Row(
                        children: [
                          Icon(
                            isLinked
                                ? Icons.verified_user_rounded
                                : Icons.sync_rounded,
                            size: 15,
                            color: isLinked
                                ? const Color(0xFF34D399)
                                : _tvAccent,
                          ),
                          const SizedBox(width: 8),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  isLinked
                                      ? FloxSettingsStore.linkedAccountEmail
                                      : 'Sync Status: Ready ($profileName)',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: FloxTypography.bodyTitleSize,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  FloxSettingsStore.lastSyncedAt.isNotEmpty
                                      ? '${FloxSettingsStore.linkedDeviceLabel} • Last synced ${FloxSettingsStore.lastSyncedAt}'
                                      : '${FloxSettingsStore.linkedDeviceLabel} • Scan QR to link & sync',
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.55),
                                    fontSize: FloxTypography.subtitleSize,
                                  ),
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
            );

            final iptvProgress = FloxIptvIngestionStore.progressNotifier.value;
            final iptvLive = FloxIptvIngestionStore.effectiveLiveCount;
            final iptvVod = FloxIptvIngestionStore.effectiveVodCount;
            final iptvSeries = FloxIptvIngestionStore.effectiveSeriesCount;
            final iptvProg = FloxIptvIngestionStore.effectiveProgramCount;
            final allUnifiedStalker = FloxIptvDatabase.areAllSourcesUnifiedStalker(
              FloxSettingsStore.iptvSources,
            );
            final iptvQuickSubtitle = iptvProgress.isUpdating
                ? '${iptvProgress.phaseLabel}${iptvProgress.etaLabel.isNotEmpty ? ' • ${iptvProgress.etaLabel}' : ''}'
                : (FloxIptvIngestionStore.hasHydratedContent
                    ? (allUnifiedStalker
                        ? '${FloxSettingsStore.iptvSources.length} active • TV $iptvLive / VOD $iptvVod'
                        : '${FloxSettingsStore.iptvSources.length} active • Live $iptvLive • Movies $iptvVod • Series $iptvSeries • Programs $iptvProg')
                    : '${FloxSettingsStore.iptvSources.length} active • URL, File, Xtream, Stalker, M3U8');

            final keyboardPanel = Column(
              children: [
                _ConfigQuickActionCard(
                  icon: Icons.live_tv_rounded,
                  title: 'Add IPTV Playlist (All 5 Modes)',
                  subtitle: iptvQuickSubtitle,
                  onTap: _quickAddPlaylistDialog,
                ),
                const SizedBox(height: 8),
                _ConfigQuickActionCard(
                  icon: Icons.dns_rounded,
                  title: 'Connect Media Server',
                  subtitle: 'Jellyfin, Emby, Plex & WebDAV personal libraries',
                  onTap: _quickConnectMediaServerDialog,
                ),
                const SizedBox(height: 8),
                _ConfigQuickActionCard(
                  icon: Icons.extension_rounded,
                  title: 'Add Stremio Addon',
                  subtitle: 'Enter a manifest.json URL via Fire TV keyboard',
                  onTap: _quickAddStremioAddonDialog,
                ),
                const SizedBox(height: 8),
                _ConfigQuickActionCard(
                  icon: Icons.hub_rounded,
                  title: 'Add CloudStream Repo & Plugins',
                  subtitle: 'Fetch repo.json / CS.json & discover pluginLists',
                  onTap: _quickAddCloudStreamRepoDialog,
                ),
                const SizedBox(height: 8),
                _ConfigQuickActionCard(
                  icon: Icons.key_rounded,
                  title: 'Connect Debrid / Metadata Key',
                  subtitle: 'Real-Debrid, TorBox, AllDebrid, TMDB, Trakt',
                  onTap: _quickConnectKeyDialog,
                ),
                const SizedBox(height: 8),
                _ConfigQuickActionCard(
                  icon: Icons.data_object_rounded,
                  title: 'Paste Raw JSON / Code',
                  subtitle: 'Quick-import fallback for JSON payloads or URLs',
                  onTap: () => FloxQrImportService.showImportDialog(
                    context,
                    initialTarget: FloxQrTarget.all,
                    onImported: () => setState(() {}),
                  ),
                ),
                const SizedBox(height: 8),
                _ConfigQuickActionCard(
                  icon: Icons.public_rounded,
                  title: 'Web CORS Proxy URL',
                  subtitle: FloxSettingsStore.webCorsProxyUrl.trim().isNotEmpty
                      ? 'Web only • ${FloxSettingsStore.webCorsProxyUrl.trim()}'
                      : 'Optional (blank by default) • Prefix Web M3U/EPG & Stremio requests',
                  onTap: _editWebCorsProxyDialog,
                ),
              ],
            );

            if (sideBySide) {
              return Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  SizedBox(width: 310, child: qrPanel),
                  const SizedBox(width: 14),
                  Expanded(child: keyboardPanel),
                ],
              );
            }
            return Column(
              children: [
                qrPanel,
                const SizedBox(height: 14),
                keyboardPanel,
              ],
            );
          },
        ),
      ],
      ),
    );
  }

  Widget buildLiveTvPane() {
    return ValueListenableBuilder<IptvIngestionProgress>(
      valueListenable: FloxIptvIngestionStore.progressNotifier,
      builder: (_, __, ___) => FloxIptvSettingsPanel(
        firstFocusNode: _firstIptvControlNode,
        scrollController: _iptvScrollController,
        onMoveUpToSubTabs: () => _focusSubTabPill(1, _sourcesSubIndex),
        onOpenPlaylistsScreen: _openIptvPlaylistsScreen,
        onOpenSportsHub: _openSportsHubFromSettings,
        onDisconnectPlaylist: _confirmDisconnectAllOrPickPlaylist,
        onQuickAddPlaylist: _quickAddPlaylistDialog,
      ),
    );
  }

  Future<void> _openSportsHubFromSettings() async {
    if (widget.onOpenSportsHub != null) {
      if (!mounted) return;
      widget.onOpenSportsHub!();
      return;
    }
    if (!mounted) return;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute(
        builder: (navCtx) => FloxSportsHubScreen(
          onBackToChannels: () {
            if (Navigator.of(navCtx).canPop()) {
              Navigator.of(navCtx).pop();
            }
          },
        ),
      ),
    );
    if (mounted) setState(() {});
  }

  Future<void> _confirmDisconnectAllOrPickPlaylist() async {
    IptvPlaylistSource? target;
    if (FloxSettingsStore.iptvSources.length > 1) {
      target = await showFloxTvPickerModal<IptvPlaylistSource>(
        context: context,
        title: 'Disconnect / Delete Playlist',
        currentValue: FloxSettingsStore.iptvSources.first,
        options: [
          for (final src in FloxSettingsStore.iptvSources)
            FloxTvOption(
              value: src,
              label: src.name,
              subtitle: '${src.loginTypeLabel} • ${src.serverOrUrl}',
            ),
        ],
      );
      if (target == null || !mounted) return;
    } else if (FloxSettingsStore.iptvSources.isNotEmpty) {
      target = FloxSettingsStore.iptvSources.first;
    }

    final label = target?.name ?? 'Active IPTV Connection';
    final confirmed = await showFloxDialogWithFocusRestore<bool>(
      context: context,
      builder: (ctx) => TvBackScope(
        canPop: true,
        popResult: false,
        child: AlertDialog(
            backgroundColor: const Color(0xFF131824),
            shape: RoundedRectangleBorder(
              borderRadius: BorderRadius.circular(14),
              side: const BorderSide(color: Color(0xFFF87171)),
            ),
            title: const Text(
              'Disconnect / Delete Playlist?',
              style: TextStyle(
                color: Colors.white,
                fontSize: FloxTypography.sectionHeaderSize,
                fontWeight: FontWeight.w800,
              ),
            ),
            content: Text(
              'Remove "$label" from saved playlists and update Connections?',
              style: TextStyle(
                color: Colors.white.withValues(alpha: 0.78),
                fontSize: FloxTypography.bodyTitleSize,
              ),
            ),
            actions: [
              FloxTvFocusable(
                autofocus: true,
                borderRadius: BorderRadius.circular(8),
                onTap: () => Navigator.pop(ctx, false),
                builder: (context, focused) => Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: focused ? _tvFocusFill : const Color(0xFF182032),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: focused ? _tvAccent : Colors.white24,
                      width: focused ? 2.0 : 1.0,
                    ),
                  ),
                  child: const Text(
                    'Cancel',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: FloxTypography.bodyTitleSize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ),
              FloxTvFocusable(
                borderRadius: BorderRadius.circular(8),
                onTap: () => Navigator.pop(ctx, true),
                builder: (context, focused) => Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                  decoration: BoxDecoration(
                    color: focused
                        ? const Color(0xFFEF4444)
                        : const Color(0xFF7F1D1D),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: focused ? Colors.white : const Color(0xFFF87171),
                      width: focused ? 2.0 : 1.0,
                    ),
                  ),
                  child: const Text(
                    'Disconnect & Delete',
                    style: TextStyle(
                      color: Colors.white,
                      fontSize: FloxTypography.bodyTitleSize,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
              ),
            ],
          ),
      ),
    );

    if (confirmed != true || !mounted) return;
    setState(() {
      if (target != null) {
        FloxSettingsStore.iptvSources.removeWhere((e) => e.id == target!.id);
      } else {
        FloxSettingsStore.iptvSources.clear();
      }
      if (FloxSettingsStore.iptvSources.isEmpty) {
        final iptvConn = FloxSettingsStore.connectionById('iptv');
        iptvConn.serverUrl = '';
        iptvConn.username = '';
        iptvConn.password = '';
        iptvConn.macAddress = '';
        iptvConn.isConnected = false;
        iptvConn.statusText = 'Not connected';
        FloxIptvIngestionStore.clear();
      } else {
        FloxSettingsStore.syncIptvConnectionSummary();
        FloxIptvIngestionService.resetSyncCooldown();
      }
    });
    await FloxProfileStorage.saveConnections();
    FloxSettingsStore.notifySyncChanged();
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: _tvFocusFill,
        content: Text('Disconnected "$label".'),
      ),
    );
  }

  Widget buildTrackersPane() {
    final trakt = FloxSettingsStore.connectionById('trakt');
    final simkl = FloxSettingsStore.connectionById('simkl');
    final mdblist = FloxSettingsStore.connectionById('mdblist');

    return Scrollbar(
      controller: _trackersScrollController,
      thumbVisibility: true,
      trackVisibility: true,
      thickness: 8,
      radius: const Radius.circular(6),
      child: ListView(
        controller: _trackersScrollController,
        padding: const EdgeInsets.only(right: 12),
        children: [
          const Text(
            'TRACKERS',
          style: TextStyle(
            color: _tvAccent,
            fontSize: FloxTypography.badgeSize,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 3),
        const Text(
          'Keep every watch in sync.',
          style: TextStyle(
            color: Colors.white,
            fontSize: FloxTypography.sectionHeaderSize,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          'Choose how tracking works, then connect each watch-history service.',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.55),
            fontSize: FloxTypography.bodyTitleSize,
          ),
        ),
        const SizedBox(height: 16),
        _ProfileActionTile(
          icon: Icons.sync_alt_rounded,
          title: 'Tracking Rules',
          subtitle: 'Scrobble, progress source & Home ticks',
          onTap: _openTrackingConfigScreen,
        ),
        const SizedBox(height: 14),
        Wrap(
          spacing: 12,
          runSpacing: 12,
          children: [
            _TrackerServiceCard(
              item: trakt,
              onTap: () => _openTrackerServiceScreen(trakt),
            ),
            _TrackerServiceCard(
              item: simkl,
              onTap: () => _openTrackerServiceScreen(simkl),
            ),
            _TrackerServiceCard(
              item: mdblist,
              onTap: () => _openTrackerServiceScreen(mdblist),
            ),
          ],
        ),
      ],
      ),
    );
  }

  Widget buildMetadataPane() {
    final hasTmdbKey = FloxSettingsStore.tmdbApiKey.trim().isNotEmpty;
    return Scrollbar(
      controller: _metadataScrollController,
      thumbVisibility: true,
      trackVisibility: true,
      thickness: 8,
      radius: const Radius.circular(6),
      child: ListView(
        controller: _metadataScrollController,
        padding: const EdgeInsets.only(right: 12),
        children: [
          const Text(
            'METADATA',
          style: TextStyle(
            color: _tvAccent,
            fontSize: FloxTypography.badgeSize,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 3),
        const Text(
          'Providers, artwork, languages & discovery',
          style: TextStyle(
            color: Colors.white,
            fontSize: FloxTypography.sectionHeaderSize,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 14),
        _ProfileActionTile(
          icon: Icons.key_rounded,
          title: 'TMDB API Key',
          subtitle: hasTmdbKey
              ? 'Configured • Actor photos, clearlogos, studios & user reviews active'
              : 'Tap to add your free TMDB key for cast portraits & real reviews',
          onTap: _openTmdbKeyDialog,
        ),
        const SizedBox(height: 10),
        _ProfileActionTile(
          icon: Icons.auto_awesome_rounded,
          title: 'Gemini API Key (AI Subtitles)',
          subtitle: FloxSettingsStore.geminiApiKey.trim().isNotEmpty
              ? 'Configured • AI subtitle translation & audio transcription active'
              : 'Tap to add your Gemini API key for AI subtitle translation & generation',
          onTap: () => showFloxGeminiKeyDialog(
            context,
            onSaved: () {
              if (mounted) setState(() {});
            },
          ),
        ),
        const SizedBox(height: 10),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF111520),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: Row(
            children: [
              const Icon(Icons.public_rounded, color: _tvAccent, size: 18),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Where to Watch Region',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: FloxTypography.bodyTitleSize,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'Streaming availability region for JustWatch / TMDB',
                      style: TextStyle(color: Colors.white54, fontSize: FloxTypography.subtitleSize),
                    ),
                  ],
                ),
              ),
              FloxTvFocusable(
                focusNode: _watchRegionFocusNode,
                borderRadius: BorderRadius.circular(8),
                onTap: () async {
                  final val = await showFloxTvPickerModal<String>(
                    context: context,
                    title: 'Where to Watch Region',
                    currentValue: FloxSettingsStore.watchRegion,
                    returnFocusNode: _watchRegionFocusNode,
                    options: const [
                      FloxTvOption(value: 'IN', label: 'India (IN)'),
                      FloxTvOption(value: 'US', label: 'United States (US)'),
                      FloxTvOption(value: 'GB', label: 'United Kingdom (GB)'),
                    ],
                  );
                  if (val != null && mounted) {
                    setState(() => FloxSettingsStore.watchRegion = val);
                  }
                },
                builder: (context, focused) => Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: focused ? _tvFocusFill : const Color(0xFF181E2E),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: focused ? _tvAccent : Colors.white12,
                      width: focused ? 2.0 : 1.0,
                    ),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        FloxSettingsStore.watchRegion == 'US'
                            ? 'United States (US)'
                            : FloxSettingsStore.watchRegion == 'GB'
                                ? 'United Kingdom (GB)'
                                : 'India (IN)',
                        style: const TextStyle(color: Colors.white, fontSize: FloxTypography.bodyTitleSize),
                      ),
                      const SizedBox(width: 6),
                      Icon(
                        Icons.keyboard_arrow_down_rounded,
                        size: 16,
                        color: focused ? _tvAccent : Colors.white70,
                      ),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SwitchListTile(
          tileColor: const Color(0xFF111520),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Colors.white12),
          ),
          title: const Text(
            'Title ClearLogos & Blurred Backdrops',
            style: TextStyle(
              color: Colors.white,
              fontSize: FloxTypography.bodyTitleSize,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: const Text(
            'Display transparent title logos and blurred backdrops in Details',
            style: TextStyle(color: Colors.white54, fontSize: FloxTypography.subtitleSize),
          ),
          value: FloxSettingsStore.fetchClearLogos,
          activeThumbColor: _tvAccent,
          onChanged: (v) =>
              setState(() => FloxSettingsStore.fetchClearLogos = v),
        ),
      ],
      ),
    );
  }

  Widget buildProfilesPane() {
    return ValueListenableBuilder<FloxProfile?>(
      valueListenable: FloxProfileStorage.activeProfileNotifier,
      builder: (_, activeFromNotifier, _) {
        final profileName =
            activeFromNotifier?.name ?? _activeProfile?.name ?? 'Admin';
        return ValueListenableBuilder<List<FloxProfile>>(
          valueListenable: FloxProfileStorage.profilesListNotifier,
          builder: (_, syncedProfiles, _) {
            final profileCount = syncedProfiles.isNotEmpty
                ? syncedProfiles.length
                : FloxProfileStorage.cachedProfiles.length;
            final countLabel = profileCount > 0
                ? 'Who can use this device ($profileCount profiles)'
                : 'Who can use this device';
            return Scrollbar(
              controller: _profilesScrollController,
              thumbVisibility: true,
              trackVisibility: true,
              thickness: 8,
              radius: const Radius.circular(6),
              child: ListView(
                controller: _profilesScrollController,
                padding: const EdgeInsets.only(right: 12),
                children: [
                  const Text(
                    'PROFILES',
                  style: TextStyle(
                    color: _tvAccent,
                    fontSize: FloxTypography.badgeSize,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 4),
                const Text(
                  'One device, many viewers.',
                  style: TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.sectionHeaderSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 16),
                _ProfileActionTile(
                  icon: Icons.badge_outlined,
                  title: 'Profiles',
                  subtitle: countLabel,
                  onTap: () => _openProfilesScreen(),
                ),
                const SizedBox(height: 10),
                _ProfileActionTile(
                  icon: Icons.person_add_alt_1_outlined,
                  title: 'Add a profile',
                  subtitle: 'Admin, Member or Kid',
                  onTap: () => _openProfilesScreen(startInCreate: true),
                ),
                const SizedBox(height: 10),
                _ProfileActionTile(
                  icon: Icons.manage_accounts_outlined,
                  title: 'Edit this profile',
                  subtitle: 'Name, avatar, PIN & access ($profileName)',
                  onTap: _editCurrentProfileDialog,
                ),
                const SizedBox(height: 10),
                _ProfileActionTile(
                  icon: Icons.auto_fix_high_rounded,
                  title: 'Reset My OM AI Pattern',
                  subtitle:
                      'Clear learned languages, genres & mood signals for $profileName',
                  onTap: () async {
                    await OmAiProfileMemory.instance
                        .resetForProfile(FloxProfileStorage.activeProfileId);
                    if (!mounted) return;
                    ScaffoldMessenger.of(context).showSnackBar(
                      SnackBar(
                        backgroundColor: const Color(0xFF10203A),
                        content: Text(
                          'OM AI taste pattern reset for $profileName.',
                          style: const TextStyle(color: Colors.white),
                        ),
                      ),
                    );
                  },
                ),
                const SizedBox(height: 10),
                ValueListenableBuilder<bool>(
                  valueListenable:
                      OmAiVoiceService.instance.spokenGreetingEnabled,
                  builder: (_, enabled, _) => SwitchListTile(
                    tileColor: const Color(0xFF111520),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                      side: const BorderSide(color: Colors.white12),
                    ),
                    title: const Text(
                      'OM AI Spoken Welcome Greeting',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: FloxTypography.bodyTitleSize,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    subtitle: const Text(
                      'Speak a brief welcome & voice prompt on Home startup',
                      style: TextStyle(
                        color: Colors.white54,
                        fontSize: FloxTypography.subtitleSize,
                      ),
                    ),
                    value: enabled,
                    activeThumbColor: _tvAccent,
                    onChanged: (v) {
                      unawaited(
                        OmAiVoiceService.instance.setSpokenGreetingEnabled(v),
                      );
                    },
                  ),
                ),
                const SizedBox(height: 16),
                const Text(
                  'PARENTAL CONTROLS',
                  style: TextStyle(
                    color: _tvAccent,
                    fontSize: FloxTypography.badgeSize,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.4,
                  ),
                ),
                const SizedBox(height: 8),
                ValueListenableBuilder<int>(
                  valueListenable:
                      ParentalControlService.instance.viewingPinRevision,
                  builder: (_, _, _) {
                    final hasViewingPin = ParentalControlService
                        .instance.hasViewingRestrictionsPin;
                    return _ProfileActionTile(
                      icon: hasViewingPin
                          ? Icons.verified_user_rounded
                          : Icons.shield_moon_outlined,
                      title: 'Viewing Restrictions / Account PIN',
                      subtitle: hasViewingPin
                          ? 'Active • Separate 4-digit PIN for 18+ titles, IPTV & OM AI'
                          : 'Off • Tap to set a dedicated 4-digit Viewing Restrictions PIN',
                      onTap: () async {
                        final svc = ParentalControlService.instance;
                        await svc.loadViewingRestrictionsPin();
                        if (!mounted) return;
                        if (svc.hasViewingRestrictionsPin) {
                          final verified =
                              await ParentalControlService.showParentalPinModal(
                            context,
                            title: 'Verify Viewing Restrictions PIN',
                            subtitle:
                                'Enter current 4-digit Viewing Restrictions PIN',
                            customVerifier: svc.verifyViewingRestrictionsPin,
                          );
                          if (verified == null || !mounted) return;
                          final action = await showFloxTvPickerModal<String>(
                            context: context,
                            title: 'Viewing Restrictions PIN',
                            currentValue: 'change',
                            options: const [
                              FloxTvOption(
                                value: 'change',
                                label: 'Change 4-Digit PIN',
                              ),
                              FloxTvOption(
                                value: 'remove',
                                label: 'Remove Viewing Restrictions PIN',
                                labelColor: Color(0xFFF87171),
                              ),
                            ],
                          );
                          if (action == null || !mounted) return;
                          if (action == 'remove') {
                            await svc.clearViewingRestrictionsPin();
                            if (mounted) setState(() {});
                            return;
                          }
                        }
                        if (!mounted) return;
                        final newPin =
                            await ParentalControlService.showParentalPinModal(
                          context,
                          title: svc.hasViewingRestrictionsPin
                              ? 'New Viewing Restrictions PIN'
                              : 'Set Viewing Restrictions PIN',
                          subtitle:
                              'Choose a 4-digit PIN for mature/18+ content authorization',
                        );
                        if (newPin == null || newPin.length != 4) return;
                        await svc.setViewingRestrictionsPin(newPin);
                        if (mounted) setState(() {});
                      },
                    );
                  },
                ),
                const SizedBox(height: 10),
                _ProfileActionTile(
                  icon: (FloxProfileStorage.activeProfileNotifier.value?.hasPin ?? false)
                      ? Icons.lock_rounded
                      : Icons.lock_open_rounded,
                  title: 'Profile Lock (4-Digit PIN)',
                  subtitle: (FloxProfileStorage.activeProfileNotifier.value?.hasPin ?? false)
                      ? 'PIN active • Tap to change or remove 4-digit PIN'
                      : 'Off • Tap to set a 4-digit PIN for restricted titles',
                  onTap: () async {
                    final active = FloxProfileStorage.activeProfileNotifier.value;
                    if (active == null) return;
                    if (active.hasPin) {
                      final verified =
                          await ParentalControlService.showParentalPinModal(
                        context,
                        title: 'Verify Current PIN',
                        subtitle: 'Enter current 4-digit PIN to modify lock',
                        verifyAgainstProfile: active,
                      );
                      if (verified == null || !mounted) return;
                    }
                    if (!mounted) return;
                    final newPin =
                        await ParentalControlService.showParentalPinModal(
                      context,
                      title: active.hasPin
                          ? 'Set New 4-Digit PIN'
                          : 'Set 4-Digit Parental PIN',
                      subtitle: active.hasPin
                          ? 'Enter new 4-digit PIN (or Cancel to keep)'
                          : 'Choose a 4-digit PIN to protect restricted content',
                    );
                    if (newPin == null) return;
                    final all = await FloxProfileStorage.loadProfiles();
                    final updated = all
                        .map(
                          (p) => p.id == active.id
                              ? p.copyWith(pin: newPin, isAdultUnlocked: false)
                              : p,
                        )
                        .toList();
                    await FloxProfileStorage.saveProfiles(updated);
                    final refreshed =
                        updated.where((p) => p.id == active.id).firstOrNull;
                    if (refreshed != null) {
                      FloxProfileStorage.setActiveProfileInMemory(refreshed);
                    }
                    if (mounted) setState(() {});
                  },
                ),
                const SizedBox(height: 10),
                _ProfileActionTile(
                  icon: Icons.shield_outlined,
                  title: 'Max Allowed Rating',
                  subtitle: switch (FloxProfileStorage.activeProfileNotifier.value?.maxRating ?? '') {
                    'U' => 'Kids (U / G)',
                    'UA 13+' => 'Teen (U/A 13+ / PG-13)',
                    'UA 16+' => 'Mature Teen (U/A 16+ / TV-14)',
                    _ => 'All / Unrestricted',
                  },
                  onTap: () async {
                    final active = FloxProfileStorage.activeProfileNotifier.value;
                    if (active == null) return;
                    if (active.hasPin) {
                      final verified =
                          await ParentalControlService.showParentalPinModal(
                        context,
                        title: 'Parental Control PIN',
                        subtitle:
                            'Enter 4-digit PIN to change Max Allowed Rating',
                        verifyAgainstProfile: active,
                      );
                      if (verified == null || !mounted) return;
                    }
                    if (!mounted) return;
                    final chosen = await showFloxTvPickerModal<String>(
                      context: context,
                      title: 'Max Allowed Rating',
                      currentValue: active.maxRating,
                      options: const [
                        FloxTvOption(value: 'U', label: 'Kids (U / G)'),
                        FloxTvOption(
                          value: 'UA 13+',
                          label: 'Teen (U/A 13+ / PG-13)',
                        ),
                        FloxTvOption(
                          value: 'UA 16+',
                          label: 'Mature Teen (U/A 16+ / TV-14)',
                        ),
                        FloxTvOption(value: '', label: 'All / Unrestricted'),
                      ],
                    );
                    if (chosen == null) return;
                    await FloxProfileStorage.setProfileMaxRating(
                      active.id,
                      chosen,
                    );
                    if (mounted) setState(() {});
                  },
                ),
                const SizedBox(height: 10),
                _ProfileActionTile(
                  icon: FloxExtendedSettingsStore.blurLockedPosters
                      ? Icons.blur_on_rounded
                      : Icons.blur_off_rounded,
                  title: 'Blur Locked Posters',
                  subtitle: FloxExtendedSettingsStore.blurLockedPosters
                      ? 'Enabled • Restricted poster artwork is blurred'
                      : 'Disabled • Show lock badge without blurring artwork',
                  onTap: () async {
                    setState(() {
                      FloxExtendedSettingsStore.blurLockedPosters =
                          !FloxExtendedSettingsStore.blurLockedPosters;
                    });
                    await FloxProfileStorage.saveExtendedSettings();
                  },
                ),
                const SizedBox(height: 10),
                ListenableBuilder(
                  listenable: FloxFirebaseVaultService.instance,
                  builder: (_, _) {
                    final vault = FloxFirebaseVaultService.instance;
                    return _ProfileActionTile(
                      icon: vault.isSignedIn
                          ? Icons.cloud_done_rounded
                          : Icons.cloud_sync_rounded,
                      title: 'Shared Cloud Account (Firebase)',
                      subtitle: vault.isSignedIn
                          ? 'Signed in as ${vault.signedInEmail} • Cloud Vault Synced'
                          : 'Sign in with Email & Password to auto-sync connections & profile',
                      onTap: _openFirebaseVaultDialog,
                    );
                  },
                ),
              ],
              ),
            );
          },
        );
      },
    );
  }

  int _activeSubIndexForCategory(int safeIdx) {
    return switch (safeIdx) {
      0 => _generalSubIndex,
      1 => _sourcesSubIndex.clamp(0, 1),
      4 => _networkSubIndex.clamp(0, 1),
      _ => 0,
    };
  }

  Widget? _buildSubTabBarForCategory(int safeIdx) {
    return switch (safeIdx) {
      0 => _buildUnifiedSubPillBar(
          const [
            (label: 'General', icon: Icons.tune_rounded),
            (label: 'Appearance', icon: Icons.palette_outlined),
            (label: 'Home & Display', icon: Icons.home_outlined),
            (
              label: 'Collections',
              icon: Icons.collections_bookmark_outlined,
            ),
          ],
          _generalSubIndex,
          _generalSubNodes,
          (i) => setState(() => _generalSubIndex = i),
          onMoveDown: _focusFirstDescendantInBody,
        ),
      1 => _buildUnifiedSubPillBar(
          const [
            (label: 'IPTV & EPG', icon: Icons.live_tv_outlined),
            (label: 'Trackers', icon: Icons.sync_alt_rounded),
          ],
          _sourcesSubIndex.clamp(0, 1),
          _sourcesSubNodes,
          (i) {
            setState(() => _sourcesSubIndex = i);
            if (i == 1) {
              Future.microtask(
                () => _fetchAndApplyVercelSync(
                  onlyIfNewer: true,
                  showErrors: false,
                ),
              );
            }
          },
          onMoveDown: () {
            if (_sourcesSubIndex.clamp(0, 1) == 0) {
              if (_iptvScrollController.hasClients &&
                  _iptvScrollController.offset > 0) {
                _iptvScrollController.jumpTo(0);
              }
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                if (!_focusNodeWithScroll(
                  _firstIptvControlNode,
                  alignment: 0.15,
                )) {
                  _focusFirstDescendantInBody();
                }
              });
              return;
            }
            _focusFirstDescendantInBody();
          },
        ),
      4 => _buildUnifiedSubPillBar(
          const [
            (label: 'Cloud & Sync', icon: Icons.cloud_sync_outlined),
            (label: 'Metadata & Cache', icon: Icons.data_object_rounded),
          ],
          _networkSubIndex.clamp(0, 1),
          _networkSubNodes,
          (i) {
            setState(() => _networkSubIndex = i);
            if (i == 0) {
              Future.microtask(
                () => _fetchAndApplyVercelSync(
                  onlyIfNewer: true,
                  showErrors: false,
                ),
              );
              if (FloxSettingsStore.connections.isNotEmpty) {
                if (_connectionsScrollController.hasClients &&
                    _connectionsScrollController.offset > 0) {
                  _connectionsScrollController.jumpTo(0);
                }
                WidgetsBinding.instance.addPostFrameCallback((_) {
                  if (!mounted) return;
                  if (!_focusNodeWithScroll(
                    _connectionCardNodeAt(0),
                    alignment: 0.1,
                  )) {
                    _focusFirstDescendantInBody();
                  }
                });
              }
            }
          },
          onMoveDown: () {
            if (_networkSubIndex.clamp(0, 1) == 0 &&
                FloxSettingsStore.connections.isNotEmpty) {
              if (_connectionsScrollController.hasClients &&
                  _connectionsScrollController.offset > 0) {
                _connectionsScrollController.jumpTo(0);
              }
              WidgetsBinding.instance.addPostFrameCallback((_) {
                if (!mounted) return;
                if (!_focusNodeWithScroll(
                  _connectionCardNodeAt(0),
                  alignment: 0.1,
                )) {
                  _focusFirstDescendantInBody();
                }
              });
              return;
            }
            _focusFirstDescendantInBody();
          },
        ),
      _ => null,
    };
  }

  Widget _wrapPaneBody(Widget child) {
    return FocusScope(
      node: _paneBodyScopeNode,
      child: Focus(
        canRequestFocus: false,
        onKeyEvent: (_, event) {
          if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
            return KeyEventResult.ignored;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
            final prevFocus = FocusManager.instance.primaryFocus;
            if (prevFocus == null || !_isDescendantOfPaneBody(prevFocus)) {
              return _focusTopOrSubTabForCurrentPane()
                  ? KeyEventResult.handled
                  : KeyEventResult.ignored;
            }
            final moved =
                _paneBodyScopeNode.focusInDirection(TraversalDirection.up);
            final nextFocus = FocusManager.instance.primaryFocus;
            if (moved &&
                nextFocus != null &&
                nextFocus != prevFocus &&
                _isDescendantOfPaneBody(nextFocus)) {
              return KeyEventResult.handled;
            }
            if (_focusTopOrSubTabForCurrentPane()) {
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          }
          return KeyEventResult.ignored;
        },
        child: FocusTraversalGroup(
          policy: OrderedTraversalPolicy(),
          child: child,
        ),
      ),
    );
  }

  Future<void> _loadWebDavSyncConfig() async {
    final cfg = await WebDavSyncManager.instance.loadConfig();
    if (!mounted) return;
    setState(() => _webDavSyncConfig = cfg);
  }

  Widget buildConnectionsPane() {
    final davHost = Uri.tryParse(_webDavSyncConfig.fileUrl.trim())?.host ?? '';
    final davSubtitle = _webDavSyncConfig.isConfigured
        ? '${davHost.isNotEmpty ? davHost : _webDavSyncConfig.fileUrl} • ${_webDavSyncConfig.lastSyncedAt.isNotEmpty ? 'Synced ${_webDavSyncConfig.lastSyncedAt.split('T').first}' : 'Credentials saved'}'
        : 'Optional cloud backup & WebDAV server login';
    final items = FloxSettingsStore.connections;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'CLOUD & SYNC',
          style: TextStyle(
            color: _tvAccent,
            fontSize: FloxTypography.badgeSize,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 3),
        const Text(
          'Debrid, cloud sync & connected services.',
          style: TextStyle(
            color: Colors.white,
            fontSize: FloxTypography.sectionHeaderSize,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 3),
        Text(
          'Firebase handles primary profile sync. Connect Debrid, WebDAV (optional), trackers, or IPTV below.',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.55),
            fontSize: FloxTypography.bodyTitleSize,
          ),
        ),
        const SizedBox(height: 14),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              final colCount = math.max(1, (constraints.maxWidth / 410).ceil());
              return GridView.builder(
                controller: _connectionsScrollController,
                gridDelegate: SliverGridDelegateWithFixedCrossAxisCount(
                  crossAxisCount: colCount,
                  mainAxisExtent: 62,
                  crossAxisSpacing: 12,
                  mainAxisSpacing: 10,
                ),
                itemCount: items.length,
                itemBuilder: (context, index) {
                  final item = items[index];
                  final iptvProgress =
                      FloxIptvIngestionStore.progressNotifier.value;
                  final isIptv = item.id == 'iptv';
                  final isWebDav = item.id == 'webdav';
                  final displayName = isWebDav ? 'WebDAV Sync' : item.name;
                  final displaySubtitle = isWebDav
                      ? davSubtitle
                      : (isIptv && FloxIptvIngestionStore.hasHydratedContent
                          ? (FloxIptvDatabase.areAllSourcesUnifiedStalker(
                                  FloxSettingsStore.iptvSources)
                              ? 'TV ${FloxIptvIngestionStore.effectiveLiveCount} / VOD ${FloxIptvIngestionStore.effectiveVodCount}'
                              : 'Live ${FloxIptvIngestionStore.effectiveLiveCount} • Movies ${FloxIptvIngestionStore.effectiveVodCount} • Series ${FloxIptvIngestionStore.effectiveSeriesCount} • Programs ${FloxIptvIngestionStore.effectiveProgramCount}')
                          : item.subtitle);
                  final displayStatus = isWebDav
                      ? (_webDavSyncConfig.isConfigured
                          ? 'Configured'
                          : 'Optional')
                      : (isIptv && iptvProgress.isUpdating
                          ? (iptvProgress.etaLabel.isNotEmpty
                              ? iptvProgress.etaLabel
                              : 'Syncing...')
                          : item.statusText);
                  final isConnected =
                      isWebDav ? _webDavSyncConfig.isConfigured : item.isConnected;
                  return _TvFocusableContainer(
                    focusNode: _connectionCardNodeAt(index),
                    onKeyEvent: (_, event) {
                      if (event is! KeyDownEvent &&
                          event is! KeyRepeatEvent) {
                        return KeyEventResult.ignored;
                      }
                      final key = event.logicalKey;
                      if (key == LogicalKeyboardKey.arrowUp) {
                        if (index - colCount >= 0) {
                          _focusNodeWithScroll(
                            _connectionCardNodeAt(index - colCount),
                            alignment: 0.25,
                          );
                        } else {
                          _focusSubTabPill(4, _networkSubIndex);
                        }
                        return KeyEventResult.handled;
                      }
                      if (key == LogicalKeyboardKey.arrowDown) {
                        if (index + colCount < items.length) {
                          _focusNodeWithScroll(
                            _connectionCardNodeAt(index + colCount),
                            alignment: 0.75,
                          );
                        } else if (index < items.length - 1) {
                          _focusNodeWithScroll(
                            _connectionCardNodeAt(items.length - 1),
                            alignment: 0.75,
                          );
                        }
                        return KeyEventResult.handled;
                      }
                      if (key == LogicalKeyboardKey.arrowLeft) {
                        if (index % colCount > 0) {
                          _focusNodeWithScroll(
                            _connectionCardNodeAt(index - 1),
                            alignment: 0.5,
                          );
                        }
                        return KeyEventResult.handled;
                      }
                      if (key == LogicalKeyboardKey.arrowRight) {
                        if ((index % colCount) < colCount - 1 &&
                            index + 1 < items.length) {
                          _focusNodeWithScroll(
                            _connectionCardNodeAt(index + 1),
                            alignment: 0.5,
                          );
                        }
                        return KeyEventResult.handled;
                      }
                      return KeyEventResult.ignored;
                    },
                    onTap: () => openConnectionDialog(item),
                    builder: (context, focused) => AnimatedContainer(
                      duration: const Duration(milliseconds: 110),
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 8,
                      ),
                      decoration: BoxDecoration(
                        color: focused ? _tvFocusFill : const Color(0xFF111520),
                        borderRadius: BorderRadius.circular(12),
                        border: Border.all(
                          color: focused
                              ? _tvAccent
                              : (isConnected
                                  ? const Color(0xFF10B981)
                                      .withValues(alpha: 0.45)
                                  : Colors.white.withValues(alpha: 0.10)),
                          width: focused ? 2.4 : 1.0,
                        ),
                        boxShadow: focused ? const [kFloxTvFocusGlow] : null,
                      ),
                      child: Row(
                        children: [
                          Container(
                            width: 36,
                            height: 36,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: focused
                                  ? _tvAccent.withValues(alpha: 0.24)
                                  : Colors.white.withValues(alpha: 0.06),
                              borderRadius: BorderRadius.circular(9),
                            ),
                            child: Text(
                              item.badgeCode,
                              style: const TextStyle(
                                color: _tvAccent,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              mainAxisAlignment: MainAxisAlignment.center,
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(
                                  displayName,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: const TextStyle(
                                    color: Colors.white,
                                    fontSize: FloxTypography.bodyTitleSize,
                                    fontWeight: FontWeight.w700,
                                  ),
                                ),
                                Text(
                                  displaySubtitle,
                                  maxLines: 1,
                                  overflow: TextOverflow.ellipsis,
                                  style: TextStyle(
                                    color: Colors.white.withValues(alpha: 0.55),
                                    fontSize: FloxTypography.subtitleSize,
                                  ),
                                ),
                              ],
                            ),
                          ),
                          const SizedBox(width: 8),
                          Text(
                            displayStatus,
                            style: TextStyle(
                              color: isConnected
                                  ? const Color(0xFF34D399)
                                  : Colors.white54,
                              fontSize: FloxTypography.subtitleSize,
                              fontWeight: FontWeight.w600,
                            ),
                          ),
                        ],
                      ),
                    ),
                  );
                },
              );
            },
          ),
        ),
      ],
    );
  }

  Widget buildPlaybackPane() {
    return Scrollbar(
      controller: _playbackScrollController,
      thumbVisibility: true,
      trackVisibility: true,
      thickness: 8,
      radius: const Radius.circular(6),
      child: ListView(
        controller: _playbackScrollController,
        padding: const EdgeInsets.only(right: 12),
        children: [
          const Text(
            'PLAYBACK',
          style: TextStyle(
            color: _tvAccent,
            fontSize: FloxTypography.badgeSize,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 3),
        const Text(
          'Player, video, audio & subtitles',
          style: TextStyle(
            color: Colors.white,
            fontSize: FloxTypography.sectionHeaderSize,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(14),
          decoration: BoxDecoration(
            color: const Color(0xFF111520),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: Row(
            children: [
              const Icon(
                Icons.smart_display_rounded,
                color: _tvAccent,
                size: 18,
              ),
              const SizedBox(width: 12),
              const Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      'Default Video Player',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: FloxTypography.bodyTitleSize,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    Text(
                      'Unified OmiaTV Media3 ExoPlayer (single-decoder live & VOD engine)',
                      style: TextStyle(color: Colors.white54, fontSize: FloxTypography.subtitleSize),
                    ),
                  ],
                ),
              ),
              Focus(
                focusNode: _defaultPlayerFocusNode,
                child: Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  decoration: BoxDecoration(
                    color: const Color(0xFF181E2E),
                    borderRadius: BorderRadius.circular(8),
                    border: Border.all(
                      color: Colors.white12,
                      width: 1.0,
                    ),
                  ),
                  child: const Text(
                    'OmiaTV Player',
                    style: TextStyle(color: Colors.white, fontSize: FloxTypography.bodyTitleSize),
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 10),
        SwitchListTile(
          tileColor: const Color(0xFF111520),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
            side: const BorderSide(color: Colors.white12),
          ),
          title: const Text(
            'Hardware Acceleration (HW+)',
            style: TextStyle(
              color: Colors.white,
              fontSize: FloxTypography.bodyTitleSize,
              fontWeight: FontWeight.w700,
            ),
          ),
          subtitle: const Text(
            'Use Fire TV / Android GPU decoding for 4K HEVC & HDR streams',
            style: TextStyle(color: Colors.white54, fontSize: FloxTypography.subtitleSize),
          ),
          value: FloxSettingsStore.hardwareDecoding,
          activeThumbColor: _tvAccent,
          onChanged: (v) =>
              setState(() => FloxSettingsStore.hardwareDecoding = v),
        ),
      ],
      ),
    );
  }

  Widget buildGenericSettingsPane(_SettingsNavEntry entry) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          entry.title.toUpperCase(),
          style: const TextStyle(
            color: _tvAccent,
            fontSize: FloxTypography.badgeSize,
            fontWeight: FontWeight.w800,
            letterSpacing: 1.4,
          ),
        ),
        const SizedBox(height: 4),
        Text(
          entry.subtitle,
          style: const TextStyle(
            color: Colors.white,
            fontSize: FloxTypography.sectionHeaderSize,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 16),
        Container(
          padding: const EdgeInsets.all(18),
          decoration: BoxDecoration(
            color: const Color(0xFF111520),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(color: Colors.white12),
          ),
          child: Text(
            '${entry.title} settings are active for your OmiaTV profile.',
            style: const TextStyle(color: Colors.white70, fontSize: FloxTypography.bodyTitleSize),
          ),
        ),
      ],
    );
  }
}

class _ConfigQuickActionCard extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ConfigQuickActionCard({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    const accent = Color(0xFF38BDF8);
    const focusFill = Color(0xFF162032);

    return _TvFocusableContainer(
      onTap: onTap,
      builder: (context, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
        decoration: BoxDecoration(
          color: focused ? focusFill : const Color(0xFF111520),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: focused ? accent : Colors.white.withValues(alpha: 0.08),
            width: focused ? 1.8 : 1.0,
          ),
        ),
        child: Row(
          children: [
            Container(
              width: 32,
              height: 32,
              alignment: Alignment.center,
              decoration: BoxDecoration(
                color: accent.withValues(alpha: 0.14),
                borderRadius: BorderRadius.circular(8),
              ),
              child: Icon(icon, size: 16, color: accent),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: FloxTypography.bodyTitleSize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.52),
                      fontSize: FloxTypography.subtitleSize,
                    ),
                  ),
                ],
              ),
            ),
            Icon(
              Icons.keyboard_rounded,
              size: 15,
              color: focused ? accent : Colors.white38,
            ),
          ],
        ),
      ),
    );
  }
}

class _TvFocusableContainer extends StatelessWidget {
  final FocusNode? focusNode;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final VoidCallback onTap;
  final Widget Function(BuildContext context, bool focused) builder;

  const _TvFocusableContainer({
    this.focusNode,
    this.onKeyEvent,
    required this.onTap,
    required this.builder,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      focusNode: focusNode,
      onKeyEvent: onKeyEvent,
      onTap: onTap,
      builder: builder,
    );
  }
}

class FloxWebDavLoginScreen extends StatefulWidget {
  final WebDavSyncConfig initialConfig;
  final VoidCallback? onConfigChanged;

  const FloxWebDavLoginScreen({
    super.key,
    required this.initialConfig,
    this.onConfigChanged,
  });

  @override
  State<FloxWebDavLoginScreen> createState() => _FloxWebDavLoginScreenState();
}

class _FloxWebDavLoginScreenState extends State<FloxWebDavLoginScreen> {
  static const Color _accent = kFloxTvAccent;

  late final TextEditingController _urlCtrl =
      TextEditingController(text: widget.initialConfig.fileUrl);
  late final TextEditingController _userCtrl =
      TextEditingController(text: widget.initialConfig.username);
  late final TextEditingController _passCtrl =
      TextEditingController(text: widget.initialConfig.password);

  final FocusNode _backFocus = FocusNode(debugLabel: 'webdav_login_back');
  final FocusNode _homeFocus = FocusNode(debugLabel: 'webdav_login_home');
  final FocusNode _urlFocus = FocusNode(debugLabel: 'webdav_login_url');
  final FocusNode _userFocus = FocusNode(debugLabel: 'webdav_login_user');
  final FocusNode _passFocus = FocusNode(debugLabel: 'webdav_login_pass');
  final FocusNode _testFocus = FocusNode(debugLabel: 'webdav_login_test');
  final FocusNode _pullFocus = FocusNode(debugLabel: 'webdav_login_pull');
  final FocusNode _pushFocus = FocusNode(debugLabel: 'webdav_login_push');
  final FocusNode _saveFocus = FocusNode(debugLabel: 'webdav_login_save');

  bool _isBusy = false;
  bool _statusIsError = false;
  String _statusText = '';

  @override
  void initState() {
    super.initState();
    _statusText = widget.initialConfig.isConfigured
        ? (widget.initialConfig.lastSyncedAt.isNotEmpty
            ? 'Last synced: ${widget.initialConfig.lastSyncedAt.split('T').first}'
            : 'Credentials saved • Test Connection, Pull, or Push below.')
        : 'Enter your WebDAV file URL (e.g. https://dav.example.com/flox_config.json), Username, and App Password.';
    WidgetsBinding.instance.addPostFrameCallback((_) {
      safeRequestFocus(_backFocus, isMounted: () => mounted);
    });
  }

  @override
  void dispose() {
    _urlCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _backFocus.dispose();
    _homeFocus.dispose();
    _urlFocus.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    _testFocus.dispose();
    _pullFocus.dispose();
    _pushFocus.dispose();
    _saveFocus.dispose();
    super.dispose();
  }

  Uri _resolveUri(String rawUrl) {
    final clean = rawUrl.trim();
    if (kIsWeb) {
      final proxy = FloxSettingsStore.webCorsProxyUrl.trim();
      if (proxy.isNotEmpty) {
        final sep = proxy.contains('?') ? '&' : '?';
        return Uri.parse('$proxy${sep}url=${Uri.encodeComponent(clean)}');
      }
    }
    return Uri.parse(clean);
  }

  void _showSnack(bool ok, String message) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        behavior: SnackBarBehavior.floating,
        backgroundColor:
            ok ? const Color(0xFF0F2922) : const Color(0xFF7F1D1D),
        content: Text(
          message,
          style: const TextStyle(
            color: Colors.white,
            fontWeight: FontWeight.w700,
          ),
        ),
      ),
    );
  }

  Future<void> _persistCredentials({String? lastSyncedAt}) async {
    final url = _urlCtrl.text.trim();
    final user = _userCtrl.text.trim();
    final pass = _passCtrl.text;
    final nextCfg = WebDavSyncConfig(
      fileUrl: url,
      username: user,
      password: pass,
      lastSyncedAt: lastSyncedAt ?? widget.initialConfig.lastSyncedAt,
    );
    await WebDavSyncManager.instance.saveConfig(nextCfg);
    final conn = FloxSettingsStore.connectionById('webdav');
    conn.serverUrl = url;
    conn.username = user;
    conn.password = pass;
    conn.isConnected = url.isNotEmpty;
    conn.statusText = url.isNotEmpty ? 'Configured' : 'Optional';
    await FloxProfileStorage.saveConnections();
    FloxSettingsStore.notifySyncChanged();
    widget.onConfigChanged?.call();
  }

  Future<void> _testConnection() async {
    if (_isBusy) return;
    final cleanUrl = _urlCtrl.text.trim();
    if (cleanUrl.isEmpty ||
        (!cleanUrl.startsWith('http://') && !cleanUrl.startsWith('https://'))) {
      setState(() {
        _statusIsError = true;
        _statusText =
            'Enter a valid WebDAV URL starting with http:// or https://.';
      });
      return;
    }

    setState(() {
      _isBusy = true;
      _statusIsError = false;
      _statusText = 'Testing connection to WebDAV server...';
    });

    final client = http.Client();
    try {
      final headers = <String, String>{
        'Cache-Control': 'no-cache, no-store, must-revalidate',
      };
      if (_userCtrl.text.trim().isNotEmpty || _passCtrl.text.isNotEmpty) {
        headers['Authorization'] = WebDavSyncManager.buildBasicAuthHeader(
          _userCtrl.text,
          _passCtrl.text,
        );
      }
      final uri = _resolveUri(cleanUrl);
      http.Response res =
          await client.head(uri, headers: headers).timeout(
                const Duration(seconds: 12),
              );
      if (res.statusCode == 405 || res.statusCode == 501) {
        res = await client
            .get(uri, headers: {...headers, 'Range': 'bytes=0-0'})
            .timeout(const Duration(seconds: 12));
      }
      final ok = (res.statusCode >= 200 && res.statusCode < 300) ||
          res.statusCode == 404;
      final msg = switch (res.statusCode) {
        >= 200 && < 300 =>
          'Connected! Server & credentials verified (HTTP ${res.statusCode}).',
        404 =>
          'Server reachable & auth OK (HTTP 404 — file not created yet; use Push Sync).',
        401 || 403 =>
          'Authentication failed (HTTP ${res.statusCode}). Check Username & App Password.',
        _ => 'Connection test returned HTTP ${res.statusCode}.',
      };
      if (!mounted) return;
      setState(() {
        _isBusy = false;
        _statusIsError = !ok;
        _statusText = msg;
      });
      _showSnack(ok, msg);
    } catch (e) {
      if (!mounted) return;
      final msg = 'Connection failed: $e';
      setState(() {
        _isBusy = false;
        _statusIsError = true;
        _statusText = msg;
      });
      _showSnack(false, msg);
    } finally {
      client.close();
    }
  }

  Future<void> _runSync({required bool isPull}) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _statusIsError = false;
      _statusText = isPull
          ? 'Pulling flox_config.json from WebDAV...'
          : 'Pushing backup configuration to WebDAV...';
    });
    final result = isPull
        ? await WebDavSyncManager.instance.pullConfig(
            fileUrl: _urlCtrl.text,
            username: _userCtrl.text,
            password: _passCtrl.text,
          )
        : await WebDavSyncManager.instance.pushConfig(
            fileUrl: _urlCtrl.text,
            username: _userCtrl.text,
            password: _passCtrl.text,
          );
    if (result.ok) {
      await _persistCredentials(lastSyncedAt: DateTime.now().toIso8601String());
    }
    if (!mounted) return;
    setState(() {
      _isBusy = false;
      _statusIsError = !result.ok;
      _statusText = result.message;
    });
    _showSnack(result.ok, result.message);
  }

  Future<void> _saveAndClose() async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _statusIsError = false;
      _statusText = 'Saving WebDAV credentials...';
    });
    await _persistCredentials();
    if (!mounted) return;
    _showSnack(true, 'WebDAV credentials saved.');
    Navigator.of(context).maybePop();
  }

  Widget _actionButton({
    required FocusNode focusNode,
    required IconData icon,
    required String label,
    required Color accentColor,
    required FocusNode? prevFocus,
    required FocusNode? nextFocus,
    required VoidCallback onTap,
  }) {
    return FloxTvFocusable(
      focusNode: focusNode,
      borderRadius: BorderRadius.circular(11),
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          safeRequestFocus(_passFocus, isMounted: () => mounted);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowLeft &&
            prevFocus != null) {
          safeRequestFocus(prevFocus, isMounted: () => mounted);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
            nextFocus != null) {
          safeRequestFocus(nextFocus, isMounted: () => mounted);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      onTap: _isBusy ? null : onTap,
      builder: (_, focused) {
        final fg = focused ? kFloxTvInvertedText : Colors.white;
        return AnimatedContainer(
          duration: const Duration(milliseconds: 110),
          padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 11),
          decoration: BoxDecoration(
            color: focused ? kFloxTvFocusFill : const Color(0xFF141B29),
            borderRadius: BorderRadius.circular(11),
            border: Border.all(
              color: focused ? kFloxTvFocusFill : accentColor.withValues(alpha: 0.65),
              width: focused ? 2.2 : 1.2,
            ),
            boxShadow: focused ? kFloxTvDoubleRingShadows : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(icon, size: 17, color: focused ? kFloxTvInvertedText : accentColor),
              const SizedBox(width: 8),
              Text(
                label,
                style: TextStyle(
                  color: fg,
                  fontSize: FloxTypography.bodyTitleSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    return TvBackScope(
      canPop: true,
      onDismissOverlay: () {
        if (FloxTvBackCoordinator.tryDismissActiveTextInput(context)) {
          safeRequestFocus(_backFocus, isMounted: () => mounted);
          return true;
        }
        return false;
      },
      child: Scaffold(
        backgroundColor: FloxExtendedSettingsStore.effectiveBackground,
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 22, 28, 22),
            child: FocusTraversalGroup(
              policy: OrderedTraversalPolicy(),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  Row(
                    children: [
                      FloxInnerBackHomeHeader(
                        backFocusNode: _backFocus,
                        homeFocusNode: _homeFocus,
                        autofocusBack: true,
                        onBack: () => Navigator.of(context).maybePop(),
                        onHome: () => Navigator.of(context)
                            .popUntil((route) => route.isFirst),
                        onMoveDown: () => safeRequestFocus(
                          _urlFocus,
                          isMounted: () => mounted,
                        ),
                      ),
                      const SizedBox(width: 14),
                      const Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'WEBDAV LOGIN & SYNC',
                            style: TextStyle(
                              color: _accent,
                              fontSize: FloxTypography.badgeSize,
                              fontWeight: FontWeight.w800,
                              letterSpacing: 1.4,
                            ),
                          ),
                          Text(
                            'Optional cloud config backup & WebDAV server credentials',
                            style: TextStyle(
                              color: Colors.white70,
                              fontSize: FloxTypography.subtitleSize,
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                  const SizedBox(height: 18),
                  Expanded(
                    child: SingleChildScrollView(
                      child: Center(
                        child: ConstrainedBox(
                          constraints: const BoxConstraints(maxWidth: 680),
                          child: FloxCurvedPanel(
                            padding: const EdgeInsets.all(24),
                            radius: 18,
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.stretch,
                              children: [
                                Row(
                                  children: [
                                    Container(
                                      padding: const EdgeInsets.all(10),
                                      decoration: BoxDecoration(
                                        color: _accent.withValues(alpha: 0.16),
                                        borderRadius: BorderRadius.circular(11),
                                        border: Border.all(
                                          color: _accent.withValues(alpha: 0.5),
                                        ),
                                      ),
                                      child: const Icon(
                                        Icons.cloud_sync_rounded,
                                        color: _accent,
                                        size: 22,
                                      ),
                                    ),
                                    const SizedBox(width: 12),
                                    const Expanded(
                                      child: Column(
                                        crossAxisAlignment:
                                            CrossAxisAlignment.start,
                                        children: [
                                          Text(
                                            'Connect WebDAV Server',
                                            style: TextStyle(
                                              color: Colors.white,
                                              fontSize: FloxTypography
                                                  .sectionHeaderSize,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                          Text(
                                            'Firebase remains your primary sync. Use WebDAV optionally for flox_config.json backup & restore.',
                                            style: TextStyle(
                                              color: Colors.white60,
                                              fontSize:
                                                  FloxTypography.subtitleSize,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                                const SizedBox(height: 20),
                                FloxTvDialogTextField(
                                  controller: _urlCtrl,
                                  focusNode: _urlFocus,
                                  prevFocusNode: _backFocus,
                                  nextFocusNode: _userFocus,
                                  keyboardType: TextInputType.url,
                                  labelText: 'Server URL / WebDAV File URL',
                                  hintText:
                                      'https://dav.example.com/flox/flox_config.json',
                                ),
                                const SizedBox(height: 12),
                                FloxTvDialogTextField(
                                  controller: _userCtrl,
                                  focusNode: _userFocus,
                                  prevFocusNode: _urlFocus,
                                  nextFocusNode: _passFocus,
                                  labelText: 'Username',
                                  hintText: 'your-username',
                                ),
                                const SizedBox(height: 12),
                                FloxTvDialogTextField(
                                  controller: _passCtrl,
                                  focusNode: _passFocus,
                                  prevFocusNode: _userFocus,
                                  nextFocusNode: _testFocus,
                                  obscureText: true,
                                  labelText: 'Password / App Password',
                                  hintText: '••••••••••••',
                                ),
                                const SizedBox(height: 16),
                                Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 14,
                                    vertical: 11,
                                  ),
                                  decoration: BoxDecoration(
                                    color: _statusIsError
                                        ? const Color(0xFF7F1D1D)
                                            .withValues(alpha: 0.35)
                                        : Colors.white.withValues(alpha: 0.05),
                                    borderRadius: BorderRadius.circular(11),
                                    border: Border.all(
                                      color: _statusIsError
                                          ? const Color(0xFFF87171)
                                          : Colors.white12,
                                    ),
                                  ),
                                  child: Row(
                                    children: [
                                      if (_isBusy)
                                        const SizedBox(
                                          width: 15,
                                          height: 15,
                                          child: CircularProgressIndicator(
                                            strokeWidth: 2,
                                            color: _accent,
                                          ),
                                        )
                                      else
                                        Icon(
                                          _statusIsError
                                              ? Icons.error_outline_rounded
                                              : Icons.info_outline_rounded,
                                          size: 17,
                                          color: _statusIsError
                                              ? const Color(0xFFF87171)
                                              : const Color(0xFF34D399),
                                        ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: Text(
                                          _statusText,
                                          style: TextStyle(
                                            color: _statusIsError
                                                ? const Color(0xFFFCA5A5)
                                                : Colors.white
                                                    .withValues(alpha: 0.86),
                                            fontSize:
                                                FloxTypography.subtitleSize,
                                            fontWeight: FontWeight.w600,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                                const SizedBox(height: 20),
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    _actionButton(
                                      focusNode: _testFocus,
                                      icon: Icons.network_check_rounded,
                                      label: 'Test Connection',
                                      accentColor: _accent,
                                      prevFocus: null,
                                      nextFocus: _pullFocus,
                                      onTap: _testConnection,
                                    ),
                                    _actionButton(
                                      focusNode: _pullFocus,
                                      icon: Icons.cloud_download_rounded,
                                      label: 'Pull Sync (GET)',
                                      accentColor: const Color(0xFF34D399),
                                      prevFocus: _testFocus,
                                      nextFocus: _pushFocus,
                                      onTap: () => _runSync(isPull: true),
                                    ),
                                    _actionButton(
                                      focusNode: _pushFocus,
                                      icon: Icons.cloud_upload_rounded,
                                      label: 'Push Sync (PUT)',
                                      accentColor: _accent,
                                      prevFocus: _pullFocus,
                                      nextFocus: _saveFocus,
                                      onTap: () => _runSync(isPull: false),
                                    ),
                                    _actionButton(
                                      focusNode: _saveFocus,
                                      icon: Icons.save_rounded,
                                      label: 'Save & Back',
                                      accentColor: Colors.white70,
                                      prevFocus: _pushFocus,
                                      nextFocus: null,
                                      onTap: _saveAndClose,
                                    ),
                                  ],
                                ),
                              ],
                            ),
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
    );
  }
}

class FloxIptvPlaylistsScreen extends StatefulWidget {
  const FloxIptvPlaylistsScreen({super.key});

  @override
  State<FloxIptvPlaylistsScreen> createState() =>
      _FloxIptvPlaylistsScreenState();
}

class _FloxIptvPlaylistsScreenState extends State<FloxIptvPlaylistsScreen> {
  IptvSourceLoginType _selectedLoginType = IptvSourceLoginType.fromUrl;
  String? _stalkerFormError;
  bool _stalkerConnecting = false;

  final TextEditingController _nameCtrl = TextEditingController();
  final TextEditingController _urlOrServerCtrl = TextEditingController();
  final TextEditingController _userCtrl = TextEditingController();
  final TextEditingController _passCtrl = TextEditingController();
  final TextEditingController _macCtrl = TextEditingController();
  final TextEditingController _headerCtrl = TextEditingController();
  final TextEditingController _epgCtrl = TextEditingController();

  final FocusNode _backBtnFocus = FocusNode(debugLabel: 'iptv_playlists_back');
  final FocusNode _qrImportFocus = FocusNode(debugLabel: 'iptv_playlists_qr');
  final List<FocusNode> _modeFocusNodes = List<FocusNode>.generate(
    5,
    (i) => FocusNode(debugLabel: 'iptv_playlists_mode_$i'),
  );
  final FocusNode _nameFocus = FocusNode(debugLabel: 'iptv_playlists_name');
  final FocusNode _urlFocus = FocusNode(debugLabel: 'iptv_playlists_url');
  final FocusNode _userFocus = FocusNode(debugLabel: 'iptv_playlists_user');
  final FocusNode _passFocus = FocusNode(debugLabel: 'iptv_playlists_pass');
  final FocusNode _macFocus = FocusNode(debugLabel: 'iptv_playlists_mac');
  final FocusNode _headerFocus = FocusNode(debugLabel: 'iptv_playlists_header');
  final FocusNode _epgFocus = FocusNode(debugLabel: 'iptv_playlists_epg');
  final FocusNode _addPlaylistBtnFocus =
      FocusNode(debugLabel: 'iptv_playlists_add');

  @override
  void initState() {
    super.initState();
    FloxIptvIngestionStore.hydrateFromSources(FloxSettingsStore.iptvSources);
    FloxIptvIngestionStore.countsNotifier.addListener(_onIptvStoreChanged);
    FloxIptvIngestionStore.progressNotifier.addListener(_onIptvStoreChanged);
    final iptvConn = FloxSettingsStore.connectionById('iptv');
    if (FloxSettingsStore.iptvSources.isEmpty &&
        iptvConn.serverUrl.trim().isNotEmpty) {
      _urlOrServerCtrl.text = iptvConn.serverUrl.trim();
      _userCtrl.text = iptvConn.username.trim();
      _passCtrl.text = iptvConn.password.trim();
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      safeRequestFocus(_backBtnFocus, isMounted: () => mounted);
    });
  }

  void _onIptvStoreChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    FloxIptvIngestionStore.countsNotifier.removeListener(_onIptvStoreChanged);
    FloxIptvIngestionStore.progressNotifier
        .removeListener(_onIptvStoreChanged);
    _nameCtrl.dispose();
    _urlOrServerCtrl.dispose();
    _userCtrl.dispose();
    _passCtrl.dispose();
    _macCtrl.dispose();
    _headerCtrl.dispose();
    _epgCtrl.dispose();
    _backBtnFocus.dispose();
    _qrImportFocus.dispose();
    for (final node in _modeFocusNodes) {
      node.dispose();
    }
    _nameFocus.dispose();
    _urlFocus.dispose();
    _userFocus.dispose();
    _passFocus.dispose();
    _macFocus.dispose();
    _headerFocus.dispose();
    _epgFocus.dispose();
    _addPlaylistBtnFocus.dispose();
    super.dispose();
  }

  String get _primaryInputLabel {
    switch (_selectedLoginType) {
      case IptvSourceLoginType.fromUrl:
        return 'Playlist URL (M3U or M3U8)';
      case IptvSourceLoginType.fromFile:
        return 'File Path or Raw #EXTM3U Content';
      case IptvSourceLoginType.xtreamLogin:
        return 'Server URL (e.g. http://provider.com:8080)';
      case IptvSourceLoginType.stalkerLogin:
        return 'Stalker Portal URL (e.g. http://portal.com/c/)';
      case IptvSourceLoginType.m3u8Login:
        return 'Direct M3U8 Stream URL';
    }
  }

  String get _primaryInputHint {
    switch (_selectedLoginType) {
      case IptvSourceLoginType.fromUrl:
        return 'https://example.com/playlist.m3u8';
      case IptvSourceLoginType.fromFile:
        return 'D:\\playlists\\channels.m3u or #EXTM3U...';
      case IptvSourceLoginType.xtreamLogin:
        return 'https://tv.omiahub.com';
      case IptvSourceLoginType.stalkerLogin:
        return 'http://stalker.example.com/stalker_portal/c/';
      case IptvSourceLoginType.m3u8Login:
        return 'https://stream.example.com/live/index.m3u8';
    }
  }

  Future<void> _addPlaylistSource() async {
    final primary = _urlOrServerCtrl.text.trim();
    if (primary.isEmpty) return;

    String resolvedPrimary = primary;
    String resolvedMac = _macCtrl.text.trim();
    if (_selectedLoginType == IptvSourceLoginType.stalkerLogin) {
      if (resolvedMac.isEmpty) {
        setState(() {
          _stalkerFormError = 'Please enter a valid MAC address.';
        });
        return;
      }
      setState(() {
        _stalkerConnecting = true;
        _stalkerFormError = null;
      });
      final hs = await StalkerPortalClient.connectAndHandshake(
        rawUrl: primary,
        macAddress: resolvedMac,
        customHeader: _headerCtrl.text.trim(),
      );
      if (!mounted) return;
      if (!hs.ok) {
        setState(() {
          _stalkerConnecting = false;
          _stalkerFormError = hs.errorMessage;
        });
        return;
      }
      resolvedPrimary = hs.resolvedEndpoint;
      resolvedMac = hs.normalizedMac;
      setState(() => _stalkerConnecting = false);
    }

    final sanitized = _selectedLoginType == IptvSourceLoginType.xtreamLogin
        ? FloxIptvIngestionService.sanitizeXtreamInputs(
            serverUrl: resolvedPrimary,
            username: _userCtrl.text.trim(),
            password: _passCtrl.text.trim(),
          )
        : (
            serverUrl: resolvedPrimary,
            username: _userCtrl.text.trim(),
            password: _passCtrl.text.trim(),
            warning: null,
            extractedFromInput: false,
          );

    if (_selectedLoginType == IptvSourceLoginType.xtreamLogin &&
        (sanitized.username.isEmpty || sanitized.password.isEmpty)) {
      if (mounted) {
        ScaffoldMessenger.of(context)
          ..hideCurrentSnackBar()
          ..showSnackBar(
            SnackBar(
              backgroundColor: const Color(0xFF7F1D1D),
              content: Text(
                sanitized.warning ??
                    'Please enter valid Xtream username and password.',
              ),
            ),
          );
      }
      return;
    }

    final cleanServerOrUrl =
        sanitized.serverUrl.isNotEmpty ? sanitized.serverUrl : resolvedPrimary;
    final defaultName = _nameCtrl.text.trim().isNotEmpty
        ? _nameCtrl.text.trim()
        : (Uri.tryParse(cleanServerOrUrl)?.host.isNotEmpty == true
            ? Uri.parse(cleanServerOrUrl).host
            : 'IPTV Source ${FloxSettingsStore.iptvSources.length + 1}');

    final extracted =
        FloxIptvIngestionService.extractXtreamCredentials(cleanServerOrUrl);
    final resolvedUser = sanitized.username.isNotEmpty
        ? sanitized.username
        : (extracted?.username ?? '');
    final safeUserSlug =
        resolvedUser.replaceAll(RegExp(r'[^a-zA-Z0-9._-]'), '_');
    final newSource = IptvPlaylistSource(
      id: safeUserSlug.isNotEmpty
          ? '${DateTime.now().microsecondsSinceEpoch}_$safeUserSlug'
          : DateTime.now().microsecondsSinceEpoch.toString(),
      loginType: _selectedLoginType,
      name: defaultName,
      serverOrUrl: cleanServerOrUrl,
      username: resolvedUser,
      password: sanitized.password.isNotEmpty
          ? sanitized.password
          : (extracted?.password ?? ''),
      macAddress: resolvedMac,
      customHeader: _headerCtrl.text.trim(),
      epgUrl: _epgCtrl.text.trim(),
      isPrimary: FloxSettingsStore.iptvSources.isEmpty,
      sortOrder: FloxSettingsStore.iptvSources.length,
    );

    setState(() {
      FloxSettingsStore.iptvSources.add(newSource);
      FloxSettingsStore.normalizeIptvSortOrders();
      FloxSettingsStore.syncIptvConnectionSummary();
      FloxIptvIngestionService.resetSyncCooldown();
      _stalkerFormError = null;
      _nameCtrl.clear();
      _urlOrServerCtrl.clear();
      _userCtrl.clear();
      _passCtrl.clear();
      _macCtrl.clear();
      _headerCtrl.clear();
      _epgCtrl.clear();
    });

    await FloxProfileStorage.saveConnections();
    FloxSettingsStore.notifySyncChanged();
    if (!mounted) return;
    if (sanitized.warning != null) {
      ScaffoldMessenger.of(context)
        ..hideCurrentSnackBar()
        ..showSnackBar(
          SnackBar(
            backgroundColor: const Color(0xFF162032),
            content: Text(sanitized.warning!),
          ),
        );
    }
    unawaited(
      Navigator.of(context).push(
        MaterialPageRoute(
          builder: (syncCtx) => FloxInitialSyncScreen(
            onlySourceIds: [newSource.id],
            playlistLabel: 'Syncing "${newSource.name}"',
            onDone: () {
              if (Navigator.of(syncCtx).canPop()) {
                Navigator.of(syncCtx).pop();
              }
            },
          ),
        ),
      ),
    );
  }

  Future<void> _setSortMode(String mode) async {
    setState(() {
      FloxExtendedSettingsStore.iptvPlaylistSortMode = mode;
    });
    await FloxProfileStorage.saveExtendedSettings();
    FloxSettingsStore.notifySyncChanged();
  }

  Future<void> _pinPlaylistAsPrimary(IptvPlaylistSource src) async {
    setState(() {
      FloxSettingsStore.pinIptvPlaylistAsPrimary(src.id);
    });
    await FloxProfileStorage.saveConnections();
    FloxSettingsStore.notifySyncChanged();
  }

  Future<void> _movePlaylist(IptvPlaylistSource src, int delta) async {
    setState(() {
      FloxExtendedSettingsStore.iptvPlaylistSortMode = 'Custom / Pinned';
      FloxSettingsStore.moveIptvPlaylist(src.id, delta);
    });
    await FloxProfileStorage.saveExtendedSettings();
    await FloxProfileStorage.saveConnections();
    FloxSettingsStore.notifySyncChanged();
  }

  void _prefillAnotherUsername(IptvPlaylistSource src) {
    final sameServerCount = FloxSettingsStore.iptvSources
        .where((s) =>
            s.serverOrUrl.trim().toLowerCase() ==
            src.serverOrUrl.trim().toLowerCase())
        .length;
    setState(() {
      _selectedLoginType = IptvSourceLoginType.xtreamLogin;
      _nameCtrl.text = '${src.name} (${sameServerCount + 1})';
      _urlOrServerCtrl.text = src.serverOrUrl;
      _userCtrl.clear();
      _passCtrl.text = src.password;
      _headerCtrl.text = src.customHeader;
      _epgCtrl.text = src.epgUrl;
    });
    WidgetsBinding.instance.addPostFrameCallback((_) {
      safeRequestFocus(_userFocus, isMounted: () => mounted);
    });
  }

  Future<void> _removePlaylistSource(IptvPlaylistSource src) async {
    final confirmed = await showFloxDialogWithFocusRestore<bool>(
      context: context,
      builder: (ctx) => TvBackScope(
        canPop: true,
        popResult: false,
        child: AlertDialog(
        backgroundColor: const Color(0xFF131824),
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: const BorderSide(color: Color(0xFFF87171)),
        ),
        title: const Text(
          'Disconnect / Delete Playlist?',
          style: TextStyle(
            color: Colors.white,
            fontSize: FloxTypography.sectionHeaderSize,
            fontWeight: FontWeight.w800,
          ),
        ),
        content: Text(
          'Remove "${src.name}" from IPTV playlists and update Connections?',
          style: TextStyle(
            color: Colors.white.withValues(alpha: 0.78),
            fontSize: FloxTypography.bodyTitleSize,
          ),
        ),
        actions: [
          FloxTvFocusable(
            autofocus: true,
            borderRadius: BorderRadius.circular(8),
            onTap: () => Navigator.pop(ctx, false),
            builder: (context, focused) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: focused ? const Color(0xFF162032) : const Color(0xFF182032),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: focused ? const Color(0xFF38BDF8) : Colors.white24,
                  width: focused ? 2.0 : 1.0,
                ),
              ),
              child: const Text(
                'Cancel',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.bodyTitleSize,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ),
          FloxTvFocusable(
            borderRadius: BorderRadius.circular(8),
            onTap: () => Navigator.pop(ctx, true),
            builder: (context, focused) => Container(
              padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
              decoration: BoxDecoration(
                color: focused ? const Color(0xFFEF4444) : const Color(0xFF7F1D1D),
                borderRadius: BorderRadius.circular(8),
                border: Border.all(
                  color: focused ? Colors.white : const Color(0xFFF87171),
                  width: focused ? 2.0 : 1.0,
                ),
              ),
              child: const Text(
                'Disconnect & Delete',
                style: TextStyle(
                  color: Colors.white,
                  fontSize: FloxTypography.bodyTitleSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ),
          ),
        ],
      ),
      ),
    );
    if (confirmed != true || !mounted) return;
    setState(() {
      FloxSettingsStore.iptvSources.removeWhere((e) => e.id == src.id);
      if (FloxSettingsStore.iptvSources.isEmpty) {
        final iptvConn = FloxSettingsStore.connectionById('iptv');
        iptvConn.serverUrl = '';
        iptvConn.username = '';
        iptvConn.password = '';
        iptvConn.macAddress = '';
        iptvConn.isConnected = false;
        iptvConn.statusText = 'Not connected';
        FloxIptvIngestionStore.clear();
      } else {
        FloxSettingsStore.syncIptvConnectionSummary();
        FloxIptvIngestionService.resetSyncCooldown();
      }
    });
    await FloxProfileStorage.saveConnections();
    FloxSettingsStore.notifySyncChanged();
  }

  @override
  Widget build(BuildContext context) {
    final sources = FloxSettingsStore.sortedIptvSources(
      sortMode: FloxExtendedSettingsStore.iptvPlaylistSortMode,
    );
    final progress = FloxIptvIngestionStore.progressNotifier.value;
    final dispLive = FloxIptvIngestionStore.effectiveLiveCount;
    final dispVod = FloxIptvIngestionStore.effectiveVodCount;
    final dispSeries = FloxIptvIngestionStore.effectiveSeriesCount;
    final dispProg = FloxIptvIngestionStore.effectiveProgramCount;

    return TvBackScope(
      canPop: true,
      onDismissOverlay: () =>
          FloxTvBackCoordinator.tryDismissActiveTextInput(context),
      child: Scaffold(
          backgroundColor: const Color(0xFF090B10),
          body: SafeArea(
            child: Padding(
              padding: const EdgeInsets.fromLTRB(24, 18, 24, 18),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  FocusTraversalGroup(
                    policy: OrderedTraversalPolicy(),
                    child: Row(
                      children: [
                        FloxCompactBackButton(
                          focusNode: _backBtnFocus,
                          autofocus: true,
                          tooltip: 'Back',
                          onKeyEvent: (_, event) {
                            if (event is! KeyDownEvent &&
                                event is! KeyRepeatEvent) {
                              return KeyEventResult.ignored;
                            }
                            final key = event.logicalKey;
                            if (key == LogicalKeyboardKey.arrowRight) {
                              safeRequestFocus(_qrImportFocus);
                              return KeyEventResult.handled;
                            }
                            if (key == LogicalKeyboardKey.arrowDown &&
                                sources.isEmpty) {
                              safeRequestFocus(
                                _modeFocusNodes[_selectedLoginType.index],
                              );
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          onPressed: () {
                            if (Navigator.of(context).canPop()) {
                              Navigator.of(context).pop();
                            }
                          },
                        ),
                        const SizedBox(width: 12),
                        const Expanded(
                          child: Text(
                            'IPTV Playlists',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: FloxTypography.screenTitleSize,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                        if (sources.isNotEmpty) ...[
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 10,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: const Color(0xFF111520),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: const Color(0xFF38BDF8)
                                    .withValues(alpha: 0.35),
                              ),
                            ),
                            child: Text(
                              progress.isUpdating &&
                                      !progress.isSilentBackground &&
                                      !FloxIptvIngestionStore.stopRequested
                                  ? '${progress.phaseLabel}${progress.etaLabel.isNotEmpty ? ' • ${progress.etaLabel}' : ''}'
                                  : (FloxIptvDatabase.areAllSourcesUnifiedStalker(
                                          FloxSettingsStore.iptvSources)
                                      ? 'TV $dispLive / VOD $dispVod'
                                      : 'Live TV = $dispLive • Movies = $dispVod • Series = $dispSeries • TV Programs = $dispProg'),
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: FloxTypography.subtitleSize,
                                fontWeight: FontWeight.w700,
                              ),
                            ),
                          ),
                          const SizedBox(width: 10),
                        ],
                        FloxTvFocusable(
                          focusNode: _qrImportFocus,
                          borderRadius: BorderRadius.circular(10),
                          idleFillColor: const Color(0xFF111520),
                          focusFillColor: kFloxTvFocusFill,
                          idleBorderColor: const Color(0xFF38BDF8),
                          focusBorderColor: kFloxTvAccent,
                          padding: const EdgeInsets.symmetric(
                            horizontal: 12,
                            vertical: 8,
                          ),
                          onKeyEvent: (_, event) {
                            if (event is! KeyDownEvent &&
                                event is! KeyRepeatEvent) {
                              return KeyEventResult.ignored;
                            }
                            final key = event.logicalKey;
                            if (key == LogicalKeyboardKey.arrowLeft) {
                              safeRequestFocus(_backBtnFocus);
                              return KeyEventResult.handled;
                            }
                            if (key == LogicalKeyboardKey.arrowDown) {
                              safeRequestFocus(
                                _modeFocusNodes[_selectedLoginType.index],
                              );
                              return KeyEventResult.handled;
                            }
                            return KeyEventResult.ignored;
                          },
                          onTap: () => FloxQrImportService.showImportDialog(
                            context,
                            initialTarget: FloxQrTarget.playlist,
                            onImported: () => setState(() {}),
                          ),
                          child: const Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Icon(
                                Icons.qr_code_scanner_rounded,
                                size: 15,
                              ),
                              SizedBox(width: 6),
                              Text(
                                'QR Import',
                                style: TextStyle(
                                  fontSize: FloxTypography.bodyTitleSize,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                  const SizedBox(height: 14),
                  Expanded(
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        SizedBox(
                          width: 268,
                          child: FocusTraversalGroup(
                            policy: ReadingOrderTraversalPolicy(),
                            child: ListView(
                        children: [
                          if (sources.length > 1) ...[
                            Padding(
                              padding: const EdgeInsets.only(bottom: 10),
                              child: Wrap(
                                spacing: 6,
                                runSpacing: 6,
                                children: [
                                  for (final mode
                                      in FloxSettingsStore.iptvSortModes)
                                    FloxTvFocusable(
                                      borderRadius: BorderRadius.circular(8),
                                      onTap: () => _setSortMode(mode),
                                      builder: (_, focused) {
                                        final selected =
                                            FloxExtendedSettingsStore
                                                    .iptvPlaylistSortMode ==
                                                mode;
                                        return Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 9,
                                            vertical: 5,
                                          ),
                                          decoration: BoxDecoration(
                                            color: focused
                                                ? kFloxTvFocusFill
                                                : (selected
                                                    ? const Color(0xFF13293D)
                                                    : const Color(0xFF111520)),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(
                                              color: focused
                                                  ? kFloxTvAccent
                                                  : (selected
                                                      ? const Color(0xFF00D4FF)
                                                      : Colors.white24),
                                              width: focused ? 2.0 : 1.0,
                                            ),
                                            boxShadow: focused
                                                ? kFloxTvDoubleRingShadows
                                                : null,
                                          ),
                                          child: Text(
                                            mode,
                                            style: TextStyle(
                                              color: focused
                                                  ? kFloxTvInvertedText
                                                  : (selected
                                                      ? const Color(0xFF00D4FF)
                                                      : Colors.white70),
                                              fontSize:
                                                  FloxTypography.badgeSize,
                                              fontWeight: FontWeight.w700,
                                            ),
                                          ),
                                        );
                                      },
                                    ),
                                ],
                              ),
                            ),
                          ],
                          for (int srcIdx = 0; srcIdx < sources.length; srcIdx++) ...[
                            Builder(
                              builder: (_) {
                                final src = sources[srcIdx];
                                return Container(
                              margin: const EdgeInsets.only(bottom: 8),
                              padding: const EdgeInsets.symmetric(
                                horizontal: 12,
                                vertical: 10,
                              ),
                              decoration: BoxDecoration(
                                color: const Color(0xFF111520),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: src.isPrimary
                                      ? const Color(0xFF34D399)
                                      : const Color(0xFF10B981)
                                          .withValues(alpha: 0.35),
                                  width: src.isPrimary ? 1.5 : 1.0,
                                ),
                              ),
                              child: Column(
                                crossAxisAlignment: CrossAxisAlignment.start,
                                children: [
                                  Row(
                                    children: [
                                      Expanded(
                                        child: Text(
                                          src.name,
                                          maxLines: 1,
                                          overflow: TextOverflow.ellipsis,
                                          style: const TextStyle(
                                            color: Colors.white,
                                            fontSize:
                                                FloxTypography.bodyTitleSize,
                                            fontWeight: FontWeight.w700,
                                          ),
                                        ),
                                      ),
                                      if (src.isPrimary)
                                        Container(
                                          margin:
                                              const EdgeInsets.only(left: 6),
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 6,
                                            vertical: 2,
                                          ),
                                          decoration: BoxDecoration(
                                            color: const Color(0xFF34D399)
                                                .withValues(alpha: 0.18),
                                            borderRadius:
                                                BorderRadius.circular(5),
                                            border: Border.all(
                                              color: const Color(0xFF34D399),
                                            ),
                                          ),
                                          child: const Text(
                                            'PRIMARY',
                                            style: TextStyle(
                                              color: Color(0xFF34D399),
                                              fontSize: 9.5,
                                              fontWeight: FontWeight.w900,
                                            ),
                                          ),
                                        ),
                                    ],
                                  ),
                                  const SizedBox(height: 2),
                                  Text(
                                    '${src.loginTypeLabel} • ${src.serverOrUrl}',
                                    maxLines: 1,
                                    overflow: TextOverflow.ellipsis,
                                    style: TextStyle(
                                      color: Colors.white.withValues(alpha: 0.55),
                                      fontSize: FloxTypography.subtitleSize,
                                    ),
                                  ),
                                  if (src.tvCount > 0 ||
                                      src.movieCount > 0 ||
                                      src.seriesCount > 0) ...[
                                    const SizedBox(height: 3),
                                    Text(
                                      FloxIptvDatabase.isUnifiedStalkerSource(src)
                                          ? 'TV ${src.tvCount} / VOD ${src.movieCount}'
                                          : 'TV ${src.tvCount} • Movies ${src.movieCount} • Series ${src.seriesCount} • Programs ${src.programCount > 0 ? src.programCount : src.tvCount * 2}',
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: const TextStyle(
                                        color: Color(0xFF38BDF8),
                                        fontSize: FloxTypography.badgeSize,
                                        fontWeight: FontWeight.w700,
                                      ),
                                    ),
                                  ],
                                  const SizedBox(height: 8),
                                  Wrap(
                                    spacing: 6,
                                    runSpacing: 6,
                                    children: [
                                      if (!src.isPrimary)
                                        FloxTvFocusable(
                                          borderRadius: BorderRadius.circular(8),
                                          onTap: () =>
                                              _pinPlaylistAsPrimary(src),
                                          builder: (context, focused) =>
                                              Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: focused
                                                  ? kFloxTvFocusFill
                                                  : const Color(0xFF142130),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: focused
                                                    ? kFloxTvAccent
                                                    : Colors.white24,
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
                                                  Icons.push_pin_outlined,
                                                  size: 12,
                                                  color: focused
                                                      ? kFloxTvInvertedText
                                                      : const Color(0xFF34D399),
                                                ),
                                                const SizedBox(width: 4),
                                                Text(
                                                  'Pin Primary',
                                                  style: TextStyle(
                                                    color: focused
                                                        ? kFloxTvInvertedText
                                                        : Colors.white,
                                                    fontSize: FloxTypography
                                                        .subtitleSize,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      if (srcIdx > 0)
                                        FloxTvFocusable(
                                          borderRadius: BorderRadius.circular(8),
                                          onTap: () => _movePlaylist(src, -1),
                                          builder: (context, focused) =>
                                              Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: focused
                                                  ? kFloxTvFocusFill
                                                  : const Color(0xFF142130),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: focused
                                                    ? kFloxTvAccent
                                                    : Colors.white24,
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
                                                  Icons.arrow_upward_rounded,
                                                  size: 12,
                                                  color: focused
                                                      ? kFloxTvInvertedText
                                                      : Colors.white70,
                                                ),
                                                const SizedBox(width: 3),
                                                Text(
                                                  'Up',
                                                  style: TextStyle(
                                                    color: focused
                                                        ? kFloxTvInvertedText
                                                        : Colors.white,
                                                    fontSize: FloxTypography
                                                        .subtitleSize,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      if (srcIdx < sources.length - 1)
                                        FloxTvFocusable(
                                          borderRadius: BorderRadius.circular(8),
                                          onTap: () => _movePlaylist(src, 1),
                                          builder: (context, focused) =>
                                              Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 8,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: focused
                                                  ? kFloxTvFocusFill
                                                  : const Color(0xFF142130),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: focused
                                                    ? kFloxTvAccent
                                                    : Colors.white24,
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
                                                  Icons.arrow_downward_rounded,
                                                  size: 12,
                                                  color: focused
                                                      ? kFloxTvInvertedText
                                                      : Colors.white70,
                                                ),
                                                const SizedBox(width: 3),
                                                Text(
                                                  'Down',
                                                  style: TextStyle(
                                                    color: focused
                                                        ? kFloxTvInvertedText
                                                        : Colors.white,
                                                    fontSize: FloxTypography
                                                        .subtitleSize,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      if (src.loginType ==
                                              IptvSourceLoginType.xtreamLogin ||
                                          src.username.trim().isNotEmpty)
                                        FloxTvFocusable(
                                          borderRadius: BorderRadius.circular(8),
                                          onTap: () =>
                                              _prefillAnotherUsername(src),
                                          builder: (context, focused) =>
                                              Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 9,
                                              vertical: 6,
                                            ),
                                            decoration: BoxDecoration(
                                              color: focused
                                                  ? kFloxTvFocusFill
                                                  : const Color(0xFF0E2235),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: focused
                                                    ? kFloxTvAccent
                                                    : const Color(0xFF00D4FF)
                                                        .withValues(alpha: 0.55),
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
                                                  Icons.person_add_alt_1_rounded,
                                                  size: 13,
                                                  color: focused
                                                      ? kFloxTvInvertedText
                                                      : const Color(0xFF00D4FF),
                                                ),
                                                const SizedBox(width: 5),
                                                Text(
                                                  'Add username',
                                                  style: TextStyle(
                                                    color: focused
                                                        ? kFloxTvInvertedText
                                                        : Colors.white,
                                                    fontSize: FloxTypography
                                                        .subtitleSize,
                                                    fontWeight: FontWeight.w700,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      FloxTvFocusable(
                                        borderRadius: BorderRadius.circular(8),
                                        onTap: () => _removePlaylistSource(src),
                                        builder: (context, focused) =>
                                            Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 6,
                                          ),
                                          decoration: BoxDecoration(
                                            color: focused
                                                ? const Color(0xFFEF4444)
                                                : const Color(0xFF7F1D1D)
                                                    .withValues(alpha: 0.45),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(
                                              color: focused
                                                  ? Colors.white
                                                  : const Color(0xFFF87171)
                                                      .withValues(alpha: 0.5),
                                              width: focused ? 2.0 : 1.0,
                                            ),
                                          ),
                                          child: const Row(
                                            mainAxisSize: MainAxisSize.min,
                                            children: [
                                              Icon(
                                                Icons.link_off_rounded,
                                                size: 13,
                                                color: Colors.white,
                                              ),
                                              SizedBox(width: 5),
                                              Text(
                                                'Disconnect / Delete',
                                                style: TextStyle(
                                                  color: Colors.white,
                                                  fontSize: FloxTypography
                                                      .subtitleSize,
                                                  fontWeight: FontWeight.w700,
                                                ),
                                              ),
                                            ],
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                              ),
                            );
                              },
                            ),
                          ],
                        ],
                      ),
                          ),
                    ),
                    const SizedBox(width: 24),
                    Expanded(
                      child: Builder(
                        builder: (_) {
                          final activeModeFocus =
                              _modeFocusNodes[_selectedLoginType.index];
                          final urlNext = _selectedLoginType ==
                                  IptvSourceLoginType.xtreamLogin
                              ? _userFocus
                              : (_selectedLoginType ==
                                      IptvSourceLoginType.stalkerLogin
                                  ? _macFocus
                                  : (_selectedLoginType ==
                                          IptvSourceLoginType.m3u8Login
                                      ? _headerFocus
                                      : _epgFocus));
                          final epgPrev = _selectedLoginType ==
                                  IptvSourceLoginType.xtreamLogin
                              ? _passFocus
                              : (_selectedLoginType ==
                                      IptvSourceLoginType.stalkerLogin
                                  ? _macFocus
                                  : (_selectedLoginType ==
                                          IptvSourceLoginType.m3u8Login
                                      ? _headerFocus
                                      : _urlFocus));
                          const modeDefs = [
                            (
                              IptvSourceLoginType.fromUrl,
                              Icons.link_rounded,
                              'From URL',
                              'M3U / M3U8 link',
                            ),
                            (
                              IptvSourceLoginType.fromFile,
                              Icons.folder_open_rounded,
                              'From file',
                              'File or #EXTM3U',
                            ),
                            (
                              IptvSourceLoginType.xtreamLogin,
                              Icons.vpn_key_outlined,
                              'Xtream login',
                              'Server, user, pass',
                            ),
                            (
                              IptvSourceLoginType.stalkerLogin,
                              Icons.router_outlined,
                              'Stalker login',
                              'Portal & MAC',
                            ),
                            (
                              IptvSourceLoginType.m3u8Login,
                              Icons.stream_rounded,
                              'M3U8 login',
                              'HLS & headers',
                            ),
                          ];
                          return FocusTraversalGroup(
                            policy: OrderedTraversalPolicy(),
                            child: ListView(
                              children: [
                                Wrap(
                                  spacing: 10,
                                  runSpacing: 10,
                                  children: [
                                    for (int i = 0; i < modeDefs.length; i++)
                                      FocusTraversalOrder(
                                        order: NumericFocusOrder(1.0 + i * 0.1),
                                        child: _IptvModeCard(
                                          focusNode: _modeFocusNodes[i],
                                          icon: modeDefs[i].$2,
                                          title: modeDefs[i].$3,
                                          subtitle: modeDefs[i].$4,
                                          selected: _selectedLoginType ==
                                              modeDefs[i].$1,
                                          onKeyEvent: (_, event) {
                                            if (event is! KeyDownEvent &&
                                                event is! KeyRepeatEvent) {
                                              return KeyEventResult.ignored;
                                            }
                                            final key = event.logicalKey;
                                            if (key ==
                                                LogicalKeyboardKey.arrowDown) {
                                              safeRequestFocus(_nameFocus);
                                              return KeyEventResult.handled;
                                            }
                                            if (key ==
                                                LogicalKeyboardKey.arrowUp) {
                                              safeRequestFocus(_qrImportFocus);
                                              return KeyEventResult.handled;
                                            }
                                            if (key ==
                                                LogicalKeyboardKey.arrowLeft) {
                                              if (i > 0) {
                                                safeRequestFocus(
                                                  _modeFocusNodes[i - 1],
                                                );
                                                return KeyEventResult.handled;
                                              }
                                              return KeyEventResult.ignored;
                                            }
                                            if (key ==
                                                LogicalKeyboardKey.arrowRight) {
                                              if (i < modeDefs.length - 1) {
                                                safeRequestFocus(
                                                  _modeFocusNodes[i + 1],
                                                );
                                              }
                                              return KeyEventResult.handled;
                                            }
                                            return KeyEventResult.ignored;
                                          },
                                          onTap: () => setState(() {
                                            _selectedLoginType = modeDefs[i].$1;
                                            _stalkerFormError = null;
                                          }),
                                        ),
                                      ),
                                  ],
                                ),
                                const SizedBox(height: 14),
                                FocusTraversalOrder(
                                  order: const NumericFocusOrder(2.0),
                                  child: _IptvInputField(
                                    controller: _nameCtrl,
                                    focusNode: _nameFocus,
                                    prevFocusNode: activeModeFocus,
                                    nextFocusNode: _urlFocus,
                                    icon: Icons.label_outline_rounded,
                                    label: 'Playlist Name',
                                    hint: 'My Live TV / Sports Portal',
                                  ),
                                ),
                                const SizedBox(height: 10),
                                FocusTraversalOrder(
                                  order: const NumericFocusOrder(3.0),
                                  child: _IptvInputField(
                                    controller: _urlOrServerCtrl,
                                    focusNode: _urlFocus,
                                    prevFocusNode: _nameFocus,
                                    nextFocusNode: urlNext,
                                    icon: Icons.link_rounded,
                                    label: _primaryInputLabel,
                                    hint: _primaryInputHint,
                                  ),
                                ),
                                if (_selectedLoginType ==
                                    IptvSourceLoginType.xtreamLogin) ...[
                                  const SizedBox(height: 10),
                                  Row(
                                    children: [
                                      Expanded(
                                        child: FocusTraversalOrder(
                                          order: const NumericFocusOrder(4.0),
                                          child: _IptvInputField(
                                            controller: _userCtrl,
                                            focusNode: _userFocus,
                                            prevFocusNode: _urlFocus,
                                            nextFocusNode: _epgFocus,
                                            rightFocusNode: _passFocus,
                                            icon: Icons.person_outline_rounded,
                                            label: 'Username',
                                            hint: 'xtream_username',
                                          ),
                                        ),
                                      ),
                                      const SizedBox(width: 10),
                                      Expanded(
                                        child: FocusTraversalOrder(
                                          order: const NumericFocusOrder(4.1),
                                          child: _IptvInputField(
                                            controller: _passCtrl,
                                            focusNode: _passFocus,
                                            prevFocusNode: _urlFocus,
                                            nextFocusNode: _epgFocus,
                                            leftFocusNode: _userFocus,
                                            icon: Icons.lock_outline_rounded,
                                            label: 'Password',
                                            hint: '••••••••••••',
                                            obscureText: true,
                                          ),
                                        ),
                                      ),
                                    ],
                                  ),
                                ],
                                if (_selectedLoginType ==
                                    IptvSourceLoginType.stalkerLogin) ...[
                                  const SizedBox(height: 10),
                                  FocusTraversalOrder(
                                    order: const NumericFocusOrder(4.0),
                                    child: _IptvInputField(
                                      controller: _macCtrl,
                                      focusNode: _macFocus,
                                      prevFocusNode: _urlFocus,
                                      nextFocusNode: _epgFocus,
                                      icon: Icons.memory_rounded,
                                      label: 'MAC Address',
                                      hint: '00:1A:79:XX:XX:XX',
                                      style: const TextStyle(
                                        color: Colors.white,
                                        fontSize: FloxTypography.bodyTitleSize,
                                        fontFamily: 'monospace',
                                      ),
                                    ),
                                  ),
                                  if (_stalkerFormError != null &&
                                      _stalkerFormError!.isNotEmpty) ...[
                                    const SizedBox(height: 8),
                                    Container(
                                      width: double.infinity,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 10,
                                        vertical: 8,
                                      ),
                                      decoration: BoxDecoration(
                                        color: const Color(0xFF3B1520),
                                        borderRadius: BorderRadius.circular(8),
                                        border: Border.all(
                                          color: const Color(0xFFF87171)
                                              .withValues(alpha: 0.65),
                                        ),
                                      ),
                                      child: Row(
                                        children: [
                                          const Icon(
                                            Icons.error_outline_rounded,
                                            color: Color(0xFFFCA5A5),
                                            size: 16,
                                          ),
                                          const SizedBox(width: 8),
                                          Expanded(
                                            child: Text(
                                              _stalkerFormError!,
                                              style: const TextStyle(
                                                color: Color(0xFFFECACA),
                                                fontSize:
                                                    FloxTypography.subtitleSize,
                                                fontWeight: FontWeight.w600,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ],
                                if (_selectedLoginType ==
                                    IptvSourceLoginType.m3u8Login) ...[
                                  const SizedBox(height: 10),
                                  FocusTraversalOrder(
                                    order: const NumericFocusOrder(4.0),
                                    child: _IptvInputField(
                                      controller: _headerCtrl,
                                      focusNode: _headerFocus,
                                      prevFocusNode: _urlFocus,
                                      nextFocusNode: _epgFocus,
                                      icon: Icons.http_rounded,
                                      label:
                                          'Custom User-Agent / Referer (optional)',
                                      hint: 'User-Agent=OmiaTV/1.0',
                                    ),
                                  ),
                                ],
                                const SizedBox(height: 10),
                                FocusTraversalOrder(
                                  order: const NumericFocusOrder(5.0),
                                  child: _IptvInputField(
                                    controller: _epgCtrl,
                                    focusNode: _epgFocus,
                                    prevFocusNode: epgPrev,
                                    nextFocusNode: _addPlaylistBtnFocus,
                                    textInputAction: TextInputAction.done,
                                    icon: Icons.notes_rounded,
                                    label: 'EPG URL (XMLTV, optional)',
                                    hint: 'https://example.com/epg.xml',
                                  ),
                                ),
                                const SizedBox(height: 14),
                                Align(
                                  alignment: Alignment.centerRight,
                                  child: FocusTraversalOrder(
                                    order: const NumericFocusOrder(6.0),
                                    child: FloxTvFocusable(
                                      focusNode: _addPlaylistBtnFocus,
                                      borderRadius: BorderRadius.circular(10),
                                      idleFillColor: const Color(0xFF14293D),
                                      focusFillColor: kFloxTvFocusFill,
                                      idleBorderColor: kFloxTvAccent,
                                      focusBorderColor: kFloxTvAccent,
                                      padding: const EdgeInsets.symmetric(
                                        horizontal: 18,
                                        vertical: 11,
                                      ),
                                      onKeyEvent: (_, event) {
                                        if (event is! KeyDownEvent &&
                                            event is! KeyRepeatEvent) {
                                          return KeyEventResult.ignored;
                                        }
                                        final key = event.logicalKey;
                                        if (key == LogicalKeyboardKey.arrowUp) {
                                          safeRequestFocus(_epgFocus);
                                          return KeyEventResult.handled;
                                        }
                                        if (key ==
                                            LogicalKeyboardKey.arrowDown) {
                                          return KeyEventResult.handled;
                                        }
                                        return KeyEventResult.ignored;
                                      },
                                      onTap: _stalkerConnecting
                                          ? null
                                          : _addPlaylistSource,
                                      child: Row(
                                        mainAxisSize: MainAxisSize.min,
                                        children: [
                                          const Icon(Icons.add_rounded,
                                              size: 16),
                                          const SizedBox(width: 6),
                                          Text(
                                            _stalkerConnecting
                                                ? 'Connecting…'
                                                : 'Add Playlist',
                                            style: const TextStyle(
                                              fontSize:
                                                  FloxTypography.bodyTitleSize,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          );
                        },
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
    );
  }
}

class _IptvModeCard extends StatelessWidget {
  final FocusNode? focusNode;
  final IconData icon;
  final String title;
  final String subtitle;
  final bool selected;
  final KeyEventResult Function(FocusNode node, KeyEvent event)? onKeyEvent;
  final VoidCallback onTap;

  const _IptvModeCard({
    this.focusNode,
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.selected,
    this.onKeyEvent,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return FloxTvFocusable(
      focusNode: focusNode,
      onKeyEvent: onKeyEvent,
      borderRadius: BorderRadius.circular(12),
      onTap: onTap,
      builder: (context, focused) {
        final titleColor = focused
            ? kFloxTvInvertedText
            : (selected ? kFloxTvAccent : Colors.white);
        final subColor = focused
            ? kFloxTvInvertedText.withValues(alpha: 0.78)
            : Colors.white.withValues(alpha: 0.55);
        return Container(
          width: 155,
          padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 10),
          decoration: BoxDecoration(
            color: focused
                ? kFloxTvFocusFill
                : (selected
                    ? const Color(0xFF13293D)
                    : const Color(0xFF111520)),
            borderRadius: BorderRadius.circular(12),
            border: Border.all(
              color: focused || selected
                  ? kFloxTvAccent
                  : Colors.white.withValues(alpha: 0.1),
              width: focused ? 2.0 : (selected ? 1.5 : 1.0),
            ),
            boxShadow: focused ? kFloxTvDoubleRingShadows : null,
          ),
          child: Column(
            children: [
              Icon(
                icon,
                size: 18,
                color: focused
                    ? kFloxTvInvertedText
                    : (selected ? kFloxTvAccent : Colors.white70),
              ),
              const SizedBox(height: 6),
              Text(
                title,
                style: TextStyle(
                  color: titleColor,
                  fontSize: FloxTypography.bodyTitleSize,
                  fontWeight: FontWeight.w800,
                ),
              ),
              Text(
                subtitle,
                style: TextStyle(
                  color: subColor,
                  fontSize: FloxTypography.subtitleSize,
                ),
              ),
            ],
          ),
        );
      },
    );
  }
}

class _IptvInputField extends StatefulWidget {
  final TextEditingController controller;
  final FocusNode focusNode;
  final FocusNode? nextFocusNode;
  final FocusNode? prevFocusNode;
  final FocusNode? leftFocusNode;
  final FocusNode? rightFocusNode;
  final TextInputAction? textInputAction;
  final IconData? icon;
  final String label;
  final String? hint;
  final bool obscureText;
  final int maxLines;
  final TextStyle? style;

  const _IptvInputField({
    required this.controller,
    required this.focusNode,
    this.nextFocusNode,
    this.prevFocusNode,
    this.leftFocusNode,
    this.rightFocusNode,
    this.textInputAction,
    this.icon,
    required this.label,
    this.hint,
    this.obscureText = false,
    this.maxLines = 1,
    this.style,
  });

  @override
  State<_IptvInputField> createState() => _IptvInputFieldState();
}

class _IptvInputFieldState extends State<_IptvInputField> {
  late final FocusNode _inputFocusNode;
  bool _isEditing = false;
  bool _navFocused = false;
  bool _inputFocused = false;

  @override
  void initState() {
    super.initState();
    _inputFocusNode = FocusNode(
      debugLabel: '${widget.focusNode.debugLabel ?? 'iptv_field'}_input',
      canRequestFocus: false,
      skipTraversal: true,
    );
    _inputFocusNode.addListener(_onInputFocusChanged);
  }

  @override
  void dispose() {
    _inputFocusNode.removeListener(_onInputFocusChanged);
    _inputFocusNode.dispose();
    super.dispose();
  }

  void _onInputFocusChanged() {
    final hasFocus = _inputFocusNode.hasFocus;
    if (hasFocus) {
      if (mounted && !_inputFocused) {
        setState(() => _inputFocused = true);
      }
      return;
    }
    final wasFocused = _inputFocused;
    if (mounted && _inputFocused) {
      setState(() => _inputFocused = false);
    }
    if (wasFocused && _isEditing) {
      _lockKeyboard();
    }
  }

  void _lockKeyboard() {
    _isEditing = false;
    _inputFocusNode.canRequestFocus = false;
    _inputFocusNode.skipTraversal = true;
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (mounted) {
      setState(() {});
    }
  }

  void _enterEditMode() {
    if (_isEditing) {
      safeRequestFocus(_inputFocusNode, isMounted: () => mounted);
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
      return;
    }
    _inputFocusNode.canRequestFocus = true;
    _inputFocusNode.skipTraversal = false;
    setState(() => _isEditing = true);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted || !_isEditing) return;
      safeRequestFocus(_inputFocusNode, isMounted: () => mounted);
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    });
  }

  void _exitEditMode({FocusNode? moveTo}) {
    final target = moveTo ?? widget.focusNode;
    _isEditing = false;
    _inputFocused = false;
    _inputFocusNode.canRequestFocus = false;
    _inputFocusNode.skipTraversal = true;
    if (_inputFocusNode.hasFocus) {
      _inputFocusNode.unfocus();
    }
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    if (mounted) {
      setState(() {});
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      safeRequestFocus(target);
    });
  }

  KeyEventResult _handleKeyEvent(FocusNode node, KeyEvent event) {
    final key = event.logicalKey;

    if (_isEditing) {
      if (isTvBackKey(key)) {
        if (event is KeyDownEvent) {
          _exitEditMode(moveTo: widget.focusNode);
        }
        return KeyEventResult.handled;
      }
      if (widget.maxLines == 1 &&
          (event is KeyDownEvent || event is KeyRepeatEvent)) {
        if (key == LogicalKeyboardKey.arrowDown) {
          _exitEditMode(moveTo: widget.nextFocusNode ?? widget.focusNode);
          return KeyEventResult.handled;
        }
        if (key == LogicalKeyboardKey.arrowUp) {
          _exitEditMode(moveTo: widget.prevFocusNode ?? widget.focusNode);
          return KeyEventResult.handled;
        }
      }
      return KeyEventResult.ignored;
    }

    if (event is KeyDownEvent && isTvSelectKey(key)) {
      _enterEditMode();
      return KeyEventResult.handled;
    }
    if (event is KeyDownEvent || event is KeyRepeatEvent) {
      if (key == LogicalKeyboardKey.arrowDown) {
        if (widget.nextFocusNode != null) {
          safeRequestFocus(widget.nextFocusNode);
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowUp) {
        if (widget.prevFocusNode != null) {
          safeRequestFocus(widget.prevFocusNode);
        }
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowLeft && widget.leftFocusNode != null) {
        safeRequestFocus(widget.leftFocusNode);
        return KeyEventResult.handled;
      }
      if (key == LogicalKeyboardKey.arrowRight &&
          widget.rightFocusNode != null) {
        safeRequestFocus(widget.rightFocusNode);
        return KeyEventResult.handled;
      }
    }
    return KeyEventResult.ignored;
  }

  @override
  Widget build(BuildContext context) {
    final isHighlighted = _navFocused || _inputFocused || _isEditing;

    return Focus(
      focusNode: widget.focusNode,
      autofocus: false,
      onFocusChange: (focused) {
        if (mounted && _navFocused != focused) {
          setState(() => _navFocused = focused);
        }
        if (focused) {
          WidgetsBinding.instance.addPostFrameCallback((_) {
            if (!mounted || !context.mounted) return;
            safeEnsureVisible(
              context,
              alignment: 0.2,
              duration: const Duration(milliseconds: 120),
              curve: Curves.easeOut,
            );
          });
        }
      },
      onKeyEvent: _handleKeyEvent,
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: _enterEditMode,
        child: AnimatedContainer(
          duration: const Duration(milliseconds: 120),
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(10),
            boxShadow: isHighlighted ? [kFloxTvFocusGlow] : null,
          ),
          child: IgnorePointer(
            ignoring: !_isEditing,
            child: TextField(
              controller: widget.controller,
              focusNode: _inputFocusNode,
              autofocus: false,
              readOnly: !_isEditing,
              showCursor: _isEditing,
              enableInteractiveSelection: _isEditing,
              obscureText: widget.obscureText,
              maxLines: widget.maxLines,
              cursorColor: kFloxTvAccent,
              textInputAction: widget.textInputAction ??
                  (widget.nextFocusNode != null
                      ? TextInputAction.next
                      : TextInputAction.done),
              onEditingComplete: () {},
              onSubmitted: (_) => _exitEditMode(moveTo: widget.focusNode),
              style: widget.style ??
                  const TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.bodyTitleSize,
                  ),
              decoration: InputDecoration(
                labelText: widget.label,
                hintText: widget.hint,
                prefixIcon: widget.icon != null
                    ? Icon(
                        widget.icon,
                        size: 16,
                        color: isHighlighted ? kFloxTvAccent : Colors.white54,
                      )
                    : null,
                suffixIcon: isHighlighted
                    ? Icon(
                        _isEditing
                            ? Icons.keyboard_hide_rounded
                            : Icons.keyboard_rounded,
                        size: 16,
                        color: kFloxTvAccent,
                      )
                    : null,
                labelStyle: TextStyle(
                  color: isHighlighted
                      ? kFloxTvAccent
                      : Colors.white.withValues(alpha: 0.65),
                  fontSize: FloxTypography.bodyTitleSize,
                  fontWeight:
                      isHighlighted ? FontWeight.w700 : FontWeight.normal,
                ),
                floatingLabelStyle: const TextStyle(
                  color: kFloxTvAccent,
                  fontSize: FloxTypography.bodyTitleSize,
                  fontWeight: FontWeight.w700,
                ),
                hintStyle: TextStyle(
                  color: Colors.white.withValues(alpha: 0.35),
                  fontSize: FloxTypography.bodyTitleSize,
                ),
                filled: true,
                fillColor: kFloxTvBg,
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: isHighlighted ? kFloxTvAccent : Colors.white12,
                    width: isHighlighted ? 2.5 : 1.0,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide:
                      const BorderSide(color: kFloxTvAccent, width: 2.5),
                ),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class FloxTrackingSettingsScreen extends StatefulWidget {
  const FloxTrackingSettingsScreen({super.key});

  @override
  State<FloxTrackingSettingsScreen> createState() =>
      _FloxTrackingSettingsScreenState();
}

class _FloxTrackingSettingsScreenState
    extends State<FloxTrackingSettingsScreen> {
  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
          Navigator.pop(context);
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF090B10),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.fromLTRB(28, 20, 28, 20),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    IconButton(
                      onPressed: () => Navigator.pop(context),
                      icon: const Icon(
                        Icons.arrow_back_rounded,
                        color: Colors.white,
                      ),
                    ),
                    const SizedBox(width: 8),
                    const Text(
                      'Tracking',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: FloxTypography.sectionHeaderSize,
                        fontWeight: FontWeight.w800,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                FloxTvFocusable(
                  autofocus: true,
                  borderRadius: BorderRadius.circular(12),
                  onTap: () => setState(
                    () => FloxSettingsStore.hideWatchedTitles =
                        !FloxSettingsStore.hideWatchedTitles,
                  ),
                  builder: (_, focused) => Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 14,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: focused
                          ? const Color(0xFF162032)
                          : const Color(0xFF111520),
                      borderRadius: BorderRadius.circular(12),
                      border: Border.all(
                        color: focused
                            ? const Color(0xFF38BDF8)
                            : Colors.white12,
                        width: focused ? 2.0 : 1.0,
                      ),
                    ),
                    child: Row(
                      children: [
                        const Expanded(
                          child: Text(
                            'Hide watched titles',
                            style: TextStyle(
                              color: Colors.white,
                              fontSize: FloxTypography.bodyTitleSize,
                              fontWeight: FontWeight.w700,
                            ),
                          ),
                        ),
                        Text(
                          FloxSettingsStore.hideWatchedTitles ? 'ON' : 'OFF',
                          style: TextStyle(
                            color: FloxSettingsStore.hideWatchedTitles
                                ? const Color(0xFF38BDF8)
                                : Colors.white54,
                            fontSize: FloxTypography.badgeSize,
                            fontWeight: FontWeight.w800,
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
    );
  }
}

class FloxTrackerDetailScreen extends StatefulWidget {
  final ServiceConnectionItem service;
  final Future<String> Function(String token) onVerify;

  const FloxTrackerDetailScreen({
    super.key,
    required this.service,
    required this.onVerify,
  });

  @override
  State<FloxTrackerDetailScreen> createState() =>
      _FloxTrackerDetailScreenState();
}

class _FloxTrackerDetailScreenState extends State<FloxTrackerDetailScreen> {
  late final TextEditingController _keyController;
  final FocusNode _keyFocus = FocusNode();
  final FocusNode _saveFocus = FocusNode();

  @override
  void initState() {
    super.initState();
    _keyController = TextEditingController(text: widget.service.apiKey);
  }

  @override
  void dispose() {
    _keyController.dispose();
    _keyFocus.dispose();
    _saveFocus.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Focus(
      canRequestFocus: false,
      onKeyEvent: (_, event) {
        if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
          if (FloxTvBackCoordinator.tryDismissActiveTextInput(context)) {
            safeRequestFocus(_saveFocus, isMounted: () => mounted);
          } else {
            Navigator.pop(context);
          }
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: Scaffold(
        backgroundColor: const Color(0xFF090B10),
        body: SafeArea(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                IconButton(
                  onPressed: () => Navigator.pop(context),
                  icon: const Icon(
                    Icons.arrow_back_rounded,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  widget.service.name,
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.sectionHeaderSize,
                    fontWeight: FontWeight.w800,
                  ),
                ),
                const SizedBox(height: 12),
                FloxTvDialogTextField(
                  controller: _keyController,
                  focusNode: _keyFocus,
                  nextFocusNode: _saveFocus,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  labelText: widget.service.apiHint,
                ),
                const SizedBox(height: 12),
                Focus(
                  focusNode: _saveFocus,
                  child: ElevatedButton(
                    onPressed: () async {
                      final token = _keyController.text.trim();
                      if (token.isEmpty) return;
                      final status = await widget.onVerify(token);
                      if (!mounted) return;
                      setState(() {
                        widget.service.apiKey = token;
                        widget.service.isConnected = true;
                        widget.service.statusText = status;
                      });
                      await FloxProfileStorage.saveConnections();
                    },
                    child: const Text('Save'),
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

class _TrackerServiceCard extends StatelessWidget {
  final ServiceConnectionItem item;
  final VoidCallback onTap;

  const _TrackerServiceCard({
    required this.item,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return _TvFocusableContainer(
      onTap: onTap,
      builder: (context, focused) => Container(
        width: 340,
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: focused ? const Color(0xFF162032) : const Color(0xFF111520),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: focused ? const Color(0xFF38BDF8) : Colors.white12,
          ),
        ),
        child: Row(
          children: [
            Text(
              item.badgeCode,
              style: const TextStyle(
                color: Color(0xFF38BDF8),
                fontWeight: FontWeight.w800,
              ),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Text(
                item.name,
                style: const TextStyle(
                  color: Colors.white,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
            Text(
              item.isConnected ? 'Connected' : 'Not connected',
              style: TextStyle(
                color: item.isConnected
                    ? const Color(0xFF34D399)
                    : Colors.white54,
                fontSize: FloxTypography.subtitleSize,
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _ProfileActionTile extends StatelessWidget {
  final IconData icon;
  final String title;
  final String subtitle;
  final VoidCallback onTap;

  const _ProfileActionTile({
    required this.icon,
    required this.title,
    required this.subtitle,
    required this.onTap,
  });

  @override
  Widget build(BuildContext context) {
    return _TvFocusableContainer(
      onTap: onTap,
      builder: (context, focused) => Container(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 12),
        decoration: BoxDecoration(
          color: focused ? const Color(0xFF162032) : const Color(0xFF111520),
          borderRadius: BorderRadius.circular(12),
          border: Border.all(
            color: focused ? const Color(0xFF38BDF8) : Colors.white12,
          ),
        ),
        child: Row(
          children: [
            Icon(icon, color: const Color(0xFF38BDF8), size: 18),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: FloxTypography.bodyTitleSize,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                  Text(
                    subtitle,
                    style: TextStyle(
                      color: Colors.white.withValues(alpha: 0.5),
                      fontSize: FloxTypography.subtitleSize,
                    ),
                  ),
                ],
              ),
            ),
            const Icon(
              Icons.chevron_right_rounded,
              color: Colors.white38,
              size: 16,
            ),
          ],
        ),
      ),
    );
  }
}

class _SettingsNavEntry {
  final IconData icon;
  final String title;
  final String subtitle;

  const _SettingsNavEntry({
    required this.icon,
    required this.title,
    required this.subtitle,
  });
}

class FloxFirebaseVaultDialog extends StatefulWidget {
  final VoidCallback? onStateChanged;
  final void Function(bool ok, String message)? onShowMessage;

  const FloxFirebaseVaultDialog({
    super.key,
    this.onStateChanged,
    this.onShowMessage,
  });

  @override
  State<FloxFirebaseVaultDialog> createState() =>
      _FloxFirebaseVaultDialogState();
}

class _FloxFirebaseVaultDialogState extends State<FloxFirebaseVaultDialog> {
  static const Color _tvAccent = kFloxTvAccent;
  static const Color _focusedCyanFill = kFloxTvFocusFill;
  static const Color _focusedDarkText = kFloxTvInvertedText;

  late final TextEditingController _emailCtrl;
  late final TextEditingController _passCtrl;
  late final TextEditingController _otpCtrl;
  late final FocusScopeNode _modalScopeNode;
  late final FocusNode existingTabNode;
  late final FocusNode signUpTabNode;
  late final FocusNode emailNode;
  late final FocusNode _emailInputFocus;
  late final FocusNode passwordNode;
  late final FocusNode _passwordInputFocus;
  late final FocusNode _passwordEyeNode;
  late final FocusNode otpNode;
  late final FocusNode _otpInputFocus;
  late final FocusNode signInNode;
  late final FocusNode createAccountNode;
  late final FocusNode signOutNode;
  late final FocusNode closeNode;

  bool _isBusy = false;
  bool _isSignUpMode = false;
  bool _otpSent = false;
  bool _obscurePassword = true;
  bool _statusIsError = false;
  late String _statusText;

  @override
  void initState() {
    super.initState();
    final vault = FloxFirebaseVaultService.instance;
    _emailCtrl = TextEditingController(
      text: vault.signedInEmail.isNotEmpty
          ? vault.signedInEmail
          : FloxSettingsStore.linkedAccountEmail,
    );
    _passCtrl = TextEditingController();
    _otpCtrl = TextEditingController();
    _statusText = vault.statusMessage;

    _modalScopeNode = FocusScopeNode(debugLabel: 'fb_vault_scope');
    existingTabNode = FocusNode(debugLabel: 'fb_vault_tab_signin');
    signUpTabNode = FocusNode(debugLabel: 'fb_vault_tab_signup');
    emailNode = FocusNode(debugLabel: 'fb_vault_email');
    _emailInputFocus = FocusNode(debugLabel: 'fb_vault_email_input');
    passwordNode = FocusNode(debugLabel: 'fb_vault_pass');
    _passwordInputFocus = FocusNode(debugLabel: 'fb_vault_pass_input');
    _passwordEyeNode = FocusNode(debugLabel: 'fb_vault_pass_eye');
    otpNode = FocusNode(debugLabel: 'fb_vault_otp');
    _otpInputFocus = FocusNode(debugLabel: 'fb_vault_otp_input');
    signInNode = FocusNode(debugLabel: 'fb_vault_signin');
    createAccountNode = FocusNode(debugLabel: 'fb_vault_signup');
    signOutNode = FocusNode(debugLabel: 'fb_vault_signout');
    closeNode = FocusNode(debugLabel: 'fb_vault_close');

    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      final signedIn = FloxFirebaseVaultService.instance.isSignedIn;
      _moveFocus(signedIn ? signInNode : existingTabNode);
    });
  }

  @override
  void dispose() {
    _emailCtrl.dispose();
    _passCtrl.dispose();
    _otpCtrl.dispose();
    _modalScopeNode.dispose();
    existingTabNode.dispose();
    signUpTabNode.dispose();
    emailNode.dispose();
    _emailInputFocus.dispose();
    passwordNode.dispose();
    _passwordInputFocus.dispose();
    _passwordEyeNode.dispose();
    otpNode.dispose();
    _otpInputFocus.dispose();
    signInNode.dispose();
    createAccountNode.dispose();
    signOutNode.dispose();
    closeNode.dispose();
    super.dispose();
  }

  void _moveFocus(FocusNode target) {
    safeRequestFocus(target, isMounted: () => mounted);
  }

  void _activateTextInput(FocusNode inputNode) {
    safeRequestFocus(inputNode, isMounted: () => mounted);
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      safeRequestFocus(inputNode, isMounted: () => mounted);
      SystemChannels.textInput.invokeMethod<void>('TextInput.show');
    });
  }

  bool get _hasActiveTextInput =>
      _emailInputFocus.hasFocus ||
      _passwordInputFocus.hasFocus ||
      _otpInputFocus.hasFocus;

  void _dismissTextInputAndMove(FocusNode target) {
    _emailInputFocus.unfocus();
    _passwordInputFocus.unfocus();
    _otpInputFocus.unfocus();
    SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _moveFocus(target);
    });
  }

  FocusNode _navNodeForActiveInput() {
    if (_emailInputFocus.hasFocus) return emailNode;
    if (_passwordInputFocus.hasFocus) return passwordNode;
    if (_otpInputFocus.hasFocus) return otpNode;
    return FloxFirebaseVaultService.instance.isSignedIn
        ? signInNode
        : (_isSignUpMode ? createAccountNode : signInNode);
  }

  KeyEventResult _handleButtonDpad(
    KeyEvent event, {
    FocusNode? left,
    FocusNode? right,
    FocusNode? up,
    FocusNode? down,
  }) {
    if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
      return KeyEventResult.ignored;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowLeft && left != null) {
      _moveFocus(left);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowRight && right != null) {
      _moveFocus(right);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowUp && up != null) {
      _moveFocus(up);
      return KeyEventResult.handled;
    }
    if (event.logicalKey == LogicalKeyboardKey.arrowDown && down != null) {
      _moveFocus(down);
      return KeyEventResult.handled;
    }
    return KeyEventResult.ignored;
  }

  Future<void> _runAction(Future<FirebaseVaultResult> Function() fn) async {
    if (_isBusy) return;
    setState(() {
      _isBusy = true;
      _statusIsError = false;
      _statusText = 'Connecting to OmiaTV Shared Cloud Vault...';
    });
    final res = await fn();
    widget.onStateChanged?.call();
    widget.onShowMessage?.call(res.ok, res.message);
    if (mounted) {
      setState(() {
        _isBusy = false;
        _statusIsError = !res.ok;
        _statusText = res.message;
      });
    }
  }

  Widget _buildVaultField({
    required TextEditingController controller,
    required FocusNode navFocusNode,
    required FocusNode inputFocusNode,
    required String label,
    required String hint,
    bool obscure = false,
    required TextInputType keyboardType,
    required TextInputAction textInputAction,
    required FocusNode nextFocus,
    VoidCallback? onMoveUp,
    VoidCallback? onMoveDown,
    VoidCallback? onMoveRight,
  }) {
    return Focus(
      focusNode: navFocusNode,
      onKeyEvent: (_, event) {
        if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
          return KeyEventResult.ignored;
        }
        if (inputFocusNode.hasPrimaryFocus) {
          if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
            _dismissTextInputAndMove(navFocusNode);
            return KeyEventResult.handled;
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
            if (onMoveDown != null) {
              _dismissTextInputAndMove(nextFocus);
              return KeyEventResult.handled;
            }
          }
          if (event.logicalKey == LogicalKeyboardKey.arrowUp &&
              onMoveUp != null) {
            _emailInputFocus.unfocus();
            _passwordInputFocus.unfocus();
            _otpInputFocus.unfocus();
            SystemChannels.textInput.invokeMethod<void>('TextInput.hide');
            WidgetsBinding.instance.addPostFrameCallback((_) {
              if (mounted) onMoveUp();
            });
            return KeyEventResult.handled;
          }
          return KeyEventResult.ignored;
        }
        if (event is KeyDownEvent && isTvSelectKey(event.logicalKey)) {
          _activateTextInput(inputFocusNode);
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowDown) {
          onMoveDown?.call();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowUp) {
          onMoveUp?.call();
          return KeyEventResult.handled;
        }
        if (event.logicalKey == LogicalKeyboardKey.arrowRight &&
            onMoveRight != null) {
          onMoveRight();
          return KeyEventResult.handled;
        }
        return KeyEventResult.ignored;
      },
      child: ListenableBuilder(
        listenable: Listenable.merge([navFocusNode, inputFocusNode]),
        builder: (_, _) {
          final isHighlighted =
              navFocusNode.hasFocus || inputFocusNode.hasFocus;
          return AnimatedContainer(
            duration: const Duration(milliseconds: 120),
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(10),
              boxShadow: isHighlighted ? [kFloxTvFocusGlow] : null,
            ),
            child: TextField(
              controller: controller,
              focusNode: inputFocusNode,
              autofocus: false,
              readOnly: !inputFocusNode.hasPrimaryFocus,
              showCursor: inputFocusNode.hasPrimaryFocus,
              enableInteractiveSelection: inputFocusNode.hasPrimaryFocus,
              obscureText: obscure,
              maxLines: 1,
              keyboardType: keyboardType,
              textInputAction: textInputAction,
              cursorColor: _tvAccent,
              style: const TextStyle(
                color: Colors.white,
                fontSize: FloxTypography.bodyTitleSize,
              ),
              onTap: () => _activateTextInput(inputFocusNode),
              onEditingComplete: () {},
              onSubmitted: (_) => _dismissTextInputAndMove(nextFocus),
              decoration: InputDecoration(
                labelText: label,
                hintText: hint,
                labelStyle: TextStyle(
                  color: isHighlighted ? _tvAccent : Colors.white70,
                  fontWeight:
                      isHighlighted ? FontWeight.w700 : FontWeight.normal,
                ),
                floatingLabelStyle: const TextStyle(
                  color: _tvAccent,
                  fontWeight: FontWeight.w700,
                ),
                hintStyle: const TextStyle(color: Colors.white38),
                filled: true,
                fillColor: const Color(0xFF141824),
                contentPadding:
                    const EdgeInsets.symmetric(horizontal: 12, vertical: 11),
                enabledBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: BorderSide(
                    color: isHighlighted ? _tvAccent : Colors.white24,
                    width: isHighlighted ? 2.5 : 1.0,
                  ),
                ),
                focusedBorder: OutlineInputBorder(
                  borderRadius: BorderRadius.circular(10),
                  borderSide: const BorderSide(color: _tvAccent, width: 2.5),
                ),
              ),
            ),
          );
        },
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final vault = FloxFirebaseVaultService.instance;
    final signedIn = vault.isSignedIn;

    return TvBackScope(
      canPop: false,
      onDismissOverlay: () {
        if (_hasActiveTextInput ||
            MediaQuery.viewInsetsOf(context).bottom > 0) {
          _dismissTextInputAndMove(_navNodeForActiveInput());
          return true;
        }
        if (FloxTvBackCoordinator.tryDismissActiveTextInput(context)) {
          _moveFocus(
            vault.isSignedIn
                ? signInNode
                : (_isSignUpMode ? createAccountNode : signInNode),
          );
          return true;
        }
        return false;
      },
      child: FocusScope(
        node: _modalScopeNode,
        autofocus: true,
        child: Dialog(
          backgroundColor: const Color(0xFF0E131F),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(18),
            side: BorderSide(
              color: _tvAccent.withValues(alpha: 0.65),
              width: 1.4,
            ),
          ),
          child: ConstrainedBox(
            constraints: const BoxConstraints(maxWidth: 540),
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(22),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Container(
                        padding: const EdgeInsets.all(9),
                        decoration: BoxDecoration(
                          color:
                              const Color(0xFF34D399).withValues(alpha: 0.16),
                          borderRadius: BorderRadius.circular(10),
                          border: Border.all(
                            color: const Color(0xFF34D399)
                                .withValues(alpha: 0.55),
                          ),
                        ),
                        child: const Icon(
                          Icons.cloud_done_rounded,
                          color: Color(0xFF34D399),
                          size: 20,
                        ),
                      ),
                      const SizedBox(width: 12),
                      const Expanded(
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              'Shared Cloud Vault (Firebase)',
                              style: TextStyle(
                                color: Colors.white,
                                fontSize: FloxTypography.sectionHeaderSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            Text(
                              'Cloud Vault sync for OmiaTV (Fire OS native)',
                              style: TextStyle(
                                color: Colors.white60,
                                fontSize: FloxTypography.subtitleSize,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                  const SizedBox(height: 14),
                  if (!signedIn) ...[
                    Row(
                      children: [
                        Expanded(
                          child: FloxTvFocusable(
                            focusNode: existingTabNode,
                            borderRadius: BorderRadius.circular(10),
                            onKeyEvent: (_, event) => _handleButtonDpad(
                              event,
                              right: signUpTabNode,
                              down: emailNode,
                            ),
                            onTap: () => setState(() {
                              _isSignUpMode = false;
                              _otpSent = false;
                            }),
                            builder: (_, focused) => Container(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: focused
                                    ? _focusedCyanFill
                                    : (!_isSignUpMode
                                        ? _tvAccent.withValues(alpha: 0.22)
                                        : const Color(0xFF141824)),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: focused
                                      ? _tvAccent
                                      : (!_isSignUpMode
                                          ? _tvAccent
                                          : Colors.white24),
                                  width: focused ? 2.0 : 1.0,
                                ),
                                boxShadow:
                                    focused ? kFloxTvDoubleRingShadows : null,
                              ),
                              child: Text(
                                'Existing User Sign In',
                                style: TextStyle(
                                  color: focused
                                      ? _focusedDarkText
                                      : (!_isSignUpMode
                                          ? Colors.white
                                          : Colors.white60),
                                  fontSize: FloxTypography.subtitleSize,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                        const SizedBox(width: 8),
                        Expanded(
                          child: FloxTvFocusable(
                            focusNode: signUpTabNode,
                            borderRadius: BorderRadius.circular(10),
                            onKeyEvent: (_, event) => _handleButtonDpad(
                              event,
                              left: existingTabNode,
                              down: emailNode,
                            ),
                            onTap: () => setState(() {
                              _isSignUpMode = true;
                            }),
                            builder: (_, focused) => Container(
                              padding: const EdgeInsets.symmetric(vertical: 9),
                              alignment: Alignment.center,
                              decoration: BoxDecoration(
                                color: focused
                                    ? _focusedCyanFill
                                    : (_isSignUpMode
                                        ? const Color(0xFF34D399)
                                            .withValues(alpha: 0.22)
                                        : const Color(0xFF141824)),
                                borderRadius: BorderRadius.circular(10),
                                border: Border.all(
                                  color: focused
                                      ? _tvAccent
                                      : (_isSignUpMode
                                          ? const Color(0xFF34D399)
                                          : Colors.white24),
                                  width: focused ? 2.0 : 1.0,
                                ),
                                boxShadow:
                                    focused ? kFloxTvDoubleRingShadows : null,
                              ),
                              child: Text(
                                'Create Account (Sign Up)',
                                style: TextStyle(
                                  color: focused
                                      ? _focusedDarkText
                                      : (_isSignUpMode
                                          ? Colors.white
                                          : Colors.white60),
                                  fontSize: FloxTypography.subtitleSize,
                                  fontWeight: FontWeight.w800,
                                ),
                              ),
                            ),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),
                    _buildVaultField(
                      controller: _emailCtrl,
                      navFocusNode: emailNode,
                      inputFocusNode: _emailInputFocus,
                      label: 'Email',
                      hint: 'you@example.com',
                      keyboardType: TextInputType.emailAddress,
                      textInputAction: TextInputAction.next,
                      nextFocus: passwordNode,
                      onMoveUp: () => _moveFocus(
                        _isSignUpMode ? signUpTabNode : existingTabNode,
                      ),
                      onMoveDown: () => _moveFocus(passwordNode),
                    ),
                    const SizedBox(height: 10),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.center,
                      children: [
                        Expanded(
                          child: _buildVaultField(
                            controller: _passCtrl,
                            navFocusNode: passwordNode,
                            inputFocusNode: _passwordInputFocus,
                            label: 'Password',
                            hint: 'At least 6 characters',
                            obscure: _obscurePassword,
                            keyboardType: TextInputType.visiblePassword,
                            textInputAction: (_isSignUpMode && _otpSent)
                                ? TextInputAction.next
                                : TextInputAction.done,
                            nextFocus: (_isSignUpMode && _otpSent)
                                ? otpNode
                                : (_isSignUpMode
                                    ? createAccountNode
                                    : signInNode),
                            onMoveUp: () => _moveFocus(emailNode),
                            onMoveDown: () => _moveFocus(
                              (_isSignUpMode && _otpSent)
                                  ? otpNode
                                  : (_isSignUpMode
                                      ? createAccountNode
                                      : signInNode),
                            ),
                            onMoveRight: () => _moveFocus(_passwordEyeNode),
                          ),
                        ),
                        const SizedBox(width: 8),
                        FloxTvFocusable(
                          focusNode: _passwordEyeNode,
                          borderRadius: BorderRadius.circular(10),
                          onKeyEvent: (_, event) => _handleButtonDpad(
                            event,
                            left: passwordNode,
                            up: emailNode,
                            down: (_isSignUpMode && _otpSent)
                                ? otpNode
                                : (_isSignUpMode
                                    ? createAccountNode
                                    : signInNode),
                          ),
                          onTap: () => setState(
                            () => _obscurePassword = !_obscurePassword,
                          ),
                          builder: (_, focused) => Container(
                            width: 46,
                            height: 46,
                            alignment: Alignment.center,
                            decoration: BoxDecoration(
                              color: focused
                                  ? _focusedCyanFill
                                  : const Color(0xFF141824),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: focused ? _tvAccent : Colors.white24,
                                width: focused ? 2.0 : 1.0,
                              ),
                              boxShadow:
                                  focused ? kFloxTvDoubleRingShadows : null,
                            ),
                            child: Icon(
                              _obscurePassword
                                  ? Icons.visibility_rounded
                                  : Icons.visibility_off_rounded,
                              size: 20,
                              color: focused ? _focusedDarkText : Colors.white70,
                            ),
                          ),
                        ),
                      ],
                    ),
                    if (_isSignUpMode && _otpSent) ...[
                      const SizedBox(height: 10),
                      _buildVaultField(
                        controller: _otpCtrl,
                        navFocusNode: otpNode,
                        inputFocusNode: _otpInputFocus,
                        label: '6-Digit Email OTP',
                        hint: 'Enter verification code sent via SMTP',
                        keyboardType: TextInputType.number,
                        textInputAction: TextInputAction.done,
                        nextFocus: createAccountNode,
                        onMoveUp: () => _moveFocus(passwordNode),
                        onMoveDown: () => _moveFocus(createAccountNode),
                      ),
                    ],
                    const SizedBox(height: 12),
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 12,
                        vertical: 9,
                      ),
                      decoration: BoxDecoration(
                        color: _statusIsError
                            ? const Color(0xFF7F1D1D).withValues(alpha: 0.35)
                            : Colors.white.withValues(alpha: 0.05),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _statusIsError
                              ? const Color(0xFFF87171)
                              : Colors.white12,
                        ),
                      ),
                      child: Text(
                        _statusText,
                        style: TextStyle(
                          color: _statusIsError
                              ? const Color(0xFFFCA5A5)
                              : Colors.white.withValues(alpha: 0.85),
                          fontSize: FloxTypography.subtitleSize,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ] else ...[
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.all(12),
                      decoration: BoxDecoration(
                        color: _statusIsError
                            ? const Color(0xFF7F1D1D).withValues(alpha: 0.35)
                            : const Color(0xFF0F2922),
                        borderRadius: BorderRadius.circular(10),
                        border: Border.all(
                          color: _statusIsError
                              ? const Color(0xFFF87171)
                              : const Color(0xFF34D399).withValues(alpha: 0.55),
                        ),
                      ),
                      child: Text(
                        'Signed in as ${vault.signedInEmail}\nPrivate Vault: users/${vault.currentUser?.uid ?? '...'}/apps/flox\n$_statusText',
                        style: TextStyle(
                          color: _statusIsError
                              ? const Color(0xFFFCA5A5)
                              : const Color(0xFF34D399),
                          fontSize: FloxTypography.subtitleSize,
                          fontWeight: FontWeight.w700,
                          height: 1.4,
                        ),
                      ),
                    ),
                  ],
                  const SizedBox(height: 16),
                  Wrap(
                    spacing: 10,
                    runSpacing: 10,
                    alignment: WrapAlignment.end,
                    children: [
                      if (!signedIn && !_isSignUpMode) ...[
                        FloxTvFocusable(
                          focusNode: signInNode,
                          borderRadius: BorderRadius.circular(10),
                          onKeyEvent: (_, event) => _handleButtonDpad(
                            event,
                            right: closeNode,
                            up: passwordNode,
                          ),
                          onTap: _isBusy
                              ? null
                              : () => _runAction(
                                    () => vault.signIn(
                                      email: _emailCtrl.text,
                                      password: _passCtrl.text,
                                    ),
                                  ),
                          builder: (_, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 15,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: focused
                                  ? _focusedCyanFill
                                  : const Color(0xFF34D399)
                                      .withValues(alpha: 0.90),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: focused
                                    ? _tvAccent
                                    : const Color(0xFF34D399),
                                width: focused ? 2.0 : 1.0,
                              ),
                              boxShadow:
                                  focused ? kFloxTvDoubleRingShadows : null,
                            ),
                            child: const Text(
                              'Sign In & Pull',
                              style: TextStyle(
                                color: _focusedDarkText,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ] else if (!signedIn && _isSignUpMode) ...[
                        FloxTvFocusable(
                          focusNode: createAccountNode,
                          borderRadius: BorderRadius.circular(10),
                          onKeyEvent: (_, event) => _handleButtonDpad(
                            event,
                            right: closeNode,
                            up: _otpSent ? otpNode : passwordNode,
                          ),
                          onTap: _isBusy
                              ? null
                              : () async {
                                  if (!_otpSent) {
                                    await _runAction(
                                      () => vault.sendSignUpOtp(
                                        email: _emailCtrl.text,
                                      ),
                                    );
                                    if (mounted && !_statusIsError) {
                                      setState(() => _otpSent = true);
                                      WidgetsBinding.instance
                                          .addPostFrameCallback((_) {
                                        if (mounted) _moveFocus(otpNode);
                                      });
                                    }
                                  } else {
                                    await _runAction(
                                      () => vault.verifyOtpAndSignUp(
                                        email: _emailCtrl.text,
                                        password: _passCtrl.text,
                                        otpCode: _otpCtrl.text,
                                      ),
                                    );
                                  }
                                },
                          builder: (_, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 15,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: focused
                                  ? _focusedCyanFill
                                  : const Color(0xFF34D399)
                                      .withValues(alpha: 0.90),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: focused
                                    ? _tvAccent
                                    : const Color(0xFF34D399),
                                width: focused ? 2.0 : 1.0,
                              ),
                              boxShadow:
                                  focused ? kFloxTvDoubleRingShadows : null,
                            ),
                            child: Text(
                              _otpSent
                                  ? 'Verify OTP & Create Account'
                                  : 'Send Verification OTP',
                              style: const TextStyle(
                                color: _focusedDarkText,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ] else ...[
                        FloxTvFocusable(
                          focusNode: signInNode,
                          borderRadius: BorderRadius.circular(10),
                          onKeyEvent: (_, event) => _handleButtonDpad(
                            event,
                            right: createAccountNode,
                          ),
                          onTap: _isBusy
                              ? null
                              : () => _runAction(vault.pullFromCloud),
                          builder: (_, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: focused
                                  ? _focusedCyanFill
                                  : const Color(0xFF34D399)
                                      .withValues(alpha: 0.90),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: focused
                                    ? _tvAccent
                                    : const Color(0xFF34D399),
                                width: focused ? 2.0 : 1.0,
                              ),
                              boxShadow:
                                  focused ? kFloxTvDoubleRingShadows : null,
                            ),
                            child: const Text(
                              'Pull Now',
                              style: TextStyle(
                                color: _focusedDarkText,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        FloxTvFocusable(
                          focusNode: createAccountNode,
                          borderRadius: BorderRadius.circular(10),
                          onKeyEvent: (_, event) => _handleButtonDpad(
                            event,
                            left: signInNode,
                            right: signOutNode,
                          ),
                          onTap: _isBusy
                              ? null
                              : () => _runAction(vault.pushToCloud),
                          builder: (_, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: focused
                                  ? _focusedCyanFill
                                  : const Color(0xEB141923),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: focused ? _tvAccent : _tvAccent,
                                width: focused ? 2.0 : 1.2,
                              ),
                              boxShadow:
                                  focused ? kFloxTvDoubleRingShadows : null,
                            ),
                            child: Text(
                              'Push Now',
                              style: TextStyle(
                                color:
                                    focused ? _focusedDarkText : Colors.white,
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                        FloxTvFocusable(
                          focusNode: signOutNode,
                          borderRadius: BorderRadius.circular(10),
                          onKeyEvent: (_, event) => _handleButtonDpad(
                            event,
                            left: createAccountNode,
                            right: closeNode,
                          ),
                          onTap: _isBusy
                              ? null
                              : () async {
                                  await vault.signOut();
                                  if (mounted) {
                                    setState(() {
                                      _statusText = vault.statusMessage;
                                    });
                                  }
                                  widget.onStateChanged?.call();
                                },
                          builder: (_, focused) => Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 10,
                            ),
                            decoration: BoxDecoration(
                              color: focused
                                  ? const Color(0xFFEF4444)
                                  : const Color(0xEB141923),
                              borderRadius: BorderRadius.circular(10),
                              border: Border.all(
                                color: focused
                                    ? Colors.white
                                    : const Color(0xFFF87171),
                                width: focused ? 2.2 : 1.0,
                              ),
                            ),
                            child: Text(
                              'Sign Out',
                              style: TextStyle(
                                color: focused
                                    ? _focusedDarkText
                                    : const Color(0xFFF87171),
                                fontSize: FloxTypography.bodyTitleSize,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                          ),
                        ),
                      ],
                      FloxTvFocusable(
                        focusNode: closeNode,
                        borderRadius: BorderRadius.circular(10),
                        onKeyEvent: (_, event) => _handleButtonDpad(
                          event,
                          left: signedIn
                              ? signOutNode
                              : (_isSignUpMode
                                  ? createAccountNode
                                  : signInNode),
                          up: signedIn
                              ? null
                              : ((_isSignUpMode && _otpSent)
                                  ? otpNode
                                  : passwordNode),
                        ),
                        onTap: () => Navigator.of(context).pop(),
                        builder: (_, focused) => Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 10,
                          ),
                          decoration: BoxDecoration(
                            color: focused
                                ? _focusedCyanFill
                                : const Color(0xEB141923),
                            borderRadius: BorderRadius.circular(10),
                            border: Border.all(
                              color: focused ? _tvAccent : Colors.white24,
                              width: focused ? 2.0 : 1.0,
                            ),
                            boxShadow:
                                focused ? kFloxTvDoubleRingShadows : null,
                          ),
                          child: Text(
                            'Close',
                            style: TextStyle(
                              color: focused ? _focusedDarkText : Colors.white,
                              fontSize: FloxTypography.bodyTitleSize,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                        ),
                      ),
                    ],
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

Future<void> showFloxGeminiKeyDialog(
  BuildContext context, {
  VoidCallback? onSaved,
}) async {
  const accent = Color(0xFF00E5FF);
  const bg = Color(0xFF090B10);
  final returnNode = FocusManager.instance.primaryFocus;
  final controller =
      TextEditingController(text: FloxSettingsStore.geminiApiKey);
  final inputFocusNode = FocusNode(debugLabel: 'gemini_key_input');
  final cancelFocusNode = FocusNode(debugLabel: 'gemini_key_cancel');
  final saveFocusNode = FocusNode(debugLabel: 'gemini_key_save');

  Future<void> submitSave(BuildContext dialogCtx) async {
    final cleaned = FloxProfileStorage.normalizeGeminiCredential(controller.text);
    await FloxProfileStorage.mirrorGeminiKeyToPrefs(cleaned);
    await FloxProfileStorage.saveConnections();
    FloxSettingsStore.notifySyncChanged();
    onSaved?.call();
    if (dialogCtx.mounted) Navigator.pop(dialogCtx);
  }

  await showFloxDialogWithFocusRestore<void>(
    context: context,
    barrierDismissible: true,
    builder: (ctx) => TvBackScope(
      canPop: true,
      onDismissOverlay: () {
        if (FloxTvBackCoordinator.tryDismissActiveTextInput(ctx)) {
          if (saveFocusNode.canRequestFocus) {
            saveFocusNode.requestFocus();
          }
          return true;
        }
        return false;
      },
      child: AlertDialog(
          backgroundColor: const Color(0xFF131824),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: const BorderSide(color: accent),
          ),
          title: const Text(
            'Gemini API Key (AI Subtitles)',
            style: TextStyle(
              color: Colors.white,
              fontSize: FloxTypography.sectionHeaderSize,
              fontWeight: FontWeight.w800,
            ),
          ),
          content: SizedBox(
            width: 440,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  'Enables AI subtitle translation to English and AI audio-to-subtitle generation during playback.',
                  style: TextStyle(
                    color: Colors.white.withValues(alpha: 0.65),
                    fontSize: FloxTypography.bodyTitleSize,
                  ),
                ),
                const SizedBox(height: 12),
                FloxTvDialogTextField(
                  controller: controller,
                  focusNode: inputFocusNode,
                  nextFocusNode: saveFocusNode,
                  autofocus: true,
                  textInputAction: TextInputAction.done,
                  labelText: 'Gemini API Key',
                  hintText: 'Paste your Google AI Studio Gemini API key',
                  style: const TextStyle(
                    color: Colors.white,
                    fontSize: FloxTypography.bodyTitleSize,
                    fontFamily: 'monospace',
                  ),
                ),
                const SizedBox(height: 8),
                const Text(
                  'Get a key at: https://aistudio.google.com/apikey',
                  style: TextStyle(
                    color: accent,
                    fontSize: FloxTypography.subtitleSize,
                  ),
                ),
              ],
            ),
          ),
          actions: [
            Focus(
              canRequestFocus: false,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.arrowUp &&
                    inputFocusNode.canRequestFocus) {
                  inputFocusNode.requestFocus();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: TextButton(
                focusNode: cancelFocusNode,
                onPressed: () => Navigator.pop(ctx),
                child: const Text(
                  'Cancel',
                  style: TextStyle(color: Colors.white70),
                ),
              ),
            ),
            Focus(
              canRequestFocus: false,
              onKeyEvent: (node, event) {
                if (event is KeyDownEvent &&
                    event.logicalKey == LogicalKeyboardKey.arrowUp &&
                    inputFocusNode.canRequestFocus) {
                  inputFocusNode.requestFocus();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              },
              child: ElevatedButton(
                focusNode: saveFocusNode,
                style: ElevatedButton.styleFrom(
                  backgroundColor: accent,
                  foregroundColor: bg,
                ),
                onPressed: () => submitSave(ctx),
                child: const Text(
                  'Save',
                  style: TextStyle(fontWeight: FontWeight.w800),
                ),
              ),
            ),
          ],
        ),
    ),
  );

  controller.dispose();
  inputFocusNode.dispose();
  cancelFocusNode.dispose();
  saveFocusNode.dispose();
  if (returnNode != null && context.mounted) {
    WidgetsBinding.instance.addPostFrameCallback((_) {
      safeRequestFocus(returnNode);
    });
  }
}
