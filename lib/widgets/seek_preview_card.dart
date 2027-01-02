import 'dart:typed_data';
import 'dart:ui' as ui;
import 'package:flutter/material.dart';
import '../services/seek_thumbnail_service.dart';

/// Floating Netflix/YouTube-style seek-preview card rendered above the VOD
/// scrubber thumb, clamped cleanly within screen bounds.
///
/// Displays:
/// - Optional 16:9 thumbnail frame (Tier 1 WebVTT sprite crop or Tier 2 decoded
///   frame) inside a rounded liquid-glass frame
/// - `HH:MM:SS` timestamp pill
/// - `+ / -` delta from current playback position (or live-edge delta)
/// - Optional D-pad scrub speed multiplier (`>> 4x` / `<< 2x`)
class SeekPreviewCard extends StatelessWidget {
  final Duration targetPosition;
  final Duration currentPosition;
  final Duration totalDuration;
  final double thumbFraction;
  final double availableWidth;
  final double horizontalTrackInset;
  final SeekThumbnailFrame? thumbnail;
  final int speedMultiplier;
  final int scrubDirection;
  final bool isLive;
  final Color accentColor;

  const SeekPreviewCard({
    super.key,
    required this.targetPosition,
    required this.currentPosition,
    required this.totalDuration,
    required this.thumbFraction,
    required this.availableWidth,
    this.horizontalTrackInset = 88.0,
    this.thumbnail,
    this.speedMultiplier = 0,
    this.scrubDirection = 0,
    this.isLive = false,
    this.accentColor = const Color(0xFF00D4FF),
  });

  static String formatHhMmSs(Duration d) {
    final safe = d < Duration.zero ? Duration.zero : d;
    final hours = safe.inHours.toString().padLeft(2, '0');
    final mins = safe.inMinutes.remainder(60).toString().padLeft(2, '0');
    final secs = safe.inSeconds.remainder(60).toString().padLeft(2, '0');
    return '$hours:$mins:$secs';
  }

  static String formatDelta(Duration delta, {bool isLive = false}) {
    final secs = delta.inSeconds;
    if (isLive) {
      if (secs >= -1) return 'LIVE';
      final absSecs = secs.abs();
      if (absSecs >= 60) {
        final m = absSecs ~/ 60;
        final s = (absSecs % 60).toString().padLeft(2, '0');
        return '-$m:$s LIVE';
      }
      return '-${absSecs}s LIVE';
    }
    final sign = secs >= 0 ? '+' : '-';
    final absSecs = secs.abs();
    if (absSecs >= 3600) {
      final h = absSecs ~/ 3600;
      final m = ((absSecs % 3600) ~/ 60).toString().padLeft(2, '0');
      final s = (absSecs % 60).toString().padLeft(2, '0');
      return '$sign$h:$m:$s';
    }
    if (absSecs >= 60) {
      final m = absSecs ~/ 60;
      final s = (absSecs % 60).toString().padLeft(2, '0');
      return '$sign$m:$s';
    }
    return '$sign${absSecs}s';
  }

  @override
  Widget build(BuildContext context) {
    final hasImage = thumbnail != null && !thumbnail!.isEmpty;
    final cardWidth = hasImage ? 192.0 : 164.0;
    final clampedFraction = thumbFraction.clamp(0.0, 1.0);
    final trackWidth = (availableWidth - (horizontalTrackInset * 2)).clamp(
      1.0,
      availableWidth,
    );
    final thumbX = horizontalTrackInset + (trackWidth * clampedFraction);
    final maxLeft = (availableWidth - cardWidth - 12.0).clamp(12.0, availableWidth);
    final left = (thumbX - (cardWidth / 2)).clamp(12.0, maxLeft);

    final delta = isLive && totalDuration > Duration.zero
        ? targetPosition - totalDuration
        : targetPosition - currentPosition;
    final timestampLabel = formatHhMmSs(targetPosition);
    final deltaLabel = formatDelta(delta, isLive: isLive);
    final showSpeed = speedMultiplier > 1 && scrubDirection != 0;
    final speedText = scrubDirection > 0
        ? '>> ${speedMultiplier}x'
        : '<< ${speedMultiplier}x';

    return Stack(
      clipBehavior: Clip.none,
      children: [
        Positioned(
          left: left,
          bottom: 0,
          child: SizedBox(
            width: cardWidth,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: BackdropFilter(
                filter: ui.ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                child: Container(
                  padding: EdgeInsets.all(hasImage ? 6 : 8),
                  decoration: BoxDecoration(
                    gradient: const LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [Color(0xEB0E1A2B), Color(0xE6060D17)],
                    ),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: accentColor.withValues(alpha: 0.9),
                      width: 1.4,
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: accentColor.withValues(alpha: 0.25),
                        blurRadius: 18,
                        spreadRadius: 1,
                      ),
                      BoxShadow(
                        color: Colors.black.withValues(alpha: 0.55),
                        blurRadius: 14,
                        offset: const Offset(0, 6),
                      ),
                    ],
                  ),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      if (hasImage) ...[
                        AspectRatio(
                          aspectRatio: 16 / 9,
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(9),
                            child: Stack(
                              fit: StackFit.expand,
                              children: [
                                _buildThumbnailImage(thumbnail!),
                                if (showSpeed)
                                  Positioned(
                                    top: 5,
                                    right: 5,
                                    child: _buildSpeedChip(speedText),
                                  ),
                              ],
                            ),
                          ),
                        ),
                        const SizedBox(height: 6),
                      ],
                      Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: Colors.white.withValues(alpha: 0.08),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              timestampLabel,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12.5,
                                fontWeight: FontWeight.w800,
                                fontFeatures: [FontFeature.tabularFigures()],
                              ),
                            ),
                          ),
                          const SizedBox(width: 6),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 7,
                              vertical: 3,
                            ),
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.18),
                              borderRadius: BorderRadius.circular(7),
                            ),
                            child: Text(
                              deltaLabel,
                              style: TextStyle(
                                color: accentColor,
                                fontSize: 11.5,
                                fontWeight: FontWeight.w800,
                                fontFeatures: const [
                                  FontFeature.tabularFigures(),
                                ],
                              ),
                            ),
                          ),
                          if (!hasImage && showSpeed) ...[
                            const SizedBox(width: 5),
                            _buildSpeedChip(speedText),
                          ],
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
    );
  }

  Widget _buildSpeedChip(String text) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
      decoration: BoxDecoration(
        color: const Color(0xCC06121E),
        borderRadius: BorderRadius.circular(6),
        border: Border.all(color: accentColor.withValues(alpha: 0.7)),
      ),
      child: Text(
        text,
        style: TextStyle(
          color: accentColor,
          fontSize: 10.5,
          fontWeight: FontWeight.w800,
        ),
      ),
    );
  }

  Widget _buildThumbnailImage(SeekThumbnailFrame frame) {
    if (frame.hasSprite) {
      return CustomPaint(
        painter: _SpriteCropPainter(
          image: frame.spriteImage!,
          srcRect: frame.spriteCropRect!,
        ),
      );
    }
    if (frame.hasBytes) {
      return Image.memory(
        Uint8List.fromList(frame.frameBytes!),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        filterQuality: FilterQuality.medium,
      );
    }
    return const SizedBox.shrink();
  }
}

class _SpriteCropPainter extends CustomPainter {
  final ui.Image image;
  final Rect srcRect;

  const _SpriteCropPainter({
    required this.image,
    required this.srcRect,
  });

  @override
  void paint(Canvas canvas, Size size) {
    final dstRect = Offset.zero & size;
    final paint = Paint()..filterQuality = FilterQuality.medium;
    canvas.drawImageRect(image, srcRect, dstRect, paint);
  }

  @override
  bool shouldRepaint(covariant _SpriteCropPainter oldDelegate) {
    return oldDelegate.image != image || oldDelegate.srcRect != srcRect;
  }
}
