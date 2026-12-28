import 'package:marmelade_control/marmelade_control.dart';

import 'operation.dart';
import 'ops_deletes.dart';
import 'ops_identity.dart';
import 'ops_merges.dart';
import 'ops_pictures.dart';
import 'ops_names.dart';
import 'ops_notes.dart';
import 'ops_maps.dart';
import 'ops_parts.dart';
import 'ops_versions.dart';
import 'ops_playlists.dart';
import '../../../core/experimental.dart';
import 'ops_tags.dart';

/// Every operation the app knows, by name.
class OperationRegistry {
  OperationRegistry(Iterable<Operation> operations)
      : _byName = {for (final op in operations) op.name: op};

  /// The app's full set.
  factory OperationRegistry.standard() => OperationRegistry([
        ...playlistOperations,
        ...tagOperations,
        ...nameOperations,
        ...noteOperations,
        ...identityOperations,
        ...deleteOperations,
        ...mergeOperations,
        ...pictureOperations,
        ...partOperations,
        ...mapOperations,
        ...versionOperations,
      ]);

  final Map<String, Operation> _byName;

  static final _experimental = {
    for (final op in [...partOperations, ...mapOperations, ...versionOperations])
      op.name,
    'track.setSubjects',
  };

  /// Whether a client may send [op]: not the undo-only steps, and not the
  /// franchise work a released build does not show. Both can still run as part
  /// of undoing something.
  bool offers(Operation op) =>
      !op.internal &&
      (experimentalFranchises || !_experimental.contains(op.name));

  Operation? operator [](String name) => _byName[name];

  /// Every operation, internal ones included.
  Iterable<Operation> get all => _byName.values;

  /// What a client may send (see [offers]),
  /// grouped by tier, then by name.
  List<OperationInfo> get catalogue {
    final listed = [for (final op in _byName.values) if (offers(op)) op]
      ..sort((a, b) {
        final byTier = a.tier.index.compareTo(b.tier.index);
        return byTier != 0 ? byTier : a.name.compareTo(b.name);
      });
    return [for (final op in listed) op.info];
  }
}
