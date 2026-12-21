// Test harness for lahg_render (no external dependencies).
//
// Categories: happy path, negative, edge case, regression.
// Document rendering, routing and HTTP tests live in lahg_server.
// Run with: dart run test/test.dart

import 'dart:io';

import 'package:lahg_render/lahg_render.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  _section('Happy path');
  _happyPath();

  _section('Negative');
  await _negative();

  _section('Edge cases');
  _edgeCases();

  _section('Regression');
  _regression();

  _section('Cache invalidation');
  _cacheInvalidation();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ---------------------------------------------------------------------------
// Happy path
// ---------------------------------------------------------------------------

void _happyPath() {
  final runtime = LahgRuntime(root: Directory.current);

  _expect(
    'element with className',
    runtime.renderJsx('<h1 className="title">Halo World</h1>'),
    '<h1 class="title">Halo World</h1>',
  );

  _expect(
    'inline style object',
    runtime.renderJsx("<p style={{ fontSize: 12, color: 'red' }}>x</p>"),
    '<p style="font-size: 12px; color: red;">x</p>',
  );

  _expect(
    'text escaping',
    runtime.renderJsx('<p>{"a < b & \'c\'"}</p>'),
    '<p>a &lt; b &amp; &#39;c&#39;</p>',
  );

  _expect(
    'attributes and boolean values',
    runtime.renderJsx('<input disabled type="text" />'),
    '<input disabled="" type="text">',
  );

  _expect(
    'hyphenated attributes',
    runtime.renderJsx('<div data-id="7" aria-label="x">y</div>'),
    '<div data-id="7" aria-label="x">y</div>',
  );

  _expect(
    'conditional rendering with &&',
    runtime.renderJsx('<>{true && <b>yes</b>}{false && <b>no</b>}</>'),
    '<b>yes</b>',
  );

  _expect(
    'ternary rendering',
    runtime.renderJsx('<>{1 > 0 ? <i>a</i> : <i>b</i>}</>'),
    '<i>a</i>',
  );

  _expect(
    'fragment',
    runtime.renderJsx('<><span>1</span><span>2</span></>'),
    '<span>1</span><span>2</span>',
  );

  _expect(
    'list map with arrow function',
    runtime.renderJsx('<ul>{[1, 2].map((n) => <li>{n}</li>)}</ul>'),
    '<ul><li>1</li><li>2</li></ul>',
  );

  _expect(
    'multiline JSX text is collapsed',
    runtime.renderJsx('<p>\n  halo\n  dunia\n</p>'),
    '<p>halo dunia</p>',
  );

  _expect(
    'css tagged template returns a class',
    runtime.renderJsx('<p className={css`color: red;`}>x</p>'),
    '<p class="lahg1">x</p>',
  );

  _expect(
    'css tagged template registers a rule',
    runtime.css.render(),
    '.lahg1 {color: red;}',
  );

  _expect(
    'style object serialization',
    styleObjectToCss({
      'backgroundColor': 'navy',
      'zIndex': 10,
      'opacity': 0.5,
      'margin': 4,
    }),
    'background-color: navy; z-index: 10; opacity: 0.5; margin: 4px;',
  );

  _expect(
    'css registry deduplicates',
    () {
      final registry = CssRegistry();
      registry.register('a { color: red; }');
      registry.register('a { color: red; }');
      return registry.render();
    }(),
    'a { color: red; }',
  );
}

// ---------------------------------------------------------------------------
// Negative
// ---------------------------------------------------------------------------

Future<void> _negative() async {
  final runtime = LahgRuntime(root: Directory.current);

  _expectThrows(
    'undefined variable raises LahgException',
    () => runtime.renderJsx('<>{nope}</>'),
    (error) => error is LahgException && error.message.contains('nope'),
  );

  _expectThrows(
    'unclosed JSX raises ParseException',
    () => runtime.renderJsx('<div>'),
    (error) => error is ParseException,
  );

  _expectThrows(
    'mismatched closing tag raises ParseException',
    () => runtime.renderJsx('<div></span>'),
    (error) => error is ParseException,
  );

  _expectThrows(
    'unterminated string raises LexerException',
    () => runtime.renderJsx("<p>{'abc}</p>"),
    (error) => error is LexerException,
  );

  _expectThrows(
    'raw `<` in JSX text raises ParseException (JSX requires {\'<\'})',
    () => runtime.renderJsx('<p>a < b</p>'),
    (error) => error is ParseException,
  );

  _expectThrows(
    'calling a non-function raises LahgException',
    () => runtime.renderJsx('<p>{null()}</p>'),
    (error) => error is LahgException,
  );

  _expectThrows(
    'throw statement propagates as LahgException',
    () => _withTempModule('throw.jsx', '''
function Bad() {
  throw 'boom';
}
export default Bad;
''', (runtime, path) => runtime.renderModule(path)),
    (error) => error is LahgException && error.message.contains('boom'),
  );

  _expectThrows(
    'missing imported stylesheet raises LahgException',
    () => _withTempModule('missing_css.jsx', '''
import './nope.css';
export default <p>x</p>;
''', (runtime, path) => runtime.renderModule(path)),
    (error) => error is LahgException,
  );

  _expectThrows(
    'module without default export raises LahgException',
    () => _withTempModule('no_default.jsx', '''
function App() {
  return <p>x</p>;
}
''', (runtime, path) => runtime.renderModule(path)),
    (error) => error is LahgException,
  );
}

// ---------------------------------------------------------------------------
// Edge cases
// ---------------------------------------------------------------------------

void _edgeCases() {
  final runtime = LahgRuntime(root: Directory.current);

  _expect(
    'apostrophe in JSX text (never passes through the JS lexer)',
    runtime.renderJsx("<p>don't stop</p>"),
    '<p>don&#39;t stop</p>',
  );

  _expect(
    'void elements are not closed',
    runtime.renderJsx('<><br /><img src="a.png" /></>'),
    '<br><img src="a.png">',
  );

  _expect(
    'empty expression container renders nothing',
    runtime.renderJsx('<p>a{}b</p>'),
    '<p>ab</p>',
  );

  _expect(
    'component returning null renders nothing',
    _withTempModule('null_component.jsx', '''
function Empty() {
  return null;
}
function App() {
  return <div>[<Empty />]</div>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path)),
    '<div>[]</div>',
  );

  _expect(
    'component returning a plain string renders escaped text',
    _withTempModule('string_component.jsx', '''
function Text() {
  return 'a & b';
}
export default Text;
''', (runtime, path) => runtime.renderModule(path)),
    'a &amp; b',
  );

  _expect(
    'dangerouslySetInnerHTML injects raw markup',
    runtime.renderJsx('<div dangerouslySetInnerHTML={{ __html: \'<b>ok</b>\' }} />'),
    '<div><b>ok</b></div>',
  );

  _expect(
    'spread attributes merge into props',
    runtime.renderJsx('<div {...{ id: \'x\', hidden: true }}>y</div>'),
    '<div id="x" hidden="">y</div>',
  );

  _expect(
    'string helpers work',
    runtime.renderJsx("<p>{' halo '.trim().toUpperCase()}</p>"),
    '<p>HALO</p>',
  );

  _expect(
    'array helpers work',
    runtime.renderJsx('<p>{[1, 2, 3].filter((n) => n > 1).join("-")}</p>'),
    '<p>2-3</p>',
  );

  _expect(
    'template literal interpolation',
    runtime.renderJsx('<p>{`nilai: ${1 + 1}`}</p>'),
    '<p>nilai: 2</p>',
  );

  _expect(
    'object spread in expression',
    runtime.renderJsx('<p>{{ ...{ a: 1 }, b: 2 }.b}</p>'),
    '<p>2</p>',
  );

  _expect(
    'unicode and emoji survive',
    runtime.renderJsx('<p>🚀 halo</p>'),
    '<p>🚀 halo</p>',
  );
}

// ---------------------------------------------------------------------------
// Regression: bugs found and fixed while building the package
// ---------------------------------------------------------------------------

void _regression() {
  // 1. Destructured params must share one argument position:
  //    `function Card({ title, children })` reads both from props[0].
  _expect(
    'destructured params share the argument index (children prop)',
    _withTempModule('destructure.jsx', '''
function Wrap({ title, children }) {
  return <div className="wrap"><h2>{title}</h2>{children}</div>;
}
function App() {
  return <Wrap title="Judul"><span>isi</span></Wrap>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path)),
    '<div class="wrap"><h2>Judul</h2><span>isi</span></div>',
  );

  // 2. Array map must pass (value, index) to the callback.
  _expect(
    'map callback receives the index',
    runtimeOf().renderJsx('<ul>{[\'a\'].map((x, i) => <li>{i}:{x}</li>)}</ul>'),
    '<ul><li>0:a</li></ul>',
  );

  // 3. JSX created inside a closure must keep its own scope.
  _expect(
    'JSX from a closure resolves the closure variables',
    runtimeOf().renderJsx('<ul>{[\'a\', \'b\'].map((x) => <li>{x}</li>)}</ul>'),
    '<ul><li>a</li><li>b</li></ul>',
  );

  // 4. Fragments close with `</>` (empty closing name).
  _expect(
    'fragment closing tag',
    runtimeOf().renderJsx('<>only</>'),
    'only',
  );

  // 5. Module paths must not be doubled when the root is relative, and named
  //    imports must resolve cross-module components.
  _expect(
    'relative module paths resolve exactly once',
    () {
      final dir = _tempDir();
      File('${dir.path}/leaf.jsx').writeAsStringSync(
        'function Leaf() {\n  return <b>leaf</b>;\n}\n',
      );
      File('${dir.path}/root.jsx').writeAsStringSync('''
import { Leaf } from './leaf.jsx';
export default <div><Leaf /></div>;
''');
      final runtime = LahgRuntime(root: dir.path);
      return runtime.renderModule('root.jsx');
    }(),
    '<div><b>leaf</b></div>',
  );

  _expectThrows(
    'importing a non-existent named export raises LahgException',
    () {
      final dir = _tempDir();
      File('${dir.path}/m.jsx').writeAsStringSync('export default <p>x</p>;');
      File('${dir.path}/n.jsx').writeAsStringSync('''
import { Missing } from './m.jsx';
export default <div>{Missing}</div>;
''');
      return LahgRuntime(root: dir.path).renderModule('${dir.path}/n.jsx');
    },
    (error) => error is LahgException && error.message.contains('Missing'),
  );

  // 6. `export default <jsx>;` (expression, not identifier) works.
  _expect(
    'default export can be a JSX expression',
    _withTempModule('expr_default.jsx', 'export default <b>langsung</b>;', (runtime, path) =>
        runtime.renderModule(path)),
    '<b>langsung</b>',
  );

  // 7. Boolean `false` renders nothing (no stray "false" text).
  _expect(
    'false renders nothing',
    runtimeOf().renderJsx('<p>{false}</p>'),
    '<p></p>',
  );

  // 8. A module that fails while evaluating must not stay in the cache:
  //    after the file is fixed, the next load evaluates it again (the bug
  //    was serving the half-evaluated module forever, reporting "has no
  //    default export" long after the real error).
  _withTempModule(
    'retry.jsx',
    "import './gone.jsx';\nexport default <b>x</b>;",
    (runtime, path) {
      var firstError = '';
      try {
        runtime.renderModule(path);
      } catch (error) {
        firstError = error.runtimeType.toString();
      }
      _expect('failed module raises on the first load', firstError, 'LahgException');

      File(path).writeAsStringSync('export default <b>selesai</b>;');
      _expect(
        'failed module is not cached (the fixed file renders)',
        runtime.renderModule(path),
        '<b>selesai</b>',
      );
    },
  );
}

// ---------------------------------------------------------------------------
// Cache invalidation: an edited file is picked up without a restart
// ---------------------------------------------------------------------------

void _cacheInvalidation() {
  final dir = _tempDir();
  try {
    final child = '${dir.path}${Platform.pathSeparator}child.jsx';
    final page = '${dir.path}${Platform.pathSeparator}page.jsx';
    final sheet = '${dir.path}${Platform.pathSeparator}s.css';

    File(child).writeAsStringSync('export default () => <b>awal</b>;');
    File(sheet).writeAsStringSync('.warna { color: red; }');
    File(page).writeAsStringSync(
      "import Child from './child.jsx';\nimport './s.css';\nexport default <div><Child /></div>;",
    );

    final runtime = LahgRuntime(root: dir.path);
    _expect(
      'first render reads the files',
      runtime.renderModule(page),
      '<div><b>awal</b></div>',
    );
    _expect('stylesheet is collected', runtime.css.render().contains('color: red'), true);
    _expect(
      'unchanged files are served from the cache',
      runtime.renderModule(page),
      '<div><b>awal</b></div>',
    );

    // 1. The module itself changes.
    _rewrite(
      page,
      "import Child from './child.jsx';\nimport './s.css';\nexport default <div id=\"v2\"><Child /></div>;",
    );
    _expect(
      'editing the module is picked up without a restart',
      runtime.renderModule(page),
      '<div id="v2"><b>awal</b></div>',
    );

    // 2. A dependency changes — the importer must be invalidated too.
    _rewrite(child, 'export default () => <b>baru</b>;');
    _expect(
      'editing an imported module invalidates its importer',
      runtime.renderModule(page),
      '<div id="v2"><b>baru</b></div>',
    );

    // 3. A stylesheet changes — its old rules must not survive.
    _rewrite(sheet, '.warna { color: blue; }');
    runtime.renderModule(page);
    final css = runtime.css.render();
    _expect(
      'editing a stylesheet replaces its rules',
      css.contains('color: blue') && !css.contains('color: red'),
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

/// Rewrites [path] and bumps its modification time so the change is always
/// detectable, even on file systems with coarse timestamps.
void _rewrite(String path, String source) {
  final file = File(path);
  final stamp = file.statSync().modified;
  file.writeAsStringSync(source);
  try {
    file.setLastModified(stamp.add(const Duration(seconds: 2)));
  } catch (_) {
    // Best effort — most file systems already report a new timestamp.
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

LahgRuntime runtimeOf() => LahgRuntime(root: Directory.current);

Directory _tempDir() => Directory.systemTemp.createTempSync('lahg_test');

/// Writes [source] to a temp module and runs [body]; cleans up afterwards.
R _withTempModule<R>(
  String name,
  String source,
  R Function(LahgRuntime runtime, String path) body,
) {
  final dir = _tempDir();
  final path = '${dir.path}${Platform.pathSeparator}$name';
  File(path).writeAsStringSync(source);
  try {
    return body(LahgRuntime(root: dir.path), path);
  } finally {
    try {
      dir.deleteSync(recursive: true);
    } catch (_) {
      // best effort
    }
  }
}

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  final passed = actual == expected;
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     actual:   $actual\n     expected: $expected'}',
  );
}

void _expectThrows(
  String name,
  Object? Function() body,
  bool Function(Object error) matches,
) {
  _checks++;
  String detail;
  bool passed;
  try {
    final value = body();
    passed = false;
    detail = 'no exception, returned: $value';
  } catch (error) {
    if (matches(error)) {
      passed = true;
      detail = '';
    } else {
      passed = false;
      detail = 'wrong error type: ${error.runtimeType}: $error';
    }
  }
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     $detail'}',
  );
}

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}
