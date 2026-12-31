import 'dart:convert';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../profile_storage.dart';
import '../settings_screen.dart';
import '../settings_theme_store.dart';
import 'lan_bubble_sync_stub.dart'
    if (dart.library.io) 'lan_bubble_sync_io.dart' as lan_impl;
import 'om_ai_profile_memory.dart';
import 'watchlist_repository.dart';

export 'lan_bubble_sync_stub.dart'
    if (dart.library.io) 'lan_bubble_sync_io.dart'
    show LanBubblePeer;

/// Multi-profile LAN Bubble Sync service:
/// - UDP peer discovery on port `47831`
/// - TCP/HTTP sync endpoint on port `47832`
/// - Shares household portals (M3U/Xtream, EPG URLs, SportsHub mappings) while
///   strictly isolating favorites, channel history, VOD progress, and OM AI
///   taste patterns by `profile_id`.
class LanBubbleSyncService extends ChangeNotifier {
  LanBubbleSyncService._();
  static final LanBubbleSyncService instance = LanBubbleSyncService._();

  static const int udpDiscoveryPort = 47831;
  static const int tcpSyncPort = 47832;
  static const String _prefsKey = 'flox_lan_bubble_sync_v1';

  final lan_impl.LanBubbleTransport _transport = lan_impl.LanBubbleTransport();
  final Map<String, lan_impl.LanBubblePeer> _peersById = {};

  bool _loaded = false;
  bool syncEnabled = false;
  bool discoveryEnabled = true;
  bool syncLiveTv = true;
  bool syncSportsEpg = true;
  bool syncVodCatchup = true;
  bool syncSettingsPlayer = true;

  String deviceId = '';
  String deviceName = 'OmiaTV Living Room';
  String bubbleId = '';
  String pairingCode = '';
  String localIp = '127.0.0.1';
  String statusMessage = 'LAN Sync is off';
  String lastSyncedAt = '';

  bool get isSupported => _transport.isSupported;
  bool get isRunning => _transport.isRunning;
  String get localEndpoint => '$localIp:$tcpSyncPort';
  List<lan_impl.LanBubblePeer> get discoveredPeers =>
      _peersById.values.toList()
        ..sort((a, b) => b.lastSeen.compareTo(a.lastSeen));

  String get bubbleDeepLink {
    final uri = Uri(
      scheme: 'omiatv',
      host: 'bubble',
      queryParameters: {
        'host': localIp,
        'port': '$tcpSyncPort',
        'code': pairingCode,
        'bubble': bubbleId,
        'name': deviceName,
      },
    );
    return uri.toString();
  }

  String _randomDigits(int count) {
    final rng = Random.secure();
    return List.generate(count, (_) => rng.nextInt(10)).join();
  }

  String _randomHex(int length) {
    final rng = Random.secure();
    const chars = 'abcdef0123456789';
    return List.generate(length, (_) => chars[rng.nextInt(chars.length)]).join();
  }

  Future<void> load() async {
    if (_loaded) return;
    _loaded = true;
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_prefsKey);
      if (raw != null && raw.trim().isNotEmpty) {
        final decoded = jsonDecode(raw);
        if (decoded is Map) {
          syncEnabled = decoded['syncEnabled'] == true;
          discoveryEnabled = decoded['discoveryEnabled'] != false;
          syncLiveTv = decoded['syncLiveTv'] != false;
          syncSportsEpg = decoded['syncSportsEpg'] != false;
          syncVodCatchup = decoded['syncVodCatchup'] != false;
          syncSettingsPlayer = decoded['syncSettingsPlayer'] != false;
          deviceId = (decoded['deviceId'] ?? '').toString();
          deviceName = (decoded['deviceName'] ?? deviceName).toString();
          bubbleId = (decoded['bubbleId'] ?? '').toString();
          pairingCode = (decoded['pairingCode'] ?? '').toString();
          lastSyncedAt = (decoded['lastSyncedAt'] ?? '').toString();
        }
      }
    } catch (e) {
      debugPrint('LanBubbleSyncService load warning: $e');
    }

    if (deviceId.isEmpty) deviceId = 'dev_${_randomHex(10)}';
    if (bubbleId.isEmpty) bubbleId = 'bbl_${_randomHex(8)}';
    if (pairingCode.length != 6) pairingCode = _randomDigits(6);
    localIp = await lan_impl.getLocalLanIp();
    await _persist();

    if (syncEnabled && isSupported) {
      await _startServer();
    } else if (!isSupported) {
      statusMessage = 'Web build: LAN sockets available on Android/Desktop app.';
    }
    notifyListeners();
  }

  Future<void> _persist() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(
        _prefsKey,
        jsonEncode({
          'syncEnabled': syncEnabled,
          'discoveryEnabled': discoveryEnabled,
          'syncLiveTv': syncLiveTv,
          'syncSportsEpg': syncSportsEpg,
          'syncVodCatchup': syncVodCatchup,
          'syncSettingsPlayer': syncSettingsPlayer,
          'deviceId': deviceId,
          'deviceName': deviceName,
          'bubbleId': bubbleId,
          'pairingCode': pairingCode,
          'lastSyncedAt': lastSyncedAt,
        }),
      );
    } catch (_) {}
  }

  Future<void> setSyncEnabled(bool value) async {
    syncEnabled = value;
    await _persist();
    if (!isSupported) {
      statusMessage = 'LAN Bubble Sync requires the native Android/Desktop app.';
      notifyListeners();
      return;
    }
    if (syncEnabled) {
      await _startServer();
    } else {
      await _transport.stop();
      statusMessage = 'LAN Sync is off';
    }
    notifyListeners();
  }

  Future<void> setDiscoveryEnabled(bool value) async {
    discoveryEnabled = value;
    await _persist();
    if (syncEnabled && isSupported) {
      await _startServer();
    }
    notifyListeners();
  }

  Future<void> setDeviceName(String nextName) async {
    final clean = nextName.trim();
    if (clean.isEmpty) return;
    deviceName = clean;
    await _persist();
    if (syncEnabled && isSupported) {
      await _startServer();
    }
    notifyListeners();
  }

  Future<void> setCategoryToggle({
    bool? liveTv,
    bool? sportsEpg,
    bool? vodCatchup,
    bool? settingsPlayer,
  }) async {
    if (liveTv != null) syncLiveTv = liveTv;
    if (sportsEpg != null) syncSportsEpg = sportsEpg;
    if (vodCatchup != null) syncVodCatchup = vodCatchup;
    if (settingsPlayer != null) syncSettingsPlayer = settingsPlayer;
    await _persist();
    notifyListeners();
  }

  Future<void> createNewBubble() async {
    bubbleId = 'bbl_${_randomHex(8)}';
    pairingCode = _randomDigits(6);
    _peersById.clear();
    syncEnabled = true;
    await _persist();
    if (isSupported) {
      await _startServer();
    }
    statusMessage = 'New Bubble ready • Code: $pairingCode';
    notifyListeners();
  }

  Future<void> _startServer() async {
    localIp = await lan_impl.getLocalLanIp();
    final ok = await _transport.start(
      tcpPort: tcpSyncPort,
      udpPort: udpDiscoveryPort,
      enableDiscovery: discoveryEnabled,
      deviceId: deviceId,
      deviceName: deviceName,
      bubbleId: bubbleId,
      pairingCode: pairingCode,
      onExportPayload: buildSyncPayload,
      onImportPayload: applySyncPayload,
      onPeerDiscovered: (peer) {
        _peersById[peer.deviceId] = peer;
        notifyListeners();
      },
    );
    statusMessage = ok
        ? 'Listening on $localEndpoint (UDP $udpDiscoveryPort)'
        : 'Could not bind port $tcpSyncPort (already in use?)';
  }

  Future<void> scanNow() async {
    if (!isSupported) return;
    localIp = await lan_impl.getLocalLanIp();
    await _transport.broadcastDiscovery(
      udpPort: udpDiscoveryPort,
      tcpPort: tcpSyncPort,
      deviceId: deviceId,
      deviceName: deviceName,
      bubbleId: bubbleId,
    );
    statusMessage = 'Scanning Wi-Fi on UDP $udpDiscoveryPort…';
    notifyListeners();
  }

  /// Builds a multi-profile isolated LAN sync payload:
  /// - Household shared: IPTV portals/EPG, SportsHub pinned mappings
  /// - Profile-isolated (`byProfile[profileId]`): favorites, history, VOD
  ///   progress, and OM AI taste patterns.
  Future<Map<String, dynamic>> buildSyncPayload() async {
    final profileId = FloxProfileStorage.activeProfileId;
    final shared = <String, dynamic>{};
    if (syncLiveTv || syncSportsEpg) {
      shared['iptvPlaylists'] =
          FloxSettingsStore.iptvSources.map((s) => s.toJson()).toList();
    }
    if (syncSettingsPlayer) {
      shared['extendedSettings'] = FloxExtendedSettingsStore.toJson();
    }

    final profileData = <String, dynamic>{
      'profileId': profileId,
      if (syncVodCatchup)
        'watchlist': FloxWatchlistRepository.instance.toJsonList(),
      'omAiPattern': await OmAiProfileMemory.instance.exportForProfile(profileId),
    };

    return <String, dynamic>{
      'proto': 'omiatv_bubble_v1',
      'bubbleId': bubbleId,
      'deviceName': deviceName,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'sharedHousehold': shared,
      'byProfile': <String, dynamic>{
        profileId: profileData,
      },
    };
  }

  Future<Map<String, dynamic>> applySyncPayload(
    Map<String, dynamic> payload,
  ) async {
    int appliedItems = 0;
    final shared = payload['sharedHousehold'];
    if (shared is Map) {
      if ((syncLiveTv || syncSportsEpg) && shared['iptvPlaylists'] is List) {
        await FloxProfileStorage.applyMasterConnectionsConfig(
          <String, dynamic>{'iptvPlaylists': shared['iptvPlaylists']},
        );
        appliedItems++;
      }
      if (syncSettingsPlayer && shared['extendedSettings'] is Map) {
        FloxExtendedSettingsStore.loadFromJson(
          Map<String, dynamic>.from(shared['extendedSettings'] as Map),
        );
        appliedItems++;
      }
    }

    // Profile-isolated merge: only merge records matching each profileId so
    // family members never bleed favorites, VOD progress, or OM AI patterns.
    final byProfile = payload['byProfile'];
    if (byProfile is Map) {
      final activeId = FloxProfileStorage.activeProfileId;
      for (final entry in byProfile.entries) {
        final pid = entry.key.toString().trim();
        if (pid.isEmpty || entry.value is! Map) continue;
        final pData = Map<String, dynamic>.from(entry.value as Map);
        if (pData['omAiPattern'] is Map) {
          await OmAiProfileMemory.instance.mergeFromLanSync(
            pid,
            Map<String, dynamic>.from(pData['omAiPattern'] as Map),
          );
          appliedItems++;
        }
        if (pid == activeId && syncVodCatchup && pData['watchlist'] is List) {
          await FloxWatchlistRepository.instance.mergeFromJsonList(
            pData['watchlist'] as List,
          );
          appliedItems++;
        }
      }
    }

    lastSyncedAt = DateTime.now().toUtc().toIso8601String();
    statusMessage = 'Synced $appliedItems group(s) cleanly';
    await _persist();
    notifyListeners();
    return {'ok': true, 'applied': appliedItems};
  }

  Future<String> pairAndSyncManual({
    required String hostPort,
    required String code,
  }) async {
    if (!isSupported) {
      return 'LAN sync requires the native Android/Desktop app.';
    }
    final cleaned = hostPort.trim();
    if (cleaned.isEmpty) return 'Enter host:port (e.g., 192.168.1.25:47832).';

    String host = cleaned;
    int port = tcpSyncPort;
    if (cleaned.startsWith('omiatv://')) {
      return pairFromDeepLink(cleaned);
    }
    if (cleaned.contains(':')) {
      final parts = cleaned.split(':');
      host = parts.first.trim();
      port = int.tryParse(parts.last.trim()) ?? tcpSyncPort;
    }

    try {
      final localPayload = await buildSyncPayload();
      final response = await _transport.exchangeWithPeer(
        host: host,
        port: port,
        pairingCode: code.trim().isNotEmpty ? code.trim() : pairingCode,
        payload: localPayload,
      );
      if (response['payload'] is Map) {
        await applySyncPayload(
          Map<String, dynamic>.from(response['payload'] as Map),
        );
      }
      final remoteName = (response['deviceName'] ?? host).toString();
      statusMessage = 'Paired & synced with $remoteName ($host:$port)';
      notifyListeners();
      return statusMessage;
    } catch (e) {
      statusMessage = e.toString();
      notifyListeners();
      return statusMessage;
    }
  }

  Future<String> pairFromDeepLink(String rawUri) async {
    final uri = Uri.tryParse(rawUri.trim());
    if (uri == null || uri.scheme != 'omiatv' || uri.host != 'bubble') {
      return 'Invalid omiatv://bubble link.';
    }
    final host = (uri.queryParameters['host'] ?? '').trim();
    final port = int.tryParse(uri.queryParameters['port'] ?? '') ?? tcpSyncPort;
    final code = (uri.queryParameters['code'] ?? '').trim();
    final nextBubble = (uri.queryParameters['bubble'] ?? '').trim();
    if (host.isEmpty) return 'Deep link missing host address.';
    if (nextBubble.isNotEmpty) bubbleId = nextBubble;
    if (code.length == 6) pairingCode = code;
    await _persist();
    return pairAndSyncManual(hostPort: '$host:$port', code: code);
  }
}
