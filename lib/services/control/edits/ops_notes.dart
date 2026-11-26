import 'package:marmelade_control/marmelade_control.dart';

import '../../../data/db/database.dart' show LinkKind, LyricsFormat;
import '../../../data/repositories/edit_repository.dart' show ArtistEdit, LinkRow;
import '../../../data/repositories/lyrics_repository.dart' show LyricsEntry;
import '../../../features/edit/link_visuals.dart' show inferLinkKind;
import 'operation.dart';

// Notes, links and lyrics: text the person reads, none of which changes a name
// the library is organised by. The `notesNamesLinks` tier.

final noteOperations = <Operation>[
  const _SetArtistNotes(),
  const _SetFranchiseNotes(),
  const _AddLink(),
  const _RemoveLink(),
  const _SetLyrics(),
  const _RemoveLyrics(),
  // Undo only.
  const _RestoreLyrics(),
];

abstract class _NoteOp extends Operation {
  const _NoteOp();
  @override
  PolicyTier get tier => PolicyTier.notesNamesLinks;
}

String? _blankToNull(String text) => text.trim().isEmpty ? null : text.trim();

Future<ArtistEdit> _artist(EditContext c, Ref ref) async =>
    await c.edits.watchArtist(ref.id).first ?? (throw OperationError('There is no $ref.'));

class _SetArtistNotes extends _NoteOp {
  const _SetArtistNotes();

  @override
  String get name => 'artist.setNotes';
  @override
  String get title => 'Write an artist\'s notes';
  @override
  String get description =>
      'Replaces the notes on an artist\'s page (Markdown). An empty text removes '
      'them. Read the current notes first with get_artist if they should be '
      'kept and added to.';
  @override
  Map<String, Object?> get properties => {
        'artist': refProperty({RefKind.artist}, 'The artist'),
        'notes': {'type': 'string', 'maxLength': 20000},
      };
  @override
  List<String> get required => const ['artist', 'notes'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('artist', {RefKind.artist});
    final wanted = _blankToNull(args.text('notes', allowEmpty: true, max: 20000));
    final artist = await _artist(context, ref);
    final before = {'notes': artist.description};
    checkDrift(args, before, '${artist.name}\'s notes');
    final what = wanted == null ? 'Remove ${artist.name}\'s notes' : 'Write ${artist.name}\'s notes';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: artist.description == wanted,
      run: (c) async {
        // Every other field passed back as it is: saveArtist clears what it
        // is not given.
        await c.edits.saveArtist(
          ref.id,
          name: artist.name,
          sortName: artist.sortName,
          kind: artist.kind,
          disambiguation: artist.disambiguation,
          description: wanted,
          neverSplit: artist.neverSplit,
        );
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: {'notes': wanted}),
          inverse: [
            {'op': name, 'artist': '$ref', 'notes': artist.description ?? '', '_expect': {'notes': wanted}},
          ],
        );
      },
    );
  }
}

class _SetFranchiseNotes extends _NoteOp {
  const _SetFranchiseNotes();

  @override
  String get name => 'copyright.setNotes';
  @override
  String get title => 'Write a franchise\'s notes';
  @override
  String get description =>
      'Replaces the notes on a franchise\'s page (Markdown). An empty text '
      'removes them.';
  @override
  Map<String, Object?> get properties => {
        'copyright': refProperty({RefKind.copyright}, 'The franchise'),
        'notes': {'type': 'string', 'maxLength': 20000},
      };
  @override
  List<String> get required => const ['copyright', 'notes'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('copyright', {RefKind.copyright});
    final wanted = _blankToNull(args.text('notes', allowEmpty: true, max: 20000));
    final franchise = await context.copyrights.watchCopyrightEdit(ref.id).first ??
        (throw OperationError('There is no $ref.'));
    final before = {'notes': franchise.description};
    checkDrift(args, before, '${franchise.name}\'s notes');
    final what = wanted == null ? 'Remove ${franchise.name}\'s notes' : 'Write ${franchise.name}\'s notes';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: franchise.description == wanted,
      run: (c) async {
        await c.copyrights.save(ref.id, name: franchise.name, description: wanted);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: {'notes': wanted}),
          inverse: [
            {'op': name, 'copyright': '$ref', 'notes': franchise.description ?? '', '_expect': {'notes': wanted}},
          ],
        );
      },
    );
  }
}

/// The same link, however it was typed: scheme, case and a trailing slash
/// aside.
String _linkKey(String url) {
  var key = url.trim().toLowerCase();
  key = key.replaceFirst(RegExp(r'^https?://'), '').replaceFirst(RegExp(r'^www\.'), '');
  while (key.endsWith('/')) {
    key = key.substring(0, key.length - 1);
  }
  return key;
}

LinkRow? _findLink(List<LinkRow> links, String url) {
  final key = _linkKey(url);
  for (final l in links) {
    if (_linkKey(l.url) == key) return l;
  }
  return null;
}

class _AddLink extends _NoteOp {
  const _AddLink();

  @override
  String get name => 'artist.addLink';
  @override
  String get title => 'Add a link to an artist';
  @override
  String get description =>
      'Adds a web link to an artist: their site, a streaming or social page, '
      'a wiki. The kind is worked out from the address when not given. '
      'Nothing happens if the artist already has that link.';
  @override
  Map<String, Object?> get properties => {
        'artist': refProperty({RefKind.artist}, 'The artist'),
        'url': {'type': 'string', 'format': 'uri', 'maxLength': 2000},
        'kind': {
          'type': 'string',
          'enum': [for (final k in LinkKind.values) k.name],
        },
        'label': {'type': 'string', 'maxLength': 200},
      };
  @override
  List<String> get required => const ['artist', 'url'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('artist', {RefKind.artist});
    final url = args.text('url', max: 2000);
    final parsed = Uri.tryParse(url);
    if (parsed == null || !(parsed.scheme == 'http' || parsed.scheme == 'https') || parsed.host.isEmpty) {
      throw OperationError('"$url" is not a web address (http or https).');
    }
    final kind = args.has('kind') ? args.choice('kind', LinkKind.values) : inferLinkKind(url);
    final label = args.optionalText('label', max: 200);
    final artist = await _artist(context, ref);
    final links = await context.edits.watchArtistLinks(ref.id).first;
    final existing = _findLink(links, url);
    final before = {'present': existing != null};
    checkDrift(args, before, '${artist.name}\'s links');
    return Prepared(
      description: 'Add the ${kind.name} link $url to ${artist.name}',
      target: ref,
      before: before,
      noop: existing != null,
      run: (c) async {
        await c.edits.addArtistLink(ref.id, url, kind: kind, label: _blankToNull(label ?? ''));
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Added the ${kind.name} link $url to ${artist.name}', target: ref, before: before, after: {'present': true}),
          inverse: [
            {'op': 'artist.removeLink', 'artist': '$ref', 'url': url, '_expect': {'present': true}},
          ],
        );
      },
    );
  }
}

class _RemoveLink extends _NoteOp {
  const _RemoveLink();

  @override
  String get name => 'artist.removeLink';
  @override
  String get title => 'Remove a link from an artist';
  @override
  String get description => 'Removes one of an artist\'s links, matched by its address.';
  @override
  Map<String, Object?> get properties => {
        'artist': refProperty({RefKind.artist}, 'The artist'),
        'url': {'type': 'string', 'maxLength': 2000},
      };
  @override
  List<String> get required => const ['artist', 'url'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('artist', {RefKind.artist});
    final url = args.text('url', max: 2000);
    final artist = await _artist(context, ref);
    final existing = _findLink(await context.edits.watchArtistLinks(ref.id).first, url);
    final before = {'present': existing != null};
    checkDrift(args, before, '${artist.name}\'s links');
    if (existing == null) {
      if (args.expect != null) {
        return Prepared(description: 'Remove the link $url', target: ref, before: before, run: null);
      }
      throw OperationError('${artist.name} has no link to $url.');
    }
    return Prepared(
      description: 'Remove the link ${existing.url} from ${artist.name}',
      target: ref,
      before: before,
      run: (c) async {
        await c.edits.removeArtistLink(existing.id);
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Removed the link ${existing.url} from ${artist.name}', target: ref, before: before, after: {'present': false}),
          inverse: [
            {
              'op': 'artist.addLink',
              'artist': '$ref',
              'url': existing.url,
              'kind': existing.kind.name,
              if (existing.label != null) 'label': existing.label,
              '_expect': {'present': false},
            },
          ],
        );
      },
    );
  }
}

// ----------------------------------------------------------------- lyrics

String? _language(Args args) {
  final text = args.optionalText('language', max: 35)?.trim();
  return text == null || text.isEmpty ? null : text;
}

String _which(String? language) => language == null ? 'lyrics' : '$language lyrics';

Future<LyricsEntry?> _lyricsOf(EditContext c, int trackId, String? language) async =>
    (await c.lyrics.watch(trackId).first).forLanguage(language);

/// How to put a document back the way it was: its own text, or the file it
/// was read from, and its timing offset.
Map<String, Object?> _restoreArgs(Ref track, String? language, LyricsEntry? was, String? nowText) => {
      'op': 'track.restoreLyrics',
      'track': '$track',
      'language': ?language,
      if (was != null && was.filePath != null) 'path': was.filePath,
      if (was != null) 'text': was.raw ?? '',
      if (was != null) 'format': was.format.name,
      if (was != null && was.offset != Duration.zero) 'offsetMs': was.offset.inMilliseconds,
      '_expect': {'text': nowText},
    };

const _lyricsProperties = {
  'language': {
    'type': 'string',
    'description': 'Leave out for the original lyrics; a language code such as "en" for a translation.',
  },
};

class _SetLyrics extends _NoteOp {
  const _SetLyrics();

  @override
  String get name => 'track.setLyrics';
  @override
  String get title => 'Write a track\'s lyrics';
  @override
  String get description =>
      'Sets a track\'s lyrics, or one translation of them, replacing what is '
      'there. Markdown by default; "lrc" for timed lyrics. A document read from '
      'a file stops following the file.';
  @override
  Map<String, Object?> get properties => {
        'track': refProperty({RefKind.track}, 'The track'),
        'text': {'type': 'string', 'minLength': 1, 'maxLength': 100000},
        ..._lyricsProperties,
        'format': {
          'type': 'string',
          'enum': [for (final f in LyricsFormat.values) f.name],
          'default': 'markdown',
        },
      };
  @override
  List<String> get required => const ['track', 'text'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('track', {RefKind.track});
    final text = args.text('text', max: 100000);
    final format = args.choice('format', LyricsFormat.values, fallback: LyricsFormat.markdown);
    final language = _language(args);
    final title = await nameOf(context, ref);
    final was = await _lyricsOf(context, ref.id, language);
    final before = {'text': was?.raw};
    final what = was == null ? 'Add ${_which(language)} to "$title"' : 'Replace the ${_which(language)} of "$title"';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: was != null && was.filePath == null && was.raw == text.trim() && was.format == format,
      run: (c) async {
        await c.lyrics.save(ref.id, language: language, content: text, format: format);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: {'text': text.trim()}),
          inverse: [_restoreArgs(ref, language, was, text.trim())],
        );
      },
    );
  }
}

class _RemoveLyrics extends _NoteOp {
  const _RemoveLyrics();

  @override
  String get name => 'track.removeLyrics';
  @override
  String get title => 'Remove a track\'s lyrics';
  @override
  String get description => 'Removes a track\'s lyrics, or one translation. A linked file is left on disk.';
  @override
  Map<String, Object?> get properties => {
        'track': refProperty({RefKind.track}, 'The track'),
        ..._lyricsProperties,
      };
  @override
  List<String> get required => const ['track'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('track', {RefKind.track});
    final language = _language(args);
    final title = await nameOf(context, ref);
    final was = await _lyricsOf(context, ref.id, language);
    if (was == null) throw OperationError('"$title" has no ${_which(language)}.');
    final what = 'Remove the ${_which(language)} of "$title"';
    return Prepared(
      description: what,
      target: ref,
      before: {'text': was.raw},
      run: (c) async {
        await c.lyrics.remove(ref.id, language: language);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: {'text': was.raw}, after: {'text': null}),
          inverse: [_restoreArgs(ref, language, was, null)],
        );
      },
    );
  }
}

class _RestoreLyrics extends _NoteOp {
  const _RestoreLyrics();

  @override
  bool get internal => true;
  @override
  String get name => 'track.restoreLyrics';
  @override
  String get title => 'Put lyrics back';
  @override
  String get description => 'Undoes track.setLyrics and track.removeLyrics.';
  @override
  Map<String, Object?> get properties => const {};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('track', {RefKind.track});
    final language = _language(args);
    final title = await nameOf(context, ref);
    final now = await _lyricsOf(context, ref.id, language);
    final before = {'text': now?.raw};
    checkDrift(args, before, 'The ${_which(language)} of "$title"');
    final path = args.optionalText('path', max: 4000);
    final text = args.optionalText('text', max: 100000);
    final format = args.choice('format', LyricsFormat.values, fallback: LyricsFormat.markdown);
    final offset = args.optionalInt('offsetMs');
    return Prepared(
      description: 'Put back the ${_which(language)} of "$title"',
      target: ref,
      before: before,
      run: (c) async {
        var restored = false;
        if (path != null) restored = await c.lyrics.link(ref.id, language: language, path: path);
        if (!restored) {
          if (text == null || text.trim().isEmpty) {
            await c.lyrics.remove(ref.id, language: language);
          } else {
            await c.lyrics.save(ref.id, language: language, content: text, format: format);
          }
        }
        if (offset != null) {
          await c.settle();
          final entry = await _lyricsOf(c, ref.id, language);
          if (entry != null) await c.lyrics.setOffset(entry.id, Duration(milliseconds: offset));
        }
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Put back the ${_which(language)} of "$title"', target: ref),
        );
      },
    );
  }
}
