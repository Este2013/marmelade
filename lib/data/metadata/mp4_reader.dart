import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// What an `.m4a` file says about itself, before any of it is interpreted.
class Mp4Info {
  /// Tag values by their name in the file: `©nam`, `aART`, and so on. A list,
  /// because a file with several artists can hold them as several values.
  final Map<String, List<String>> text = {};

  /// The tags other programs add under names of their own, such as `ARTISTS`
  /// or `replaygain_track_gain`. Names are in capitals.
  final Map<String, List<String>> custom = {};

  final List<Uint8List> pictures = [];

  int? trackNo;
  int? trackTotal;
  int? discNo;
  int? discTotal;
  int? tempo;

  /// Index into the ID3v1 list of genres, counted from one.
  int? genreNumber;
  bool isCompilation = false;

  Duration? duration;

  /// `mp4a` for AAC, `alac` for Apple Lossless.
  String? sampleFormat;
  int? channels;
  int? sampleRate;
  int? bitDepth;

  /// Bytes of audio.
  int audioBytes = 0;
}

/// One box: a length, a four letter name, and what is in it.
class _Box {
  const _Box(this.type, this.start, this.end);

  final String type;
  final int start;
  final int end;

  int get length => end - start;
}

/// Reads the tags and the audio properties of an MP4 file.
///
/// The app's own rather than `audio_metadata_reader`'s, which gives up on a
/// whole file over a date written `20180820`, as every download from YouTube
/// has it, and never mentions the album artist, the composer or lossless audio.
abstract final class Mp4Reader {
  /// No tag that is text is anywhere near this long.
  static const _longestText = 4 * 1024 * 1024;
  static const _longestPicture = 64 * 1024 * 1024;

  /// Throws a [FormatException] when [file] is not an MP4 file.
  static Mp4Info read(File file, {bool includePictures = false}) {
    final handle = file.openSync();
    try {
      final info = Mp4Info();
      final top = _boxes(handle, 0, handle.lengthSync());
      final movie = top.where((box) => box.type == 'moov').firstOrNull;
      if (movie == null) throw const FormatException('Not an MP4 file');

      for (final box in top) {
        if (box.type == 'mdat') info.audioBytes += box.length;
      }
      for (final box in _boxes(handle, movie.start, movie.end)) {
        switch (box.type) {
          case 'mvhd':
            info.duration = _duration(handle, box) ?? info.duration;
          case 'mvex':
            // In a file made of fragments the header says zero.
            _readFragmentedDuration(handle, box, info);
          case 'trak':
            _readTrack(handle, box, info);
          case 'udta':
            _readUserData(handle, box, info, includePictures);
          case 'meta':
            _readMeta(handle, box, info, includePictures);
        }
      }
      return info;
    } finally {
      handle.closeSync();
    }
  }

  /// The bytes from the first box of audio to the end of the last one, or null
  /// when there are none.
  static ({int start, int end})? audioRange(RandomAccessFile handle) {
    final audio = _boxes(handle, 0, handle.lengthSync())
        .where((box) => box.type == 'mdat')
        .toList();
    if (audio.isEmpty) return null;
    return (start: audio.first.start, end: audio.last.end);
  }

  // ------------------------------------------------------------------ boxes

  static List<_Box> _boxes(RandomAccessFile handle, int start, int end) {
    final boxes = <_Box>[];
    var at = start;
    while (at + 8 <= end) {
      final header = _bytes(handle, at, 8);
      if (header.length < 8) break;
      var size = _uint32(header, 0);
      var headerSize = 8;
      if (size == 1) {
        final large = _bytes(handle, at + 8, 8);
        if (large.length < 8) break;
        size = _uint64(large, 0);
        headerSize = 16;
      } else if (size == 0) {
        size = end - at;
      }
      // A length that makes no sense: what was read so far still counts.
      if (size < headerSize) break;
      final boxEnd = at + size > end ? end : at + size;
      boxes.add(_Box(
        String.fromCharCodes(header, 4, 8),
        at + headerSize,
        boxEnd,
      ));
      at += size;
    }
    return boxes;
  }

  static Uint8List _bytes(RandomAccessFile handle, int at, int length) {
    handle.setPositionSync(at);
    return handle.readSync(length);
  }

  static Uint8List _content(RandomAccessFile handle, _Box box, int longest) =>
      box.length > longest ? Uint8List(0) : _bytes(handle, box.start, box.length);

  static int _uint16(Uint8List bytes, int at) =>
      ByteData.sublistView(bytes).getUint16(at);
  static int _uint32(Uint8List bytes, int at) =>
      ByteData.sublistView(bytes).getUint32(at);
  static int _uint64(Uint8List bytes, int at) =>
      ByteData.sublistView(bytes).getUint64(at);

  // ------------------------------------------------------------------ audio

  /// Of a `mvhd` or `mdhd` box, which begin alike.
  static Duration? _duration(RandomAccessFile handle, _Box box) {
    final bytes = _bytes(handle, box.start, box.length < 32 ? box.length : 32);
    if (bytes.length < 20) return null;
    final long = bytes[0] == 1;
    if (long && bytes.length < 32) return null;
    final scale = _uint32(bytes, long ? 20 : 12);
    final units = long ? _uint64(bytes, 24) : _uint32(bytes, 16);
    // All ones means "not known".
    if (scale == 0 || units <= 0 || (!long && units == 0xFFFFFFFF)) return null;
    return Duration(microseconds: (units * 1000000 / scale).round());
  }

  static void _readFragmentedDuration(
    RandomAccessFile handle,
    _Box extension,
    Mp4Info info,
  ) {
    if (info.duration != null) return;
    final movie = _boxes(handle, 0, handle.lengthSync())
        .firstWhere((box) => box.type == 'moov');
    final header = _boxes(handle, movie.start, movie.end)
        .where((box) => box.type == 'mvhd')
        .firstOrNull;
    final total = _boxes(handle, extension.start, extension.end)
        .where((box) => box.type == 'mehd')
        .firstOrNull;
    if (header == null || total == null) return;
    final head = _bytes(handle, header.start, 24);
    final scale = _uint32(head, head[0] == 1 ? 20 : 12);
    final value = _bytes(handle, total.start, total.length < 12 ? 8 : 12);
    if (scale == 0 || value.length < 8) return;
    final units = value[0] == 1 && value.length == 12
        ? _uint64(value, 4)
        : _uint32(value, 4);
    if (units > 0) {
      info.duration = Duration(microseconds: (units * 1000000 / scale).round());
    }
  }

  static void _readTrack(RandomAccessFile handle, _Box track, Mp4Info info) {
    final media = _child(handle, track, 'mdia');
    if (media == null) return;
    final kind = _child(handle, media, 'hdlr');
    if (kind == null || kind.length < 12) return;
    // Chapters and still pictures are tracks as well.
    if (String.fromCharCodes(_bytes(handle, kind.start + 8, 4)) != 'soun') return;
    if (info.sampleFormat != null) return;

    final header = _child(handle, media, 'mdhd');
    if (header != null) {
      info.duration = _duration(handle, header) ?? info.duration;
    }

    final information = _child(handle, media, 'minf');
    final table = information == null ? null : _child(handle, information, 'stbl');
    final formats = table == null ? null : _child(handle, table, 'stsd');
    if (formats == null) return;
    // Eight bytes of version and count come first.
    final entry = _boxes(handle, formats.start + 8, formats.end).firstOrNull;
    if (entry == null) return;
    info.sampleFormat = entry.type;
    final bytes = _bytes(handle, entry.start, entry.length < 28 ? entry.length : 28);
    if (bytes.length < 28) return;
    info
      ..channels = _uint16(bytes, 16)
      ..sampleRate = _uint16(bytes, 24);

    if (entry.type != 'alac') return;
    // The rate above has sixteen bits, too few for 96 kHz. Apple Lossless says
    // it again in a box of its own.
    final details = _boxes(handle, entry.start + 28, entry.end)
        .where((box) => box.type == 'alac')
        .firstOrNull;
    if (details == null || details.length < 28) return;
    final cookie = _bytes(handle, details.start, 28);
    info
      ..bitDepth = cookie[9]
      ..channels = cookie[13]
      ..sampleRate = _uint32(cookie, 24);
  }

  static _Box? _child(RandomAccessFile handle, _Box parent, String type) =>
      _boxes(handle, parent.start, parent.end)
          .where((box) => box.type == type)
          .firstOrNull;

  // ------------------------------------------------------------------- tags

  static void _readUserData(
    RandomAccessFile handle,
    _Box box,
    Mp4Info info,
    bool includePictures,
  ) {
    final meta = _child(handle, box, 'meta');
    if (meta != null) _readMeta(handle, meta, info, includePictures);
  }

  static void _readMeta(
    RandomAccessFile handle,
    _Box meta,
    Mp4Info info,
    bool includePictures,
  ) {
    // Four bytes of version come first, except in the files that leave them out.
    final start = _bytes(handle, meta.start, 8);
    if (start.length < 8) return;
    final bare = String.fromCharCodes(start, 4, 8) == 'hdlr';
    final list = _boxes(handle, bare ? meta.start : meta.start + 4, meta.end)
        .where((box) => box.type == 'ilst')
        .firstOrNull;
    if (list == null) return;

    for (final item in _boxes(handle, list.start, list.end)) {
      if (item.type == 'covr') {
        if (!includePictures) continue;
        info.pictures.addAll(_values(handle, item, _longestPicture));
        continue;
      }
      final values = _values(handle, item, _longestText);
      if (values.isEmpty) continue;
      final first = values.first;
      switch (item.type) {
        case 'trkn':
          final (number, total) = _numberOf(first);
          info.trackNo = number;
          info.trackTotal = total;
        case 'disk':
          final (number, total) = _numberOf(first);
          info.discNo = number;
          info.discTotal = total;
        case 'tmpo':
          info.tempo = _integer(first);
        case 'gnre':
          info.genreNumber = _integer(first);
        case 'cpil':
          info.isCompilation = _integer(first) == 1;
        case '----':
          final name = _child(handle, item, 'name');
          if (name == null || name.length <= 4) continue;
          final key = _text(_bytes(handle, name.start + 4, name.length - 4));
          (info.custom[key.toUpperCase()] ??= []).addAll(values.map(_text));
        default:
          (info.text[item.type] ??= []).addAll(values.map(_text));
      }
    }
  }

  /// What is in each `data` box of [item], past its kind and its language.
  static List<Uint8List> _values(RandomAccessFile handle, _Box item, int longest) => [
        for (final box in _boxes(handle, item.start, item.end))
          if (box.type == 'data' && box.length > 8)
            Uint8List.sublistView(_content(handle, box, longest).ifEmpty(8), 8),
      ];

  /// "3 of 9", as two numbers that are null when they are zero.
  static (int?, int?) _numberOf(Uint8List value) {
    int? at(int offset) {
      if (value.length < offset + 2) return null;
      final number = _uint16(value, offset);
      return number == 0 ? null : number;
    }

    return (at(2), at(4));
  }

  static int? _integer(Uint8List value) {
    if (value.isEmpty || value.length > 8) return null;
    return value.fold<int>(0, (total, byte) => total << 8 | byte);
  }

  static String _text(Uint8List value) {
    try {
      return utf8.decode(value);
    } on FormatException {
      return latin1.decode(value);
    }
  }
}

extension on Uint8List {
  /// Itself, or [length] zeros when there is nothing in it.
  Uint8List ifEmpty(int length) => isEmpty ? Uint8List(length) : this;
}
