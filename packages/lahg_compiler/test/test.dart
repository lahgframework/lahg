// Test harness for lahg_compiler: .lah page assembly, head hoisting,
// generated skeleton, composability and error reporting (no external
// dependencies). Engine tests live in engine.dart (this package), HTTP/routing tests in
// lahg_server.
// Run with: dart run test/test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;
late final String _fixtures;

Future<void> main() async {
  _fixtures = Directory('test/fixtures').path;

  _section('Page assembly');
  _assembly();

  _section('Head hoisting');
  _hoisting();

  _section('Composability');
  _composability();

  _section('Error reporting');
  _errors();

  _section('Structured and async rendering');
  await _structured();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ---------------------------------------------------------------------------
// Page assembly: a .lah module becomes a complete HTML document
// ---------------------------------------------------------------------------

void _assembly() {
  final compiler = _compiler();

  // CSS comments carry the absolute fixture path, so they are normalised
  // away before comparing against the golden document.
  final html = compiler
      .render(File('$_fixtures/home.lah'))
      .replaceAll(RegExp(r'^/\*.*\*/\r?\n', multiLine: true), '');

  const golden = '''
<!DOCTYPE html>
<html lang="id">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>Halaman Uji</title>
<meta name="description" content="fixture uji">
<style>
.box {
  color: red;
}
</style>
</head>
<body>
<div style="padding: 8px; color: #111827;"><h1>Halo 2</h1><ul><li>Satu</li><li>Dua</li></ul></div>
</body>
</html>
''';

  _expect('golden document (doctype, head, skeleton, body)', html, golden);

  final raw = compiler.render(File('$_fixtures/home.lah'));
  _expect('exactly one doctype', '<!DOCTYPE html>'.allMatches(raw).length, 1);
  _expect('exactly one html element', '<html '.allMatches(raw).length, 1);
  _expect('doctype comes first', raw.startsWith('<!DOCTYPE html>'), true);
  _expect(
    'document closes with </html>',
    raw.trimRight().endsWith('</html>'),
    true,
  );
  _expect('style tag injected into head', raw.contains('<style>'), true);
  _expect(
    'imported stylesheet registered',
    raw.contains('.box {\n  color: red;\n}'),
    true,
  );
  _expect(
    'style object rendered as inline css',
    raw.contains('style="padding: 8px; color: #111827;"'),
    true,
  );
  _expect(
    'expression evaluated at render time',
    raw.contains('<h1>Halo 2</h1>'),
    true,
  );
}

// ---------------------------------------------------------------------------
// Head hoisting: <title>/<meta>/<link> move out of the body
// ---------------------------------------------------------------------------

void _hoisting() {
  final compiler = _compiler();
  final html = compiler.render(File('$_fixtures/home.lah'));

  _expect(
    'component <title> hoisted into <head>',
    html.contains('<title>Halaman Uji</title>'),
    true,
  );
  _expect(
    'title not left in the body',
    _bodyOf(html).contains('<title>'),
    false,
  );
  _expect(
    'component <meta> hoisted into <head>',
    html.contains('<meta name="description" content="fixture uji">'),
    true,
  );
  _expect('meta not left in the body', _bodyOf(html).contains('<meta'), false);
  _expect(
    'charset emitted when the page has none',
    html.contains('<meta charset="UTF-8">'),
    true,
  );
  _expect(
    'viewport emitted when the page has none',
    html.contains(
      '<meta name="viewport" content="width=device-width, initial-scale=1.0">',
    ),
    true,
  );

  final nested = compiler.render(File('$_fixtures/nested/index.lah'));
  _expect(
    'title falls back to the folder name (index.lah)',
    nested.contains('<title>Nested</title>'),
    true,
  );
  _expect(
    'fallback title hoisted into head',
    _headOf(nested).contains('<title>Nested</title>'),
    true,
  );

  final detail = _compiler().render(File('$_fixtures/detail.lah'));
  _expect(
    'title taken from the component',
    detail.contains('<title>Detail</title>'),
    true,
  );
}

// ---------------------------------------------------------------------------
// Composability: importing a .lah gives the component, never a skeleton
// ---------------------------------------------------------------------------

void _composability() {
  final html = _compiler().render(File('$_fixtures/detail.lah'));

  _expect(
    'imported .lah renders as a plain component',
    html.contains('<section data-widget="yes">Widget isi</section>'),
    true,
  );
  _expect('no nested doctype', '<!DOCTYPE html>'.allMatches(html).length, 1);
  _expect('no nested <html> element', '<html '.allMatches(html).length, 1);
  _expect(
    'imported page renders without its own skeleton',
    _bodyOf(html).contains('<main><section'),
    true,
  );

  final widget = LahgRuntime(
    root: Directory(_fixtures),
    cacheModules: false,
  ).renderModule(File('$_fixtures/widget.lah').absolute.path);
  _expect(
    'widget is renderable on its own',
    widget,
    '<section data-widget="yes">Widget isi</section>',
  );
  _expect(
    'widget output is bare markup (no skeleton)',
    widget.contains('<!DOCTYPE'),
    false,
  );
}

// ---------------------------------------------------------------------------
// Error reporting: failures point at the .lah file
// ---------------------------------------------------------------------------

void _errors() {
  _expectThrows(
    'missing file is a LahgException',
    () => _compiler().render(File('$_fixtures/absent.lah')),
    isLahgException: true,
  );

  _expectThrows(
    'module without default export is a LahgException',
    () => _compiler().render(File('$_fixtures/noexport.lah')),
    isLahgException: true,
  );

  _expectThrows(
    'invalid JSX surfaces the parser error',
    () => _compiler().render(File('$_fixtures/broken.lah')),
    isLahgException: false,
  );

  final runtime = LahgRuntime(root: Directory(_fixtures), cacheModules: false);
  try {
    runtime.renderModule(File('$_fixtures/broken.lah').absolute.path);
    _expect('parser error carries a position', false, true);
  } on ParseException catch (error) {
    _expect(
      'parser error carries a position',
      error.line >= 1 &&
          error.column >= 1 &&
          error.toString().contains('${error.line}:${error.column}'),
      true,
    );
  } catch (error) {
    _expect(
      'parser error carries a position (got ${error.runtimeType})',
      false,
      true,
    );
  }
}

// ---------------------------------------------------------------------------
// Structured and async rendering: RenderResult, isolated CSS, warnings
// ---------------------------------------------------------------------------

Future<void> _structured() async {
  // Legacy render first: it fills the runtime's *shared* registry...
  final shared = _compiler();
  shared.render(File('$_fixtures/home.lah'));

  // ...which a structured render must not see.
  final isolated = shared.renderResult(File('$_fixtures/widget.lah'));
  _expect('structured render isolates its CSS', isolated.css, '');
  _expect(
    'structured render still assembles a document',
    isolated.html.startsWith('<!DOCTYPE html>'),
    true,
  );
  _expect(
    'structured render carries no island state',
    isolated.state,
    <String, Map<String, Object?>>{},
  );
  _expect(
    'structured render carries no warnings',
    isolated.warnings,
    <String>[],
  );

  final home = _compiler().renderResult(File('$_fixtures/home.lah'));
  _expect(
    'structured render collects its own stylesheet',
    home.css.contains('.box {'),
    true,
  );
  _expect(
    'the skeleton injects the isolated CSS',
    home.html.contains('<style>\n${home.css}\n</style>'),
    true,
  );

  final dir = Directory.systemTemp.createTempSync('lahg_compiler_');
  try {
    File('${dir.path}${Platform.pathSeparator}stateful.lah')
        .writeAsStringSync('''
function sum(all) {
  let total = 0;
  for (const one of all) total += one;
  return total;
}

function Page({ name }) {
  const [count, setCount] = useState(0);
  return (
    <div className={css`color: teal;`}>
      <h1>{name}</h1>
      <button onClick={() => setCount(count + 1)}>{count}</button>
      <button onClick={() => setCount(sum([count, 1]))}>{count}</button>
    </div>
  );
}

export default Page;
''');

    void write(String name, String text) =>
        File('${dir.path}/$name').writeAsStringSync(text);
    write('card.lah', '''
import './card.css';
export const size = 2;
const Card = ({ children }) => <b className="card">{children}</b>;
export default Card;
''');
    write('card.css', '.card { color: red; }');
    write('all.lah', '''
export { default as Card, size, size as width } from './card.lah';
export { Frame as default } from './frame.lah';
''');
    write(
      'frame.lah',
      'export const Frame = ({ children }) => <i>{children}</i>;',
    );
    write('same.lah', "export { default } from './passed.lah';");
    write('passed.lah', '''
import Frame, { Card, size, width } from './all.lah';
import { default as Again } from './card.lah';
export default () => <Frame><Card>{size + width}</Card><Again>x</Again></Frame>;
''');
    final passing = PageCompiler(runtime: LahgRuntime(root: dir.path));
    String passed() => passing.renderResult(File('${dir.path}/same.lah')).html;
    _expect(
      'names of another module are exported',
      passed().contains('<i><b class="card">4</b><b class="card">x</b></i>'),
      true,
    );
    _expect(
      'its styles come along',
      passed().contains('.card { color: red; }'),
      true,
    );
    write(
      'frame.lah',
      'export const Frame = ({ children }) => <u>{children}</u>;',
    );
    File('${dir.path}/frame.lah')
        .setLastModifiedSync(DateTime.now().add(const Duration(seconds: 5)));
    _expect('an edit reaches through it', passed().contains('<u><b'), true);
    for (final (text, message) in [
      ("export { nope } from './card.lah';", 'has no export "nope"'),
      ("export { default as F } from './frame.lah';", 'has no default export'),
      ("export { default } from './frame.lah';", 'has no default export'),
    ]) {
      write('wrong.lah', text);
      Object? failure;
      try {
        LahgRuntime(root: dir.path).loadModule('${dir.path}/wrong.lah');
      } on LahgException catch (error) {
        failure = error.message;
      }
      _expect(text, '$failure'.contains(message), true);
    }

    final warnings = <String>[];
    final compiler = PageCompiler(
      runtime: LahgRuntime(root: dir.path),
      lang: 'id',
      onWarning: warnings.add,
    );
    final file = File('${dir.path}${Platform.pathSeparator}stateful.lah');

    final page = await compiler.renderResultAsync(
      file,
      props: {'name': Future.value('Ayu')},
    );
    _expect(
      'async props are awaited before rendering',
      page.html.contains('<h1>Ayu</h1>'),
      true,
    );
    _expect(
      'async structured render returns a full document',
      page.html.contains('</html>'),
      true,
    );
    _expect(
      'the island state travels with the document',
      page.state,
      <String, Map<String, Object?>>{
        'island-1': <String, Object?>{'count': 0},
      },
    );
    _expect(
      'island markup lands in the body',
      page.html.contains('data-lahg-island="island-1"'),
      true,
    );
    _expect(
      'the CSS-in-JS class is part of the isolated CSS',
      page.css.contains('color: teal;'),
      true,
    );
    _expect('warnings are reported to the host', warnings.isNotEmpty, true);
    _expect(
      'warnings reach the result too',
      page.warnings.length,
      warnings.length,
    );

    final body = await compiler.renderAsync(file, props: {'name': 'Budi'});
    _expect(
      'renderAsync yields the assembled document',
      body.contains('<h1>Budi</h1>') && body.endsWith('</html>\n'),
      true,
    );
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {
      // best effort
    }
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

PageCompiler _compiler() => PageCompiler(
  runtime: LahgRuntime(root: Directory(_fixtures), cacheModules: false),
  lang: 'id',
);

String _headOf(String html) => html.substring(0, html.indexOf('</head>'));

String _bodyOf(String html) => html.substring(
  html.indexOf('<body>') + '<body>'.length,
  html.indexOf('</body>'),
);

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  if (_deepEquals(actual, expected)) {
    stdout.writeln('  ok   $name');
  } else {
    _failures++;
    stdout.writeln('  FAIL $name');
    stdout.writeln('       expected: $expected');
    stdout.writeln('       actual:   $actual');
  }
}

/// Structural equality: Dart's `==` on maps and lists is identity.
bool _deepEquals(Object? a, Object? b) {
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key) || !_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  return a == b;
}

void _expectThrows(
  String name,
  void Function() body, {
  required bool isLahgException,
}) {
  _checks++;
  try {
    body();
    _failures++;
    stdout.writeln('  FAIL $name (nothing thrown)');
  } catch (error) {
    final matched = isLahgException
        ? error is LahgException
        : error is ParseException || error is LexerException;
    if (matched) {
      stdout.writeln('  ok   $name (${error.runtimeType})');
    } else {
      _failures++;
      stdout.writeln('  FAIL $name (unexpected ${error.runtimeType}: $error)');
    }
  }
}
