import 'dart:io';

import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';

import '../../data/nearby/shared_catalog.dart';
import '../../domain/text/normalize.dart';
import '../../l10n/tr.dart';
import '../../services/nearby/nearby_service.dart';

/// The artists and albums two people both have, with what the other one says
/// about them. What is new is ticked, what would replace something is not.
class NearbyCommonView extends StatefulWidget {
  const NearbyCommonView({super.key, required this.session, required this.onTake});

  final NearbySession session;
  final void Function(Map<SharedEntry, Set<SharedField>> picked) onTake;

  @override
  State<NearbyCommonView> createState() => _NearbyCommonViewState();
}

class _NearbyCommonViewState extends State<NearbyCommonView> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final _search = TextEditingController();
  final _open = <String>{};
  final _pictures = <String, Future<Uint8List?>>{};
  final _ours = <String, Future<File?>>{};
  late List<SharedEntry> _entries;

  /// By [SharedEntry.key].
  final _picked = <String, Set<SharedField>>{};

  @override
  void initState() {
    super.initState();
    _load();
  }

  @override
  void didUpdateWidget(NearbyCommonView old) {
    super.didUpdateWidget(old);
    if (!identical(_entries, widget.session.inCommon)) _load();
  }

  @override
  void dispose() {
    _search.dispose();
    super.dispose();
  }

  void _load() {
    final seen = {..._picked.keys};
    _entries = widget.session.inCommon;
    final before = {..._picked};
    _picked.clear();
    for (final entry in _entries) {
      final fields = {for (final d in entry.differences) d.field};
      _picked[entry.key] = seen.contains(entry.key)
          // What was left unticked stays so.
          ? before[entry.key]!.intersection(fields)
          : {
              for (final d in entry.differences)
                if (!d.replaces) d.field,
            };
    }
  }

  bool? _ticked(SharedEntry entry) {
    final count = _picked[entry.key]!.length;
    return count == 0 ? false : (count == entry.differences.length ? true : null);
  }

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final name = widget.session.device.name;
    if (_entries.isEmpty) {
      return Center(
        child: Padding(
          padding: const EdgeInsets.all(24),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              const Icon(Icons.check_circle_outline, size: 40),
              const SizedBox(height: 16),
              Text(tr('{0} knows nothing more about the artists and albums you both have.', [name]), textAlign: TextAlign.center),
            ],
          ),
        ),
      );
    }
    final words = normalizeKey(_search.text);
    final shown = [
      for (final entry in _entries)
        if (words.isEmpty || normalizeKey('${entry.name} ${entry.by}').contains(words)) entry,
    ];
    final rows = <(SharedEntry, SharedDifference?)>[
      for (final entry in shown) ...[
        (entry, null),
        if (_open.contains(entry.key))
          for (final difference in entry.differences) (entry, difference),
      ],
    ];
    final artists = _entries.where((e) => !e.isAlbum && _picked[e.key]!.isNotEmpty).length;
    final albums = _entries.where((e) => e.isAlbum && _picked[e.key]!.isNotEmpty).length;

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
          child: TextField(
            controller: _search,
            onChanged: (_) => setState(() {}),
            decoration: InputDecoration(
              isDense: true,
              border: const OutlineInputBorder(),
              prefixIcon: const Icon(Icons.search),
              hintText: tr('Artist or album'),
            ),
          ),
        ),
        Container(
          alignment: AlignmentDirectional.centerStart,
          padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
          child: Text(
            tr('What you do not have yet is ticked. What would replace yours is not. Only this device changes.'),
            style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
          ),
        ),
        const Divider(height: 1),
        Expanded(
          child: ListView.builder(
            itemCount: rows.length,
            itemBuilder: (context, index) {
              final (entry, difference) = rows[index];
              return difference == null ? _entryRow(entry) : _differenceRow(entry, difference);
            },
          ),
        ),
        const Divider(height: 1),
        Padding(
          padding: const EdgeInsets.all(12),
          child: Row(
            children: [
              Expanded(
                child: Text(
                  artists + albums == 0
                      ? tr('Pick what to take.')
                      : [if (artists > 0) countOf(artists, 'artist'), if (albums > 0) countOf(albums, 'album')].join(' · '),
                ),
              ),
              FilledButton.icon(
                onPressed: artists + albums == 0
                    ? null
                    : () => widget.onTake({
                          for (final entry in _entries)
                            if (_picked[entry.key]!.isNotEmpty) entry: {..._picked[entry.key]!},
                        }),
                icon: const Icon(Icons.download_outlined),
                label: Text(tr('Take')),
              ),
            ],
          ),
        ),
      ],
    );
  }

  Widget _entryRow(SharedEntry entry) {
    final isOpen = _open.contains(entry.key);
    final fresh = [for (final d in entry.differences) if (!d.replaces) sharedLabel(d, entry.kind)];
    final other = [for (final d in entry.differences) if (d.replaces) sharedLabel(d, entry.kind)];
    return ListTile(
      key: ValueKey(entry.key),
      contentPadding: const EdgeInsets.only(left: 16, right: 8),
      leading: Checkbox(
        tristate: true,
        value: _ticked(entry),
        onChanged: (_) => setState(() {
          _picked[entry.key] = _ticked(entry) == true ? {} : {for (final d in entry.differences) d.field};
        }),
      ),
      title: Text(
        entry.by.isEmpty ? entry.name : '${entry.name} · ${entry.by}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
      ),
      subtitle: Text(
        [
          if (fresh.isNotEmpty) tr('New: {0}', [fresh.join(', ')]),
          if (other.isNotEmpty) tr('Different: {0}', [other.join(', ')]),
        ].join(' · '),
        maxLines: 2,
        overflow: TextOverflow.ellipsis,
      ),
      trailing: Icon(isOpen ? Icons.expand_less : Icons.expand_more),
      onTap: () => setState(() => isOpen ? _open.remove(entry.key) : _open.add(entry.key)),
    );
  }

  Widget _differenceRow(SharedEntry entry, SharedDifference difference) {
    final field = difference.field;
    final picked = _picked[entry.key]!;
    return CheckboxListTile(
      key: ValueKey('${entry.key} ${field.name}'),
      contentPadding: const EdgeInsets.only(left: 40, right: 16),
      dense: true,
      controlAffinity: ListTileControlAffinity.leading,
      value: picked.contains(field),
      onChanged: (on) => setState(() => on == true ? picked.add(field) : picked.remove(field)),
      title: Text(sharedLabel(difference, entry.kind)),
      subtitle: field == SharedField.picture
          ? _compare(difference)
          : Text(
              [
                if (difference.ours case final ours?) tr('Yours: {0}', [sharedValue(field, ours)]),
                difference.replaces
                    ? tr('Theirs: {0}', [sharedValue(field, difference.theirs)])
                    : sharedValue(field, difference.theirs),
              ].join('\n'),
              maxLines: 6,
              overflow: TextOverflow.ellipsis,
            ),
    );
  }

  /// Both pictures, since a name says nothing about which is the right one.
  Widget _compare(SharedDifference difference) {
    Widget framed(String label, Widget? picture) => Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text(label),
            const SizedBox(height: 4),
            ClipRRect(
              borderRadius: BorderRadius.circular(8),
              child: SizedBox.square(dimension: 96, child: picture ?? const ColoredBox(color: Colors.black12)),
            ),
          ],
        );
    Widget broken(BuildContext context, Object error, StackTrace? stack) => const Icon(Icons.broken_image_outlined);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Wrap(
        spacing: 16,
        children: [
          if (difference.ours case final ours?)
            FutureBuilder(
              future: _ours.putIfAbsent(ours, () => widget.session.ourPicture(ours)),
              builder: (context, file) => framed(
                tr('Yours'),
                file.data == null
                    ? null
                    : Image.file(file.data!, fit: BoxFit.cover, cacheWidth: 288, errorBuilder: broken),
              ),
            ),
          FutureBuilder(
            future: _pictures.putIfAbsent(
              difference.theirs,
              // Only a look at it. Without one there is still the rest.
              () => widget.session.theirPicture(difference.theirs).catchError((Object _) => null),
            ),
            builder: (context, bytes) => framed(
              tr('Theirs'),
              bytes.data == null
                  ? null
                  : Image.memory(bytes.data!, fit: BoxFit.cover, cacheWidth: 288, errorBuilder: broken),
            ),
          ),
        ],
      ),
    );
  }
}

/// What a difference is about.
String sharedLabel(SharedDifference difference, SharedKind kind) => switch (difference.field) {
      SharedField.picture => kind == SharedKind.artist ? tr('Picture') : tr('Cover'),
      SharedField.title => tr('Title'),
      SharedField.artists => tr('Artists'),
      SharedField.album => tr('Album'),
      SharedField.number => tr('Track number'),
      SharedField.lyrics => tr('Lyrics'),
      SharedField.notes => tr('Notes'),
      SharedField.year => tr('Year'),
      SharedField.kind => tr('Kind'),
      SharedField.description => tr('Description'),
      SharedField.names => countOf(difference.count, 'other name'),
      SharedField.links => countOf(difference.count, 'link'),
      SharedField.tags => countOf(difference.count, 'tag'),
      SharedField.franchise => tr('Franchise'),
    };

/// A value of it, in words.
String sharedValue(SharedField field, String value) => field != SharedField.kind
    ? value
    : switch (value) {
        'person' => tr('Person'),
        'group' => tr('Group'),
        'orchestra' => tr('Orchestra'),
        'character' => tr('Character'),
        'album' => tr('Album'),
        'ep' => 'EP',
        'single' => tr('Single'),
        'compilation' => tr('Compilation'),
        'soundtrack' => tr('Soundtrack'),
        'live' => tr('Live'),
        'remixAlbum' => tr('Remix album'),
        'demo' => tr('Demo'),
        'mixtape' => tr('Mixtape'),
        _ => value,
      };
