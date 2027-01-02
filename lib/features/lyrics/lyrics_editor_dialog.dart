import 'package:file_selector/file_selector.dart';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart' show LogicalKeyboardKey;
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../data/repositories/lyrics_repository.dart';
import '../../domain/lyrics/lyrics_document.dart';
import '../../domain/models/library_views.dart';
import '../../widgets/time_text.dart';
import 'search_the_web_button.dart';
import '../../app/screen_size.dart';
import '../../l10n/tr.dart';

/// Opens the lyrics editor for [trackId].
///
/// Not dismissible by tapping outside: the only ways out are the header's
/// close button and the system back gesture, both of which go through the
/// same unsaved-changes check either way.
Future<void> showLyricsEditorDialog(
  BuildContext context, {
  required int trackId,
}) {
  return showDialog<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => LyricsEditorDialog(trackId: trackId),
  );
}

/// Where lyrics get written, pasted, linked, and timed against the music.
///
/// A dialog rather than a form section: writing out a whole song and lining
/// its paragraphs up with the music both want room, and both want the rest
/// of the editor out of the way while they happen. See `lyrics_section.dart`
/// for the card that opens this from the track editor.
///
/// Every language is a draft of its own, and the one Save button writes them
/// all -- along with the order the translations were put in. Switching
/// language, or starting a new one, costs nothing that was typed elsewhere.
class LyricsEditorDialog extends ConsumerStatefulWidget {
  const LyricsEditorDialog({super.key, required this.trackId});

  final int trackId;

  @override
  ConsumerState<LyricsEditorDialog> createState() =>
      _LyricsEditorDialogState();
}

/// One language's text while it is being edited.
///
/// The dialog keeps one of these for every language it has opened, so moving
/// between languages -- or starting a new one -- never costs what was typed in
/// another. Nothing here is written until Save, and Save writes them all.
class _Draft {
  _Draft(this.language, String stored)
      : controller = TextEditingController(text: stored),
        baseline = stored;

  /// Null is the original.
  final String? language;
  final TextEditingController controller;

  /// What the stored document said when this was last read into [controller]:
  /// the yardstick for whether anything has changed since.
  String baseline;

  /// Compared trimmed, because that is how lyrics are stored -- a trailing
  /// newline is not an edit.
  bool get dirty => controller.text.trim() != baseline.trim();
}

class _LyricsEditorDialogState extends ConsumerState<LyricsEditorDialog> {
  final _textFocus = FocusNode();

  /// Every language opened so far, by tag. Null is the original.
  final _drafts = <String?, _Draft>{};

  /// Drafts removed while their text field was still on screen.
  ///
  /// Disposed with the dialog, not at once: a field that is about to be
  /// replaced is still listening to its controller for one more frame.
  final _retired = <_Draft>[];

  /// Which document is open for editing. Null is the original.
  String? _language;

  /// Translations begun here, in the order they were started.
  ///
  /// They are tabs, not rows: a translation only exists in the library once
  /// it has words and Save has been pressed, but the tab is there from the
  /// moment it is asked for -- including while still empty.
  final _begun = <String>[];

  /// The order the translations were put in by hand. Empty until they are.
  ///
  /// Held here until Save, like any edit: a tab begun here has no row to
  /// carry a place until it does. Languages that have since come or gone are
  /// reconciled in [_translationOrder].
  var _arranged = <String>[];

  /// Whether the translations have been rearranged since the last save.
  var _orderTouched = false;

  var _busy = false;

  @override
  void dispose() {
    for (final draft in [..._drafts.values, ..._retired]) {
      draft.controller.dispose();
    }
    _textFocus.dispose();
    super.dispose();
  }

  void _edited() {
    if (mounted) setState(() {});
  }

  /// The draft for [language], made from what is stored the first time it is
  /// asked for.
  _Draft _draft(String? language, TrackLyrics? stored) {
    return _drafts.putIfAbsent(language, () {
      final draft = _Draft(language, stored?.forLanguage(language)?.raw ?? '');
      draft.controller.addListener(_edited);
      return draft;
    });
  }

  _Draft? get _current => _drafts[_language];

  bool get _dirty => _drafts.values.any((d) => d.dirty) || _orderTouched;

  /// Brings every draft with no edits of its own up to date with what is
  /// stored, and leaves any with edits exactly as they are.
  ///
  /// Called from build because the documents arrive from a stream; the dirty
  /// check is what stops a late arrival -- linking a file, say -- from
  /// overwriting typing.
  void _follow(TrackLyrics? stored) {
    for (final draft in _drafts.values) {
      if (draft.dirty) continue;
      final text = stored?.forLanguage(draft.language)?.raw ?? '';
      if (text == draft.baseline) continue;
      draft.baseline = text;
      draft.controller.text = text;
    }
  }

  /// The translations in the order they are shown.
  ///
  /// Those arranged by hand come first, where they still exist. Then every
  /// other: the stored ones in their stored order, then any begun here -- so a
  /// translation that turns up later, from a linked file, lands at the end
  /// instead of jumping in among the ones somebody placed.
  List<String> _translationOrder(TrackLyrics? stored) {
    final existing = <String>[
      for (final entry in stored?.translations ?? const <LyricsEntry>[])
        entry.language!,
    ];
    for (final code in _begun) {
      if (!existing.contains(code)) existing.add(code);
    }
    final kept = [
      for (final code in _arranged)
        if (existing.contains(code)) code,
    ];
    return [
      ...kept,
      for (final code in existing)
        if (!kept.contains(code)) code,
    ];
  }

  void _select(String? language) => setState(() => _language = language);

  void _reorder(List<String> shown, int oldIndex, int newIndex) {
    if (oldIndex == newIndex) return;
    final next = [...shown];
    next.insert(newIndex, next.removeAt(oldIndex));
    setState(() {
      _arranged = next;
      _orderTouched = true;
    });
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

  /// Writes everything that has changed, in every language, as one save.
  Future<void> _save() => _run(() async {
        final stored = ref.read(trackLyricsProvider(widget.trackId)).value;
        final documents = {
          for (final draft in _drafts.values)
            if (draft.dirty) draft.language: draft.controller.text,
        };
        final shown = _translationOrder(stored);
        await ref.read(lyricsRepositoryProvider).saveAll(
              widget.trackId,
              documents: documents,
              // Only when there is an order to keep. A translation saved for
              // the first time would otherwise slot in alphabetically and its
              // tab would jump the moment it was saved; one never rearranged
              // and never added to is left in the order it has always had.
              translationOrder:
                  _orderTouched || _begun.isNotEmpty ? shown : null,
            );
        for (final draft in _drafts.values) {
          if (documents.containsKey(draft.language)) {
            draft.baseline = draft.controller.text.trim();
          }
        }
        // Frozen as saved, so the tabs hold still while the stream catches up
        // with what was just written.
        _arranged = shown;
        _orderTouched = false;
      });

  Future<void> _link() => _run(() async {
        final file = await openFile(
          acceptedTypeGroups: [
            XTypeGroup(label: tr('Lyrics'), extensions: ['md', 'lrc', 'txt']),
          ],
        );
        if (file == null) return;
        final ok = await ref.read(lyricsRepositoryProvider).link(
              widget.trackId,
              language: _language,
              path: file.path,
            );
        if (!ok && mounted) {
          ScaffoldMessenger.of(context).showSnackBar(
            SnackBar(content: Text(tr('That file could not be read.'))),
          );
        }
      });

  Future<void> _lookNextToTheFile() => _run(() async {
        final linked = await ref
            .read(lyricsRepositoryProvider)
            .importSidecars(widget.trackId);
        if (!mounted) return;
        ScaffoldMessenger.of(context).showSnackBar(
          SnackBar(
            content: Text(
              linked == 0
                  ? tr('No lyrics file named after the audio file sits next to it.')
                  : tr('Linked {0} {0:file|files}.', [linked]),
            ),
          ),
        );
      });

  /// Starts a translation, keeping everything already typed.
  ///
  /// The tab opens beside the others and nothing in any of them is touched;
  /// they are all saved together, by the one Save button.
  Future<void> _addTranslation() async {
    final entered = await showDialog<String>(
      context: context,
      builder: (context) => const _LanguageDialog(),
    );
    // Lower case, the way a linked `song.en.md` is read: tags are not case
    // sensitive, and "EN" beside "en" would be two documents for one language.
    final code = entered?.trim().toLowerCase();
    if (code == null || code.isEmpty || !mounted) return;

    final stored = ref.read(trackLyricsProvider(widget.trackId)).value;
    setState(() {
      // Typing a language that is already here goes to it. Starting it over
      // would blank a document that has words in it.
      if (!_translationOrder(stored).contains(code)) _begun.add(code);
      _language = code;
    });
  }

  /// Removes the open document: from the library if it is stored, and from the
  /// dialog too if it is a translation.
  Future<void> _deleteCurrent() => _run(() async {
        final language = _language;
        await ref
            .read(lyricsRepositoryProvider)
            .remove(widget.trackId, language: language);

        final draft = _drafts[language];
        if (draft == null) return;
        if (language == null) {
          // The original is always there, just empty.
          draft.baseline = '';
          draft.controller.clear();
          return;
        }
        _drafts.remove(language);
        _retired.add(draft);
        _begun.remove(language);
        _arranged = [
          for (final code in _arranged)
            if (code != language) code,
        ];
        _language = null;
      });

  /// Inserts a `[mm:ss.cc]` stamp at the cursor, then moves the cursor to the
  /// start of the following line so the next line is ready to type straight
  /// after marking when it starts.
  void _insertStamp(Duration at) {
    final controller = _current?.controller;
    if (controller == null) return;
    final text = controller.text;
    final selection = controller.selection;
    final cursor = selection.isValid ? selection.start : text.length;
    final stamp = _formatStamp(at);

    final inserted = text.replaceRange(cursor, cursor, stamp);
    final nextLineBreak = inserted.indexOf('\n', cursor + stamp.length);
    final nextCursor =
        nextLineBreak == -1 ? cursor + stamp.length : nextLineBreak + 1;

    controller.value = TextEditingValue(
      text: inserted,
      selection: TextSelection.collapsed(offset: nextCursor),
    );
    _textFocus.requestFocus();
  }

  /// Stamps the line the caret is on, from the keyboard.
  ///
  /// The button beside the scrubber does the same thing, but timing a song by
  /// hand means one press per line for three minutes: reaching for the mouse
  /// between every one of them is what makes the job miserable, and the
  /// pointer is nowhere near the words anyway. Ctrl+Enter keeps both hands
  /// where the typing is, and the caret is already on the next line
  /// afterwards, so the whole song is the same keystroke over and over.
  ///
  /// Only while this very track is the one playing: stamping a position read
  /// off a different song would write plausible nonsense.
  void _stampFromKeyboard() {
    final player = ref.read(playerProvider);
    if (player.current?.trackId != widget.trackId) return;
    _insertStamp(ref.read(playbackPositionProvider).value ?? Duration.zero);
  }

  Future<void> _requestClose() async {
    if (!_dirty) {
      Navigator.of(context).pop();
      return;
    }
    final discard = await _confirmDiscard();
    if (discard && mounted) Navigator.of(context).pop();
  }

  Future<bool> _confirmDiscard() async {
    final result = await showDialog<bool>(
      context: context,
      builder: (context) => AlertDialog(
        title: Text(tr('Discard unsaved changes?')),
        content: Text(
          tr('What\'s changed here hasn\'t been saved, in any language, and closing now would lose it.'),
        ),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(context).pop(false),
            child: Text(tr('Keep editing')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(context).pop(true),
            child: Text(tr('Discard')),
          ),
        ],
      ),
    );
    return result ?? false;
  }

  /// The artist half of a search, worded the way the playing view words it: the
  /// main artists, joined. Null for a track that credits nobody, rather than
  /// searching for somebody called "Unknown artist".
  static String? _searchArtist(TrackRow track) {
    final credits =
        track.mainCredits.isNotEmpty ? track.mainCredits : track.credits;
    final names = [for (final credit in credits) credit.name];
    return names.isEmpty ? null : names.join(', ');
  }

  /// The least height everything here is laid out in.
  static const _lowest = 580.0;

  @override
  Widget build(BuildContext context) {
    final phone = isCompact(context);
    // With the keyboard up on a phone, what is not needed to write goes, and
    // the words get its room.
    final typing = phone && MediaQuery.viewInsetsOf(context).bottom > 0;
    final stored = ref.watch(trackLyricsProvider(widget.trackId)).value;
    final entry = stored?.forLanguage(_language);
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final track = ref.watch(trackRowProvider(widget.trackId)).value;

    // Created before the follow so a draft opened this frame is in step with
    // what is stored, then kept in step with it as that changes.
    final current = _draft(_language, stored);
    _follow(stored);

    final parsed = LyricsDocument.parse(current.controller.text);
    final translations = _translationOrder(stored);
    final dirty = _dirty;

    return CallbackShortcuts(
      bindings: {
        const SingleActivator(LogicalKeyboardKey.enter, control: true):
            _stampFromKeyboard,
      },
      child: PopScope(
      canPop: !dirty,
      onPopInvokedWithResult: (didPop, _) {
        // Reuses _requestClose rather than repeating its confirm-then-pop
        // logic here: this closure captures build's own `context` parameter,
        // which shadows State.context and is what triggers the
        // use_build_context_synchronously lint when awaited across it.
        // _requestClose is declared outside build, so its `context` is
        // unambiguously State.context.
        if (!didPop) _requestClose();
      },
      child: Dialog(
        // The whole of a phone's screen: there is none of it to spare.
        insetPadding: phone
            ? EdgeInsets.zero
            : const EdgeInsets.symmetric(horizontal: 60, vertical: 32),
        shape: phone ? const RoundedRectangleBorder() : null,
        child: SizedBox(
          width: 760,
          // A low window scrolls to the buttons, rather than leave the words
          // a line or two between them and the title.
          child: LayoutBuilder(
            builder: (context, constraints) => SingleChildScrollView(
              child: SizedBox(
                height: typing || constraints.maxHeight > _lowest
                    ? constraints.maxHeight
                    : _lowest,
                child: Column(
                  mainAxisSize: MainAxisSize.max,
                  children: [
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 16, 8, 16),
                      child: Row(
                        children: [
                          Expanded(
                            child: Text(
                              track == null ? tr('Lyrics') : tr('Lyrics -- {0}', [track.title]),
                              style: theme.textTheme.titleMedium,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (dirty)
                            Padding(
                              padding: const EdgeInsets.only(right: 8),
                              child: Text(
                                tr('Unsaved'),
                                style: theme.textTheme.bodySmall
                                    ?.copyWith(color: scheme.tertiary),
                              ),
                            ),
                          IconButton(
                            tooltip: tr('Close'),
                            onPressed: _requestClose,
                            icon: const Icon(Icons.close),
                          ),
                        ],
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
                      child: _MiniPlayer(
                        trackId: widget.trackId,
                        onInsertStamp: _insertStamp,
                      ),
                    ),
                    const Divider(height: 1),
                    Padding(
                      padding: const EdgeInsets.fromLTRB(20, 14, 20, 0),
                      // As wide as what is in it, which the column then centres --
                      // the same as the buttons along the bottom, and as this row
                      // was when it was a Wrap.
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          if (translations.isNotEmpty) ...[
                            Flexible(
                              child: _LanguageTabs(
                                translations: translations,
                                selected: _language,
                                isDirty: (language) =>
                                    _drafts[language]?.dirty ?? false,
                                onSelected: _select,
                                onReorder: (from, to) =>
                                    _reorder(translations, from, to),
                              ),
                            ),
                            const SizedBox(width: 12),
                          ],
                          // Its words give way to the languages on a phone.
                          if (phone && translations.isNotEmpty)
                            IconButton(
                              tooltip: tr('Add a translation'),
                              onPressed: _busy ? null : _addTranslation,
                              icon: const Icon(Icons.translate, size: 18),
                            )
                          else
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _addTranslation,
                              icon: const Icon(Icons.translate, size: 18),
                              label: Text(tr('Add a translation')),
                            ),
                          // For anything there is to get rid of: a stored document,
                          // or a translation tab that never got as far as one.
                          if (entry != null || _language != null)
                            IconButton(
                              tooltip: entry != null
                                  ? tr('Delete these lyrics')
                                  : tr('Discard this translation'),
                              onPressed: _busy ? null : _deleteCurrent,
                              icon: const Icon(Icons.delete_outline),
                            ),
                        ],
                      ),
                    ),
                    if (entry?.isLinked ?? false)
                      Padding(
                        padding: const EdgeInsets.fromLTRB(20, 10, 20, 0),
                        child: _LinkedBanner(path: entry!.filePath!, onUnlink: _save),
                      ),
                    const SizedBox(height: 10),
                    Expanded(
                      child: Padding(
                        padding: const EdgeInsets.symmetric(horizontal: 20),
                        child: TextField(
                          // One field per language, so each keeps its own caret and
                          // scroll position as the tabs are switched.
                          key: ValueKey(_language),
                          controller: current.controller,
                          focusNode: _textFocus,
                          expands: true,
                          maxLines: null,
                          minLines: null,
                          textAlignVertical: TextAlignVertical.top,
                          autocorrect: false,
                          style: const TextStyle(fontFamily: 'Consolas', fontFamilyFallback: ['monospace'], height: 1.5),
                          decoration: InputDecoration(
                            border: const OutlineInputBorder(),
                            hintText: tr('# Verse 1\n[00:12.30]\nThe first line...'),
                            helperMaxLines: 2,
                            helperText: parsed.isEmpty
                                ? tr('Timestamps are optional. Without them the lyrics still show, they just do not follow the music.')
                                : '${countOf(parsed.sung.length, 'paragraph')}, ${parsed.isSynced ? tr('timed') : tr('not timed')}',
                          ),
                        ),
                      ),
                    ),
                    Padding(
                      padding: EdgeInsets.all(phone ? 12 : 20),
                      child: Wrap(
                        spacing: 12,
                        runSpacing: 8,
                        crossAxisAlignment: WrapCrossAlignment.center,
                        children: [
                          FilledButton.icon(
                            onPressed: _busy || !dirty ? null : _save,
                            icon: const Icon(Icons.check, size: 18),
                            label: Text(tr('Save lyrics')),
                          ),
                          if (!typing) ...[
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _link,
                              icon: const Icon(Icons.attach_file, size: 18),
                              label: Text(tr('Link a file')),
                            ),
                            OutlinedButton.icon(
                              onPressed: _busy ? null : _lookNextToTheFile,
                              icon: const Icon(Icons.folder_open_outlined, size: 18),
                              label: Text(tr('Look next to the file')),
                            ),
                          ],
                          // The same menu the lyrics pane offers: this is the other
                          // place somebody ends up when the words are somewhere else.
                          if (track != null && !typing)
                            SearchTheWebButton(
                              title: track.title,
                              artist: _searchArtist(track),
                            ),
                        ],
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ),
      ),
      ),
    );
  }
}

/// The languages of a track's lyrics as tabs: the original, always first and
/// fixed, then the translations, which can be dragged into any order.
///
/// A drag starts on the chip itself rather than on a handle, and a plain click
/// still selects it: a drag only begins once the pointer has moved.
class _LanguageTabs extends StatelessWidget {
  const _LanguageTabs({
    required this.translations,
    required this.selected,
    required this.isDirty,
    required this.onSelected,
    required this.onReorder,
  });

  final List<String> translations;

  /// The open language; null is the original.
  final String? selected;

  /// Whether a language has changes not yet saved.
  final bool Function(String? language) isDirty;

  final ValueChanged<String?> onSelected;

  /// Already adjusted for the dragged chip's removal, like the queue's.
  final void Function(int oldIndex, int newIndex) onReorder;

  @override
  Widget build(BuildContext context) {
    return Row(
      mainAxisSize: MainAxisSize.min,
      children: [
        _LanguageChip(
          label: tr('Original'),
          selected: selected == null,
          dirty: isDirty(null),
          onTap: () => onSelected(null),
        ),
        const SizedBox(width: 8),
        Flexible(
          child: SizedBox(
            height: 40,
            child: ReorderableListView.builder(
              scrollDirection: Axis.horizontal,
              shrinkWrap: true,
              // The default handles are drawn over the end of every item.
              // The whole chip is the handle here.
              buildDefaultDragHandles: false,
              itemCount: translations.length,
              onReorderItem: onReorder,
              // The default lifts the chip on a rectangular shadow, which
              // looks wrong on something pill-shaped.
              proxyDecorator: (child, index, animation) =>
                  Material(type: MaterialType.transparency, child: child),
              itemBuilder: (context, index) {
                final code = translations[index];
                final chip = _LanguageChip(
                  label: code,
                  selected: selected == code,
                  dirty: isDirty(code),
                  onTap: () => onSelected(code),
                );
                return ReorderableDragStartListener(
                  key: ValueKey(code),
                  index: index,
                  child: Center(
                    child: Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: translations.length > 1
                          ? Tooltip(message: tr('Drag to reorder'), child: chip)
                          : chip,
                    ),
                  ),
                );
              },
            ),
          ),
        ),
      ],
    );
  }
}

/// One language tab, with a dot when it has something not yet saved.
///
/// Several languages can be mid-edit at once, and a single "Unsaved" in the
/// header cannot say which of them.
class _LanguageChip extends StatelessWidget {
  const _LanguageChip({
    required this.label,
    required this.selected,
    required this.dirty,
    required this.onTap,
  });

  final String label;
  final bool selected;
  final bool dirty;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;

    return ChoiceChip(
      showCheckmark: false,
      materialTapTargetSize: MaterialTapTargetSize.shrinkWrap,
      selected: selected,
      onSelected: (_) => onTap(),
      label: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Text(label),
          if (dirty) ...[
            const SizedBox(width: 6),
            Icon(
              Icons.circle,
              size: 8,
              color: scheme.tertiary,
              semanticLabel: tr('Unsaved changes'),
            ),
          ],
        ],
      ),
    );
  }
}

/// Formats a `[mm:ss.cc]` stamp, matching what `LyricsDocument` parses.
String _formatStamp(Duration d) {
  final minutes = d.inMinutes;
  final seconds = d.inSeconds.remainder(60);
  final centiseconds = (d.inMilliseconds.remainder(1000) / 10).floor();
  return '[${minutes.toString().padLeft(2, '0')}:'
      '${seconds.toString().padLeft(2, '0')}.'
      '${centiseconds.toString().padLeft(2, '0')}]';
}

/// Play/pause, a seek bar, and a tappable "mark this moment" timestamp.
///
/// Bound to the app's one real player rather than a preview of its own: this
/// is the same transport as the bar at the bottom of the window, condensed
/// to one line. If [trackId] is not what is currently loaded, pressing play
/// replaces the queue with it -- the same thing pressing play anywhere else
/// in the library does -- since there is no way to time lyrics against a
/// song that is not the one playing.
class _MiniPlayer extends ConsumerStatefulWidget {
  const _MiniPlayer({required this.trackId, required this.onInsertStamp});

  final int trackId;
  final void Function(Duration at) onInsertStamp;

  @override
  ConsumerState<_MiniPlayer> createState() => _MiniPlayerState();
}

class _MiniPlayerState extends ConsumerState<_MiniPlayer> {
  /// Set while dragging, so the thumb follows the pointer instead of
  /// snapping back to whatever the engine last reported.
  double? _dragValue;

  @override
  Widget build(BuildContext context) {
    final player = ref.watch(playerProvider);
    final scheme = Theme.of(context).colorScheme;
    final isCurrent = player.current?.trackId == widget.trackId;
    final position =
        isCurrent ? (ref.watch(playbackPositionProvider).value ?? Duration.zero) : Duration.zero;
    final duration = isCurrent ? player.duration : Duration.zero;
    final isPlaying = isCurrent && player.isPlaying;
    final totalMs = duration.inMilliseconds;

    final value = _dragValue ??
        (totalMs == 0 ? 0.0 : (position.inMilliseconds / totalMs).clamp(0.0, 1.0));

    return Row(
      children: [
        IconButton(
          tooltip: isCurrent
              ? (isPlaying ? tr('Pause') : tr('Play'))
              : tr('Play this track, to time lyrics against it'),
          onPressed: () {
            final controller = ref.read(playerProvider.notifier);
            if (!isCurrent) {
              controller.playTrack(widget.trackId);
            } else {
              controller.togglePlayPause();
            }
          },
          icon: Icon(isCurrent && isPlaying ? Icons.pause : Icons.play_arrow),
        ),
        Expanded(
          child: SliderTheme(
            data: SliderThemeData(
              trackHeight: 3,
              thumbShape: RoundSliderThumbShape(
                enabledThumbRadius: _dragValue == null ? 0 : 7,
                disabledThumbRadius: 0,
              ),
              overlayShape: const RoundSliderOverlayShape(overlayRadius: 10),
              activeTrackColor: scheme.primary,
              inactiveTrackColor: scheme.surfaceContainerHighest,
            ),
            child: Slider(
              value: value,
              onChanged: !isCurrent || totalMs == 0
                  ? null
                  : (next) => setState(() => _dragValue = next),
              onChangeEnd: (next) {
                ref.read(playerProvider.notifier).seek(
                      Duration(milliseconds: (next * totalMs).round()),
                    );
                setState(() => _dragValue = null);
              },
            ),
          ),
        ),
        TextButton.icon(
          onPressed: isCurrent ? () => widget.onInsertStamp(position) : null,
          // The keyboard is the real way to do this -- see
          // _LyricsEditorDialogState._stampFromKeyboard -- and a tooltip is
          // where somebody timing their second song will look for it.
          icon: Tooltip(
            message: isCurrent
                ? tr('Stamp this line at the current position (Ctrl+Enter)')
                : tr('Play this track to time against it'),
            child: const Icon(Icons.flag_outlined, size: 16),
          ),
          label: Text(
            formatDuration(position),
            style: const TextStyle(fontFeatures: [FontFeature.tabularFigures()]),
          ),
        ),
      ],
    );
  }
}

/// Says that a file owns this document, and offers to take it back.
class _LinkedBanner extends StatelessWidget {
  const _LinkedBanner({required this.path, required this.onUnlink});

  final String path;
  final VoidCallback onUnlink;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;

    return Container(
      padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
      decoration: BoxDecoration(
        color: scheme.surfaceContainerHighest.withValues(alpha: 0.5),
        borderRadius: BorderRadius.circular(8),
      ),
      child: Row(
        children: [
          Icon(Icons.attach_file, size: 16, color: scheme.onSurfaceVariant),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              tr('Linked to {0}. Edits there win; saving here takes ownership back and unlinks the file.', [path]),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ),
        ],
      ),
    );
  }
}

/// Asks for a language tag.
class _LanguageDialog extends StatefulWidget {
  const _LanguageDialog();

  @override
  State<_LanguageDialog> createState() => _LanguageDialogState();
}

class _LanguageDialogState extends State<_LanguageDialog> {
  final _controller = TextEditingController();

  /// The ones worth one tap, chosen for this library rather than for the world.
  static const _common = ['en', 'ja', 'fr', 'de', 'es', 'ko', 'zh'];

  @override
  void initState() {
    super.initState();
    // So "Add" can say whether there is anything to add.
    _controller.addListener(() => setState(() {}));
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  /// An empty tag is not a language, and adding one would make a tab nobody
  /// could name.
  void _submit() {
    final code = _controller.text.trim();
    if (code.isNotEmpty) Navigator.of(context).pop(code);
  }

  @override
  Widget build(BuildContext context) {
    return AlertDialog(
      title: Text(tr('Add a translation')),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Wrap(
            spacing: 8,
            children: [
              for (final code in _common)
                ActionChip(
                  label: Text(code),
                  onPressed: () => Navigator.of(context).pop(code),
                ),
            ],
          ),
          const SizedBox(height: 16),
          TextField(
            controller: _controller,
            autofocus: true,
            decoration: InputDecoration(
              labelText: tr('Or a language tag'),
              hintText: 'pt-br',
              border: OutlineInputBorder(),
            ),
            onSubmitted: (_) => _submit(),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(tr('Cancel')),
        ),
        FilledButton(
          onPressed: _controller.text.trim().isEmpty ? null : _submit,
          child: Text(tr('Add')),
        ),
      ],
    );
  }
}
