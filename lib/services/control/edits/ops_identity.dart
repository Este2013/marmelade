import 'package:marmelade_control/marmelade_control.dart';

import '../../../data/db/database.dart' show ArtistKind, CreditRole;
import '../../../data/repositories/edit_repository.dart' show AlbumEdit, ArtistEdit, MembershipRow, TrackEdit;
import '../../../domain/text/normalize.dart';
import 'operation.dart';
import 'ops_names.dart' show otherNamesOf, restoreOtherNames;

// Who is who, and who is credited where: renames, kinds, credits, filing.
// The `renameKindCredits` tier -- the one that changes the facts the library
// is organised by, so it starts off, and Ask me is the sensible setting.

final identityOperations = <Operation>[
  const _UpdateArtist(),
  const _UpdateAlbum(),
  const _UpdateTrack(),
  const _SetCredits(),
  const _SetSubjects(),
  const _SetTrackAlbum(),
  const _CreateArtist(),
  const _AddMember(),
  const _RemoveMember(),
  const _SetCharacterFranchise(),
  const _AddVoice(),
  const _RemoveVoice(),
  const _SetFiling(RefKind.album),
  const _SetFiling(RefKind.track),
  // Undo only.
  const _DeleteArtistIfUnused(),
];

abstract class _IdentityOp extends Operation {
  const _IdentityOp();
  @override
  PolicyTier get tier => PolicyTier.renameKindCredits;
}

Future<ArtistEdit> _artist(EditContext c, Ref ref) async =>
    await c.edits.watchArtist(ref.id).first ?? (throw OperationError('There is no $ref.'));

Future<AlbumEdit> _album(EditContext c, Ref ref) async =>
    await c.edits.watchAlbum(ref.id).first ?? (throw OperationError('There is no $ref.'));

Future<TrackEdit> _track(EditContext c, Ref ref) async =>
    await c.edits.watchTrack(ref.id).first ?? (throw OperationError('There is no $ref.'));

/// A field that can be set or cleared: absent keeps [current], null or ""
/// clears it, anything else sets it.
String? _textField(Args args, String key, String? current, {int max = 300}) {
  if (!args.has(key)) return current;
  if (args.raw[key] == null) return null;
  final text = args.text(key, allowEmpty: true, max: max).trim();
  return text.isEmpty ? null : text;
}

int? _intField(Args args, String key, int? current, {int? min, int? max}) {
  if (!args.has(key)) return current;
  return args.optionalInt(key, min: min, max: max);
}

String _show(Object? value) => value == null ? 'nothing' : '"$value"';

/// "rename it", "set its year to 2019"... for whichever fields change.
List<String> _changes(Map<String, Object?> before, Map<String, Object?> after, Map<String, String> words) => [
      for (final key in words.keys)
        if (before[key] != after[key])
          after[key] == null ? 'clear its ${words[key]}' : 'set its ${words[key]} to ${_show(after[key])}',
    ];

Future<String> _syncNote(EditContext c, bool renamed, String noun) async =>
    renamed && await syncsLibrary(c) ? ' (other computers that sync this library will see it as a new $noun)' : '';

class _UpdateArtist extends _IdentityOp {
  const _UpdateArtist();

  @override
  String get name => 'artist.update';
  @override
  String get title => 'Edit an artist';
  @override
  String get description =>
      'Changes an artist\'s name, sort name, disambiguation or kind. Fields left '
      'out stay as they are; null or "" clears a field. A renamed artist keeps '
      'the old name as a former name, so files that still say it find them.';
  @override
  Map<String, Object?> get properties => {
        'artist': refProperty({RefKind.artist}, 'The artist'),
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 300},
        'sortName': {'type': ['string', 'null'], 'maxLength': 300},
        'disambiguation': {'type': ['string', 'null'], 'maxLength': 300, 'description': 'What tells this artist apart from another of the same name.'},
        'kind': {
          'type': 'string',
          'enum': [for (final k in ArtistKind.values) k.name],
        },
      };
  @override
  List<String> get required => const ['artist'];

  static Map<String, Object?> _state(String name, String? sortName, String? disambiguation, ArtistKind kind) =>
      {'name': name, 'sortName': sortName, 'disambiguation': disambiguation, 'kind': kind.name};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('artist', {RefKind.artist});
    if (!['name', 'sortName', 'disambiguation', 'kind'].any(args.has)) {
      throw const OperationError('Give at least one of name, sortName, disambiguation, kind.');
    }
    final a = await _artist(context, ref);
    final newName = args.has('name') ? args.text('name', max: 300) : a.name;
    final sortName = _textField(args, 'sortName', a.sortName);
    final disambiguation = _textField(args, 'disambiguation', a.disambiguation);
    final kind = args.has('kind') ? args.choice('kind', ArtistKind.values) : a.kind;
    final before = _state(a.name, a.sortName, a.disambiguation, a.kind);
    final after = _state(newName, sortName, disambiguation, kind);
    checkDrift(args, before, 'The artist "${a.name}"');
    final renamed = normalizeKey(newName) != normalizeKey(a.name);
    final changes = [
      if (newName != a.name) 'rename it "$newName"',
      ..._changes(before, after, const {'sortName': 'sort name', 'disambiguation': 'disambiguation', 'kind': 'kind'}),
    ];
    final what = 'Artist "${a.name}": ${changes.join('; ')}${await _syncNote(context, renamed, 'artist')}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: changes.isEmpty,
      run: (c) async {
        await c.edits.saveArtist(
          ref.id,
          name: newName,
          sortName: sortName,
          kind: kind,
          disambiguation: disambiguation,
          // Passed back: saveArtist clears what it is not given.
          description: a.description,
          neverSplit: a.neverSplit,
        );
        await c.settle();
        final aliasesAfter = await otherNamesOf(c, ref);
        final restore = restoreOtherNames(ref, before: a.aliases, after: aliasesAfter, oldName: a.name, newName: newName);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: after),
          inverse: [
            {
              'op': name,
              'artist': '$ref',
              'name': a.name,
              'sortName': a.sortName,
              'disambiguation': a.disambiguation,
              'kind': a.kind.name,
              '_expect': after,
            },
            ?restore,
          ],
        );
      },
    );
  }
}

class _UpdateAlbum extends _IdentityOp {
  const _UpdateAlbum();

  @override
  String get name => 'album.update';
  @override
  String get title => 'Edit an album';
  @override
  String get description =>
      'Changes an album\'s title, sort title, year, album artist or whether it '
      'is a various-artists release. Fields left out stay as they are; null '
      'clears one. A retitled album keeps the old title as a former name.';
  @override
  Map<String, Object?> get properties => {
        'album': refProperty({RefKind.album}, 'The album'),
        'title': {'type': 'string', 'minLength': 1, 'maxLength': 300},
        'sortTitle': {'type': ['string', 'null'], 'maxLength': 300},
        'year': {'type': ['integer', 'null'], 'minimum': 1000, 'maximum': 3000},
        'albumArtist': {
          ...refProperty({RefKind.artist}, 'The album artist'),
          'type': ['string', 'null'],
        },
        'variousArtists': {'type': 'boolean'},
      };
  @override
  List<String> get required => const ['album'];

  static Map<String, Object?> _state(String title, String? sortTitle, int? year, int? artistId, bool various) =>
      {'title': title, 'sortTitle': sortTitle, 'year': year, 'albumArtist': artistId == null ? null : 'artist:$artistId', 'variousArtists': various};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('album', {RefKind.album});
    if (!['title', 'sortTitle', 'year', 'albumArtist', 'variousArtists'].any(args.has)) {
      throw const OperationError('Give at least one of title, sortTitle, year, albumArtist, variousArtists.');
    }
    final a = await _album(context, ref);
    final title = args.has('title') ? args.text('title', max: 300) : a.title;
    final sortTitle = _textField(args, 'sortTitle', a.sortTitle);
    final year = _intField(args, 'year', a.releaseYear, min: 1000, max: 3000);
    int? artistId = a.albumArtistId;
    if (args.has('albumArtist')) {
      final artistRef = args.optionalRef('albumArtist', {RefKind.artist});
      if (artistRef != null) await nameOf(context, artistRef);
      artistId = artistRef?.id;
    }
    final various = args.has('variousArtists') ? args.boolean('variousArtists') : a.isVariousArtists;
    final before = _state(a.title, a.sortTitle, a.releaseYear, a.albumArtistId, a.isVariousArtists);
    final after = _state(title, sortTitle, year, artistId, various);
    checkDrift(args, before, 'The album "${a.title}"');
    final renamed = normalizeKey(title) != normalizeKey(a.title);
    final changes = [
      if (title != a.title) 'retitle it "$title"',
      ..._changes(before, after, const {'sortTitle': 'sort title', 'year': 'year', 'albumArtist': 'album artist', 'variousArtists': 'various-artists flag'}),
    ];
    final what = 'Album "${a.title}": ${changes.join('; ')}${await _syncNote(context, renamed, 'album')}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: changes.isEmpty,
      run: (c) async {
        await c.edits.saveAlbum(
          ref.id,
          title: title,
          sortTitle: sortTitle,
          releaseYear: year,
          albumArtistId: artistId,
          clearAlbumArtist: artistId == null,
          isVariousArtists: various,
        );
        await c.settle();
        final aliasesAfter = await otherNamesOf(c, ref);
        final restore = restoreOtherNames(ref, before: a.aliases, after: aliasesAfter, oldName: a.title, newName: title);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: after),
          inverse: [
            {
              'op': name,
              'album': '$ref',
              'title': a.title,
              'sortTitle': a.sortTitle,
              'year': a.releaseYear,
              'albumArtist': a.albumArtistId == null ? null : 'artist:${a.albumArtistId}',
              'variousArtists': a.isVariousArtists,
              '_expect': after,
            },
            ?restore,
          ],
        );
      },
    );
  }
}

class _UpdateTrack extends _IdentityOp {
  const _UpdateTrack();

  @override
  String get name => 'track.update';
  @override
  String get title => 'Edit a track';
  @override
  String get description =>
      'Changes a track\'s title, sort title, track or disc number, or year. '
      'Fields left out stay as they are; null clears one.';
  @override
  Map<String, Object?> get properties => {
        'track': refProperty({RefKind.track}, 'The track'),
        'title': {'type': 'string', 'minLength': 1, 'maxLength': 300},
        'sortTitle': {'type': ['string', 'null'], 'maxLength': 300},
        'trackNo': {'type': ['integer', 'null'], 'minimum': 0, 'maximum': 9999},
        'discNo': {'type': ['integer', 'null'], 'minimum': 0, 'maximum': 999},
        'year': {'type': ['integer', 'null'], 'minimum': 1000, 'maximum': 3000},
      };
  @override
  List<String> get required => const ['track'];

  static Map<String, Object?> _state(String title, String? sortTitle, int? trackNo, int? discNo, int? year) =>
      {'title': title, 'sortTitle': sortTitle, 'trackNo': trackNo, 'discNo': discNo, 'year': year};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('track', {RefKind.track});
    if (!['title', 'sortTitle', 'trackNo', 'discNo', 'year'].any(args.has)) {
      throw const OperationError('Give at least one of title, sortTitle, trackNo, discNo, year.');
    }
    final t = await _track(context, ref);
    final title = args.has('title') ? args.text('title', max: 300) : t.title;
    final sortTitle = _textField(args, 'sortTitle', t.sortTitle);
    final trackNo = _intField(args, 'trackNo', t.trackNo, min: 0, max: 9999);
    final discNo = _intField(args, 'discNo', t.discNo, min: 0, max: 999);
    final year = _intField(args, 'year', t.releaseYear, min: 1000, max: 3000);
    final before = _state(t.title, t.sortTitle, t.trackNo, t.discNo, t.releaseYear);
    final after = _state(title, sortTitle, trackNo, discNo, year);
    checkDrift(args, before, 'The track "${t.title}"');
    final changes = [
      if (title != t.title) 'retitle it "$title"',
      ..._changes(before, after, const {'sortTitle': 'sort title', 'trackNo': 'track number', 'discNo': 'disc number', 'year': 'year'}),
    ];
    final what = 'Track "${t.title}": ${changes.join('; ')}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: changes.isEmpty,
      run: (c) async {
        await c.edits.saveTrack(ref.id, title: title, sortTitle: sortTitle, trackNo: trackNo, discNo: discNo, releaseYear: year);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: after),
          inverse: [
            {
              'op': name,
              'track': '$ref',
              'title': t.title,
              'sortTitle': t.sortTitle,
              'trackNo': t.trackNo,
              'discNo': t.discNo,
              'year': t.releaseYear,
              '_expect': after,
            },
          ],
        );
      },
    );
  }
}

class _SetCredits extends _IdentityOp {
  const _SetCredits();

  @override
  String get name => 'track.setCredits';
  @override
  String get title => 'Set a track\'s credits';
  @override
  String get description =>
      'Replaces a track\'s credits with this list, in order. Each credit names '
      'an artist by ref, or by "newArtist" to make one -- refused when an artist '
      'of that name exists, so same-named artists are not made by accident; '
      'use find. "creditedAs" keeps how the file spelled them.';
  @override
  Map<String, Object?> get properties => {
        'track': refProperty({RefKind.track}, 'The track'),
        'credits': {
          'type': 'array',
          'minItems': 1,
          'maxItems': 50,
          'items': {
            'type': 'object',
            'properties': {
              'artist': refProperty({RefKind.artist}, 'The artist'),
              'newArtist': {'type': 'string', 'minLength': 1, 'maxLength': 300},
              'role': {
                'type': 'string',
                'enum': [for (final r in CreditRole.values) r.name],
                'default': 'mainArtist',
              },
              'creditedAs': {'type': 'string', 'maxLength': 300},
            },
          },
        },
      };
  @override
  List<String> get required => const ['track', 'credits'];

  static List<Map<String, Object?>> _state(List<({int artistId, CreditRole role, String? creditedAs})> credits) => [
        for (final c in credits) {'artist': 'artist:${c.artistId}', 'role': c.role.name, 'creditedAs': c.creditedAs},
      ];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('track', {RefKind.track});
    final t = await _track(context, ref);
    final raw = args.raw['credits'];
    if (raw is! List || raw.isEmpty) throw const OperationError('credits must be a non-empty list.');
    final wanted = <({Ref? artist, String? newArtist, CreditRole role, String? creditedAs, String label})>[];
    for (var i = 0; i < raw.length; i++) {
      final entry = raw[i];
      if (entry is! Map) throw OperationError('credits[$i] must be an object.');
      final a = Args(Map<String, Object?>.from(entry), context.created);
      final role = a.choice('role', CreditRole.values, fallback: CreditRole.mainArtist);
      final creditedAs = a.optionalText('creditedAs', max: 300)?.trim();
      if (a.has('artist') == a.has('newArtist')) {
        throw OperationError('credits[$i] needs either "artist" (a ref) or "newArtist" (a name), not both.');
      }
      if (a.has('artist')) {
        final artist = a.ref('artist', {RefKind.artist});
        wanted.add((artist: artist, newArtist: null, role: role, creditedAs: creditedAs, label: await nameOf(context, artist)));
      } else {
        final newName = a.text('newArtist', max: 300);
        final clash = [
          for (final artist in await context.library.watchArtists(withTracksOnly: false).first)
            if (normalizeKey(artist.name) == normalizeKey(newName)) 'artist:${artist.id}',
        ];
        if (clash.isNotEmpty) {
          throw OperationError('There is already an artist called "$newName" (${clash.join(', ')}). '
              'Credit them by ref; to make a second one, create it first with artist.create and a disambiguation.');
        }
        wanted.add((artist: null, newArtist: newName, role: role, creditedAs: creditedAs, label: '$newName (new)'));
      }
    }
    final current = [for (final c in t.credits) (artistId: c.artistId, role: c.role, creditedAs: c.creditedAs)];
    final before = {'credits': _state(current)};
    checkDrift(args, before, 'The credits of "${t.title}"');
    final what = 'Credit "${t.title}" to ${wanted.map((w) => w.role == CreditRole.mainArtist ? w.label : '${w.label} (${w.role.name})').join(', ')}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      run: (c) async {
        final made = <int>[];
        final credits = <({int artistId, CreditRole role, String? creditedAs})>[];
        for (final w in wanted) {
          var id = w.artist?.id;
          if (id == null) {
            id = await c.edits.createArtist(w.newArtist!);
            made.add(id);
          }
          credits.add((artistId: id, role: w.role, creditedAs: w.creditedAs == null || w.creditedAs!.isEmpty ? null : w.creditedAs));
        }
        await c.edits.setTrackCredits(ref.id, credits);
        final after = {'credits': _state(credits)};
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Credit', 'Credited'), target: ref, before: before, after: after),
          inverse: [
            {
              'op': name,
              'track': '$ref',
              'credits': [
                for (final c in current) {'artist': 'artist:${c.artistId}', 'role': c.role.name, if (c.creditedAs != null) 'creditedAs': c.creditedAs},
              ],
              '_expect': after,
            },
            for (final id in made) {'op': 'artist.deleteIfUnused', 'artist': 'artist:$id'},
          ],
        );
      },
    );
  }
}

/// Who a song is about -- "theme of" -- which is never a credit.
class _SetSubjects extends _IdentityOp {
  const _SetSubjects();

  @override
  String get name => 'track.setSubjects';
  @override
  String get title => 'Say who a track is about';
  @override
  String get description =>
      "Replaces who a track is about ('theme of': a character's theme, a "
      "boss's battle music, a character demo) with these artists, in order; an "
      "empty list clears it. Not a credit: the track's performers, its "
      "franchise and the artists' own song lists are left as they are. The "
      "franchise page's Cast view shows a character's themes beside the songs "
      'they sing.';
  @override
  Map<String, Object?> get properties => {
        'track': refProperty({RefKind.track}, 'The track'),
        'subjects': {
          'type': 'array',
          'maxItems': 20,
          'items': refProperty({RefKind.artist}, 'An artist, usually a character'),
        },
      };
  @override
  List<String> get required => const ['track', 'subjects'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('track', {RefKind.track});
    final t = await _track(context, ref);
    final raw = args.raw['subjects'];
    if (raw is! List) throw const OperationError('subjects must be a list (empty to clear).');
    final wanted = <Ref>[];
    final labels = <String>[];
    for (var i = 0; i < raw.length; i++) {
      final a = Args({'artist': raw[i]}, context.created);
      final artist = a.ref('artist', {RefKind.artist});
      if (wanted.any((w) => w.id == artist.id)) continue;
      wanted.add(artist);
      labels.add(await nameOf(context, artist));
    }
    final current = [for (final a in t.subjects) 'artist:${a.id}'];
    final before = {'subjects': current};
    final after = {'subjects': [for (final w in wanted) '$w']};
    checkDrift(args, before, 'Who "${t.title}" is about');
    final what = wanted.isEmpty
        ? '"${t.title}" is about no one in particular'
        : '"${t.title}" is about ${labels.join(', ')}';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: current.join(',') == after['subjects']!.join(','),
      run: (c) async {
        await c.edits.setTrackSubjects(ref.id, [for (final w in wanted) w.id]);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: after),
          inverse: [
            {'op': name, 'track': '$ref', 'subjects': current, '_expect': after},
          ],
        );
      },
    );
  }
}

class _SetTrackAlbum extends _IdentityOp {
  const _SetTrackAlbum();

  @override
  String get name => 'track.setAlbum';
  @override
  String get title => 'Move a track to another album';
  @override
  String get description => 'Puts a track on an album, or takes it off every album with null.';
  @override
  Map<String, Object?> get properties => {
        'track': refProperty({RefKind.track}, 'The track'),
        'album': {
          ...refProperty({RefKind.album}, 'The album'),
          'type': ['string', 'null'],
        },
      };
  @override
  List<String> get required => const ['track', 'album'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('track', {RefKind.track});
    final album = args.optionalRef('album', {RefKind.album});
    final t = await _track(context, ref);
    final albumName = album == null ? null : await nameOf(context, album);
    final before = {'album': t.albumId == null ? null : 'album:${t.albumId}'};
    final after = {'album': album?.toString()};
    checkDrift(args, before, 'The album of "${t.title}"');
    final what = album == null ? 'Take "${t.title}" off its album' : 'Move "${t.title}" to the album "$albumName"';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: t.albumId == album?.id,
      run: (c) async {
        await c.edits.setTrackAlbum(ref.id, album?.id);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: after),
          inverse: [
            {'op': name, 'track': '$ref', 'album': before['album'], '_expect': after},
          ],
        );
      },
    );
  }
}

class _CreateArtist extends _IdentityOp {
  const _CreateArtist();

  @override
  String get name => 'artist.create';
  @override
  String get title => 'Create an artist';
  @override
  String get description =>
      'Makes an artist, to credit or to fill in. Two artists may share a name; '
      'give a disambiguation so people (and you) can tell them apart. Its ref '
      'is in the result as "created", or "\$N" later in the same change.';
  @override
  Map<String, Object?> get properties => {
        'name': {'type': 'string', 'minLength': 1, 'maxLength': 300},
        'kind': {
          'type': 'string',
          'enum': [for (final k in ArtistKind.values) k.name],
        },
        'disambiguation': {'type': 'string', 'maxLength': 300},
      };
  @override
  List<String> get required => const ['name'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final artistName = args.text('name', max: 300);
    final kind = args.has('kind') ? args.choice('kind', ArtistKind.values) : null;
    final disambiguation = args.optionalText('disambiguation', max: 300)?.trim();
    final sameName = [
      for (final a in await context.library.watchArtists(withTracksOnly: false).first)
        if (normalizeKey(a.name) == normalizeKey(artistName)) a,
    ];
    if (sameName.isNotEmpty && (disambiguation == null || disambiguation.isEmpty)) {
      throw OperationError('There is already an artist called "$artistName" '
          '(${sameName.map((a) => 'artist:${a.id}').join(', ')}). To make another, give a disambiguation.');
    }
    final what = 'Create the artist "$artistName"${disambiguation == null || disambiguation.isEmpty ? '' : ' ($disambiguation)'}';
    return Prepared(
      description: what,
      target: null,
      before: null,
      run: (c) async {
        final id = await c.edits.createArtist(artistName, kind: kind);
        if (disambiguation != null && disambiguation.isNotEmpty) {
          await c.edits.saveArtist(id, name: artistName, kind: kind, disambiguation: disambiguation);
        }
        final made = Ref.artist(id);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Create', 'Created'), target: made, created: made),
          inverse: [
            {'op': 'artist.deleteIfUnused', 'artist': '$made'},
          ],
        );
      },
    );
  }
}

class _DeleteArtistIfUnused extends _IdentityOp {
  const _DeleteArtistIfUnused();

  @override
  bool get internal => true;
  @override
  String get name => 'artist.deleteIfUnused';
  @override
  String get title => 'Delete an artist an app made';
  @override
  String get description => 'Undoes artist.create, unless something now refers to the artist.';
  @override
  Map<String, Object?> get properties => const {};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('artist', {RefKind.artist});
    final artistName = await nameOf(context, ref);
    return Prepared(
      description: 'Delete the artist "$artistName"',
      target: ref,
      before: null,
      run: (c) async {
        await c.edits.deleteArtistIfUnused(ref.id);
        await c.settle();
        if (!args.force && (await c.library.watchArtists(ids: [ref.id], withTracksOnly: false).first).isNotEmpty) {
          throw DriftError('The artist "$artistName" is credited or used somewhere now.');
        }
        return AppliedOp(detail: OperationDetail(op: name, description: 'Deleted the artist "$artistName"', target: ref));
      },
    );
  }
}

// ------------------------------------------------------- members, voices

MembershipRow? _membership(ArtistEdit group, int memberId) =>
    group.members.where((m) => m.artistId == memberId).firstOrNull;

class _AddMember extends _IdentityOp {
  const _AddMember();

  @override
  String get name => 'artist.addMember';
  @override
  String get title => 'Add a member to a group';
  @override
  String get description =>
      'Lists an artist as a member of a group, with an optional role ("vocals"). '
      'An artist of unknown kind becomes a group.';
  @override
  Map<String, Object?> get properties => {
        'group': refProperty({RefKind.artist}, 'The group'),
        'member': refProperty({RefKind.artist}, 'The member'),
        'role': {'type': 'string', 'maxLength': 100},
      };
  @override
  List<String> get required => const ['group', 'member'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final groupRef = args.ref('group', {RefKind.artist});
    final memberRef = args.ref('member', {RefKind.artist});
    if (groupRef == memberRef) throw const OperationError('An artist cannot be their own member.');
    final role = args.optionalText('role', max: 100)?.trim();
    final group = await _artist(context, groupRef);
    final memberName = await nameOf(context, memberRef);
    final existing = _membership(group, memberRef.id);
    final before = {'member': existing != null};
    checkDrift(args, before, 'The members of "${group.name}"');
    final what = 'Add "$memberName" to "${group.name}"${role == null || role.isEmpty ? '' : ' ($role)'}';
    return Prepared(
      description: what,
      target: groupRef,
      before: before,
      noop: existing != null,
      run: (c) async {
        await c.edits.addMember(groupRef.id, memberRef.id, role: role);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Add', 'Added'), target: groupRef, before: before, after: {'member': true}),
          inverse: [
            {'op': 'artist.removeMember', 'group': '$groupRef', 'member': '$memberRef', '_expect': {'member': true}},
            // Adding a member makes an artist of unknown kind a group.
            if (group.kind == ArtistKind.unknown)
              {'op': 'artist.update', 'artist': '$groupRef', 'kind': ArtistKind.unknown.name},
          ],
        );
      },
    );
  }
}

class _RemoveMember extends _IdentityOp {
  const _RemoveMember();

  @override
  String get name => 'artist.removeMember';
  @override
  String get title => 'Remove a member from a group';
  @override
  String get description => 'Takes an artist off a group\'s members.';
  @override
  Map<String, Object?> get properties => {
        'group': refProperty({RefKind.artist}, 'The group'),
        'member': refProperty({RefKind.artist}, 'The member'),
      };
  @override
  List<String> get required => const ['group', 'member'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final groupRef = args.ref('group', {RefKind.artist});
    final memberRef = args.ref('member', {RefKind.artist});
    final group = await _artist(context, groupRef);
    final memberName = await nameOf(context, memberRef);
    final existing = _membership(group, memberRef.id);
    final before = {'member': existing != null};
    checkDrift(args, before, 'The members of "${group.name}"');
    if (existing == null) {
      if (args.expect != null) return Prepared(description: 'Remove "$memberName"', target: groupRef, before: before, run: null);
      throw OperationError('"$memberName" is not a member of "${group.name}".');
    }
    final what = 'Remove "$memberName" from "${group.name}"';
    return Prepared(
      description: what,
      target: groupRef,
      before: before,
      run: (c) async {
        await c.edits.removeMember(existing.id);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what.replaceFirst('Remove', 'Removed'), target: groupRef, before: before, after: {'member': false}),
          inverse: [
            {
              'op': 'artist.addMember',
              'group': '$groupRef',
              'member': '$memberRef',
              if (existing.role != null) 'role': existing.role,
              '_expect': {'member': false},
            },
          ],
        );
      },
    );
  }
}

class _SetCharacterFranchise extends _IdentityOp {
  const _SetCharacterFranchise();

  @override
  String get name => 'character.setCopyright';
  @override
  String get title => 'File a character under a franchise';
  @override
  String get description =>
      'Says which franchise a fictional character comes from, or none with null. '
      'The artist must be a character (artist.update kind "character").';
  @override
  Map<String, Object?> get properties => {
        'character': refProperty({RefKind.artist}, 'The character'),
        'copyright': {
          ...refProperty({RefKind.copyright}, 'The franchise'),
          'type': ['string', 'null'],
        },
      };
  @override
  List<String> get required => const ['character', 'copyright'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('character', {RefKind.artist});
    final franchise = args.optionalRef('copyright', {RefKind.copyright});
    final character = await _artist(context, ref);
    if (character.kind != ArtistKind.character && args.expect == null) {
      throw OperationError('"${character.name}" is not a character. Make it one first: artist.update with kind "character".');
    }
    final franchiseName = franchise == null ? null : await nameOf(context, franchise);
    final before = {'copyright': character.copyrightId == null ? null : 'copyright:${character.copyrightId}'};
    final after = {'copyright': franchise?.toString()};
    checkDrift(args, before, 'The franchise of "${character.name}"');
    final what = franchise == null ? 'Take "${character.name}" out of its franchise' : 'File "${character.name}" under "$franchiseName"';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: character.copyrightId == franchise?.id,
      run: (c) async {
        await c.copyrights.setCharacterCopyright(ref.id, franchise?.id);
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: after),
          inverse: [
            {'op': name, 'character': '$ref', 'copyright': before['copyright'], '_expect': after},
          ],
        );
      },
    );
  }
}

class _AddVoice extends _IdentityOp {
  const _AddVoice();

  @override
  String get name => 'character.addVoice';
  @override
  String get title => 'Say who voices a character';
  @override
  String get description => 'Adds a real artist as a voice of a fictional character. Their songs as the character then count among the artist\'s.';
  @override
  Map<String, Object?> get properties => {
        'character': refProperty({RefKind.artist}, 'The character'),
        'actor': refProperty({RefKind.artist}, 'Who voices them'),
      };
  @override
  List<String> get required => const ['character', 'actor'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('character', {RefKind.artist});
    final actor = args.ref('actor', {RefKind.artist});
    if (ref == actor) throw const OperationError('A character cannot voice itself.');
    final character = await _artist(context, ref);
    final actorName = await nameOf(context, actor);
    final present = character.voices.any((v) => v.id == actor.id);
    final before = {'voice': present};
    checkDrift(args, before, 'The voices of "${character.name}"');
    final what = 'Say "$actorName" voices "${character.name}"';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: present,
      run: (c) async {
        await c.copyrights.addVoice(ref.id, actor.id);
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Said "$actorName" voices "${character.name}"', target: ref, before: before, after: {'voice': true}),
          inverse: [
            {'op': 'character.removeVoice', 'character': '$ref', 'actor': '$actor', '_expect': {'voice': true}},
          ],
        );
      },
    );
  }
}

class _RemoveVoice extends _IdentityOp {
  const _RemoveVoice();

  @override
  String get name => 'character.removeVoice';
  @override
  String get title => 'Remove a voice from a character';
  @override
  String get description => 'Says a real artist no longer voices a character.';
  @override
  Map<String, Object?> get properties => {
        'character': refProperty({RefKind.artist}, 'The character'),
        'actor': refProperty({RefKind.artist}, 'Who voiced them'),
      };
  @override
  List<String> get required => const ['character', 'actor'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref('character', {RefKind.artist});
    final actor = args.ref('actor', {RefKind.artist});
    final character = await _artist(context, ref);
    final actorName = await nameOf(context, actor);
    final present = character.voices.any((v) => v.id == actor.id);
    final before = {'voice': present};
    checkDrift(args, before, 'The voices of "${character.name}"');
    if (!present && args.expect == null) throw OperationError('"$actorName" is not a voice of "${character.name}".');
    final what = 'Say "$actorName" no longer voices "${character.name}"';
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: !present,
      run: (c) async {
        await c.copyrights.removeVoice(ref.id, actor.id);
        return AppliedOp(
          detail: OperationDetail(op: name, description: 'Said "$actorName" no longer voices "${character.name}"', target: ref, before: before, after: {'voice': false}),
          inverse: [
            {'op': 'character.addVoice', 'character': '$ref', 'actor': '$actor', '_expect': {'voice': false}},
          ],
        );
      },
    );
  }
}

/// `album.setCopyright` and `track.setCopyright`: the franchise a release or
/// a song is filed under itself.
class _SetFiling extends _IdentityOp {
  const _SetFiling(this.kind);

  final RefKind kind;

  @override
  String get name => '${kind.name}.setCopyright';
  @override
  String get title => kind == RefKind.album ? 'File an album under a franchise' : 'File a track under a franchise';
  @override
  String get description => kind == RefKind.album
      ? 'Files an album under a franchise, or none with null. Its songs follow it.'
      : 'Files a single song under a franchise of its own, or none with null -- it then follows its album.';
  @override
  Map<String, Object?> get properties => {
        kind.name: refProperty({kind}, 'The ${kind.name}'),
        'copyright': {
          ...refProperty({RefKind.copyright}, 'The franchise'),
          'type': ['string', 'null'],
        },
      };
  @override
  List<String> get required => [kind.name, 'copyright'];

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final ref = args.ref(kind.name, {kind});
    final franchise = args.optionalRef('copyright', {RefKind.copyright});
    final title = await nameOf(context, ref);
    final franchiseName = franchise == null ? null : await nameOf(context, franchise);
    // Its own filing, not the franchise it ends up in through its album or a
    // character: that is what this sets, and what undo puts back.
    final currentId = kind == RefKind.album
        ? (await _album(context, ref)).copyrightId
        : (await _track(context, ref)).copyrightId;
    final before = {'copyright': currentId == null ? null : 'copyright:$currentId'};
    final after = {'copyright': franchise?.toString()};
    checkDrift(args, before, 'The franchise of "$title"');
    final what = franchise == null ? 'Take "$title" out of its franchise' : 'File "$title" under "$franchiseName"';
    final track = kind == RefKind.track;
    // Only an undo carries this: the mark as it was before the filing it takes
    // back, so an album nobody edited by hand is left that way.
    final verified = args.raw['_verified'] is bool ? args.raw['_verified'] as bool : true;
    return Prepared(
      description: what,
      target: ref,
      before: before,
      noop: currentId == franchise?.id,
      run: (c) async {
        final wasVerified = await c.copyrights.isVerified(ref.id, track: track);
        if (track) {
          await c.copyrights.setTrackCopyright(ref.id, franchise?.id, verified: verified);
        } else {
          await c.copyrights.setAlbumCopyright(ref.id, franchise?.id, verified: verified);
        }
        return AppliedOp(
          detail: OperationDetail(op: name, description: what, target: ref, before: before, after: after),
          inverse: [
            {'op': name, kind.name: '$ref', 'copyright': before['copyright'], '_verified': wasVerified, '_expect': after},
          ],
        );
      },
    );
  }
}
