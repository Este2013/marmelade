import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart';
import '../../data/repositories/copyright_repository.dart';
import '../../domain/models/library_views.dart';
import '../../widgets/artwork.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/time_text.dart';
import '../library/copyrights_view.dart' show confirmDeleteCopyright;
import 'crop_picture.dart' show cutSource;
import 'edit_widgets.dart';
import 'editor_save_state.dart';
import 'picture_section.dart';
import '../../app/screen_size.dart';

/// Everything about one franchise that a person can change: its name and notes,
/// its picture, the other titles it goes by, and which characters belong to it.
///
/// Its albums and songs are not listed here, because they are not edited here:
/// an album or a song is filed under a franchise from its own editor, and a
/// character's songs belong to it through the character.
class CopyrightEditorView extends ConsumerWidget {
  const CopyrightEditorView({
    super.key,
    required this.copyrightId,
    required this.onBack,
    required this.saveState,
    this.onOpenArtist,
  });

  final int copyrightId;
  final VoidCallback onBack;

  /// Bridges the form's dirty/saving state to [CopyrightEditorChrome], which is
  /// built outside this widget's own subtree -- see `AppShell._editCopyright`.
  final EditorSaveState saveState;
  final void Function(int artistId)? onOpenArtist;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final copyright = ref.watch(copyrightEditProvider(copyrightId));

    return copyright.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyState(
        icon: Icons.error_outline,
        title: 'Could not load that copyright',
        message: '$error',
      ),
      data: (edit) {
        if (edit == null) {
          return EmptyState(
            icon: Icons.copyright_outlined,
            title: 'That copyright is gone',
            message: 'It was deleted. Its characters, albums and songs are '
                'still in the library.',
            action: FilledButton(onPressed: onBack, child: const Text('Back')),
          );
        }
        return _Editor(
          key: ValueKey(edit.id),
          edit: edit,
          onBack: onBack,
          saveState: saveState,
          onOpenArtist: onOpenArtist,
        );
      },
    );
  }
}

/// A copyright editor's identity (picture, name, counts) and Save button, merged
/// into the window's title bar. See [AppShell].
class CopyrightEditorChrome extends ConsumerWidget {
  const CopyrightEditorChrome({
    super.key,
    required this.copyrightId,
    required this.onBack,
    required this.saveState,
  });

  final int copyrightId;
  final VoidCallback onBack;
  final EditorSaveState saveState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edit = ref.watch(copyrightEditProvider(copyrightId)).value;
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
              borderRadius: 8,
              fallbackSeed: edit.name,
              fallbackIcon: Icons.copyright,
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    edit.name,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                  Text(
                    '${pluralize(edit.characters.length, 'character')} · '
                    '${pluralize(edit.trackCount, 'track')}',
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
    this.onOpenArtist,
  });

  final CopyrightEdit edit;
  final VoidCallback onBack;
  final EditorSaveState saveState;
  final void Function(int artistId)? onOpenArtist;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final TextEditingController _name;
  late final TextEditingController _description;
  var _saving = false;

  @override
  void initState() {
    super.initState();
    final edit = widget.edit;
    _name = TextEditingController(text: edit.name);
    _description = TextEditingController(text: edit.description ?? '');
    for (final controller in [_name, _description]) {
      controller.addListener(_onFieldChanged);
    }
  }

  /// Rebuilds as the fields are typed in, so the Save button notices.
  void _onFieldChanged() => setState(() {});

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  CopyrightRepository get _repository => ref.read(copyrightRepositoryProvider);

  bool get _dirty {
    final edit = widget.edit;
    return _name.text.trim() != edit.name ||
        _description.text.trim() != (edit.description ?? '');
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
      if (mounted && done != null) {
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(content: Text(done), duration: const Duration(seconds: 2)),
        );
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      final saved = await _repository.save(
        widget.edit.id,
        name: _name.text,
        description: _description.text,
      );
      if (!mounted) return;
      ScaffoldMessenger.of(context).showSnackBar(
        SnackBar(
          content: Text(
            saved
                ? 'Saved'
                // Either it is empty or something else already goes by it, and
                // the second is the one worth saying: nothing was written.
                : 'Not saved: it needs a name, and no other copyright can '
                    'already be called that.',
          ),
        ),
      );
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.edit;

    // After every build, not during it: notifying the chrome's Save button
    // mid-build risks tripping Flutter's "setState during build" guard.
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
                    title: 'Name',
                    subtitle: 'The name shown everywhere. Changing it keeps the '
                        'old name under Other titles, so searching it still '
                        'finds this copyright.',
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        EditField(controller: _name, label: 'Name', width: 420),
                        const SizedBox(height: 16),
                        EditField(
                          controller: _description,
                          label: 'Notes',
                          hint: 'Anything worth remembering about it.',
                          maxLines: 5,
                        ),
                      ],
                    ),
                  ),
                  PictureSection(
                    imagePath: edit.imagePath,
                    fallbackSeed: edit.name,
                    fallbackIcon: Icons.copyright,
                    subtitle: 'A poster, a logo, a key visual. Shown on its '
                        'page and in the list of copyrights.',
                    onPick: (file) => ref
                        .read(editRepositoryProvider)
                        .setCopyrightPicture(edit.id, file),
                    onPickCut: (png, from) => ref
                        .read(editRepositoryProvider)
                        .setCopyrightPictureFromBytes(
                          edit.id,
                          png,
                          source: cutSource(from.path),
                        ),
                    onClear: () => ref
                        .read(editRepositoryProvider)
                        .clearCopyrightPicture(edit.id),
                  ),
                  AliasSection(
                    title: 'Other titles',
                    subtitle: 'Other names it goes by: the title in its own '
                        'script, a romanisation, an abbreviation. Any of them '
                        'finds it.',
                    aliases: edit.aliases,
                    emptyMessage: 'No other titles yet.',
                    addLabel: 'Add a title',
                    enabled: !_saving,
                    // As typed in the form, not as stored: a name being
                    // corrected is what its romanisation should follow.
                    sourceName: _name.text,
                    onAdd: (alias, kind) => _repository.addAlias(
                      edit.id,
                      alias,
                      kind: kind,
                    ),
                    onRemove: (id) => _repository.removeAlias(id),
                  ),
                  _characters(edit),
                  _delete(edit),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // --------------------------------------------------------------- characters

  Widget _characters(CopyrightEdit edit) {
    final theme = Theme.of(context);

    return EditSection(
      title: 'Characters',
      subtitle: 'The fictional characters that belong to it, and who plays '
          'each. A character is an artist, so it keeps its own page, picture '
          'and tags -- and everything it is credited on counts as this '
          'copyright\'s.',
      trailing: FilledButton.tonalIcon(
        onPressed: _saving ? null : _addCharacter,
        icon: const Icon(Icons.person_add_outlined, size: 18),
        label: const Text('Add a character'),
      ),
      child: edit.characters.isEmpty
          ? Text(
              'No characters yet.',
              style: theme.textTheme.bodyMedium
                  ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            )
          : Column(
              children: [
                for (final character in edit.characters)
                  _CharacterTile(
                    character: character,
                    onOpen: widget.onOpenArtist,
                    onRemove: _saving
                        ? null
                        : () => _run(
                              () => _repository.setCharacterCopyright(
                                character.id,
                                null,
                              ),
                            ),
                  ),
              ],
            ),
    );
  }

  Future<void> _addCharacter() async {
    final edit = widget.edit;
    final picked = await pickArtist(
      context,
      ref,
      title: 'Add a character to ${edit.name}',
      // Not one that is already here.
      exclude: {for (final character in edit.characters) character.id},
    );
    if (picked == null) return;

    await _run(
      () async {
        // Whoever is picked becomes a character if they were not one already:
        // that is what picking them here says. Everything else about them stays.
        if (picked.kind != ArtistKind.character) {
          await _repository.defineCharacter(picked.id);
        }
        await _repository.setCharacterCopyright(picked.id, edit.id);
      },
      done: '${picked.name} added',
    );
  }

  // ------------------------------------------------------------------- delete

  Widget _delete(CopyrightEdit edit) {
    final scheme = Theme.of(context).colorScheme;

    return EditSection(
      title: 'Delete',
      subtitle: 'Removes the copyright, its picture, its other titles and any '
          'tile for it on the home page. Its characters, albums and songs stay '
          'in the library; they just stop belonging to it.',
      child: Align(
        alignment: Alignment.centerLeft,
        child: OutlinedButton.icon(
          onPressed: _saving
              ? null
              : () async {
                  final deleted = await confirmDeleteCopyright(
                    context,
                    ref,
                    id: edit.id,
                    name: edit.name,
                  );
                  // This page is about a copyright that no longer exists:
                  // staying would show the "that copyright is gone" card.
                  if (deleted) widget.onBack();
                },
          icon: Icon(Icons.delete_outline, color: scheme.error),
          label: Text('Delete ${edit.name}', style: TextStyle(color: scheme.error)),
        ),
      ),
    );
  }
}

/// One character of the copyright, with who plays it, a way to open it and a way
/// to take it out of the copyright.
class _CharacterTile extends StatelessWidget {
  const _CharacterTile({required this.character, this.onOpen, this.onRemove});

  final CharacterRef character;
  final void Function(int artistId)? onOpen;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    final voices = character.voices.map((v) => v.name).join(', ');

    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: ClipOval(
        child: Artwork(
          storedPath: character.imagePath,
          size: 40,
          borderRadius: 20,
          fallbackSeed: character.name,
          fallbackIcon: Icons.theater_comedy_outlined,
        ),
      ),
      title: Text(character.name),
      subtitle: Text(voices.isEmpty ? 'No voice recorded' : 'Voiced by $voices'),
      onTap: onOpen == null ? null : () => onOpen!(character.id),
      trailing: IconButton(
        tooltip: 'Take out of this copyright',
        onPressed: onRemove,
        icon: const Icon(Icons.close, size: 18),
      ),
    );
  }
}
