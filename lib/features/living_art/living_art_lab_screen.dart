import 'dart:async';

import 'package:flutter/scheduler.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../services/audio/playback_engine.dart' show SpectrumFrame;
import '../edit/picture_section.dart';
import 'living_art_analysis.dart';
import 'living_art_audio.dart';
import 'living_art_geometry.dart';
import 'living_art_inspector_painter.dart';
import 'living_art_models.dart';
import 'living_art_painter.dart';
import 'living_art_providers.dart';

/// [LivingArtSettings] is a plain record, which has no `copyWith` of its
/// own -- this is the one place that matters, since every slider in the
/// control panel needs to change exactly one field of it.
LivingArtSettings _copySettings(
  LivingArtSettings s, {
  double? blobContrastThreshold,
  double? blobMinBrightness,
  double? rayThreshold,
  double? regionColorThreshold,
  double? minRegionAreaFraction,
  int? maxRegions,
  double? mergeColorThreshold,
}) =>
    (
      workingDim: s.workingDim,
      blobContrastThreshold: blobContrastThreshold ?? s.blobContrastThreshold,
      blobMinBrightness: blobMinBrightness ?? s.blobMinBrightness,
      particleMaxRadius: s.particleMaxRadius,
      highlightMaxRadius: s.highlightMaxRadius,
      maxBlobs: s.maxBlobs,
      rayThreshold: rayThreshold ?? s.rayThreshold,
      regionColorThreshold: regionColorThreshold ?? s.regionColorThreshold,
      minRegionAreaFraction: minRegionAreaFraction ?? s.minRegionAreaFraction,
      maxRegions: maxRegions ?? s.maxRegions,
      mergeColorThreshold: mergeColorThreshold ?? s.mergeColorThreshold,
    );

/// The debug-only test ground for the living-art effect.
///
/// Picks either whatever the player currently has loaded or any image file
/// from disk -- testing across picture styles (photo, flat cartoon, painted
/// realism) is half the point of this screen, not an afterthought -- runs
/// the detectors over it once, and lets every layer be switched on and off
/// independently so it is obvious which part of the idea is working and
/// which part is not.
class LivingArtLabScreen extends ConsumerStatefulWidget {
  const LivingArtLabScreen({super.key});

  @override
  ConsumerState<LivingArtLabScreen> createState() => _LivingArtLabScreenState();
}

class _LivingArtLabScreenState extends ConsumerState<LivingArtLabScreen>
    with SingleTickerProviderStateMixin {
  late final Ticker _ticker;
  final _t = ValueNotifier<double>(0);
  final _audio = ValueNotifier<LivingArtAudio>(LivingArtAudio.silent);
  final _audioTracker = LivingArtAudioTracker();
  Duration _lastRaw = Duration.zero;
  ProviderSubscription<AsyncValue<SpectrumFrame>>? _spectrumSubscription;

  @override
  void initState() {
    super.initState();
    _ticker = createTicker(_onTick)..start();
    // A real subscription, closed in dispose(), rather than ref.read() from
    // inside the ticker every frame: spectrumProvider is not autoDispose,
    // so merely reading it the first time builds it, and its own Timer
    // then runs for as long as this container lives -- the whole of a real
    // app's session, well past this screen ever closing again, if nothing
    // ever formally stops listening. Closing this on dispose is what
    // actually lets the provider's own onCancel turn its polling back off.
    _spectrumSubscription = ref.listenManual(spectrumProvider, (_, next) {
      final labState = ref.read(livingArtLabProvider);
      if (!labState.playing || !labState.audioReactive) return;
      final frame = next.value;
      if (frame != null) _audio.value = _audioTracker.absorb(frame);
    });
    // Seeded once, from whatever is playing right now -- not kept in sync
    // afterwards, since "look at this specific picture" is the point of a
    // lab, not "follow me around". The "Use now playing" button re-grabs it
    // on request instead.
    WidgetsBinding.instance.addPostFrameCallback((_) => _useNowPlaying(silent: true));
  }

  @override
  void dispose() {
    // stop() before dispose(): a Ticker that is still active when disposed
    // leaves its already-scheduled frame callback pending, which the test
    // binding flags as a leaked Timer on the very next test -- and in a
    // real run, callback still firing on the next frame against a disposed
    // state.
    _ticker.stop();
    _ticker.dispose();
    _spectrumSubscription?.close();
    _t.dispose();
    _audio.dispose();
    super.dispose();
  }

  void _onTick(Duration raw) {
    final delta = raw - _lastRaw;
    _lastRaw = raw;
    final labState = ref.read(livingArtLabProvider);
    if (!labState.playing) return;
    _t.value += delta.inMicroseconds / 1e6;
  }

  void _useNowPlaying({bool silent = false}) {
    final track = ref.read(playerProvider).current;
    final file = ref.read(artworkFileProvider(track?.imagePath));
    if (file == null) {
      if (!silent) {
        ScaffoldMessenger.of(context).showSnackBar(
          const SnackBar(content: Text('Nothing playing has artwork right now.')),
        );
      }
      return;
    }
    ref.read(livingArtLabProvider.notifier).setImagePath(file.path);
  }

  Future<void> _pickImage() async {
    final file = await pickImageFile();
    if (file == null || !mounted) return;
    ref.read(livingArtLabProvider.notifier).setImagePath(file.path);
  }

  void _updateSettings(LivingArtSettings Function(LivingArtSettings) f) {
    final current = ref.read(livingArtLabProvider).settings;
    ref.read(livingArtLabProvider.notifier).setSettings(f(current));
  }

  /// Maps a tap in the canvas's own local coordinates back through
  /// [coverFit] to a pixel in the working image, the same transform the
  /// inspector painter used to go the other way round.
  void _handleInspectorTap(Offset local, Size canvasSize, LivingArtAnalysis analysis) {
    final imageSize = Size(analysis.full.width.toDouble(), analysis.full.height.toDouble());
    final fit = coverFit(imageSize, canvasSize);
    if (!fit.contains(local)) return;
    final x = ((local.dx - fit.left) / fit.width * analysis.workingSize.width).floor();
    final y = ((local.dy - fit.top) / fit.height * analysis.workingSize.height).floor();
    final region = analysis.regionAt(x, y);
    if (region != null) {
      ref.read(livingArtLabProvider.notifier).selectRegion(region.id);
    }
  }

  Widget _buildEffectsCanvas(LivingArtLabState labState, LivingArtAnalysis analysis) {
    return AnimatedBuilder(
      animation: Listenable.merge([_t, _audio]),
      builder: (context, _) => CustomPaint(
        painter: LivingArtPainter(
          analysis: analysis,
          t: _t.value,
          audio: _audio.value,
          visibleLayers: labState.visibleLayers,
          showDebugOverlay: labState.showDebugOverlay,
        ),
        child: const SizedBox.expand(),
      ),
    );
  }

  Widget _buildInspectorCanvas(LivingArtLabState labState, LivingArtAnalysis analysis) {
    final path = labState.imagePath!;
    final maskAsync = ref.watch(
      livingArtIsolationMaskProvider((
        path: path,
        settings: labState.settings,
        regionId: labState.selectedRegionId,
        zMin: labState.zRangeMin,
        zMax: labState.zRangeMax,
      )),
    );

    return LayoutBuilder(
      builder: (context, constraints) {
        final canvasSize = constraints.biggest;
        return GestureDetector(
          onTapUp: (details) => _handleInspectorTap(details.localPosition, canvasSize, analysis),
          child: CustomPaint(
            painter: LivingArtInspectorPainter(
              analysis: analysis,
              showRegionOverlay: labState.showRegionOverlay,
              // Keep showing the previous mask while a new one resolves --
              // selection changes are near-instant at this resolution, but
              // there is no reason to flash back to "nothing isolated" for
              // the one frame in between.
              isolationMask: maskAsync.value,
            ),
            child: SizedBox(width: canvasSize.width, height: canvasSize.height),
          ),
        );
      },
    );
  }

  @override
  Widget build(BuildContext context) {
    final labState = ref.watch(livingArtLabProvider);
    final notifier = ref.read(livingArtLabProvider.notifier);
    final path = labState.imagePath;

    final analysisAsync = path == null
        ? null
        : ref.watch(livingArtAnalysisProvider((path: path, settings: labState.settings)));

    return Scaffold(
      appBar: AppBar(
        title: const Text('Living Art Lab'),
        backgroundColor: Theme.of(context).colorScheme.errorContainer,
        actions: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 12),
            child: Center(
              child: Text(
                'DEBUG ONLY',
                style: Theme.of(context).textTheme.labelSmall?.copyWith(
                      color: Theme.of(context).colorScheme.onErrorContainer,
                      letterSpacing: 1.2,
                    ),
              ),
            ),
          ),
        ],
        bottom: PreferredSize(
          preferredSize: const Size.fromHeight(48),
          child: Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: Center(
              child: SegmentedButton<LivingArtViewMode>(
                segments: [
                  for (final mode in LivingArtViewMode.values)
                    ButtonSegment(value: mode, label: Text(mode.label)),
                ],
                selected: {labState.viewMode},
                onSelectionChanged: (selection) => notifier.setViewMode(selection.first),
              ),
            ),
          ),
        ),
      ),
      body: Row(
        children: [
          Expanded(
            child: ColoredBox(
              color: Colors.black,
              child: Center(
                child: path == null
                    ? const Text(
                        'Pick an image to test, or play something first.',
                        style: TextStyle(color: Colors.white70),
                      )
                    : analysisAsync!.when(
                        data: (analysis) => labState.viewMode == LivingArtViewMode.effects
                            ? _buildEffectsCanvas(labState, analysis)
                            : _buildInspectorCanvas(labState, analysis),
                        loading: () => const CircularProgressIndicator(),
                        error: (error, stackTrace) => Padding(
                          padding: const EdgeInsets.all(24),
                          child: Text(
                            'Analysis failed:\n$error',
                            style: const TextStyle(color: Colors.redAccent),
                          ),
                        ),
                      ),
              ),
            ),
          ),
          SizedBox(
            width: 340,
            child: Material(
              elevation: 4,
              child: _ControlPanel(
                labState: labState,
                notifier: notifier,
                analysisAsync: analysisAsync,
                onPickImage: _pickImage,
                onUseNowPlaying: () => _useNowPlaying(),
                onUpdateSettings: _updateSettings,
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class _ControlPanel extends StatelessWidget {
  const _ControlPanel({
    required this.labState,
    required this.notifier,
    required this.analysisAsync,
    required this.onPickImage,
    required this.onUseNowPlaying,
    required this.onUpdateSettings,
  });

  final LivingArtLabState labState;
  final LivingArtLabNotifier notifier;
  final AsyncValue<LivingArtAnalysis>? analysisAsync;
  final VoidCallback onPickImage;
  final VoidCallback onUseNowPlaying;
  final void Function(LivingArtSettings Function(LivingArtSettings)) onUpdateSettings;

  @override
  Widget build(BuildContext context) {
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        if (labState.viewMode == LivingArtViewMode.effects)
          Padding(
            padding: const EdgeInsets.only(bottom: 8),
            child: FilledButton.icon(
              onPressed: notifier.togglePlaying,
              icon: Icon(labState.playing ? Icons.pause : Icons.play_arrow),
              label: Text(labState.playing ? 'Pause' : 'Play'),
            ),
          ),
        OutlinedButton.icon(
          onPressed: onPickImage,
          icon: const Icon(Icons.image_outlined),
          label: const Text('Pick image file…'),
        ),
        const SizedBox(height: 8),
        OutlinedButton.icon(
          onPressed: onUseNowPlaying,
          icon: const Icon(Icons.music_note_outlined),
          label: const Text('Use now playing'),
        ),
        if (labState.imagePath != null) ...[
          const SizedBox(height: 8),
          Text(
            labState.imagePath!.split(RegExp(r'[\\/]')).last,
            style: Theme.of(context).textTheme.bodySmall,
            maxLines: 1,
            overflow: TextOverflow.ellipsis,
          ),
        ],
        const Divider(height: 32),
        if (labState.viewMode == LivingArtViewMode.inspector)
          ..._buildInspectorControls(context)
        else
          ..._buildEffectsControls(context),
      ],
    );
  }

  List<Widget> _buildEffectsControls(BuildContext context) {
    final settings = labState.settings;
    return [
        Text('Layers', style: Theme.of(context).textTheme.titleSmall),
        for (final layer in LivingArtLayer.values)
          CheckboxListTile(
            dense: true,
            contentPadding: EdgeInsets.zero,
            controlAffinity: ListTileControlAffinity.leading,
            title: Text(layer.label),
            subtitle: Text(layer.description, style: Theme.of(context).textTheme.bodySmall),
            value: labState.shows(layer),
            onChanged: (_) => notifier.toggleLayer(layer),
          ),
        const Divider(height: 32),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Show detection overlay'),
          subtitle: const Text('Circles, rays and tinted masks over the image'),
          value: labState.showDebugOverlay,
          onChanged: notifier.setShowDebugOverlay,
        ),
        SwitchListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          title: const Text('Audio reactive'),
          subtitle: const Text('Needs something actually playing'),
          value: labState.audioReactive,
          onChanged: notifier.setAudioReactive,
        ),
        const Divider(height: 32),
        Text('Detector thresholds', style: Theme.of(context).textTheme.titleSmall),
        _ThresholdSlider(
          label: 'Blob contrast',
          value: settings.blobContrastThreshold,
          min: 0.02,
          max: 0.5,
          onChanged: (v) => onUpdateSettings((s) => _copySettings(s, blobContrastThreshold: v)),
        ),
        _ThresholdSlider(
          label: 'Blob min brightness',
          value: settings.blobMinBrightness,
          min: 0.1,
          max: 0.95,
          onChanged: (v) => onUpdateSettings((s) => _copySettings(s, blobMinBrightness: v)),
        ),
        _ThresholdSlider(
          label: 'Ray threshold',
          value: settings.rayThreshold,
          min: 0.05,
          max: 0.9,
          onChanged: (v) => onUpdateSettings((s) => _copySettings(s, rayThreshold: v)),
        ),
        const Divider(height: 32),
        Text('Analysis', style: Theme.of(context).textTheme.titleSmall),
        const SizedBox(height: 4),
        if (analysisAsync case final loadedAsync?)
          loadedAsync.when(
            data: (a) => Text(
              '${a.particles.length} particles · ${a.highlights.length} '
              'highlights · ${a.rays.length} rays\n'
              'working at ${a.workingSize.width.round()}×'
              '${a.workingSize.height.round()}, from '
              '${a.full.width}×${a.full.height}',
            ),
            loading: () => const Text('Analysing…'),
            error: (e, _) => const Text('Failed -- see the image area.'),
          )
        else
          const Text('No image loaded.'),
        Padding(
          padding: const EdgeInsets.only(top: 12),
          child: Text(
            'This view is being rebuilt around real objects and their '
            'relative depth instead -- see the Object inspector tab. '
            'Blobs here are still only "bright and small", not "found an '
            'object": random specular points on an otherwise ordinary '
            'surface read as particles just as readily as anything meant '
            'to be one, and the parallax layer slides a crude border-flood '
            '-fill mask that cuts across real object edges rather than '
            'following them, which is exactly the tearing a mask like that '
            'produces.',
            style: Theme.of(context).textTheme.bodySmall?.copyWith(
                  fontStyle: FontStyle.italic,
                  color: Theme.of(context).colorScheme.error,
                ),
          ),
        ),
    ];
  }

  List<Widget> _buildInspectorControls(BuildContext context) {
    final analysis = analysisAsync?.value;
    final settings = labState.settings;
    return [
      SwitchListTile(
        dense: true,
        contentPadding: EdgeInsets.zero,
        title: const Text('Show region overlay'),
        subtitle: const Text('Tints every region by its z level'),
        value: labState.showRegionOverlay,
        onChanged: notifier.setShowRegionOverlay,
      ),
      const SizedBox(height: 8),
      Row(
        children: [
          const Expanded(child: Text('Tap a region in the image to isolate it.')),
          if (labState.hasSelection)
            TextButton(onPressed: notifier.clearSelection, child: const Text('Clear')),
        ],
      ),
      if (analysis != null && analysis.maxZ > 0) ...[
        const SizedBox(height: 8),
        Text('Isolate a z range', style: Theme.of(context).textTheme.bodySmall),
        RangeSlider(
          values: RangeValues(
            (labState.zRangeMin ?? 0).toDouble(),
            (labState.zRangeMax ?? analysis.maxZ).toDouble(),
          ),
          min: 0,
          max: analysis.maxZ.toDouble(),
          divisions: analysis.maxZ,
          labels: RangeLabels('${labState.zRangeMin ?? 0}', '${labState.zRangeMax ?? analysis.maxZ}'),
          onChanged: (range) =>
              notifier.setZRange(range.start.round(), range.end.round()),
        ),
      ],
      const Divider(height: 32),
      Text('Segmentation', style: Theme.of(context).textTheme.titleSmall),
      _ThresholdSlider(
        label: 'Colour threshold',
        value: settings.regionColorThreshold,
        min: 6,
        max: 90,
        onChanged: (v) => onUpdateSettings((s) => _copySettings(s, regionColorThreshold: v)),
      ),
      _ThresholdSlider(
        label: 'Min region size (% of image)',
        value: settings.minRegionAreaFraction * 100,
        min: 0.02,
        max: 1.0,
        onChanged: (v) =>
            onUpdateSettings((s) => _copySettings(s, minRegionAreaFraction: v / 100)),
      ),
      _ThresholdSlider(
        label: 'Merge leniency (text/logo protection)',
        value: settings.mergeColorThreshold,
        min: 20,
        max: 160,
        onChanged: (v) => onUpdateSettings((s) => _copySettings(s, mergeColorThreshold: v)),
      ),
      Padding(
        padding: const EdgeInsets.only(top: 4),
        child: Text(
          'A small region only merges into a neighbour within this much '
          'colour distance. Lower it if text or a logo is still getting '
          'swallowed; raise it if a gradient is still coming out in too '
          'many pieces.',
          style: Theme.of(context).textTheme.bodySmall?.copyWith(
                color: Theme.of(context).colorScheme.onSurfaceVariant,
              ),
        ),
      ),
      const Divider(height: 32),
      if (analysis == null)
        const Text('No image loaded.')
      else ...[
        Text(
          '${analysis.regions.length} regions · depth 0..${analysis.maxZ}',
          style: Theme.of(context).textTheme.titleSmall,
        ),
        const SizedBox(height: 8),
        _RegionList(
          regions: analysis.regions,
          selectedId: labState.selectedRegionId,
          onSelect: notifier.selectRegion,
        ),
      ],
    ];
  }
}

class _ThresholdSlider extends StatelessWidget {
  const _ThresholdSlider({
    required this.label,
    required this.value,
    required this.min,
    required this.max,
    required this.onChanged,
  });

  final String label;
  final double value;
  final double min;
  final double max;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) {
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text('$label: ${value.toStringAsFixed(2)}', style: Theme.of(context).textTheme.bodySmall),
        Slider(value: value, min: min, max: max, onChanged: onChanged),
      ],
    );
  }
}

/// Every region the segmentation found, sorted shallowest first so the
/// background and other outer layers sit at the top -- tapping down the
/// list reads the same way tapping deeper into the picture itself would.
class _RegionList extends StatelessWidget {
  const _RegionList({
    required this.regions,
    required this.selectedId,
    required this.onSelect,
  });

  final List<LivingArtRegion> regions;
  final int? selectedId;
  final void Function(int id) onSelect;

  @override
  Widget build(BuildContext context) {
    final sorted = [...regions]..sort((a, b) {
        final byZ = a.z.compareTo(b.z);
        return byZ != 0 ? byZ : b.area.compareTo(a.area);
      });

    return ListView.builder(
      shrinkWrap: true,
      physics: const NeverScrollableScrollPhysics(),
      itemCount: sorted.length,
      itemBuilder: (context, index) {
        final region = sorted[index];
        final selected = region.id == selectedId;
        return ListTile(
          dense: true,
          contentPadding: EdgeInsets.zero,
          selected: selected,
          selectedTileColor: Theme.of(context).colorScheme.primaryContainer,
          leading: Container(
            width: 20,
            height: 20,
            decoration: BoxDecoration(
              color: region.color,
              shape: BoxShape.circle,
              border: Border.all(color: Theme.of(context).colorScheme.outline),
            ),
          ),
          title: Text('z${region.z} · #${region.id}'),
          subtitle: Text('${region.area}px, ${region.bounds.width.round()}×${region.bounds.height.round()}'),
          onTap: () => onSelect(region.id),
        );
      },
    );
  }
}
