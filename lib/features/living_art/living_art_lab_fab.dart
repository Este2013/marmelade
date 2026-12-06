import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

import 'living_art_lab_screen.dart';

/// Opens the living-art experiment's test ground. Debug builds only, and not
/// gated behind anything else -- an experiment this speculative has no
/// business anywhere a release build's user could stumble into it.
///
/// Pushed on the root navigator rather than through the shell's own
/// `_push`, which tracks a chrome stack depth against the Navigator it
/// drives -- a screen this one-off has nothing to register there.
class LivingArtLabFab extends StatelessWidget {
  const LivingArtLabFab({super.key});

  @override
  Widget build(BuildContext context) {
    if (!kDebugMode) return const SizedBox.shrink();
    return FloatingActionButton.small(
      heroTag: 'livingArtLab',
      tooltip: 'Living Art Lab (debug)',
      onPressed: () => Navigator.of(context, rootNavigator: true).push(
        MaterialPageRoute(builder: (_) => const LivingArtLabScreen()),
      ),
      child: const Icon(Icons.auto_awesome),
    );
  }
}
