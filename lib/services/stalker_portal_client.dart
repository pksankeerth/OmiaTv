import 'dart:async';
import 'dart:convert';
import 'package:http/http.dart' as http;
import '../iptv_service.dart'
    show computeSportsClassification, isDummySeparatorChannelName;

/// Result of probing and performing a Stalker Portal STB handshake + profile check.
class StalkerHandshakeResult {
  final bool ok;
  final String resolvedEndpoint;
  final String token;
  final String normalizedMac;
  final int latencyMs;
  final String errorMessage;
  final bool returnedHtml;
  final bool macRejected;
  final bool timedOut;
  final Map<String, dynamic>? profile;

  const StalkerHandshakeResult({
    required this.ok,
    this.resolvedEndpoint = '',
    this.token = '',
    this.normalizedMac = '',
    this.latencyMs = 0,
    this.errorMessage = '',
    this.returnedHtml = false,
    this.macRejected = false,
    this.timedOut = false,
    this.profile,
  });

  factory StalkerHandshakeResult.failure(
    String message, {
    bool returnedHtml = false,
    bool macRejected = false,
    bool timedOut = false,
    int latencyMs = 0,
  }) =>
      StalkerHandshakeResult(
        ok: false,
        errorMessage: message,
        returnedHtml: returnedHtml,
        macRejected: macRejected,
        timedOut: timedOut,
        latencyMs: latencyMs,
      );
}

/// Self-contained Stalker Portal client with:
/// - URL normalization (`/c`, `/c/`, trailing slash stripping)
/// - Ordered PHP API endpoint probing (`.php`, `portal.php`, `server/load.php`,
///   `stalker_portal/server/load.php`, host-level fallbacks)
/// - Strict HTML response rejection (`<!DOCTYPE`, `<html`, `text/html`)
/// - Redirect-preserving HTTP requests (`301`/`302`/`303`/`307`/`308`) with
///   required MAG STB `User-Agent`, `X-User-Agent`, `Cookie`, and `Bearer` token
class StalkerPortalClient {
  StalkerPortalClient._();

  static const String stbUserAgent =
      'Mozilla/5.0 (QtEmbedded; U; Linux; C) AppleWebKit/533.3 '
      '(KHTML, like Gecko) MAG200 stbapp ver: 2 rev: 250 Safari/533.3';

  static const String stbXUserAgent = 'Model: MAG250; Link: WiFi';

  static const int _maxRedirects = 5;

  /// Normalizes a user-entered MAC address to uppercase colon-separated form.
  static String normalizeMac(String raw) {
    final trimmed = raw.trim().replaceAll('-', ':').toUpperCase();
    return trimmed;
  }

  /// Builds required Stalker STB headers including URL-encoded uppercase MAC
  /// cookie and optional `Authorization: Bearer <token>`.
  static Map<String, String> buildHeaders({
    required String mac,
    String token = '',
    String customHeader = '',
  }) {
    final normMac = normalizeMac(mac);
    final encodedMac = Uri.encodeComponent(normMac);
    final headers = <String, String>{
      'User-Agent': stbUserAgent,
      'X-User-Agent': stbXUserAgent,
      'Cookie': 'mac=$encodedMac; stb_lang=en; timezone=UTC',
      'Accept': 'application/json, text/javascript, */*; q=0.01',
      'Connection': 'keep-alive',
    };
    final cleanToken = token.trim();
    if (cleanToken.isNotEmpty) {
      headers['Authorization'] = 'Bearer $cleanToken';
    }
    if (customHeader.trim().isNotEmpty) {
      for (final part in customHeader.split(RegExp(r'[\r\n]+'))) {
        final line = part.trim();
        if (line.isEmpty) continue;
        final colon = line.indexOf(':');
        final eq = line.indexOf('=');
        final split = (colon > 0 && (eq == -1 || colon < eq)) ? colon : eq;
        if (split <= 0) continue;
        final key = line.substring(0, split).trim();
        final val = line.substring(split + 1).trim();
        if (key.isEmpty || val.isEmpty) continue;
        final lk = key.toLowerCase();
        if (lk == 'cookie' ||
            lk == 'user-agent' ||
            lk == 'x-user-agent' ||
            lk == 'authorization') {
          continue;
        }
        headers[key] = val;
      }
    }
    return headers;
  }

  /// Builds a newline-delimited header string safe for `FloxIptvIngestionService`
  /// playback header parsing (never contains `;` delimiters inside lines).
  static String buildPlaybackHeaderString({
    required String mac,
    String token = '',
  }) {
    final encodedMac = Uri.encodeComponent(normalizeMac(mac));
    final lines = <String>[
      'User-Agent: $stbUserAgent',
      'X-User-Agent: $stbXUserAgent',
      'Cookie: mac=$encodedMac',
    ];
    final cleanToken = token.trim();
    if (cleanToken.isNotEmpty) {
      lines.add('Authorization: Bearer $cleanToken');
    }
    return lines.join('\n');
  }

  /// Strips trailing slashes and any `/c` or `/c/` suffix, then produces the
  /// ordered, deduplicated list of candidate PHP endpoints to probe:
  /// 1) `<entered_url>` (if it already ends with `.php`)
  /// 2) `<base>/portal.php`
  /// 3) `<base>/server/load.php`
  /// 4) `<base>/stalker_portal/server/load.php`
  /// 5) `<host>/portal.php`
  /// 6) `<host>/stalker_portal/server/load.php`
  static List<String> buildCandidateEndpoints(String rawUrl) {
    var input = rawUrl.trim();
    if (input.isEmpty) return const [];
    if (!input.contains('://')) {
      input = 'http://$input';
    }
    final parsed = Uri.tryParse(input);
    if (parsed == null || parsed.host.isEmpty) return const [];

    final host = '${parsed.scheme}://${parsed.authority}';
    var cleanPath = parsed.path;
    while (cleanPath.endsWith('/')) {
      cleanPath = cleanPath.substring(0, cleanPath.length - 1);
    }

    final lowerPath = cleanPath.toLowerCase();
    final isPhpPath = lowerPath.endsWith('.php');

    var basePath = cleanPath;
    if (isPhpPath) {
      // Derive base directory by stripping the `.php` filename (and `/server`
      // if pointing directly at `.../server/load.php`).
      final slashIdx = basePath.lastIndexOf('/');
      basePath = slashIdx >= 0 ? basePath.substring(0, slashIdx) : '';
      if (basePath.toLowerCase().endsWith('/server')) {
        basePath = basePath.substring(0, basePath.length - '/server'.length);
      }
    } else if (lowerPath == '/c') {
      basePath = '';
    } else if (lowerPath.endsWith('/c')) {
      basePath = basePath.substring(0, basePath.length - 2);
    }
    while (basePath.endsWith('/')) {
      basePath = basePath.substring(0, basePath.length - 1);
    }

    final base = '$host$basePath';
    final candidates = <String>[];
    final seen = <String>{};

    void addCandidate(String url) {
      final key = url.trim().toLowerCase();
      if (url.trim().isNotEmpty && seen.add(key)) {
        candidates.add(url.trim());
      }
    }

    if (isPhpPath) {
      addCandidate('$host$cleanPath');
    }
    addCandidate('$base/portal.php');
    addCandidate('$base/server/load.php');
    addCandidate('$base/stalker_portal/server/load.php');
    addCandidate('$host/portal.php');
    addCandidate('$host/stalker_portal/server/load.php');

    return candidates;
  }

  /// Appends query parameters cleanly onto a resolved PHP endpoint URL.
  static Uri buildActionUri(
    String endpoint,
    Map<String, String> queryParams,
  ) {
    final base = Uri.parse(endpoint);
    final merged = <String, String>{
      ...base.queryParameters,
      ...queryParams,
    };
    return base.replace(queryParameters: merged);
  }

  /// Returns `true` when [res] appears to be an HTML document rather than API JSON.
  static bool isHtmlResponse(http.Response res) {
    final ct = (res.headers['content-type'] ??
            res.headers['Content-Type'] ??
            '')
        .toLowerCase();
    if (ct.contains('text/html')) return true;

    final bytes = res.bodyBytes;
    if (bytes.isEmpty) return false;
    final sampleLen = bytes.length < 512 ? bytes.length : 512;
    final sample = utf8
        .decode(bytes.sublist(0, sampleLen), allowMalformed: true)
        .trimLeft()
        .toLowerCase();
    return sample.startsWith('<!doctype') ||
        sample.startsWith('<html') ||
        sample.contains('<html') ||
        sample.contains('<!doctype html');
  }

  /// Parses [res] as JSON only if it is not HTML and contains `js` or `token`.
  static Map<String, dynamic>? tryParseStalkerJson(http.Response res) {
    if (isHtmlResponse(res)) return null;
    if (res.bodyBytes.isEmpty) return null;
    final text = utf8.decode(res.bodyBytes, allowMalformed: true).trim();
    if (text.isEmpty) return null;
    try {
      final decoded = jsonDecode(text);
      if (decoded is Map) {
        final map = Map<String, dynamic>.from(decoded);
        if (map.containsKey('js') || map.containsKey('token')) {
          return map;
        }
      }
    } catch (_) {}
    return null;
  }

  /// Performs an HTTP GET following 301/302/303/307/308 redirects manually so
  /// all Stalker cookies, User-Agent, X-User-Agent, and Bearer headers are
  /// preserved across every redirect hop.
  static Future<http.Response> _getWithRedirects(
    Uri initialUri, {
    required Map<String, String> headers,
    Duration timeout = const Duration(seconds: 10),
    http.Client? client,
  }) async {
    final ownsClient = client == null;
    final httpClient = client ?? http.Client();
    try {
      var currentUri = initialUri;
      for (int hop = 0; hop <= _maxRedirects; hop++) {
        final req = http.Request('GET', currentUri)
          ..followRedirects = false
          ..headers.addAll(headers);
        final streamed = await httpClient.send(req).timeout(timeout);
        final res = await http.Response.fromStream(streamed).timeout(timeout);
        final code = res.statusCode;
        final isRedirect = code == 301 ||
            code == 302 ||
            code == 303 ||
            code == 307 ||
            code == 308;
        if (!isRedirect) return res;

        final location =
            (res.headers['location'] ?? res.headers['Location'] ?? '').trim();
        if (location.isEmpty || hop == _maxRedirects) {
          return res;
        }
        currentUri = currentUri.resolve(location);
      }
      throw TimeoutException('Too many redirects from $initialUri');
    } finally {
      if (ownsClient) httpClient.close();
    }
  }

  static String _extractToken(Map<String, dynamic> json) {
    final js = json['js'];
    if (js is Map) {
      final tok = (js['token'] ?? '').toString().trim();
      if (tok.isNotEmpty) return tok;
    }
    return (json['token'] ?? '').toString().trim();
  }

  static bool _isUnauthorizedProfile(Map<String, dynamic> profileJson) {
    final js = profileJson['js'];
    if (js is Map) {
      final status = js['status'];
      final msg = (js['msg'] ?? '').toString().toLowerCase();
      if (status == 0 || status == '0') {
        if (msg.contains('mac') ||
            msg.contains('auth') ||
            msg.contains('block') ||
            msg.contains('deny') ||
            msg.contains('denied') ||
            msg.contains('expire') ||
            msg.contains('unauthorized') ||
            msg.contains('not allowed')) {
          return true;
        }
      }
      if (js['blocked'] == 1 || js['blocked'] == '1') {
        return true;
      }
    }
    return false;
  }

  /// Probes candidate PHP endpoints in order, runs the Stalker handshake and
  /// `get_profile`, and returns the resolved endpoint + Bearer token or a clear
  /// diagnostic error.
  static Future<StalkerHandshakeResult> connectAndHandshake({
    required String rawUrl,
    required String macAddress,
    String customHeader = '',
    Duration timeoutPerEndpoint = const Duration(seconds: 8),
  }) async {
    final normMac = normalizeMac(macAddress);
    if (normMac.isEmpty) {
      return StalkerHandshakeResult.failure(
        'Please enter a valid MAC address.',
      );
    }

    final candidates = buildCandidateEndpoints(rawUrl);
    if (candidates.isEmpty) {
      return StalkerHandshakeResult.failure(
        'Please enter a valid Stalker Portal URL.',
      );
    }

    final sw = Stopwatch()..start();
    final baseHeaders = buildHeaders(
      mac: normMac,
      customHeader: customHeader,
    );

    bool sawHtml = false;
    bool sawUnauthorized = false;
    bool sawTimeout = false;
    bool sawEmpty = false;
    int lastStatusCode = 0;
    String lastErrorDetail = '';

    final client = http.Client();
    try {
      for (final endpoint in candidates) {
        final handshakeUri = buildActionUri(endpoint, const {
          'type': 'stb',
          'action': 'handshake',
          'token': '',
          'JsHttpRequest': '1-xml',
        });

        http.Response res;
        try {
          res = await _getWithRedirects(
            handshakeUri,
            headers: baseHeaders,
            timeout: timeoutPerEndpoint,
            client: client,
          );
        } on TimeoutException {
          sawTimeout = true;
          continue;
        } catch (e) {
          lastErrorDetail = e.toString();
          continue;
        }

        if (res.statusCode == 401 || res.statusCode == 403) {
          sawUnauthorized = true;
          lastStatusCode = res.statusCode;
          continue;
        }
        if (res.statusCode < 200 || res.statusCode >= 300) {
          lastStatusCode = res.statusCode;
          continue;
        }
        if (isHtmlResponse(res)) {
          sawHtml = true;
          continue;
        }
        final trimmed = utf8.decode(res.bodyBytes, allowMalformed: true).trim();
        if (trimmed.isEmpty) {
          sawEmpty = true;
          continue;
        }

        final json = tryParseStalkerJson(res);
        if (json == null) {
          lastErrorDetail = 'Endpoint returned non-Stalker JSON';
          continue;
        }

        final token = _extractToken(json);
        final authedHeaders = buildHeaders(
          mac: normMac,
          token: token,
          customHeader: customHeader,
        );

        Map<String, dynamic>? profileData;
        final profileUri = buildActionUri(endpoint, const {
          'type': 'stb',
          'action': 'get_profile',
          'hd': '1',
          'stb_type': 'MAG250',
          'JsHttpRequest': '1-xml',
        });

        try {
          final profRes = await _getWithRedirects(
            profileUri,
            headers: authedHeaders,
            timeout: timeoutPerEndpoint,
            client: client,
          );
          if (profRes.statusCode == 401 || profRes.statusCode == 403) {
            sw.stop();
            return StalkerHandshakeResult.failure(
              'MAC rejected / unauthorized (HTTP ${profRes.statusCode})',
              macRejected: true,
              latencyMs: sw.elapsedMilliseconds,
            );
          }
          if (profRes.statusCode >= 200 && profRes.statusCode < 300) {
            if (!isHtmlResponse(profRes)) {
              profileData = tryParseStalkerJson(profRes);
              if (profileData != null && _isUnauthorizedProfile(profileData)) {
                sw.stop();
                return StalkerHandshakeResult.failure(
                  'MAC rejected / unauthorized by Stalker Portal',
                  macRejected: true,
                  latencyMs: sw.elapsedMilliseconds,
                );
              }
            }
          }
        } on TimeoutException {
          // Handshake already succeeded; continue with token if profile timed out.
        } catch (_) {}

        sw.stop();
        return StalkerHandshakeResult(
          ok: true,
          resolvedEndpoint: endpoint,
          token: token,
          normalizedMac: normMac,
          latencyMs: sw.elapsedMilliseconds,
          profile: profileData,
        );
      }
    } finally {
      client.close();
    }

    sw.stop();
    if (sawUnauthorized) {
      return StalkerHandshakeResult.failure(
        'MAC rejected / unauthorized (HTTP ${lastStatusCode > 0 ? lastStatusCode : 403})',
        macRejected: true,
        latencyMs: sw.elapsedMilliseconds,
      );
    }
    if (sawHtml) {
      return StalkerHandshakeResult.failure(
        'Server returned HTML instead of Stalker API JSON',
        returnedHtml: true,
        latencyMs: sw.elapsedMilliseconds,
      );
    }
    if (sawTimeout) {
      return StalkerHandshakeResult.failure(
        'Connection timed out',
        timedOut: true,
        latencyMs: sw.elapsedMilliseconds,
      );
    }
    if (sawEmpty) {
      return StalkerHandshakeResult.failure(
        'Server returned an empty response',
        latencyMs: sw.elapsedMilliseconds,
      );
    }
    if (lastStatusCode > 0) {
      return StalkerHandshakeResult.failure(
        'Stalker Portal returned HTTP $lastStatusCode',
        latencyMs: sw.elapsedMilliseconds,
      );
    }
    return StalkerHandshakeResult.failure(
      lastErrorDetail.isNotEmpty
          ? lastErrorDetail
          : 'Could not reach Stalker Portal API endpoint',
      latencyMs: sw.elapsedMilliseconds,
    );
  }

  /// Strips leading Stalker `ffmpeg ` / `ffrt ` / `auto ` wrappers from channel `cmd`.
  static String cleanStreamCmd(String rawCmd) {
    var cmd = rawCmd.trim();
    for (final prefix in const ['ffmpeg ', 'ffrt ', 'ffrt2 ', 'ffrt3 ', 'auto ']) {
      if (cmd.toLowerCase().startsWith(prefix)) {
        cmd = cmd.substring(prefix.length).trim();
      }
    }
    return cmd;
  }

  /// Fetches genres + live channel list using the authenticated Bearer token
  /// and converts them into SQLite `live_channels` rows.
  static Future<({
    List<Map<String, Object?>> rows,
    String? error,
  })> fetchLiveChannelRows({
    required StalkerHandshakeResult handshake,
    required String sourceLabel,
    String customHeader = '',
    int startOrder = 0,
    Duration timeout = const Duration(seconds: 30),
  }) async {
    if (!handshake.ok || handshake.resolvedEndpoint.isEmpty) {
      return (
        rows: const <Map<String, Object?>>[],
        error: handshake.errorMessage.isNotEmpty
            ? handshake.errorMessage
            : 'Stalker handshake failed',
      );
    }

    final headers = buildHeaders(
      mac: handshake.normalizedMac,
      token: handshake.token,
      customHeader: customHeader,
    );
    final playbackHeader = buildPlaybackHeaderString(
      mac: handshake.normalizedMac,
      token: handshake.token,
    );

    final client = http.Client();
    try {
      // 1. Load genre map (best-effort)
      final genreMap = <String, String>{};
      try {
        final genreUri = buildActionUri(handshake.resolvedEndpoint, const {
          'type': 'itv',
          'action': 'get_genres',
          'JsHttpRequest': '1-xml',
        });
        final gRes = await _getWithRedirects(
          genreUri,
          headers: headers,
          timeout: const Duration(seconds: 12),
          client: client,
        );
        final gJson = tryParseStalkerJson(gRes);
        final rawGenres = gJson?['js'];
        if (rawGenres is List) {
          for (final g in rawGenres) {
            if (g is Map) {
              final gid = (g['id'] ?? '').toString().trim();
              final gtitle = (g['title'] ?? '').toString().trim();
              if (gid.isNotEmpty && gtitle.isNotEmpty) {
                genreMap[gid] = gtitle;
              }
            }
          }
        }
      } catch (_) {}

      // 2. Load all live channels (`get_all_channels`).
      final allUri = buildActionUri(handshake.resolvedEndpoint, const {
        'type': 'itv',
        'action': 'get_all_channels',
        'JsHttpRequest': '1-xml',
      });

      final res = await _getWithRedirects(
        allUri,
        headers: headers,
        timeout: timeout,
        client: client,
      );
      if (res.statusCode == 401 || res.statusCode == 403) {
        return (
          rows: const <Map<String, Object?>>[],
          error: 'MAC rejected / unauthorized (HTTP ${res.statusCode})',
        );
      }
      if (res.statusCode < 200 || res.statusCode >= 300) {
        return (
          rows: const <Map<String, Object?>>[],
          error: 'Stalker API returned HTTP ${res.statusCode}',
        );
      }
      if (isHtmlResponse(res)) {
        return (
          rows: const <Map<String, Object?>>[],
          error: 'Server returned HTML instead of Stalker API JSON',
        );
      }
      final json = tryParseStalkerJson(res);
      final js = json?['js'];
      List<dynamic> list = const [];
      if (js is Map && js['data'] is List) {
        list = js['data'] as List;
      } else if (js is List) {
        list = js;
      }

      final rows = <Map<String, Object?>>[];
      for (int i = 0; i < list.length; i++) {
        final item = list[i];
        if (item is! Map) continue;
        final id = (item['id'] ?? '').toString().trim();
        final name = (item['name'] ?? '').toString().trim();
        if (id.isEmpty || isDummySeparatorChannelName(name)) continue;

        final rawCmd = (item['cmd'] ?? '').toString();
        final streamUrl = cleanStreamCmd(rawCmd);
        if (streamUrl.isEmpty) continue;

        final genreId = (item['tv_genre_id'] ?? '').toString().trim();
        final group = genreMap[genreId] ?? 'Live TV';
        final logo = (item['logo'] ?? '').toString().trim();
        final numVal =
            int.tryParse((item['number'] ?? '').toString()) ?? (startOrder + i + 1);
        final lowerName = name.toLowerCase();
        final lowerGroup = group.toLowerCase();
        final restricted = lowerName.contains('adult') ||
            lowerName.contains('xxx') ||
            lowerGroup.contains('adult') ||
            lowerGroup.contains('xxx') ||
            item['censored'] == 1 ||
            item['censored'] == '1';
        final cls = computeSportsClassification(name, group);

        rows.add({
          'id': 'stk-$sourceLabel-live-$id',
          'num': numVal,
          'name': name,
          'name_lower': lowerName,
          'group_name': group,
          'group_lower': lowerGroup,
          'source_name': sourceLabel,
          'logo': logo,
          'stream_url': streamUrl,
          'epg_channel_id': (item['xmltv_id'] ?? '').toString().trim(),
          'xtream_base_url': '',
          'xtream_user': '',
          'xtream_pass': '',
          'xtream_stream_id': id,
          'custom_header': playbackHeader,
          'is_restricted': restricted ? 1 : 0,
          'sort_index': startOrder + i,
          'region_tag': cls.regionTag,
          'sports_tags': cls.sportsTags,
          'tv_archive':
              (int.tryParse((item['enable_tv_archive'] ?? '0').toString()) ?? 0) > 0
                  ? 1
                  : 0,
          'tv_archive_duration':
              int.tryParse((item['tv_archive_duration'] ?? '0').toString()) ?? 0,
        });
      }

      return (rows: rows, error: null);
    } on TimeoutException {
      return (
        rows: const <Map<String, Object?>>[],
        error: 'Connection timed out fetching Stalker channels',
      );
    } catch (e) {
      return (
        rows: const <Map<String, Object?>>[],
        error: e.toString(),
      );
    } finally {
      client.close();
    }
  }
}
