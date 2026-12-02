/// What a [Ref] points at.
///
/// On the wire as the name (`artist`), never the index. New kinds may be added
/// within a version; a client meeting one it does not know should pass the ref
/// through untouched rather than reject it.
enum RefKind {
  artist,
  album,
  track,

  /// A franchise ("copyright" in the app's own vocabulary).
  copyright,
  playlist,
  tag,

  /// A piece of a franchise's structure: a game, a season, an act, a region.
  part,

  /// Songs that are versions of one another: an original, its instrumental,
  /// its remixes.
  versions;

  static RefKind? tryParse(String name) {
    for (final kind in values) {
      if (kind.name == name) return kind;
    }
    return null;
  }
}

/// A typed id: `artist:12`.
///
/// Every id on the wire is one of these rather than a bare number, because a
/// bare 12 is an artist, an album and a track at once, and an LLM copying ids
/// between calls will eventually hand one kind's number to another kind's
/// tool. The kind travels with the number so that mistake is caught instead of
/// quietly answered about the wrong thing.
final class Ref {
  const Ref(this.kind, this.id);

  const Ref.artist(this.id) : kind = RefKind.artist;
  const Ref.album(this.id) : kind = RefKind.album;
  const Ref.track(this.id) : kind = RefKind.track;
  const Ref.copyright(this.id) : kind = RefKind.copyright;
  const Ref.playlist(this.id) : kind = RefKind.playlist;
  const Ref.tag(this.id) : kind = RefKind.tag;
  const Ref.part(this.id) : kind = RefKind.part;
  const Ref.versions(this.id) : kind = RefKind.versions;

  final RefKind kind;
  final int id;

  /// Reads `kind:id`. Returns null for anything else, including a kind this
  /// build does not know.
  static Ref? tryParse(Object? text) {
    if (text is! String) return null;
    final colon = text.indexOf(':');
    if (colon <= 0) return null;
    final kind = RefKind.tryParse(text.substring(0, colon).trim());
    final id = int.tryParse(text.substring(colon + 1).trim());
    if (kind == null || id == null || id <= 0) return null;
    return Ref(kind, id);
  }

  /// Like [tryParse], but throws a [FormatException] naming the problem.
  static Ref parse(Object? text) =>
      tryParse(text) ??
      (throw FormatException(
          'Expected a ref like "artist:12" (kinds: '
          '${RefKind.values.map((k) => k.name).join(', ')})',
          text));

  @override
  String toString() => '${kind.name}:$id';

  String toJson() => toString();

  @override
  bool operator ==(Object other) =>
      other is Ref && other.kind == kind && other.id == id;

  @override
  int get hashCode => Object.hash(kind, id);
}
