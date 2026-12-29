import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart';
import '../../data/repositories/edit_repository.dart';
import 'link_icon.dart';
import 'link_visuals.dart';
import '../../app/screen_size.dart';
import '../../l10n/tr.dart';

/// Add, edit, reorder or remove an artist's external links.
///
/// Reached from the link icon on the artist page rather than from the
/// artist-editing form: unlike a name or a note, a link is not part of what
/// gets batched under that form's own Save -- it is closer to a tag, written
/// as soon as it changes. Living in its own dialog means it can do that
/// without looking out of place next to fields that wait for Save.
///
/// There is no "Kind" picker to fill in by hand. Typing or pasting a URL
/// infers it from the domain, live, and the site buttons under the list start
/// a link of their kind. The + in the title adds a plain website, the one
/// link that is not a page on a site the app knows.
///
/// The order here is the order of the badges on the artist page: each row's
/// handle drags it, and the order is written as soon as it is dropped.
class ArtistLinksDialog extends ConsumerWidget {
  const ArtistLinksDialog({
    super.key,
    required this.artistId,
    required this.artistName,
  });

  final int artistId;
  final String artistName;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final links = ref.watch(artistLinksProvider(artistId)).value ?? const [];
    final theme = Theme.of(context);

    return AlertDialog(
      title: Row(
        children: [
          Expanded(child: Text(tr('Links'))),
          IconButton(
            tooltip: tr('Add a website'),
            onPressed: () => _addLink(ref, LinkKind.website),
            icon: const Icon(Icons.add),
          ),
        ],
      ),
      content: SizedBox(
        width: 560,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            if (links.isEmpty)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Text(
                  tr('No links yet. Pick a site below, or add a website with +.'),
                  style: theme.textTheme.bodySmall?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              )
            else
              Flexible(
                child: _LinkList(artistId: artistId, links: links),
              ),
            const SizedBox(height: 12),
            _Presets(onAdd: (kind) => _addLink(ref, kind)),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Done')),
        ),
      ],
    );
  }

  /// Adds a new row already set to [kind], pre-filled with a real guess where
  /// the site's own pattern makes one guessable, and focused so it is ready
  /// to correct or accept immediately.
  Future<void> _addLink(WidgetRef ref, LinkKind kind) async {
    final repository = ref.read(editRepositoryProvider);
    final suggestion = linkKindSuggestion(kind, artistName) ??
        // Not every kind has a guessable pattern (Spotify and the like address
        // an artist by an opaque id) -- a bare scheme is still a real starting
        // point to edit, rather than an empty field that looks unfinished.
        'https://';
    final id = await repository.addArtistLink(
      artistId,
      suggestion,
      kind: kind,
    );
    if (id != null) _LinkRow.focusOnNextBuild(id);
  }
}

/// The site buttons, in [linkPresetGroups]' three groups: the music sites on
/// the header's line, the social sites and the rest on the line under them
/// with a dot between. Not named on screen -- the grouping is there to be
/// scanned, not read.
class _Presets extends StatelessWidget {
  const _Presets({required this.onAdd});

  final ValueChanged<LinkKind> onAdd;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final [music, social, rest] = linkPresetGroups;

    final heading =
        Text(tr('Add from a site'), style: theme.textTheme.labelMedium);
    final buttons = Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Wrap(
          // The buttons' own padding is the gap between them.
          runSpacing: 2,
          children: [for (final kind in music) _preset(kind)],
        ),
        const SizedBox(height: 2),
        Wrap(
          // The buttons' own padding is the gap between them.
          runSpacing: 2,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            for (final kind in social) _preset(kind),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6),
              child: Container(
                key: const Key('link-preset-separator'),
                width: 4,
                height: 4,
                decoration: BoxDecoration(
                  shape: BoxShape.circle,
                  color: theme.colorScheme.outline,
                ),
              ),
            ),
            for (final kind in rest) _preset(kind),
          ],
        ),
      ],
    );

    if (isCompact(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [heading, const SizedBox(height: 4), buttons],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Padding(
          // Centred on the first line of buttons, which are 34 high.
          padding: const EdgeInsets.only(top: 8),
          child: heading,
        ),
        const SizedBox(width: 12),
        Expanded(child: buttons),
      ],
    );
  }

  Widget _preset(LinkKind kind) => Tooltip(
        message: linkKindLabel(kind),
        child: InkWell(
          onTap: () => onAdd(kind),
          borderRadius: BorderRadius.circular(8),
          child: Padding(
            padding: const EdgeInsets.all(6),
            child: LinkKindIcon(kind: kind),
          ),
        ),
      );
}

/// The saved links, in their order, each with a handle to drag it by.
class _LinkList extends ConsumerStatefulWidget {
  const _LinkList({required this.artistId, required this.links});

  final int artistId;
  final List<LinkRow> links;

  @override
  ConsumerState<_LinkList> createState() => _LinkListState();
}

class _LinkListState extends ConsumerState<_LinkList> {
  /// The order just dropped, until the database's own list catches up.
  ///
  /// Without it a dropped row jumps back to where it was for the moment the
  /// write takes, then forward again when the stream delivers the new order.
  List<int>? _dropped;

  List<LinkRow> get _shown {
    final links = widget.links;
    final dropped = _dropped;
    if (dropped == null) return links;
    final byId = {for (final link in links) link.id: link};
    if (dropped.length != links.length || !dropped.every(byId.containsKey)) {
      // A link came or went meanwhile: the stream's own list is the truth.
      _dropped = null;
      return links;
    }
    if ([for (final link in links) link.id].join(',') == dropped.join(',')) {
      _dropped = null;
      return links;
    }
    return [for (final id in dropped) byId[id]!];
  }

  void _onReorder(int from, int to) {
    final ids = [for (final link in _shown) link.id];
    if (to > from) to -= 1;
    if (from == to) return;
    ids.insert(to, ids.removeAt(from));
    setState(() => _dropped = ids);
    ref.read(editRepositoryProvider).reorderArtistLinks(widget.artistId, ids);
  }

  @override
  Widget build(BuildContext context) {
    final links = _shown;
    return ReorderableListView.builder(
      shrinkWrap: true,
      // Each row has its own handle; the default would add a second one at
      // the trailing end, and on desktop make the whole row a drag target
      // that fights text selection in the fields.
      buildDefaultDragHandles: false,
      itemCount: links.length,
      onReorder: _onReorder,
      itemBuilder: (context, index) => _LinkRow(
        key: ValueKey(links[index].id),
        link: links[index],
        index: index,
      ),
    );
  }
}

/// One saved link: a handle to drag it by, the URL with an icon inside it
/// that follows what is typed, an optional label, and a way to remove it.
class _LinkRow extends ConsumerStatefulWidget {
  const _LinkRow({super.key, required this.link, required this.index});

  final LinkRow link;

  /// Its place in the list, which the drag handle reports.
  final int index;

  /// The row a preset button just created, so it can claim focus once it
  /// exists -- there is no row to focus until the provider stream this
  /// dialog watches actually delivers it.
  static int? _pendingFocus;
  static void focusOnNextBuild(int linkId) => _pendingFocus = linkId;

  @override
  ConsumerState<_LinkRow> createState() => _LinkRowState();
}

class _LinkRowState extends ConsumerState<_LinkRow> {
  late final _url = TextEditingController(text: widget.link.url);
  late final _label = TextEditingController(text: widget.link.label ?? '');
  final _urlFocus = FocusNode();
  final _labelFocus = FocusNode();
  late LinkKind _kind = widget.link.kind;

  @override
  void initState() {
    super.initState();
    for (final focus in [_urlFocus, _labelFocus]) {
      focus.addListener(() {
        if (!focus.hasFocus) _commit();
      });
    }
    if (_LinkRow._pendingFocus == widget.link.id) {
      _LinkRow._pendingFocus = null;
      // A frame late: the field has to exist before it can take focus, and
      // this row is being built for the first time in the same frame that
      // created it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) {
          _urlFocus.requestFocus();
          _url.selection = TextSelection(
            baseOffset: 0,
            extentOffset: _url.text.length,
          );
        }
      });
    }
  }

  @override
  void dispose() {
    _url.dispose();
    _label.dispose();
    _urlFocus.dispose();
    _labelFocus.dispose();
    super.dispose();
  }

  Future<void> _commit() async {
    final url = _url.text.trim();
    // A cleared field is an in-progress edit, not a request to blank out a
    // saved link -- removing is what the close button is for.
    if (url.isEmpty) return;
    await ref.read(editRepositoryProvider).updateArtistLink(
          widget.link.id,
          url: url,
          kind: _kind,
          label: _label.text.trim().isEmpty ? null : _label.text.trim(),
        );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    // The favicon is the saved address's. While the field says something
    // else the row shows the plain icon for what is typed, rather than
    // fetching a page per keystroke.
    final typed = _url.text.trim();
    final address = TextField(
      controller: _url,
      focusNode: _urlFocus,
      onChanged: (value) =>
          setState(() => _kind = inferLinkKind(value)),
      onSubmitted: (_) => _commit(),
      decoration: InputDecoration(
        isDense: true,
        hintText: 'https://...',
        border: const OutlineInputBorder(),
        prefixIcon: Padding(
          padding: const EdgeInsets.only(left: 9, right: 8),
          child: LinkIcon(
            kind: _kind,
            url: typed == widget.link.url ? typed : null,
            size: 20,
          ),
        ),
        prefixIconConstraints: const BoxConstraints(),
      ),
    );
    final label = TextField(
      controller: _label,
      focusNode: _labelFocus,
      onSubmitted: (_) => _commit(),
      decoration: InputDecoration(
        isDense: true,
        hintText: tr('Label'),
        border: OutlineInputBorder(),
      ),
    );
    return Padding(
      padding: const EdgeInsets.only(bottom: 8),
      child: Row(
        children: [
          ReorderableDragStartListener(
            index: widget.index,
            child: MouseRegion(
              cursor: SystemMouseCursors.grab,
              child: Tooltip(
                message: tr('Drag to reorder'),
                child: Padding(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 2,
                    vertical: 8,
                  ),
                  child: Icon(
                    Icons.drag_indicator,
                    size: 20,
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(width: 6),
          // The label under the address on a phone: side by side, neither shows
          // enough to be read.
          if (isCompact(context))
            Expanded(
              child: Column(
                children: [address, const SizedBox(height: 6), label],
              ),
            )
          else ...[
            Expanded(flex: 3, child: address),
            const SizedBox(width: 8),
            Expanded(child: label),
          ],
          IconButton(
            tooltip: tr('Remove'),
            onPressed: () =>
                ref.read(editRepositoryProvider).removeArtistLink(
                      widget.link.id,
                    ),
            icon: const Icon(Icons.close, size: 18),
          ),
        ],
      ),
    );
  }
}
