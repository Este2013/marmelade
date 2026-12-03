import 'package:flutter/material.dart';

/// The icons a kind of version can be shown with, by the name stored for it.
///
/// A fixed set rather than any Material icon: the name is what is kept in the
/// database, and a const map is what lets the icon font be tree-shaken.
/// Ordered as the picker shows them, the likeliest first.
const versionIcons = <String, IconData>{
  'mic_off': Icons.mic_off_outlined,
  'mic': Icons.mic_none_outlined,
  'piano': Icons.piano_outlined,
  'music_box': Icons.toys_outlined,
  'music_note': Icons.music_note_outlined,
  'queue_music': Icons.queue_music_outlined,
  'graphic_eq': Icons.graphic_eq,
  'equalizer': Icons.equalizer,
  'headphones': Icons.headphones_outlined,
  'speaker': Icons.speaker_outlined,
  'radio': Icons.radio_outlined,
  'album': Icons.album_outlined,
  'live': Icons.stadium_outlined,
  'voice': Icons.record_voice_over_outlined,
  'language': Icons.translate,
  'remix': Icons.shuffle,
  'loop': Icons.repeat,
  'slow': Icons.slow_motion_video,
  'fast': Icons.speed,
  'filter': Icons.filter_alt_outlined,
  'blur': Icons.blur_on,
  'sparkle': Icons.auto_awesome_outlined,
  'bolt': Icons.bolt,
  'fire': Icons.local_fire_department_outlined,
  'cold': Icons.ac_unit,
  'water': Icons.water_drop_outlined,
  'waves': Icons.waves,
  'night': Icons.nightlight_outlined,
  'day': Icons.wb_sunny_outlined,
  'forest': Icons.forest_outlined,
  'shop': Icons.storefront_outlined,
  'game': Icons.sports_esports_outlined,
  'movie': Icons.movie_outlined,
  'tv': Icons.live_tv_outlined,
  'theatre': Icons.theater_comedy_outlined,
  'celebration': Icons.celebration_outlined,
  'heart': Icons.favorite_border,
  'star': Icons.star_border,
  'mood': Icons.mood,
  'layers': Icons.layers_outlined,
};

/// The icon stored as [name], or null for none (or one no longer offered).
IconData? versionIcon(String? name) => name == null ? null : versionIcons[name];
