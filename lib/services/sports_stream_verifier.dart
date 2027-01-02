import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter/foundation.dart' show ValueNotifier, debugPrint, kIsWeb;
import 'package:http/http.dart' as http;
import '../flox_platform_io.dart' as flox_io;
import 'sports_channel_matcher.dart';

enum SportsProbeStatus { verified, unverified, checkFailed }

class SportsStreamProbeResult {
  final String url;
  final bool isLive;
  final SportsProbeStatus status;
  final String statusReason;
  final int latencyMs;
  final int resolutionRank; // 4 = 4K, 3 = 1080p, 2 = 720p, 1 = SD, 0 = unknown
  final String resolutionLabel; // '4K', '1080p', '720p', 'SD', or ''
  final int bitrateBps;
  final double frameRate;
  final String contentType;
  final DateTime probedAt;

  const SportsStreamProbeResult({
    required this.url,
    required this.isLive,
    this.status = SportsProbeStatus.unverified,
    this.statusReason = '',
    required this.latencyMs,
    required this.resolutionRank,
    required this.resolutionLabel,
    required this.bitrateBps,
    required this.frameRate,
    required this.contentType,
    required this.probedAt,
  });

  bool isExpired(Duration ttl) => DateTime.now().difference(probedAt) > ttl;

  String get bitrateLabel {
    if (bitrateBps <= 0) return '';
    if (bitrateBps >= 1000000) {
      final mbps = bitrateBps / 1000000.0;
      return '${mbps.toStringAsFixed(1)} Mbps';
    }
    final kbps = (bitrateBps / 1000).round();
    return '$kbps kbps';
  }

  SportsStreamProbeResult copyWith({
    bool? isLive,
    SportsProbeStatus? status,
    String? statusReason,
    int? latencyMs,
    int? resolutionRank,
    String? resolutionLabel,
    int? bitrateBps,
    double? frameRate,
    String? contentType,
    DateTime? probedAt,
  }) {
    return SportsStreamProbeResult(
      url: url,
      isLive: isLive ?? this.isLive,
      status: status ?? this.status,
      statusReason: statusReason ?? this.statusReason,
      latencyMs: latencyMs ?? this.latencyMs,
      resolutionRank: resolutionRank ?? this.resolutionRank,
      resolutionLabel: resolutionLabel ?? this.resolutionLabel,
      bitrateBps: bitrateBps ?? this.bitrateBps,
      frameRate: frameRate ?? this.frameRate,
      contentType: contentType ?? this.contentType,
      probedAt: probedAt ?? this.probedAt,
    );
  }
}

class SportsProbeCandidate {
  final String url;
  final Map<String, String> headers;
  final String labelHint;

  const SportsProbeCandidate({
    required this.url,
    this.headers = const {},
    this.labelHint = '',
  });
}

/// On-demand multi-provider health & quality prober for SportsHub candidate
/// channels. Probes up to 5 streams concurrently with a 2.5s timeout, extracts
/// HLS `#EXT-X-STREAM-INF` resolution/bitrate/frame-rate, and caches results
/// for 4 minutes per stream URL.
class SportsStreamVerifier {
  SportsStreamVerifier._();
  static final SportsStreamVerifier instance = SportsStreamVerifier._();

  static const Duration cacheTtl = Duration(minutes: 4);
  static const Duration probeTimeout = Duration(milliseconds: 4000);
  static const int maxConcurrent = 5;
  static const String defaultUserAgent =
      'Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 '
      '(KHTML, like Gecko) Chrome/124.0.0.0 Safari/537.36';

  static final RegExp _resolutionRe =
      RegExp(r'RESOLUTION\s*=\s*(\d+)\s*x\s*(\d+)', caseSensitive: false);
  static final RegExp _bandwidthRe =
      RegExp(r'(?:AVERAGE-)?BANDWIDTH\s*=\s*(\d+)', caseSensitive: false);
  static final RegExp _frameRateRe =
      RegExp(r'FRAME-RATE\s*=\s*([\d.]+)', caseSensitive: false);

  final Map<String, SportsStreamProbeResult> _cache = {};
  final Map<String, Future<SportsStreamProbeResult>> _inFlight = {};
  final Map<String, DateTime> _verifiedFixtures = {};
  final ValueNotifier<int> revision = ValueNotifier<int>(0);

  void markFixtureVerified(String fixtureId, bool hasLive) {
    final key = fixtureId.trim();
    if (key.isEmpty) return;
    if (hasLive) {
      _verifiedFixtures[key] = DateTime.now();
    } else {
      _verifiedFixtures.remove(key);
    }
    revision.value = revision.value + 1;
  }

  bool isFixtureVerified(String fixtureId) {
    final key = fixtureId.trim();
    if (key.isEmpty) return false;
    final at = _verifiedFixtures[key];
    if (at == null) return false;
    if (DateTime.now().difference(at) > cacheTtl) {
      _verifiedFixtures.remove(key);
      return false;
    }
    return true;
  }

  String _normUrl(String raw) => raw.trim();

  SportsStreamProbeResult? getCached(String url) {
    final key = _normUrl(url);
    if (key.isEmpty) return null;
    final entry = _cache[key];
    if (entry == null) return null;
    if (entry.isExpired(cacheTtl)) {
      _cache.remove(key);
      return null;
    }
    return entry;
  }

  bool isUrlVerifiedLive(String url) {
    final cached = getCached(url);
    return cached != null &&
        cached.isLive &&
        cached.status == SportsProbeStatus.verified;
  }

  /// Dynamically upgrades cached stream metadata if ExoPlayer reports a higher
  /// resolution or bitrate once playback starts.
  void recordPlaybackMetadata({
    required String url,
    int? width,
    int? height,
    int? bitrateBps,
  }) {
    final key = _normUrl(url);
    if (key.isEmpty) return;
    final existing = _cache[key];
    final inferred = resolutionFromDimensions(width ?? 0, height ?? 0);
    final newRank = inferred.rank;
    final newLabel = inferred.label;
    final newBitrate = bitrateBps ?? 0;

    if (existing == null) {
      if (newRank <= 0 && newBitrate <= 0) return;
      _cache[key] = SportsStreamProbeResult(
        url: key,
        isLive: true,
        status: SportsProbeStatus.verified,
        statusReason: 'Playback active',
        latencyMs: 0,
        resolutionRank: newRank,
        resolutionLabel: newLabel,
        bitrateBps: newBitrate,
        frameRate: 0,
        contentType: '',
        probedAt: DateTime.now(),
      );
      revision.value = revision.value + 1;
      return;
    }

    final bestRank = newRank > existing.resolutionRank
        ? newRank
        : existing.resolutionRank;
    final bestLabel = newRank > existing.resolutionRank && newLabel.isNotEmpty
        ? newLabel
        : existing.resolutionLabel;
    final bestBitrate =
        newBitrate > existing.bitrateBps ? newBitrate : existing.bitrateBps;

    if (!existing.isLive ||
        bestRank != existing.resolutionRank ||
        bestBitrate != existing.bitrateBps) {
      _cache[key] = existing.copyWith(
        isLive: true,
        status: SportsProbeStatus.verified,
        statusReason: 'Playback active',
        resolutionRank: bestRank,
        resolutionLabel: bestLabel,
        bitrateBps: bestBitrate,
        probedAt: DateTime.now(),
      );
      revision.value = revision.value + 1;
    }
  }

  static ({int rank, String label}) resolutionFromDimensions(
    int width,
    int height,
  ) {
    if (width <= 16 && height <= 9) return (rank: 0, label: '');
    if (width >= 3600 || height >= 2000) return (rank: 4, label: '4K');
    if (width >= 1800 || height >= 1000) return (rank: 3, label: '1080p');
    if (width >= 1200 || height >= 700) return (rank: 2, label: '720p');
    return (rank: 1, label: 'SD');
  }

  static ({int rank, String label}) resolutionFromLabelHint(String hint) {
    final q = SportsChannelMatcher.extractQuality(hint);
    switch (q.rank) {
      case 4:
        return (rank: 4, label: '4K');
      case 3:
        return (rank: 3, label: '1080p');
      case 2:
        return (rank: 2, label: '720p');
      case 1:
        return (rank: 1, label: 'SD');
      default:
        return (rank: 0, label: '');
    }
  }

  /// Parses `#EXT-X-STREAM-INF` tags from an HLS master playlist and returns
  /// the highest-quality variant's resolution, bitrate (bps), and frame rate.
  static ({int rank, String label, int bitrateBps, double frameRate})
      parseHlsMasterPlaylist(String text) {
    if (!text.contains('#EXT-X-STREAM-INF')) {
      return (rank: 0, label: '', bitrateBps: 0, frameRate: 0);
    }
    int bestRank = 0;
    String bestLabel = '';
    int bestBitrate = 0;
    double bestFps = 0;

    final lines = const LineSplitter().convert(text);
    for (final line in lines) {
      if (!line.toUpperCase().contains('#EXT-X-STREAM-INF')) continue;
      int rank = 0;
      String label = '';
      int bitrate = 0;
      double fps = 0;

      final resMatch = _resolutionRe.firstMatch(line);
      if (resMatch != null) {
        final w = int.tryParse(resMatch.group(1) ?? '') ?? 0;
        final h = int.tryParse(resMatch.group(2) ?? '') ?? 0;
        final mapped = resolutionFromDimensions(w, h);
        rank = mapped.rank;
        label = mapped.label;
      }

      final bwMatch = _bandwidthRe.firstMatch(line);
      if (bwMatch != null) {
        bitrate = int.tryParse(bwMatch.group(1) ?? '') ?? 0;
      }

      final fpsMatch = _frameRateRe.firstMatch(line);
      if (fpsMatch != null) {
        fps = double.tryParse(fpsMatch.group(1) ?? '') ?? 0;
      }

      if (rank > bestRank ||
          (rank == bestRank && bitrate > bestBitrate)) {
        bestRank = rank;
        bestLabel = label;
        bestBitrate = bitrate;
        bestFps = fps;
      } else if (bestBitrate == 0 && bitrate > 0) {
        bestBitrate = bitrate;
        if (fps > bestFps) bestFps = fps;
      }
    }

    return (
      rank: bestRank,
      label: bestLabel,
      bitrateBps: bestBitrate,
      frameRate: bestFps,
    );
  }

  /// Probes [candidates] concurrently (max 5 in parallel, 2.5s timeout each)
  /// and returns a map keyed by trimmed stream URL.
  Future<Map<String, SportsStreamProbeResult>> probeCandidates(
    List<SportsProbeCandidate> candidates, {
    bool forceRefresh = false,
  }) async {
    final results = <String, SportsStreamProbeResult>{};
    final toProbe = Queue<SportsProbeCandidate>();
    final seen = <String>{};

    for (final c in candidates) {
      final key = _normUrl(c.url);
      if (key.isEmpty || !seen.add(key)) continue;
      if (!forceRefresh) {
        final cached = getCached(key);
        if (cached != null) {
          results[key] = cached;
          continue;
        }
      }
      toProbe.add(SportsProbeCandidate(
        url: key,
        headers: c.headers,
        labelHint: c.labelHint,
      ));
    }

    if (toProbe.isEmpty) return results;

    final client = flox_io.createFloxHttpClient(connectionTimeout: probeTimeout);
    try {
      final workers = List<Future<void>>.generate(
        toProbe.length < maxConcurrent ? toProbe.length : maxConcurrent,
        (_) async {
          while (toProbe.isNotEmpty) {
            final item = toProbe.removeFirst();
            final res = await _probeSingleWithDedup(client, item);
            results[item.url] = res;
          }
        },
      );
      await Future.wait(workers);
    } finally {
      try {
        client.close();
      } catch (_) {}
    }

    final verifiedCount = results.values
        .where((r) => r.status == SportsProbeStatus.verified)
        .length;
    final failedCount = results.values
        .where((r) => r.status == SportsProbeStatus.checkFailed)
        .length;
    final offlineCount = results.values
        .where((r) => r.status == SportsProbeStatus.unverified && !r.isLive)
        .length;
    debugPrint(
      '[SeekrVerified] probed=${results.length} '
      'verified=$verifiedCount offline=$offlineCount checkFailed=$failedCount',
    );
    revision.value = revision.value + 1;
    return results;
  }

  Future<SportsStreamProbeResult> _probeSingleWithDedup(
    http.Client client,
    SportsProbeCandidate candidate,
  ) {
    final existing = _inFlight[candidate.url];
    if (existing != null) return existing;
    final fut = _probeSingle(client, candidate).whenComplete(() {
      _inFlight.remove(candidate.url);
    });
    _inFlight[candidate.url] = fut;
    return fut;
  }

  Future<SportsStreamProbeResult> _probeSingle(
    http.Client client,
    SportsProbeCandidate candidate,
  ) async {
    final sw = Stopwatch()..start();
    final uri = Uri.tryParse(candidate.url);
    final hintRes = resolutionFromLabelHint(candidate.labelHint);
    if (uri == null ||
        !(uri.scheme.toLowerCase() == 'http' ||
            uri.scheme.toLowerCase() == 'https')) {
      final fail = SportsStreamProbeResult(
        url: candidate.url,
        isLive: false,
        status: SportsProbeStatus.checkFailed,
        statusReason: 'Invalid URL',
        latencyMs: 0,
        resolutionRank: hintRes.rank,
        resolutionLabel: hintRes.label,
        bitrateBps: 0,
        frameRate: 0,
        contentType: '',
        probedAt: DateTime.now(),
      );
      debugPrint('[SeekrVerified] checkFailed (${candidate.url}): Invalid URL');
      _cache[candidate.url] = fail;
      return fail;
    }

    final reqHeaders = <String, String>{
      'User-Agent': defaultUserAgent,
      'Accept': '*/*',
      ...candidate.headers,
    };

    try {
      final lowerUrl = candidate.url.toLowerCase();
      final looksHlsUrl =
          lowerUrl.contains('.m3u8') ||
          lowerUrl.contains('/hls/') ||
          lowerUrl.contains('output=m3u8');

      // Step 1: Try HEAD first unless we clearly need HLS master tags and
      // want to save a round-trip; if HEAD returns 200/206 for non-HLS TS,
      // we can validate immediately, or fall back to Range GET.
      int statusCode = 0;
      String contentType = '';
      bool headWorked = false;

      if (!looksHlsUrl) {
        try {
          final headReq = http.Request('HEAD', uri)
            ..followRedirects = true
            ..maxRedirects = 5;
          headReq.headers.addAll(reqHeaders);
          final headResp = await client.send(headReq).timeout(probeTimeout);
          statusCode = headResp.statusCode;
          contentType =
              (headResp.headers['content-type'] ?? '').toLowerCase();
          try {
            await headResp.stream.drain<void>().timeout(
              const Duration(milliseconds: 300),
            );
          } catch (_) {}
          if (statusCode == 200 || statusCode == 206) {
            final isNonMediaType = contentType.contains('text/html') ||
                contentType.contains('text/plain') ||
                contentType.contains('application/json') ||
                contentType.contains('image/');
            headWorked = !isNonMediaType &&
                (contentType.contains('video/') ||
                    contentType.contains('mpegurl') ||
                    contentType.contains('octet-stream'));
          }
        } catch (_) {
          headWorked = false;
        }
      }

      Uint8List bodyBytes = Uint8List(0);
      if (!headWorked ||
          looksHlsUrl ||
          contentType.contains('mpegurl') ||
          contentType.contains('m3u8')) {
        // Step 2: Lightweight GET with Range: bytes=0-4096 (or up to 32KB for HLS)
        final getReq = http.Request('GET', uri)
          ..followRedirects = true
          ..maxRedirects = 5;
        getReq.headers.addAll(reqHeaders);
        if (!looksHlsUrl) {
          getReq.headers['Range'] = 'bytes=0-4096';
        }
        final getResp = await client.send(getReq).timeout(probeTimeout);
        statusCode = getResp.statusCode;
        contentType = (getResp.headers['content-type'] ?? '').toLowerCase();
        if (statusCode == 200 || statusCode == 206) {
          final maxBytes =
              (looksHlsUrl || contentType.contains('mpegurl')) ? 32768 : 4096;
          bodyBytes = await _readUpToBytes(getResp.stream, maxBytes)
              .timeout(probeTimeout);
        } else {
          try {
            await getResp.stream.drain<void>().timeout(
              const Duration(milliseconds: 250),
            );
          } catch (_) {}
        }
      }

      sw.stop();
      final latencyMs = sw.elapsedMilliseconds;

      final isHttpOk = statusCode == 200 || statusCode == 206;
      if (!isHttpOk) {
        final isOfflineCode = statusCode == 404 ||
            statusCode == 410 ||
            statusCode == 451;
        final status = isOfflineCode
            ? SportsProbeStatus.unverified
            : SportsProbeStatus.checkFailed;
        final reason = 'HTTP $statusCode';
        debugPrint('[SeekrVerified] ${status.name} (${candidate.url}): $reason');
        final fail = SportsStreamProbeResult(
          url: candidate.url,
          isLive: false,
          status: status,
          statusReason: reason,
          latencyMs: latencyMs,
          resolutionRank: hintRes.rank,
          resolutionLabel: hintRes.label,
          bitrateBps: 0,
          frameRate: 0,
          contentType: contentType,
          probedAt: DateTime.now(),
        );
        _cache[candidate.url] = fail;
        return fail;
      }

      String textBody = '';
      if (bodyBytes.isNotEmpty) {
        textBody = utf8.decode(bodyBytes, allowMalformed: true);
      }
      final lowerBody = textBody.toLowerCase();
      final looksOfflineSlateText =
          lowerBody.contains('not on air') ||
          lowerBody.contains('off air') ||
          lowerBody.contains('off-air') ||
          lowerBody.contains('no signal') ||
          lowerBody.contains('stream unavailable') ||
          lowerBody.contains('temporarily unavailable') ||
          lowerBody.contains('channel closed') ||
          lowerBody.contains('channel is offline') ||
          lowerBody.contains('not available right now') ||
          lowerBody.contains('<html') ||
          lowerBody.contains('<!doctype');

      final isHls = textBody.contains('#EXTM3U') ||
          contentType.contains('mpegurl') ||
          contentType.contains('m3u8');
      bool hasUsableHlsEntries = true;
      bool hasOfflineSlateUrl = false;
      if (isHls && textBody.isNotEmpty) {
        final hlsLines = const LineSplitter().convert(textBody);
        int entryLines = 0;
        for (final raw in hlsLines) {
          final t = raw.trim();
          if (t.isEmpty) continue;
          final tl = t.toLowerCase();
          if (tl.startsWith('#ext-x-stream-inf')) {
            entryLines++;
            continue;
          }
          if (t.startsWith('#')) continue;
          if (tl.contains('not_on_air') ||
              tl.contains('not-on-air') ||
              tl.contains('offair') ||
              tl.contains('off_air') ||
              tl.contains('nosignal') ||
              tl.contains('no_signal') ||
              tl.contains('offline') ||
              tl.contains('placeholder') ||
              tl.contains('slate')) {
            hasOfflineSlateUrl = true;
          }
          if (tl.contains('.ts') ||
              tl.contains('.m4s') ||
              tl.contains('.m3u8') ||
              tl.contains('.aac') ||
              tl.contains('.mp4') ||
              tl.startsWith('http://') ||
              tl.startsWith('https://') ||
              tl.startsWith('/')) {
            entryLines++;
          }
        }
        hasUsableHlsEntries = entryLines > 0;
      }

      final isTsSync =
          bodyBytes.isNotEmpty &&
          (bodyBytes[0] == 0x47 ||
              (bodyBytes.length > 188 && bodyBytes[188] == 0x47));
      final isTextErrorContent = contentType.contains('text/html') ||
          contentType.contains('application/json') ||
          contentType.contains('text/plain') ||
          contentType.contains('image/');
      final isMpegTsOrStream =
          !isTextErrorContent &&
          (contentType.contains('video/mp2t') ||
              contentType.contains('application/octet-stream') ||
              contentType.contains('video/') ||
              contentType.contains('audio/') ||
              contentType.isEmpty ||
              isTsSync ||
              (headWorked && statusCode == 200));

      final isLive = !looksOfflineSlateText &&
          !hasOfflineSlateUrl &&
          ((isHls && hasUsableHlsEntries) || (!isHls && isMpegTsOrStream));
      final probeStatus =
          isLive ? SportsProbeStatus.verified : SportsProbeStatus.unverified;
      final statusReason = isLive
          ? '${latencyMs}ms'
          : (looksOfflineSlateText || hasOfflineSlateUrl
              ? 'Offline slate'
              : (isHls ? 'Empty HLS playlist' : 'Non-media response'));

      int resRank = hintRes.rank;
      String resLabel = hintRes.label;
      int bitrateBps = 0;
      double frameRate = 0;

      if (isHls && textBody.isNotEmpty) {
        final parsed = parseHlsMasterPlaylist(textBody);
        if (parsed.rank > 0) {
          resRank = parsed.rank;
          resLabel = parsed.label;
        }
        if (parsed.bitrateBps > 0) {
          bitrateBps = parsed.bitrateBps;
        }
        if (parsed.frameRate > 0) {
          frameRate = parsed.frameRate;
        }
      }

      final result = SportsStreamProbeResult(
        url: candidate.url,
        isLive: isLive,
        status: probeStatus,
        statusReason: statusReason,
        latencyMs: latencyMs,
        resolutionRank: resRank,
        resolutionLabel: resLabel,
        bitrateBps: bitrateBps,
        frameRate: frameRate,
        contentType: contentType,
        probedAt: DateTime.now(),
      );
      _cache[candidate.url] = result;
      return result;
    } catch (e) {
      sw.stop();
      final reason = kIsWeb
          ? 'CORS/network blocked on Web'
          : (e is TimeoutException ? 'Timeout' : 'Network error');
      debugPrint(
        '[SeekrVerified] checkFailed (${candidate.url}): $reason ($e)',
      );
      final fail = SportsStreamProbeResult(
        url: candidate.url,
        isLive: false,
        status: SportsProbeStatus.checkFailed,
        statusReason: reason,
        latencyMs: sw.elapsedMilliseconds,
        resolutionRank: hintRes.rank,
        resolutionLabel: hintRes.label,
        bitrateBps: 0,
        frameRate: 0,
        contentType: '',
        probedAt: DateTime.now(),
      );
      _cache[candidate.url] = fail;
      return fail;
    }
  }

  Future<Uint8List> _readUpToBytes(
    Stream<List<int>> stream,
    int maxBytes,
  ) async {
    final builder = BytesBuilder(copy: false);
    final completer = Completer<Uint8List>();
    late final StreamSubscription<List<int>> sub;
    sub = stream.listen(
      (chunk) {
        final remaining = maxBytes - builder.length;
        if (remaining > 0) {
          if (chunk.length <= remaining) {
            builder.add(chunk);
          } else {
            builder.add(chunk.sublist(0, remaining));
          }
        }
        if (builder.length >= maxBytes && !completer.isCompleted) {
          unawaited(sub.cancel());
          completer.complete(builder.takeBytes());
        }
      },
      onDone: () {
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      onError: (_) {
        if (!completer.isCompleted) {
          completer.complete(builder.takeBytes());
        }
      },
      cancelOnError: true,
    );
    return completer.future;
  }
}
