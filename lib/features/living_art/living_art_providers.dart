import 'dart:io';
import 'dart:ui' as ui;

import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'living_art_analysis.dart';
import 'living_art_models.dart';

/// Everything the lab screen's control panel reads and writes.
class LivingArtLabState {
  const LivingArtLabState({
    this.imagePath,
    this.playing = true,
    this.visibleLayers = const {
      LivingArtLayer.particles,
      LivingArtLayer.highlights,
      LivingArtLayer.rays,
      LivingArtLayer.parallax,
    },
    this.showDebugOverlay = false,
    this.audioReactive = true,
    this.settings = defaultLivingArtSettings,
    this.viewMode = LivingArtViewMode.inspector,
    this.showRegionOverlay = true,
    this.selectedRegionId,
    this.zRangeMin,
    this.zRangeMax,
  });

  /// A file chosen from disk for testing, or null to use whatever the
  /// player currently has loaded.
  final String? imagePath;

  final bool playing;
  final Set<LivingArtLayer> visibleLayers;
  final bool showDebugOverlay;
  final bool audioReactive;
  final LivingArtSettings settings;

  final LivingArtViewMode viewMode;

  /// Tints every region by its `z` level -- the inspector's "what did
  /// segmentation find" view, independent of any selection.
  final bool showRegionOverlay;

  /// One region picked (by tapping it, or from the region list), isolating
  /// just that one. Mutually exclusive with [zRangeMin]/[zRangeMax] -- the
  /// notifier's own setters enforce that, rather than this state ever
  /// trying to reconcile both being set at once.
  final int? selectedRegionId;
  final int? zRangeMin;
  final int? zRangeMax;

  bool get hasSelection => selectedRegionId != null || zRangeMin != null;

  bool shows(LivingArtLayer layer) => visibleLayers.contains(layer);

  LivingArtLabState copyWith({
    String? Function()? imagePath,
    bool? playing,
    Set<LivingArtLayer>? visibleLayers,
    bool? showDebugOverlay,
    bool? audioReactive,
    LivingArtSettings? settings,
    LivingArtViewMode? viewMode,
    bool? showRegionOverlay,
    int? Function()? selectedRegionId,
    int? Function()? zRangeMin,
    int? Function()? zRangeMax,
  }) =>
      LivingArtLabState(
        imagePath: imagePath == null ? this.imagePath : imagePath(),
        playing: playing ?? this.playing,
        visibleLayers: visibleLayers ?? this.visibleLayers,
        showDebugOverlay: showDebugOverlay ?? this.showDebugOverlay,
        audioReactive: audioReactive ?? this.audioReactive,
        settings: settings ?? this.settings,
        viewMode: viewMode ?? this.viewMode,
        showRegionOverlay: showRegionOverlay ?? this.showRegionOverlay,
        selectedRegionId:
            selectedRegionId == null ? this.selectedRegionId : selectedRegionId(),
        zRangeMin: zRangeMin == null ? this.zRangeMin : zRangeMin(),
        zRangeMax: zRangeMax == null ? this.zRangeMax : zRangeMax(),
      );
}

class LivingArtLabNotifier extends Notifier<LivingArtLabState> {
  @override
  LivingArtLabState build() => const LivingArtLabState();

  /// Takes a function rather than the path itself so `null` can be told
  /// apart from "leave it alone" -- "use the current track" is a real,
  /// chosen state here, not the absence of one.
  void setImagePath(String? path) => state = state.copyWith(
        imagePath: () => path,
        selectedRegionId: () => null,
        zRangeMin: () => null,
        zRangeMax: () => null,
      );

  void togglePlaying() => state = state.copyWith(playing: !state.playing);

  void toggleLayer(LivingArtLayer layer) {
    final layers = {...state.visibleLayers};
    if (!layers.remove(layer)) layers.add(layer);
    state = state.copyWith(visibleLayers: layers);
  }

  void setShowDebugOverlay(bool value) =>
      state = state.copyWith(showDebugOverlay: value);

  void setAudioReactive(bool value) =>
      state = state.copyWith(audioReactive: value);

  void setSettings(LivingArtSettings settings) =>
      state = state.copyWith(settings: settings);

  void setViewMode(LivingArtViewMode mode) =>
      state = state.copyWith(viewMode: mode);

  void setShowRegionOverlay(bool value) =>
      state = state.copyWith(showRegionOverlay: value);

  /// Picks one region, isolating it. Tapping the already-selected region
  /// again clears the selection rather than re-selecting it -- the natural
  /// reading of tapping the same thing twice.
  void selectRegion(int id) => state = state.copyWith(
        selectedRegionId: () => state.selectedRegionId == id ? null : id,
        zRangeMin: () => null,
        zRangeMax: () => null,
      );

  void setZRange(int min, int max) => state = state.copyWith(
        selectedRegionId: () => null,
        zRangeMin: () => min,
        zRangeMax: () => max,
      );

  void clearSelection() => state = state.copyWith(
        selectedRegionId: () => null,
        zRangeMin: () => null,
        zRangeMax: () => null,
      );
}

final livingArtLabProvider =
    NotifierProvider<LivingArtLabNotifier, LivingArtLabState>(
  LivingArtLabNotifier.new,
);

/// Analyses [LivingArtAnalysisKey.path] under its settings, freeing the
/// result's native images once nothing reads that combination any more.
///
/// autoDispose rather than kept forever: a debug session can run analysis
/// over a dozen different pictures and threshold tweaks in a row, and every
/// one of them holds real GPU-backed `ui.Image` memory that nothing else
/// would ever free on its own.
final livingArtAnalysisProvider = FutureProvider.autoDispose
    .family<LivingArtAnalysis, ({String path, LivingArtSettings settings})>(
  (ref, key) async {
    final analysis = await analyzeImage(
      File(key.path),
      settings: key.settings,
    );
    // Guarded rather than a bare ref.onDispose: nothing watched this
    // specific (path, settings) combination for the whole of that await --
    // switching the picture again before the first analysis finishes, say
    // -- autoDispose can have torn this provider down while it was still
    // running. Registering onDispose against an already-disposed ref throws;
    // disposing the now-orphaned result ourselves is the same outcome
    // (nothing leaks) without it.
    if (ref.mounted) {
      ref.onDispose(analysis.dispose);
    } else {
      analysis.dispose();
    }
    return analysis;
  },
);

/// The object inspector's current isolation mask, or null when nothing is
/// selected -- re-derived from [livingArtAnalysisProvider] whenever the
/// selection changes, rather than built once up front, since the selection
/// is the lab screen's own UI state and has nothing to do with the picture
/// itself.
final livingArtIsolationMaskProvider = FutureProvider.autoDispose
    .family<
      ui.Image?,
      ({String path, LivingArtSettings settings, int? regionId, int? zMin, int? zMax})
    >((ref, key) async {
  if (key.regionId == null && key.zMin == null) return null;
  final analysis = await ref.watch(
    livingArtAnalysisProvider((path: key.path, settings: key.settings)).future,
  );
  final mask = await buildIsolationMask(
    analysis,
    regionId: key.regionId,
    zMin: key.zMin,
    zMax: key.zMax,
  );
  if (ref.mounted) {
    ref.onDispose(mask.dispose);
  } else {
    mask.dispose();
  }
  return mask;
});
