import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/widgets/track_list.dart';

void main() {
  testWidgets('a song can be added to a playlist before Playlists was opened',
      (tester) async {
    // Nothing on screen watches the playlists, as on every other page.
    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          playlistsProvider.overrideWith(
            (ref) => Stream.value(const <PlaylistCard>[
              PlaylistCard(id: 5, name: 'Mine', kind: 'manual', trackCount: 2),
            ]),
          ),
        ],
        child: MaterialApp(
          home: Consumer(
            builder: (context, ref, _) => TextButton(
              onPressed: () => showAddToPlaylist(context, ref, [1]),
              child: const Text('add'),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('add'));
    await tester.pumpAndSettle();
    expect(find.text('New playlist...'), findsOneWidget);
    expect(find.textContaining('Mine'), findsOneWidget);
  });
}
