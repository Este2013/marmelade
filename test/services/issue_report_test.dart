import 'package:flutter_test/flutter_test.dart';
import 'package:marmelade/services/feedback/issue_report.dart';

void main() {
  const repository = 'https://github.com/a/b';

  IssueReport report({String? log, String description = 'It broke & fell'}) => IssueReport(
    kind: IssueKind.bug,
    title: ' No sound ',
    description: description,
    environment: 'Marmelade 1',
    log: log,
  );

  test('a short report goes into the address whole', () {
    final form = report(log: 'line').form(repository, maxLength: 2000);
    expect(form.complete, isTrue);
    expect(form.uri.path, '/a/b/issues/new');
    expect(form.uri.queryParameters['title'], 'No sound');
    expect(form.uri.queryParameters['labels'], 'bug');
    expect(form.uri.queryParameters['body'],
        'It broke & fell\n\n**Marmelade and device**\n\nMarmelade 1\n\n**Log**\n\n```\nline\n```');
  });

  test('a long log is left out, and the address stays short enough', () {
    final form = report(log: 'x' * 5000).form(repository, maxLength: 2000);
    expect(form.complete, isFalse);
    expect(form.uri.toString().length, lessThanOrEqualTo(2000));
    expect(form.uri.queryParameters['body'], contains('It broke & fell'));
    expect(form.uri.queryParameters['body'], contains('clipboard'));
  });

  test('so is a long description', () {
    final form = report(description: 'é' * 3000).form(repository, maxLength: 2000);
    expect(form.complete, isFalse);
    expect(form.uri.toString().length, lessThanOrEqualTo(2000));
  });

  test('what is left out is not mentioned', () {
    const bare = IssueReport(kind: IssueKind.feature, title: 'A', description: 'B');
    expect(bare.body, 'B');
  });

  test('backticks in the log do not end its block', () {
    expect(report(log: 'a ``` b').body, contains('````\na ``` b\n````'));
  });
}
