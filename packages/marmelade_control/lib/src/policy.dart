/// What the app lets clients do, tier by tier.
///
/// Set only in the app's Settings > Connections page. No route changes it, and
/// it is enforced by the app, never by a client -- a client only *reads* it
/// (from `GET /v1/info`) to explain a refusal before it happens.
enum PolicyTier {
  /// Transport and queue.
  playback,

  /// Notes, other names, links. Reserved: no edits exist yet.
  notesNamesLinks,

  /// Renaming, changing an artist's kind, changing credits. Reserved.
  renameKindCredits,

  /// Merging, splitting, deleting. Reserved, and never [TierPolicy.apply].
  mergeSplitDelete;

  /// Whether [TierPolicy.apply] may be chosen for this tier at all. The
  /// lossy, irreversible operations always go through review.
  bool get allowsApply => this != mergeSplitDelete;

  static PolicyTier? tryParse(String name) {
    for (final tier in values) {
      if (tier.name == name) return tier;
    }
    return null;
  }
}

/// One tier's setting.
enum TierPolicy {
  /// Refused with `policy_denied`.
  off,

  /// Becomes a proposal the person reviews in the app. Reserved.
  ask,

  /// Done straight away.
  apply;

  static TierPolicy? tryParse(String? name) {
    for (final policy in values) {
      if (policy.name == name) return policy;
    }
    return null;
  }
}
