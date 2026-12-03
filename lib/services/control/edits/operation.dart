import 'package:flutter_riverpod/flutter_riverpod.dart' hide Ref;
import 'package:marmelade_control/marmelade_control.dart';

import '../../../app/providers.dart';
import '../../../data/db/database.dart';
import '../../../data/repositories/copyright_repository.dart';
import '../../../data/repositories/edit_repository.dart';
import '../../../data/repositories/library_repository.dart';
import '../../../data/repositories/lyrics_repository.dart';
import '../../../data/repositories/part_repository.dart';
import '../../../data/repositories/version_repository.dart';
import '../../../data/repositories/playlist_repository.dart';
import '../../../data/repositories/settings_repository.dart';
import '../../../data/repositories/snapshot_repository.dart';
import '../../../data/repositories/tag_repository.dart';
import '../../art/art_store.dart';
import '../../art/remote_pictures.dart';

/// A problem with one operation that the client can fix: a missing argument,
/// a ref to nothing, a name that is already taken.
class OperationError implements Exception {
  const OperationError(this.message);

  final String message;

  @override
  String toString() => message;
}

/// Undo found the thing changed since the change was applied. Undoing anyway
/// would throw that later edit away, so it is the person's call.
class DriftError extends OperationError {
  const DriftError(super.message);
}

/// What an operation runs against: the library's repositories, nothing else.
///
/// Every write an operation makes goes through one of these, never through
/// SQL, so a rename keeps the old name, a credit change reindexes search, and
/// so on -- the same as an edit made in the app's own editors.
class EditContext {
  EditContext(this._container);

  final ProviderContainer _container;

  /// Refs made by earlier operations of the same change, by index. An
  /// argument written `"$2"` means "what operation 2 created".
  final created = <int, Ref>{};

  MarmeladeDatabase get db => _container.read(databaseProvider);

  /// Lets drift drop the stream results it is still holding, so the next
  /// read sees the writes just made.
  ///
  /// The repositories read through `watch(...).first`, and drift keeps a
  /// stream's last result for one timer tick after its listener goes, so a
  /// quick second read can reuse it. Inside a change's transaction the writes
  /// of a nested repository transaction do not invalidate that copy, so a read
  /// straight after a write -- the rows `playlist.addItems` just added, the
  /// name an earlier operation set -- would get the old answer. Waiting one
  /// tick lets the copy go and the next read run for real, inside the same
  /// transaction. Called before every operation, and inside one between a
  /// write and a read that has to see it.
  Future<void> settle() => Future<void>.delayed(Duration.zero);
  EditRepository get edits => _container.read(editRepositoryProvider);
  LibraryRepository get library => _container.read(libraryRepositoryProvider);
  PlaylistRepository get playlists => _container.read(playlistRepositoryProvider);
  TagRepository get tags => _container.read(tagRepositoryProvider);
  CopyrightRepository get copyrights =>
      _container.read(copyrightRepositoryProvider);
  PartRepository get parts => _container.read(partRepositoryProvider);
  VersionRepository get versions => _container.read(versionRepositoryProvider);
  LyricsRepository get lyrics => _container.read(lyricsRepositoryProvider);
  SnapshotRepository get snapshots => _container.read(snapshotRepositoryProvider);
  ArtStore get artStore => _container.read(artStoreProvider);
  RemotePictures get remotePictures => _container.read(remotePicturesProvider);
}

/// One kind of edit a client may ask for, like `artist.addOtherName`.
///
/// An operation is a recipe: it reads its arguments, checks them against the
/// library, and [prepare]s a [PreparedOp] that holds what it found. Applying
/// that calls one repository method (or a short fixed sequence), and reports
/// what changed and the operations that would undo it.
abstract class Operation {
  const Operation();

  /// `kind.verb`, e.g. `playlist.rename`.
  String get name;
  PolicyTier get tier;

  /// A few words for a person: "Rename a playlist".
  String get title;

  /// What it does, for a person or a model deciding whether to use it.
  String get description;

  /// JSON Schema properties of its arguments, and which are required.
  Map<String, Object?> get properties;
  List<String> get required => const [];

  /// Only used to undo another operation, never sent by a client: deleting
  /// a playlist an app made, removing an artist it created. Not listed in the
  /// catalogue and refused if a client sends it.
  bool get internal => false;

  /// Work done once, when a client sends the change, outside any transaction:
  /// fetching a picture, which can take seconds the library should not be
  /// locked for. Returns [op] with what it found added under keys starting
  /// with `_`, which a client cannot send and which are kept with a proposal,
  /// so approving it later uses the same result. Throws [OperationError].
  Future<Map<String, Object?>> resolve(EditContext context, Map<String, Object?> op) async => op;

  /// Reads the arguments and the current state. Throws [OperationError] for
  /// anything wrong with them.
  Future<PreparedOp> prepare(EditContext context, Args args);

  OperationInfo get info => OperationInfo(
        name: name,
        tier: tier,
        title: title,
        description: description,
        arguments: {
          'type': 'object',
          'properties': properties,
          if (required.isNotEmpty) 'required': required,
          'additionalProperties': false,
        },
      );
}

/// An operation bound to its arguments, with the state it will change read.
abstract class PreparedOp {
  /// One sentence for the review list.
  String get description;
  Ref? get target;

  /// The relevant fields as they are now, for the review list and for drift
  /// detection on undo.
  Map<String, Object?>? get before;

  /// True when there is nothing to do.
  bool get isNoop => false;

  /// Does it. Runs inside the change's transaction, after the operations
  /// before it, whose effects it can see.
  Future<AppliedOp> apply(EditContext context);
}

/// What applying one operation did.
class AppliedOp {
  const AppliedOp({
    required this.detail,
    this.inverse = const [],
  });

  /// For the journal and the client.
  final OperationDetail detail;

  /// The operations that undo it, in the order they are to run. Each may
  /// carry `_expect`: the fields that must still hold for the undo to be
  /// safe (see [DriftError]).
  final List<Map<String, Object?>> inverse;
}

/// Reads an operation's arguments with useful errors. `"$N"` refs resolve to
/// what operation N of the same change created.
class Args {
  Args(this.raw, this._created);

  final Map<String, Object?> raw;
  final Map<int, Ref> _created;

  /// The fields that must still hold for an undo to be safe, if this
  /// operation is an undo. Set by [ChangeService] for inverse operations.
  Map<String, Object?>? get expect =>
      raw['_expect'] is Map ? Map<String, Object?>.from(raw['_expect'] as Map) : null;

  bool get force => raw['_force'] == true;

  Ref ref(String name, Set<RefKind> kinds) {
    final value = raw[name];
    if (value is String && value.startsWith(r'$')) {
      final index = int.tryParse(value.substring(1));
      final made = index == null ? null : _created[index];
      if (made == null) {
        throw OperationError('$name is "$value", but operation $index made '
            'nothing to refer to.');
      }
      if (!kinds.contains(made.kind)) {
        throw OperationError('$name refers to $made, which is not a '
            '${kinds.map((k) => k.name).join(' or ')}.');
      }
      return made;
    }
    final ref = Ref.tryParse(value);
    if (ref == null || !kinds.contains(ref.kind)) {
      final like = kinds.map((k) => '"${k.name}:12"').join(' or ');
      throw OperationError('$name must be a ref like $like; got ${_show(value)}.');
    }
    return ref;
  }

  Ref? optionalRef(String name, Set<RefKind> kinds) =>
      raw[name] == null ? null : ref(name, kinds);

  List<Ref> refs(String name, Set<RefKind> kinds, {bool allowEmpty = false}) {
    final value = raw[name];
    if (value is! List || (value.isEmpty && !allowEmpty)) {
      throw OperationError('$name must be a list of refs.');
    }
    return [
      for (var i = 0; i < value.length; i++)
        Args({'$name[$i]': value[i]}, _created).ref('$name[$i]', kinds),
    ];
  }

  String text(String name, {bool allowEmpty = false, int max = 2000}) {
    final value = raw[name];
    if (value is! String || (!allowEmpty && value.trim().isEmpty)) {
      throw OperationError('$name must be some text.');
    }
    if (value.length > max) {
      throw OperationError('$name is longer than $max characters.');
    }
    return allowEmpty ? value : value.trim();
  }

  String? optionalText(String name, {int max = 2000}) {
    if (!raw.containsKey(name) || raw[name] == null) return null;
    return text(name, allowEmpty: true, max: max);
  }

  bool has(String name) => raw.containsKey(name);

  int? optionalInt(String name, {int? min, int? max}) {
    final value = raw[name];
    if (value == null) return null;
    if (value is! int ||
        (min != null && value < min) ||
        (max != null && value > max)) {
      throw OperationError('$name must be a whole number'
          '${min == null ? '' : ' from $min'}${max == null ? '' : ' to $max'}.');
    }
    return value;
  }

  /// A number, whole or not; null when not given (or given as null).
  double? optionalNumber(String name, {double limit = 1e6}) {
    final value = raw[name];
    if (value == null) return null;
    if (value is! num || !value.isFinite || value.abs() > limit) {
      throw OperationError('$name must be a number from ${-limit} to $limit.');
    }
    return value.toDouble();
  }

  int integer(String name, {int? min, int? max}) =>
      optionalInt(name, min: min, max: max) ??
      (throw OperationError('$name is required.'));

  bool boolean(String name) {
    final value = raw[name];
    if (value is! bool) throw OperationError('$name must be true or false.');
    return value;
  }

  T choice<T extends Enum>(String name, List<T> values, {T? fallback}) {
    final value = raw[name];
    if (value == null && fallback != null) return fallback;
    for (final v in values) {
      if (v.name == value) return v;
    }
    throw OperationError('$name must be one of '
        '${values.map((v) => v.name).join(', ')}; got ${_show(value)}.');
  }

  static String _show(Object? value) =>
      value == null ? 'nothing' : '"$value"';
}

/// The name of what [ref] points at, for a review sentence: a track's title,
/// an artist's name. Throws [OperationError] when there is no such thing, so
/// it doubles as the existence check.
Future<String> nameOf(EditContext c, Ref ref) async {
  final String? name = switch (ref.kind) {
    RefKind.track => (await c.library.tracksByIds([ref.id])).firstOrNull?.title,
    RefKind.album => (await c.library.album(ref.id))?.title,
    RefKind.artist => (await c.library.watchArtists(ids: [ref.id], withTracksOnly: false).first).firstOrNull?.name,
    RefKind.playlist => (await c.playlists.watchPlaylist(ref.id).first)?.name,
    RefKind.tag => (await c.tags.watchTags(ids: [ref.id]).first).firstOrNull?.name,
    RefKind.copyright => (await c.copyrights.watchCopyright(ref.id).first)?.name,
    RefKind.part => (await c.parts.part(ref.id))?.name,
    RefKind.versions => (await c.versions.group(ref.id))?.name,
  };
  return name ?? (throw OperationError('There is no $ref.'));
}

/// Whether this library is shared with other computers through a sync
/// folder -- where a rename here arrives as a new artist or album, because
/// the importer matches by name. Worth saying in a rename's review sentence.
Future<bool> syncsLibrary(EditContext c) async =>
    (await SettingsRepository(c.db).get<String>(SettingKeys.syncFolder, '')).trim().isNotEmpty;

/// "3 tracks", "1 album".
String counted(int n, String noun) => '$n $noun${n == 1 ? '' : 's'}';

/// The property schema of a ref argument, for the catalogue.
Map<String, Object?> refProperty(Set<RefKind> kinds, String what) => {
      'type': 'string',
      'pattern':
          '^((${kinds.map((k) => k.name).join('|')}):[0-9]+|\\\$[0-9]+)\$',
      'description': '$what: a ref like "${kinds.first.name}:12", or "\$N" '
          'for what operation N of the same change created.',
    };

/// True when every field of [expected] equals the same field of [actual].
bool stillHolds(Map<String, Object?>? expected, Map<String, Object?>? actual) {
  if (expected == null) return true;
  if (actual == null) return false;
  for (final entry in expected.entries) {
    if (!_same(entry.value, actual[entry.key])) return false;
  }
  return true;
}

bool _same(Object? a, Object? b) {
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_same(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!_same(a[key], b[key])) return false;
    }
    return true;
  }
  return a == b;
}

/// Throws [DriftError] unless undo was forced or [args]' expectations still
/// hold against [current].
void checkDrift(Args args, Map<String, Object?>? current, String what) {
  if (args.force || stillHolds(args.expect, current)) return;
  throw DriftError('$what has changed since the change was made.');
}

/// A [PreparedOp] made of its parts, which is all most operations need.
class Prepared extends PreparedOp {
  Prepared({
    required this.description,
    required this.target,
    required this.before,
    required this.run,
    this.noop = false,
  });

  @override
  final String description;
  @override
  final Ref? target;
  @override
  final Map<String, Object?>? before;
  final bool noop;
  final Future<AppliedOp> Function(EditContext c)? run;

  @override
  bool get isNoop => noop || run == null;

  @override
  Future<AppliedOp> apply(EditContext context) => run!(context);
}
