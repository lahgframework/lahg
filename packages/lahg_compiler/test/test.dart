// Test harness for lahg_compiler: .lah page assembly, head hoisting,
// generated skeleton, composability and error reporting (no external
// dependencies). Engine tests live in lahg_render, HTTP/routing tests in
// lahg_server.
// Run with: dart run test/test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_render/lahg_render.dart';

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
  _expect('document closes with </html>', raw.trimRight().endsWith('</html>'), true);
  _expect('style tag injected into head', raw.contains('<style>'), true);
  _expect('imported stylesheet registered', raw.contains('.box {\n  color: red;\n}'), true);
  _expect('style object rendered as inline css', raw.contains('style="padding: 8px; color: #111827;"'), true);
  _expect('expression evaluated at render time', raw.contains('<h1>Halo 2</h1>'), true);
}

// ---------------------------------------------------------------------------
// Head hoisting: <title>/<meta>/<link> move out of the body
// ---------------------------------------------------------------------------

void _hoisting() {
  final compiler = _compiler();
  final html = compiler.render(File('$_fixtures/home.lah'));

  _expect('component <title> hoisted into <head>', html.contains('<title>Halaman Uji</title>'), true);
  _expect('title not left in the body', _bodyOf(html).contains('<title>'), false);
  _expect('component <meta> hoisted into <head>', html.contains('<meta name="description" content="fixture uji">'), true);
  _expect('meta not left in the body', _bodyOf(html).contains('<meta'), false);
  _expect('charset emitted when the page has none', html.contains('<meta charset="UTF-8">'), true);
  _expect(
    'viewport emitted when the page has none',
    html.contains('<meta name="viewport" content="width=device-width, initial-scale=1.0">'),
    true,
  );

  final nested = compiler.render(File('$_fixtures/nested/index.lah'));
  _expect(
    'title falls back to the folder name (index.lah)',
    nested.contains('<title>Nested</title>'),
    true,
  );
  _expect('fallback title hoisted into head', _headOf(nested).contains('<title>Nested</title>'), true);

  final detail = _compiler().render(File('$_fixtures/detail.lah'));
  _expect('title taken from the component', detail.contains('<title>Detail</title>'), true);
}

// ---------------------------------------------------------------------------
// Composability: importing a .lah gives the component, never a skeleton
// ---------------------------------------------------------------------------

void _composability() {
  final html = _compiler().render(File('$_fixtures/detail.lah'));

  _expect('imported .lah renders as a plain component', html.contains('<section data-widget="yes">Widget isi</section>'), true);
  _expect('no nested doctype', '<!DOCTYPE html>'.allMatches(html).length, 1);
  _expect('no nested <html> element', '<html '.allMatches(html).length, 1);
  _expect('imported page renders without its own skeleton', _bodyOf(html).contains('<main><section'), true);

  final widget = LahgRuntime(root: Directory(_fixtures), cacheModules: false)
      .renderModule(File('$_fixtures/widget.lah').absolute.path);
  _expect('widget is renderable on its own', widget, '<section data-widget="yes">Widget isi</section>');
  _expect('widget output is bare markup (no skeleton)', widget.contains('<!DOCTYPE'), false);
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
      error.line >= 1 && error.column >= 1 && error.toString().contains('${error.line}:${error.column}'),
      true,
    );
  } catch (error) {
    _expect('parser error carries a position (got ${error.runtimeType})', false, true);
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

String _bodyOf(String html) => html.substring(html.indexOf('<body>') + '<body>'.length, html.indexOf('</body>'));

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  if (actual == expected) {
    stdout.writeln('  ok   $name');
  } else {
    _failures++;
    stdout.writeln('  FAIL $name');
    stdout.writeln('       expected: $expected');
    stdout.writeln('       actual:   $actual');
  }
}

void _expectThrows(String name, void Function() body, {required bool isLahgException}) {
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
