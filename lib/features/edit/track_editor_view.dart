import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/experimental.dart';
import '../../app/providers.dart';
import '../../data/db/enums.dart';
import '../../data/repositories/edit_repository.dart';
import '../../domain/models/library_views.dart' show ArtistRef;
import '../../widgets/artwork.dart';
import '../../widgets/empty_state.dart';
import 'artwork_chain_section.dart';
import 'copyright_field.dart';
import 'edit_widgets.dart';
import 'editor_save_state.dart';
import 'lyrics_section.dart';
import 'picture_section.dart' show AliasSection;
import '../../app/screen_size.dart';

/// Everything about one track that a person can change, credits included.
class TrackEditorView extends ConsumerWidget {
  const TrackEditorView({
    super.key,
    required this.trackId,
    required this.onBack,
    required this.saveState,
    this.onOpenAlbum,
    this.onOpenArtist,
  });

  final int trackId;
  final VoidCallback onBack;

  /// Bridges the form's dirty/saving state to [TrackEditorChrome], which is
  /// built outside this widget's own subtree -- see `AppShell._editTrack`.
  final EditorSaveState saveState;

  /// Where the picture chain's album and artist cards go when tapped.
  final void Function(int albumId)? onOpenAlbum;
  final void Function(int artistId)? onOpenArtist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final track = ref.watch(trackEditProvider(trackId));

    return track.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyState(
        icon: Icons.error_outline,
        title: 'Could not load that track',
        message: '$error',
      ),
      data: (edit) => edit == null
          ? EmptyState(
              icon: Icons.music_off_outlined,
              title: 'That track is gone',
              message: 'It may have been removed by a rescan.',
              action:
                  FilledButton(onPressed: onBack, child: const Text('Back')),
            )
          : _Editor(
              key: ValueKey(edit.id),
              edit: edit,
              onBack: onBack,
              saveState: saveState,
              onOpenAlbum: onOpenAlbum,
              onOpenArtist: onOpenArtist,
            ),
    );
  }
}

/// A track editor's identity (art, title, review state) and Save button,
/// merged into the window's title bar. See [AppShell].
///
/// A [ConsumerWidget] rather than taking the track's title as a parameter:
/// the chrome is built before the page's own data has necessarily loaded,
/// so it watches [trackEditProvider] itself. [saveState] is what actually
/// drives the Save button, since "is the form dirty" lives in the editor's
/// own widget state, not in a provider.
class TrackEditorChrome extends ConsumerWidget {
  const TrackEditorChrome({
    super.key,
    required this.trackId,
    required this.onBack,
    required this.saveState,
  });

  final int trackId;
  final VoidCallback onBack;
  final EditorSaveState saveState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edit = ref.watch(trackEditProvider(trackId)).value;
    final theme = Theme.of(context);

    return ListenableBuilder(
      listenable: saveState,
      builder: (context, _) => Row(
        children: [
          IconButton(
            tooltip: 'Back',
            onPressed: onBack,
            icon: const Icon(Icons.arrow_back),
          ),
          const SizedBox(width: 8),
          if (edit == null)
            const Spacer()
          else ...[
            Artwork(
              storedPath: edit.imagePath,
              size: 36,
              borderRadius: 6,
              fallbackSeed: edit.albumTitle ?? edit.title,
              fallbackIcon: Icons.music_note_outlined,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    edit.title,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    edit.isVerified ? 'reviewed' : 'not reviewed yet',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(width: 12),
          FilledButton.icon(
            onPressed: saveState.saving || !saveState.dirty
                ? null
                : saveState.onSave,
            icon: const Icon(Icons.check, size: 18),
            label: const Text('Save'),
          ),
        ],
      ),
    );
  }
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor({
    super.key,
    required this.edit,
    required this.onBack,
    required this.saveState,
    this.onOpenAlbum,
    this.onOpenArtist,
  });

  final TrackEdit edit;
  final VoidCallback onBack;
  final void Function(int albumId)? onOpenAlbum;
  final void Function(int artistId)? onOpenArtist;
  final EditorSaveState saveState;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final TextEditingController _title;
  late final TextEditingController _sortTitle;
  late final TextEditingController _trackNo;
  late final TextEditingController _discNo;
  late final TextEditingController _year;

  /// The credits as the editor has them, which may differ from what is stored
  /// until Save. Held as a list because the order is part of the meaning.
  late List<CreditEdit> _credits;

  /// The album the editor has. Held separately from [TrackEdit] because it can
  /// be changed here, including to an album that did not exist a moment ago.
  late int? _albumId;
  late String? _albumTitle;

  /// The franchise the form has the song filed under itself, which may differ
  /// from what is stored until Save. Null for a song that follows its album.
  late int? _copyrightId;
  late String? _copyrightName;

  /// Who the song is about, as the form has it.
  late List<ArtistRef> _subjects;

  var _saving = false;

  @override
  void initState() {
    super.initState();
    final edit = widget.edit;
    _title = TextEditingController(text: edit.title);
    _sortTitle = TextEditingController(text: edit.sortTitle ?? '');
    _trackNo = TextEditingController(text: edit.trackNo?.toString() ?? '');
    _discNo = TextEditingController(text: edit.discNo?.toString() ?? '');
    _year = TextEditingController(text: edit.releaseYear?.toString() ?? '');
    _credits = [...edit.credits];
    _albumId = edit.albumId;
    _albumTitle = edit.albumTitle;
    _copyrightId = edit.copyrightId;
    _copyrightName = edit.copyrightName;
    _subjects = [...edit.subjects];
    for (final controller in [
      _title,
      _sortTitle,
      _trackNo,
      _discNo,
      _year,
    ]) {
      controller.addListener(_onFieldChanged);
    }
  }

  /// Rebuilds as the fields are typed in.
  ///
  /// A TextEditingController changing does not rebuild the widget that owns it,
  /// so without this the Save button never notices the form is dirty and stays
  /// disabled however much is typed.
  void _onFieldChanged() => setState(() {});


  @override
  void dispose() {
    _title.dispose();
    _sortTitle.dispose();
    _trackNo.dispose();
    _discNo.dispose();
    _year.dispose();
    super.dispose();
  }

  bool get _creditsChanged {
    final stored = widget.edit.credits;
    if (stored.length != _credits.length) return true;
    for (var i = 0; i < stored.length; i++) {
      if (stored[i].artistId != _credits[i].artistId ||
          stored[i].role != _credits[i].role) {
        return true;
      }
    }
    return false;
  }

  bool get _subjectsChanged {
    final stored = widget.edit.subjects;
    if (stored.length != _subjects.length) return true;
    for (var i = 0; i < stored.length; i++) {
      if (stored[i].id != _subjects[i].id) return true;
    }
    return false;
  }

  bool get _dirty {
    final edit = widget.edit;
    return _title.text.trim() != edit.title ||
        _sortTitle.text.trim() != (edit.sortTitle ?? '') ||
        _trackNo.text.trim() != (edit.trackNo?.toString() ?? '') ||
        _discNo.text.trim() != (edit.discNo?.toString() ?? '') ||
        _year.text.trim() != (edit.releaseYear?.toString() ?? '') ||
        _albumId != edit.albumId ||
        _copyrightId != edit.copyrightId ||
        _creditsChanged ||
        _subjectsChanged;
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final repository = ref.read(editRepositoryProvider);
      await repository.saveTrack(
        widget.edit.id,
        title: _title.text,
        sortTitle: _sortTitle.text,
        trackNo: int.tryParse(_trackNo.text.trim()),
        discNo: int.tryParse(_discNo.text.trim()),
        releaseYear: int.tryParse(_year.text.trim()),
      );
      if (_albumId != widget.edit.albumId) {
        await repository.setTrackAlbum(widget.edit.id, _albumId);
      }
      if (_copyrightId != widget.edit.copyrightId) {
        await ref
            .read(copyrightRepositoryProvider)
            .setTrackCopyright(widget.edit.id, _copyrightId);
      }
      if (_creditsChanged) {
        await repository.setTrackCredits(widget.edit.id, [
          for (final credit in _credits)
            (
              artistId: credit.artistId,
              role: credit.role,
              creditedAs: credit.creditedAs,
            ),
        ]);
      }
      if (_subjectsChanged) {
        await repository.setTrackSubjects(
          widget.edit.id,
          [for (final subject in _subjects) subject.id],
        );
      }
      if (mounted) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Saved')),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.edit;

    // After every build, not during it: notifying the chrome's Save button
    // mid-build risks tripping Flutter's "setState during build" guard, and
    // a one-frame-later sync is not something anyone typing can notice.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.saveState.update(
        dirty: _dirty,
        saving: _saving,
        onSave: _saving || !_dirty ? null : _save,
      );
    });

    return Column(
      children: [
        Expanded(
          child: Align(
            alignment: Alignment.topCenter,
            child: ConstrainedBox(
              constraints: const BoxConstraints(maxWidth: 900),
              child: ListView(
                padding: EdgeInsets.fromLTRB(pageMargin(context), 8, pageMargin(context), 40),
                children: [
                  EditSection(
                    title: 'Track',
                    child: Wrap(
                      spacing: 12,
                      runSpacing: 12,
                      children: [
                        EditField(
                          controller: _title,
                          label: 'Title',
                          width: 360,
                        ),
                        EditField(
                          controller: _sortTitle,
                          label: 'Sort title',
                          width: 240,
                        ),
                        EditField(
                          controller: _trackNo,
                          label: 'Track',
                          width: 100,
                          keyboardType: TextInputType.number,
                        ),
                        EditField(
                          controller: _discNo,
                          label: 'Disc',
                          width: 100,
                          keyboardType: TextInputType.number,
                        ),
                        EditField(
                          controller: _year,
                          label: 'Year',
                          width: 120,
                          keyboardType: TextInputType.number,
                        ),
                      ],
                    ),
                  ),
                  _albumSection(),
                  CopyrightFieldSection(
                    subtitle: 'The anime, game or series this song is from, '
                        'when that is not its album\'s. A character credited '
                        'on it counts as well, without anything being set '
                        'here.',
                    name: _copyrightName,
                    // What it follows meanwhile. Only while it has none of its
                    // own, and only the album as the form has it: moving the
                    // song to another album unsaved leaves this a guess.
                    followedName:
                        _albumId == edit.albumId ? edit.albumCopyrightName : null,
                    enabled: !_saving,
                    onChoose: _pickCopyright,
                    onClear: () => setState(() {
                      _copyrightId = null;
                      _copyrightName = null;
                    }),
                  ),
                  TrackArtworkChainSection(
                    trackId: edit.id,
                    trackTitle: edit.title,
                    onOpenAlbum: widget.onOpenAlbum,
                    onOpenArtist: widget.onOpenArtist,
                  ),
                  AliasSection(
                    title: 'Other titles',
                    subtitle: 'Alternative titles that should find this track: '
                        'a native script title, a romanisation, or a name it '
                        'is better known by.',
                    aliases: edit.aliases,
                    emptyMessage: 'No other titles yet.',
                    addLabel: 'Add a title',
                    enabled: !_saving,
                    sourceName: _title.text,
                    onAdd: (alias, kind) => ref
                        .read(editRepositoryProvider)
                        .addTrackAlias(edit.id, alias, kind: kind),
                    onRemove: (id) =>
                        ref.read(editRepositoryProvider).removeTrackAlias(id),
                  ),
                  _creditsSection(),
                  if (experimentalFranchises) _subjectsSection(),
                  LyricsSection(trackId: edit.id),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _creditsSection() {
    return EditSection(
      title: 'Credits',
      subtitle: 'Every artist on this track, and what they did. The order is '
          'the order they are shown in.',
      trailing: FilledButton.tonalIcon(
        onPressed: _saving ? null : _addCredit,
        icon: const Icon(Icons.person_add_outlined, size: 18),
        label: const Text('Add'),
      ),
      child: _credits.isEmpty
          ? Text(
              'No credits. A track with no artist is findable only by its '
              'title, which is rarely what you want.',
              style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                    color: Theme.of(context).colorScheme.onSurfaceVariant,
                  ),
            )
          : Column(
              children: [
                for (var i = 0; i < _credits.length; i++)
                  Padding(
                    padding: const EdgeInsets.only(bottom: 8),
                    child: _creditRow(
                      who: [
                        const Icon(Icons.person_outline, size: 20),
                        const SizedBox(width: 12),
                        Expanded(
                          child: Text(
                            _credits[i].creditedAs == null ||
                                    _credits[i].creditedAs == _credits[i].name
                                ? _credits[i].name
                                : '${_credits[i].name} '
                                    '(as ${_credits[i].creditedAs})',
                          ),
                        ),
                      ],
                      role: DropdownButtonFormField<CreditRole>(
                        isExpanded: true,
                        initialValue: _credits[i].role,
                        decoration: const InputDecoration(
                          isDense: true,
                          border: OutlineInputBorder(),
                        ),
                        items: [
                          for (final role in CreditRole.values)
                            DropdownMenuItem(
                              value: role,
                              child: Text(creditRoleLabel(role)),
                            ),
                        ],
                        onChanged: _saving
                            ? null
                            : (value) => setState(() {
                                  if (value != null) {
                                    _credits[i] =
                                        _credits[i].withRole(value);
                                  }
                                }),
                      ),
                      remove: IconButton(
                        tooltip: 'Remove',
                        onPressed: _saving
                            ? null
                            : () => setState(() => _credits.removeAt(i)),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                    ),
                  ),
              ],
            ),
    );
  }

  /// One credit on a line: who, what they did, and the cross that takes it off.
  /// On a phone what they did goes under who, which is otherwise cut to a few
  /// letters.
  Widget _creditRow({
    required List<Widget> who,
    required Widget role,
    required Widget remove,
  }) {
    if (isCompact(context)) {
      return Column(
        children: [
          Row(children: [...who, remove]),
          Padding(padding: const EdgeInsets.only(left: 32, bottom: 8), child: role),
        ],
      );
    }
    return Row(
      children: [
        ...who,
        const SizedBox(width: 12),
        SizedBox(width: 200, child: role),
        remove,
      ],
    );
  }

  /// Who the song is about: a character's theme, a boss's music. Not a
  /// credit, so it is kept apart from them.
  Widget _subjectsSection() {
    final theme = Theme.of(context);
    return EditSection(
      key: const Key('theme-of'),
      title: 'Theme of',
      subtitle: 'Who this song is about, when that is not who sings it: a '
          'character\'s theme, a boss\'s music. It shows on the franchise\'s '
          'Cast without counting as one of their songs.',
      trailing: FilledButton.tonalIcon(
        onPressed: _saving ? null : _addSubject,
        icon: const Icon(Icons.add, size: 18),
        label: const Text('Add'),
      ),
      child: _subjects.isEmpty
          ? Text(
              'About no one in particular.',
              style: theme.textTheme.bodyMedium?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            )
          : Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (final subject in _subjects)
                  InputChip(
                    key: ValueKey('theme-of-${subject.id}'),
                    avatar: Artwork(
                      storedPath: subject.imagePath,
                      size: 24,
                      borderRadius: 12,
                      fallbackSeed: subject.name,
                      fallbackIcon: Icons.person_outline,
                    ),
                    label: Text(subject.name),
                    onDeleted: _saving
                        ? null
                        : () => setState(() => _subjects = [
                              for (final s in _subjects)
                                if (s.id != subject.id) s,
                            ]),
                    deleteButtonTooltipMessage: 'Remove',
                  ),
              ],
            ),
    );
  }

  Future<void> _addSubject() async {
    final picked = await pickArtist(
      context,
      ref,
      title: 'Who is ${widget.edit.title} about?',
      exclude: {for (final subject in _subjects) subject.id},
    );
    if (picked == null) return;
    setState(() {
      _subjects = [
        ..._subjects,
        ArtistRef(id: picked.id, name: picked.name),
      ];
    });
  }

  Widget _albumSection() {
    final theme = Theme.of(context);
    final phone = isCompact(context);
    final buttons = [
      if (_albumId != null)
        TextButton(
          onPressed: _saving
              ? null
              : () => setState(() {
                    _albumId = null;
                    _albumTitle = null;
                  }),
          child: const Text('Remove from album'),
        ),
      const SizedBox(width: 8),
      OutlinedButton.icon(
        onPressed: _saving ? null : _pickAlbum,
        icon: const Icon(Icons.edit_outlined, size: 18),
        label: Text(_albumId == null ? 'Choose an album' : 'Change'),
      ),
    ];
    final which = Row(
      children: [
        Icon(
          _albumId == null ? Icons.music_note_outlined : Icons.album_outlined,
          size: 20,
        ),
        const SizedBox(width: 12),
        Expanded(
          child: Text(
            _albumTitle ?? 'No album — a loose single',
            style: _albumId == null
                ? theme.textTheme.bodyMedium
                    ?.copyWith(color: theme.colorScheme.onSurfaceVariant)
                : theme.textTheme.bodyMedium,
          ),
        ),
        if (!phone) ...[const SizedBox(width: 12), ...buttons],
      ],
    );

    return EditSection(
      title: 'Album',
      subtitle: 'Which release this track belongs to. Moving it here changes '
          'where it is listed and whose sleeve it borrows.',
      child: phone
          ? Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                which,
                const SizedBox(height: 8),
                Row(
                  mainAxisAlignment: MainAxisAlignment.end,
                  children: buttons,
                ),
              ],
            )
          : which,
    );
  }

  Future<void> _pickCopyright() async {
    final picked = await pickCopyright(
      context,
      ref,
      title: 'Copyright for ${widget.edit.title}',
    );
    if (picked == null) return;
    setState(() {
      _copyrightId = picked.id;
      _copyrightName = picked.name;
    });
  }

  Future<void> _pickAlbum() async {
    final picked = await pickAlbum(
      context,
      ref,
      title: 'Album for ${widget.edit.title}',
    );
    if (picked == null) return;
    setState(() {
      _albumId = picked.id;
      _albumTitle = picked.title;
    });
  }

  Future<void> _addCredit() async {
    final picked = await pickArtist(
      context,
      ref,
      title: 'Add a credit to ${widget.edit.title}',
      exclude: {for (final credit in _credits) credit.artistId},
    );
    if (picked == null) return;
    setState(() {
      _credits = [
        ..._credits,
        CreditEdit(
          artistId: picked.id,
          name: picked.name,
          role: CreditRole.mainArtist,
        ),
      ];
    });
  }
}
