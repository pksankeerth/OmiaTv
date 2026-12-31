import 'dart:convert';
import 'package:file_picker/file_picker.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../profile_storage.dart';
import '../settings_screen.dart';
import '../settings_theme_store.dart';
import 'backup_portal_stub.dart'
    if (dart.library.io) 'backup_portal_io.dart' as portal_impl;
import 'home_layout_store.dart';
import 'om_ai_profile_memory.dart';
import 'watchlist_repository.dart';

enum BackupPreset {
  settings('Settings', 'Appearance, player defaults & home layout'),
  fullNoKeys('Full (No Keys)', 'Profiles, layout, watchlist & OM AI (secrets stripped)'),
  allWithKeys('All + Keys', 'Includes Xtream passwords, portal tokens & API keys');

  final String label;
  final String subtitle;
  const BackupPreset(this.label, this.subtitle);
}

class BackupPreviewSummary {
  final String presetName;
  final String exportedAt;
  final String profileId;
  final int playlistsCount;
  final int watchlistCount;
  final bool hasSettings;
  final bool hasKeys;
  final bool hasOmAiPattern;
  final bool isValid;
  final String error;

  const BackupPreviewSummary({
    this.presetName = '',
    this.exportedAt = '',
    this.profileId = '',
    this.playlistsCount = 0,
    this.watchlistCount = 0,
    this.hasSettings = false,
    this.hasKeys = false,
    this.hasOmAiPattern = false,
    this.isValid = false,
    this.error = '',
  });
}

/// JSON backup/restore service supporting presets (`Settings`, `Full (No Keys)`,
/// `All + Keys`), `Save Backup`, `Save As...` (`file_picker`), `Copy JSON`,
/// temporary Browser QR HTTP Portal with one-time auth token, and Safe Restore
/// (always saves a local safety backup before applying changes).
class BackupPortalService extends ChangeNotifier {
  BackupPortalService._();
  static final BackupPortalService instance = BackupPortalService._();

  static const String _safetyBackupPrefsKey = 'flox_safety_backup_snapshot_v1';
  static const String _safetyBackupTimeKey = 'flox_safety_backup_time_v1';

  final portal_impl.BackupPortalServer _portal = portal_impl.BackupPortalServer();

  BackupPreset activePreset = BackupPreset.fullNoKeys;
  String lastSavedInfo = '';
  String lastSafetyBackupAt = '';

  bool get isPortalSupported => _portal.isSupported;
  bool get isPortalRunning => _portal.isRunning;
  String get portalUrl => _portal.url;
  String get portalToken => _portal.token;

  Future<String> buildBackupJson(BackupPreset preset) async {
    final profileId = FloxProfileStorage.activeProfileId;
    final includeKeys = preset == BackupPreset.allWithKeys;
    final includeFull = preset != BackupPreset.settings;

    final map = <String, dynamic>{
      'app': 'OmiaTV',
      'schema': 1,
      'preset': preset.name,
      'includesKeys': includeKeys,
      'profileId': profileId,
      'exportedAt': DateTime.now().toUtc().toIso8601String(),
      'extendedSettings': FloxExtendedSettingsStore.toJson(),
      'homeLayout': FloxHomeLayoutStore.instance.toJson(),
    };

    if (includeFull) {
      map['watchlist'] = FloxWatchlistRepository.instance.toJsonList();
      map['omAiPattern'] =
          await OmAiProfileMemory.instance.exportForProfile(profileId);

      final sources = FloxSettingsStore.iptvSources.map((s) {
        final raw = Map<String, dynamic>.from(s.toJson());
        if (!includeKeys) {
          raw['password'] = '';
          raw['macAddress'] = '';
          if (raw['serverOrUrl'] is String) {
            raw['serverOrUrl'] = _stripUrlCredentials(raw['serverOrUrl'] as String);
          }
        }
        return raw;
      }).toList();
      map['iptvPlaylists'] = sources;
    }

    if (includeKeys) {
      map['masterConnections'] =
          FloxProfileStorage.exportMasterConnectionsConfig(omitEmpty: true);
    }

    return const JsonEncoder.withIndent('  ').convert(map);
  }

  String _stripUrlCredentials(String rawUrl) {
    final uri = Uri.tryParse(rawUrl);
    if (uri == null || !uri.hasQuery) return rawUrl;
    final filtered = Map<String, String>.from(uri.queryParameters)
      ..removeWhere((k, _) {
        final low = k.toLowerCase();
        return low.contains('password') ||
            low.contains('pass') ||
            low.contains('token') ||
            low.contains('key');
      });
    return uri.replace(queryParameters: filtered.isEmpty ? null : filtered).toString();
  }

  BackupPreviewSummary summarizeBackup(String rawJson) {
    try {
      final decoded = jsonDecode(rawJson);
      if (decoded is! Map) {
        return const BackupPreviewSummary(
          error: 'Backup file must contain a JSON object.',
        );
      }
      final m = Map<String, dynamic>.from(decoded);
      return BackupPreviewSummary(
        isValid: true,
        presetName: (m['preset'] ?? 'custom').toString(),
        exportedAt: (m['exportedAt'] ?? '').toString(),
        profileId: (m['profileId'] ?? FloxProfileStorage.activeProfileId).toString(),
        playlistsCount:
            m['iptvPlaylists'] is List ? (m['iptvPlaylists'] as List).length : 0,
        watchlistCount:
            m['watchlist'] is List ? (m['watchlist'] as List).length : 0,
        hasSettings: m['extendedSettings'] is Map,
        hasKeys: m['includesKeys'] == true || m['masterConnections'] is Map,
        hasOmAiPattern: m['omAiPattern'] is Map,
      );
    } catch (e) {
      return BackupPreviewSummary(error: 'Invalid JSON: $e');
    }
  }

  Future<void> saveLocalSafetyBackup() async {
    try {
      final snap = await buildBackupJson(BackupPreset.allWithKeys);
      final prefs = await SharedPreferences.getInstance();
      final now = DateTime.now().toUtc().toIso8601String();
      await prefs.setString(_safetyBackupPrefsKey, snap);
      await prefs.setString(_safetyBackupTimeKey, now);
      lastSafetyBackupAt = now;
      notifyListeners();
    } catch (e) {
      debugPrint('saveLocalSafetyBackup warning: $e');
    }
  }

  Future<String?> loadLastSafetyBackup() async {
    final prefs = await SharedPreferences.getInstance();
    lastSafetyBackupAt = prefs.getString(_safetyBackupTimeKey) ?? '';
    return prefs.getString(_safetyBackupPrefsKey);
  }

  Future<String> applyRestore(String rawJson) async {
    final preview = summarizeBackup(rawJson);
    if (!preview.isValid) {
      throw Exception(preview.error);
    }

    // Mandatory Safe Restore: always persist a local safety backup first.
    await saveLocalSafetyBackup();

    final decoded = Map<String, dynamic>.from(jsonDecode(rawJson) as Map);
    int sectionsRestored = 0;

    if (decoded['extendedSettings'] is Map) {
      FloxExtendedSettingsStore.loadFromJson(
        Map<String, dynamic>.from(decoded['extendedSettings'] as Map),
      );
      sectionsRestored++;
    }

    if (decoded['homeLayout'] is Map) {
      await FloxHomeLayoutStore.instance.loadFromJson(
        Map<String, dynamic>.from(decoded['homeLayout'] as Map),
      );
      sectionsRestored++;
    }

    if (decoded['masterConnections'] is Map) {
      await FloxProfileStorage.applyMasterConnectionsConfig(
        Map<String, dynamic>.from(decoded['masterConnections'] as Map),
      );
      sectionsRestored++;
    } else if (decoded['iptvPlaylists'] is List) {
      await FloxProfileStorage.applyMasterConnectionsConfig(
        <String, dynamic>{'iptvPlaylists': decoded['iptvPlaylists']},
      );
      sectionsRestored++;
    }

    if (decoded['watchlist'] is List) {
      await FloxWatchlistRepository.instance.mergeFromJsonList(
        decoded['watchlist'] as List,
      );
      sectionsRestored++;
    }

    if (decoded['omAiPattern'] is Map) {
      await OmAiProfileMemory.instance.importForProfile(
        FloxProfileStorage.activeProfileId,
        Map<String, dynamic>.from(decoded['omAiPattern'] as Map),
      );
      sectionsRestored++;
    }

    lastSavedInfo =
        'Restored $sectionsRestored section(s). Safety backup saved.';
    notifyListeners();
    return lastSavedInfo;
  }

  Future<String> saveBackupDefault() async {
    final json = await buildBackupJson(activePreset);
    final ts = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final name = 'omiatv-backup-$ts.json';
    if (kIsWeb) {
      return saveBackupAs();
    }
    final path = await portal_impl.writeBackupToAppStorage(name, json);
    lastSavedInfo = 'Saved backup to $path';
    notifyListeners();
    return lastSavedInfo;
  }

  Future<String> saveBackupAs() async {
    final json = await buildBackupJson(activePreset);
    final bytes = Uint8List.fromList(utf8.encode(json));
    final ts = DateTime.now().toIso8601String().replaceAll(':', '-').split('.').first;
    final outPath = await FilePicker.platform.saveFile(
      dialogTitle: 'Save OmiaTV Backup',
      fileName: 'omiatv-backup-$ts.json',
      bytes: bytes,
      type: FileType.custom,
      allowedExtensions: const ['json'],
    );
    if (outPath == null) {
      return 'Save cancelled.';
    }
    lastSavedInfo = 'Saved backup: $outPath';
    notifyListeners();
    return lastSavedInfo;
  }

  Future<String?> pickAndReadBackupFile() async {
    final picked = await FilePicker.platform.pickFiles(
      dialogTitle: 'Choose OmiaTV Backup JSON',
      type: FileType.custom,
      allowedExtensions: const ['json'],
      withData: true,
    );
    if (picked == null || picked.files.isEmpty) return null;
    final file = picked.files.first;
    if (file.bytes != null) {
      return utf8.decode(file.bytes!, allowMalformed: true);
    }
    return null;
  }

  Future<String> copyBackupJson() async {
    final json = await buildBackupJson(activePreset);
    await Clipboard.setData(ClipboardData(text: json));
    lastSavedInfo = 'Copied ${activePreset.label} JSON (${json.length} chars) to clipboard.';
    notifyListeners();
    return lastSavedInfo;
  }

  Future<bool> startBrowserQrPortal({
    required void Function(String rawJson) onIncomingRestore,
  }) async {
    final ok = await _portal.start(
      onDownloadJson: () => buildBackupJson(activePreset),
      onUploadJson: onIncomingRestore,
    );
    notifyListeners();
    return ok;
  }

  Future<void> stopBrowserQrPortal() async {
    await _portal.stop();
    notifyListeners();
  }
}
