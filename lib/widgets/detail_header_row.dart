import 'package:flutter/material.dart';

import '../app/screen_size.dart';

/// The top of a detail page: its picture, and what it is.
///
/// Side by side, bottoms aligned, where there is room for both. On a phone the
/// picture goes above, since beside it a name is left a few letters a line.
class DetailHeaderRow extends StatelessWidget {
  const DetailHeaderRow({
    super.key,
    required this.picture,
    required this.details,
    this.gap = 28,
  });

  final Widget picture;
  final Widget details;

  /// Between the two when they are side by side.
  final double gap;

  @override
  Widget build(BuildContext context) {
    if (isCompact(context)) {
      return Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          Center(child: picture),
          const SizedBox(height: 20),
          details,
        ],
      );
    }
    return Row(
      crossAxisAlignment: CrossAxisAlignment.end,
      children: [
        picture,
        SizedBox(width: gap),
        Expanded(child: details),
      ],
    );
  }
}

/// How a detail page's own name is set: a headline on a phone, larger where
/// the page is wide.
TextStyle? detailTitleStyle(BuildContext context) {
  final text = Theme.of(context).textTheme;
  return (isCompact(context) ? text.headlineMedium : text.displaySmall)
      ?.copyWith(fontWeight: FontWeight.w600);
}
