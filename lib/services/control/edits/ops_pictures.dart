import 'package:marmelade_control/marmelade_control.dart';

import '../../../data/repositories/edit_repository.dart';
import '../../art/art_store.dart';
import '../../art/remote_pictures.dart';
import 'operation.dart';

// Pictures from a web address. The picture is fetched and made square once,
// when the change is sent (resolve), and stored then; the proposal shows that
// stored picture, and approving it sets exactly that one.

final pictureOperations = <Operation>[
  const _SetPicture(),
  // Undo only.
  const _RestorePicture(),
];

const _kinds = {RefKind.artist, RefKind.album, RefKind.track, RefKind.playlist, RefKind.copyright, RefKind.part};

PictureTable _table(Ref ref) => switch (ref.kind) {
      RefKind.artist => PictureTable.artist,
      RefKind.album => PictureTable.album,
      RefKind.track => PictureTable.track,
      RefKind.playlist => PictureTable.playlist,
      RefKind.copyright => PictureTable.copyright,
      RefKind.tag => throw const OperationError('Tags have no picture.'),
      RefKind.part => PictureTable.part,
      RefKind.versions => throw const OperationError('Version groups have no picture.'),
    };

String _kindWord(Ref ref) => switch (ref.kind) {
      RefKind.artist => 'artist',
      RefKind.album => 'album',
      RefKind.track => 'song',
      RefKind.playlist => 'playlist',
      RefKind.copyright => 'franchise',
      RefKind.tag => 'tag',
      RefKind.part => 'part',
      RefKind.versions => 'version group',
    };

class _SetPicture extends Operation {
  const _SetPicture();

  @override
  String get name => 'picture.set';
  @override
  PolicyTier get tier => PolicyTier.notesNamesLinks;
  @override
  String get title => 'Set a picture from the web';
  @override
  String get description =>
      'Sets the picture of an artist, album, song, playlist, franchise or part '
      'from a web address: an image, or a page whose own picture (og:image) to '
      'use. Pictures are square: give "crop" (a square in the picture\'s own '
      'pixels) to choose the part to keep; without it, a picture that is not '
      'square is kept whole, with black bands added to make it square. A '
      'part\'s picture is a place, shown wide behind its tile on the Path: it '
      'is kept as it comes, never made square, and takes no crop. Undoable.';
  @override
  Map<String, Object?> get properties => {
        'target': refProperty(_kinds, 'What gets the picture'),
        'url': {'type': 'string', 'minLength': 1, 'maxLength': 4000, 'description': 'An image, or a page that shows one'},
        'crop': {
          'type': 'object',
          'description': 'The square to keep, in the picture\'s own pixels',
          'properties': {
            'x': {'type': 'integer', 'minimum': 0},
            'y': {'type': 'integer', 'minimum': 0},
            'size': {'type': 'integer', 'minimum': 1},
          },
          'required': ['x', 'y', 'size'],
          'additionalProperties': false,
        },
      };
  @override
  List<String> get required => const ['target', 'url'];

  static PictureCrop? _crop(Object? raw) {
    if (raw == null) return null;
    if (raw is! Map) throw const OperationError('crop must be {"x": .., "y": .., "size": ..}.');
    int whole(String key, int min) {
      final v = raw[key];
      if (v is! int || v < min) throw OperationError('crop.$key must be a whole number from $min.');
      return v;
    }

    return PictureCrop(x: whole('x', 0), y: whole('y', 0), size: whole('size', 1));
  }

  @override
  Future<Map<String, Object?>> resolve(EditContext context, Map<String, Object?> op) async {
    final args = Args(op, const {});
    final url = args.text('url', max: 4000);
    final crop = _crop(op['crop']);
    final target = '${op['target']}';
    final place = target.startsWith('part:');
    if (place && crop != null) {
      throw const OperationError("A part's picture is kept as it comes; leave out crop.");
    }
    // A page that turns out to be a release is the right answer for an album,
    // and for an artist means "look for their own page" (LinkArtworkService).
    final subject = target.startsWith('artist:') || target.startsWith(r'$')
        ? LinkArtworkSubject.artist
        : LinkArtworkSubject.release;
    final RemotePicture remote;
    try {
      remote = await context.remotePictures.fetch(url, crop: crop, subject: subject, keepShape: place);
    } on PictureFetchError catch (e) {
      throw OperationError(e.message);
    }
    final stored = await context.artStore.putBytes(remote.picture.bytes) ??
        (throw const OperationError('That picture could not be stored.'));
    return {
      ...op,
      '_picture': {
        'sha256': stored.sha256,
        'storedPath': stored.storedPath,
        'mimeType': stored.mimeType,
        'byteSize': stored.byteSize,
        'width': stored.width,
        'height': stored.height,
        'sourceWidth': remote.picture.sourceWidth,
        'sourceHeight': remote.picture.sourceHeight,
        'shaping': remote.picture.shaping.name,
        'from': '${remote.from}',
        'page': '${remote.page}',
      },
    };
  }

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final target = args.ref('target', _kinds);
    final table = _table(target);
    final targetName = await nameOf(context, target);
    final raw = args.raw['_picture'];
    if (raw is! Map) throw const OperationError('The picture was not fetched.');
    final p = Map<String, Object?>.from(raw);
    final stored = StoredImage(
      sha256: '${p['sha256']}',
      storedPath: '${p['storedPath']}',
      mimeType: '${p['mimeType']}',
      byteSize: p['byteSize'] as int? ?? 0,
      width: p['width'] as int?,
      height: p['height'] as int?,
      wasAlreadyStored: true,
    );
    if (!await context.artStore.exists(stored.storedPath)) {
      throw const OperationError('The fetched picture is no longer stored; send the change again.');
    }
    final state = await context.edits.pictureState(table, target.id) ??
        (throw OperationError('There is no $target.'));
    final from = Uri.tryParse('${p['from']}');
    final page = Uri.tryParse('${p['page']}');
    final (sw, sh) = (p['sourceWidth'] as int? ?? 0, p['sourceHeight'] as int? ?? 0);
    final shaped = switch (p['shaping']) {
      'cropped' => ', the square asked for cut out of $sw × $sh',
      'padded' => ', kept whole ($sw × $sh) with black bands to make it square',
      'kept' => ', as it is ($sw × $sh)',
      _ => '',
    };
    final what = 'Set the picture of the ${_kindWord(target)} "$targetName" from ${page?.host ?? from?.host ?? 'the web'}$shaped';
    final picture = PictureDetail(
      storedPath: stored.storedPath,
      width: stored.width ?? 0,
      height: stored.height ?? 0,
      shaping: p['shaping'] as String?,
      from: from?.toString(),
    );
    final before = {'imageId': state.imageId};
    return Prepared(
      description: what,
      target: target,
      before: before,
      run: (c) async {
        final source = page == null || page == from ? 'fetched for an app: $from' : 'fetched for an app from $page ($from)';
        if (!await c.edits.setStoredPicture(table, target.id, stored, source: source)) {
          throw const OperationError('That picture could not be set.');
        }
        final after = await c.edits.pictureState(table, target.id);
        return AppliedOp(
          detail: OperationDetail(
            op: name,
            description: what,
            target: target,
            before: before,
            after: {'imageId': after?.imageId},
            picture: picture,
          ),
          inverse: [
            {
              'op': 'picture.restore',
              'target': '$target',
              'imageId': state.imageId,
              'isVerified': state.isVerified,
              '_expect': {'imageId': after?.imageId},
            },
          ],
        );
      },
    );
  }
}

class _RestorePicture extends Operation {
  const _RestorePicture();

  @override
  bool get internal => true;
  @override
  String get name => 'picture.restore';
  @override
  PolicyTier get tier => PolicyTier.notesNamesLinks;
  @override
  String get title => 'Put a picture back';
  @override
  String get description => 'Undoes picture.set.';
  @override
  Map<String, Object?> get properties => const {};

  @override
  Future<PreparedOp> prepare(EditContext context, Args args) async {
    final target = args.ref('target', _kinds);
    final table = _table(target);
    final targetName = await nameOf(context, target);
    final state = await context.edits.pictureState(table, target.id) ??
        (throw OperationError('There is no $target.'));
    final current = {'imageId': state.imageId};
    checkDrift(args, current, 'The picture of "$targetName"');
    final imageId = args.raw['imageId'] as int?;
    final isVerified = args.raw['isVerified'] as bool?;
    final what = imageId == null
        ? 'Take the picture off the ${_kindWord(target)} "$targetName"'
        : 'Put back the picture the ${_kindWord(target)} "$targetName" had';
    return Prepared(
      description: what,
      target: target,
      before: current,
      run: (c) async {
        await c.edits.restorePicture(table, target.id, imageId: imageId, isVerified: isVerified);
        return AppliedOp(detail: OperationDetail(op: name, description: what, target: target, before: current));
      },
    );
  }
}
