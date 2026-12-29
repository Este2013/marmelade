import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart';
import '../../widgets/time_text.dart';
import '../../l10n/tr.dart';

/// A titled block on an editor page.
class EditSection extends StatelessWidget {
  const EditSection({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
    this.trailing,
  });

  final String title;
  final String? subtitle;
  final Widget child;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Card(
      margin: const EdgeInsets.only(bottom: 16),
      clipBehavior: Clip.antiAlias,
      child: Padding(
        padding: const EdgeInsets.all(20),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(title, style: theme.textTheme.titleMedium),
                      if (subtitle != null) ...[
                        const SizedBox(height: 4),
                        Text(
                          subtitle!,
                          style: theme.textTheme.bodySmall?.copyWith(
                            color: theme.colorScheme.onSurfaceVariant,
                          ),
                        ),
                      ],
                    ],
                  ),
                ),
                if (trailing != null) ...[const SizedBox(width: 12), trailing!],
              ],
            ),
            const SizedBox(height: 16),
            child,
          ],
        ),
      ),
    );
  }
}

/// A titled part of a card, for a card that holds more than one thing: the
/// heading, a line saying what it is for, and what it holds -- without a card of
/// its own, which is the point.
class EditSubsection extends StatelessWidget {
  const EditSubsection({
    super.key,
    required this.title,
    required this.child,
    this.subtitle,
  });

  final String title;
  final String? subtitle;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(title, style: theme.textTheme.titleSmall),
        if (subtitle != null) ...[
          const SizedBox(height: 4),
          Text(
            subtitle!,
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ],
        const SizedBox(height: 12),
        child,
      ],
    );
  }
}

/// A labelled text field sized for a form row.
class EditField extends StatelessWidget {
  const EditField({
    super.key,
    required this.controller,
    required this.label,
    this.hint,
    this.width,
    this.maxLines = 1,
    this.keyboardType,
    this.onSubmitted,
    this.focusNode,
  });

  final TextEditingController controller;
  final String label;
  final String? hint;
  final double? width;
  final int maxLines;
  final TextInputType? keyboardType;
  final ValueChanged<String>? onSubmitted;

  /// For a caller that needs to move the caret here itself.
  final FocusNode? focusNode;

  @override
  Widget build(BuildContext context) {
    final field = TextField(
      controller: controller,
      focusNode: focusNode,
      maxLines: maxLines,
      keyboardType: keyboardType,
      onSubmitted: onSubmitted,
      decoration: InputDecoration(
        labelText: label,
        hintText: hint,
        isDense: true,
        border: const OutlineInputBorder(),
      ),
    );
    return width == null ? field : SizedBox(width: width, child: field);
  }
}

/// The outcome of picking an artist.
typedef PickedArtist = ({int id, String name, ArtistKind kind, int trackCount});

/// An artist worth offering before anything is typed, and how much of the
/// thing being edited they are already on.
typedef ArtistSuggestion = ({PickedArtist artist, int appearances});

/// Asks for an artist by name, searching names and aliases.
///
/// Returns null when dismissed. [exclude] keeps an artist from being offered
/// where it would make no sense -- a group as its own member, or an artist as
/// the thing it is being merged into.
///
/// [suggestions] fills the dialog before a key is pressed, for the callers
/// that can narrow the answer down themselves: the artists already credited
/// on an album's tracks are almost always where its album artist comes from,
/// so making it typed out from scratch is work the library did not need to
/// ask for. Loaded when the dialog opens rather than before it, so offering
/// them never delays it appearing. Searching replaces them -- once a query is
/// typed, it is the question being asked.
Future<PickedArtist?> pickArtist(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  Set<int> exclude = const {},
  Future<List<ArtistSuggestion>> Function()? suggestions,
  String suggestionsLabel = 'Already on this release',
}) {
  return showDialog<PickedArtist>(
    context: context,
    builder: (context) => _ArtistPickerDialog(
      title: title,
      exclude: exclude,
      ref: ref,
      suggestions: suggestions,
      suggestionsLabel: suggestionsLabel,
    ),
  );
}

class _ArtistPickerDialog extends StatefulWidget {
  const _ArtistPickerDialog({
    required this.title,
    required this.exclude,
    required this.ref,
    this.suggestions,
    required this.suggestionsLabel,
  });

  final String title;
  final Set<int> exclude;
  final WidgetRef ref;
  final Future<List<ArtistSuggestion>> Function()? suggestions;
  final String suggestionsLabel;

  @override
  State<_ArtistPickerDialog> createState() => _ArtistPickerDialogState();
}

class _ArtistPickerDialogState extends State<_ArtistPickerDialog> {
  final _controller = TextEditingController();
  List<PickedArtist> _results = const [];
  List<ArtistSuggestion> _suggestions = const [];
  var _searching = false;
  var _creating = false;

  @override
  void initState() {
    super.initState();
    _loadSuggestions();
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _loadSuggestions() async {
    final load = widget.suggestions;
    if (load == null) return;
    final found = await load();
    if (!mounted) return;
    setState(() => _suggestions = found);
  }

  Future<void> _search(String query) async {
    setState(() => _searching = true);
    final results = await widget.ref
        .read(editRepositoryProvider)
        .findArtists(query, exclude: widget.exclude);
    if (!mounted) return;
    setState(() {
      _results = results;
      _searching = false;
    });
  }

  /// True while nothing is typed, which is when suggestions are the answer.
  bool get _showingSuggestions =>
      _controller.text.trim().isEmpty && _suggestions.isNotEmpty;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              onChanged: _search,
              decoration: InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: tr('Search by name or alias'),
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(child: _body(theme)),
            // Offered whenever what is typed is not already an exact match.
            // Needing an artist who does not exist yet is the normal case when
            // correcting a credit, and leaving the editor to go and create one
            // first loses whatever else was being typed.
            if (_canCreate) ...[
              const Divider(height: 20),
              _CreateRow(
                name: _controller.text.trim(),
                busy: _creating,
                label: 'artist',
                onCreate: _create,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    );
  }

  /// What fills the dialog: the suggestions until a query is typed, then the
  /// results of that query.
  Widget _body(ThemeData theme) {
    if (_showingSuggestions) {
      return ListView(
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(4, 0, 4, 4),
            child: Text(
              tr(widget.suggestionsLabel),
              style: theme.textTheme.labelMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
          for (final suggestion in _suggestions)
            _artistTile(
              suggestion.artist,
              // How much of the release they are on, which is what separates
              // the act whose record it is from a guest on one song.
              subtitle: tr('on {0} of this release', [pluralize(suggestion.appearances, 'track')]),
            ),
        ],
      );
    }

    if (_results.isEmpty) {
      return Center(
        child: Text(
          _controller.text.trim().isEmpty
              ? tr('Start typing to find an artist.')
              : _searching
                  ? tr('Searching...')
                  : tr('Nothing matches that.'),
          style: theme.textTheme.bodyMedium?.copyWith(
            color: theme.colorScheme.onSurfaceVariant,
          ),
        ),
      );
    }

    return ListView.builder(
      itemCount: _results.length,
      itemBuilder: (context, index) => _artistTile(
        _results[index],
        subtitle: pluralize(_results[index].trackCount, 'track'),
      ),
    );
  }

  Widget _artistTile(PickedArtist artist, {required String subtitle}) {
    return ListTile(
      dense: true,
      leading: Icon(
        artist.kind == ArtistKind.group || artist.kind == ArtistKind.orchestra
            ? Icons.groups_outlined
            : Icons.person_outline,
      ),
      title: Text(artist.name),
      subtitle: Text(subtitle),
      onTap: () => Navigator.of(context).pop(artist),
    );
  }

  /// Whether what is typed is worth offering to create.
  bool get _canCreate {
    final typed = _controller.text.trim();
    if (typed.isEmpty || _searching) return false;
    // An exact match exists, so a second artist with that name would be a
    // duplicate nobody could tell apart.
    return !_results.any(
      (artist) => artist.name.toLowerCase() == typed.toLowerCase(),
    );
  }

  Future<void> _create() async {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    setState(() => _creating = true);
    final id = await widget.ref.read(editRepositoryProvider).createArtist(name);
    if (!mounted) return;
    Navigator.of(context).pop((
      id: id,
      name: name,
      kind: ArtistKind.unknown,
      trackCount: 0,
    ));
  }
}

/// The outcome of picking an album.
typedef PickedAlbum = ({int id, String title, String? artistName});

/// Asks for an album by title, and offers to create one that does not exist.
Future<PickedAlbum?> pickAlbum(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  Set<int> exclude = const {},
}) {
  return showDialog<PickedAlbum>(
    context: context,
    builder: (context) => _AlbumPickerDialog(
      title: title,
      exclude: exclude,
      ref: ref,
    ),
  );
}

class _AlbumPickerDialog extends StatefulWidget {
  const _AlbumPickerDialog({
    required this.title,
    required this.exclude,
    required this.ref,
  });

  final String title;
  final Set<int> exclude;
  final WidgetRef ref;

  @override
  State<_AlbumPickerDialog> createState() => _AlbumPickerDialogState();
}

class _AlbumPickerDialogState extends State<_AlbumPickerDialog> {
  final _controller = TextEditingController();
  List<PickedAlbum> _results = const [];
  var _searching = false;
  var _creating = false;

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search(String query) async {
    setState(() => _searching = true);
    final results = await widget.ref
        .read(editRepositoryProvider)
        .findAlbums(query, exclude: widget.exclude);
    if (!mounted) return;
    setState(() {
      _results = [
        for (final album in results)
          (id: album.id, title: album.title, artistName: album.artistName),
      ];
      _searching = false;
    });
  }

  bool get _canCreate {
    final typed = _controller.text.trim();
    if (typed.isEmpty || _searching) return false;
    return !_results.any(
      (album) => album.title.toLowerCase() == typed.toLowerCase(),
    );
  }

  Future<void> _create() async {
    final title = _controller.text.trim();
    if (title.isEmpty) return;
    setState(() => _creating = true);
    final id = await widget.ref.read(editRepositoryProvider).createAlbum(title);
    if (!mounted) return;
    Navigator.of(context).pop((id: id, title: title, artistName: null));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              onChanged: _search,
              decoration: InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: tr('Search by title or alias'),
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _results.isEmpty
                  ? Center(
                      child: Text(
                        _controller.text.trim().isEmpty
                            ? tr('Start typing to find an album.')
                            : _searching
                                ? tr('Searching...')
                                : tr('Nothing matches that.'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _results.length,
                      itemBuilder: (context, index) {
                        final album = _results[index];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.album_outlined),
                          title: Text(album.title),
                          subtitle: Text(album.artistName ?? tr('Unknown artist')),
                          onTap: () => Navigator.of(context).pop(album),
                        );
                      },
                    ),
            ),
            if (_canCreate) ...[
              const Divider(height: 20),
              _CreateRow(
                name: _controller.text.trim(),
                busy: _creating,
                label: 'album',
                onCreate: _create,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    );
  }
}

/// The outcome of picking a copyright.
typedef PickedCopyright = ({int id, String name});

/// Asks for a copyright by name or by another title it goes by, and offers to
/// create one that does not exist yet.
///
/// Lists every copyright before anything is typed: a library has a handful of
/// franchises, not thousands, and typing to find one of five is work the list
/// could do. Returns null when dismissed. [exclude] keeps one from being offered
/// where it makes no sense.
Future<PickedCopyright?> pickCopyright(
  BuildContext context,
  WidgetRef ref, {
  required String title,
  Set<int> exclude = const {},
}) {
  return showDialog<PickedCopyright>(
    context: context,
    builder: (context) => _CopyrightPickerDialog(
      title: title,
      exclude: exclude,
      ref: ref,
    ),
  );
}

class _CopyrightPickerDialog extends StatefulWidget {
  const _CopyrightPickerDialog({
    required this.title,
    required this.exclude,
    required this.ref,
  });

  final String title;
  final Set<int> exclude;
  final WidgetRef ref;

  @override
  State<_CopyrightPickerDialog> createState() => _CopyrightPickerDialogState();
}

class _CopyrightPickerDialogState extends State<_CopyrightPickerDialog> {
  final _controller = TextEditingController();
  List<({int id, String name, int characterCount})> _results = const [];
  var _searching = false;
  var _creating = false;

  @override
  void initState() {
    super.initState();
    // Everything, to start with.
    _search('');
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  Future<void> _search(String query) async {
    setState(() => _searching = true);
    final results = await widget.ref
        .read(copyrightRepositoryProvider)
        .find(query, exclude: widget.exclude);
    if (!mounted) return;
    setState(() {
      _results = results;
      _searching = false;
    });
  }

  /// Whether what is typed is worth offering to create: something is typed, and
  /// no copyright already goes by exactly that.
  bool get _canCreate {
    final typed = _controller.text.trim();
    if (typed.isEmpty || _searching) return false;
    return !_results.any(
      (copyright) => copyright.name.toLowerCase() == typed.toLowerCase(),
    );
  }

  Future<void> _create() async {
    final name = _controller.text.trim();
    if (name.isEmpty) return;
    setState(() => _creating = true);
    final id = await widget.ref.read(copyrightRepositoryProvider).create(name);
    if (!mounted) return;
    if (id == null) {
      // A name with nothing in it to be found by: say so instead of closing on
      // nothing.
      setState(() => _creating = false);
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(content: Text(tr('That name has nothing in it to go by.'))),
      );
      return;
    }
    Navigator.of(context).pop((id: id, name: name));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return AlertDialog(
      title: Text(widget.title),
      content: SizedBox(
        width: 460,
        height: 420,
        child: Column(
          children: [
            TextField(
              controller: _controller,
              autofocus: true,
              onChanged: _search,
              decoration: InputDecoration(
                prefixIcon: Icon(Icons.search),
                hintText: tr('Search by name or other title'),
                border: OutlineInputBorder(),
                isDense: true,
              ),
            ),
            const SizedBox(height: 12),
            Expanded(
              child: _results.isEmpty
                  ? Center(
                      child: Text(
                        _controller.text.trim().isEmpty
                            ? tr('No copyrights yet. Type a name to make one.')
                            : _searching
                                ? tr('Searching...')
                                : tr('Nothing matches that.'),
                        style: theme.textTheme.bodyMedium?.copyWith(
                          color: theme.colorScheme.onSurfaceVariant,
                        ),
                      ),
                    )
                  : ListView.builder(
                      itemCount: _results.length,
                      itemBuilder: (context, index) {
                        final copyright = _results[index];
                        return ListTile(
                          dense: true,
                          leading: const Icon(Icons.copyright_outlined),
                          title: Text(copyright.name),
                          subtitle: copyright.characterCount == 0
                              ? null
                              : Text(
                                  pluralize(copyright.characterCount, 'character'),
                                ),
                          onTap: () => Navigator.of(context).pop(
                            (id: copyright.id, name: copyright.name),
                          ),
                        );
                      },
                    ),
            ),
            if (_canCreate) ...[
              const Divider(height: 20),
              _CreateRow(
                name: _controller.text.trim(),
                busy: _creating,
                label: 'copyright',
                onCreate: _create,
              ),
            ],
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
      ],
    );
  }
}

/// The "create what I typed" row, shared by the pickers.
class _CreateRow extends StatelessWidget {
  const _CreateRow({
    required this.name,
    required this.busy,
    required this.label,
    required this.onCreate,
  });

  final String name;
  final bool busy;
  final String label;
  final VoidCallback onCreate;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);

    return Row(
      children: [
        Expanded(
          child: Text(
            tr('No {0} called "{1}" yet.', [label, name]),
            maxLines: 2,
            overflow: TextOverflow.ellipsis,
            style: theme.textTheme.bodySmall
                ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        const SizedBox(width: 12),
        FilledButton.tonalIcon(
          onPressed: busy ? null : onCreate,
          icon: busy
              ? const SizedBox(
                  width: 16,
                  height: 16,
                  child: CircularProgressIndicator(strokeWidth: 2),
                )
              : const Icon(Icons.add, size: 18),
          label: Text(tr('Create {0}', [label])),
        ),
      ],
    );
  }
}

/// A friendlier name for an artist kind.
String artistKindLabel(ArtistKind kind) => switch (kind) {
      ArtistKind.person => tr('Person'),
      ArtistKind.group => tr('Group'),
      ArtistKind.orchestra => tr('Orchestra'),
      ArtistKind.character => tr('Character'),
      ArtistKind.unknown => tr('Not set'),
    };

/// The icon an artist kind goes by, wherever one is picked or shown on its own.
///
/// One each, and none of them borrowed from something else a kind menu is next
/// to: a figure for a person, three for a group, a stack of notes for an
/// orchestra, the theatre's two masks for a fictional character -- the same mask
/// the editor gives the button that makes one -- and a question mark for the
/// artist nobody has said anything about.
IconData artistKindIcon(ArtistKind kind) => switch (kind) {
      ArtistKind.person => Icons.person_outline,
      ArtistKind.group => Icons.groups_outlined,
      ArtistKind.orchestra => Icons.library_music_outlined,
      ArtistKind.character => Icons.theater_comedy_outlined,
      ArtistKind.unknown => Icons.help_outline,
    };

/// A friendlier name for an alias kind.
String aliasKindLabel(AliasKind kind) => switch (kind) {
      AliasKind.alias => tr('Alias'),
      AliasKind.romanization => tr('Romanisation'),
      AliasKind.nativeScript => tr('Native script'),
      AliasKind.abbreviation => tr('Abbreviation'),
      AliasKind.misspelling => tr('Misspelling'),
      AliasKind.formerName => tr('Former name'),
      AliasKind.sortName => tr('Sort name'),
    };

/// A friendlier name for a credit role.
String creditRoleLabel(CreditRole role) => switch (role) {
      CreditRole.mainArtist => tr('Main artist'),
      CreditRole.featured => tr('Featured'),
      CreditRole.composer => tr('Composer'),
      CreditRole.lyricist => tr('Lyricist'),
      CreditRole.arranger => tr('Arranger'),
      CreditRole.producer => tr('Producer'),
      CreditRole.remixer => tr('Remixer'),
      CreditRole.vocalist => tr('Vocalist'),
      CreditRole.performer => tr('Performer'),
      CreditRole.conductor => tr('Conductor'),
      CreditRole.band => tr('Band'),
      CreditRole.originalArtist => tr('Original artist'),
      CreditRole.illustrator => tr('Illustrator'),
      CreditRole.mixEngineer => tr('Mix engineer'),
      CreditRole.masteringEngineer => tr('Mastering engineer'),
      CreditRole.other => tr('Other'),
    };
