import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../app/providers.dart';
import '../../core/os/platform_support.dart';
import '../../data/indexer/library_indexer.dart';
import '../../l10n/tr.dart';

/// What a scan is doing, for the person waiting on it.
String scanPhaseLabel(IndexPhase phase) => switch (phase) {
  IndexPhase.scanning => tr('Looking for files'),
  IndexPhase.reconciling => tr('Checking your files'),
  IndexPhase.readingTags => tr('Reading tags'),
  IndexPhase.resolvingCredits => tr('Matching artists'),
  IndexPhase.writing => tr('Saving'),
  IndexPhase.artwork => tr('Importing artwork'),
  IndexPhase.indexingSearch => tr('Building the search index'),
  IndexPhase.done => tr('Finishing up'),
};

/// Runs [work], a scan, behind a dialog that stays until it is done.
///
/// A first scan of a phone's memory card takes minutes, and a page that looks
/// the same all that time is taken for one that is stuck.
Future<T> withScanDialog<T>(BuildContext context, Future<T> Function() work) async {
  final navigator = Navigator.of(context, rootNavigator: true);
  final route = DialogRoute<void>(
    context: context,
    barrierDismissible: false,
    builder: (context) => const ScanDialog(),
  );
  navigator.push(route);
  await keepScreenOn(true);
  try {
    return await work();
  } finally {
    await keepScreenOn(false);
    if (route.isActive) navigator.removeRoute(route);
  }
}

class ScanDialog extends ConsumerWidget {
  const ScanDialog({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final theme = Theme.of(context);
    final muted = theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant);
    final progress = ref.watch(indexProgressProvider);
    final counted = progress != null && progress.total > 0;

    return PopScope(
      canPop: false,
      child: AlertDialog(
        content: SizedBox(
          width: 320,
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const SizedBox(height: 150, child: SpinningRecord()),
              const SizedBox(height: 20),
              Text(tr('Adding your music'), style: theme.textTheme.titleLarge, textAlign: TextAlign.center),
              const SizedBox(height: 6),
              Text(scanPhaseLabel(progress?.phase ?? IndexPhase.scanning), style: theme.textTheme.bodyMedium),
              const SizedBox(height: 16),
              ClipRRect(
                borderRadius: BorderRadius.circular(4),
                child: LinearProgressIndicator(minHeight: 6, value: counted ? progress.fraction : null),
              ),
              const SizedBox(height: 8),
              // Always a line, so that the dialog keeps its height.
              Text(counted ? tr('{0} of {1}', [progress.completed, progress.total]) : ' ', style: muted),
              const SizedBox(height: 8),
              Text(tr('This can take a few minutes.\nPlease keep Marmelade open.'), style: muted, textAlign: TextAlign.center),
            ],
          ),
        ),
        actions: [
          // The app stays usable on a computer, where it is not closed for
          // being out of sight.
          if (isDesktop)
            TextButton(
              onPressed: () => Navigator.of(context).pop(),
              child: Text(tr('Continue in the background')),
            ),
        ],
      ),
    );
  }
}

/// A record going round, with notes rising from it.
class SpinningRecord extends StatefulWidget {
  const SpinningRecord({super.key});

  @override
  State<SpinningRecord> createState() => _SpinningRecordState();
}

class _SpinningRecordState extends State<SpinningRecord> with SingleTickerProviderStateMixin {
  late final _turn = AnimationController(vsync: this, duration: const Duration(seconds: 4));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (MediaQuery.disableAnimationsOf(context)) {
      _turn.value = 0.3;
    } else if (!_turn.isAnimating) {
      _turn.repeat();
    }
  }

  @override
  void dispose() {
    _turn.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    const notes = [Icons.music_note, Icons.album, Icons.audiotrack, Icons.graphic_eq];
    return RepaintBoundary(
      child: AnimatedBuilder(
        animation: _turn,
        builder: (context, _) => LayoutBuilder(
          builder: (context, box) {
            final centre = Offset(box.maxWidth / 2, box.maxHeight - 56);
            return Stack(
              clipBehavior: Clip.none,
              children: [
                Positioned(
                  left: centre.dx - 52,
                  top: centre.dy - 52,
                  child: Transform.rotate(
                    angle: _turn.value * 2 * math.pi,
                    child: CustomPaint(size: const Size.square(104), painter: _RecordPainter(scheme)),
                  ),
                ),
                for (final (i, icon) in notes.indexed) _note(centre, i, notes.length, icon, scheme),
              ],
            );
          },
        ),
      ),
    );
  }

  Widget _note(Offset centre, int index, int count, IconData icon, ColorScheme scheme) {
    final at = (_turn.value + index / count) % 1;
    final side = index.isEven ? -1 : 1;
    return Positioned(
      left: centre.dx - 11 + side * (24 + 46 * at) + 6 * math.sin(at * 9),
      top: centre.dy - 40 - 56 * at,
      child: Opacity(
        opacity: math.sin(at * math.pi),
        child: Icon(icon, size: 22, color: index.isEven ? scheme.primary : scheme.tertiary),
      ),
    );
  }
}

class _RecordPainter extends CustomPainter {
  const _RecordPainter(this.scheme);

  final ColorScheme scheme;

  @override
  void paint(Canvas canvas, Size size) {
    final centre = size.center(Offset.zero);
    final radius = size.width / 2;
    canvas.drawCircle(centre, radius, Paint()..color = const Color(0xFF1B1B1F));
    final groove = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1
      ..color = const Color(0x33FFFFFF);
    for (var r = radius * 0.5; r < radius * 0.95; r += 6) {
      canvas.drawCircle(centre, r, groove);
    }
    // Where the light falls: what makes the turning visible.
    final shine = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * 0.5
      ..color = const Color(0x26FFFFFF);
    final arc = Rect.fromCircle(center: centre, radius: radius * 0.7);
    canvas.drawArc(arc, -0.5, 0.5, false, shine);
    canvas.drawArc(arc, math.pi - 0.5, 0.5, false, shine);
    canvas.drawCircle(centre, radius * 0.4, Paint()..color = scheme.primary);
    canvas.drawCircle(centre + Offset(radius * 0.22, 0), radius * 0.06, Paint()..color = scheme.onPrimary);
    canvas.drawCircle(centre, radius * 0.07, Paint()..color = scheme.surface);
  }

  @override
  bool shouldRepaint(_RecordPainter old) => old.scheme != scheme;
}
