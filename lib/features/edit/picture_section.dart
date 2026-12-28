import 'dart:io';
import 'dart:typed_data';

import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/enums.dart';
import '../../data/repositories/edit_repository.dart';
import '../../domain/text/normalize.dart';
import '../../domain/text/romanize.dart';
import '../../widgets/artwork.dart';
import 'crop_picture.dart';
import 'edit_widgets.dart';
import '../../app/screen_size.dart';

/// Opens a picker restricted to image files, and returns the one chosen.
///
/// Shared by [PictureSection] and the track editor's own chain of cards: the
/// filter is a convenience rather than a guarantee -- the store rejects
/// anything it cannot decode, and that is what actually protects the
/// library -- so both callers can point it at the same store-write path
/// without duplicating the file-picker setup.
Future<File?> pickImageFile() async {
  final file = await openFile(
    acceptedTypeGroups: const [
      XTypeGroup(
        label: 'Images',
        extensions: ['jpg', 'jpeg', 'png', 'webp', 'gif', 'bmp'],
      ),
    ],
  );
  return file == null ? null : File(file.path);
}

/// How an image file is asked for.
///
/// A provider so a test can answer without a native dialog, which nothing in a
/// widget test can open or close.
final imageFilePickerProvider = Provider<Future<File?> Function()>(
  (ref) => pickImageFile,
);

/// Picks a picture for an artist, album or copyright.
///
/// The store is content-addressed, so choosing a file already in the library
/// costs nothing on disk and cannot end up duplicated. Clearing detaches the
/// picture rather than deleting the file, which leaves the fallback chain --
/// track, then album, then artist -- to find the next one.
///
/// A picture that is not square is asked about before it is stored: which part
/// of it to keep, since a tile shows a square of it either way. What is kept
/// arrives at [onPickCut] as a picture of its own and the file it was cut from
/// is left as it was; a square one, or one that cannot be cut, arrives whole at
/// [onPick] as it always did.
class PictureSection extends ConsumerStatefulWidget {
  const PictureSection({
    super.key,
    required this.imagePath,
    required this.fallbackSeed,
    required this.onPick,
    required this.onPickCut,
    required this.onClear,
    this.subtitle,
    this.circular = false,
    this.fallbackIcon = Icons.album_outlined,
  });

  /// Path within the artwork store, or null when there is no picture.
  final String? imagePath;

  /// Seed for the placeholder colour, usually the name being edited.
  final String fallbackSeed;

  /// Stores the chosen file. Returns false when it could not be read.
  final Future<bool> Function(File file) onPick;

  /// Stores the part somebody chose to keep of [from], as a square PNG. Returns
  /// false when it could not be read.
  ///
  /// Required, like [onPick], so that a place that offers a picture to be
  /// chosen cannot forget that some of them have to be cut.
  final Future<bool> Function(Uint8List png, File from) onPickCut;

  final Future<void> Function() onClear;

  final String? subtitle;

  /// Artists read as portraits, releases as sleeves.
  final bool circular;

  final IconData fallbackIcon;

  @override
  ConsumerState<PictureSection> createState() => _PictureSectionState();
}

class _PictureSectionState extends ConsumerState<PictureSection> {
  var _busy = false;

  Future<void> _pick() async {
    // Held from the moment the file dialog is asked for, not from the moment it
    // answers: the Windows file dialog is modal to the whole app, and a second
    // click while the first is open asks for a second one.
    if (_busy) return;

    // Read before anything is waited for: the section can be taken down while a
    // file is being picked or a crop is being chosen, and a ref is no use then.
    final pickFile = ref.read(imageFilePickerProvider);
    final chooser = ref.read(squareChooserProvider);
    setState(() => _busy = true);
    try {
      final file = await pickFile();
      if (file == null || !mounted) return;

      final choice = await chooser(context, file);
      final ok = switch (choice) {
        // Backed out of choosing the part: no picture, and nothing to report.
        NoPicture() => null,
        WholePicture() => await widget.onPick(file),
        CroppedPicture(:final png) => await widget.onPickCut(png, file),
      };
      if (!mounted) return;
      if (ok == false) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(
            content: Text('That file could not be read as an image.'),
          ),
        );
      }
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _clear() async {
    setState(() => _busy = true);
    try {
      await widget.onClear();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final hasPicture = widget.imagePath != null;

    return EditSection(
      title: 'Picture',
      subtitle: widget.subtitle,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Artwork(
            storedPath: widget.imagePath,
            size: 120,
            borderRadius: widget.circular ? 60 : 10,
            fallbackSeed: widget.fallbackSeed,
            fallbackIcon: widget.fallbackIcon,
          ),
          const SizedBox(width: 20),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  hasPicture
                      ? 'A picture chosen here wins over anything read out of '
                          'the files.'
                      : 'Nothing chosen. The picture shown comes from the '
                          'files, or from the album or artist above it.',
                  style: theme.textTheme.bodyMedium?.copyWith(
                    color: theme.colorScheme.onSurfaceVariant,
                  ),
                ),
                const SizedBox(height: 16),
                Wrap(
                  spacing: 12,
                  runSpacing: 8,
                  children: [
                    FilledButton.tonalIcon(
                      onPressed: _busy ? null : _pick,
                      icon: const Icon(Icons.image_outlined, size: 18),
                      label: Text(hasPicture ? 'Replace' : 'Choose a picture'),
                    ),
                    if (hasPicture)
                      OutlinedButton.icon(
                        onPressed: _busy ? null : _clear,
                        icon: const Icon(Icons.close, size: 18),
                        label: const Text('Remove'),
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

/// A list of alternative names, with a field to add another, in a card of its
/// own.
///
/// Shared by albums, tracks and copyrights: the reason is the same in all of
/// them -- a release or a song is often titled in one script on the sleeve and
/// another in the files, and both spellings should find it. The artist editor
/// uses it too, with [onUpdate] so that a name can be clicked and changed.
class AliasSection extends StatelessWidget {
  const AliasSection({
    super.key,
    required this.title,
    required this.subtitle,
    required this.aliases,
    required this.onAdd,
    required this.onRemove,
    this.onUpdate,
    this.emptyMessage = 'No other names yet.',
    this.addLabel = 'Add a name',
    this.enabled = true,
    this.sourceName = '',
  });

  final String title;
  final String subtitle;
  final List<AliasRow> aliases;
  final Future<void> Function(String alias, AliasKind kind) onAdd;
  final Future<void> Function(int aliasId) onRemove;
  final Future<void> Function(int aliasId, String alias, AliasKind kind)?
      onUpdate;

  /// Shown in place of the chips when there are none.
  final String emptyMessage;

  final String addLabel;
  final bool enabled;

  /// The name or title these are alternatives *to*, as it stands in the form:
  /// what a suggested romanisation is made from. Empty offers none.
  final String sourceName;

  @override
  Widget build(BuildContext context) {
    return EditSection(
      title: title,
      subtitle: subtitle,
      child: AliasEditor(
        aliases: aliases,
        onAdd: onAdd,
        onRemove: onRemove,
        onUpdate: onUpdate,
        emptyMessage: emptyMessage,
        addLabel: addLabel,
        enabled: enabled,
        sourceName: sourceName,
      ),
    );
  }
}

/// The names, and the row that adds one: what [AliasSection] holds, for a place
/// that has a card of its own already.
///
/// Choosing **Romanisation** for an empty field fills it in from
/// [sourceName]: the kana in a title read out as Latin letters, which is the
/// part of Japanese that can be read without a dictionary. Kanji are left in
/// place and selected, for the person to type over. See `romanize.dart`.
///
/// With [onUpdate], a name is a button: clicking it loads it into the field, kind
/// and all, to be changed there. Enter or the check mark writes it back where it
/// was; the cross, Escape, or clicking the same name again lets it go. Without
/// it, names can only be added and removed, which is all an album's or a track's
/// have ever done.
class AliasEditor extends StatefulWidget {
  const AliasEditor({
    super.key,
    required this.aliases,
    required this.onAdd,
    required this.onRemove,
    this.onUpdate,
    this.emptyMessage = 'No other names yet.',
    this.addLabel = 'Add a name',
    this.editLabel = 'Change this name',
    this.enabled = true,
    this.sourceName = '',
  });

  final List<AliasRow> aliases;
  final Future<void> Function(String alias, AliasKind kind) onAdd;
  final Future<void> Function(int aliasId) onRemove;

  /// Rewrites a name where it stands. Null means names are not editable.
  final Future<void> Function(int aliasId, String alias, AliasKind kind)?
      onUpdate;

  /// Shown in place of the chips when there are none.
  final String emptyMessage;

  /// What the field is called while it is for a new name, and while it is for
  /// changing one that is there.
  final String addLabel;
  final String editLabel;

  final bool enabled;

  /// The name or title these are alternatives *to*, as it stands in the form:
  /// what a suggested romanisation is made from. Empty offers none.
  final String sourceName;

  @override
  State<AliasEditor> createState() => _AliasEditorState();
}

class _AliasEditorState extends State<AliasEditor> {
  final _controller = TextEditingController();
  final _focus = FocusNode();
  var _kind = AliasKind.alias;
  var _busy = false;

  /// The name that is loaded in the field to be changed, or null when the field
  /// is for adding one.
  int? _editingId;

  /// The kind the row was on before a name was loaded, so that letting it go
  /// puts the row back as it was, not on the kind of a name that is not there.
  var _kindBeforeEditing = AliasKind.alias;

  /// What had been typed for a new name when one was loaded over it, so that
  /// clicking a name does not throw away half of another. Put back when the
  /// loaded one is let go of or written.
  String? _draft;

  /// What this filled in on the person's behalf, for as long as it is still
  /// exactly what is in the field -- so that it can be taken back when the kind
  /// changes again, and never mistaken for something they typed.
  String? _suggested;

  @override
  void initState() {
    super.initState();
    // So the note under the field follows what is in it.
    _controller.addListener(_onTyped);
  }

  void _onTyped() {
    if (mounted) setState(() {});
  }

  @override
  void didUpdateWidget(AliasEditor old) {
    super.didUpdateWidget(old);
    // The name being changed was taken away from somewhere else -- another
    // window's worth of edits, or the Remove on its own chip -- so what is in the
    // field is for nothing any more.
    final editing = _editingId;
    if (editing != null && !widget.aliases.any((alias) => alias.id == editing)) {
      _stopEditing();
    }
  }

  @override
  void dispose() {
    _controller.dispose();
    _focus.dispose();
    super.dispose();
  }

  /// Loads [alias] into the field to be changed -- or, when it is the one already
  /// loaded, lets it go: a second click is the way back that is nearest to hand.
  void _edit(AliasRow alias) {
    if (_editingId == alias.id) {
      _stopEditing();
      return;
    }
    setState(() {
      if (_editingId == null) {
        _kindBeforeEditing = _kind;
        _draft = _controller.text.isEmpty ? null : _controller.text;
      }
      _editingId = alias.id;
      _kind = alias.kind;
      // Not a suggestion: what is in the field is a name that is there, and the
      // kind menu must never swap it for a romanisation.
      _suggested = null;
    });
    _controller.value = TextEditingValue(
      text: alias.alias,
      selection: TextSelection.collapsed(offset: alias.alias.length),
    );
    _focus.requestFocus();
  }

  /// Puts the row back to adding: nothing loaded, the field as it was before one
  /// was -- empty, or holding what had been typed -- and the kind with it.
  void _stopEditing() {
    if (_editingId == null) return;
    final draft = _draft ?? '';
    setState(() {
      _editingId = null;
      _draft = null;
      _kind = _kindBeforeEditing;
      _suggested = null;
    });
    _controller.value = TextEditingValue(
      text: draft,
      selection: TextSelection.collapsed(offset: draft.length),
    );
  }

  /// What a romanisation of [AliasEditor.sourceName] would be, or null when
  /// there is nothing worth offering: no kana to read, nothing that changes
  /// how it would be found, or an alias that already says it.
  Romanized? _romanisation() {
    final source = widget.sourceName.trim();
    if (source.isEmpty) return null;
    final read = romanize(source);
    if (!read.converted) return null;

    // Compared the way the library compares names. "ＡＢＣ" and "ABC" are the
    // same name, and so are two aliases differing only in case.
    final key = normalizeKey(read.text);
    if (key.isEmpty || key == normalizeKey(source)) return null;
    if (widget.aliases.any((a) => normalizeKey(a.alias) == key)) return null;
    return read;
  }

  /// Fills the field for a romanisation, when there is something to fill it
  /// with and nothing of the person's own to lose.
  void _kindChanged(AliasKind? value) {
    final kind = value ?? _kind;
    setState(() => _kind = kind);

    // Only what is this section's to replace: an empty field, or its own last
    // suggestion untouched. What somebody typed stays.
    final text = _controller.text;
    if (text.isNotEmpty && text != _suggested) return;

    final suggestion = kind == AliasKind.romanization ? _romanisation() : null;
    if (suggestion != null) {
      final unread = suggestion.unread;
      _suggested = suggestion.text;
      _controller.value = TextEditingValue(
        text: suggestion.text,
        // Whatever it could not read, ready to be typed over; the end of it
        // when it read everything.
        selection: unread != null
            ? TextSelection(baseOffset: unread.start, extentOffset: unread.end)
            : TextSelection.collapsed(offset: suggestion.text.length),
      );
      _focus.requestFocus();
    } else if (_suggested != null) {
      // It was a romanisation, and this is not one any more.
      _suggested = null;
      _controller.clear();
    }
  }

  /// What to say under the field, if anything. Worked out from what is there,
  /// not remembered, so it is right however the text got there.
  String? _note() {
    if (_kind != AliasKind.romanization) return null;
    if (needsReading(_controller.text)) {
      return "Anything it can't read, kanji especially, is left as it is. "
          'Type its reading over it.';
    }
    if (_controller.text.isEmpty) {
      // Nothing was filled in, and it is not for want of a title: it has no
      // kana, only characters that need a dictionary. Hangul lands here too,
      // which is why this does not name a script.
      final read = romanize(widget.sourceName);
      if (!read.converted && !read.isComplete) {
        return "It can't read these on its own, kanji especially. Type the "
            'romanisation yourself.';
      }
    }
    return null;
  }

  Future<void> _run(Future<void> Function() action) async {
    if (_busy) return;
    setState(() => _busy = true);
    try {
      await action();
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _add() async {
    // Enter reaches here without going through the button, which is greyed out
    // while a save is under way. Clearing the field for an add that never
    // happened would throw away what was typed.
    if (!widget.enabled) return;
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    await _run(() async {
      await widget.onAdd(text, _kind);
      _controller.clear();
      _suggested = null;
    });
  }

  /// Writes the loaded name back where it was, as what the field now says.
  ///
  /// Nothing for a field with nothing in it: that is not a name, and a name that
  /// is wanted gone has its own cross.
  Future<void> _update() async {
    if (!widget.enabled) return;
    final id = _editingId;
    final write = widget.onUpdate;
    if (id == null || write == null) return;
    final text = _controller.text.trim();
    if (text.isEmpty) return;
    await _run(() async {
      await write(id, text, _kind);
      // Written, so the row is for adding again.
      if (mounted) _stopEditing();
    });
  }

  /// What Enter and the check mark do: add a name, or write back the one that is
  /// loaded.
  Future<void> _submit() => _editingId == null ? _add() : _update();

  Future<void> _remove(AliasRow alias) async {
    // Its own cross while it is loaded: what is in the field was for it.
    if (_editingId == alias.id) _stopEditing();
    await _run(() => widget.onRemove(alias.id));
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final enabled = widget.enabled && !_busy;
    final note = _note();
    final editable = widget.onUpdate != null;
    final editing = _editingId != null;
    final phone = isCompact(context);
    final name = CallbackShortcuts(
      // Escape lets a loaded name go; with nothing loaded it is not this
      // field's key.
      bindings: {
        if (editing)
          const SingleActivator(LogicalKeyboardKey.escape): _stopEditing,
      },
      child: EditField(
        controller: _controller,
        focusNode: _focus,
        label: editing ? widget.editLabel : widget.addLabel,
        onSubmitted: (_) => _submit(),
      ),
    );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.aliases.isEmpty)
          Text(
            widget.emptyMessage,
            style: theme.textTheme.bodyMedium?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          )
        else
          Wrap(
            spacing: 8,
            runSpacing: 8,
            children: [
              for (final alias in widget.aliases)
                editable
                    ? InputChip(
                        key: ValueKey('alias-${alias.id}'),
                        label: Text(alias.alias),
                        avatar: Tooltip(
                          message: aliasKindLabel(alias.kind),
                          child: const Icon(Icons.label_outline, size: 16),
                        ),
                        // The one whose text is in the field below.
                        selected: _editingId == alias.id,
                        showCheckmark: false,
                        onPressed: enabled ? () => _edit(alias) : null,
                        onDeleted: enabled ? () => _remove(alias) : null,
                      )
                    : Chip(
                        label: Text(alias.alias),
                        avatar: Tooltip(
                          message: aliasKindLabel(alias.kind),
                          child: const Icon(Icons.label_outline, size: 16),
                        ),
                        onDeleted: enabled ? () => _remove(alias) : null,
                      ),
            ],
          ),
        const SizedBox(height: 16),
        // On a phone the name has a line to itself, and the kind and the button
        // the one under it.
        if (phone) ...[name, const SizedBox(height: 12)],
        Row(
          children: [
            if (!phone) ...[
              Expanded(child: name),
              const SizedBox(width: 12),
            ],
            Expanded(
              flex: phone ? 1 : 0,
              child: SizedBox(
                width: phone ? null : 200,
                child: DropdownButtonFormField<AliasKind>(
                isExpanded: true,
                initialValue: _kind,
                decoration: const InputDecoration(
                  labelText: 'Kind',
                  isDense: true,
                  border: OutlineInputBorder(),
                ),
                items: [
                  for (final kind in AliasKind.values)
                    DropdownMenuItem(
                      value: kind,
                      child: Text(aliasKindLabel(kind)),
                    ),
                ],
                onChanged: _kindChanged,
              ),
            ),
            ),
            const SizedBox(width: 12),
            IconButton.filledTonal(
              tooltip: editing ? 'Update' : 'Add',
              onPressed: enabled ? _submit : null,
              icon: Icon(editing ? Icons.check : Icons.add),
            ),
            if (editing)
              IconButton(
                tooltip: 'Cancel',
                onPressed: enabled ? _stopEditing : null,
                icon: const Icon(Icons.close),
              ),
          ],
        ),
        if (note != null)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              note,
              style: theme.textTheme.bodySmall?.copyWith(
                color: theme.colorScheme.onSurfaceVariant,
              ),
            ),
          ),
      ],
    );
  }
}
