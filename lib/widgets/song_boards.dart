import 'package:flutter/material.dart';

import '../domain/models/copyright_parts.dart';
import '../domain/models/library_views.dart';
import 'artwork.dart';
import 'selection.dart' show MenuAction, showItemMenu;
import 'time_text.dart' show pluralize;
import 'long_press_menu.dart';
import '../l10n/tr.dart';

/// Boards a franchise page shows its songs on besides the Path: the Seasons
/// (a card per season, film or collection, its opening and ending first) and
/// the Cast (a tile per character, the songs they sing and the songs about
/// them). Like the Path's places, a card or a tile opens into its songs,
/// headed by a [BoardStopHeader].

/// An open stop's head: the way back to the board, the stop large, and a way
/// to play it.
///
/// [portrait] draws the picture as a round face over a darkened wash of
/// itself -- for a character, whose picture is a portrait a banner would cut
/// the head off; otherwise the picture is a wide banner.
class BoardStopHeader extends StatelessWidget {
  const BoardStopHeader({
    super.key,
    required this.backKey,
    required this.backTooltip,
    required this.contextIcon,
    required this.contextLabel,
    required this.title,
    required this.caption,
    required this.picture,
    required this.fallbackIcon,
    required this.onBack,
    this.onPlay,
    this.playLabel = 'Play from here',
    this.portrait = false,
  });

  final Key backKey;
  final String backTooltip;

  /// What the board is, beside the back button: "The Path", "Seasons".
  final IconData contextIcon;
  final String contextLabel;
  final String title;
  final String caption;
  final String? picture;
  final IconData fallbackIcon;
  final VoidCallback onBack;
  final VoidCallback? onPlay;
  final String playLabel;
  final bool portrait;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const shadow = [Shadow(color: Color(0x99000000), blurRadius: 8)];
    final words = Column(
      mainAxisAlignment: MainAxisAlignment.end,
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          caption,
          maxLines: 2,
          overflow: TextOverflow.ellipsis,
          style: theme.textTheme.bodyMedium?.copyWith(
            color: Colors.white70,
            shadows: shadow,
          ),
        ),
        Semantics(
          header: true,
          child: Text(
            title,
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.headlineSmall?.copyWith(
              color: Colors.white,
              fontWeight: FontWeight.w600,
              shadows: shadow,
            ),
          ),
        ),
      ],
    );
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 12),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Row(
            children: [
              IconButton(
                key: backKey,
                tooltip: backTooltip,
                onPressed: onBack,
                icon: const Icon(Icons.arrow_back),
              ),
              const SizedBox(width: 4),
              Icon(contextIcon, size: 18, color: scheme.onSurfaceVariant),
              const SizedBox(width: 6),
              Flexible(
                child: Text(
                  contextLabel,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
            ],
          ),
          const SizedBox(height: 8),
          SizedBox(
            height: 150,
            child: ClipRRect(
              borderRadius: BorderRadius.circular(14),
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Artwork(
                    storedPath: picture,
                    borderRadius: 0,
                    fallbackSeed: title,
                    fallbackIcon: fallbackIcon,
                  ),
                  DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        begin: Alignment.bottomLeft,
                        end: Alignment.topRight,
                        colors: portrait
                            ? const [Color(0xEB000000), Color(0xB3000000)]
                            : const [Color(0xD9000000), Color(0x40000000)],
                      ),
                    ),
                  ),
                  Padding(
                    padding: const EdgeInsets.all(20),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        if (portrait) ...[
                          Artwork(
                            storedPath: picture,
                            size: 110,
                            borderRadius: 55,
                            fallbackSeed: title,
                            fallbackIcon: fallbackIcon,
                          ),
                          const SizedBox(width: 20),
                        ],
                        Expanded(child: words),
                        if (onPlay != null) ...[
                          const SizedBox(width: 12),
                          FilledButton.icon(
                            onPressed: onPlay,
                            icon: const Icon(Icons.play_arrow_rounded),
                            label: Text(tr(playLabel)),
                          ),
                        ],
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a stop shows when it has no picture of its own: the cover most of
/// [cells] share.
String? commonCover(List<TrackRow> tracks, Iterable<int> cells) {
  final counts = <String, int>{};
  String? best;
  for (final i in cells) {
    final picture = tracks[i].imagePath;
    if (picture == null) continue;
    final n = counts[picture] = (counts[picture] ?? 0) + 1;
    if (best == null || n > counts[best]!) best = picture;
  }
  return best;
}

/// A song's artists on one line: the main ones, else whoever is credited.
String creditLine(TrackRow track) {
  final main = track.mainCredits;
  final names = (main.isEmpty ? track.credits : main).map((c) => c.name);
  return names.isEmpty ? '' : names.join(', ');
}

// ------------------------------------------------------------------ seasons

/// What a card's caption says: "Season · 2013 · 4 songs".
String seasonCaption(SeasonCard card) => [
      if (card.kind != 'part') partKindLabel(card.kind),
      if (card.releaseDate != null) card.releaseDate!.split('-').first,
      pluralize(card.cells.length, 'song'),
    ].join(' · ');

/// A role as a card's badge says it: OP, ED, or the role's own words.
String seasonRoleBadge(String role) => switch (role.trim().toLowerCase()) {
      'opening' => 'OP',
      'ending' => 'ED',
      final other => partKindLabel(other),
    };

/// Where the Seasons view's cards sit.
abstract final class SeasonsMetrics {
  /// A card is never narrower than this; as many sit in a row as fit.
  static const minCard = 300.0;
  static const maxColumns = 4;
  static const gap = 16.0;
  static const banner = 96.0;

  /// How many songs a card lists before it says how many more there are.
  static const shown = 4;
}

/// The Seasons view: a card per season, film or collection, side by side as
/// the window allows.
class SeasonsBoard extends StatelessWidget {
  const SeasonsBoard({
    super.key,
    required this.layout,
    required this.pictureOf,
    required this.isCurrent,
    required this.onOpen,
    required this.onPlay,
    this.menuFor,
  });

  final SeasonsLayout layout;
  final String? Function(SeasonCard card) pictureOf;
  final bool Function(int index) isCurrent;
  final void Function(SeasonCard card) onOpen;
  final void Function(int index) onPlay;
  final List<MenuAction> Function(SeasonCard card)? menuFor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      const gap = SeasonsMetrics.gap;
      final columns = ((box.maxWidth + gap) / (SeasonsMetrics.minCard + gap))
          .floor()
          .clamp(1, SeasonsMetrics.maxColumns);
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 16),
        child: Wrap(
          key: const Key('seasons-board'),
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final card in layout.cards)
              SizedBox(
                width: width,
                child: SeasonCardView(
                  key: ValueKey('season-card-${card.partId}'),
                  layout: layout,
                  card: card,
                  picture: pictureOf(card),
                  isCurrent: isCurrent,
                  onOpen: () => onOpen(card),
                  onPlay: onPlay,
                  menu: menuFor == null ? null : () => menuFor!(card),
                ),
              ),
          ],
        ),
      );
    });
  }
}

/// One season, film or collection: its picture and name over its opening,
/// its ending and whatever else it is remembered by.
class SeasonCardView extends StatelessWidget {
  const SeasonCardView({
    super.key,
    required this.layout,
    required this.card,
    required this.picture,
    required this.isCurrent,
    required this.onOpen,
    required this.onPlay,
    this.menu,
  });

  final SeasonsLayout layout;
  final SeasonCard card;
  final String? picture;
  final bool Function(int index) isCurrent;
  final VoidCallback onOpen;
  final void Function(int index) onPlay;
  final List<MenuAction> Function()? menu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    const shadow = [Shadow(color: Color(0x99000000), blurRadius: 6)];
    final slotted = layout.slotted(card);
    // Room for one more row rather than a line saying "1 more".
    final shown = slotted.length <= SeasonsMetrics.shown + 1
        ? slotted
        : slotted.take(SeasonsMetrics.shown).toList();
    final hidden = slotted.length - shown.length;
    final playing = card.cells.any(isCurrent);

    return LongPressMenu(
      onMenu: menu == null ? null : (at) => showItemMenu(context, at, menu!()),
      child: GestureDetector(
      onSecondaryTapUp: menu == null
          ? null
          : (details) => showItemMenu(context, details.globalPosition, menu!()),
      child: Material(
        color: scheme.surfaceContainer,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(14),
          side: playing
              ? BorderSide(color: scheme.primary, width: 2)
              : BorderSide(color: scheme.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Semantics(
              button: true,
              label: '${card.name}, ${seasonCaption(card)}',
              hint: tr('Opens its songs'),
              child: SizedBox(
                height: SeasonsMetrics.banner,
                child: Stack(
                  fit: StackFit.expand,
                  children: [
                    Artwork(
                      storedPath: picture,
                      borderRadius: 0,
                      fallbackSeed: card.name,
                      fallbackIcon: card.isRest
                          ? Icons.library_music_outlined
                          : Icons.live_tv_outlined,
                    ),
                    const DecoratedBox(
                      decoration: BoxDecoration(
                        gradient: LinearGradient(
                          begin: Alignment.bottomLeft,
                          end: Alignment.topRight,
                          colors: [Color(0xE6000000), Color(0x33000000)],
                        ),
                      ),
                    ),
                    Material(
                      type: MaterialType.transparency,
                      child: InkWell(
                        onTap: onOpen,
                        child: Padding(
                          padding: const EdgeInsets.fromLTRB(14, 10, 8, 10),
                          child: Row(
                            crossAxisAlignment: CrossAxisAlignment.end,
                            children: [
                              Expanded(
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text(
                                      seasonCaption(card),
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.bodySmall?.copyWith(
                                        color: Colors.white70,
                                        shadows: shadow,
                                      ),
                                    ),
                                    Text(
                                      card.name,
                                      maxLines: 1,
                                      overflow: TextOverflow.ellipsis,
                                      style: theme.textTheme.titleMedium?.copyWith(
                                        color: Colors.white,
                                        fontWeight: FontWeight.w600,
                                        shadows: shadow,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              IconButton(
                                tooltip: tr('Play {0}', [card.name]),
                                onPressed: () => onPlay(card.cells.first),
                                color: Colors.white,
                                style: IconButton.styleFrom(
                                  backgroundColor: const Color(0x33FFFFFF),
                                ),
                                icon: const Icon(Icons.play_arrow_rounded),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ],
                ),
              ),
            ),
            const SizedBox(height: 4),
            for (final index in shown)
              _SlotRow(
                key: ValueKey('season-song-$index'),
                track: layout.tracks[index],
                role: layout.roles[index],
                current: isCurrent(index),
                onPlay: () => onPlay(index),
              ),
            if (hidden > 0)
              Padding(
                padding: const EdgeInsets.fromLTRB(14, 0, 6, 4),
                child: Row(
                  children: [
                    Expanded(
                      child: Text(
                        _hiddenSummary(slotted.skip(shown.length)),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall
                            ?.copyWith(color: scheme.onSurfaceVariant),
                      ),
                    ),
                    TextButton(
                      onPressed: onOpen,
                      child: Text(tr('All {0}', [card.cells.length])),
                    ),
                  ],
                ),
              )
            else
              const SizedBox(height: 6),
          ],
        ),
      ),
      ),
    );
  }

  /// "+20 · Score 18 · Insert 2": what the card leaves out, by role.
  String _hiddenSummary(Iterable<int> hidden) {
    final counts = <String, int>{};
    var unsaid = 0;
    for (final i in hidden) {
      final role = layout.roles[i];
      if (role == null) {
        unsaid += 1;
      } else {
        final label = partKindLabel(role);
        counts[label] = (counts[label] ?? 0) + 1;
      }
    }
    return [
      '+${hidden.length}',
      for (final MapEntry(:key, :value) in counts.entries) '$key $value',
      if (unsaid > 0 && counts.isNotEmpty) tr('other {0}', [unsaid]),
    ].join(' · ');
  }
}

/// A song on a card: its role, its title and who sings it.
class _SlotRow extends StatelessWidget {
  const _SlotRow({
    super.key,
    required this.track,
    required this.role,
    required this.current,
    required this.onPlay,
  });

  final TrackRow track;
  final String? role;
  final bool current;
  final VoidCallback onPlay;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final who = creditLine(track);
    return InkWell(
      onTap: onPlay,
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 5),
        child: Row(
          children: [
            SizedBox(
              width: 58,
              child: role == null
                  ? const SizedBox.shrink()
                  : Align(
                      alignment: Alignment.centerLeft,
                      child: Container(
                        padding: const EdgeInsets.symmetric(
                            horizontal: 6, vertical: 2),
                        decoration: BoxDecoration(
                          color: scheme.secondaryContainer,
                          borderRadius: BorderRadius.circular(6),
                        ),
                        child: Text(
                          seasonRoleBadge(role!),
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.labelSmall?.copyWith(
                            color: scheme.onSecondaryContainer,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ),
                    ),
            ),
            const SizedBox(width: 8),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    track.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                      color: current ? scheme.primary : null,
                    ),
                  ),
                  if (who.isNotEmpty)
                    Text(
                      who,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall
                          ?.copyWith(color: scheme.onSurfaceVariant),
                    ),
                ],
              ),
            ),
            if (current)
              Padding(
                padding: const EdgeInsets.only(left: 8),
                child: Icon(Icons.graphic_eq, size: 18, color: scheme.primary),
              ),
          ],
        ),
      ),
    );
  }
}

// --------------------------------------------------------------------- cast

/// What a Cast tile's counts say: "3 songs · 1 theme".
String castCounts(CastMember member) => [
      if (member.songCount > 0) pluralize(member.songCount, 'song'),
      if (member.themeCount > 0) pluralize(member.themeCount, 'theme'),
    ].join(' · ');

/// "CV Aoi Yuki", or nothing for someone nobody is said to play.
String castVoices(CastMember member) => member.person.voices.isEmpty
    ? ''
    : tr('CV {0}', [member.person.voices.join(' · ')]);

/// Where the Cast view's tiles sit.
abstract final class CastMetrics {
  static const minTile = 250.0;
  static const maxColumns = 5;
  static const gap = 12.0;
  static const face = 64.0;
}

/// The Cast view: a tile per character, the busiest first.
class CastBoard extends StatelessWidget {
  const CastBoard({
    super.key,
    required this.layout,
    required this.isCurrent,
    required this.onOpen,
    required this.onPlay,
    this.menuFor,
  });

  final CastLayout layout;
  final bool Function(int index) isCurrent;
  final void Function(CastMember member) onOpen;
  final void Function(int index) onPlay;
  final List<MenuAction> Function(CastMember member)? menuFor;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(builder: (context, box) {
      const gap = CastMetrics.gap;
      final columns = ((box.maxWidth + gap) / (CastMetrics.minTile + gap))
          .floor()
          .clamp(1, CastMetrics.maxColumns);
      final width = (box.maxWidth - gap * (columns - 1)) / columns;
      return Padding(
        padding: const EdgeInsets.only(top: 4, bottom: 16),
        child: Wrap(
          key: const Key('cast-board'),
          spacing: gap,
          runSpacing: gap,
          children: [
            for (final member in layout.members)
              SizedBox(
                width: width,
                child: CastTile(
                  key: ValueKey('cast-tile-${member.artistId}'),
                  member: member,
                  playing: member.cells.any(isCurrent),
                  onOpen: () => onOpen(member),
                  onPlay: () => onPlay(member.cells.first),
                  menu: menuFor == null ? null : () => menuFor!(member),
                ),
              ),
          ],
        ),
      );
    });
  }
}

/// One character: their face, who plays them, how many songs they sing and
/// how many are about them, and where in the franchise they are heard.
class CastTile extends StatelessWidget {
  const CastTile({
    super.key,
    required this.member,
    required this.onOpen,
    required this.onPlay,
    this.playing = false,
    this.menu,
  });

  final CastMember member;
  final VoidCallback onOpen;
  final VoidCallback onPlay;
  final bool playing;
  final List<MenuAction> Function()? menu;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final person = member.person;
    final lines = [
      castVoices(member),
      castCounts(member),
      if (member.parts.isNotEmpty) member.parts.join(' · '),
    ].where((l) => l.isNotEmpty).toList();

    return Semantics(
      button: true,
      label: '${person.name}, ${lines.join(', ')}',
      hint: tr('Opens their songs'),
      child: LongPressMenu(
      onMenu: menu == null ? null : (at) => showItemMenu(context, at, menu!()),
      child: GestureDetector(
        onSecondaryTapUp: menu == null
            ? null
            : (details) => showItemMenu(context, details.globalPosition, menu!()),
        child: Material(
          color: scheme.surfaceContainer,
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(14),
            side: playing
                ? BorderSide(color: scheme.primary, width: 2)
                : BorderSide(color: scheme.outlineVariant),
          ),
          clipBehavior: Clip.antiAlias,
          child: InkWell(
            onTap: onOpen,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 12, 4, 12),
              child: Row(
                children: [
                  Artwork(
                    storedPath: person.imagePath,
                    size: CastMetrics.face,
                    borderRadius: CastMetrics.face / 2,
                    fallbackSeed: person.name,
                    fallbackIcon: Icons.person_outline,
                  ),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          person.name,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                          style: theme.textTheme.titleSmall?.copyWith(
                            fontWeight: FontWeight.w600,
                            color: playing ? scheme.primary : null,
                          ),
                        ),
                        for (final line in lines)
                          Text(
                            line,
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.bodySmall
                                ?.copyWith(color: scheme.onSurfaceVariant),
                          ),
                      ],
                    ),
                  ),
                  IconButton(
                    tooltip: tr('Play {0}\'s songs', [person.name]),
                    onPressed: onPlay,
                    icon: Icon(
                      playing ? Icons.graphic_eq : Icons.play_arrow_rounded,
                      color: playing ? scheme.primary : null,
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}
