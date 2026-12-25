library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_cli/src/development/overlay_page.dart';
import 'package:lahg_cli/src/diagnostics/dart_errors.dart';
import 'package:lahg_cli/src/diagnostics/problem.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late Directory folder;
  setUp(() => folder = temporaryFolder());

  String display(String path) =>
      p.relative(path, from: folder.path).replaceAll(r'\', '/');

  test('compiler output becomes problems, with their source', () {
    writeFiles(folder, {
      'lib/app.dart': 'one\ntwo\nfinal x = nothing;\nfour\nfive\nsix\n',
    });
    final file = p.toUri('${folder.path}/lib/app.dart');
    final problems = dartProblems(
      'Running build hooks...\n'
      "lib/app.dart:3:11: Error: Undefined name 'nothing'.\n"
      'final x = nothing;\n'
      '          ^^^^^^^\n'
      '$file:1:1: Error: First.\n'
      ' - more about it.\n'
      'Try this.\n'
      'one\n'
      '^\n'
      'package:app/app.dart:2:1: Error: Second.\n'
      'package:other/x.dart:9:1: Error: Elsewhere.\n',
      directory: folder.path,
      display: display,
      packageDirectory: (name) => name == 'app' ? folder.path : null,
    );
    expect(problems.map((problem) => problem.location), [
      'lib/app.dart:3:11',
      'lib/app.dart:1:1',
      'lib/app.dart:2:1',
      'package:other/x.dart:9:1',
    ]);
    expect(problems.first.message, "Undefined name 'nothing'.");
    expect(problems.first.excerpt.map((line) => line.$1), [1, 2, 3, 4, 5]);
    expect(problems.last.excerpt, isEmpty);
    expect(dartProblems('fine', directory: '.', display: display), isEmpty);
  });

  test('a failure is placed in the code of the project, or nowhere', () {
    writeFiles(folder, {'lib/app.dart': 'one\ntwo\n'});
    final trace =
        '#0      List.[] (dart:core-patch/growable_array.dart:264:36)\n'
        '#1      f (package:app/app.dart:2:3)\n'
        '#2      main (${p.toUri('${folder.path}/.dart_tool/lahg/dev.dart')}:1:1)';
    Problem at(String trace) => runtimeProblem(
      'boom',
      trace,
      directory: folder.path,
      display: display,
      packageDirectory: (name) => name == 'app' ? folder.path : null,
    );
    expect(at(trace).location, 'lib/app.dart:2:3');
    expect(at(trace.split('\n').last).location, isNull);
  });

  test('a problem survives the way to the browser', () {
    const problem = Problem(
      kind: ProblemKind.parser,
      message: 'm',
      code: 'LAHG1',
      file: 'a.lah',
      line: 2,
      column: 3,
      length: 4,
      excerpt: [(1, 'x'), (2, '\tabcdefgh')],
      suggestion: 's',
    );
    expect(
      Problem.fromJson(
        jsonDecode(jsonEncode(problem.toJson())) as Map<String, Object?>,
      ),
      problem,
    );
    expect(
      problem.describe(),
      'Parser error LAHG1: m\n  at a.lah:2:3\n    1 | x\n  > 2 | \tabcdefgh\n'
      '      | \t ^^^^\n  Hint: s',
    );
  });

  test('nothing in the error page is taken for markup', () {
    const evil = '<img src=x onerror=alert(1)>';
    final page = overlayPage(const [
      Problem(
        kind: ProblemKind.runtime,
        message: evil,
        code: evil,
        file: evil,
        line: 1,
        excerpt: [(1, evil), (2, evil)],
        suggestion: evil,
      ),
    ]);
    expect(page, isNot(contains('<img')));
    expect('&lt;img'.allMatches(page), hasLength(6));
  });

  test('warnings and errors go to stderr, by level', () {
    final (out, err) = (<String>[], <String>[]);
    Logger logger(LogLevel level) =>
        Logger(level: level, out: out.add, err: err.add, color: false);
    logger(LogLevel.info)
      ..debug('d')
      ..info('i')
      ..warn('w\nmore')
      ..error('e')
      ..write('text');
    expect(out, ['INFO  i', 'text']);
    expect(err, ['WARN  w', '      more', 'ERROR e']);
    out.clear();
    logger(LogLevel.debug).debug('d');
    expect(out, ['DEBUG d']);
  });
}
