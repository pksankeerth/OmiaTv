import 'dart:async';
import 'dart:ui' as ui;
import 'package:flutter/foundation.dart'
    show ChangeNotifier, TargetPlatform, defaultTargetPlatform, kIsWeb;
import 'package:flutter/painting.dart';
import 'package:http/http.dart' as http;
import '../flox_media_engine.dart';

/// A single WebVTT thumbnail sprite cue (`#xywh=x,y,w,h` or full image).
class SeekSpriteCue {
  final Duration start;
  final Duration end;
  final String imageUrl;
  final Rect? cropRect;

  const SeekSpriteCue({
    required this.start,
    required this.end,
    required this.imageUrl,
    this.cropRect,
  });
}

/// Resolved thumbnail frame ready for rendering in [SeekPreviewCard].
class SeekThumbnailFrame {
  final ui.Image? spriteImage;
  final Rect? spriteCropRect;
  final List<int>? frameBytes;

  const SeekThumbnailFrame.sprite({
    required ui.Image image,
    required Rect cropRect,
  }) : spriteImage = image,
       spriteCropRect = cropRect,
       frameBytes = null;

  const SeekThumbnailFrame.bytes(List<int> bytes)
    : spriteImage = null,
      spriteCropRect = null,
      frameBytes = bytes;

  bool get hasSprite => spriteImage != null && spriteCropRect != null;
  bool get hasBytes => frameBytes != null && frameBytes!.isNotEmpty;
  bool get isEmpty => !hasSprite && !hasBytes;
}

/// Two-tier thumbnail provider for the VOD seek preview card:
/// - Tier 1: WebVTT thumbnail sprite track (`.vtt` + `#xywh=`) with bounded
///   in-memory `ui.Image` sprite sheet cache (zero video decoding overhead).
/// - Tier 2: Throttled (~500 ms debounced, single in-flight, cancellable)
///   native frame extraction on Android / Fire TV for direct VOD streams.
/// - Web & Live TV guard: never stalls or blocks active playback.
class SeekThumbnailController extends ChangeNotifier {
  static const int _maxSpriteCacheEntries = 8;
  static const int _maxFrameCacheEntries = 14;
  static const Duration _tier2Debounce = Duration(milliseconds: 500);

  String _streamUrl = '';
  Map<String, String> _headers = const {};
  bool _isLive = false;
  int _streamGeneration = 0;

  List<SeekSpriteCue> _cues = const [];
  final Map<String, ui.Image> _spriteCache = <String, ui.Image>{};
  final Set<String> _inFlightSprites = <String>{};

  final Map<int, List<int>> _tier2FrameCache = <int, List<int>>{};
  Timer? _tier2DebounceTimer;
  int _tier2RequestSeq = 0;
  Duration? _lastRequestedPos;

  bool get hasVttTrack => _cues.isNotEmpty;

  @override
  void dispose() {
    cancelPending();
    _clearCaches();
    super.dispose();
  }

  void _clearCaches() {
    for (final img in _spriteCache.values) {
      try {
        img.dispose();
      } catch (_) {}
    }
    _spriteCache.clear();
    _inFlightSprites.clear();
    _tier2FrameCache.clear();
  }

  void cancelPending() {
    _tier2DebounceTimer?.cancel();
    _tier2DebounceTimer = null;
    _tier2RequestSeq++;
    _lastRequestedPos = null;
  }

  /// Prepares thumbnail discovery for a newly opened stream.
  Future<void> prepareForStream({
    required String streamUrl,
    Map<String, String> headers = const {},
    required bool isLive,
    String? explicitVttUrl,
  }) async {
    final cleanUrl = streamUrl.trim();
    if (_streamUrl == cleanUrl && _isLive == isLive && explicitVttUrl == null) {
      return;
    }

    _streamGeneration++;
    final gen = _streamGeneration;
    cancelPending();
    _clearCaches();
    _streamUrl = cleanUrl;
    _headers = Map<String, String>.from(headers);
    _isLive = isLive;
    _cues = const [];

    if (cleanUrl.isEmpty || isLive) {
      notifyListeners();
      return;
    }

    final vttUrl = explicitVttUrl?.trim().isNotEmpty == true
        ? explicitVttUrl!.trim()
        : await _discoverVttUrl(cleanUrl, _headers);

    if (gen != _streamGeneration || vttUrl == null || vttUrl.isEmpty) {
      return;
    }

    final cues = await _fetchAndParseVtt(vttUrl, _headers);
    if (gen != _streamGeneration || cues.isEmpty) return;

    _cues = cues;
    notifyListeners();
  }

  /// Returns a cached Tier 1 sprite tile or Tier 2 frame immediately if ready,
  /// and schedules background loading / debounced extraction if needed.
  SeekThumbnailFrame? requestFrame(Duration position) {
    if (_streamUrl.isEmpty || _isLive) return null;
    final clamped = position < Duration.zero ? Duration.zero : position;

    // Tier 1: WebVTT sprite track
    if (_cues.isNotEmpty) {
      final cue = findCue(_cues, clamped);
      if (cue == null) return null;

      final cachedSprite = _spriteCache[cue.imageUrl];
      if (cachedSprite != null) {
        final rect =
            cue.cropRect ??
            Rect.fromLTWH(
              0,
              0,
              cachedSprite.width.toDouble(),
              cachedSprite.height.toDouble(),
            );
        return SeekThumbnailFrame.sprite(image: cachedSprite, cropRect: rect);
      }

      _loadSpriteSheet(cue.imageUrl, _streamGeneration);
      return null;
    }

    // Tier 2: Android / Fire TV debounced native frame extraction (VOD only)
    if (!_isTier2Eligible) return null;

    final bucket = clamped.inSeconds ~/ 2;
    final cachedBytes = _tier2FrameCache[bucket];
    if (cachedBytes != null) {
      return SeekThumbnailFrame.bytes(cachedBytes);
    }

    if (_lastRequestedPos == null ||
        (_lastRequestedPos! - clamped).abs() >= const Duration(seconds: 1)) {
      _scheduleTier2Extraction(clamped, bucket, _streamGeneration);
    }
    return null;
  }

  bool get _isTier2Eligible {
    if (kIsWeb || _isLive) return false;
    if (defaultTargetPlatform != TargetPlatform.android) return false;
    final lower = _streamUrl.toLowerCase();
    if (lower.isEmpty) return false;
    if (lower.contains('.m3u8') || lower.contains('.mpd')) return false;
    return lower.startsWith('http://') ||
        lower.startsWith('https://') ||
        lower.startsWith('file://') ||
        lower.startsWith('content://');
  }

  void _scheduleTier2Extraction(Duration target, int bucket, int gen) {
    _lastRequestedPos = target;
    _tier2DebounceTimer?.cancel();
    final seq = ++_tier2RequestSeq;
    _tier2DebounceTimer = Timer(_tier2Debounce, () async {
      if (gen != _streamGeneration || seq != _tier2RequestSeq) return;
      final bytes = await FloxPlayerService.instance.extractPreviewFrame(
        url: _streamUrl,
        position: target,
        headers: _headers,
        requestId: seq,
      );
      if (gen != _streamGeneration || seq != _tier2RequestSeq) return;
      if (bytes == null || bytes.isEmpty) return;

      if (_tier2FrameCache.length >= _maxFrameCacheEntries) {
        _tier2FrameCache.remove(_tier2FrameCache.keys.first);
      }
      _tier2FrameCache[bucket] = bytes;
      notifyListeners();
    });
  }

  Future<void> _loadSpriteSheet(String imageUrl, int gen) async {
    if (_inFlightSprites.contains(imageUrl)) return;
    _inFlightSprites.add(imageUrl);
    try {
      final resp = await http
          .get(Uri.parse(imageUrl), headers: _headers)
          .timeout(const Duration(seconds: 5));
      if (gen != _streamGeneration || resp.statusCode < 200 || resp.statusCode >= 300) {
        return;
      }
      final codec = await ui.instantiateImageCodec(resp.bodyBytes);
      final frame = await codec.getNextFrame();
      codec.dispose();
      if (gen != _streamGeneration) {
        frame.image.dispose();
        return;
      }
      if (_spriteCache.length >= _maxSpriteCacheEntries) {
        final oldestKey = _spriteCache.keys.first;
        _spriteCache.remove(oldestKey)?.dispose();
      }
      _spriteCache[imageUrl] = frame.image;
      notifyListeners();
    } catch (_) {
    } finally {
      _inFlightSprites.remove(imageUrl);
    }
  }

  static Future<String?> _discoverVttUrl(
    String streamUrl,
    Map<String, String> headers,
  ) async {
    final lower = streamUrl.toLowerCase();
    if (!lower.contains('.m3u8')) return null;
    try {
      final uri = Uri.parse(streamUrl);
      final resp = await http
          .get(uri, headers: headers)
          .timeout(const Duration(seconds: 3));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return null;
      final lines = resp.body.split(RegExp(r'\r?\n'));
      for (var i = 0; i < lines.length; i++) {
        final line = lines[i].trim();
        if (line.startsWith('#EXT-X-IMAGE-STREAM-INF')) {
          if (i + 1 < lines.length) {
            final next = lines[i + 1].trim();
            if (next.isNotEmpty && !next.startsWith('#')) {
              return uri.resolve(next).toString();
            }
          }
        }
        if (line.startsWith('#EXT-X-MEDIA') &&
            (line.contains('TYPE=SUBTITLES') || line.contains('THUMBNAIL')) &&
            line.contains('.vtt')) {
          final m = RegExp(r'URI="([^"]+)"').firstMatch(line);
          if (m != null && m.group(1) != null) {
            final candidate = uri.resolve(m.group(1)!).toString();
            if (candidate.toLowerCase().contains('thumb') ||
                candidate.toLowerCase().contains('sprite') ||
                candidate.toLowerCase().contains('bif')) {
              return candidate;
            }
          }
        }
      }
    } catch (_) {}
    return null;
  }

  static Future<List<SeekSpriteCue>> _fetchAndParseVtt(
    String vttUrl,
    Map<String, String> headers,
  ) async {
    try {
      final resp = await http
          .get(Uri.parse(vttUrl), headers: headers)
          .timeout(const Duration(seconds: 4));
      if (resp.statusCode < 200 || resp.statusCode >= 300) return const [];
      return parseWebVtt(resp.body, baseUrl: vttUrl);
    } catch (_) {
      return const [];
    }
  }

  /// Parses a WebVTT thumbnail sprite file (supporting `#xywh=x,y,w,h`).
  static List<SeekSpriteCue> parseWebVtt(String raw, {String? baseUrl}) {
    final lines = raw.split(RegExp(r'\r?\n'));
    final baseUri = baseUrl != null ? Uri.tryParse(baseUrl) : null;
    final cues = <SeekSpriteCue>[];

    int i = 0;
    while (i < lines.length) {
      final line = lines[i].trim();
      if (line.contains('-->')) {
        final parts = line.split('-->');
        if (parts.length >= 2) {
          final start = _parseVttTimestamp(parts[0].trim());
          final endRaw = parts[1].trim().split(RegExp(r'\s+')).first;
          final end = _parseVttTimestamp(endRaw);

          i++;
          final payloadLines = <String>[];
          while (i < lines.length && lines[i].trim().isNotEmpty) {
            payloadLines.add(lines[i].trim());
            i++;
          }

          if (start != null && end != null && payloadLines.isNotEmpty) {
            final target = payloadLines.first;
            final parsed = _parseSpriteTarget(target, baseUri);
            if (parsed != null) {
              cues.add(
                SeekSpriteCue(
                  start: start,
                  end: end,
                  imageUrl: parsed.$1,
                  cropRect: parsed.$2,
                ),
              );
            }
          }
          continue;
        }
      }
      i++;
    }

    cues.sort((a, b) => a.start.compareTo(b.start));
    return cues;
  }

  static (String, Rect?)? _parseSpriteTarget(String target, Uri? baseUri) {
    final hashIdx = target.indexOf('#');
    final rawPath = hashIdx >= 0 ? target.substring(0, hashIdx) : target;
    final fragment = hashIdx >= 0 ? target.substring(hashIdx + 1) : '';

    if (rawPath.isEmpty) return null;
    final resolvedUrl =
        baseUri != null ? baseUri.resolve(rawPath).toString() : rawPath;

    Rect? cropRect;
    final xywhMatch = RegExp(
      r'xywh=(?:pixel:)?(\d+),(\d+),(\d+),(\d+)',
      caseSensitive: false,
    ).firstMatch(fragment);
    if (xywhMatch != null) {
      final x = double.tryParse(xywhMatch.group(1)!) ?? 0;
      final y = double.tryParse(xywhMatch.group(2)!) ?? 0;
      final w = double.tryParse(xywhMatch.group(3)!) ?? 0;
      final h = double.tryParse(xywhMatch.group(4)!) ?? 0;
      if (w > 0 && h > 0) {
        cropRect = Rect.fromLTWH(x, y, w, h);
      }
    }

    return (resolvedUrl, cropRect);
  }

  static Duration? _parseVttTimestamp(String raw) {
    final clean = raw.replaceAll(',', '.').trim();
    final parts = clean.split(':');
    if (parts.length < 2 || parts.length > 3) return null;
    try {
      int hours = 0;
      int minutes = 0;
      String secPart;
      if (parts.length == 3) {
        hours = int.parse(parts[0]);
        minutes = int.parse(parts[1]);
        secPart = parts[2];
      } else {
        minutes = int.parse(parts[0]);
        secPart = parts[1];
      }
      final secSplit = secPart.split('.');
      final secs = int.parse(secSplit[0]);
      final ms = secSplit.length > 1
          ? int.parse(secSplit[1].padRight(3, '0').substring(0, 3))
          : 0;
      return Duration(
        hours: hours,
        minutes: minutes,
        seconds: secs,
        milliseconds: ms,
      );
    } catch (_) {
      return null;
    }
  }

  /// Binary search for the cue covering [position].
  static SeekSpriteCue? findCue(List<SeekSpriteCue> cues, Duration position) {
    if (cues.isEmpty) return null;
    int lo = 0;
    int hi = cues.length - 1;
    while (lo <= hi) {
      final mid = (lo + hi) >> 1;
      final cue = cues[mid];
      if (position < cue.start) {
        hi = mid - 1;
      } else if (position >= cue.end) {
        lo = mid + 1;
      } else {
        return cue;
      }
    }
    return null;
  }
}
