import '../../data/repositories/settings_repository.dart';
import 'issue_report.dart';

/// What somebody had written of a report when they left it.
///
/// Without the log: a new one is read when the report is opened again.
class ReportDraft {
  const ReportDraft({this.title = '', this.description = '', this.handedOver = false});

  final String title;
  final String description;

  /// It was opened on GitHub, or shared. Whether it was sent from there is not
  /// something the app hears about, so it is kept, and says so.
  final bool handedOver;

  bool get isEmpty => title.trim().isEmpty && description.trim().isEmpty;
}

/// Keeps one draft of each kind, until it is thrown away.
class ReportDrafts {
  const ReportDrafts(this._settings);

  final SettingsRepository _settings;

  static String _key(IssueKind kind) =>
      kind == IssueKind.bug ? SettingKeys.bugDraft : SettingKeys.featureDraft;

  Stream<ReportDraft> watch(IssueKind kind) =>
      _settings.watch<Map<String, dynamic>>(_key(kind), const {}).map(_read);

  Future<ReportDraft> load(IssueKind kind) async =>
      _read(await _settings.get<Map<String, dynamic>>(_key(kind), const {}));

  Future<void> save(IssueKind kind, ReportDraft draft) => draft.isEmpty
      ? discard(kind)
      : _settings.set(_key(kind), {
          'title': draft.title,
          'description': draft.description,
          'handedOver': draft.handedOver,
        });

  Future<void> discard(IssueKind kind) => _settings.remove(_key(kind));

  static ReportDraft _read(Map<String, dynamic> stored) => ReportDraft(
        title: stored['title']?.toString() ?? '',
        description: stored['description']?.toString() ?? '',
        handedOver: stored['handedOver'] == true,
      );
}
