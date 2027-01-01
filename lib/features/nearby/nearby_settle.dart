import 'dart:io';

import 'package:flutter/foundation.dart' show Uint8List;
import 'package:flutter/material.dart';

import '../../data/nearby/shared_catalog.dart';
import '../../domain/text/normalize.dart';
import '../../l10n/tr.dart';
import '../../services/nearby/nearby_service.dart';
import 'nearby_common.dart';

/// Which side is right about what, as far as somebody said so.
class SettleChoices {
  /// By [SharedEntry.key]. True when this device is right.
  final _right = <String, Map<SharedField, bool>>{};

  int get count => _right.values.fold(0, (sum, fields) => sum + fields.length);

  bool? of(SharedEntry entry, SharedField field) => _right[entry.key]?[field];

  /// Null leaves it open again: each keeps its own.
  void set(SharedEntry entry, SharedField field, bool? oursIsRight) {
    final fields = _right.putIfAbsent(entry.key, () => {});
    oursIsRight == null ? fields.remove(field) : fields[field] = oursIsRight;
    if (fields.isEmpty) _right.remove(entry.key);
  }

  final _offered = <String>{};

  /// Picks what only one side says, once: there is nothing it would replace.
  /// [there] is whether the other device can be changed.
  void offer(List<SharedEntry> entries, {required bool there}) {
    for (final entry in entries) {
      for (final difference in entry.differences) {
        final side = difference.onlySide;
        if (side == null || (side && !there)) continue;
        if (_offered.add('${entry.key} ${difference.field.name} $side')) set(entry, difference.field, side);
      }
    }
  }

  /// After all of it was done.
  void clear() => _right.clear();

  /// Forgets what is no longer different.
  void keepOnly(List<SharedEntry> entries) {
    final open = {for (final e in entries) e.key: {for (final d in e.differences) d.field}};
    _right
      ..removeWhere((key, _) => !open.containsKey(key))
      ..forEach((key, fields) => fields.removeWhere((field, _) => !open[key]!.contains(field)))
      ..removeWhere((_, fields) => fields.isEmpty);
  }

  /// What changes here, and what changes there.
  (Map<SharedEntry, Set<SharedField>> theirs, Map<SharedEntry, Set<SharedField>> ours) split(List<SharedEntry> entries) {
    Map<SharedEntry, Set<SharedField>> where(bool ours) => {
          for (final entry in entries)
            if ({
              for (final MapEntry(:key, :value) in (_right[entry.key] ?? const <SharedField, bool>{}).entries)
                if (value == ours) key,
            }
                case final fields when fields.isNotEmpty)
              entry: fields,
        };
    return (where(false), where(true));
  }
}

/// What two devices of the same person say differently about the same songs,
/// albums and artists. A tap on a side says it is right, and the other one
/// changes with the next sync. Untouched, each keeps its own.
class NearbySettleView extends StatefulWidget {
  const NearbySettleView({
    super.key,
    required this.session,
    required this.choices,
    required this.search,
    required this.onChange,
    required this.header,
  });

  final NearbySession session;
  final SettleChoices choices;
  final TextEditingController search;
  final VoidCallback onChange;
  final Widget header;

  @override
  State<NearbySettleView> createState() => _NearbySettleViewState();
}

class _NearbySettleViewState extends State<NearbySettleView> with AutomaticKeepAliveClientMixin {
  @override
  bool get wantKeepAlive => true;

  final _theirs = <String, Future<Uint8List?>>{};
  final _ours = <String, Future<File?>>{};

  @override
  void initState() {
    super.initState();
    widget.search.addListener(_searched);
  }

  @override
  void dispose() {
    widget.search.removeListener(_searched);
    super.dispose();
  }

  void _searched() => setState(() {});

  @override
  Widget build(BuildContext context) {
    super.build(context);
    final theme = Theme.of(context);
    final session = widget.session;
    final name = session.device.name;
    final entries = session.conflicts;
    final words = normalizeKey(widget.search.text);
    final shown = [
      for (final entry in entries)
        if (words.isEmpty || normalizeKey('${entry.name} ${entry.by}').contains(words)) entry,
    ];

    void all(bool ours) {
      final lines = [
        for (final entry in shown)
          for (final d in entry.differences)
            if (d.onlySide != !ours) (entry, d.field),
      ];
      if (lines.isEmpty) return;
      final isAll = lines.every((l) => widget.choices.of(l.$1, l.$2) == ours);
      for (final (entry, field) in lines) {
        widget.choices.set(entry, field, isAll ? null : ours);
      }
      widget.onChange();
    }

    return Column(
      children: [
        Padding(
          padding: const EdgeInsets.fromLTRB(16, 12, 8, 8),
          child: Row(
            children: [
              if (entries.isNotEmpty)
                ConstrainedBox(
                  constraints: const BoxConstraints(maxWidth: 360),
                  child: TextField(
                    controller: widget.search,
                    decoration: InputDecoration(
                      isDense: true,
                      border: const OutlineInputBorder(),
                      prefixIcon: const Icon(Icons.search),
                      suffixIcon: widget.search.text.isEmpty
                          ? null
                          : IconButton(tooltip: tr('Clear'), onPressed: widget.search.clear, icon: const Icon(Icons.close)),
                      hintText: tr('Artist, album or song'),
                    ),
                  ),
                ),
              const Spacer(),
              widget.header,
            ],
          ),
        ),
        if (entries.isEmpty)
          Expanded(
            child: Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  const Icon(Icons.check_circle_outline, size: 40),
                  const SizedBox(height: 16),
                  Text(tr('The two devices agree on everything.')),
                ],
              ),
            ),
          )
        else ...[
          Container(
            alignment: AlignmentDirectional.centerStart,
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 8),
            child: Text(
              session.canSettleThere
                  ? tr('Pick the side that is right, and the other one changes with the next sync. What only one side has is picked already. What you leave open stays as it is on each.')
                  : tr('{0} has an older version of Marmelade, so only this device can change. Update it to pick this side too.', [name]),
              style: theme.textTheme.bodySmall?.copyWith(color: theme.colorScheme.onSurfaceVariant),
            ),
          ),
          Container(
            color: theme.colorScheme.surfaceContainerHighest,
            padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 8),
            child: _sides(
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: session.canSettleThere && shown.isNotEmpty ? () => all(true) : null,
                  child: Text(tr('All from this device'), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
              const SizedBox(),
              Align(
                alignment: AlignmentDirectional.centerStart,
                child: TextButton(
                  onPressed: shown.isEmpty ? null : () => all(false),
                  child: Text(tr('All from {0}', [name]), maxLines: 1, overflow: TextOverflow.ellipsis),
                ),
              ),
            ),
          ),
          Expanded(
            child: ListView.builder(
              padding: const EdgeInsets.only(bottom: 16),
              itemCount: shown.length,
              itemBuilder: (context, index) => _entry(theme, shown[index]),
            ),
          ),
        ],
      ],
    );
  }

  Widget _sides(Widget left, Widget middle, Widget right) => Row(
        children: [Expanded(child: left), SizedBox(width: 128, child: middle), Expanded(child: right)],
      );

  Widget _entry(ThemeData theme, SharedEntry entry) => Padding(
        key: ValueKey(entry.key),
        padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  switch (entry.kind) {
                    SharedKind.song => Icons.music_note_outlined,
                    SharedKind.album => Icons.album_outlined,
                    SharedKind.artist => Icons.person_outline,
                  },
                  size: 20,
                  color: theme.colorScheme.onSurfaceVariant,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    entry.by.isEmpty ? entry.name : '${entry.name} · ${entry.by}',
                    style: theme.textTheme.titleSmall,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ),
              ],
            ),
            const SizedBox(height: 8),
            for (final difference in entry.differences)
              Padding(
                padding: const EdgeInsets.only(bottom: 8),
                child: _difference(theme, entry, difference),
              ),
          ],
        ),
      );

  Widget _difference(ThemeData theme, SharedEntry entry, SharedDifference difference) {
    final field = difference.field;
    final right = widget.choices.of(entry, field);
    final nothing = Text(
      tr('Nothing yet'),
      style: theme.textTheme.bodyMedium?.copyWith(fontStyle: FontStyle.italic, color: theme.colorScheme.onSurfaceVariant),
    );
    final (ours, theirs) = field == SharedField.picture
        ? (
            difference.onlySide == false ? nothing : _picture(difference.ours!, isOurs: true),
            difference.onlySide == true ? nothing : _picture(difference.theirs, isOurs: false),
          )
        : switch (excerpts(sharedValue(field, difference.ours ?? ''), sharedValue(field, difference.theirs))) {
            (final a, final b) => (
                difference.onlySide == false ? nothing : Text(a, maxLines: 4, overflow: TextOverflow.ellipsis),
                difference.onlySide == true ? nothing : Text(b, maxLines: 4, overflow: TextOverflow.ellipsis),
              ),
          };
    void pick(bool isOurs) {
      // Nothing cannot be right. It leaves the other one as it is.
      if (difference.onlySide == !isOurs) {
        widget.choices.set(entry, field, null);
        return widget.onChange();
      }
      widget.choices.set(entry, field, right == isOurs ? null : isOurs);
      widget.onChange();
    }

    return _sides(
      _Side(
        key: ValueKey('${entry.key} ${field.name} ours'),
        isRight: right,
        isOurs: true,
        onTap: widget.session.canSettleThere ? () => pick(true) : null,
        child: ours,
      ),
      Column(
        children: [
          Text(sharedLabel(difference, entry.kind), style: theme.textTheme.labelMedium, textAlign: TextAlign.center),
          if (right != null) Icon(right ? Icons.arrow_forward : Icons.arrow_back, size: 20, color: theme.colorScheme.primary),
        ],
      ),
      _Side(
        key: ValueKey('${entry.key} ${field.name} theirs'),
        isRight: right,
        isOurs: false,
        onTap: () => pick(false),
        child: theirs,
      ),
    );
  }

  Widget _picture(String sha, {required bool isOurs}) {
    Widget broken(BuildContext context, Object error, StackTrace? stack) => const Icon(Icons.broken_image_outlined);
    Widget framed(Widget? picture) => Align(
          alignment: AlignmentDirectional.centerStart,
          child: ClipRRect(
            borderRadius: BorderRadius.circular(8),
            child: SizedBox.square(dimension: 96, child: picture ?? const ColoredBox(color: Colors.black12)),
          ),
        );
    return isOurs
        ? FutureBuilder(
            future: _ours.putIfAbsent(sha, () => widget.session.ourPicture(sha)),
            builder: (context, file) => framed(file.data == null
                ? null
                : Image.file(file.data!, fit: BoxFit.cover, cacheWidth: 288, errorBuilder: broken)),
          )
        : FutureBuilder(
            // Only a look at it. Without one there is still the rest.
            future: _theirs.putIfAbsent(sha, () => widget.session.theirPicture(sha).catchError((Object _) => null)),
            builder: (context, bytes) => framed(bytes.data == null
                ? null
                : Image.memory(bytes.data!, fit: BoxFit.cover, cacheWidth: 288, errorBuilder: broken)),
          );
  }
}

/// Two long texts from the line on where they part, so that what is shown of
/// them is what differs.
(String, String) excerpts(String a, String b) {
  final (ours, theirs) = (a.split('\n'), b.split('\n'));
  var same = 0;
  while (same < ours.length && same < theirs.length && ours[same].trimRight() == theirs[same].trimRight()) {
    same++;
  }
  if (same == 0) return (a, b);
  String from(List<String> lines) => ['…', ...lines.skip(same)].join('\n');
  return (from(ours), from(theirs));
}

class _Side extends StatelessWidget {
  const _Side({super.key, required this.isRight, required this.isOurs, required this.onTap, required this.child});

  /// Which side was picked, if one was: true is this device.
  final bool? isRight;
  final bool isOurs;
  final VoidCallback? onTap;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final colors = Theme.of(context).colorScheme;
    final isPicked = isRight == isOurs;
    return Semantics(
      button: true,
      selected: isPicked,
      child: Material(
        color: isPicked ? colors.primaryContainer : colors.surfaceContainerLow,
        shape: RoundedRectangleBorder(
          borderRadius: BorderRadius.circular(12),
          side: BorderSide(color: isPicked ? colors.primary : colors.outlineVariant),
        ),
        clipBehavior: Clip.antiAlias,
        child: InkWell(
          onTap: onTap,
          child: Container(
            width: double.infinity,
            padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 10),
            child: Opacity(opacity: isRight != null && !isPicked ? 0.5 : 1, child: child),
          ),
        ),
      ),
    );
  }
}
