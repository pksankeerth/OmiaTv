import 'dart:math' as math show max, min;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import '../details_screen.dart'
    show CastCreditEntry, TmdbActorProfile, TmdbPersonCreditItem;
import '../profile_storage.dart';
import '../services/om_ai_profile_memory.dart';
import '../settings_screen.dart';
import '../tv_focus.dart';
import 'flox_poster_artwork.dart';
import 'om_ai_orb_button.dart';
import 'om_ai_overlay.dart';

class FloxActorProfileModal extends StatefulWidget {
  final CastCreditEntry person;
  final Future<TmdbActorProfile?> profileFuture;
  final ValueChanged<TmdbPersonCreditItem> onOpenTitle;

  const FloxActorProfileModal({
    required this.person,
    required this.profileFuture,
    required this.onOpenTitle,
  });

  @override
  State<FloxActorProfileModal> createState() => _FloxActorProfileModalState();
}

class _FloxActorProfileModalState extends State<FloxActorProfileModal> {
  static const Color _accent = Color(0xFF00D4FF);
  final FocusNode _omAiFocus = FocusNode(debugLabel: 'actor_modal_om_ai');
  bool _bioExpanded = false;

  @override
  void dispose() {
    _omAiFocus.dispose();
    super.dispose();
  }

  void _openPersonOmAi(String displayName, String department) {
    final dept = department.isNotEmpty ? ' ($department)' : '';
    showOmAiOverlay(
      context: context,
      currentScreenContext: OmAiScreenContext.home,
      routeLabel: 'Person: $displayName$dept',
      activeProfileId: FloxProfileStorage.activeProfileId,
      returnFocusNode: _omAiFocus,
    );
  }

  @override
  Widget build(BuildContext context) {
    final screenSize = MediaQuery.of(context).size;
    return Dialog(
      backgroundColor: Colors.transparent,
      insetPadding: const EdgeInsets.symmetric(horizontal: 28, vertical: 24),
      child: FocusScope(
        autofocus: true,
        child: Focus(
          canRequestFocus: false,
          onKeyEvent: (_, event) {
            if (event is KeyDownEvent && isTvBackKey(event.logicalKey)) {
              Navigator.of(context).pop();
              return KeyEventResult.handled;
            }
            return KeyEventResult.ignored;
          },
          child: Container(
            constraints: BoxConstraints(
              maxWidth: 920,
              maxHeight: (screenSize.height * 0.86).clamp(
                math.min(420.0, math.max(220.0, screenSize.height * 0.86)),
                820.0,
              ),
            ),
            decoration: BoxDecoration(
              color: const Color(0xEB0D1322),
              borderRadius: BorderRadius.circular(22),
              border: Border.all(
                color: Colors.white.withValues(alpha: 0.14),
                width: 1.0,
              ),
              boxShadow: [
                BoxShadow(
                  color: Colors.black.withValues(alpha: 0.65),
                  blurRadius: 36,
                  offset: const Offset(0, 14),
                ),
              ],
            ),
            child: ClipRRect(
              borderRadius: BorderRadius.circular(22),
              child: FutureBuilder<TmdbActorProfile?>(
                future: widget.profileFuture,
                builder: (context, snapshot) {
                  final loading =
                      snapshot.connectionState == ConnectionState.waiting;
                  final profile = snapshot.data;
                  final displayName = profile?.name.isNotEmpty == true
                      ? profile!.name
                      : widget.person.name;
                  final portraitUrl =
                      profile?.profileUrl ?? widget.person.avatarUrl;
                  final bio = profile?.biography ?? '';
                  final birthParts = <String>[
                    if (profile?.birthday?.isNotEmpty == true)
                      'Born ${profile!.birthday}',
                    if (profile?.placeOfBirth?.isNotEmpty == true)
                      profile!.placeOfBirth!,
                  ];

                  return FocusTraversalGroup(
                    policy: OrderedTraversalPolicy(),
                    child: SingleChildScrollView(
                      padding: const EdgeInsets.all(24),
                      child: Column(
                        crossAxisAlignment: CrossAxisAlignment.start,
                        children: [
                          Row(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              ClipRRect(
                                borderRadius: BorderRadius.circular(14),
                                child: Container(
                                  width: 112,
                                  height: 152,
                                  color: Colors.white.withValues(alpha: 0.08),
                                  child: portraitUrl != null &&
                                          portraitUrl.isNotEmpty
                                      ? Image.network(
                                          portraitUrl,
                                          fit: BoxFit.cover,
                                          filterQuality: FilterQuality.high,
                                          webHtmlElementStrategy:
                                              WebHtmlElementStrategy.prefer,
                                          errorBuilder: (_, _, _) => Center(
                                            child: Text(
                                              displayName.isNotEmpty
                                                  ? displayName[0].toUpperCase()
                                                  : '?',
                                              style: const TextStyle(
                                                color: Colors.white,
                                                fontSize: 32,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                        )
                                      : Center(
                                          child: Text(
                                            displayName.isNotEmpty
                                                ? displayName[0].toUpperCase()
                                                : '?',
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 32,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                ),
                              ),
                              const SizedBox(width: 20),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Row(
                                      crossAxisAlignment:
                                          CrossAxisAlignment.start,
                                      children: [
                                        Expanded(
                                          child: Text(
                                            displayName,
                                            style: const TextStyle(
                                              color: Colors.white,
                                              fontSize: 24,
                                              fontWeight: FontWeight.w900,
                                            ),
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        OmAiOrbPillButton(
                                          focusNode: _omAiFocus,
                                          height: 34,
                                          onTap: () => _openPersonOmAi(
                                            displayName,
                                            profile?.knownForDepartment ??
                                                widget.person.roleLabel,
                                          ),
                                        ),
                                        const SizedBox(width: 10),
                                        FloxTvFocusable(
                                          autofocus: true,
                                          borderRadius:
                                              BorderRadius.circular(10),
                                          onTap: () =>
                                              Navigator.of(context).pop(),
                                          builder: (context, focused) =>
                                              Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 14,
                                              vertical: 8,
                                            ),
                                            decoration: BoxDecoration(
                                              color: focused
                                                  ? const Color(0xFF162032)
                                                  : Colors.white
                                                      .withValues(alpha: 0.08),
                                              borderRadius:
                                                  BorderRadius.circular(10),
                                              border: Border.all(
                                                color: focused
                                                    ? _accent
                                                    : Colors.white24,
                                                width: focused ? 2.0 : 1.0,
                                              ),
                                            ),
                                            child: Row(
                                              mainAxisSize: MainAxisSize.min,
                                              children: [
                                                Icon(
                                                  Icons.close_rounded,
                                                  size: 16,
                                                  color: focused
                                                      ? _accent
                                                      : Colors.white,
                                                ),
                                                const SizedBox(width: 6),
                                                const Text(
                                                  'Close',
                                                  style: TextStyle(
                                                    color: Colors.white,
                                                    fontWeight: FontWeight.w800,
                                                    fontSize: 13,
                                                  ),
                                                ),
                                              ],
                                            ),
                                          ),
                                        ),
                                      ],
                                    ),
                                    const SizedBox(height: 8),
                                    Wrap(
                                      spacing: 8,
                                      runSpacing: 6,
                                      crossAxisAlignment:
                                          WrapCrossAlignment.center,
                                      children: [
                                        Container(
                                          padding: const EdgeInsets.symmetric(
                                            horizontal: 10,
                                            vertical: 4,
                                          ),
                                          decoration: BoxDecoration(
                                            color:
                                                _accent.withValues(alpha: 0.16),
                                            borderRadius:
                                                BorderRadius.circular(8),
                                            border: Border.all(
                                              color: _accent
                                                  .withValues(alpha: 0.45),
                                            ),
                                          ),
                                          child: Text(
                                            profile?.knownForDepartment
                                                        .isNotEmpty ==
                                                    true
                                                ? profile!.knownForDepartment
                                                : widget.person.roleLabel,
                                            style: const TextStyle(
                                              color: _accent,
                                              fontSize: 12,
                                              fontWeight: FontWeight.w800,
                                            ),
                                          ),
                                        ),
                                        if (birthParts.isNotEmpty)
                                          Text(
                                            birthParts.join(' • '),
                                            style: TextStyle(
                                              color: Colors.white
                                                  .withValues(alpha: 0.65),
                                              fontSize: 12.5,
                                              fontWeight: FontWeight.w600,
                                            ),
                                          ),
                                      ],
                                    ),
                                    const SizedBox(height: 12),
                                    if (bio.isNotEmpty) ...[
                                      Text(
                                        bio,
                                        maxLines: _bioExpanded ? null : 4,
                                        overflow: _bioExpanded
                                            ? TextOverflow.visible
                                            : TextOverflow.ellipsis,
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.84),
                                          fontSize: 13.5,
                                          height: 1.45,
                                        ),
                                      ),
                                      if (bio.length > 180) ...[
                                        const SizedBox(height: 8),
                                        FloxTvFocusable(
                                          borderRadius:
                                              BorderRadius.circular(8),
                                          onTap: () => setState(
                                            () => _bioExpanded = !_bioExpanded,
                                          ),
                                          builder: (context, focused) =>
                                              Container(
                                            padding: const EdgeInsets.symmetric(
                                              horizontal: 10,
                                              vertical: 4,
                                            ),
                                            decoration: BoxDecoration(
                                              color: focused
                                                  ? const Color(0xFF162032)
                                                  : Colors.white
                                                      .withValues(alpha: 0.06),
                                              borderRadius:
                                                  BorderRadius.circular(8),
                                              border: Border.all(
                                                color: focused
                                                    ? _accent
                                                    : Colors.white24,
                                              ),
                                            ),
                                            child: Text(
                                              _bioExpanded ? 'Less' : 'More',
                                              style: TextStyle(
                                                color: focused
                                                    ? _accent
                                                    : Colors.white,
                                                fontSize: 11.5,
                                                fontWeight: FontWeight.w800,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ],
                                    ] else if (!loading) ...[
                                      Text(
                                        FloxSettingsStore.tmdbApiKey
                                                .trim()
                                                .isEmpty
                                            ? 'Add a TMDB API key in Settings to load full actor biography and filmography.'
                                            : 'Biography not available on TMDB for this credit.',
                                        style: TextStyle(
                                          color: Colors.white
                                              .withValues(alpha: 0.58),
                                          fontSize: 13,
                                        ),
                                      ),
                                    ],
                                  ],
                                ),
                              ),
                            ],
                          ),
                          if (loading) ...[
                            const SizedBox(height: 28),
                            const Center(
                              child: Row(
                                mainAxisSize: MainAxisSize.min,
                                children: [
                                  SizedBox(
                                    width: 18,
                                    height: 18,
                                    child: CircularProgressIndicator(
                                      strokeWidth: 2.2,
                                      color: _accent,
                                    ),
                                  ),
                                  SizedBox(width: 12),
                                  Text(
                                    'Loading actor biography & filmography...',
                                    style: TextStyle(
                                      color: Colors.white70,
                                      fontSize: 13.5,
                                      fontWeight: FontWeight.w600,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                          ] else if (profile != null) ...[
                            if (profile.movies.isNotEmpty ||
                                profile.series.isNotEmpty) ...[
                              const SizedBox(height: 22),
                              _buildRelatedVideosRail([
                                ...profile.movies.take(4),
                                ...profile.series.take(4),
                              ]),
                            ],
                            if (profile.movies.isNotEmpty) ...[
                              const SizedBox(height: 22),
                              _buildCreditRail(
                                heading: 'Movies (${profile.movies.length})',
                                items: profile.movies,
                              ),
                            ],
                            if (profile.series.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              _buildCreditRail(
                                heading: 'Series (${profile.series.length})',
                                items: profile.series,
                              ),
                            ],
                            if (profile.shows.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              _buildCreditRail(
                                heading:
                                    'Soaps & Shows (${profile.shows.length})',
                                items: profile.shows,
                              ),
                            ],
                            if (profile.directed.isNotEmpty) ...[
                              const SizedBox(height: 20),
                              _buildCreditRail(
                                heading:
                                    'Directed Credits (${profile.directed.length})',
                                items: profile.directed,
                              ),
                            ],
                          ],
                        ],
                      ),
                    ),
                  );
                },
              ),
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildRelatedVideosRail(List<TmdbPersonCreditItem> items) {
    final withArt = items
        .where((e) => e.backdropUrl.isNotEmpty || e.posterUrl.isNotEmpty)
        .take(6)
        .toList();
    if (withArt.isEmpty) return const SizedBox.shrink();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const Text(
          'Related Videos & Trailers',
          style: TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 132,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: withArt.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final item = withArt[index];
              final thumb = item.backdropUrl.isNotEmpty
                  ? item.backdropUrl
                  : item.posterUrl;
              return FloxTvFocusable(
                borderRadius: BorderRadius.circular(14),
                onTap: () => widget.onOpenTitle(item),
                builder: (context, focused) => Container(
                  width: 210,
                  decoration: BoxDecoration(
                    color: focused
                        ? const Color(0xFF162032)
                        : const Color(0x940D1322),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: focused
                          ? _accent
                          : Colors.white.withValues(alpha: 0.12),
                      width: focused ? 2.2 : 1.0,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      FloxPosterArtwork(
                        primaryUrl: thumb,
                        title: item.title,
                        cacheWidth: 420,
                        showTitleInFallback: false,
                      ),
                      Container(
                        decoration: BoxDecoration(
                          gradient: LinearGradient(
                            begin: Alignment.topCenter,
                            end: Alignment.bottomCenter,
                            colors: [
                              Colors.black.withValues(alpha: 0.12),
                              Colors.black.withValues(alpha: 0.78),
                            ],
                          ),
                        ),
                      ),
                      Center(
                        child: Container(
                          width: 38,
                          height: 38,
                          decoration: BoxDecoration(
                            shape: BoxShape.circle,
                            color: focused
                                ? _accent
                                : Colors.black.withValues(alpha: 0.65),
                            border: Border.all(
                              color: focused ? _accent : Colors.white54,
                            ),
                          ),
                          child: Icon(
                            Icons.play_arrow_rounded,
                            size: 22,
                            color: focused
                                ? kFloxTvInvertedText
                                : Colors.white,
                          ),
                        ),
                      ),
                      Positioned(
                        left: 10,
                        right: 10,
                        bottom: 8,
                        child: Text(
                          '${item.title} • Trailer & Info',
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 11.5,
                            fontWeight: FontWeight.w700,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildCreditRail({
    required String heading,
    required List<TmdbPersonCreditItem> items,
  }) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          heading,
          style: const TextStyle(
            color: Colors.white,
            fontSize: 16,
            fontWeight: FontWeight.w800,
          ),
        ),
        const SizedBox(height: 10),
        SizedBox(
          height: 238,
          child: ListView.separated(
            scrollDirection: Axis.horizontal,
            itemCount: items.length,
            separatorBuilder: (_, _) => const SizedBox(width: 12),
            itemBuilder: (context, index) {
              final item = items[index];
              return FloxTvFocusable(
                borderRadius: BorderRadius.circular(14),
                onTap: () => widget.onOpenTitle(item),
                builder: (context, focused) => Container(
                  width: 126,
                  decoration: BoxDecoration(
                    color: focused
                        ? const Color(0xFF162032)
                        : const Color(0x940D1322),
                    borderRadius: BorderRadius.circular(14),
                    border: Border.all(
                      color: focused
                          ? _accent
                          : Colors.white.withValues(alpha: 0.12),
                      width: focused ? 2.2 : 1.0,
                    ),
                  ),
                  clipBehavior: Clip.antiAlias,
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            FloxPosterArtwork(
                              primaryUrl: item.posterUrl,
                              title: item.title,
                              cacheWidth: 320,
                              showTitleInFallback: false,
                            ),
                            if (item.rating.isNotEmpty)
                              Positioned(
                                top: 6,
                                right: 6,
                                child: Container(
                                  padding: const EdgeInsets.symmetric(
                                    horizontal: 6,
                                    vertical: 2,
                                  ),
                                  decoration: BoxDecoration(
                                    color: Colors.black.withValues(alpha: 0.78),
                                    borderRadius: BorderRadius.circular(6),
                                  ),
                                  child: Text(
                                    '★ ${item.rating}',
                                    style: const TextStyle(
                                      color: Color(0xFFFBBF24),
                                      fontSize: 10.5,
                                      fontWeight: FontWeight.w800,
                                    ),
                                  ),
                                ),
                              ),
                          ],
                        ),
                      ),
                      Padding(
                        padding: const EdgeInsets.fromLTRB(8, 7, 8, 8),
                        child: Column(
                          crossAxisAlignment: CrossAxisAlignment.start,
                          children: [
                            Text(
                              item.title,
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: const TextStyle(
                                color: Colors.white,
                                fontSize: 12,
                                fontWeight: FontWeight.w800,
                              ),
                            ),
                            const SizedBox(height: 2),
                            Text(
                              [
                                if (item.releaseYear.isNotEmpty)
                                  item.releaseYear,
                                if (item.character.isNotEmpty)
                                  item.character,
                              ].join(' • '),
                              maxLines: 1,
                              overflow: TextOverflow.ellipsis,
                              style: TextStyle(
                                color: focused
                                    ? _accent
                                    : Colors.white.withValues(alpha: 0.6),
                                fontSize: 10.5,
                                fontWeight: FontWeight.w600,
                              ),
                            ),
                          ],
                        ),
                      ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }
}
