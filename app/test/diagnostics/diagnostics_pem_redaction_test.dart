
import 'package:dsh_app/diagnostics/redact.dart';
import 'package:flutter_test/flutter_test.dart';


const _begin = '-----BEGIN OPENSSH PRIVATE KEY-----';
const _end = '-----END OPENSSH PRIVATE KEY-----';
const _body = ['SYNTHETIC-PRIVATE-MATERIAL-FIRST', 'SYNTHETIC-PRIVATE-MATERIAL-LAST'];
const _complete = [_begin, ..._body, _end];

void main() {
  test('a complete block in one string is masked with surrounding text retained', () {
    final text = redactDiagnostics(['before', ..._complete, 'after'].join('\n'));
    expect(text, 'before\n$_begin\n$redactionMark\n$_end\nafter');
    for (final secret in _body) {
      expect(text, isNot(contains(secret)));
    }
  });

  test('ordinary, empty, and blank log lines keep their existing contents', () {
    expect(redactLines(const []), isEmpty);
    expect(redactLines(const ['']), ['']);
    expect(redactLines(const ['before', '', 'token=synthetic-token', 'after']), [
      'before',
      '',
      'token=$redactionMark',
      'after',
    ]);
  });

  test('line-list masking retains the private-key context across body lines', () {
    final lines = redactLines(['before', ..._complete, 'after']);
    for (final secret in _body) {
      expect(lines.join('\n'), isNot(contains(secret)));
    }
    expect(lines, ['before', _begin, redactionMark, _end, 'after']);
  });

  test('an unterminated private-key block does not preserve its last secret line', () {
    final text = redactDiagnostics([_begin, ..._body].join('\n'));
    for (final secret in _body) {
      expect(text, isNot(contains(secret)));
    }
    expect(text, '$_begin\n$redactionMark');
  });

}
