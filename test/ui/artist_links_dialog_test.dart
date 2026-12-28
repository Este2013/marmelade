import 'dart:async';
import 'dart:io';

import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/app/providers.dart';
import 'package:marmelade/data/db/database.dart' show MarmeladeDatabase;
import 'package:marmelade/data/db/enums.dart';
import 'package:marmelade/data/indexer/search_indexer.dart';
import 'package:marmelade/data/repositories/edit_repository.dart';
import 'package:marmelade/features/edit/artist_links_dialog.dart';
import 'package:marmelade/features/edit/link_icon.dart';
import 'package:marmelade/features/edit/link_visuals.dart';
import 'package:marmelade/services/art/art_store.dart';

import '../data/artwork_test.dart' show fakePng;
import 'link_icon_button_test.dart' show FakeFavicons;

import '../support/phone_screen.dart';

/// A repository that keeps its links in memory rather than in the database.
///
/// A real drift stream cannot be watched from a widget test: cancelling one
/// schedules a cleanup timer the test binding's fake clock never drains (see
/// app_render_test.dart). This dialog is reactive by design -- a preset click
/// has to make a new row appear -- so the fake has to be reactive too, not
/// just a recorder.
class _RecordingEditRepository extends EditRepository {
  _RecordingEditRepository(MarmeladeDatabase db)
      : super(
          db: db,
          searchIndexer: SearchIndexer(db),
          artStore: ArtStore(Directory.systemTemp),
        );

  final links = <LinkRow>[];
  var _nextId = 1;
  final controller = StreamController<List<LinkRow>>.broadcast();

  void _emit() => controller.add(List.unmodifiable(links));

  @override
  Stream<List<LinkRow>> watchArtistLinks(int artistId) async* {
    yield List.unmodifiable(links);
    yield* controller.stream;
  }

  @override
  Future<int?> addArtistLink(
    int artistId,
    String url, {
    LinkKind kind = LinkKind.other,
    String? label,
  }) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return null;
    final id = _nextId++;
    links.add(LinkRow(id: id, url: trimmed, kind: kind, label: label));
    _emit();
    return id;
  }

  @override
  Future<void> updateArtistLink(
    int linkId, {
    required String url,
    required LinkKind kind,
    String? label,
  }) async {
    final trimmed = url.trim();
    if (trimmed.isEmpty) return;
    final index = links.indexWhere((l) => l.id == linkId);
    if (index == -1) return;
    links[index] = LinkRow(id: linkId, url: trimmed, kind: kind, label: label);
    _emit();
  }

  @override
  Future<void> removeArtistLink(int linkId) async {
    links.removeWhere((l) => l.id == linkId);
    _emit();
  }

  final reorders = <List<int>>[];

  @override
  Future<void> reorderArtistLinks(int artistId, List<int> linkIds) async {
    reorders.add(linkIds);
    final byId = {for (final link in links) link.id: link};
    links
      ..clear()
      ..addAll([for (final id in linkIds) byId[id]!]);
    _emit();
  }
}

/// Adding, editing and removing an artist's links from their own dialog.
///
/// The point of moving this out of the artist-editing form: there is no
/// "Kind" to pick by hand any more, and nothing here waits for a page-level
/// Save -- every action here writes as soon as it happens, like a tag does.
void main() {
  late MarmeladeDatabase db;
  late _RecordingEditRepository repository;
  late FakeFavicons favicons;

  setUp(() async {
    db = MarmeladeDatabase.memory();
    await db.customSelect('SELECT 1').get();
    repository = _RecordingEditRepository(db);
    favicons = FakeFavicons();
  });

  tearDown(() async {
    // Not awaited, for the reason given in the artist editor tests: a controller
    // that nothing listened to never completes its close, and a test that failed
    // before listening would hang the run instead of reporting the failure.
    unawaited(repository.controller.close());
    await db.close();
  });

  Future<void> pump(
    WidgetTester tester, {
    Size size = const Size(900, 800),
  }) async {
    await tester.binding.setSurfaceSize(size);
    addTearDown(() => tester.binding.setSurfaceSize(null));

    await tester.pumpWidget(
      ProviderScope(
        overrides: [
          databaseProvider.overrideWithValue(db),
          editRepositoryProvider.overrideWithValue(repository),
          faviconServiceProvider.overrideWithValue(favicons),
        ],
        child: MaterialApp(
          home: Scaffold(
            body: Center(
              child: Builder(
                builder: (context) => ElevatedButton(
                  onPressed: () => showDialog<void>(
                    context: context,
                    builder: (context) => const ArtistLinksDialog(
                      artistId: 1,
                      artistName: 'LukHash',
                    ),
                  ),
                  child: const Text('open'),
                ),
              ),
            ),
          ),
        ),
      ),
    );
    await tester.tap(find.text('open'));
    await tester.pumpAndSettle();
  }

  testWidgets('empty says so, and still offers the presets', (tester) async {
    await pump(tester);

    expect(find.textContaining('No links yet'), findsOneWidget);
    expect(find.text('Add from a site'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });

  testWidgets('a preset with a guessable pattern adds a real guess',
      (tester) async {
    await pump(tester);

    await tester.tap(find.byTooltip('Bandcamp'));
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(TextField, 'https://lukhash.bandcamp.com'),
      findsOneWidget,
    );
    expect(repository.links, hasLength(1));
    expect(repository.links.single.url, 'https://lukhash.bandcamp.com');
    expect(repository.links.single.kind, LinkKind.bandcamp);
  });

  testWidgets('Booth.pm follows the same subdomain shape as Bandcamp',
      (tester) async {
    await pump(tester);

    await tester.tap(find.byTooltip('Booth.pm'));
    await tester.pumpAndSettle();

    expect(
      find.widgetWithText(TextField, 'https://lukhash.booth.pm'),
      findsOneWidget,
    );
    expect(repository.links.single.kind, LinkKind.booth);
  });

  testWidgets('a preset with no guessable pattern still adds an editable row',
      (tester) async {
    await pump(tester);

    await tester.tap(find.byTooltip('Spotify'));
    await tester.pumpAndSettle();

    expect(find.widgetWithText(TextField, 'https://'), findsOneWidget);
    expect(repository.links.single.kind, LinkKind.spotify);
  });

  testWidgets('the new row is focused and its text selected, ready to type',
      (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Bandcamp'));
    await tester.pumpAndSettle();

    final field = tester.widget<TextField>(
      find.widgetWithText(TextField, 'https://lukhash.bandcamp.com'),
    );
    expect(field.focusNode?.hasFocus, isTrue);
    expect(
      field.controller?.selection,
      const TextSelection(
        baseOffset: 0,
        extentOffset: 'https://lukhash.bandcamp.com'.length,
      ),
    );
  });

  testWidgets('the + in the title adds a website, focused and ready to type',
      (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Add a website'));
    await tester.pumpAndSettle();

    expect(repository.links.single.kind, LinkKind.website);
    final field = tester.widget<TextField>(
      find.widgetWithText(TextField, 'https://'),
    );
    expect(field.focusNode?.hasFocus, isTrue);
    // The + is in the title, beside "Links", not among the site buttons.
    expect(
      tester.getCenter(find.byTooltip('Add a website')).dy,
      closeTo(tester.getCenter(find.text('Links')).dy, 4),
    );
  });

  testWidgets('editing the URL infers the kind live, and saves on blur',
      (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Add a website'));
    await tester.pumpAndSettle();
    expect(repository.links.single.kind, LinkKind.website);

    await tester.enterText(
      find.widgetWithText(TextField, 'https://'),
      'https://soundcloud.com/lukhash',
    );
    await tester.pump();
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(repository.links.single.url, 'https://soundcloud.com/lukhash');
    expect(repository.links.single.kind, LinkKind.soundcloud);
  });

  testWidgets('a label can be set alongside the URL', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Bandcamp'));
    await tester.pumpAndSettle();

    await tester.enterText(find.widgetWithText(TextField, ''), 'My music');
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(repository.links.single.label, 'My music');
  });

  testWidgets('removing a link deletes it immediately', (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Bandcamp'));
    await tester.pumpAndSettle();
    expect(repository.links, hasLength(1));

    await tester.tap(find.byTooltip('Remove'));
    await tester.pumpAndSettle();

    expect(repository.links, isEmpty);
    expect(find.textContaining('No links yet'), findsOneWidget);
  });

  testWidgets('clearing the field on blur does not blank the saved link',
      (tester) async {
    // A cleared field mid-edit is not a request to overwrite a real URL with
    // nothing -- only the remove button deletes a link.
    await pump(tester);
    await tester.tap(find.byTooltip('Bandcamp'));
    await tester.pumpAndSettle();

    await tester.enterText(
      find.widgetWithText(TextField, 'https://lukhash.bandcamp.com'),
      '',
    );
    await tester.tap(find.text('Done'));
    await tester.pumpAndSettle();

    expect(repository.links.single.url, 'https://lukhash.bandcamp.com');
  });

  testWidgets('every kind but Website is a site button; Website is the +',
      (tester) async {
    await pump(tester);

    for (final kind in LinkKind.values) {
      expect(
        find.byTooltip(linkKindLabel(kind)),
        kind == LinkKind.website ? findsNothing : findsOneWidget,
        reason: kind.name,
      );
    }
    expect(find.byTooltip('Add a website'), findsOneWidget);
  });

  test('the three preset groups hold every kind but Website, once', () {
    final grouped = [for (final group in linkPresetGroups) ...group];
    expect(grouped.toSet(), hasLength(grouped.length), reason: 'no repeats');
    expect(
      grouped.toSet(),
      LinkKind.values.toSet()..remove(LinkKind.website),
    );
  });

  testWidgets(
      'the music sites share the header line; social and the rest sit under '
      'them, a dot apart', (tester) async {
    await pump(tester);
    double y(LinkKind kind) =>
        tester.getCenter(find.byTooltip(linkKindLabel(kind))).dy;
    double x(LinkKind kind) =>
        tester.getCenter(find.byTooltip(linkKindLabel(kind))).dx;
    final [music, social, rest] = linkPresetGroups;

    final header = tester.getCenter(find.text('Add from a site')).dy;
    for (final kind in music) {
      expect(y(kind), closeTo(header, 4), reason: kind.name);
    }
    for (final kind in [...social, ...rest]) {
      expect(y(kind), greaterThan(header + 20), reason: kind.name);
      expect(y(kind), closeTo(y(social.first), 1), reason: kind.name);
    }

    final dot = tester.getCenter(find.byKey(const Key('link-preset-separator')));
    expect(dot.dy, closeTo(y(social.first), 1));
    expect(dot.dx, greaterThan(x(social.last)));
    expect(dot.dx, lessThan(x(rest.first)));
    // Both lines start in the same column, under the first music site.
    expect(
      tester.getTopLeft(find.byTooltip(linkKindLabel(social.first))).dx,
      tester.getTopLeft(find.byTooltip(linkKindLabel(music.first))).dx,
    );
    expect(tester.takeException(), isNull);
  });

  testWidgets("a link's icon sits inside its address field", (tester) async {
    await pump(tester);
    await tester.tap(find.byTooltip('Bandcamp'));
    await tester.pumpAndSettle();

    final field = find.widgetWithText(TextField, 'https://lukhash.bandcamp.com');
    final icon = find.descendant(of: field, matching: find.byType(LinkIcon));
    expect(icon, findsOneWidget);
    expect(tester.widget<LinkIcon>(icon).kind, LinkKind.bandcamp);
    // And the row leads with the drag handle instead.
    expect(
      tester.getCenter(find.byIcon(Icons.drag_indicator)).dx,
      lessThan(tester.getTopLeft(field).dx),
    );
  });

  testWidgets(
      "a saved website shows its favicon; an address mid-edit does not "
      'fetch', (tester) async {
    favicons = FakeFavicons({'https://lukhash.com': fakePng(32, 32)});
    repository.links.add(
      const LinkRow(id: 7, url: 'https://lukhash.com', kind: LinkKind.website),
    );
    repository._nextId = 8;
    await pump(tester);

    final field = find.byType(TextField).first;
    expect(
      find.descendant(of: field, matching: find.byType(Image)),
      findsOneWidget,
    );
    expect(favicons.asked, ['https://lukhash.com']);

    await tester.enterText(field, 'https://lukhash.net');
    await tester.pump();
    expect(find.descendant(of: field, matching: find.byIcon(Icons.public)),
        findsOneWidget);
    expect(favicons.asked, ['https://lukhash.com']);
  });

  testWidgets('dragging a row by its handle reorders the links',
      (tester) async {
    for (final (id, kind, url) in [
      (1, LinkKind.bandcamp, 'https://lukhash.bandcamp.com'),
      (2, LinkKind.spotify, 'https://open.spotify.com/artist/x'),
      (3, LinkKind.youtube, 'https://www.youtube.com/@lukhash'),
    ]) {
      repository.links.add(LinkRow(id: id, url: url, kind: kind));
    }
    repository._nextId = 4;
    await pump(tester);

    final handles = find.byIcon(Icons.drag_indicator);
    expect(handles, findsNWidgets(3));
    final rowHeight =
        tester.getCenter(handles.at(1)).dy - tester.getCenter(handles.at(0)).dy;

    // The last one to the top.
    final gesture = await tester.startGesture(tester.getCenter(handles.at(2)));
    await tester.pump(const Duration(milliseconds: 50));
    for (var i = 0; i < 10; i++) {
      await gesture.moveBy(Offset(0, -rowHeight * 2.5 / 10));
      await tester.pump(const Duration(milliseconds: 16));
    }
    await gesture.up();
    await tester.pumpAndSettle();

    expect(repository.reorders, [
      [3, 1, 2],
    ]);
    expect([for (final link in repository.links) link.id], [3, 1, 2]);
    final shown = [
      for (final field in tester.widgetList<TextField>(find.byType(TextField)))
        field.controller!.text,
    ].where((text) => text.startsWith('https://')).toList();
    expect(shown, [
      'https://www.youtube.com/@lukhash',
      'https://lukhash.bandcamp.com',
      'https://open.spotify.com/artist/x',
    ]);
    expect(tester.takeException(), isNull);
  });

  // Last in the file: see loadPhoneFonts.
  group('on a phone', () {
    setUpAll(loadPhoneFonts);

    testWidgets('a link has room for its address', (tester) async {
      await repository.addArtistLink(1, 'https://lukhash.bandcamp.com');
      usePhoneScreen(tester);
      await pump(tester, size: phoneSize);
      expect(tester.takeException(), isNull);
      expect(find.text('https://lukhash.bandcamp.com'), findsOneWidget);
    });
  });
}
