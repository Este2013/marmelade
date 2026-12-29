/// What somebody is writing to the project about.
enum IssueKind {
  bug('bug'),
  feature('enhancement');

  const IssueKind(this.label);

  /// GitHub's own label for it.
  final String label;
}

/// A report, and the GitHub page that already has it filled in.
///
/// The app cannot post an issue itself: that takes a key, and a key inside an
/// app anybody can download is a key anybody can use. So it opens GitHub's own
/// form instead, where the person sees everything once more and sends it as
/// themselves.
class IssueReport {
  const IssueReport({
    required this.kind,
    required this.title,
    required this.description,
    this.environment,
    this.log,
  });

  final IssueKind kind;
  final String title;
  final String description;

  /// The version and the device, or null when they stay out.
  final String? environment;

  /// The log excerpt, or null when it stays out.
  final String? log;

  bool get _hasLog => log != null && log!.trim().isNotEmpty;

  /// Everything, as Markdown.
  String get body => _body(_hasLog ? _fenced(log!.trim()) : null);

  /// The form, filled in as far as an address of [maxLength] characters holds.
  ///
  /// Too long an address opens nothing at all, so what does not fit is left
  /// out: the log first, with a note to paste it, and then the end of the
  /// description. [complete] is false when anything was, and the caller then
  /// has [body] to put on the clipboard.
  ({Uri uri, bool complete}) form(String repositoryUrl, {required int maxLength}) {
    Uri withBody(String text) => Uri.parse('$repositoryUrl/issues/new').replace(
      queryParameters: {'title': title.trim(), 'body': text, 'labels': kind.label},
    );
    bool fits(Uri uri) => uri.toString().length <= maxLength;

    final whole = withBody(body);
    if (fits(whole)) return (uri: whole, complete: true);

    const paste =
        '_The whole report is on the clipboard. Replace this text by pasting it._';
    // The description on its own, when that much fits.
    final short = withBody('${_body(null)}\n\n$paste');
    if (fits(short)) return (uri: short, complete: false);
    return (uri: withBody(paste), complete: false);
  }

  String _body(String? log) => [
    if (description.trim().isNotEmpty) description.trim(),
    if (environment != null) '**Marmelade and device**\n\n$environment',
    if (log != null) '**Log**\n\n$log',
  ].join('\n\n');

  /// A fence longer than any run of backticks inside it.
  static String _fenced(String text) {
    var fence = '```';
    while (text.contains(fence)) {
      fence += '`';
    }
    return '$fence\n$text\n$fence';
  }
}
