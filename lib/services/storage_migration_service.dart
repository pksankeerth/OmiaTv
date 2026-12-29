import 'dart:convert';
import 'package:flutter/foundation.dart' show debugPrint;
import 'package:shared_preferences/shared_preferences.dart';

/// Non-destructive local-storage schema migration and startup corruption guard.
///
/// Validates cached JSON/scalar keys written by older OmiaTV builds before
/// app state reads them, removing ONLY incompatible or corrupted cache keys
/// while preserving valid user profiles, playlists, settings, and Watchlist.
class FloxStorageMigrationService {
  FloxStorageMigrationService._();

  static const String _schemaVersionKey = 'omiatv_storage_schema_v';
  static const int currentSchemaVersion = 2;

  static const List<String> _jsonListKeys = <String>[
    'flox_cached_hero_slides_v2',
    'flox_profiles_list_v2',
    'flox_profile_order_v1',
    'flox_deleted_profiles_v1',
    'flox_recent_searches_v1',
    'omiatv_verified_sports_matches_v1',
  ];

  static const List<String> _jsonMapKeys = <String>[
    'flox_home_layout_v2',
    'flox_vod_harvest_cache_v1',
    'flox_tmdb_watch_provider_logos_v2',
    'flox_tmdb_genre_backdrops_v1',
    'flox_tmdb_to_imdb_cache_v1',
    'flox_hybrid_id_cache_v1',
    'flox_webdav_sync_creds_v1',
  ];

  static const List<String> _stringKeys = <String>[
    'flox_last_active_profile_id_v2',
    'flox_iptv_last_channel_id',
    'flox_last_playback_breadcrumb',
  ];

  static const List<String> _intKeys = <String>[
    'flox_xtream_max_connections_v1',
    'flox_tmdb_watch_provider_logos_ts_v2',
    'flox_tmdb_genre_backdrops_ts_v1',
  ];

  /// Keys holding only volatile UI/playback caches that can safely be purged
  /// when upgrading from an older storage schema.
  static const List<String> _volatileCacheKeys = <String>[
    'flox_cached_hero_slides_v2',
    'flox_last_playback_breadcrumb',
  ];

  static bool _ran = false;

  static Future<void> runSafeMigration() async {
    if (_ran) return;
    _ran = true;

    SharedPreferences prefs;
    try {
      prefs = await SharedPreferences.getInstance();
    } catch (e) {
      debugPrint('[StorageMigration] SharedPreferences unavailable: $e');
      return;
    }

    int storedVersion = 0;
    try {
      final rawVer = prefs.get(_schemaVersionKey);
      if (rawVer is int) {
        storedVersion = rawVer;
      } else if (rawVer != null) {
        await prefs.remove(_schemaVersionKey);
      }
    } catch (_) {}

    final removedKeys = <String>[];

    // Step 1: On upgrade from older schema, drop volatile UI caches only.
    if (storedVersion < currentSchemaVersion) {
      for (final key in _volatileCacheKeys) {
        try {
          if (prefs.containsKey(key)) {
            await prefs.remove(key);
            removedKeys.add(key);
          }
        } catch (_) {}
      }
    }

    // Step 2: Validate JSON-List keys.
    for (final key in _jsonListKeys) {
      try {
        final raw = prefs.get(key);
        if (raw == null) continue;
        if (raw is! String) {
          await prefs.remove(key);
          removedKeys.add(key);
          continue;
        }
        if (raw.trim().isEmpty) continue;
        final decoded = jsonDecode(raw);
        if (decoded is! List) {
          await prefs.remove(key);
          removedKeys.add(key);
        }
      } catch (e) {
        debugPrint('[StorageMigration] Clearing corrupt list key "$key": $e');
        try {
          await prefs.remove(key);
          removedKeys.add(key);
        } catch (_) {}
      }
    }

    // Step 3: Validate JSON-Map keys.
    for (final key in _jsonMapKeys) {
      try {
        final raw = prefs.get(key);
        if (raw == null) continue;
        if (raw is! String) {
          await prefs.remove(key);
          removedKeys.add(key);
          continue;
        }
        if (raw.trim().isEmpty) continue;
        final decoded = jsonDecode(raw);
        if (decoded is! Map) {
          await prefs.remove(key);
          removedKeys.add(key);
        }
      } catch (e) {
        debugPrint('[StorageMigration] Clearing corrupt map key "$key": $e');
        try {
          await prefs.remove(key);
          removedKeys.add(key);
        } catch (_) {}
      }
    }

    // Step 4: Validate scalar String & int keys against wrong stored types.
    for (final key in _stringKeys) {
      try {
        final raw = prefs.get(key);
        if (raw != null && raw is! String) {
          await prefs.remove(key);
          removedKeys.add(key);
        }
      } catch (_) {}
    }

    for (final key in _intKeys) {
      try {
        final raw = prefs.get(key);
        if (raw != null && raw is! int) {
          await prefs.remove(key);
          removedKeys.add(key);
        }
      } catch (_) {}
    }

    try {
      await prefs.setInt(_schemaVersionKey, currentSchemaVersion);
    } catch (_) {}

    if (removedKeys.isNotEmpty || storedVersion != currentSchemaVersion) {
      debugPrint(
        '[StorageMigration] schema $storedVersion -> $currentSchemaVersion, '
        'cleaned keys: ${removedKeys.isEmpty ? 'none' : removedKeys.join(', ')}',
      );
    }
  }
}
