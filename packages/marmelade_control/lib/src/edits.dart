import 'dto.dart' show ErrorDto;
import 'policy.dart';
import 'refs.dart';

// Edits: what a client sends to change the library, and what it gets back.
// Added in API revision 1.
//
// A client sends a *change*: one or more operations, applied together or not
// at all. Each operation is `{"op": "<name>", ...arguments}`; the names and
// their arguments are listed by `GET /v1/operations`, so a client never has to
// hard-code them. The app decides, from the policy tiers set in its own
// settings, whether the change is applied now, kept for the person to review,
// or refused.

Map<String, Object?> _compact(Map<String, Object?> json) =>
    {for (final e in json.entries) if (e.value != null) e.key: e.value};

/// Where a change is in its life.
enum ChangeStatus {
  /// Waiting for the person to approve or reject it in the app.
  pending,

  /// Done.
  applied,

  /// The person said no.
  rejected,

  /// It could not be done; nothing of it was applied. See `error`.
  failed,

  /// It was applied, then undone in the app.
  undone,

  /// The client took it back before it was decided.
  withdrawn;

  static ChangeStatus? tryParse(Object? name) {
    for (final status in values) {
      if (status.name == name) return status;
    }
    return null;
  }

  /// Whether nothing more will happen to it on its own.
  bool get isSettled => this != pending;
}

/// What one operation of a change does, or did.
final class OperationDetail {
  const OperationDetail({
    required this.op,
    required this.description,
    this.target,
    this.created,
    this.noop = false,
    this.before,
    this.after,
    this.picture,
  });

  /// The operation's name, e.g. `artist.addOtherName`.
  final String op;

  /// One sentence for a person: `Add "かめりあ" to Camellia's other names`.
  final String description;

  /// What it changes.
  final Ref? target;

  /// What it made, for an operation that creates something.
  final Ref? created;

  /// True when there was nothing to do -- the name was already there, the
  /// track already tagged. Undoing it then does nothing either.
  final bool noop;

  /// The relevant fields before and after, for a review screen to show the
  /// difference. Shapes depend on the operation.
  final Map<String, Object?>? before;
  final Map<String, Object?>? after;

  /// The picture an operation sets, as it will be stored: what a review
  /// screen shows before it is approved. Revision 2.
  final PictureDetail? picture;

  Map<String, Object?> toJson() => _compact({
        'op': op,
        'description': description,
        'target': target?.toJson(),
        'created': created?.toJson(),
        'noop': noop ? true : null,
        'before': before,
        'after': after,
        'picture': picture?.toJson(),
      });

  static OperationDetail fromJson(Map<String, Object?> json) => OperationDetail(
        op: '${json['op'] ?? ''}',
        description: '${json['description'] ?? ''}',
        target: Ref.tryParse(json['target']),
        created: Ref.tryParse(json['created']),
        noop: json['noop'] == true,
        before: json['before'] is Map
            ? Map<String, Object?>.from(json['before'] as Map)
            : null,
        after: json['after'] is Map
            ? Map<String, Object?>.from(json['after'] as Map)
            : null,
        picture: json['picture'] is Map
            ? PictureDetail.fromJson(Map<String, Object?>.from(json['picture'] as Map))
            : null,
      );
}

/// A picture an operation sets.
final class PictureDetail {
  const PictureDetail({
    required this.storedPath,
    required this.width,
    required this.height,
    this.shaping,
    this.from,
  });

  /// Where it is in the app's art store. The app's own business; a client
  /// shows nothing from it.
  final String storedPath;
  final int width;
  final int height;

  /// What was done to make it square: `asIs`, `cropped` or `padded`.
  final String? shaping;

  /// The address it was fetched from.
  final String? from;

  Map<String, Object?> toJson() => _compact({
        'storedPath': storedPath,
        'width': width,
        'height': height,
        'shaping': shaping,
        'from': from,
      });

  static PictureDetail fromJson(Map<String, Object?> json) => PictureDetail(
        storedPath: '${json['storedPath'] ?? ''}',
        width: json['width'] is int ? json['width'] as int : 0,
        height: json['height'] is int ? json['height'] as int : 0,
        shaping: json['shaping'] as String?,
        from: json['from'] as String?,
      );
}

/// A change: its operations, who asked, and where it stands.
final class ChangeDto {
  const ChangeDto({
    required this.id,
    required this.client,
    required this.status,
    required this.tier,
    required this.createdAt,
    required this.ops,
    this.summary,
    this.decidedAt,
    this.appliedAt,
    this.undoneAt,
    this.error,
  });

  /// 0 for a preview, which is never stored.
  final int id;
  final String client;
  final String? summary;
  final ChangeStatus status;

  /// The strictest tier among the operations: the one that decided whether
  /// it was applied, kept for review, or refused.
  final PolicyTier tier;
  final DateTime createdAt;
  final DateTime? decidedAt;
  final DateTime? appliedAt;
  final DateTime? undoneAt;
  final List<OperationDetail> ops;
  final String? error;

  Map<String, Object?> toJson() => _compact({
        'id': id,
        'client': client,
        'summary': summary,
        'status': status.name,
        'tier': tier.name,
        'createdAt': createdAt.toUtc().toIso8601String(),
        'decidedAt': decidedAt?.toUtc().toIso8601String(),
        'appliedAt': appliedAt?.toUtc().toIso8601String(),
        'undoneAt': undoneAt?.toUtc().toIso8601String(),
        'ops': [for (final op in ops) op.toJson()],
        'error': error,
      });

  static DateTime? _date(Object? text) =>
      text is String ? DateTime.tryParse(text) : null;

  static ChangeDto fromJson(Map<String, Object?> json) => ChangeDto(
        id: json['id'] as int? ?? 0,
        client: '${json['client'] ?? ''}',
        summary: json['summary'] as String?,
        status: ChangeStatus.tryParse(json['status']) ?? ChangeStatus.failed,
        tier: PolicyTier.tryParse('${json['tier']}') ??
            PolicyTier.renameKindCredits,
        createdAt: _date(json['createdAt']) ??
            DateTime.fromMillisecondsSinceEpoch(0, isUtc: true),
        decidedAt: _date(json['decidedAt']),
        appliedAt: _date(json['appliedAt']),
        undoneAt: _date(json['undoneAt']),
        ops: [
          for (final op in (json['ops'] as List?) ?? const [])
            if (op is Map) OperationDetail.fromJson(Map<String, Object?>.from(op)),
        ],
        error: json['error'] as String?,
      );
}

/// One entry of `GET /v1/operations`: an operation a client may send.
final class OperationInfo {
  const OperationInfo({
    required this.name,
    required this.tier,
    required this.title,
    required this.description,
    required this.arguments,
  });

  /// `artist.addOtherName`.
  final String name;

  /// The tier whose policy applies to it.
  final PolicyTier tier;

  /// A few words: "Add another name".
  final String title;

  /// What it does, for a person or a model deciding whether to use it.
  final String description;

  /// A JSON Schema object for its arguments (everything but `op`).
  final Map<String, Object?> arguments;

  Map<String, Object?> toJson() => {
        'name': name,
        'tier': tier.name,
        'title': title,
        'description': description,
        'arguments': arguments,
      };

  static OperationInfo? tryParse(Object? json) {
    if (json is! Map) return null;
    final tier = PolicyTier.tryParse('${json['tier']}');
    final arguments = json['arguments'];
    if (json['name'] is! String || tier == null || arguments is! Map) {
      return null;
    }
    return OperationInfo(
      name: json['name'] as String,
      tier: tier,
      title: '${json['title'] ?? json['name']}',
      description: '${json['description'] ?? ''}',
      arguments: Map<String, Object?>.from(arguments),
    );
  }
}

/// The body of `POST /v1/changes`.
final class ChangeRequest {
  const ChangeRequest({required this.ops, this.summary, this.preview = false});

  /// Each `{"op": name, ...arguments}`, in the order they are to happen.
  final List<Map<String, Object?>> ops;

  /// The client's own one line about the change, shown to the person when
  /// they review it.
  final String? summary;

  /// Check and describe it without doing anything or recording it.
  final bool preview;

  /// The most operations one change may hold.
  static const maxOps = 200;

  Map<String, Object?> toJson() => _compact({
        'summary': summary,
        'ops': ops,
        'preview': preview ? true : null,
      });

  /// Reads a request, or throws a [FormatException] saying what is wrong.
  static ChangeRequest parse(Object? json) {
    if (json is! Map) throw const FormatException('The body must be a JSON object.');
    final ops = json['ops'];
    if (ops is! List || ops.isEmpty) {
      throw const FormatException('ops must be a non-empty list of operations.');
    }
    if (ops.length > maxOps) {
      throw FormatException('A change holds at most $maxOps operations.');
    }
    final parsed = <Map<String, Object?>>[];
    for (var i = 0; i < ops.length; i++) {
      final op = ops[i];
      if (op is! Map || op['op'] is! String) {
        throw FormatException('ops[$i] must be an object with an "op" name.');
      }
      parsed.add(Map<String, Object?>.from(op));
    }
    final summary = json['summary'];
    final preview = json['preview'];
    return ChangeRequest(
      ops: parsed,
      summary: summary is String && summary.trim().isNotEmpty
          ? summary.trim()
          : null,
      preview: preview == true,
    );
  }
}

/// What a 400 for a change looks like inside [ErrorDto.details]: one entry
/// per operation that was wrong, by index.
///
/// `{"ops": [{"index": 1, "op": "artist.addOtherName", "message": "..."}]}`
typedef OperationProblem = ({int index, String op, String message});

Map<String, Object?> operationProblemsJson(List<OperationProblem> problems) => {
      'ops': [
        for (final p in problems)
          {'index': p.index, 'op': p.op, 'message': p.message},
      ],
    };
