import 'package:flutter/foundation.dart' show ValueListenable;
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/db/enums.dart';
import '../../data/repositories/copyright_repository.dart';
import '../../data/repositories/edit_repository.dart';
import '../../domain/models/library_views.dart' show ArtistRef;
import '../../widgets/artwork.dart';
import '../../widgets/empty_state.dart';
import '../../widgets/expandable_artwork.dart';
import '../../widgets/side_by_side.dart';
import '../../widgets/time_text.dart';
import 'card_shelf.dart';
import 'edit_widgets.dart';
import 'editor_save_state.dart';
import 'picture_section.dart' show AliasSection;
import '../../app/screen_size.dart';
import '../../core/os/platform_support.dart';
import '../../widgets/text_prompt.dart';
import '../../l10n/tr.dart';

/// Everything about one artist that a person can change.
///
/// The library is read out of files, and files are wrong: names are misspelled,
/// the same person appears under two spellings, and a credit that should be two
/// artists arrived as one. This is where that gets corrected, and every change
/// made here marks the row verified so the next scan leaves it alone.
class ArtistEditorView extends ConsumerWidget {
  const ArtistEditorView({super.key, required this.artistId, required this.onBack, required this.saveState, this.onOpenArtist, this.onOpenCopyright});

  final int artistId;
  final VoidCallback onBack;

  /// Bridges the form's dirty/saving state to [ArtistEditorChrome], which is
  /// built outside this widget's own subtree -- see `AppShell._editArtist`.
  final EditorSaveState saveState;
  final void Function(int artistId)? onOpenArtist;

  /// Opens the franchise a character is from.
  final void Function(int copyrightId)? onOpenCopyright;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final artist = ref.watch(artistEditProvider(artistId));

    return artist.when(
      loading: () => const Center(child: CircularProgressIndicator()),
      error: (error, _) => EmptyState(icon: Icons.error_outline, title: tr('Could not load that artist'), message: '$error'),
      data: (edit) {
        if (edit == null) {
          return EmptyState(
            icon: Icons.person_off_outlined,
            title: tr('That artist is gone'),
            message:
                tr('It was probably merged into another one, or removed when its last credit was split apart.'),
            action: FilledButton(onPressed: onBack, child: Text(tr('Back'))),
          );
        }
        return _Editor(key: ValueKey(edit.id), edit: edit, onBack: onBack, saveState: saveState, onOpenArtist: onOpenArtist, onOpenCopyright: onOpenCopyright);
      },
    );
  }
}

/// An artist editor's identity (picture, name, track count) and Save
/// button, merged into the window's title bar. See [AppShell].
///
/// A [ConsumerWidget] rather than taking the artist's name as a parameter,
/// matching [ArtistDetailChrome]: the chrome is built before the page's own
/// data has necessarily loaded, so it watches [artistEditProvider] itself.
/// [saveState] is what actually drives the Save button, since "is the form
/// dirty" lives in the editor's own widget state, not in a provider.
class ArtistEditorChrome extends ConsumerWidget {
  const ArtistEditorChrome({super.key, required this.artistId, required this.onBack, required this.saveState});

  final int artistId;
  final VoidCallback onBack;
  final EditorSaveState saveState;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final edit = ref.watch(artistEditProvider(artistId)).value;
    final theme = Theme.of(context);

    return ListenableBuilder(
      listenable: saveState,
      builder: (context, _) => Row(
        children: [
          IconButton(tooltip: tr('Back'), onPressed: onBack, icon: const Icon(Icons.arrow_back)),
          const SizedBox(width: 8),
          if (edit == null)
            const Spacer()
          else ...[
            Artwork(storedPath: edit.imagePath, size: 36, borderRadius: 18, fallbackSeed: edit.name, fallbackIcon: edit.isGroup ? Icons.groups_outlined : Icons.person_outline),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(edit.name, maxLines: 1, overflow: TextOverflow.ellipsis, style: theme.textTheme.titleSmall),
                  Text(
                    '${pluralize(edit.trackCount, 'track')}'
                    '${edit.isVerified ? tr(' · reviewed') : ''}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ],
              ),
            ),
          ],
          const SizedBox(width: 12),
          FilledButton.icon(onPressed: saveState.saving || !saveState.dirty ? null : saveState.onSave, icon: const Icon(Icons.check, size: 18), label: Text(tr('Save'))),
        ],
      ),
    );
  }
}

class _Editor extends ConsumerStatefulWidget {
  const _Editor({super.key, required this.edit, required this.onBack, required this.saveState, this.onOpenArtist, this.onOpenCopyright});

  final ArtistEdit edit;
  final VoidCallback onBack;
  final EditorSaveState saveState;
  final void Function(int artistId)? onOpenArtist;
  final void Function(int copyrightId)? onOpenCopyright;

  @override
  ConsumerState<_Editor> createState() => _EditorState();
}

class _EditorState extends ConsumerState<_Editor> {
  late final TextEditingController _name;
  late final TextEditingController _sortName;
  late final TextEditingController _disambiguation;
  late final TextEditingController _description;

  late ArtistKind _kind;
  late bool _neverSplit;
  var _saving = false;

  /// Whether the sort name has its field on show, or is out of the way behind a
  /// button.
  ///
  /// It is for the rare artist whose name does not sort as it is spelt, so most
  /// of the time it is the name again, or nothing, and a field that says the same
  /// thing twice is a field in the way. Decided from what is *stored*, not from
  /// what is being typed: a field that went away when what was typed happened to
  /// match would vanish under the cursor.
  late bool _sortOpen;
  final _sortFocus = FocusNode();

  /// Whether the notes are a card in full, under the other names, or a small
  /// card in the row that offers to start them.
  ///
  /// The same latch as [_sortOpen], for the same reason: decided from what is
  /// stored, and opened by the small card's plus -- never closed by what is
  /// typed, or emptying the field would take it away from under the cursor.
  /// Saved empty, it is a small card again.
  late bool _notesOpen;

  /// Asks the notes field to take the cursor, each time it goes up by one.
  ///
  /// A signal and not a FocusNode the form holds: the card in full is built
  /// twice while it flies -- once where it is going, held, and once in the copy
  /// that carries it -- and a FocusNode in both is taken out of the first when
  /// the copy is done with, after which it can never be focused. Each field has
  /// a node of its own, and the one still there when this goes up takes it.
  final _notesFocusRequest = ValueNotifier(0);

  /// Set by the small card's plus, and spent once the card has landed in full:
  /// the cursor goes into the notes then, and not before, since a card on its
  /// way cannot take it.
  var _focusNotesWhenSettled = false;

  /// The kind as the form shows it for [kind] as stored: one that was never set
  /// is a person, which is what most artists in a library are. Not set is not
  /// offered: it is only ever what a scan leaves behind.
  static ArtistKind _shownKind(ArtistKind kind) => kind == ArtistKind.unknown ? ArtistKind.person : kind;

  /// Whether a sort name says nothing the name does not: there is none, or it is
  /// the name again, in whatever case. Nothing and the name sort alike, because
  /// the library sorts by one when there is the other.
  static bool _sortsAsName(String? sortName, String name) {
    final sort = sortName?.trim() ?? '';
    return sort.isEmpty || sort.toLowerCase() == name.trim().toLowerCase();
  }

  @override
  void initState() {
    super.initState();
    final edit = widget.edit;
    _name = TextEditingController(text: edit.name);
    _sortName = TextEditingController(text: edit.sortName ?? '');
    _disambiguation = TextEditingController(text: edit.disambiguation ?? '');
    _description = TextEditingController(text: edit.description ?? '');
    _kind = _shownKind(edit.kind);
    _neverSplit = edit.neverSplit;
    _sortOpen = !_sortsAsName(edit.sortName, edit.name);
    _notesOpen = (edit.description ?? '').trim().isNotEmpty;
    for (final controller in [_name, _sortName, _disambiguation, _description]) {
      controller.addListener(_onFieldChanged);
    }
  }

  @override
  void didUpdateWidget(_Editor old) {
    super.didUpdateWidget(old);
    // Only when what is stored moved -- a save -- and not whenever the artist is
    // read again for some other reason, which would close a field that was just
    // opened to be typed in.
    final was = old.edit;
    final now = widget.edit;
    if (was.sortName != now.sortName || was.name != now.name) {
      _sortOpen = !_sortsAsName(now.sortName, now.name);
    }
    if (was.description != now.description) {
      _notesOpen = (now.description ?? '').trim().isNotEmpty;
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
    _name.dispose();
    _sortName.dispose();
    _disambiguation.dispose();
    _description.dispose();
    _sortFocus.dispose();
    _notesFocusRequest.dispose();
    super.dispose();
  }

  EditRepository get _repository => ref.read(editRepositoryProvider);
  CopyrightRepository get _copyrights => ref.read(copyrightRepositoryProvider);

  /// Whether the form has this artist as a fictional character. The form's own
  /// answer, not the stored one: choosing Character in the Kind list shows what
  /// a character has before it is saved.
  bool get _isCharacter => _kind == ArtistKind.character;

  /// True when the form differs from what is stored.
  bool get _dirty {
    final edit = widget.edit;
    return _name.text.trim() != edit.name ||
        _sortName.text.trim() != (edit.sortName ?? '') ||
        _disambiguation.text.trim() != (edit.disambiguation ?? '') ||
        _description.text.trim() != (edit.description ?? '') ||
        _kind != _shownKind(edit.kind) ||
        _neverSplit != edit.neverSplit;
  }

  Future<void> _run(Future<void> Function() action, {String? done}) async {
    if (_saving) return;
    setState(() => _saving = true);
    try {
      await action();
      if (mounted && done != null) {
        ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(done), duration: const Duration(seconds: 2)));
      }
    } finally {
      if (mounted) setState(() => _saving = false);
    }
  }

  Future<void> _save() => _run(
    () => _repository.saveArtist(
      widget.edit.id,
      name: _name.text,
      sortName: _sortNameToSave(),
      kind: _kind,
      disambiguation: _disambiguation.text,
      description: _description.text,
      neverSplit: _neverSplit,
    ),
    done: tr('Saved'),
  );

  /// The sort name as it is written.
  ///
  /// One that is out of sight only repeats the name it was written for -- that is
  /// what puts it out of sight -- and left as it is when the name changes it would
  /// keep the artist sorted under a name it no longer has, with no field on show to
  /// say why. So it is let go with the old name, and the artist sorts under the new
  /// one. One that is on show is whatever it has been made.
  String _sortNameToSave() {
    final renamed = _name.text.trim() != widget.edit.name;
    return !_sortOpen && renamed ? '' : _sortName.text;
  }

  @override
  Widget build(BuildContext context) {
    final edit = widget.edit;

    // After every build, not during it: notifying the chrome's Save button
    // mid-build risks tripping Flutter's "setState during build" guard, and
    // a one-frame-later sync is not something anyone typing can notice.
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (!mounted) return;
      widget.saveState.update(dirty: _dirty, saving: _saving, onSave: _saving || !_dirty ? null : _save);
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
                  // The picture's card as wide as the picture, the name card the
                  // rest, and the two as tall as each other.
                  // One above the other on a phone, where beside each other leaves
                  // the names a few letters wide.
                  if (isCompact(context)) ...[
                    _picture(edit),
                    _identity(edit),
                  ] else
                    SideBySide(gap: 16, leading: _picture(edit), trailing: _identity(edit)),
                  _otherNames(edit),
                  _shelf(edit),
                  _structure(edit),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  // ----------------------------------------------------------------- identity

  /// The name card: what kind they are, what they are called, and whether the
  /// name is ever split. The picture is a card beside it, as tall as it, and the
  /// other names a card under the two.
  Widget _identity(ArtistEdit edit) {
    return EditSection(
      key: const Key('name-card'),
      title: tr('Name'),
      subtitle:
          tr('The name shown everywhere. Changing it keeps the old name under Other names, so a rescan still finds this artist by what its files say.'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          _identityFields(),
          const SizedBox(height: 8),
          SwitchListTile(
            contentPadding: EdgeInsets.zero,
            value: _neverSplit,
            onChanged: (value) => setState(() => _neverSplit = value),
            // What it is for behind an icon rather than under it: two lines that
            // are read once and then only take room.
            title: Row(
              children: [
                Flexible(child: Text(tr('Never split this name'))),
                const SizedBox(width: 6),
                Tooltip(
                  message:
                      tr('For a name that contains what looks like a separator and is nonetheless one artist: AC/DC, Earth, Wind & Fire.'),
                  child: Icon(Icons.info_outline, size: 18, color: Theme.of(context).colorScheme.onSurfaceVariant),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  /// The picture and the button that changes it, in a card of their own and
  /// nothing else: no heading, which would only say what is plain to see.
  ///
  /// Not an [EditSection]: its heading is a Row with an Expanded in it, which
  /// needs a width, and this card has none to give -- it is as wide as what is in
  /// it, beside a name card that takes the rest. Margin and padding are the
  /// same as one, so the two line up.
  Widget _picture(ArtistEdit edit) => Card(
    key: const Key('picture-card'),
    margin: const EdgeInsets.only(bottom: 16),
    clipBehavior: Clip.antiAlias,
    child: Padding(
      padding: const EdgeInsets.all(20),
      // In the middle of however tall the name card makes it.
      child: Center(
        widthFactor: 1,
        child: ExpandableArtwork(
          key: const Key('artist-picture'),
          storedPath: edit.imagePath,
          size: 120,
          borderRadius: 60,
          owner: PictureOwner.artist,
          id: edit.id,
          title: edit.name,
          fallbackIcon: edit.isGroup
              ? Icons.groups_outlined
              : _isCharacter
              ? Icons.theater_comedy_outlined
              : Icons.person_outline,
          modifyLabel: tr('Modify'),
        ),
      ),
    ),
  );

  /// What kind they are, their name, what tells them from somebody of the same
  /// name, and how they sort -- in a row, in that order, where there is room.
  ///
  /// The kind is a menu that is only its icon, which leaves the row to the
  /// names. How they sort is a field only when it says something: see
  /// [_sortOpen].
  Widget _identityFields() {
    return LayoutBuilder(
      builder: (context, box) {
        // Four across need about this much; below it the row breaks in two, the
        // kind and the name above, the other two under them.
        final wide = box.maxWidth >= 600;

        final kind = _kindMenu();
        final name = EditField(controller: _name, label: tr('Name'));
        final disambiguation = EditField(controller: _disambiguation, label: tr('Disambiguation'), hint: tr('UK punk band'));
        final sort = _sortNameCell();

        if (wide) {
          // The sort name's share is the same whether it is a field or the button
          // that stands in for one, so opening it moves nothing beside it; and it
          // is enough for the button's words at the usual text size, at the
          // narrowest this row is wide (see [_sortNameCell] for when it is not).
          return Row(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              kind,
              const SizedBox(width: 12),
              Expanded(flex: 5, child: name),
              const SizedBox(width: 12),
              Expanded(flex: 4, child: disambiguation),
              const SizedBox(width: 12),
              Expanded(flex: 4, child: sort),
            ],
          );
        }
        return Column(
          children: [
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                kind,
                const SizedBox(width: 12),
                Expanded(child: name),
              ],
            ),
            const SizedBox(height: 12),
            Row(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Expanded(child: disambiguation),
                const SizedBox(width: 12),
                Expanded(child: sort),
              ],
            ),
          ],
        );
      },
    );
  }

  /// What kind of artist, as a menu of icons: the one it is now, and a list of
  /// them with their names when it is opened.
  Widget _kindMenu() {
    return PopupMenuButton<ArtistKind>(
      tooltip: tr('Kind: {0}', [artistKindLabel(_kind)]),
      initialValue: _kind,
      onSelected: (kind) => setState(() => _kind = kind),
      itemBuilder: (context) => [
        for (final kind in ArtistKind.values)
          if (kind != ArtistKind.unknown)
            PopupMenuItem(
              value: kind,
              child: Row(children: [Icon(artistKindIcon(kind)), const SizedBox(width: 12), Text(artistKindLabel(kind))]),
            ),
      ],
      // Dressed as the fields beside it -- the same outline, the same height --
      // so that it reads as a part of the row and not as a stray button.
      child: SizedBox(
        // A field wants a width, and this one is only an icon and an arrow.
        width: 80,
        child: InputDecorator(
          decoration: const InputDecoration(isDense: true, border: OutlineInputBorder()),
          child: Row(mainAxisAlignment: MainAxisAlignment.center, children: [Icon(artistKindIcon(_kind)), const Icon(Icons.arrow_drop_down, size: 20)]),
        ),
      ),
    );
  }

  /// The sort name's field, or the button that brings it.
  Widget _sortNameCell() {
    if (_sortOpen) {
      return EditField(
        controller: _sortName,
        focusNode: _sortFocus,
        label: tr('Sort name'),
        // What it sorts as when nothing is said, so that an empty field is not a
        // blank: it is the name.
        hint: _name.text,
      );
    }
    void open() {
      setState(() => _sortOpen = true);
      // Opened to be typed in, so the cursor is in it.
      WidgetsBinding.instance.addPostFrameCallback((_) {
        if (mounted) _sortFocus.requestFocus();
      });
    }

    // As many of its words as fit in its share of the row, and never words cut
    // in half: all of them, the two that matter, or only the icon -- which still
    // says all of them as its tooltip. Its share is enough for all of them at the
    // usual text size; the narrowest window, or larger text, is when it is not.
    return LayoutBuilder(
      builder: (context, box) {
        const icon = Icon(Icons.sort_by_alpha, size: 18);
        final label = [_changeSortName, tr('Sort name')].where((words) => _sortButtonWidth(context, words) <= box.maxWidth).firstOrNull;
        final Widget button;
        if (label == null) {
          button = IconButton(key: const Key('change-sort-name'), tooltip: _changeSortName, onPressed: open, icon: icon);
        } else {
          final text = TextButton.icon(key: const Key('change-sort-name'), style: TextButton.styleFrom(padding: _sortButtonPadding), onPressed: open, icon: icon, label: Text(label, maxLines: 1));
          // Said in full when it is not shown in full.
          button = label == _changeSortName ? text : Tooltip(message: _changeSortName, child: text);
        }
        return Align(alignment: Alignment.centerLeft, child: button);
      },
    );
  }

  static String get _changeSortName => tr('Change sort name');

  /// Narrower at the sides than a text button's own 12 and 16: the room is what
  /// keeps all three words on it at the usual text size, without taking it from
  /// the disambiguation beside it.
  static const _sortButtonPadding = EdgeInsets.symmetric(horizontal: 8);

  /// How wide the sort name's text button is with [words] on it: the words in
  /// the theme's button text at the text size in use, the icon, the gap after it
  /// and the button's padding -- the padding at its widest, so that what is said
  /// to fit does.
  double _sortButtonWidth(BuildContext context, String words) {
    final painter = TextPainter(
      text: TextSpan(text: words, style: Theme.of(context).textTheme.labelLarge),
      textDirection: TextDirection.ltr,
      textScaler: MediaQuery.textScalerOf(context),
      maxLines: 1,
    )..layout();
    final width = painter.width;
    painter.dispose();
    // Icon 18, the gap of 8 after it, the padding, and a little over for
    // rounding.
    return width + 18 + 8 + _sortButtonPadding.horizontal + 4;
  }

  /// The other names, in a card of their own under the picture and the name.
  Widget _otherNames(ArtistEdit edit) {
    return AliasSection(
      key: const Key('aliases-card'),
      title: tr('Other names'),
      subtitle:
          tr('Alternative spellings that should find this artist. A native script name, a romanisation, an abbreviation, or just what the files happen to say. {0} one to change it.', [isTouch ? tr('Tap') : tr('Click')]),
      aliases: edit.aliases,
      enabled: !_saving,
      // As typed in the form, not as stored: a name being corrected is what its
      // romanisation should follow.
      sourceName: _name.text,
      onAdd: (alias, kind) => _run(() => _repository.addArtistAlias(edit.id, alias, kind: kind)),
      onRemove: (id) => _run(() => _repository.removeArtistAlias(id)),
      onUpdate: (id, alias, kind) => _run(() => _repository.updateArtistAlias(id, alias: alias, kind: kind)),
    );
  }

  // ------------------------------------------------------------------ members

  Widget _members(ArtistEdit edit) {
    return EditSection(
      key: const Key('members-card'),
      title: tr('Members'),
      trailing: FilledButton.tonalIcon(onPressed: _saving ? null : _addMember, icon: const Icon(Icons.person_add_outlined, size: 18), label: Text(tr('Add member'))),
      child: edit.members.isEmpty
          ? _empty(tr('No members recorded.'))
          : Column(
              children: [
                for (final member in edit.members) _MembershipTile(row: member, onOpen: widget.onOpenArtist, onRemove: _saving ? null : () => _run(() => _repository.removeMember(member.id))),
              ],
            ),
    );
  }

  Future<void> _addMember() async {
    final edit = widget.edit;
    final picked = await pickArtist(
      context,
      ref,
      title: tr('Add a member to {0}', [edit.name]),
      // Neither itself nor anyone already in it.
      exclude: {edit.id, ...edit.members.map((m) => m.artistId)},
    );
    if (picked == null || !mounted) return;

    final role = await askForText(context, title: tr('Role of {0}', [picked.name]), hint: tr('Vocals, guitar, composer... (optional)'), cancel: tr('Skip'), confirm: tr('Done'));
    // A dismissed role prompt still means "add them", just without a role.
    await _run(() => _repository.addMember(edit.id, picked.id, role: role), done: tr('{0} added', [picked.name]));
  }

  // ------------------------------------------------------------------- shelf

  /// The cards that hold something an artist may have or not: notes, who plays
  /// them, the franchise they are from, the groups they are in, and -- for one
  /// that is none of those -- the offer to make them a character. A group's
  /// members are here too, always in full, so that the notes come first.
  ///
  /// The ones with something in them are cards in full, in this order; the ones
  /// with nothing are small cards in a row under them, and move between the two
  /// as they are filled and emptied. See [CardShelf].
  Widget _shelf(ArtistEdit edit) {
    return CardShelf(
      onSettled: (id) {
        if (id != 'notes' || !_focusNotesWhenSettled) return;
        _focusNotesWhenSettled = false;
        if (_notesOpen) _notesFocusRequest.value++;
      },
      cards: [
        ShelfCard(
          id: 'notes',
          defined: _notesOpen,
          full: _notes(),
          compact: _smallCard(key: const Key('notes-compact'), icon: Icons.notes, title: tr('Notes'), tooltip: tr('Add notes'), onAdd: _openNotes),
        ),
        // Always a card in full when it is there at all: a group's members are
        // what a group is, and an empty list is the place to start one.
        ShelfCard(id: 'members', applies: edit.isGroup || edit.members.isNotEmpty, defined: true, full: _members(edit), compact: const SizedBox.shrink()),
        // What a character has that nobody else does: who plays them, and where
        // they are from.
        ShelfCard(
          id: 'voices',
          applies: _isCharacter,
          defined: edit.voices.isNotEmpty,
          full: _voices(edit),
          compact: _smallCard(key: const Key('voices-compact'), icon: Icons.record_voice_over_outlined, title: tr('Voiced by'), tooltip: tr('Add a voice'), onAdd: _addVoice),
        ),
        ShelfCard(
          id: 'copyright',
          applies: _isCharacter,
          defined: edit.copyrightId != null && edit.copyrightName != null,
          full: _franchise(edit),
          compact: _smallCard(key: const Key('copyright-compact'), icon: Icons.copyright_outlined, title: tr('Copyright'), tooltip: tr('Choose a copyright'), onAdd: _pickFranchise),
        ),
        ShelfCard(
          id: 'groups',
          defined: edit.memberOf.isNotEmpty,
          full: _partOf(edit),
          compact: _smallCard(key: const Key('groups-compact'), icon: Icons.groups_outlined, title: tr('Part of'), tooltip: tr('Add to a group'), onAdd: _addToGroup),
        ),
        // Nobody recorded, and not a character: the other thing they could be.
        // Never a card in full -- there is nothing to list, only to do.
        ShelfCard(
          id: 'character',
          applies: !_isCharacter && edit.memberOf.isEmpty,
          defined: false,
          full: const SizedBox.shrink(),
          compact: _smallCard(
            key: const Key('character-compact'),
            icon: Icons.theater_comedy_outlined,
            title: tr('Fictional character'),
            tooltip: tr('Define as a fictional character'),
            onAdd: _defineCharacter,
          ),
        ),
      ],
    );
  }

  /// A small card that offers to add the first of what it is for: the plus, and
  /// a click anywhere else on it doing the same.
  Widget _smallCard({required Key key, required IconData icon, required String title, required String tooltip, required VoidCallback onAdd}) {
    final add = _saving ? null : onAdd;
    return CompactCard(
      key: key,
      icon: icon,
      title: title,
      onTap: add,
      action: IconButton.filledTonal(tooltip: tooltip, onPressed: add, icon: const Icon(Icons.add)),
    );
  }

  // -------------------------------------------------------------------- notes

  /// The notes, as a card in full: once there are some, or once the small card
  /// was asked for them.
  Widget _notes() {
    return EditSection(
      key: const Key('notes-card'),
      title: tr('Notes'),
      child: _NotesField(controller: _description, focusRequest: _notesFocusRequest),
    );
  }

  /// Opens the notes to be written: the small card becomes the card in full, and
  /// the cursor is put in it when it gets there.
  void _openNotes() {
    _focusNotesWhenSettled = true;
    setState(() => _notesOpen = true);
  }

  Widget _partOf(ArtistEdit edit) {
    return EditSection(
      key: const Key('groups-card'),
      title: tr('Part of'),
      trailing: FilledButton.tonalIcon(onPressed: _saving ? null : _addToGroup, icon: const Icon(Icons.group_add_outlined, size: 18), label: Text(tr('Add to a group'))),
      child: Column(
        children: [for (final group in edit.memberOf) _MembershipTile(row: group, onOpen: widget.onOpenArtist, onRemove: _saving ? null : () => _run(() => _repository.removeMember(group.id)))],
      ),
    );
  }

  Future<void> _addToGroup() async {
    final edit = widget.edit;
    final picked = await pickArtist(context, ref, title: tr('Add {0} to a group', [edit.name]), exclude: {edit.id, ...edit.memberOf.map((m) => m.artistId)});
    if (picked == null) return;
    await _run(() => _repository.addMember(picked.id, edit.id), done: tr('Added to {0}', [picked.name]));
  }

  /// Makes this artist a character, now rather than at Save: the cards that
  /// follow -- who plays them, where they are from -- write as they are filled
  /// in, so they need an artist that already is one.
  Future<void> _defineCharacter() async {
    final edit = widget.edit;
    await _run(() async {
      await _copyrights.defineCharacter(edit.id);
      // The form's own answer follows, so the kind it holds is not mistaken
      // for an unsaved change away from what is stored now.
      if (mounted) setState(() => _kind = ArtistKind.character);
    }, done: tr('{0} is now a character', [edit.name]));
  }

  // --------------------------------------------------------------- characters

  Widget _voices(ArtistEdit edit) {
    return EditSection(
      key: const Key('voices-card'),
      title: tr('Voiced by'),
      trailing: FilledButton.tonalIcon(onPressed: _saving ? null : _addVoice, icon: const Icon(Icons.person_add_outlined, size: 18), label: Text(tr('Add a voice'))),
      child: Column(
        children: [for (final voice in edit.voices) _VoiceTile(voice: voice, onOpen: widget.onOpenArtist, onRemove: _saving ? null : () => _run(() => _copyrights.removeVoice(edit.id, voice.id)))],
      ),
    );
  }

  Future<void> _addVoice() async {
    final edit = widget.edit;
    // The *real* artist behind a character, so no other character is offered:
    // the picker would otherwise be full of them, and a character voiced by
    // another character is not what anybody means.
    final characters = await _copyrights.characterIds();
    if (!mounted) return;
    final picked = await pickArtist(context, ref, title: tr('Who plays {0}?', [edit.name]), exclude: {edit.id, ...characters, ...edit.voices.map((voice) => voice.id)});
    if (picked == null) return;

    await _run(() => _copyrights.addVoice(edit.id, picked.id), done: tr('{0} added', [picked.name]));
  }

  Widget _franchise(ArtistEdit edit) {
    final theme = Theme.of(context);
    final id = edit.copyrightId;
    final name = edit.copyrightName;

    return EditSection(
      key: const Key('copyright-card'),
      title: tr('Copyright'),
      trailing: FilledButton.tonalIcon(onPressed: _saving ? null : _pickFranchise, icon: const Icon(Icons.copyright_outlined, size: 18), label: Text(tr('Change'))),
      // Only ever built to be shown when there is one: a character with no
      // copyright is a small card, not this.
      child: id == null || name == null
          ? const SizedBox.shrink()
          : ListTile(
              dense: true,
              contentPadding: EdgeInsets.zero,
              leading: const Icon(Icons.copyright_outlined),
              title: Text(name),
              onTap: widget.onOpenCopyright == null ? null : () => widget.onOpenCopyright!(id),
              trailing: IconButton(
                tooltip: tr('Take out of this copyright'),
                onPressed: _saving ? null : () => _run(() => _copyrights.setCharacterCopyright(edit.id, null)),
                icon: Icon(Icons.close, size: 18, color: theme.colorScheme.onSurfaceVariant),
              ),
            ),
    );
  }

  Future<void> _pickFranchise() async {
    final edit = widget.edit;
    final picked = await pickCopyright(context, ref, title: tr('Copyright for {0}', [edit.name]), exclude: {?edit.copyrightId});
    if (picked == null) return;
    await _run(() => _copyrights.setCharacterCopyright(edit.id, picked.id), done: tr('{0} is from {1}', [edit.name, picked.name]));
  }

  // ---------------------------------------------------------------- structure

  /// Split this artist into several, or merge another into it: two cards side by
  /// side, each the one thing to do and the button that does it.
  ///
  /// Both rewrite every credit the artist has, across the whole library, and the
  /// dialogs each of them opens say what will happen before anything does.
  Widget _structure(ArtistEdit edit) {
    if (isCompact(context)) {
      return Padding(
        padding: const EdgeInsets.only(bottom: 16),
        child: Column(
          children: [
            SizedBox(height: CardShelf.compactHeight, child: _splitCard()),
            const SizedBox(height: CardShelf.gap),
            SizedBox(height: CardShelf.compactHeight, child: _mergeCard()),
          ],
        ),
      );
    }
    return Padding(
      padding: const EdgeInsets.only(bottom: 16),
      child: SizedBox(
        height: CardShelf.compactHeight,
        child: Row(
          // Stretched, so each card is the row's whole height: a row gives its
          // children a loose one, and a card then shrinks to its own contents.
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Expanded(child: _splitCard()),
            const SizedBox(width: CardShelf.gap),
            Expanded(child: _mergeCard()),
          ],
        ),
      ),
    );
  }

  Widget _splitCard() => CompactCard(
    key: const Key('split-card'),
    icon: Icons.call_split,
    title: tr('Split into several artists'),
    action: OutlinedButton(onPressed: _saving ? null : _split, child: Text(tr('Split'))),
  );

  Widget _mergeCard() => CompactCard(
    key: const Key('merge-card'),
    icon: Icons.merge,
    title: tr('Merge another artist into this one'),
    action: OutlinedButton(onPressed: _saving ? null : _merge, child: Text(tr('Merge'))),
  );

  Future<void> _split() async {
    final names = await showDialog<List<String>>(
      context: context,
      builder: (context) => _SplitDialog(name: widget.edit.name),
    );
    if (names == null || names.length < 2) return;

    final created = await _repository.splitArtist(widget.edit.id, names);
    if (!mounted) return;
    if (created.isEmpty) return;
    ScaffoldMessenger.of(context).showSnackBar(SnackBar(content: Text(tr('Split into {0}', [names.join(', ')]))));
    // This artist may well be gone now, so there is nothing left to edit.
    widget.onBack();
  }

  Future<void> _merge() async {
    final edit = widget.edit;
    final picked = await pickArtist(context, ref, title: tr('Merge into {0}', [edit.name]), exclude: {edit.id});
    if (picked == null || !mounted) return;

    final confirmed = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Merge {0} into {1}?', [picked.name, edit.name])),
        content: Text(
          tr('{0} will be re-credited to {1}, and its tags and links come across. "{2}" is kept as an alias, along with any other names it has, so searching them or rescanning still finds them.', [pluralize(picked.trackCount, 'track'), edit.name, picked.name]),
        ),
        actions: [
          TextButton(onPressed: () => Navigator.of(context).pop(false), child: Text(tr('Cancel'))),
          FilledButton(onPressed: () => Navigator.of(context).pop(true), child: Text(tr('Merge'))),
        ],
      ),
    );
    if (confirmed != true) return;

    await _run(() => _repository.mergeArtists(edit.id, [picked.id]), done: tr('{0} merged into {1}', [picked.name, edit.name]));
  }

  // ------------------------------------------------------------------ helpers

  Widget _empty(String message) => Text(message, style: Theme.of(context).textTheme.bodyMedium?.copyWith(color: Theme.of(context).colorScheme.onSurfaceVariant));

}

/// One member or group, with a way to open it and a way to remove it.
class _MembershipTile extends StatelessWidget {
  const _MembershipTile({required this.row, this.onOpen, this.onRemove});

  final MembershipRow row;
  final void Function(int artistId)? onOpen;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: Icon(row.kind == ArtistKind.group || row.kind == ArtistKind.orchestra ? Icons.groups_outlined : Icons.person_outline),
      title: Text(row.name),
      subtitle: Text([if (row.role != null) row.role!, pluralize(row.trackCount, 'track')].join(' · ')),
      onTap: onOpen == null ? null : () => onOpen!(row.artistId),
      trailing: IconButton(tooltip: tr('Remove'), onPressed: onRemove, icon: const Icon(Icons.close, size: 18)),
    );
  }
}

/// One of the people who play a character, with a way to open them and a way to
/// take them off.
class _VoiceTile extends StatelessWidget {
  const _VoiceTile({required this.voice, this.onOpen, this.onRemove});

  final ArtistRef voice;
  final void Function(int artistId)? onOpen;
  final VoidCallback? onRemove;

  @override
  Widget build(BuildContext context) {
    return ListTile(
      dense: true,
      contentPadding: EdgeInsets.zero,
      leading: ClipOval(
        child: Artwork(storedPath: voice.imagePath, size: 40, borderRadius: 20, fallbackSeed: voice.name, fallbackIcon: Icons.person_outline),
      ),
      title: Text(voice.name),
      onTap: onOpen == null ? null : () => onOpen!(voice.id),
      trailing: IconButton(tooltip: tr('Remove'), onPressed: onRemove, icon: const Icon(Icons.close, size: 18)),
    );
  }
}

/// Asks for the names an artist should be split into.
class _SplitDialog extends StatefulWidget {
  const _SplitDialog({required this.name});

  final String name;

  @override
  State<_SplitDialog> createState() => _SplitDialogState();
}

class _SplitDialogState extends State<_SplitDialog> {
  late final List<TextEditingController> _controllers;

  @override
  void initState() {
    super.initState();
    // Pre-filled with the obvious guess. Most composites arrived as
    // "A <separator> B", so offering the pieces saves retyping them.
    final guess = _guessParts(widget.name);
    _controllers = [for (final part in guess) TextEditingController(text: part)];
  }

  /// Splits on the separators that usually mean "and", for a first guess.
  ///
  /// Only a suggestion -- the fields are editable, and the resolver's own
  /// rules are not reused here because this is exactly the case where they
  /// declined to decide.
  static List<String> _guessParts(String name) {
    final parts = name.split(RegExp(r'\s*(?:[×✕✖,;/&+|]|\bx\b|\bvs\.?\b|\band\b)\s*', caseSensitive: false)).map((p) => p.trim()).where((p) => p.isNotEmpty).toList();
    // Two empty fields is a better starting point than one prefilled with the
    // whole composite, which is what a name with no separator would give.
    return parts.length >= 2 ? parts : [name, ''];
  }

  @override
  void dispose() {
    for (final controller in _controllers) {
      controller.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Split {0}', [widget.name])),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(
              tr('Every track credited to this name will be credited to each of these instead. An existing artist with the same name is reused rather than duplicated.'),
              style: Theme.of(context).textTheme.bodySmall,
            ),
            const SizedBox(height: 16),
            for (var i = 0; i < _controllers.length; i++)
              Padding(
                padding: const EdgeInsets.only(bottom: 12),
                child: Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _controllers[i],
                        autofocus: i == 0,
                        decoration: InputDecoration(labelText: tr('Artist {0}', [i + 1]), isDense: true, border: const OutlineInputBorder()),
                      ),
                    ),
                    if (_controllers.length > 2)
                      IconButton(
                        tooltip: tr('Remove'),
                        onPressed: () => setState(() {
                          _controllers.removeAt(i).dispose();
                        }),
                        icon: const Icon(Icons.close, size: 18),
                      ),
                  ],
                ),
              ),
            TextButton.icon(onPressed: () => setState(() => _controllers.add(TextEditingController())), icon: const Icon(Icons.add, size: 18), label: Text(tr('Another artist'))),
          ],
        ),
      ),
      actions: [
        TextButton(onPressed: () => Navigator.of(context).pop(), child: Text(tr('Cancel'))),
        FilledButton(
          onPressed: () {
            final names = [
              for (final controller in _controllers)
                if (controller.text.trim().isNotEmpty) controller.text.trim(),
            ];
            Navigator.of(context).pop(names);
          },
          child: Text(tr('Split')),
        ),
      ],
    );
  }
}

/// The notes field, with a FocusNode of its own that takes the cursor when
/// [focusRequest] goes up. See `_notesFocusRequest` for why it is not handed one.
class _NotesField extends StatefulWidget {
  const _NotesField({required this.controller, required this.focusRequest});

  final TextEditingController controller;
  final ValueListenable<int> focusRequest;

  @override
  State<_NotesField> createState() => _NotesFieldState();
}

class _NotesFieldState extends State<_NotesField> {
  final _focus = FocusNode();

  @override
  void initState() {
    super.initState();
    widget.focusRequest.addListener(_take);
  }

  @override
  void didUpdateWidget(_NotesField old) {
    super.didUpdateWidget(old);
    if (old.focusRequest != widget.focusRequest) {
      old.focusRequest.removeListener(_take);
      widget.focusRequest.addListener(_take);
    }
  }

  @override
  void dispose() {
    widget.focusRequest.removeListener(_take);
    _focus.dispose();
    super.dispose();
  }

  void _take() => _focus.requestFocus();

  @override
  Widget build(BuildContext context) {
    return EditField(controller: widget.controller, focusNode: _focus, label: tr('Notes'), hint: tr('Markdown is fine.'), maxLines: 5);
  }
}
