import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/domain/models/library_views.dart';
import 'package:marmelade/features/library/albums_view.dart';
import 'package:marmelade/features/library/artists_view.dart';
import 'package:marmelade/widgets/facet_filter.dart';

/// The filter button beside a list's filter box: what can be chosen, how the
/// choices combine, and that each list really narrows by them.
void main() {
  ArtistCard artist(
    int id,
    String name, {
    String kind = 'person',
    List<String> tags = const [],
    int roles = 0,
    int groups = 0,
    int members = 0,
    bool favourite = false,
  }) =>
      ArtistCard(
        id: id,
        name: name,
        kind: kind,
        trackCount: 1,
        albumCount: 0,
        tags: tags,
        roleCount: roles,
        groupCount: groups,
        memberCount: members,
        isFavorite: favourite,
      );

  final library = [
    artist(1, 'Aoi Yuki', roles: 3, tags: ['Seiyuu']),
    artist(2, 'sweet ARMS', kind: 'group', members: 4, tags: ['Anisong']),
    artist(3, '野水伊織', groups: 1, tags: ['seiyuu', 'Anisong']),
    artist(4, 'Kotori Itsuka', kind: 'character'),
    artist(5, 'Never Set', kind: 'unknown', favourite: true),
  ];
  final groups = artistFacets(library);
  List<int> pass(Set<String> chosen) => [
        for (final a in library)
          if (passesFacets(a, groups, chosen)) a.id,
      ];

  group('how choices combine', () {
    test('nothing chosen lets everything through', () {
      expect(pass(const {}), [1, 2, 3, 4, 5]);
    });

    test('two choices under one heading are either', () {
      expect(pass({'kind:group', 'kind:character'}), [2, 4]);
    });

    test('choices under different headings are both', () {
      expect(pass({'kind:person', 'tag:anisong'}), [3]);
    });

    test('an artist whose type was never set counts as a person', () {
      expect(pass({'kind:person'}), [1, 3, 5]);
    });

    test('roles, groups and members each find their own', () {
      expect(pass({'has:roles'}), [1]);
      expect(pass({'has:groups'}), [3]);
      expect(pass({'has:members'}), [2]);
    });

    test('tags match whatever their case, and are offered once', () {
      expect(pass({'tag:seiyuu'}), [1, 3]);
      final tags = groups.firstWhere((g) => g.title == 'Tags').facets;
      expect([for (final f in tags) f.label], ['Anisong', 'Seiyuu']);
    });

    test('a choice that means nothing any more is ignored, not obeyed', () {
      // A tag chosen, then deleted: hiding everything would be a list that
      // looks empty for no reason anybody can see.
      expect(pass({'tag:deleted'}), [1, 2, 3, 4, 5]);
      expect(liveFacetChoices(groups, {'tag:deleted', 'kind:group'}),
          {'kind:group'});
    });
  });

  group('decades', () {
    test('newest first, with the ones without a year last', () {
      final facets = decadeFacets<int?>([1987, 2021, null, 2024, 1999], (y) => y);
      expect([for (final f in facets) f.label],
          ['2020s', '1990s', '1980s', 'No year']);
      expect(facets.first.test(2024), isTrue);
      expect(facets.last.test(null), isTrue);
    });
  });

  group('the button and its panel', () {
    Future<Set<String>> openWith(
      WidgetTester tester,
      Set<String> chosen,
    ) async {
      var current = chosen;
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: StatefulBuilder(
            builder: (context, setState) => Align(
              alignment: Alignment.topRight,
              child: FacetFilterButton<ArtistCard>(
                items: library,
                groups: groups,
                chosen: current,
                onChanged: (value) => setState(() => current = value),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.byKey(const Key('facet-filter-button')));
      await tester.pumpAndSettle();
      return current;
    }

    testWidgets('lists each heading, and how many each choice would match',
        (tester) async {
      await openWith(tester, const {});

      expect(find.text('Type'), findsOneWidget);
      expect(find.text('Connections'), findsOneWidget);
      expect(find.text('Tags'), findsOneWidget);
      // Three people, Never Set among them; two tagged Anisong.
      expect(find.textContaining('People'), findsOneWidget);
      expect(
        find.byWidgetPredicate((w) =>
            w is Text &&
            w.textSpan != null &&
            w.textSpan!.toPlainText() == 'People  3'),
        findsOneWidget,
      );
      // Nobody is an orchestra, so it is not offered.
      expect(find.byKey(const Key('facet-kind:orchestra')), findsNothing);
    });

    testWidgets('a chip toggles its choice, and the button says how many',
        (tester) async {
      await openWith(tester, const {});

      await tester.tap(find.byKey(const Key('facet-kind:group')));
      await tester.pumpAndSettle();
      final chip =
          tester.widget<FilterChip>(find.byKey(const Key('facet-kind:group')));
      expect(chip.selected, isTrue);
      expect(find.text('1'), findsOneWidget); // the badge

      await tester.tap(find.byKey(const Key('facet-kind:group')));
      await tester.pumpAndSettle();
      expect(
        tester
            .widget<FilterChip>(find.byKey(const Key('facet-kind:group')))
            .selected,
        isFalse,
      );
    });

    testWidgets('Clear lets everything through again', (tester) async {
      await openWith(tester, {'kind:group', 'tag:anisong'});

      await tester.tap(find.text('Clear'));
      await tester.pumpAndSettle();
      for (final key in ['facet-kind:group', 'facet-tag:anisong']) {
        expect(tester.widget<FilterChip>(find.byKey(Key(key))).selected,
            isFalse);
      }
    });
  });

  group('the lists', () {
    test('artists narrow by the panel and the box together', () async {
      final container = ProviderContainer(overrides: [
        artistsProvider.overrideWith((ref) => Stream.value(library)),
      ]);
      addTearDown(container.dispose);
      container.listen(artistsShownProvider, (_, _) {});
      await container.read(artistsProvider.future);

      container
          .read(facetChoiceProvider(FacetView.artists).notifier)
          .set({'tag:anisong'});
      expect([for (final a in container.read(artistsShownProvider).shown) a.id],
          [2, 3]);

      container.read(artistFilterProvider.notifier).set('sweet');
      expect([for (final a in container.read(artistsShownProvider).shown) a.id],
          [2]);
    });

    test('albums narrow by type, and one song is a single, album or not',
        () async {
      AlbumCard album(int id, String kind, {int? year, int tracks = 10}) => AlbumCard(
            id: id,
            title: 'Album $id',
            artistName: 'Someone',
            artistId: null,
            trackCount: tracks,
            imagePath: null,
            kind: kind,
            releaseYear: year,
          );
      final container = ProviderContainer(overrides: [
        albumsProvider.overrideWith((ref) => Stream.value([
              album(1, 'album', year: 2019),
              album(2, 'soundtrack', year: 2021),
              album(-3, 'single', tracks: 1),
              album(4, 'unknown', tracks: 1),
            ])),
      ]);
      addTearDown(container.dispose);
      container.listen(albumsShownProvider, (_, _) {});
      await container.read(albumsProvider.future);

      final choice = container.read(facetChoiceProvider(FacetView.albums).notifier);
      choice.set({'kind:soundtrack', 'kind:single'});
      expect([for (final a in container.read(albumsShownProvider).shown) a.id],
          [2, -3, 4]);

      choice.set({'decade:2010s'});
      expect([for (final a in container.read(albumsShownProvider).shown) a.id],
          [1]);
    });
  });
}
