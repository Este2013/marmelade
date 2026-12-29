/// [path], as another device named it, as something that is safe to create
/// under a folder here. Null when nothing is left of it.
///
/// It comes from outside, so it never leads out of the folder. The characters
/// Windows refuses are replaced everywhere, since a phone's shared storage and
/// memory cards refuse them too.
String? safeRelativePath(String path) {
  final parts = <String>[];
  for (final part in path.split(RegExp(r'[/\\]'))) {
    var name = part.replaceAll(RegExp(r'[<>:"|?*\x00-\x1f\x7f]'), '_').trim();
    name = name.replaceFirst(RegExp(r'[. ]+$'), '');
    if (name.isEmpty) continue;
    if (_reserved.hasMatch(name)) name = '_$name';
    parts.add(_shorten(name));
  }
  if (parts.isEmpty || parts.length > 12) return parts.isEmpty ? null : parts.last;
  return parts.join('/');
}

/// Names Windows keeps for itself, whatever comes after the dot.
final _reserved = RegExp(r'^(con|prn|aux|nul|com\d|lpt\d)(\..*)?$', caseSensitive: false);

/// Most file systems stop at 255 bytes, and one character can take four.
String _shorten(String name) {
  const most = 120;
  if (name.runes.length <= most) return name;
  final dot = name.lastIndexOf('.');
  final ending = dot > 0 && name.length - dot <= 8 ? name.substring(dot) : '';
  return '${String.fromCharCodes(name.runes.take(most - ending.length)).trimRight()}$ending';
}
