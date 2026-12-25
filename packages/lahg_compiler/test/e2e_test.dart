// v0.2.0 end-to-end integration test: the Greeting/App example compiled
// from source to a complete SSR document.
//
// Verifies the full pipeline in one pass:
//   parse -> AST -> resolve (imports) -> evaluate -> render -> serialize
//   -> assemble, plus collected CSS, the hydration payload, document
//   structure, diagnostic cleanliness and determinism.
//
// Run with: dart run test/e2e_test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

void main() {
  stdout.writeln('== v0.2.0 end-to-end (Greeting/App)');

  final compiler = LahgCompiler();
  const options = CompilerOptions(runtimeScriptUrl: '/_lahg/runtime.js');

  final page = compiler.compilePage(
    File('test/fixtures/e2e/app.lah'),
    options: options,
  );

  _section('Pipeline');
  _pipeline(page);

  _section('HTML content and props');
  _content(page);

  _section('Collected CSS');
  _css(page);

  _section('Document structure');
  _structure(page);

  _section('Hydration payload');
  _hydration(page);

  _section('Diagnostics');
  _diagnostics(page);

  _section('Determinism');
  _determinism(options);

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ---------------------------------------------------------------------------
// Full pipeline: one call from .lah source to a complete document.
// ---------------------------------------------------------------------------

void _pipeline(CompilationResult page) {
  _expect('compilation succeeds', page.success, true);
  _expect('no errors', page.errors.isEmpty, true);
  _expect(
    'result carries the filename',
    page.filename,
    'test/fixtures/e2e/app.lah',
  );
  _expect('html is a non-empty document', page.html.isNotEmpty, true);
  _expect(
    'html starts with the doctype',
    page.html.startsWith('<!DOCTYPE html>'),
    true,
  );
}

// ---------------------------------------------------------------------------
// Rendered content: the imported Greeting component receives its prop.
// ---------------------------------------------------------------------------

void _content(CompilationResult page) {
  _expect('greeting prop rendered', page.html.contains('Hello, LAHG!'), true);
  _expect(
    'greeting class present',
    page.html.contains('class="greeting"'),
    true,
  );
  _expect('app shell rendered', page.html.contains('class="app-shell"'), true);
  _expect(
    'button label rendered',
    page.html.contains('count: <span data-lahg-bind="count">0</span>'),
    true,
  );
  _expect('no unexpanded expressions', page.html.contains('{name}'), false);
  _expect(
    'no nested skeleton',
    page.html.contains('<!DOCTYPE html>', 1),
    false,
  );
}

// ---------------------------------------------------------------------------
// CSS: imported stylesheet collected into the result and inlined in <head>.
// ---------------------------------------------------------------------------

void _css(CompilationResult page) {
  _expect('css collected from the import', page.css.isNotEmpty, true);
  _expect('greeting rule collected', page.css.contains('.greeting'), true);
  _expect('app-shell rule collected', page.css.contains('.app-shell'), true);
  _expect('stylesheet source comment', page.css.contains('styles.css'), true);
  _expect(
    'css embedded in the head',
    page.html.contains('<style>\n${page.css}\n</style>'),
    true,
  );
}

// ---------------------------------------------------------------------------
// Document skeleton: doctype, html, head, title, body — exactly once each.
// ---------------------------------------------------------------------------

void _structure(CompilationResult page) {
  final html = page.html;
  _expect('exactly one doctype', '<!DOCTYPE html>'.allMatches(html).length, 1);
  _expect(
    'exactly one html element',
    '<html '.allMatches(html).length + '<html>'.allMatches(html).length,
    1,
  );
  _expect('exactly one head element', '<head>'.allMatches(html).length, 1);
  _expect('exactly one body element', '<body>'.allMatches(html).length, 1);
  _expect('doctype comes first', html.indexOf('<!DOCTYPE html>'), 0);
  _expect(
    'head before body',
    html.indexOf('<head>') < html.indexOf('</head>'),
    true,
  );
  _expect('title present', html.contains('<title>LAHG E2E</title>'), true);
  _expect('charset present', html.contains('<meta charset="UTF-8">'), true);
  _expect('viewport present', html.contains('name="viewport"'), true);
  _expect(
    'document closes with </html>',
    html.trimRight().endsWith('</html>'),
    true,
  );
  _expect(
    'title not duplicated in the body',
    html.split('</head>').last.contains('<title>'),
    false,
  );
  _expect(
    'runtime script before </body>',
    html.indexOf('/_lahg/runtime.js') < html.indexOf('</body>'),
    true,
  );
}

// ---------------------------------------------------------------------------
// Hydration: versioned payload matching the island markup in the body.
// ---------------------------------------------------------------------------

void _hydration(CompilationResult page) {
  final payload = page.hydration;
  _expect('hydration payload present', payload != null, true);
  if (payload == null) return;

  _expect('schema version is 1', HydrationPayload.schemaVersion, 1);
  _expect('exactly one island', payload.islands.length, 1);

  final island = payload.islands.single;
  _expect('island id is island-1', island.id, 'island-1');
  _expect(
    'component key is root-relative (portable)',
    // Always `/`-separated, on every platform, and never absolute.
    island.component.contains(r'\') ||
        island.component.startsWith('/') ||
        island.component.contains(':'),
    false,
  );
  _expect(
    'component key names the entry module',
    island.component,
    'test/fixtures/e2e/app.lah#1',
  );
  _expect('initial state', island.state, <String, Object?>{'count': 0});
  _expect('click event recorded', island.events, <String, List<String>>{
    'click': ['count'],
  });
  _expect('update expression recorded', island.updates, <String, String>{
    'count': 'count + 1',
  });

  _expect(
    'island markup in the body',
    page.html.contains('data-lahg-island="island-1"'),
    true,
  );
  _expect(
    'state embedded in the markup',
    page.html.contains('data-lahg-state="{&quot;count&quot;:0}"'),
    true,
  );
  _expect(
    'hydration script embedded',
    page.html.contains('id="__lahg_hydration__"'),
    true,
  );
  _expect(
    'payload matches the markup island',
    page.html.contains(payload.encode()),
    true,
  );
  _expect(
    'payload escapes markup',
    payload.embeddableJson().contains('<'),
    false,
  );
  _expect(
    'runtime script follows the payload',
    page.html.indexOf('__lahg_hydration__') <
        page.html.indexOf('/_lahg/runtime.js'),
    true,
  );
}

// ---------------------------------------------------------------------------
// Diagnostics: a clean build ships nothing but the document.
// ---------------------------------------------------------------------------

void _diagnostics(CompilationResult page) {
  _expect('zero diagnostics on the happy path', page.diagnostics.length, 0);
  _expect('warnings list is empty', page.warnings.isEmpty, true);
}

// ---------------------------------------------------------------------------
// Determinism: two independent compilers produce byte-identical output.
// ---------------------------------------------------------------------------

void _determinism(CompilerOptions options) {
  CompilationResult compile() => LahgCompiler().compilePage(
    File('test/fixtures/e2e/app.lah'),
    options: options,
  );

  final first = compile();
  final second = compile();

  _expect('both runs succeed', first.success && second.success, true);
  _expect('html is byte-identical', second.html, first.html);
  _expect('css is byte-identical', second.css, first.css);
  _expect(
    'hydration is byte-identical',
    second.hydration?.encode(),
    first.hydration?.encode(),
  );
  _expect(
    'diagnostics are identical',
    second.diagnostics.map((d) => '$d').toList(),
    first.diagnostics.map((d) => '$d').toList(),
  );
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  final pass = _deepEquals(actual, expected);
  if (pass) {
    stdout.writeln('PASS $name');
  } else {
    _failures++;
    stdout.writeln('FAIL $name');
    stdout.writeln('  expected: $expected');
    stdout.writeln('  actual:   $actual');
  }
}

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
      if (!b.containsKey(key)) return false;
      if (!_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  return a == b;
}
