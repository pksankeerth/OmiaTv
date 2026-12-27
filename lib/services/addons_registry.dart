import 'dart:convert';
import 'package:flutter/foundation.dart' show ValueNotifier;
import '../flox_qr_import.dart';
import '../iptv_ingestion.dart';
import '../profile_storage.dart';

enum AddonCategory { stremio, torrentEngines, cloudStreamRepos, externalAddons }

enum AddonSourceFilter { installed, official, community, external }

enum AddonTypeFilter { all, catalog, streams, subtitles, metadata }

class FloxExtensionItem {
  final String id;
  final String name;
  String version;
  final String categoryLabel;
  List<String> badges;
  String description;
  final String url;
  final AddonSourceFilter sourceType;
  final bool needsDebrid;
  bool isInstalled;
  bool isEnabled;
  List<String> pluginNames;
  List<String> resources;
  List<String> types;
  List<String> idPrefixes;

  FloxExtensionItem({
    required this.id,
    required this.name,
    required this.version,
    required this.categoryLabel,
    required this.badges,
    required this.description,
    required this.url,
    this.sourceType = AddonSourceFilter.official,
    this.needsDebrid = false,
    this.isInstalled = false,
    this.isEnabled = true,
    this.pluginNames = const [],
    this.resources = const [],
    this.types = const [],
    this.idPrefixes = const [],
  });

  /// Parses standard Stremio `manifest.json` fields (`id`, `name`, `version`,
  /// `description`, `resources`, `types`, `idPrefixes`).
  static ({
    String id,
    String name,
    String version,
    String description,
    List<String> badges,
    List<String> resources,
    List<String> types,
    List<String> idPrefixes,
  }) parseStremioManifestMetadata(
    Map<String, dynamic> data, {
    String fallbackId = '',
    String fallbackName = 'Custom External Addon',
    String fallbackVersion = 'v1.0.0',
    String fallbackDescription = '',
  }) {
    final id = (data['id'] ?? '').toString().trim();
    final name = (data['name'] ?? '').toString().trim();
    final rawVer = (data['version'] ?? '').toString().trim();
    final desc = (data['description'] ?? '').toString().trim();

    final parsedTypes = <String>{};
    final typesList = data['types'];
    if (typesList is List) {
      for (final t in typesList) {
        final s = t.toString().trim().toLowerCase();
        if (s.isNotEmpty) parsedTypes.add(s);
      }
    }

    final parsedPrefixes = <String>{};
    final prefixesList = data['idPrefixes'];
    if (prefixesList is List) {
      for (final p in prefixesList) {
        final s = p.toString().trim();
        if (s.isNotEmpty) parsedPrefixes.add(s);
      }
    }

    final parsedResources = <String>[];
    final badges = <String>[];
    final resList = data['resources'];
    if (resList is List) {
      for (final r in resList) {
        final rName = (r is Map ? r['name'] : r)?.toString().trim() ?? '';
        if (rName.isNotEmpty) {
          final normRes = rName.toLowerCase();
          parsedResources.add(normRes);
          badges.add(rName.toUpperCase());
          if (r is Map && normRes.contains('stream')) {
            final resTypes = r['types'];
            if (resTypes is List) {
              for (final t in resTypes) {
                final s = t.toString().trim().toLowerCase();
                if (s.isNotEmpty) parsedTypes.add(s);
              }
            }
            final resPrefixes = r['idPrefixes'];
            if (resPrefixes is List) {
              for (final p in resPrefixes) {
                final s = p.toString().trim();
                if (s.isNotEmpty) parsedPrefixes.add(s);
              }
            }
          }
        }
      }
    }
    if (!badges.any((b) => b.contains('STREAM'))) {
      badges.add('STREAMS');
    }

    return (
      id: id.isNotEmpty ? id : fallbackId,
      name: name.isNotEmpty ? name : fallbackName,
      version: rawVer.isNotEmpty
          ? (rawVer.startsWith('v') ? rawVer : 'v$rawVer')
          : fallbackVersion,
      description: desc.isNotEmpty ? desc : fallbackDescription,
      badges: badges.take(4).toList(),
      resources: parsedResources.toSet().toList(),
      types: parsedTypes.toList(),
      idPrefixes: parsedPrefixes.toList(),
    );
  }

  /// Normalizes `stremio://` addon URLs into fetchable `https://` endpoints.
  static String normalizeAddonUrl(String rawUrl) {
    var trimmed = rawUrl.trim().replaceAll('"', '').replaceAll("'", '');
    if (trimmed.toLowerCase().startsWith('stremio://')) {
      trimmed = 'https://${trimmed.substring('stremio://'.length)}';
    }
    return trimmed;
  }

  bool supportsStreamQuery(String mediaType, String? itemId) {
    final normType = mediaType.trim().toLowerCase();
    final isSeriesLike = normType == 'series' || normType == 'tv';
    if (resources.isNotEmpty &&
        !resources.any((r) => r.toLowerCase().contains('stream'))) {
      return false;
    }
    final isImdbTarget =
        itemId != null && RegExp(r'^tt\d+').hasMatch(itemId.trim());
    // When a valid IMDb ID (tt...) is resolved, never block a stream addon due
    // to omitted/non-standard top-level idPrefixes or types metadata.
    if (isImdbTarget) {
      return providesStreams;
    }
    if (types.isNotEmpty) {
      final matchesType = types.any((t) {
        final lt = t.toLowerCase();
        if (isSeriesLike) return lt == 'series' || lt == 'tv' || lt == 'anime';
        return lt == normType;
      });
      if (!matchesType) return false;
    }
    if (idPrefixes.isNotEmpty && itemId != null && itemId.isNotEmpty) {
      final matchesPrefix = idPrefixes.any(
        (prefix) => itemId.toLowerCase().startsWith(prefix.toLowerCase()),
      );
      if (!matchesPrefix) return false;
    }
    return true;
  }

  /// Resolves the best stream target ID (`tt...` or `tmdb:...`) supported by
  /// this addon's declared `idPrefixes` and `types`.
  String? resolveStreamTargetId({
    required String mediaType,
    String? imdbId,
    String? tmdbId,
    int? season,
    int? episode,
  }) {
    final normType = mediaType.trim().toLowerCase() == 'tv' ||
            mediaType.trim().toLowerCase().contains('series')
        ? 'series'
        : 'movie';
    final epSuffix =
        normType == 'series' ? ':${season ?? 1}:${episode ?? 1}' : '';
    final cleanImdb = (imdbId ?? '').trim().split(':').first.trim();
    final imdbTarget =
        RegExp(r'^tt\d+$').hasMatch(cleanImdb) ? '$cleanImdb$epSuffix' : null;
    final cleanTmdb = (tmdbId ?? '')
        .trim()
        .replaceFirst(RegExp(r'^(tmdb|movie|tv):?', caseSensitive: false), '');
    final explicitTmdbOnly =
        idPrefixes.any((p) => p.trim().toLowerCase().contains('tmdb')) &&
            !idPrefixes.any((p) => p.trim().toLowerCase().startsWith('tt'));
    final explicitTmdbPrefix =
        idPrefixes.any((p) => p.trim().toLowerCase().contains('tmdb'));
    final tmdbTarget = explicitTmdbPrefix && RegExp(r'^\d+$').hasMatch(cleanTmdb)
        ? 'tmdb:$cleanTmdb$epSuffix'
        : null;

    if (explicitTmdbOnly &&
        tmdbTarget != null &&
        supportsStreamQuery(normType, tmdbTarget)) {
      return tmdbTarget;
    }
    if (imdbTarget != null && supportsStreamQuery(normType, imdbTarget)) {
      return imdbTarget;
    }
    if (tmdbTarget != null && supportsStreamQuery(normType, tmdbTarget)) {
      return tmdbTarget;
    }
    return null;
  }

  bool get providesStreams {
    final upperBadges = badges.map((b) => b.toUpperCase()).toList();
    return resources.any((r) => r.contains('stream')) ||
        upperBadges.any(
          (b) =>
              b.contains('STREAM') ||
              b.contains('DEBRID') ||
              b.contains('USENET') ||
              b.contains('4K') ||
              b.contains('FAST') ||
              b.contains('EXTERNAL'),
        ) ||
        sourceType == AddonSourceFilter.external;
  }

  bool get providesSubtitles {
    final upperBadges = badges.map((b) => b.toUpperCase()).toList();
    return resources.any((r) => r.contains('subtitle')) ||
        upperBadges.any((b) => b.contains('SUBTITLE')) ||
        categoryLabel.toLowerCase().contains('subtitle') ||
        name.toLowerCase().contains('subtitle');
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'name': name,
        'version': version,
        'categoryLabel': categoryLabel,
        'badges': badges,
        'description': description,
        'url': url,
        'sourceType': sourceType.name,
        'needsDebrid': needsDebrid,
        'isInstalled': isInstalled,
        'isEnabled': isEnabled,
        'pluginNames': pluginNames,
        'resources': resources,
        'types': types,
        'idPrefixes': idPrefixes,
      };

  factory FloxExtensionItem.fromJson(Map<String, dynamic> m) {
    final sourceName = (m['sourceType'] ?? 'community').toString();
    final restoredSource = AddonSourceFilter.values.firstWhere(
      (e) => e.name == sourceName,
      orElse: () => AddonSourceFilter.community,
    );
    return FloxExtensionItem(
      id: (m['id'] ?? '').toString(),
      name: (m['name'] ?? 'Addon').toString(),
      version: (m['version'] ?? 'v1.0.0').toString(),
      categoryLabel: (m['categoryLabel'] ?? 'Movie & Series').toString(),
      badges: (m['badges'] as List?)?.map((e) => e.toString()).toList() ??
          const ['STREAMS'],
      description: (m['description'] ?? '').toString(),
      url: normalizeAddonUrl((m['url'] ?? '').toString()),
      sourceType: restoredSource,
      needsDebrid: m['needsDebrid'] == true,
      isInstalled: m['isInstalled'] == true,
      isEnabled: m['isEnabled'] != false,
      pluginNames:
          (m['pluginNames'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
      resources:
          (m['resources'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
      types:
          (m['types'] as List?)?.map((e) => e.toString()).toList() ?? const [],
      idPrefixes:
          (m['idPrefixes'] as List?)?.map((e) => e.toString()).toList() ??
              const [],
    );
  }
}

class AddonsRegistry {
  static final ValueNotifier<int> revision = ValueNotifier<int>(0);
  static bool _isRefreshingManifests = false;

  static void notifyChanged() {
    revision.value++;
  }

  static String _buildUrl(String sub, String domain, String path) =>
      'https://$sub.$domain$path';

  static List<FloxExtensionItem> defaultStremioAddons() => [
    FloxExtensionItem(
      id: 'cinemeta',
      name: 'Cinemeta',
      version: 'v3.0.14',
      categoryLabel: 'Movie & Series',
      badges: ['CATALOG', 'METADATA'],
      description:
          'Official Stremio addon for movie and series catalogs & metadata',
      url: _buildUrl('v3-cinemeta', 'strem.io', '/manifest.json'),
      sourceType: AddonSourceFilter.official,
      isInstalled: true,
      isEnabled: true,
    ),
    FloxExtensionItem(
      id: 'opensubtitles-pro',
      name: 'OpenSubtitles PRO',
      version: 'v0.1.0',
      categoryLabel: 'Subtitles',
      badges: ['SUBTITLES'],
      description: 'Ad-free and spam-free multi-language subtitles addon',
      url: _buildUrl('opensubtitlesv3-pro', 'dexter21767.com', '/manifest.json'),
      sourceType: AddonSourceFilter.official,
      isInstalled: true,
      isEnabled: true,
    ),
    FloxExtensionItem(
      id: 'opensubtitles-v3',
      name: 'OpenSubtitles v3',
      version: 'v1.0.0',
      categoryLabel: 'Subtitles',
      badges: ['SUBTITLES'],
      description: 'Official OpenSubtitles v3 addon for Stremio',
      url: _buildUrl('opensubtitles-v3', 'strem.io', '/manifest.json'),
      sourceType: AddonSourceFilter.official,
      isInstalled: true,
      isEnabled: true,
    ),
    FloxExtensionItem(
      id: 'aiostreams',
      name: 'AIOStreams | ElfHosted',
      version: 'v2.14.0',
      categoryLabel: 'All-in-One Aggregator',
      badges: ['STREAMS', '4K HDR'],
      description:
          'Aggregates & deduplicates multiple Debrid/Usenet scrapers with quality & codec filtering.',
      url: _buildUrl('aiostreams', 'elfhosted.com', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'torrentio',
      name: 'Torrentio',
      version: 'v0.0.15',
      categoryLabel: 'Movie, Series & Anime',
      badges: ['STREAMS', '4K HDR'],
      description:
          'Cached Debrid & torrent streams (auto-injects your connected RD / TorBox / AD key).',
      url: _buildUrl('torrentio', 'strem.fun', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'comet-elfhosted',
      name: 'Comet | ElfHosted',
      version: 'v2.0.0',
      categoryLabel: 'Movie & Series',
      badges: ['STREAMS', 'FAST'],
      description:
          'Fast Stremio torrent & Debrid search addon with cached instant playback.',
      url: _buildUrl('comet', 'elfhosted.com', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'mediafusion-elfhosted',
      name: 'MediaFusion | ElfHosted',
      version: 'v4.3.0',
      categoryLabel: 'Movie, Series, Regional & Live TV',
      badges: ['CATALOG', 'STREAMS'],
      description:
          'Universal Stremio addon for movies, series, Indian/regional content, sports & Debrid.',
      url: _buildUrl('mediafusion', 'elfhosted.com', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'knightcrawler',
      name: 'KnightCrawler | ElfHosted',
      version: 'v2.0.4',
      categoryLabel: 'Movie & Series',
      badges: ['STREAMS'],
      description: 'High-speed cached torrent & Debrid metadata crawler.',
      url: _buildUrl('knightcrawler', 'elfhosted.com', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'jackettio',
      name: 'Jackettio | ElfHosted',
      version: 'v1.4.2',
      categoryLabel: 'Indexer Bridge',
      badges: ['STREAMS'],
      description: 'Connects Jackett/Prowlarr indexers to your Debrid cloud.',
      url: _buildUrl('jackettio', 'elfhosted.com', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'anime-kitsu',
      name: 'Anime Kitsu',
      version: 'v0.0.10',
      categoryLabel: 'Anime Catalog & Metadata',
      badges: ['CATALOG', 'METADATA'],
      description: 'Complete anime catalogs, seasons, and Kitsu metadata.',
      url: _buildUrl('anime-kitsu', 'strem.fun', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'tmdb-addon',
      name: 'The Movie Database (TMDB)',
      version: 'v2.3.0',
      categoryLabel: 'Catalog & Metadata',
      badges: ['CATALOG', 'METADATA'],
      description: 'Trending, popular, and genre catalogs powered by TMDB.',
      url: _buildUrl(
        '94c8cb9f702d-tmdb-addon',
        'baby-beamup.club',
        '/manifest.json',
      ),
      sourceType: AddonSourceFilter.community,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'streaming-catalogs',
      name: 'Streaming Catalogs',
      version: 'v1.1.0',
      categoryLabel: 'Netflix, Prime, Disney+, Apple TV+',
      badges: ['CATALOG'],
      description: 'Top 10 and trending rows from major streaming platforms.',
      url: _buildUrl(
        '7a82163c306e-stremio-netflix-catalog-addon',
        'baby-beamup.club',
        '/manifest.json',
      ),
      sourceType: AddonSourceFilter.community,
      isInstalled: false,
      isEnabled: false,
    ),
  ];

  static final List<FloxExtensionItem> sharedStremioAddons =
      defaultStremioAddons();

  static List<FloxExtensionItem> defaultTorrentEngines() => [
    FloxExtensionItem(
      id: 'engine-torrentio',
      name: 'Torrentio Scraper Engine',
      version: 'v0.0.15',
      categoryLabel: 'YTS • EZTV • RARBG • 1337x • TorrentGalaxy',
      badges: ['STREAMS', 'DEBRID'],
      description: 'Multi-tracker torrent & cached Debrid resolver engine.',
      url: _buildUrl('torrentio', 'strem.fun', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: true,
      isEnabled: true,
    ),
    FloxExtensionItem(
      id: 'engine-comet',
      name: 'Comet BitTorrent & Zilean Engine',
      version: 'v2.0.0',
      categoryLabel: 'DMM Hashlists • Torrentio • MediaFusion',
      badges: ['STREAMS', 'FAST'],
      description: 'High-concurrency torrent & Debrid cache search engine.',
      url: _buildUrl('comet', 'elfhosted.com', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'engine-mediafusion',
      name: 'MediaFusion P2P & Debrid Engine',
      version: 'v4.3.0',
      categoryLabel: 'TamilMV • TamilBlasters • YTS • 1337x • Live',
      badges: ['STREAMS', 'REGIONAL'],
      description:
          'Multi-region torrent & Debrid indexer with Indian & global trackers.',
      url: _buildUrl('mediafusion', 'elfhosted.com', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'engine-knightcrawler',
      name: 'KnightCrawler DHT Engine',
      version: 'v2.0.4',
      categoryLabel: 'DHT • BitSearch • RuTracker',
      badges: ['STREAMS'],
      description: 'Distributed DHT torrent crawler with Debrid instant check.',
      url: _buildUrl('knightcrawler', 'elfhosted.com', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'engine-usenet',
      name: 'UsenetStreamer (NZB / Easynews)',
      version: 'v1.2.0',
      categoryLabel: 'Usenet • TorBox Usenet • Easynews',
      badges: ['STREAMS', 'USENET'],
      description: 'Direct NZB & Usenet streaming bridge for TorBox & Easynews.',
      url: _buildUrl('usenetstreamer', 'elfhosted.com', '/manifest.json'),
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'engine-knaben',
      name: 'Knaben Torrent Search',
      version: 'v1.0.0',
      categoryLabel: 'Knaben API • Movies, Series & Anime',
      badges: ['STREAMS', 'DEBRID'],
      description: 'Public torrent indexer resolved via active Real-Debrid / TorBox.',
      url: 'https://api.knaben.org/v1',
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: true,
      isEnabled: true,
    ),
    FloxExtensionItem(
      id: 'engine-tpb',
      name: 'ThePirateBay (APIBay)',
      version: 'v1.0.0',
      categoryLabel: 'TPB API • Verified Magnet Indexer',
      badges: ['STREAMS', 'DEBRID'],
      description: 'Fast TPB torrent search resolved via active Real-Debrid / TorBox.',
      url: 'https://apibay.org/q.php',
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: true,
      isEnabled: true,
    ),
    FloxExtensionItem(
      id: 'engine-nyaa',
      name: 'Nyaa.si Anime Engine',
      version: 'v1.0.0',
      categoryLabel: 'Nyaa RSS • Anime & Asian Cinema',
      badges: ['STREAMS', 'DEBRID'],
      description: 'Anime & batch torrent search resolved via Real-Debrid / TorBox.',
      url: 'https://nyaa.si/?page=rss',
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: true,
      isEnabled: true,
    ),
    FloxExtensionItem(
      id: 'engine-solidtorrents',
      name: 'SolidTorrents Engine',
      version: 'v1.0.0',
      categoryLabel: 'SolidTorrents API • Multi-Tracker DHT',
      badges: ['STREAMS', 'DEBRID'],
      description: 'DHT torrent search resolved via active Real-Debrid / TorBox.',
      url: 'https://solidtorrents.to/api/v1/search',
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: true,
      isEnabled: true,
    ),
    FloxExtensionItem(
      id: 'engine-therarbg',
      name: 'TheRARBG Engine',
      version: 'v1.0.0',
      categoryLabel: 'TheRARBG • 4K, BluRay & WEB-DL',
      badges: ['STREAMS', 'DEBRID'],
      description: 'High-bitrate release indexer resolved via Real-Debrid / TorBox.',
      url: 'https://therarbg.to/get-posts/',
      sourceType: AddonSourceFilter.community,
      needsDebrid: true,
      isInstalled: true,
      isEnabled: true,
    ),
  ];

  static final List<FloxExtensionItem> sharedTorrentEngines =
      defaultTorrentEngines();

  static List<FloxExtensionItem> defaultCloudStreamRepos() => [
    FloxExtensionItem(
      id: 'cs-official',
      name: 'CloudStream Official Extensions',
      version: 'master',
      categoryLabel: 'Official Repo • Global Movies, Series & Anime',
      badges: ['CATALOG', 'STREAMS'],
      description:
          'Official CloudStream plugin repository (recloudstream/extensions).',
      url:
          'https://raw.githubusercontent.com/recloudstream/extensions/master/repo.json',
      sourceType: AddonSourceFilter.official,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'cs-megarepo',
      name: 'MegaRepo (Multi-Provider)',
      version: 'builds',
      categoryLabel: 'Community Repo • 4KHDHub, MoviesDrive, CineZone',
      badges: ['STREAMS'],
      description: 'Aggregated CloudStream multi-language streaming providers.',
      url:
          'https://raw.githubusercontent.com/self-similarity/MegaRepo/builds/repo.json',
      sourceType: AddonSourceFilter.community,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'cs-csx',
      name: 'CSX Repository (SaurabhKaperwan)',
      version: 'builds',
      categoryLabel: 'Community Repo • Hindi, English, Anime & Live',
      badges: ['STREAMS', 'REGIONAL'],
      description:
          'Popular Indian & international CloudStream extension repository.',
      url:
          'https://raw.githubusercontent.com/SaurabhKaperwan/CSX/builds/CS.json',
      sourceType: AddonSourceFilter.community,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'cs-eclipsia',
      name: 'Eclipsia Repository',
      version: 'latest',
      categoryLabel: 'Community Repo • HD & 4K Direct Streams',
      badges: ['STREAMS'],
      description: 'Curated CloudStream providers for movies, shows & anime.',
      url: 'https://cs.eclipsia.dpdns.org/repo.json',
      sourceType: AddonSourceFilter.community,
      isInstalled: false,
      isEnabled: false,
    ),
    FloxExtensionItem(
      id: 'cs-indflix',
      name: 'Indflix Repository',
      version: 'main',
      categoryLabel: 'Community Repo • Bollywood & Regional OTT',
      badges: ['STREAMS', 'REGIONAL'],
      description: 'Indian movies, web series & regional streaming extensions.',
      url: 'https://raw.githubusercontent.com/dipender98/Indflix/main/repo.json',
      sourceType: AddonSourceFilter.community,
      isInstalled: false,
      isEnabled: false,
    ),
  ];

  static final List<FloxExtensionItem> sharedCloudStreamRepos =
      defaultCloudStreamRepos();

  static void resetToDefaults() {
    sharedStremioAddons
      ..clear()
      ..addAll(defaultStremioAddons());
    sharedTorrentEngines
      ..clear()
      ..addAll(defaultTorrentEngines());
    sharedCloudStreamRepos
      ..clear()
      ..addAll(defaultCloudStreamRepos());
    notifyChanged();
  }

  static void mergeRestoredList(
    List<FloxExtensionItem> target,
    List<FloxExtensionItem> defaults,
    List<FloxExtensionItem> restored,
  ) {
    final merged = <FloxExtensionItem>[...restored];
    final existingIds = restored.map((e) => e.id).toSet();
    final existingUrls = restored.map((e) => e.url.trim()).toSet();
    for (final def in defaults) {
      if (!existingIds.contains(def.id) && !existingUrls.contains(def.url.trim())) {
        merged.add(def);
      }
    }
    target
      ..clear()
      ..addAll(merged);
  }

  static Future<void> refreshInstalledAndExternalAddons() async {
    if (_isRefreshingManifests) return;
    _isRefreshingManifests = true;
    bool changed = false;
    try {
      final targets = <FloxExtensionItem>[
        ...sharedStremioAddons,
        ...sharedTorrentEngines,
      ].where((item) {
        final u = item.url.trim();
        return (item.isInstalled || item.sourceType == AddonSourceFilter.external) &&
            u.startsWith('http') &&
            u.contains('manifest.json');
      }).toList();

      await Future.wait(
        targets.map((item) async {
          try {
            final res = await FloxIptvIngestionService.resilientGet(
              item.url.trim(),
              timeout: const Duration(seconds: 7),
            );
            if (res.statusCode == 200) {
              final data =
                  jsonDecode(utf8.decode(res.bodyBytes, allowMalformed: true));
              if (data is Map<String, dynamic>) {
                final ver = (data['version'] ?? '').toString().trim();
                final desc = (data['description'] ?? '').toString().trim();
                if (ver.isNotEmpty) {
                  item.version = ver.startsWith('v') ? ver : 'v$ver';
                  changed = true;
                }
                if (desc.isNotEmpty) {
                  item.description = desc;
                  changed = true;
                }
              }
            }
          } catch (_) {}
        }),
      );

      for (final repo in sharedCloudStreamRepos) {
        if ((repo.isInstalled || repo.sourceType == AddonSourceFilter.external) &&
            repo.url.startsWith('http')) {
          try {
            final plugins =
                await FloxQrImportService.fetchCloudStreamPluginsFromRepo(
              repo.url,
            );
            if (plugins.isNotEmpty) {
              repo.pluginNames = plugins;
              changed = true;
            }
          } catch (_) {}
        }
      }

      if (changed) {
        await FloxProfileStorage.saveAddons();
        notifyChanged();
      }
    } finally {
      _isRefreshingManifests = false;
    }
  }

  static List<FloxExtensionItem> get installedStreamAddons {
    final combined = [
      ...sharedStremioAddons,
      ...sharedTorrentEngines,
      ...sharedCloudStreamRepos,
    ];
    final seen = <String>{};
    return combined.where((a) {
      if (!a.isInstalled || !a.isEnabled || !a.url.startsWith('http')) {
        return false;
      }
      if (!a.providesStreams) {
        return false;
      }
      return seen.add(a.url);
    }).toList();
  }

  static List<FloxExtensionItem> get installedSubtitleAddons {
    final combined = [
      ...sharedStremioAddons,
      ...sharedTorrentEngines,
      ...sharedCloudStreamRepos,
    ];
    final seen = <String>{};
    return combined.where((a) {
      if (!a.isInstalled || !a.isEnabled || !a.url.startsWith('http')) {
        return false;
      }
      return a.providesSubtitles && seen.add(a.url);
    }).toList();
  }
}
