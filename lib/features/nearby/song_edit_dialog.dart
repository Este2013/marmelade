import 'package:flutter/foundation.dart' show listEquals;
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../data/nearby/song_editor.dart';
import '../../data/transfer/transfer_bundle.dart';
import '../../domain/text/normalize.dart';
import '../../l10n/tr.dart';

/// What was decided about a song: to correct it, or to delete it for good.
typedef SongEditAnswer = ({SongChanges changes, bool onBoth, bool delete});

/// Corrects what matters for a sync, or deletes the song. Nothing is done here.
Future<SongEditAnswer?> showSongEditDialog(
  BuildContext context, {
  required TransferTrack song,
  required TransferBundle library,
  required String device,

  /// Of the other side, when the song is on both and can be changed there too.
  String? alsoOn,

  /// What to say before it is deleted.
  required String onDelete,
}) =>
    showDialog(
      context: context,
      builder: (context) =>
          _SongEditDialog(song: song, library: library, device: device, alsoOn: alsoOn, onDelete: onDelete),
    );

class _SongEditDialog extends StatefulWidget {
  const _SongEditDialog({
    required this.song,
    required this.library,
    required this.device,
    required this.alsoOn,
    required this.onDelete,
  });

  final TransferTrack song;
  final TransferBundle library;
  final String device;
  final String? alsoOn;
  final String onDelete;

  @override
  State<_SongEditDialog> createState() => _SongEditDialogState();
}

class _SongEditDialogState extends State<_SongEditDialog> {
  late final _names = {for (final a in widget.library.artists) a.id: a.name};
  late final _album = widget.library.albums.where((a) => a.id == widget.song.albumId).firstOrNull;
  late final List<String> _artistsWere = [
    for (final c in widget.song.credits) if (c.role == 'mainArtist') ?_names[c.artistId],
  ];

  late final _title = _field(widget.song.title);
  late final _albumTitle = _field(_album?.title ?? '');
  late final _number = _field('${widget.song.trackNo ?? ''}');
  late final _disc = _field('${widget.song.discNo ?? ''}');
  late final _year = _field('${widget.song.releaseYear ?? ''}');
  final _albumFocus = FocusNode();
  late final _artists = [..._artistsWere];

  /// Typed and not added yet. Saving takes it along.
  TextEditingController? _newArtist;

  /// The album picked from the list, until something else is typed.
  TransferAlbum? _picked;
  var _onBoth = true;

  TextEditingController _field(String text) => TextEditingController(text: text)..addListener(() => setState(() {}));

  @override
  void dispose() {
    for (final field in [_title, _albumTitle, _number, _disc, _year]) {
      field.dispose();
    }
    _albumFocus.dispose();
    super.dispose();
  }

  List<String> get _allArtists {
    final typed = _newArtist?.text.trim() ?? '';
    return [
      ..._artists,
      if (typed.isNotEmpty && !_artists.any((a) => normalizeKey(a) == normalizeKey(typed))) typed,
    ];
  }

  void _addArtist(String name) => setState(() {
        final typed = name.trim();
        if (typed.isNotEmpty && !_artists.any((a) => normalizeKey(a) == normalizeKey(typed))) _artists.add(typed);
        _newArtist?.clear();
      });

  /// The album that is meant by what was typed, or null for a new one.
  TransferAlbum? get _meant {
    final key = normalizeKey(_albumTitle.text);
    if (_picked case final picked? when normalizeKey(picked.title) == key) return picked;
    final alike = [for (final a in widget.library.albums) if (normalizeKey(a.title) == key) a];
    final artist = normalizeKey(_allArtists.firstOrNull ?? '');
    return alike.where((a) => normalizeKey(_names[a.albumArtistId] ?? '') == artist).firstOrNull ??
        (alike.length == 1 ? alike.single : null);
  }

  SongChanges get _changes {
    int? number(TextEditingController field) => int.tryParse(field.text);
    final song = widget.song;
    final title = _title.text.trim();
    final album = _albumTitle.text.trim();
    final changesAlbum = album != (_album?.title ?? '') || (_picked != null && _picked != _album);
    final meant = changesAlbum ? _meant : null;
    return SongChanges({
      if (title.isNotEmpty && title != song.title) SongChanges.title: title,
      if (!listEquals(_allArtists, _artistsWere)) SongChanges.artists: _allArtists,
      if (changesAlbum) ...{
        SongChanges.album: album.isEmpty ? null : album,
        if (album.isNotEmpty) SongChanges.albumBy: ?_names[meant?.albumArtistId],
      },
      if (number(_number) != song.trackNo) SongChanges.trackNo: number(_number),
      if (number(_disc) != song.discNo) SongChanges.discNo: number(_disc),
      if (number(_year) != song.releaseYear) SongChanges.year: number(_year),
    });
  }

  Future<void> _delete() async {
    final sure = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Delete "{0}" for good?', [widget.song.title])),
        content: ConstrainedBox(constraints: const BoxConstraints(maxWidth: 440), child: Text(widget.onDelete)),
        actions: [
          TextButton(autofocus: true, onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(context).colorScheme.error,
              foregroundColor: Theme.of(context).colorScheme.onError,
            ),
            onPressed: () => Navigator.pop(context, true),
            child: Text(tr('Delete for good')),
          ),
        ],
      ),
    );
    if (sure == true && mounted) {
      Navigator.pop<SongEditAnswer>(context, (changes: const SongChanges({}), onBoth: false, delete: true));
    }
  }

  @override
  Widget build(BuildContext context) {
    final changes = _changes;
    final colors = Theme.of(context).colorScheme;
    InputDecoration named(String label, [String? helper]) =>
        InputDecoration(labelText: label, helperText: helper, border: const OutlineInputBorder(), isDense: true);
    Widget number(String label, TextEditingController field) => Expanded(
          child: TextField(
            controller: field,
            decoration: named(label),
            keyboardType: TextInputType.number,
            inputFormatters: [FilteringTextInputFormatter.digitsOnly, LengthLimitingTextInputFormatter(4)],
          ),
        );
    final by = _names[_meant?.albumArtistId];
    return AlertDialog(
      title: Text(tr('Edit on {0}', [widget.device])),
      content: SizedBox(
        width: 480,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              const SizedBox(height: 8),
              TextField(controller: _title, autofocus: true, decoration: named(tr('Title'))),
              const SizedBox(height: 16),
              if (_artists.isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(bottom: 8),
                  child: Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      for (final name in _artists)
                        InputChip(
                          label: Text(name),
                          deleteButtonTooltipMessage: tr('Remove'),
                          onDeleted: () => setState(() => _artists.remove(name)),
                        ),
                    ],
                  ),
                ),
              Autocomplete<String>(
                optionsBuilder: (value) {
                  final key = normalizeKey(value.text);
                  return key.isEmpty
                      ? const []
                      : {for (final name in _names.values) if (normalizeKey(name).contains(key)) name}.take(20);
                },
                onSelected: _addArtist,
                fieldViewBuilder: (context, field, focus, onSubmit) {
                  if (_newArtist != field) {
                    _newArtist = field;
                    field.addListener(() {
                      if (mounted) setState(() {});
                    });
                  }
                  return TextField(
                    controller: field,
                    focusNode: focus,
                    decoration: named(tr('Add an artist')),
                    onSubmitted: (text) {
                      _addArtist(text);
                      focus.requestFocus();
                    },
                  );
                },
              ),
              const SizedBox(height: 16),
              RawAutocomplete<TransferAlbum>(
                textEditingController: _albumTitle,
                focusNode: _albumFocus,
                displayStringForOption: (album) => album.title,
                optionsBuilder: (value) {
                  final key = normalizeKey(value.text);
                  return key.isEmpty || value.text == _album?.title
                      ? const []
                      : widget.library.albums.where((a) => normalizeKey(a.title).contains(key)).take(20);
                },
                onSelected: (album) => setState(() => _picked = album),
                fieldViewBuilder: (context, field, focus, onSubmit) => TextField(
                  controller: field,
                  focusNode: focus,
                  decoration: named(
                    tr('Album'),
                    !changes.has(SongChanges.album)
                        ? null
                        : _albumTitle.text.trim().isEmpty
                            ? tr('No album')
                            : _meant == null
                                ? tr('A new album')
                                : by ?? tr('There already'),
                  ),
                ),
                optionsViewBuilder: (context, onSelected, options) => Align(
                  alignment: AlignmentDirectional.topStart,
                  child: Material(
                    elevation: 4,
                    child: ConstrainedBox(
                      constraints: const BoxConstraints(maxHeight: 240, maxWidth: 480),
                      child: ListView(
                        padding: EdgeInsets.zero,
                        shrinkWrap: true,
                        children: [
                          for (final album in options)
                            ListTile(
                              dense: true,
                              title: Text(album.title),
                              subtitle: _names[album.albumArtistId] == null ? null : Text(_names[album.albumArtistId]!),
                              onTap: () => onSelected(album),
                            ),
                        ],
                      ),
                    ),
                  ),
                ),
              ),
              const SizedBox(height: 16),
              Row(
                children: [
                  number(tr('Track number'), _number),
                  const SizedBox(width: 12),
                  number(tr('Disc'), _disc),
                  const SizedBox(width: 12),
                  number(tr('Year'), _year),
                ],
              ),
              if (widget.alsoOn case final other?)
                CheckboxListTile(
                  contentPadding: EdgeInsets.zero,
                  controlAffinity: ListTileControlAffinity.leading,
                  value: _onBoth,
                  onChanged: (on) => setState(() => _onBoth = on ?? false),
                  title: Text(tr('Change it on {0} too', [other])),
                ),
            ],
          ),
        ),
      ),
      actionsAlignment: MainAxisAlignment.spaceBetween,
      actions: [
        TextButton.icon(
          style: TextButton.styleFrom(foregroundColor: colors.error),
          onPressed: _delete,
          icon: const Icon(Icons.delete_outline),
          label: Text(tr('Delete from {0}', [widget.device])),
        ),
        Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextButton(onPressed: () => Navigator.pop(context), child: Text(tr('Cancel'))),
            const SizedBox(width: 8),
            FilledButton(
              onPressed: changes.isEmpty || _title.text.trim().isEmpty
                  ? null
                  : () => Navigator.pop<SongEditAnswer>(
                      context, (changes: changes, onBoth: widget.alsoOn != null && _onBoth, delete: false)),
              child: Text(tr('Save')),
            ),
          ],
        ),
      ],
    );
  }
}
