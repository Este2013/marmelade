import 'package:flutter/material.dart';

/// An icon button for something that is on or off, on a filled circle while it
/// is on.
///
/// Colouring only the icon was not enough: some accent colours are nearly the
/// grey of the icons beside it.
class HaloButton extends StatelessWidget {
  const HaloButton({
    required this.icon,
    required this.active,
    required this.tooltip,
    required this.onPressed,
    super.key,
  });

  final IconData icon;
  final bool active;
  final String tooltip;
  final VoidCallback? onPressed;

  @override
  Widget build(BuildContext context) {
    final scheme = Theme.of(context).colorScheme;
    return IconButton(
      tooltip: tooltip,
      onPressed: onPressed,
      isSelected: active,
      style: active
          ? IconButton.styleFrom(
              backgroundColor: scheme.primary,
              foregroundColor: scheme.onPrimary,
            )
          : null,
      icon: Icon(icon),
    );
  }
}
