import 'package:flutter/foundation.dart' show ValueNotifier;
import '../iptv_ingestion.dart';

enum DefaultPlayerMode {
  floxBuiltIn,
  askEveryTime,
  mpv,
  vlc,
  mxPlayer,
  justPlayer,
}

enum ProgressSourceMode {
  smart,
  thisDevice,
  trakt,
  simkl,
}

enum IptvSourceLoginType {
  fromUrl,
  fromFile,
  xtreamLogin,
  stalkerLogin,
  m3u8Login,
}

class IptvPlaylistSource {
  final String id;
  final IptvSourceLoginType loginType;
  final String name;
  final String serverOrUrl;
  final String username;
  final String password;
  final String macAddress;
  final String customHeader;
  final String epgUrl;
  bool isEnabled;
  String expirationDate;
  String scopeLabel;
  String lastUpdatedAt;
  int movieCount;
  int seriesCount;
  int tvCount;
  int programCount;
  int lastLatencyMs;
  String serverStatus;
  String lastError;
  bool initialSyncCompleted;
  String lastFullSyncAt;

  IptvPlaylistSource({
    required this.id,
    required this.loginType,
    required this.name,
    required this.serverOrUrl,
    this.username = '',
    this.password = '',
    this.macAddress = '',
    this.customHeader = '',
    this.epgUrl = '',
    this.isEnabled = true,
    this.expirationDate = 'N/A',
    this.scopeLabel = 'TV | VOD favorites',
    this.lastUpdatedAt = '',
    this.movieCount = 0,
    this.seriesCount = 0,
    this.tvCount = 0,
    this.programCount = 0,
    this.lastLatencyMs = 0,
    this.serverStatus = 'Standby',
    this.lastError = '',
    this.initialSyncCompleted = false,
    this.lastFullSyncAt = '',
  });

  IptvPlaylistSource copyWith({
    String? name,
    String? serverOrUrl,
    String? username,
    String? password,
    String? macAddress,
    String? customHeader,
    String? epgUrl,
    bool? isEnabled,
    String? expirationDate,
    String? scopeLabel,
    bool? initialSyncCompleted,
    String? lastFullSyncAt,
  }) {
    return IptvPlaylistSource(
      id: id,
      loginType: loginType,
      name: name ?? this.name,
      serverOrUrl: serverOrUrl ?? this.serverOrUrl,
      username: username ?? this.username,
      password: password ?? this.password,
      macAddress: macAddress ?? this.macAddress,
      customHeader: customHeader ?? this.customHeader,
      epgUrl: epgUrl ?? this.epgUrl,
      isEnabled: isEnabled ?? this.isEnabled,
      expirationDate: expirationDate ?? this.expirationDate,
      scopeLabel: scopeLabel ?? this.scopeLabel,
      lastUpdatedAt: lastUpdatedAt,
      movieCount: movieCount,
      seriesCount: seriesCount,
      tvCount: tvCount,
      programCount: programCount,
      lastLatencyMs: lastLatencyMs,
      serverStatus: serverStatus,
      lastError: lastError,
      initialSyncCompleted: initialSyncCompleted ?? this.initialSyncCompleted,
      lastFullSyncAt: lastFullSyncAt ?? this.lastFullSyncAt,
    );
  }

  String get loginTypeLabel {
    switch (loginType) {
      case IptvSourceLoginType.fromUrl:
        return 'M3U URL';
      case IptvSourceLoginType.fromFile:
        return 'Local File';
      case IptvSourceLoginType.xtreamLogin:
        return 'Xtream Codes';
      case IptvSourceLoginType.stalkerLogin:
        return 'Stalker Portal';
      case IptvSourceLoginType.m3u8Login:
        return 'Direct M3U8';
    }
  }

  String get resolvedPlaybackUrl {
    final base = serverOrUrl.trim();
    if (loginType == IptvSourceLoginType.xtreamLogin &&
        base.isNotEmpty &&
        (username.trim().isNotEmpty || base.toLowerCase().contains('username='))) {
      final sanitized = FloxIptvIngestionService.sanitizeXtreamInputs(
        serverUrl: base,
        username: username,
        password: password,
      );
      final cleanBase = sanitized.serverUrl;
      final u = Uri.encodeComponent(sanitized.username);
      final p = Uri.encodeComponent(sanitized.password);
      final ext = FloxIptvIngestionService.effectiveXtreamLiveExtension;
      return '$cleanBase/get.php?username=$u&password=$p&type=m3u_plus&output=$ext';
    }
    return base;
  }

  String get resolvedEpgUrl {
    if (epgUrl.trim().isNotEmpty) return epgUrl.trim();
    final base = serverOrUrl.trim();
    if (loginType == IptvSourceLoginType.xtreamLogin &&
        base.isNotEmpty &&
        (username.trim().isNotEmpty || base.toLowerCase().contains('username='))) {
      final sanitized = FloxIptvIngestionService.sanitizeXtreamInputs(
        serverUrl: base,
        username: username,
        password: password,
      );
      final cleanBase = sanitized.serverUrl;
      final u = Uri.encodeComponent(sanitized.username);
      final p = Uri.encodeComponent(sanitized.password);
      return '$cleanBase/xmltv.php?username=$u&password=$p';
    }
    return '';
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'loginType': loginType.name,
        'name': name,
        'serverOrUrl': serverOrUrl,
        'username': username,
        'password': password,
        'macAddress': macAddress,
        'customHeader': customHeader,
        'epgUrl': epgUrl,
        'isEnabled': isEnabled,
        'expirationDate': expirationDate,
        'scopeLabel': scopeLabel,
        'lastUpdatedAt': lastUpdatedAt,
        'movieCount': movieCount,
        'seriesCount': seriesCount,
        'tvCount': tvCount,
        'programCount': programCount,
        'lastLatencyMs': lastLatencyMs,
        'serverStatus': serverStatus,
        'lastError': lastError,
        'initialSyncCompleted': initialSyncCompleted,
        'lastFullSyncAt': lastFullSyncAt,
      };

  factory IptvPlaylistSource.fromJson(Map<String, dynamic> m) {
    final typeName = (m['loginType'] ?? 'fromUrl').toString();
    final parsedType = IptvSourceLoginType.values.firstWhere(
      (e) => e.name == typeName,
      orElse: () => IptvSourceLoginType.fromUrl,
    );
    final rawLastUpdatedAt = (m['lastUpdatedAt'] ?? '').toString();
    final parsedMovieCount = (m['movieCount'] as num?)?.toInt() ?? 0;
    final parsedSeriesCount = (m['seriesCount'] as num?)?.toInt() ?? 0;
    final parsedTvCount = (m['tvCount'] as num?)?.toInt() ?? 0;
    final rawLastFullSyncAt = (m['lastFullSyncAt'] ?? '').toString();
    final inferredCompleted = m.containsKey('initialSyncCompleted')
        ? m['initialSyncCompleted'] == true
        : (rawLastUpdatedAt.trim().isNotEmpty ||
            parsedTvCount > 0 ||
            parsedMovieCount > 0 ||
            parsedSeriesCount > 0);
    return IptvPlaylistSource(
      id: (m['id'] ?? '').toString(),
      loginType: parsedType,
      name: (m['name'] ?? 'IPTV Playlist').toString(),
      serverOrUrl: (m['serverOrUrl'] ?? '').toString(),
      username: (m['username'] ?? '').toString(),
      password: (m['password'] ?? '').toString(),
      macAddress: (m['macAddress'] ?? '').toString(),
      customHeader: (m['customHeader'] ?? '').toString(),
      epgUrl: (m['epgUrl'] ?? '').toString(),
      isEnabled: m['isEnabled'] != false,
      expirationDate: (m['expirationDate'] ?? 'N/A').toString(),
      scopeLabel: (m['scopeLabel'] ?? 'TV | VOD favorites').toString(),
      lastUpdatedAt: rawLastUpdatedAt,
      movieCount: parsedMovieCount,
      seriesCount: parsedSeriesCount,
      tvCount: parsedTvCount,
      programCount: (m['programCount'] as num?)?.toInt() ?? 0,
      lastLatencyMs: (m['lastLatencyMs'] as int?) ?? 0,
      serverStatus: (m['serverStatus'] ?? 'Standby').toString(),
      lastError: (m['lastError'] ?? '').toString(),
      initialSyncCompleted: inferredCompleted,
      lastFullSyncAt:
          rawLastFullSyncAt.trim().isNotEmpty ? rawLastFullSyncAt : rawLastUpdatedAt,
    );
  }
}

class ServiceConnectionItem {
  final String id;
  final String badgeCode;
  final String name;
  final String subtitle;
  final String apiHint;
  final String helpUrl;

  String apiKey;
  String serverUrl;
  String username;
  String password;
  String macAddress;
  bool isConnected;
  String statusText;

  ServiceConnectionItem({
    required this.id,
    required this.badgeCode,
    required this.name,
    required this.subtitle,
    required this.apiHint,
    required this.helpUrl,
    this.apiKey = '',
    this.serverUrl = '',
    this.username = '',
    this.password = '',
    this.macAddress = '',
    this.isConnected = false,
    this.statusText = 'Not connected',
  });
}

class FloxSettingsStore {
  static DefaultPlayerMode defaultPlayer = DefaultPlayerMode.floxBuiltIn;
  static bool hardwareDecoding = true;

  // FLOX Account & QR Device Link state
  static final ValueNotifier<int> syncRevision = ValueNotifier<int>(0);
  static String linkedAccountEmail = '';
  static String linkedDeviceLabel = 'Fire TV (AFTKA)';
  static String lastSyncedAt = '';
  static String lastSyncUpdatedAt = '';
  static String profilePairingKey = 'FLX-419';
  static String webConfiguratorBaseUrl = 'https://flox-config.vercel.app';
  static String webCorsProxyUrl = '';

  static void notifySyncChanged() {
    syncRevision.value++;
  }

  // IPTV Playlists & Preferences
  static final List<IptvPlaylistSource> iptvSources = [];
  static String iptvChannelListMode = 'All channels';
  static String iptvStartupChannel = 'Off';
  static bool iptvChannelPreview = true;
  static bool iptvContinueWatching = true;
  static String iptvAppearanceMode = 'Spotlight Guide';
  static String iptvPlayerGuideStyle = 'Classic';
  static String iptvAutoRefresh = 'Every 24 hours';

  // Tracking & Scrobbling state
  static bool scrobbleTrakt = true;
  static bool scrobbleSimkl = true;
  static bool scrobbleMdbList = true;
  static ProgressSourceMode progressSource = ProgressSourceMode.smart;
  static bool tickThisDevice = true;
  static bool tickTrakt = true;
  static bool tickSimkl = true;
  static bool tickMdbList = true;
  static bool hideWatchedTitles = false;

  // Metadata & Rich Details state
  static String tmdbApiKey = '';
  static String geminiApiKey = '';
  static String metadataProvider = 'Cinemeta + TMDB Enriched';
  static String watchRegion = 'IN';
  static bool fetchClearLogos = true;
  static bool fetchCastPortraits = true;

  static final List<ServiceConnectionItem> connections = [
    ServiceConnectionItem(
      id: 'real_debrid',
      badgeCode: 'RD',
      name: 'Real-Debrid',
      subtitle: 'Instant cached torrent & hoster streaming',
      apiHint: 'Private API Token',
      helpUrl: 'https://real-debrid.com/apitoken',
    ),
    ServiceConnectionItem(
      id: 'torbox',
      badgeCode: 'TB',
      name: 'TorBox',
      subtitle: 'Cloud debrid & Usenet instant streams',
      apiHint: 'TorBox API Key',
      helpUrl: 'https://torbox.app/settings',
    ),
    ServiceConnectionItem(
      id: 'alldebrid',
      badgeCode: 'AD',
      name: 'AllDebrid',
      subtitle: 'Multi-hoster & cached magnet resolver',
      apiHint: 'AllDebrid API Key',
      helpUrl: 'https://alldebrid.com/apikeys',
    ),
    ServiceConnectionItem(
      id: 'premiumize',
      badgeCode: 'PM',
      name: 'Premiumize',
      subtitle: 'Cloud debrid, cached torrents & NZB streaming',
      apiHint: 'Premiumize API Key',
      helpUrl: 'https://www.premiumize.me/account',
    ),
    ServiceConnectionItem(
      id: 'easynews',
      badgeCode: 'EN',
      name: 'EasyNews',
      subtitle: 'Direct Usenet HTTP streaming & search',
      apiHint: 'EasyNews Username / Password',
      helpUrl: 'https://members.easynews.com',
    ),
    ServiceConnectionItem(
      id: 'trakt',
      badgeCode: 'TR',
      name: 'Trakt',
      subtitle: 'Watch history, scrobbling & lists sync',
      apiHint: 'Trakt Client / Access Token',
      helpUrl: 'https://trakt.tv/oauth/applications',
    ),
    ServiceConnectionItem(
      id: 'simkl',
      badgeCode: 'SI',
      name: 'Simkl',
      subtitle: 'Movies, TV & anime watch-history sync',
      apiHint: 'Simkl Access Token / API Key',
      helpUrl: 'https://simkl.com/settings/developer/',
    ),
    ServiceConnectionItem(
      id: 'mdblist',
      badgeCode: 'MD',
      name: 'MDBList',
      subtitle: 'Browse custom lists inside Discover & details',
      apiHint: 'MDBList API Key',
      helpUrl: 'https://mdblist.com/preferences',
    ),
    ServiceConnectionItem(
      id: 'emby',
      badgeCode: 'EM',
      name: 'Emby',
      subtitle: 'Emby Media Server (Movies & Series)',
      apiHint: 'Emby API Key / Token',
      helpUrl: '',
    ),
    ServiceConnectionItem(
      id: 'jellyfin',
      badgeCode: 'JF',
      name: 'Jellyfin',
      subtitle: 'Jellyfin Open Media Server (Movies & Series)',
      apiHint: 'Jellyfin API Key / Token',
      helpUrl: '',
    ),
    ServiceConnectionItem(
      id: 'sillo',
      badgeCode: 'SL',
      name: 'Sillo',
      subtitle: 'Sillo Media Library & Remote Vault',
      apiHint: 'Sillo Access Token',
      helpUrl: '',
    ),
    ServiceConnectionItem(
      id: 'jellyfin_emby_plex',
      badgeCode: 'MS',
      name: 'Jellyfin / Emby / Plex',
      subtitle: 'Shared personal self-hosted media server',
      apiHint: 'Server API Key / Token',
      helpUrl: '',
    ),
    ServiceConnectionItem(
      id: 'jackett_prowlarr',
      badgeCode: 'PR',
      name: 'Prowlarr / Jackett',
      subtitle: 'Custom torrent indexer aggregator',
      apiHint: 'Indexer API Key',
      helpUrl: '',
    ),
    ServiceConnectionItem(
      id: 'webdav',
      badgeCode: 'WD',
      name: 'WebDAV Storage',
      subtitle: 'Remote cloud & NAS media mounts',
      apiHint: 'WebDAV Credentials / Token',
      helpUrl: '',
    ),
    ServiceConnectionItem(
      id: 'iptv',
      badgeCode: 'TV',
      name: 'IPTV / Xtream Codes',
      subtitle: 'M3U, File, Xtream, Stalker & M3U8 portals',
      apiHint: 'Playlist Credentials',
      helpUrl: '',
    ),
  ];

  static void syncIptvConnectionSummary() {
    final iptvConn = connectionById('iptv');
    if (iptvSources.isEmpty) {
      if (iptvConn.serverUrl.isEmpty) {
        iptvConn.isConnected = false;
        iptvConn.statusText = 'Not connected';
      }
      return;
    }
    final primary = iptvSources.firstWhere(
      (s) => s.isEnabled && s.serverOrUrl.trim().isNotEmpty,
      orElse: () => iptvSources.first,
    );
    iptvConn.serverUrl = primary.resolvedPlaybackUrl;
    iptvConn.username = primary.username;
    iptvConn.password = primary.password;
    iptvConn.macAddress = primary.macAddress;
    iptvConn.isConnected = true;
    iptvConn.statusText = iptvSources.length == 1
        ? 'Connected (${primary.name})'
        : 'Connected (${iptvSources.length} profiles)';
    FloxIptvIngestionStore.hydrateFromSources(iptvSources);
  }

  static ServiceConnectionItem connectionById(String id) {
    return connections.firstWhere(
      (c) => c.id == id,
      orElse: () => ServiceConnectionItem(
        id: id,
        badgeCode: id.substring(0, 2).toUpperCase(),
        name: id,
        subtitle: '',
        apiHint: 'API Key',
        helpUrl: '',
      ),
    );
  }

  static const Set<String> debridConnectionIds = {
    'real_debrid',
    'torbox',
    'alldebrid',
    'premiumize',
  };

  static List<ServiceConnectionItem> get configuredDebridConnections =>
      connections
          .where(
            (c) =>
                debridConnectionIds.contains(c.id) &&
                c.apiKey.trim().isNotEmpty,
          )
          .toList();

  static ServiceConnectionItem? get activeDebrid {
    for (final c in connections) {
      if (c.isConnected &&
          debridConnectionIds.contains(c.id) &&
          c.apiKey.trim().isNotEmpty) {
        return c;
      }
    }
    for (final c in connections) {
      if (debridConnectionIds.contains(c.id) && c.apiKey.trim().isNotEmpty) {
        return c;
      }
    }
    return null;
  }
}
