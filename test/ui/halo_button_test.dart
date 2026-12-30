import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/widgets/halo_button.dart';

/// Shuffle and repeat, which have to be told on from off whatever the accent.
void main() {
  double contrast(Color a, Color b) {
    final (x, y) = (a.computeLuminance() + 0.05, b.computeLuminance() + 0.05);
    return x > y ? x / y : y / x;
  }

  for (final brightness in Brightness.values) {
    testWidgets('is a filled circle while on, with an icon to read, in ${brightness.name}', (tester) async {
      for (final accent in [Colors.grey, Colors.yellow, Colors.brown, Colors.indigo, Colors.pink]) {
        final scheme = ColorScheme.fromSeed(seedColor: accent, brightness: brightness);
        await tester.pumpWidget(MaterialApp(
          theme: ThemeData(colorScheme: scheme),
          home: Scaffold(
            body: Row(children: [
              for (final active in [true, false])
                HaloButton(icon: Icons.shuffle, active: active, tooltip: '$active', onPressed: () {}),
            ]),
          ),
        ));
        await tester.pumpAndSettle();
        Color? fill(String tooltip) => tester
            .widget<Material>(find
                .descendant(of: find.byWidgetPredicate((widget) => widget is HaloButton && widget.tooltip == tooltip), matching: find.byType(Material))
                .first)
            .color;
        expect(fill('true'), scheme.primary);
        expect(fill('false')?.a ?? 0, 0);
        final icon = IconTheme.of(tester.element(find.byIcon(Icons.shuffle).first)).color!;
        expect(contrast(icon, scheme.primary), greaterThan(3));
      }
    });
  }
}
