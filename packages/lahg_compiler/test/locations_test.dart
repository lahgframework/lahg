// Source locations of compile and render errors: every tool that shows an
// error (CLI, overlay, editor) relies on these being real positions.
// Run with: dart run test/locations_test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;
late Directory _dir;

Future<void> main() async {
  _dir = Directory.systemTemp.createTempSync('lahg_locations');
  try {
    _parseErrors();
    _renderErrors();
    await _asyncErrors();
    _imports();
    _nameSpans();
    _routes();
  } finally {
    _dir.deleteSync(recursive: true);
  }
  stdout.writeln('\n$_checks checks, $_failures failed');
  if (_failures > 0) exitCode = 1;
}

void _parseErrors() {
  _at('a parse error', 'function P() {\n  return <p>{1 +}</p>;\n}', 2, 17);
  _at(
    'an unterminated string is reported where it starts',
    'const a = 1;\nconst b = "oops;\nconst c = 2;\n',
    2,
    11,
    code: LahgErrorCodes.unterminatedString,
  );
  _at(
    'a parse error inside a template interpolation',
    'function P() {\n  return <p>{`a \${1 +} b`}</p>;\n}\nexport default P;',
    2,
    22,
  );
  _at(
    'with escapes, the template itself is reported',
    'function P() {\n  return <p>{`\\n \${1 +} b`}</p>;\n}\nexport default P;',
    2,
    14,
  );
}

void _renderErrors() {
  String page(String body) => 'function P() {\n$body\n}\nexport default P;\n';

  _at(
    'an undefined variable',
    page('  return <p>{missing}</p>;'),
    2,
    14,
    code: LahgErrorCodes.undefinedVariable,
  );
  _at(
    'an undefined variable in an interpolation',
    page('  return <p>{`a \${missing}`}</p>;'),
    2,
    19,
  );
  _at(
    'an undefined component',
    page('  return <div>\n    <Card/>\n  </div>;'),
    3,
    6,
  );
  _at('an attribute value', page('  return <a href={nope}>x</a>;'), 2, 19);
  _at(
    'a call of a non-function',
    page('  const a = 1;\n  return <p>{a()}</p>;'),
    3,
    14,
  );
  _at('a throw statement', page("  throw 'no';"), 2, 3);
  _at(
    'the deepest place wins',
    'const inner = () => boom;\n'
        'function P() {\n  return <p>{inner()}</p>;\n}\nexport default P;',
    1,
    21,
  );

  final caught = LahgCompiler(root: _dir.path).compileDocument(
    page('  try { nope; } catch (e) { return <p>{e}</p>; }'),
    filename: 'caught.lah',
  );
  _expect('a caught error is still a value', caught.success, true);
}

Future<void> _asyncErrors() async {
  _write(
    'late.lah',
    'function P({ value }) {\n  return <p>{value()}</p>;\n}\nexport default P;',
  );
  final runtime = LahgRuntime(root: _dir);
  Future<Object?> fail() async => throw StateError('query failed');
  try {
    await runtime.renderModuleResultAsync(
      'late.lah',
      props: {'value': (List<Object?> _) => fail()},
    );
    _expect('a failing Future fails the render', false, true);
  } on StateError catch (error) {
    final diagnostic = diagnosticOf(error)!;
    _expect(
      'a Dart error keeps its type and gets a place',
      '${diagnostic.code} ${diagnostic.line}:${diagnostic.column}',
      'LAHG1017 2:14',
    );
    _expect('its file', diagnostic.file, _path('late.lah'));
  }
  _expect(
    'an unrelated error has no place',
    diagnosticOf(StateError('x')),
    null,
  );

  try {
    LahgCompiler(root: _dir.path).compile(
      '<p>{f()}</p>',
      globals: {'f': (List<Object?> _) => throw const FormatException('mine')},
    );
    _expect('a Dart exception reaches the caller', false, true);
  } on FormatException catch (error) {
    _expect('a Dart exception reaches the caller', error.message, 'mine');
  }
}

void _imports() {
  _write('card.jsx', 'export function Card() {\n  return <b>{oops}</b>;\n}');
  _write('broken.jsx', 'export function Card() {\n  return <b>;\n}');
  _write(
    'page.lah',
    "import { Card } from './card.jsx';\nfunction P() {\n  return <Card/>;\n}\nexport default P;",
  );
  _write(
    'page2.lah',
    "\nimport { Card } from './broken.jsx';\nexport default Card;",
  );
  _write(
    'page3.lah',
    "\nimport { Nope } from './card.jsx';\nexport default Nope;",
  );
  _write('page4.lah', "\n\nimport X from './gone.jsx';\nexport default X;");
  final compiler = LahgCompiler(root: _dir.path);
  String describe(String page) {
    final d = compiler.compilePage(File('${_dir.path}/$page')).errors.single;
    return '${d.file!.split('/').last}:${d.line}:${d.column} ${d.code}';
  }

  _expect(
    'a render error names the imported module',
    describe('page.lah'),
    'card.jsx:2:14 LAHG1009',
  );
  _expect(
    'a parse error names the imported module',
    describe('page2.lah').startsWith('broken.jsx:3:'),
    true,
  );
  _expect(
    'a missing export names the import',
    describe('page3.lah'),
    'page3.lah:2:1 LAHG1015',
  );
  _expect(
    'a missing module names the import',
    describe('page4.lah'),
    'page4.lah:3:1 LAHG1014',
  );
}

void _nameSpans() {
  const source =
      "import A, { B as C } from './x.jsx';\n"
      'const { d, e: f = 1 } = A;\n'
      'function g(h, { i }) { return <A.Z/>; }\n'
      'const j = (k) => k;\n';
  String text(SourceSpan? span) =>
      source.substring(span!.start.offset, span.end.offset);
  final [import, destructured, function, arrow] = Parser(
    source,
    file: 'm.jsx',
  ).parseProgram();
  import as ImportStatement;
  _expect('import default', text(import.defaultNameSpan), 'A');
  _expect('import named', text(import.namedSpans['C']), 'B as C');
  _expect('import source', text(import.sourceSpan), "'./x.jsx'");
  _expect('spans carry the file', import.span!.file, 'm.jsx');
  _expect(
    'bindings',
    [
      for (final b in (destructured as VariableDeclaration).pattern!)
        text(b.span),
    ].join(','),
    'd,f',
  );
  function as FunctionDeclaration;
  _expect('function name', text(function.nameSpan), 'g');
  _expect('params', function.params.map((p) => text(p.span)).join(','), 'h,i');
  final tag =
      ((function.body.single as ReturnStatement).expression! as JsxExpression)
              .element
          as JsxElementNode;
  _expect('tag name', text(tag.nameSpan), 'A.Z');
  arrow as VariableDeclaration;
  _expect('variable name', text(arrow.nameSpan), 'j');
  _expect(
    'arrow param',
    text((arrow.initializer as ArrowFunctionExpression).params.single.span),
    'k',
  );
}

void _routes() {
  try {
    ModuleMetadata.parse('\nexport const route = 1 + 1;', file: 'p.lah');
    _expect('an invalid route is refused', false, true);
  } on LahgException catch (error) {
    final d = diagnosticOf(error)!;
    _expect(
      'an invalid route has a place',
      '${d.file}:${d.line}:${d.column}',
      'p.lah:2:22',
    );
  }
}

/// Compiles [source] and checks where its only error is reported.
void _at(String name, String source, int line, int column, {String? code}) {
  final result = LahgCompiler(root: _dir.path)
      .compileDocument(source, filename: 'page.lah');
  final d = result.errors.single;
  _expect(name, '${d.file}:${d.line}:${d.column}', 'page.lah:$line:$column');
  if (code != null) _expect('$name: code', d.code, code);
}

void _write(String name, String source) =>
    File('${_dir.path}/$name').writeAsStringSync(source);

String _path(String name) =>
    LahgRuntime.normalizePath('${_dir.absolute.path}/$name');

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  if (actual == expected) {
    stdout.writeln('  ok   $name');
  } else {
    _failures++;
    stdout.writeln(
      '  FAIL $name\n       expected: $expected\n       actual:   $actual',
    );
  }
}
