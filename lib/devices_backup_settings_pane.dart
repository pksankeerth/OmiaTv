import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:qr_flutter/qr_flutter.dart';
import 'navigation/tv_back_handler.dart';
import 'services/backup_portal_service.dart';
import 'services/lan_bubble_sync_service.dart';
import 'tv_focus.dart';
import 'widgets/flox_slanted_ui.dart';
import 'widgets/tv_click_to_edit_field.dart';

/// Settings -> **DEVICES & BACKUP** pane housing two sub-screens:
/// 1. **LAN Sync** (Bubble Sync on UDP 47831 / TCP 47832)
/// 2. **Backup & Restore** (JSON presets, Browser QR portal, Safe Restore)
class FloxDevicesBackupSettingsPane extends StatefulWidget {
  final VoidCallback? onMoveUpToTopTabs;

  const FloxDevicesBackupSettingsPane({
    super.key,
    this.onMoveUpToTopTabs,
  });

  @override
  State<FloxDevicesBackupSettingsPane> createState() =>
      _FloxDevicesBackupSettingsPaneState();
}

class _FloxDevicesBackupSettingsPaneState
    extends State<FloxDevicesBackupSettingsPane> {
  final LanBubbleSyncService _lan = LanBubbleSyncService.instance;
  final BackupPortalService _backup = BackupPortalService.instance;

  final TextEditingController _deviceNameCtrl = TextEditingController();
  final TextEditingController _manualHostCtrl = TextEditingController();
  final TextEditingController _manualCodeCtrl = TextEditingController();
  final TextEditingController _deepLinkCtrl = TextEditingController();

  final FocusNode _deviceNameFocus = FocusNode(debugLabel: 'lan_device_name');
  final FocusNode _saveNameFocus = FocusNode(debugLabel: 'lan_save_name');
  final FocusNode _phoneQrFocus = FocusNode(debugLabel: 'lan_phone_qr');
  final FocusNode _createBubbleFocus = FocusNode(debugLabel: 'lan_create_bubble');
  final FocusNode _scanWifiFocus = FocusNode(debugLabel: 'lan_scan_wifi');
  final FocusNode _copyBubbleLinkFocus = FocusNode(debugLabel: 'lan_copy_link');
  final FocusNode _manualHostFocus = FocusNode(debugLabel: 'lan_manual_host');
  final FocusNode _manualCodeFocus = FocusNode(debugLabel: 'lan_manual_code');
  final FocusNode _connectFocus = FocusNode(debugLabel: 'lan_connect');
  final FocusNode _deepLinkFocus = FocusNode(debugLabel: 'lan_deep_link');
  final FocusNode _joinLinkFocus = FocusNode(debugLabel: 'lan_join_link');

  int _subIndex = 0; // 0 = LAN Sync, 1 = Backup & Restore
  bool _showLanQr = false;
  String _feedback = '';

  @override
  void initState() {
    super.initState();
    _lan.addListener(_onServiceChanged);
    _backup.addListener(_onServiceChanged);
    unawaited(_initServices());
  }

  Future<void> _initServices() async {
    await _lan.load();
    await _backup.loadLastSafetyBackup();
    if (!mounted) return;
    _deviceNameCtrl.text = _lan.deviceName;
    setState(() {});
  }

  void _onServiceChanged() {
    if (mounted) setState(() {});
  }

  @override
  void dispose() {
    _lan.removeListener(_onServiceChanged);
    _backup.removeListener(_onServiceChanged);
    unawaited(_backup.stopBrowserQrPortal());
    _deviceNameCtrl.dispose();
    _manualHostCtrl.dispose();
    _manualCodeCtrl.dispose();
    _deepLinkCtrl.dispose();
    _deviceNameFocus.dispose();
    _saveNameFocus.dispose();
    _phoneQrFocus.dispose();
    _createBubbleFocus.dispose();
    _scanWifiFocus.dispose();
    _copyBubbleLinkFocus.dispose();
    _manualHostFocus.dispose();
    _manualCodeFocus.dispose();
    _connectFocus.dispose();
    _deepLinkFocus.dispose();
    _joinLinkFocus.dispose();
    super.dispose();
  }

  void _showMsg(String msg) {
    if (!mounted) return;
    setState(() => _feedback = msg);
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        backgroundColor: const Color(0xFF10203A),
        content: Text(msg, style: const TextStyle(color: Colors.white)),
        duration: const Duration(seconds: 3),
      ),
    );
  }

  Future<void> _openSafeRestorePreview(String rawJson) async {
    final preview = _backup.summarizeBackup(rawJson);
    if (!preview.isValid) {
      _showMsg(preview.error);
      return;
    }

    final confirmed = await showDialog<bool>(
      context: context,
      barrierDismissible: true,
      builder: (ctx) => TvBackScope(
        canPop: true,
        child: AlertDialog(
          backgroundColor: const Color(0xFF0E1628),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(16),
            side: BorderSide(color: kFloxTvAccent.withValues(alpha: 0.45)),
          ),
          title: const Text(
            'Preview Backup Before Restore',
            style: TextStyle(
              color: Colors.white,
              fontSize: 17,
              fontWeight: FontWeight.w800,
            ),
          ),
          content: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              _previewLine('Preset', preview.presetName),
              _previewLine('Profile ID', preview.profileId),
              if (preview.exportedAt.isNotEmpty)
                _previewLine('Exported', preview.exportedAt),
              _previewLine('Playlists', '${preview.playlistsCount}'),
              _previewLine('Watchlist items', '${preview.watchlistCount}'),
              _previewLine('Settings included', preview.hasSettings ? 'Yes' : 'No'),
              _previewLine('OM AI pattern', preview.hasOmAiPattern ? 'Yes' : 'No'),
              _previewLine(
                'Credentials / Keys',
                preview.hasKeys ? 'Yes (sensitive)' : 'No (stripped)',
              ),
              const SizedBox(height: 12),
              Text(
                'A local safety backup of your current state will be saved automatically before applying this restore.',
                style: TextStyle(
                  color: kFloxTvAccent.withValues(alpha: 0.9),
                  fontSize: 12,
                  height: 1.35,
                ),
              ),
            ],
          ),
          actions: [
            TextButton(
              onPressed: () => Navigator.of(ctx).pop(false),
              child: const Text(
                'Cancel',
                style: TextStyle(color: Colors.white70),
              ),
            ),
            ElevatedButton(
              style: ElevatedButton.styleFrom(
                backgroundColor: kFloxTvFocusFill,
                foregroundColor: kFloxTvInvertedText,
              ),
              onPressed: () => Navigator.of(ctx).pop(true),
              child: const Text(
                'Save Safety Backup & Restore',
                style: TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
      ),
    );

    if (confirmed != true || !mounted) return;
    try {
      final msg = await _backup.applyRestore(rawJson);
      _showMsg(msg);
    } catch (e) {
      _showMsg('Restore failed: $e');
    }
  }

  Widget _previewLine(String label, String value) => Padding(
        padding: const EdgeInsets.only(bottom: 5),
        child: Row(
          children: [
            SizedBox(
              width: 132,
              child: Text(
                label,
                style: const TextStyle(
                  color: Colors.white60,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
            Expanded(
              child: Text(
                value,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(
                  color: Colors.white,
                  fontSize: 12.5,
                  fontWeight: FontWeight.w700,
                ),
              ),
            ),
          ],
        ),
      );

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Padding(
          padding: const EdgeInsets.only(bottom: 12),
          child: SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            clipBehavior: Clip.none,
            child: Row(
              children: [
                FloxSlantedPill(
                  label: 'LAN Sync',
                  icon: Icons.wifi_tethering_rounded,
                  isSelected: _subIndex == 0,
                  fontSize: 11.5,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  onTap: () {
                    setState(() => _subIndex = 0);
                    unawaited(_backup.stopBrowserQrPortal());
                  },
                  onKeyEvent: (_, event) {
                    if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                        event.logicalKey == LogicalKeyboardKey.arrowUp &&
                        widget.onMoveUpToTopTabs != null) {
                      widget.onMoveUpToTopTabs!();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                ),
                const SizedBox(width: 8),
                FloxSlantedPill(
                  label: 'Backup & Restore',
                  icon: Icons.backup_rounded,
                  isSelected: _subIndex == 1,
                  fontSize: 11.5,
                  padding: const EdgeInsets.symmetric(
                    horizontal: 14,
                    vertical: 7,
                  ),
                  onTap: () => setState(() => _subIndex = 1),
                  onKeyEvent: (_, event) {
                    if ((event is KeyDownEvent || event is KeyRepeatEvent) &&
                        event.logicalKey == LogicalKeyboardKey.arrowUp &&
                        widget.onMoveUpToTopTabs != null) {
                      widget.onMoveUpToTopTabs!();
                      return KeyEventResult.handled;
                    }
                    return KeyEventResult.ignored;
                  },
                ),
              ],
            ),
          ),
        ),
        if (_feedback.isNotEmpty)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _feedback,
              style: const TextStyle(
                color: kFloxTvAccent,
                fontSize: 12,
                fontWeight: FontWeight.w700,
              ),
            ),
          ),
        Expanded(
          child: SingleChildScrollView(
            padding: const EdgeInsets.only(bottom: 24),
            child: _subIndex == 0 ? _buildLanSyncView() : _buildBackupView(),
          ),
        ),
      ],
    );
  }

  Widget _buildLanSyncView() {
    final peers = _lan.discoveredPeers;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(
          title: 'HOME NETWORK BUBBLE SYNC (UDP 47831 / TCP 47832)',
          subtitle: _lan.statusMessage,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              if (!_lan.isSupported)
                Padding(
                  padding: const EdgeInsets.only(bottom: 10),
                  child: Text(
                    'Running on Web: LAN UDP/TCP discovery sockets are active on Android / Fire TV and Desktop builds.',
                    style: TextStyle(
                      color: const Color(0xFFFFD166).withValues(alpha: 0.92),
                      fontSize: 12,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              _toggleTile(
                title: 'Sync over the home network',
                subtitle: 'TCP/HTTP endpoint: ${_lan.localEndpoint}',
                value: _lan.syncEnabled,
                onChanged: (v) => unawaited(_lan.setSyncEnabled(v)),
              ),
              const SizedBox(height: 8),
              _toggleTile(
                title: 'Find devices on the Wi-Fi',
                subtitle:
                    'Broadcast discovery beacons on UDP ${LanBubbleSyncService.udpDiscoveryPort}',
                value: _lan.discoveryEnabled,
                onChanged: (v) => unawaited(_lan.setDiscoveryEnabled(v)),
              ),
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    child: TvClickToEditField(
                      controller: _deviceNameCtrl,
                      focusNode: _deviceNameFocus,
                      rightFocusNode: _saveNameFocus,
                      nextFocusNode: _phoneQrFocus,
                      label: 'Device Name',
                      hint: 'Living Room Fire TV',
                      isDense: true,
                      fillColor: Colors.white.withValues(alpha: 0.05),
                    ),
                  ),
                  const SizedBox(width: 10),
                  _actionButton(
                    focusNode: _saveNameFocus,
                    icon: Icons.save_outlined,
                    label: 'Save Name',
                    onMoveLeft: () => safeRequestFocus(_deviceNameFocus),
                    onMoveDown: () => safeRequestFocus(_phoneQrFocus),
                    onTap: () => unawaited(_lan.setDeviceName(_deviceNameCtrl.text)),
                  ),
                ],
              ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _sectionCard(
          title: 'JOIN OR START A BUBBLE',
          subtitle:
              '6-Digit Code: ${_lan.pairingCode}   •   Endpoint: ${_lan.localEndpoint}',
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _actionButton(
                    focusNode: _phoneQrFocus,
                    icon: Icons.qr_code_2_rounded,
                    label: _showLanQr ? 'Hide Phone QR' : 'Phone QR',
                    onMoveUp: () => safeRequestFocus(_deviceNameFocus),
                    onMoveRight: () => safeRequestFocus(_createBubbleFocus),
                    onMoveDown: () => safeRequestFocus(_manualHostFocus),
                    onTap: () => setState(() => _showLanQr = !_showLanQr),
                  ),
                  _actionButton(
                    focusNode: _createBubbleFocus,
                    icon: Icons.add_circle_outline_rounded,
                    label: 'Create Bubble',
                    onMoveUp: () => safeRequestFocus(_deviceNameFocus),
                    onMoveLeft: () => safeRequestFocus(_phoneQrFocus),
                    onMoveRight: () => safeRequestFocus(_scanWifiFocus),
                    onMoveDown: () => safeRequestFocus(_manualCodeFocus),
                    onTap: () async {
                      await _lan.createNewBubble();
                      _showMsg('Created Bubble • Code ${_lan.pairingCode}');
                    },
                  ),
                  _actionButton(
                    focusNode: _scanWifiFocus,
                    icon: Icons.radar_rounded,
                    label: 'Scan Wi-Fi',
                    onMoveUp: () => safeRequestFocus(_deviceNameFocus),
                    onMoveLeft: () => safeRequestFocus(_createBubbleFocus),
                    onMoveRight: () => safeRequestFocus(_copyBubbleLinkFocus),
                    onMoveDown: () => safeRequestFocus(_manualCodeFocus),
                    onTap: () => unawaited(_lan.scanNow()),
                  ),
                  _actionButton(
                    focusNode: _copyBubbleLinkFocus,
                    icon: Icons.link_rounded,
                    label: 'Copy omiatv://bubble Link',
                    onMoveUp: () => safeRequestFocus(_saveNameFocus),
                    onMoveLeft: () => safeRequestFocus(_scanWifiFocus),
                    onMoveDown: () => safeRequestFocus(_connectFocus),
                    onTap: () async {
                      await Clipboard.setData(
                        ClipboardData(text: _lan.bubbleDeepLink),
                      );
                      _showMsg('Copied omiatv://bubble pairing link.');
                    },
                  ),
                ],
              ),
              if (_showLanQr) ...[
                const SizedBox(height: 14),
                Row(
                  crossAxisAlignment: CrossAxisAlignment.center,
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: QrImageView(
                        data: _lan.bubbleDeepLink,
                        version: QrVersions.auto,
                        size: 148,
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.all(8),
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            '6-Digit Pairing Code: ${_lan.pairingCode}',
                            style: const TextStyle(
                              color: kFloxTvAccent,
                              fontSize: 16,
                              fontWeight: FontWeight.w900,
                              letterSpacing: 1.5,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            _lan.bubbleDeepLink,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                              fontFamily: 'monospace',
                            ),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
              const SizedBox(height: 14),
              Row(
                children: [
                  Expanded(
                    flex: 3,
                    child: TvClickToEditField(
                      controller: _manualHostCtrl,
                      focusNode: _manualHostFocus,
                      prevFocusNode: _phoneQrFocus,
                      rightFocusNode: _manualCodeFocus,
                      nextFocusNode: _deepLinkFocus,
                      label: 'Manual host:port',
                      hint: '192.168.1.25:47832',
                      isDense: true,
                      fillColor: Colors.white.withValues(alpha: 0.05),
                    ),
                  ),
                  const SizedBox(width: 8),
                  Expanded(
                    flex: 2,
                    child: TvClickToEditField(
                      controller: _manualCodeCtrl,
                      focusNode: _manualCodeFocus,
                      prevFocusNode: _createBubbleFocus,
                      leftFocusNode: _manualHostFocus,
                      rightFocusNode: _connectFocus,
                      nextFocusNode: _deepLinkFocus,
                      label: '6-Digit Code',
                      hint: _lan.pairingCode,
                      isDense: true,
                      fillColor: Colors.white.withValues(alpha: 0.05),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _actionButton(
                    focusNode: _connectFocus,
                    icon: Icons.sync_rounded,
                    label: 'Connect',
                    onMoveUp: () => safeRequestFocus(_copyBubbleLinkFocus),
                    onMoveLeft: () => safeRequestFocus(_manualCodeFocus),
                    onMoveDown: () => safeRequestFocus(_joinLinkFocus),
                    onTap: () async {
                      final msg = await _lan.pairAndSyncManual(
                        hostPort: _manualHostCtrl.text,
                        code: _manualCodeCtrl.text,
                      );
                      _showMsg(msg);
                    },
                  ),
                ],
              ),
              const SizedBox(height: 10),
              Row(
                children: [
                  Expanded(
                    child: TvClickToEditField(
                      controller: _deepLinkCtrl,
                      focusNode: _deepLinkFocus,
                      prevFocusNode: _manualHostFocus,
                      rightFocusNode: _joinLinkFocus,
                      label: 'omiatv://bubble deep link',
                      hint: 'omiatv://bubble?host=...&port=47832&code=...',
                      isDense: true,
                      fillColor: Colors.white.withValues(alpha: 0.05),
                    ),
                  ),
                  const SizedBox(width: 8),
                  _actionButton(
                    focusNode: _joinLinkFocus,
                    icon: Icons.open_in_new_rounded,
                    label: 'Join Link',
                    onMoveUp: () => safeRequestFocus(_connectFocus),
                    onMoveLeft: () => safeRequestFocus(_deepLinkFocus),
                    onTap: () async {
                      final msg = await _lan.pairFromDeepLink(_deepLinkCtrl.text);
                      _showMsg(msg);
                    },
                  ),
                ],
              ),
              if (peers.isNotEmpty) ...[
                const SizedBox(height: 14),
                const Text(
                  'DISCOVERED DEVICES',
                  style: TextStyle(
                    color: kFloxTvAccent,
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 8),
                for (final peer in peers)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 6),
                    child: _actionButton(
                      icon: Icons.tv_rounded,
                      label: '${peer.deviceName} (${peer.endpoint})',
                      onTap: () async {
                        final msg = await _lan.pairAndSyncManual(
                          hostPort: peer.endpoint,
                          code: _manualCodeCtrl.text,
                        );
                        _showMsg(msg);
                      },
                    ),
                  ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _sectionCard(
          title: 'GRANULAR CATEGORY TOGGLES & MULTI-PROFILE ISOLATION',
          subtitle:
              'Shares M3U/Xtream portals, EPG URLs & SportsHub mappings across the household while isolating favorites, history, VOD progress & OM AI patterns by profile_id.',
          child: Column(
            children: [
              _toggleTile(
                title: 'Live TV & IPTV',
                subtitle: 'Share M3U / Xtream portals across household',
                value: _lan.syncLiveTv,
                onChanged: (v) => unawaited(_lan.setCategoryToggle(liveTv: v)),
              ),
              const SizedBox(height: 6),
              _toggleTile(
                title: 'SportsHub & EPG',
                subtitle: 'Share EPG URLs & SportsHub pinned channel mappings',
                value: _lan.syncSportsEpg,
                onChanged: (v) =>
                    unawaited(_lan.setCategoryToggle(sportsEpg: v)),
              ),
              const SizedBox(height: 6),
              _toggleTile(
                title: 'Movies, TV Shows & Catch-Up',
                subtitle: 'Sync VOD progress & favorites isolated per profile_id',
                value: _lan.syncVodCatchup,
                onChanged: (v) =>
                    unawaited(_lan.setCategoryToggle(vodCatchup: v)),
              ),
              const SizedBox(height: 6),
              _toggleTile(
                title: 'App Settings & Player Defaults',
                subtitle: 'Sync appearance & player configuration defaults',
                value: _lan.syncSettingsPlayer,
                onChanged: (v) =>
                    unawaited(_lan.setCategoryToggle(settingsPlayer: v)),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _buildBackupView() {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _sectionCard(
          title: 'BACKUP PRESET',
          subtitle:
              'Choose what to include in JSON exports. "All + Keys" is off by default to protect Xtream passwords and portal tokens.',
          child: Wrap(
            spacing: 10,
            runSpacing: 8,
            children: [
              for (final preset in BackupPreset.values)
                _actionButton(
                  icon: preset == BackupPreset.allWithKeys
                      ? Icons.key_rounded
                      : (preset == BackupPreset.fullNoKeys
                          ? Icons.layers_rounded
                          : Icons.tune_rounded),
                  label: preset.label,
                  selected: _backup.activePreset == preset,
                  onTap: () {
                    setState(() => _backup.activePreset = preset);
                  },
                ),
            ],
          ),
        ),
        const SizedBox(height: 14),
        _sectionCard(
          title: 'EXPORT & BROWSER QR PORTAL',
          subtitle: _backup.lastSavedInfo.isNotEmpty
              ? _backup.lastSavedInfo
              : _backup.activePreset.subtitle,
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  _actionButton(
                    icon: Icons.save_rounded,
                    label: 'Save Backup',
                    onTap: () async {
                      try {
                        _showMsg(await _backup.saveBackupDefault());
                      } catch (e) {
                        _showMsg('Save failed: $e');
                      }
                    },
                  ),
                  _actionButton(
                    icon: Icons.save_as_rounded,
                    label: 'Save As...',
                    onTap: () async {
                      try {
                        _showMsg(await _backup.saveBackupAs());
                      } catch (e) {
                        _showMsg('Save As failed: $e');
                      }
                    },
                  ),
                  _actionButton(
                    icon: Icons.copy_rounded,
                    label: 'Copy JSON',
                    onTap: () async {
                      _showMsg(await _backup.copyBackupJson());
                    },
                  ),
                  _actionButton(
                    icon: Icons.qr_code_rounded,
                    label: _backup.isPortalRunning
                        ? 'Stop Browser QR'
                        : 'Browser QR',
                    selected: _backup.isPortalRunning,
                    onTap: () async {
                      if (_backup.isPortalRunning) {
                        await _backup.stopBrowserQrPortal();
                        _showMsg('Browser QR portal stopped.');
                        return;
                      }
                      if (!_backup.isPortalSupported) {
                        _showMsg(
                          'Browser QR HTTP portal requires the native Android/Desktop app.',
                        );
                        return;
                      }
                      final ok = await _backup.startBrowserQrPortal(
                        onIncomingRestore: (rawJson) {
                          if (mounted) {
                            unawaited(_openSafeRestorePreview(rawJson));
                          }
                        },
                      );
                      _showMsg(
                        ok
                            ? 'Scan QR from a phone on the same Wi-Fi to download or upload .json backups.'
                            : 'Failed to start Browser QR server.',
                      );
                    },
                  ),
                ],
              ),
              if (_backup.isPortalRunning && _backup.portalUrl.isNotEmpty) ...[
                const SizedBox(height: 14),
                Row(
                  children: [
                    ClipRRect(
                      borderRadius: BorderRadius.circular(12),
                      child: QrImageView(
                        data: _backup.portalUrl,
                        version: QrVersions.auto,
                        size: 148,
                        backgroundColor: Colors.white,
                        padding: const EdgeInsets.all(8),
                        errorCorrectionLevel: QrErrorCorrectLevel.M,
                      ),
                    ),
                    const SizedBox(width: 16),
                    Expanded(
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Text(
                            'One-Time Token: ${_backup.portalToken}',
                            style: const TextStyle(
                              color: kFloxTvAccent,
                              fontSize: 13.5,
                              fontWeight: FontWeight.w800,
                            ),
                          ),
                          const SizedBox(height: 6),
                          SelectableText(
                            _backup.portalUrl,
                            style: const TextStyle(
                              color: Colors.white70,
                              fontSize: 11.5,
                              fontFamily: 'monospace',
                            ),
                          ),
                          const SizedBox(height: 6),
                          const Text(
                            'Uploads always open a Preview & Safe Restore dialog on TV before changing data.',
                            style: TextStyle(color: Colors.white60, fontSize: 12),
                          ),
                        ],
                      ),
                    ),
                  ],
                ),
              ],
            ],
          ),
        ),
        const SizedBox(height: 14),
        _sectionCard(
          title: 'SAFE RESTORE',
          subtitle: _backup.lastSafetyBackupAt.isNotEmpty
              ? 'Last safety backup: ${_backup.lastSafetyBackupAt}'
              : 'Every restore previews contents and saves a local safety backup first.',
          child: Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              _actionButton(
                icon: Icons.folder_open_rounded,
                label: 'Restore from JSON File',
                onTap: () async {
                  final raw = await _backup.pickAndReadBackupFile();
                  if (raw == null || !mounted) return;
                  await _openSafeRestorePreview(raw);
                },
              ),
              _actionButton(
                icon: Icons.restore_rounded,
                label: 'Restore Safety Backup',
                onTap: () async {
                  final snap = await _backup.loadLastSafetyBackup();
                  if (snap == null || snap.trim().isEmpty) {
                    _showMsg('No local safety backup exists yet.');
                    return;
                  }
                  if (!mounted) return;
                  await _openSafeRestorePreview(snap);
                },
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _sectionCard({
    required String title,
    required String subtitle,
    required Widget child,
  }) =>
      Container(
        padding: const EdgeInsets.all(16),
        decoration: BoxDecoration(
          color: const Color(0xFF0E1628),
          borderRadius: BorderRadius.circular(14),
          border: Border.all(color: Colors.white.withValues(alpha: 0.1)),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              title,
              style: const TextStyle(
                color: kFloxTvAccent,
                fontSize: 11.5,
                fontWeight: FontWeight.w900,
                letterSpacing: 1.2,
              ),
            ),
            const SizedBox(height: 4),
            Text(
              subtitle,
              style: const TextStyle(
                color: Colors.white60,
                fontSize: 12,
                height: 1.35,
              ),
            ),
            const SizedBox(height: 12),
            child,
          ],
        ),
      );

  Widget _toggleTile({
    required String title,
    required String subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) =>
      FloxTvFocusable(
        borderRadius: BorderRadius.circular(10),
        onTap: () => onChanged(!value),
        builder: (_, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
          decoration: BoxDecoration(
            color: focused
                ? kFloxTvFocusFill
                : Colors.white.withValues(alpha: 0.04),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: focused
                  ? kFloxTvAccent
                  : Colors.white.withValues(alpha: 0.08),
              width: focused ? 2.0 : 1.0,
            ),
            boxShadow: focused ? kFloxTvDoubleRingShadows : null,
          ),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      title,
                      style: TextStyle(
                        color: focused ? kFloxTvInvertedText : Colors.white,
                        fontSize: 13.5,
                        fontWeight: FontWeight.w700,
                      ),
                    ),
                    const SizedBox(height: 2),
                    Text(
                      subtitle,
                      style: TextStyle(
                        color: focused
                            ? kFloxTvInvertedText.withValues(alpha: 0.8)
                            : Colors.white60,
                        fontSize: 11.5,
                      ),
                    ),
                  ],
                ),
              ),
              Icon(
                value ? Icons.toggle_on_rounded : Icons.toggle_off_rounded,
                size: 32,
                color: focused
                    ? kFloxTvInvertedText
                    : (value ? kFloxTvAccent : Colors.white38),
              ),
            ],
          ),
        ),
      );

  Widget _actionButton({
    FocusNode? focusNode,
    required IconData icon,
    required String label,
    required VoidCallback onTap,
    VoidCallback? onMoveUp,
    VoidCallback? onMoveDown,
    VoidCallback? onMoveLeft,
    VoidCallback? onMoveRight,
    bool selected = false,
  }) =>
      FloxTvFocusable(
        focusNode: focusNode,
        borderRadius: BorderRadius.circular(10),
        onKeyEvent: (onMoveUp != null ||
                onMoveDown != null ||
                onMoveLeft != null ||
                onMoveRight != null)
            ? (_, event) {
                if (event is! KeyDownEvent && event is! KeyRepeatEvent) {
                  return KeyEventResult.ignored;
                }
                final key = event.logicalKey;
                if (key == LogicalKeyboardKey.arrowUp && onMoveUp != null) {
                  onMoveUp();
                  return KeyEventResult.handled;
                }
                if (key == LogicalKeyboardKey.arrowDown && onMoveDown != null) {
                  onMoveDown();
                  return KeyEventResult.handled;
                }
                if (key == LogicalKeyboardKey.arrowLeft && onMoveLeft != null) {
                  onMoveLeft();
                  return KeyEventResult.handled;
                }
                if (key == LogicalKeyboardKey.arrowRight &&
                    onMoveRight != null) {
                  onMoveRight();
                  return KeyEventResult.handled;
                }
                return KeyEventResult.ignored;
              }
            : null,
        onTap: onTap,
        builder: (_, focused) => Container(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 9),
          decoration: BoxDecoration(
            color: focused
                ? kFloxTvFocusFill
                : (selected
                    ? kFloxTvAccent.withValues(alpha: 0.2)
                    : Colors.white.withValues(alpha: 0.07)),
            borderRadius: BorderRadius.circular(10),
            border: Border.all(
              color: focused
                  ? kFloxTvAccent
                  : (selected
                      ? kFloxTvAccent
                      : Colors.white.withValues(alpha: 0.14)),
              width: focused ? 2.0 : 1.0,
            ),
            boxShadow: focused ? kFloxTvDoubleRingShadows : null,
          ),
          child: Row(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: 16,
                color: focused
                    ? kFloxTvInvertedText
                    : (selected ? kFloxTvAccent : Colors.white70),
              ),
              const SizedBox(width: 7),
              Text(
                label,
                style: TextStyle(
                  color: focused ? kFloxTvInvertedText : Colors.white,
                  fontSize: 12,
                  fontWeight: FontWeight.w800,
                ),
              ),
            ],
          ),
        ),
      );

}
