// Tests for the v0.2.0 compiler features: options and result fields,
// AST source spans, duplicate-export detection, the versioned hydration
// payload and page-assembly injection.
// Run with: dart run test/features_test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

void main() {
  stdout.writeln('== v0.2.0 compiler features');

  _section('CompilerOptions');
  _options();

  _section('CompilationResult fields');
  _resultFields();

  _section('AST source spans');
  _spans();

  _section('Duplicate exports');
  _duplicateExports();

  _section('Hydration payload');
  _hydration();

  _section('Page assembly injection');
  _pageAssembly();

  _section('Statements');
  _statements();

  _section('What follows the state');
  _following();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

/// Assignments and loops, with what Node.js answers.
void _statements() {
  const programs = {
    'const o = {a: 1}; o.a = 5; o["b"] = 2; o.a += 1; return [o.a, o.b]': '6,2',
    'const o = {a: 1}; return [o.a++, ++o.a, o.a--, --o.a, o.a]': '1,3,3,1,1',
    'const o = [1, 2]; o[0]++; o[1] -= 5; o[3] = 9; return o': '2,-3,,9',
    'const o = {}; o.a ??= 1; o.a ??= 2; o.b ||= 3; o.a &&= 4; return [o.a, o.b]':
        '4,3',
    'let s = 0; for (let i = 0; i < 9; i++) { if (i === 2) continue; if (i > 4) break; s += i; } return s':
        '8',
    'let s = ""; for (const c of "a😀b") { s += c + "."; } return s': 'a.😀.b.',
    'let s = ""; for (const k in {a: 1, b: 2}) { s += k; } return s': 'ab',
    'let s = ""; for (const x of [1, [2]]) { s += x; } return s': '12',
    'let i = 0; do { i++; } while (i < 3); return i': '3',
    'let s = ""; try { throw "a"; } catch (e) { s += e; } finally { s += "b"; } return s':
        'ab',
    'return [1, 2, 3].reduce((a, b) => a + b, 10)': '16',
    'return [[1, 2].some((x) => x > 1), [1, 2].every((x) => x > 1)].join()':
        'true,false',
  };
  programs.forEach((program, expected) {
    final result = LahgCompiler().compile(
      '(() => { const f = () => { $program }; return <p>{`\${f()}`}</p>; })()',
    );
    _expect(program, result.html, '<p>$expected</p>');
  });
}

/// Markup that the browser keeps up to date, and what is reported because it
/// cannot. What the browser makes of it is tested in
/// `integration_test/test/blocks_test.dart`.
void _following() {
  CompilationResult inIsland(String child) => LahgCompiler().compileDocument(
    '''
const Row = ({ item, big = false }) => <li>{item.name}{big}</li>;
const pick = (item) => <li>{item.name}</li>;
function Box({ onClose, title, children }) {
  return <div>{onClose ? <b>{title}</b> : null}{children}</div>;
}
function P(props) {
  const [items, setItems] = useState([{ name: 'a', done: true }]);
  const [user, setUser] = useState(null);
  return <ul onClick={() => setItems([])}>$child</ul>;
}
export default P;''',
    props: {
      'fixed': [1, 2],
      'format': (List<Object?> _) => 'x',
    },
  );

  const follows = {
    '{items.map((item) => { return <li>{item.name}</li>; })}': 'lahg:each',
    '{items.map(({ name }, i) => <li key={name}>{i}</li>)}': 'lahg:each',
    '{items.map((item) => <Row item={item} />)}': 'lahg:each',
    '{items.map((item) => item.done && <li>{item.name}</li>)}': 'lahg:row',
    '{items.map((item) => <><li>1</li><li>2</li></>)}': 'lahg:row',
    '{items.length > 0 && items.map((i) => <li>{i.name}</li>)}': 'lahg:each',
    '{user && <li>{user.name.toUpperCase()}</li>}': 'lahg:block',
    '{user || <li>nobody</li>}': 'lahg:block',
    '{user ?? <li>nobody</li>}': 'lahg:block',
    '{user ? 1 : items.length ? <li>1</li> : <li>2</li>}': 'lahg:block',
    '<><li>1</li>{user && <li>2</li>}</>': 'lahg:block',
    '<Box onClose={() => setUser(1)} title={items.length} />':
        'data-lahg-bind="items.length"',
    '<li style={{ width: items.length }}>1</li>': 'data-lahg-attrs',
    '{props.fixed.map((i) => <li>{i}</li>)}': '<li>1</li><li>2</li>',
    '{items.filter((i) => i.done).map((i) => <li>{i.name}</li>)}':
        r'data-lahg-each="items.filter($item1 =&gt; $item1.done)"',
    '{items.filter(({ done }, i) => done && i > 0).length} done':
        r'items.filter(($item1, $index1) =&gt; $item1.done &amp;&amp; '
        r'$index1 &gt; 0).length',
    '<li title={items.map((i) => i.name).join()}>1</li>':
        r'items.map($item1 =&gt; $item1.name).join()',
    '{items.some((i) => items.every((j) => i.name >= j.name)) && <li>1</li>}':
        r'items.some($item1 =&gt; items.every($item2 =&gt; '
        r'$item1.name &gt;= $item2.name))',
    '{items.find((i) => { const n = i.name; if (n === "b") return false; return n; })?.name}':
        r'items.find($item1 =&gt; $item1.name === &quot;b&quot; ? false : '
        r'$item1.name)?.name',
    '{props.fixed.length > 1 && items.map((i) => ({ ...i, done: user })).length}':
        r'items.map($item1 =&gt; ({...$item1, done: user})).length',
    '{[1, 2].filter((n) => n > items.length).length}':
        r'[1, 2].filter($item1 =&gt; $item1 &gt; items.length).length',
  };
  follows.forEach((child, marker) {
    final result = inIsland(child);
    _expect('$child has $marker', result.html.contains(marker), true);
    _expect('$child has no warning', result.warnings, const <String>[]);
  });

  const stays = {
    '{items.reduce((n, i) => n + 1, 0)} done': 'items.reduce(…)',
    '{items.map(pick)}': 'items.map(…)',
    '{items.map((i) => { const n = i.name; return <li>{n}</li>; })}':
        'items.map(…)',
    '<li title={items.filter(props.format).length}>1</li>':
        'items.filter(…).length',
    '<li title={items.map((i) => props.format(i)).join()}>1</li>':
        'items.map(…).join()',
  };
  stays.forEach((child, name) {
    final warnings = inIsland(child).warnings;
    _expect('$child has one warning', warnings.length, 1);
    _expect(
      '$child is named',
      warnings.join().contains('{$name} does not follow the state'),
      true,
    );
  });
}

// ---------------------------------------------------------------------------
// CompilerOptions (Phase 1)
// ---------------------------------------------------------------------------

void _options() {
  const defaults = CompilerOptions();
  _expect('default filename', defaults.filename, '<source>');
  _expect('default lang', defaults.lang, 'en');
  _expect('default emitHydration', defaults.emitHydration, true);
  _expect('default asDocument', defaults.asDocument, false);
  _expect('default runtimeScriptUrl', defaults.runtimeScriptUrl, null);
  _expect('default warningsAsErrors', defaults.warningsAsErrors, false);

  _expect('defaults validate', _throws(defaults.validate), false);
  _expect(
    'empty filename is rejected',
    _throws(() => const CompilerOptions(filename: '').validate()),
    true,
  );
  _expect(
    'empty lang is rejected',
    _throws(() => const CompilerOptions(lang: ' ').validate()),
    true,
  );
  _expect(
    'empty runtimeScriptUrl is rejected',
    _throws(() => const CompilerOptions(runtimeScriptUrl: '').validate()),
    true,
  );
  _expect(
    'title with a closing tag is rejected',
    _throws(() => const CompilerOptions(title: '</title><script>').validate()),
    true,
  );
  _expect(
    'meta content with markup is rejected',
    _throws(() => const CompilerOptions(meta: {'x': '<b>'}).validate()),
    true,
  );
  _expect(
    'link href must be a stylesheet',
    _throws(() => const CompilerOptions(link: {'rel': 'app.js'}).validate()),
    true,
  );
  _expect(
    'a valid option set validates',
    _throws(
      () => const CompilerOptions(
        filename: 'index.lah',
        lang: 'id',
        runtimeScriptUrl: '/_lahg/runtime.js',
        title: 'Home',
        meta: {'description': 'home'},
        link: {'main': '/main.css'},
      ).validate(),
    ),
    false,
  );

  final copied = defaults.copyWith(lang: 'id', title: 'X');
  _expect('copyWith overrides lang', copied.lang, 'id');
  _expect('copyWith overrides title', copied.title, 'X');
  _expect('copyWith keeps filename', copied.filename, '<source>');
  _expect(
    'copyWith re-validates',
    _throws(() => defaults.copyWith(filename: '')),
    true,
  );
  _expect('options compare by value', defaults, const CompilerOptions());
  _expect(
    'different options are not equal',
    defaults == const CompilerOptions(lang: 'id'),
    false,
  );

  final compiler = LahgCompiler(options: const CompilerOptions(lang: 'id'));
  final page = compiler.compileDocument(
    'function App() { return <p>x</p>; }\nexport default App;\n',
    filename: 'x.lah',
  );
  _expect(
    'compiler-level lang is applied',
    page.html.contains('lang="id"'),
    true,
  );
}

// ---------------------------------------------------------------------------
// CompilationResult fields (Phase 1)
// ---------------------------------------------------------------------------

void _resultFields() {
  const bare = CompilationResult(
    html: '<p>ok</p>',
    diagnostics: [],
    success: true,
  );
  _expect('css defaults to empty', bare.css, '');
  _expect('hydration defaults to null', bare.hydration, null);
  _expect('filename defaults to <source>', bare.filename, '<source>');
  _expect(
    'hydrationOrEmpty is never null',
    bare.hydrationOrEmpty.isEmpty,
    true,
  );
  _expect('errors is empty', bare.errors.isEmpty, true);
  _expect('warnings is empty', bare.warnings.isEmpty, true);

  final compiler = LahgCompiler();

  final fragment = compiler.compile(
    '<p className={css`color: red;`}>hi</p>',
    filename: 'snippet.lah',
  );
  _expect('fragment compiles', fragment.success, true);
  _expect('fragment carries css', fragment.css.contains('color: red'), true);
  _expect('fragment carries filename', fragment.filename, 'snippet.lah');
  _expect(
    'fragment carries a hydration payload',
    fragment.hydration != null,
    true,
  );

  final noHydration = compiler.compile(
    '<p>hi</p>',
    filename: 'plain.lah',
    options: const CompilerOptions(emitHydration: false),
  );
  _expect('emitHydration false drops the payload', noHydration.hydration, null);

  final failed = compiler.compile('<div>', filename: 'broken.lah');
  _expect('failed result has empty html', failed.html, '');
  _expect('failed result has empty css', failed.css, '');
  _expect('failed result has null hydration', failed.hydration, null);
  _expect('failed result keeps the filename', failed.filename, 'broken.lah');

  // A state value JSON cannot represent produces a warning; with
  // warningsAsErrors the build fails and ships nothing.
  const stateful = '''
function App() {
  const [fn] = useState(() => 42);
  return <p>ok</p>;
}
export default App;
''';
  final warned = compiler.compileDocument(stateful, filename: 'warned.lah');
  _expect('degraded state compiles by default', warned.success, true);
  _expect('degraded state raises a warning', warned.warnings.isNotEmpty, true);
  _expect(
    'warning code is unserializableState',
    warned.warnings.first.code,
    LahgErrorCodes.unserializableState,
  );

  final strict = compiler.compileDocument(
    stateful,
    filename: 'strict.lah',
    options: const CompilerOptions(warningsAsErrors: true),
  );
  _expect('warningsAsErrors fails the build', strict.success, false);
  _expect('strict failure ships no html', strict.html, '');
  _expect('strict failure ships no css', strict.css, '');
}

// ---------------------------------------------------------------------------
// AST source spans (Phase 3)
// ---------------------------------------------------------------------------

void _spans() {
  const source = 'const x = 1;\nfunction f() { return x; }';
  final program = Parser(source).parseProgram();
  _expect('two statements parsed', program.length, 2);

  final decl = program[0];
  _expect('declaration has a span', decl.span != null, true);
  _expect(
    'declaration span covers its text',
    _slice(source, decl.span),
    'const x = 1;',
  );
  _expect(
    'declaration starts at 1:1',
    '${decl.span!.start.line}:${decl.span!.start.column}',
    '1:1',
  );
  _expect('declaration ends at offset 12', decl.span!.end.offset, 12);

  final fn = program[1] as FunctionDeclaration;
  _expect(
    'function span covers its text',
    _slice(source, fn.span),
    'function f() { return x; }',
  );
  _expect('function starts on line 2', fn.span!.start.line, 2);
  _expect('function starts at column 1', fn.span!.start.column, 1);

  final ret = fn.body.first as ReturnStatement;
  _expect('return statement has a span', ret.span != null, true);
  _expect('return span covers its text', _slice(source, ret.span), 'return x;');
  final identifier = ret.expression as IdentifierExpression;
  _expect('identifier expression has a span', identifier.span != null, true);
  _expect(
    'identifier span covers its text',
    _slice(source, identifier.span),
    'x',
  );
  _expect('identifier offset is exact', identifier.span!.start.offset, 35);
  _expect('identifier column is exact', identifier.span!.start.column, 23);

  // JSX nodes carry spans too.
  const jsx = '<button class="go">Press</button>';
  final jsxExpression = Parser(jsx).parseSingleExpression() as JsxExpression;
  final element = jsxExpression.element as JsxElementNode;
  _expect('jsx element has a span', element.span != null, true);
  _expect('jsx element span covers the tag', _slice(jsx, element.span), jsx);
  _expect(
    'jsx expression mirrors its element span',
    jsxExpression.span,
    element.span,
  );
  final text = element.children.first as JsxTextNode;
  _expect('jsx text has a span', text.span != null, true);
  _expect('jsx text span covers the text', _slice(jsx, text.span), 'Press');

  // Composite expressions span from their first child.
  const expr = 'count + 1';
  final binary = Parser(expr).parseSingleExpression() as BinaryExpression;
  _expect('binary expression has a span', binary.span != null, true);
  _expect(
    'binary span covers the whole expression',
    _slice(expr, binary.span),
    expr,
  );

  // An interpolation is parsed in place, so its nodes point at the module.
  const template = '`hi \${name}!`';
  final templ = Parser(template).parseSingleExpression() as TemplateExpression;
  _expect('template itself has a span', templ.span != null, true);
  final inner =
      templ.parts.whereType<Expression>().single as IdentifierExpression;
  _expect(
    'nested interpolation spans its own text',
    _slice(template, inner.span),
    'name',
  );

  // Span value semantics.
  const spanSource = 'abc';
  final a = SourceSpan(
    start: const SourceLocation(line: 1, column: 1, offset: 0),
    end: const SourceLocation(line: 1, column: 2, offset: 1),
    file: 'a.lah',
  );
  final b = SourceSpan(
    start: const SourceLocation(line: 1, column: 2, offset: 1),
    end: const SourceLocation(line: 1, column: 4, offset: 3),
    file: 'a.lah',
  );
  _expect('span length', a.length, 1);
  _expect(
    'span equality',
    a,
    const SourceSpan(
      start: SourceLocation(line: 1, column: 1, offset: 0),
      end: SourceLocation(line: 1, column: 2, offset: 1),
      file: 'a.lah',
    ),
  );
  _expect('spans expand', a.expand(b).length, 3);
  _expect('contains is inclusive', a.contains(a), true);
  _expect('toString names the file', '$a', 'a.lah:1:1');
  _expect('slice helper sanity', spanSource.substring(0, 3), 'abc');
}

// ---------------------------------------------------------------------------
// Duplicate exports (Phase 5)
// ---------------------------------------------------------------------------

void _duplicateExports() {
  final compiler = LahgCompiler();

  final duplicateDefault = compiler.compileDocument(
    'function A() { return <p>a</p>; }\n'
    'function B() { return <p>b</p>; }\n'
    'export default A;\n'
    'export default B;\n',
    filename: 'dup_default.lah',
  );
  _expect('duplicate default fails', duplicateDefault.success, false);
  _expect(
    'duplicate default code',
    duplicateDefault.diagnostics.first.code,
    LahgErrorCodes.duplicateExport,
  );
  _expect(
    'duplicate default message',
    duplicateDefault.diagnostics.first.message.contains('duplicate export'),
    true,
  );
  _expect('failure ships no html', duplicateDefault.html, '');

  final duplicateNamed = compiler.compileDocument(
    'export const route = "/a";\nexport const route = "/b";\n'
    'function App() { return <p>{route}</p>; }\n'
    'export default App;\n',
    filename: 'dup_named.lah',
  );
  _expect('duplicate named fails', duplicateNamed.success, false);
  _expect(
    'duplicate named code',
    duplicateNamed.diagnostics.first.code,
    LahgErrorCodes.duplicateExport,
  );
  _expect(
    'duplicate named names the binding',
    duplicateNamed.diagnostics.first.message.contains('"route"'),
    true,
  );

  final duplicateFunction = compiler.compileDocument(
    'export function page() { return <p>1</p>; }\n'
    'export function page() { return <p>2</p>; }\n'
    'function App() { return <p>x</p>; }\n'
    'export default App;\n',
    filename: 'dup_fn.lah',
  );
  for (final (source, html) in [
    ('export default function App() { return <p>a</p>; }', '<p>a</p>'),
    ('export default function () { return <p>b</p>; }', '<p>b</p>'),
    (
      'export { App as default };\nfunction App() { return <p>c</p>; }',
      '<p>c</p>',
    ),
    (
      'const route = "/r"; const n = 1;\nexport { route, n as m, };\n'
          'export default function App() { return <p>{route}{m}</p>; }',
      '<p>/r1</p>',
    ),
  ]) {
    final result = compiler.compileDocument(source, filename: 'forms.lah');
    _expect('$source compiles', result.success, true);
    _expect('$source renders', result.html.contains(html), true);
  }
  for (final (source, message) in [
    ('export default function A() {}\nexport default A;', 'duplicate export'),
    ('export const a = 1;\nexport { a };', 'duplicate export'),
    ("export * from './b.lah';", 'name what is exported'),
    (
      "export { a } from './b.lah';\nexport { c as a } from './b.lah';",
      'duplicate export',
    ),
    (
      "export { default } from './b.lah';\nexport default 1;",
      'duplicate export',
    ),
    ('const a = -2 ** 2;', 'expected parentheses'),
  ]) {
    final result = compiler.compileDocument(source, filename: 'forms.lah');
    _expect('$source fails', result.success, false);
    _expect(
      '$source says why',
      result.diagnostics.first.message.contains(message),
      true,
    );
  }

  _expect('duplicate function export fails', duplicateFunction.success, false);
  _expect(
    'duplicate function code',
    duplicateFunction.diagnostics.first.code,
    LahgErrorCodes.duplicateExport,
  );

  final valid = compiler.compileDocument(
    'export const route = "/ok";\n'
    'export function page() { return <p>ok</p>; }\n'
    'function App() { return <p>{route}</p>; }\n'
    'export default App;\n',
    filename: 'valid_exports.lah',
  );
  _expect('distinct exports compile', valid.success, true);
  _expect('valid module renders', valid.html.contains('<p>/ok</p>'), true);

  // Route metadata is read from the AST, without evaluating the module.
  final metadata = ModuleMetadata.parse(
    "// export const route = '/comment';\n"
    "const route = '/not-exported';\n"
    'export const routes = [\n'
    "  { route: '/a' },\n"
    "  { route: '/b', file: 'views/b.lah' },\n"
    '];\n',
  );
  _expect(
    'module metadata lists exported routes only',
    [
      for (final route in metadata.routes)
        '${route.pattern} ${route.file} ${route.line}',
    ],
    ['/a null 4', '/b views/b.lah 5'],
  );
  Object? refused;
  try {
    ModuleMetadata.parse("export const route = '/a' + id;");
  } catch (error) {
    refused = error;
  }
  _expect('a computed route is refused', refused is LahgException, true);

  // Interpreter-level defense: a module assembled without the parser
  // (two default exports executed directly) still refuses to overwrite.
  final runtime = LahgRuntime(root: Directory.current.path);
  final evaluator = Evaluator(runtime);
  final module = LahgModule('/virtual/module.lah');
  var threw = false;
  try {
    evaluator.execAll(
      [
        ExportDefaultStatement(const IdentifierExpression('A')),
        ExportDefaultStatement(const IdentifierExpression('B')),
      ],
      module.scope,
      module,
      null,
    );
  } on LahgException catch (e) {
    threw = true;
    _expect(
      'runtime duplicate is detected',
      e.message.contains('duplicate export'),
      true,
    );
  }
  _expect('runtime duplicate throws', threw, true);
  _expect('first default wins', module.defaultName, 'A');
}

// ---------------------------------------------------------------------------
// Hydration payload (Phase 10)
// ---------------------------------------------------------------------------

void _hydration() {
  final empty = HydrationSerializer.empty();
  _expect('schema version is 1', HydrationPayload.schemaVersion, 1);
  _expect(
    'script id constant',
    HydrationPayload.scriptId,
    '__lahg_hydration__',
  );
  _expect('empty payload is empty', empty.isEmpty, true);
  _expect('empty payload has no script tag', empty.scriptTag(), '');
  _expect(
    'empty payload still carries the version',
    empty.toJson(),
    <String, Object?>{'version': 1, 'islands': <Object>[]},
  );

  final compiler = LahgCompiler();
  const counter = '''
function Counter() {
  const [count, setCount] = useState(0);
  return <button onClick={() => setCount(count + 1)}>count: {count}</button>;
}
export default Counter;
''';
  final result = compiler.compileDocument(counter, filename: 'counter.lah');
  _expect('counter compiles', result.success, true);

  final payload = result.hydration!;
  _expect('payload is not empty', payload.isEmpty, false);
  _expect('one island', payload.islands.length, 1);

  final island = payload.islands.single;
  _expect('island id matches the markup', island.id, 'island-1');
  _expect(
    'island component is root-relative',
    island.component,
    'counter.lah#1',
  );
  _expect('island state', island.state, <String, Object?>{'count': 0});
  _expect('click event derived', island.events, <String, List<String>>{
    'click': ['count'],
  });
  _expect('update source derived', island.updates, <String, String>{
    'count': 'count + 1',
  });
  _expect('no rpcs for a local handler', island.rpcs.isEmpty, true);
  _expect('no queries without services', island.queries.isEmpty, true);
  _expect('island is not static', island.isStatic, false);

  final json = payload.toJson();
  _expect('payload has version', json['version'], 1);
  _expect('payload has islands', (json['islands'] as List).length, 1);
  _expect('encode is stable', payload.encode(), payload.encode());
  _expect('the islands say it all', payload.scriptTag(), '');

  // Safe embedding: markup and JS line terminators can never break out of
  // the script element or the JSON grammar.
  final hostile =
      'function App() {\n'
      "  const [evil] = useState('</script><img src=x onerror=alert(1)>\u2028');\n"
      '  return <p>ok</p>;\n'
      '}\n'
      'export default App;\n';
  final hostileResult = compiler.compileDocument(
    hostile,
    filename: 'hostile.lah',
  );
  _expect('hostile state compiles', hostileResult.success, true);
  final embedded = hostileResult.hydration!.embeddableJson();
  _expect('no raw </script in payload', embedded.contains('</script'), false);
  _expect('no raw < in payload', embedded.contains('<'), false);
  _expect('no raw U+2028 in payload', embedded.contains('\u2028'), false);
  _expect('escape sequence present', embedded.contains(r'\u003c/script'), true);
  _expect('line terminator escaped', embedded.contains(r'\u2028'), true);
  _expect(
    'the state cannot leave its attribute',
    hostileResult.html.contains('<img'),
    false,
  );

  // A state value JSON cannot represent is degraded and reported.
  const degraded = '''
function App() {
  const [fn] = useState(() => 42);
  return <p>{typeof fn}</p>;
}
export default App;
''';
  final degradedResult = compiler.compileDocument(
    degraded,
    filename: 'degraded.lah',
  );
  _expect('degraded state compiles', degradedResult.success, true);
  _expect(
    'degraded state is reported',
    degradedResult.warnings.isNotEmpty,
    true,
  );
  _expect('payload still serializes', () {
    degradedResult.hydration!.encode();
    return true;
  }(), true);

  // Islands in creation order keep the payload deterministic.
  const twoIslands = '''
function A() { const [x] = useState(1); return <p>{x}</p>; }
function B() { const [y] = useState(2); return <p>{y}</p>; }
function App() { return <div><A /><B /></div>; }
export default App;
''';
  final first = LahgCompiler().compileDocument(twoIslands, filename: 'two.lah');
  final second = LahgCompiler().compileDocument(
    twoIslands,
    filename: 'two.lah',
  );
  _expect(
    'island order is deterministic',
    first.hydration!.encode(),
    second.hydration!.encode(),
  );
  _expect(
    'island ids are sequential',
    first.hydration!.islands.map((i) => i.id).toList(),
    ['island-1', 'island-2'],
  );

  // The payload describes what the page shows. What waits in a template
  // starts from its own marker once the browser copies it.
  const inBlocks = '''
function Counter({ from }) {
  const [n, setN] = useState(from);
  return <button onClick={() => setN(n + 1)}>{n}</button>;
}
function App() {
  const [open, setOpen] = useState(true);
  const [more, setMore] = useState(false);
  const [rows, setRows] = useState([1, 2]);
  return <main>
    {open && <Counter from={10} />}
    {more && <Counter from={20} />}
    {open ? <Counter from={30} /> : <Counter from={40} />}
    {rows.map((row) => <div key={row}>{open && <Counter from={50} />}</div>)}
    <button onClick={() => { setOpen(!open); setMore(!more); setRows([]); }}>x</button>
  </main>;
}
export default App;
''';
  final blocks = LahgCompiler().compileDocument(
    inBlocks,
    filename: 'blocks.lah',
  );
  _expect('islands in blocks compile', blocks.success, true);
  // Innermost templates first, until only what the page shows is left.
  final template = RegExp(
    r'<template\b[^>]*>(?:(?!<template\b).)*?</template>',
    dotAll: true,
  );
  var shown = blocks.html;
  while (template.hasMatch(shown)) {
    shown = shown.replaceAll(template, '');
  }
  Set<String> idsIn(String html) => {
    for (final match in RegExp('data-lahg-island="([^"]*)"').allMatches(html))
      match[1]!,
  };
  _expect('the page shows five islands', idsIn(shown).length, 5);
  _expect(
    'templates hold more',
    idsIn(blocks.html).length > idsIn(shown).length,
    true,
  );
  _expect(
    'the payload lists the islands the page shows',
    ({for (final i in blocks.hydration!.islands) i.id}.toList()..sort()),
    idsIn(shown).toList()..sort(),
  );
}

// ---------------------------------------------------------------------------
// Page assembly injection (Phase 11)
// ---------------------------------------------------------------------------

void _pageAssembly() {
  final compiler = LahgCompiler();

  const page = '''
function App() {
  const [n] = useState(0);
  return <p>{n}</p>;
}
export default App;
''';

  final withRuntime = compiler.compileDocument(
    page,
    filename: 'runtime.lah',
    options: const CompilerOptions(runtimeScriptUrl: '/_lahg/runtime.js'),
  );
  _expect(
    'runtime script tag emitted',
    withRuntime.html.contains(
      '<script defer src="/_lahg/runtime.js"></script>',
    ),
    true,
  );
  _expect(
    'runtime script comes before </body>',
    withRuntime.html.indexOf('runtime.js') <
        withRuntime.html.indexOf('</body>'),
    true,
  );

  final noRuntime = compiler.compileDocument(page, filename: 'noruntime.lah');
  _expect(
    'no script tag without runtimeScriptUrl',
    noRuntime.html.contains('runtime.js'),
    false,
  );

  final staticPage = compiler.compileDocument(
    'function App() { return <p>static</p>; }\nexport default App;\n',
    filename: 'static.lah',
    options: const CompilerOptions(runtimeScriptUrl: '/_lahg/runtime.js'),
  );
  _expect(
    'static page still gets the runtime',
    staticPage.html.contains('runtime.js'),
    true,
  );

  final disabled = compiler.compileDocument(
    page,
    filename: 'disabled.lah',
    options: const CompilerOptions(
      emitHydration: false,
      runtimeScriptUrl: '/_lahg/runtime.js',
    ),
  );
  _expect(
    'runtime still loads when hydration is off',
    disabled.html.contains('runtime.js'),
    true,
  );

  // Head options: explicit title, meta and link tags.
  final headed = compiler.compileDocument(
    'function App() { return <p>x</p>; }\nexport default App;\n',
    filename: 'headed.lah',
    options: const CompilerOptions(
      title: 'Explicit Title',
      meta: {'description': 'from options'},
      link: {'app': '/assets/app.css'},
      lang: 'id',
    ),
  );
  _expect(
    'explicit title wins',
    headed.html.contains('<title>Explicit Title</title>'),
    true,
  );
  _expect(
    'meta injected',
    headed.html.contains('<meta name="description" content="from options">'),
    true,
  );
  _expect(
    'link injected',
    headed.html.contains('<link rel="stylesheet" href="/assets/app.css">'),
    true,
  );
  _expect('lang applied', headed.html.contains('<html lang="id">'), true);

  // A component title still wins when no override is set.
  final hoisted = compiler.compileDocument(
    'function App() { return <div><title>From Component</title><p>x</p></div>; }\n'
    'export default App;\n',
    filename: 'hoisted.lah',
  );
  _expect(
    'component title hoisted',
    hoisted.html.contains('<title>From Component</title>'),
    true,
  );
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

String? _slice(String source, SourceSpan? span) {
  if (span == null) return null;
  return source.substring(span.start.offset, span.end.offset);
}

bool _throws(void Function() body) {
  try {
    body();
    return false;
  } on Object {
    return true;
  }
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
