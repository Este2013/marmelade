import 'package:flutter/material.dart';

import '../../app/screen_size.dart';
import '../../l10n/tr.dart';
import 'editor_save_state.dart';

/// Saves what an editor holds, from the title bar. Its icon alone where the
/// window leaves no room for the word beside the name of what is edited.
class EditorSaveButton extends StatelessWidget {
  const EditorSaveButton({super.key, required this.state});

  final EditorSaveState state;

  @override
  Widget build(BuildContext context) {
    return ListenableBuilder(
      listenable: state,
      builder: (context, _) {
        final onPressed = state.saving || !state.dirty ? null : state.onSave;
        return isTitleBarTight(context)
            ? IconButton.filled(
                tooltip: tr('Save'),
                onPressed: onPressed,
                icon: const Icon(Icons.check),
              )
            : FilledButton.icon(
                onPressed: onPressed,
                icon: const Icon(Icons.check, size: 18),
                label: Text(tr('Save')),
              );
      },
    );
  }
}
