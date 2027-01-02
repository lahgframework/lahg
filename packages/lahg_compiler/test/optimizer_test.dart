// Tests for what happens to a module between parsing and rendering: the
// optimizer's passes, the module graph and the module cache.
// Run with: dart run test/optimizer_test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

void main() {
  stdout.writeln('== optimizer and module cache');

  _section('Constant folding');
  _constantFolding();

  _section('Dead code elimination');
  _deadCode();

  _section('Static markup');
  _staticMarkup();

  _section('Optimized and unoptimized renders agree');
  _agreement();

  _section('Tree shaking');
  _treeShaking();

  _section('Module graph');
  _moduleGraph();

  _section('Module cache');
  _moduleCache();

  _section('Handlers and misplaced statements');
  _handlers();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) exitCode = 1;
}

void _section(String title) => stdout.writeln('\n-- $title');

void _check(String what, bool ok, [Object? detail]) {
  _checks++;
  if (ok) return;
  _failures++;
  stdout.writeln('FAIL $what${detail == null ? '' : '\n     $detail'}');
}

void _equal(String what, Object? actual, Object? expected) => _check(
  what,
  '$actual' == '$expected',
  'expected: $expected\n     actual:   $actual',
);

// ---------------------------------------------------------------------------
// Constant folding
// ---------------------------------------------------------------------------

/// `<expression>` after folding, as source.
String _fold(String source) {
  final statements = const ConstantFolding().statements(
    Parser('const x = $source;').parseProgram(),
  );
  final value = (statements.single as VariableDeclaration).initializer;
  return printExpression(value) ?? '<${value.runtimeType}>';
}

void _constantFolding() {
  const folded = {
    '1 + 2': '3',
    '2 * (3 + 4)': '14',
    '7 - 10': '-3',
    '-7 % 3': '-1',
    '1 / 4': '0.25',
    '"Hello" + " World"': '"Hello World"',
    '"n" + 1': '"n1"',
    '1 + 2 + "3"': '"33"',
    '1 === 1.0': 'true',
    '"a" < "b"': 'true',
    '!0': 'true',
    'typeof 1': '"number"',
    'typeof true': '"boolean"',
    'true ? a : b': 'a',
    '"" ? a : b': 'b',
    'true && a': 'a',
    'false && a()': 'false',
    '0 || a': 'a',
    'null ?? a': 'a',
    '0 ?? a': '0',
    r'`v${1 + 1}`': '"v2"',
    '(1 + 2) * a': '3 * a',
    '[1 + 1, a]': '[2, a]',
  };
  folded.forEach((source, expected) => _equal(source, _fold(source), expected));

  const kept = {
    // Evaluated for its effect, whatever the result would be.
    'a.b() && false': 'a.b() && false',
    'a + 1 + 2': 'a + 1 + 2',
    'a * 0': 'a * 0',
    'a === a': 'a === a',
    // No source form.
    '1 / 0': '1 / 0',
    '0 / 0': '0 / 0',
    '"a" * 1': '"a" * 1',
    '0 * -1': '0 * -1',
    '1000000000 * 1000000000': '1000000000 * 1000000000',
  };
  kept.forEach((source, expected) => _equal(source, _fold(source), expected));

  final program = Parser('const x = 1; const y = x + 1;').parseProgram();
  _check(
    'a module without constants comes back as it was',
    identical(const ConstantFolding().statements(program), program),
  );
  final spans = const ConstantFolding().statements(
    Parser('const x = 1 + 2;').parseProgram(),
  );
  final literal = (spans.single as VariableDeclaration).initializer;
  _equal(
    'the result keeps the place it came from',
    literal.span?.start.column,
    11,
  );
}

// ---------------------------------------------------------------------------
// Dead code elimination
// ---------------------------------------------------------------------------

/// The body of `function f()` after folding and elimination, by node type.
List<Statement> _body(String body, {String after = ''}) {
  final statements = DeadCodeElimination.run(
    const ConstantFolding().statements(
      Parser('function f(p) { $body } $after').parseProgram(),
    ),
  );
  return (statements.first as FunctionDeclaration).body;
}

void _deadCode() {
  _equal('if (false)', _body('if (false) { a(); } b();').length, 1);
  _equal(
    'if (1 > 2) else',
    (_body('if (1 > 2) { a(); } else { b(); c(); }').single as BlockStatement)
        .statements
        .length,
    2,
  );
  _equal('while (false)', _body('while (false) { a(); }').length, 0);
  _equal('after return', _body('return 1; a(); b();').length, 1);
  _equal('after throw', _body('throw "x"; a();').length, 1);
  _equal(
    'after the return of a taken branch',
    _body('if (true) { return 1; } a();').length,
    1,
  );
  _equal(
    'after break',
    (_body('while (p) { break; a(); }').single as WhileStatement).body.length,
    1,
  );
  _equal('bare literal', _body("'use strict'; a();").length, 1);
  _equal(
    'unused local',
    _body('const x = 1; const y = [x]; return p;').length,
    3,
  );
  _equal('unused local value', _body('const x = {a: 1}; return p;').length, 1);
  _equal(
    'locals that only used each other',
    _body('const x = 1; const y = () => x; return p;').length,
    1,
  );
  _equal('unused local function', _body('function g() {} return p;').length, 1);

  _equal('if with a variable', _body('if (p) { a(); }').length, 1);
  _equal(
    'do … while (false) runs once',
    _body('do { a(); } while (false)').length,
    1,
  );
  _equal('call', _body('const x = a(); return p;').length, 2);
  _equal(
    'a variable that may not exist',
    _body('const x = q; return p;').length,
    2,
  );
  _equal('state', _body('const [n, set] = useState(0); return p;').length, 2);
  _equal('used in a closure', _body('const x = 1; return () => x;').length, 2);
  _equal(
    'used as a tag',
    _body('const X = () => 1; return <X.Y />;').length,
    2,
  );
  _equal(
    'used as a default',
    _body('const x = 1; return (a = x) => a;').length,
    2,
  );

  final module = Parser('const a = 1; function b() {}').parseProgram();
  _check(
    'declarations of the module itself stay',
    identical(DeadCodeElimination.run(module), module),
  );
}

// ---------------------------------------------------------------------------
// Static markup
// ---------------------------------------------------------------------------

JsxElementNode _optimizedRoot(String jsx) {
  final runtime = LahgRuntime(root: Directory.current);
  final module = runtime.loadModuleSource(
    '${Directory.current.path}/x.lah',
    'export default () => $jsx;',
  );
  final closure = module.defaultExport! as FunctionClosure;
  return (closure.body as JsxExpression).element as JsxElementNode;
}

String _shape(JsxNode node) => switch (node) {
  JsxElementNode(:final name, :final openTag, :final children) =>
    '$name${openTag == null ? '' : '!'}(${children.map(_shape).join(' ')})',
  JsxFragmentNode(:final children) => '<>(${children.map(_shape).join(' ')})',
  JsxStaticNode(:final html) => '`$html`',
  JsxTextNode(:final text) => text.trim(),
  JsxExpressionContainerNode() => '{}',
};

void _staticMarkup() {
  const shapes = {
    '<p>a & b</p>': 'p!(`a &amp; b`)',
    '<div><b class="x">1</b><i>2</i></div>':
        'div!(`<b class="x">1</b><i>2</i>`)',
    '<div><b>1</b>{n}<i>2</i></div>': 'div!(`<b>1</b>` {} `<i>2</i>`)',
    '<div id={n}><b>1</b></div>': 'div(`<b>1</b>`)',
    '<div><b id={n}>1</b></div>': 'div!(b(`1`))',
    '<div><br/>{"<"}{1 + 1}{null}{true}</div>': 'div!(`<br>&lt;2`)',
    '<div><p style={{color: "red", marginTop: 4}} hidden>1</p></div>':
        'div!(`<p style="color: red; margin-top: 4px;" hidden="">1</p>`)',
    // A component may look at its children, and at whether there is one.
    '<Card><b>1</b></Card>': 'Card(b!(`1`))',
    '<div><Card><b>1</b></Card></div>': 'div!(Card(b!(`1`)))',
    '<div><button onClick={() => go()}>1</button></div>': 'div!(button(`1`))',
    '<div><b ref={r}>1</b></div>': 'div!(b(`1`))',
    '<div><b {...p}>1</b></div>': 'div!(b(`1`))',
    '<div><><b>1</b></></div>': 'div!(`<b>1</b>`)',
    '<ul>{list.map(x => <li><b>1</b>{x}</li>)}</ul>': 'ul!({})',
  };
  shapes.forEach(
    (jsx, expected) => _equal(jsx, _shape(_optimizedRoot(jsx)), expected),
  );
}

// ---------------------------------------------------------------------------
// Agreement
// ---------------------------------------------------------------------------

const _pages = {
  'static': '''
export default () => <main class="a" data-x={1}><h1>T &amp; "q" '</h1>
  <img src="/a.png" alt=""/><p style={{fontSize: 12}}>{'<b>'}</p></main>;''',
  'dead branches': '''
const DEBUG = false;
function Page() {
  const unused = {a: [1, 2]};
  if (false) { return <p>never</p>; }
  if (1 + 1 === 2) { const inner = 'x'; }
  while (false) { boom(); }
  return <p>{DEBUG ? 'debug' : 'release'}{true && <b>1</b>}</p>;
  boom();
}
export default Page;''',
  'components': '''
const Theme = createContext('light');
function Card({ title, children }) {
  return <section><h2>{title}</h2>{children}</section>;
}
function Themed() { return <i class={useContext(Theme)}>t</i>; }
export default () => <div>
  <Card title={'a' + 'b'}><p>one</p></Card>
  <Card title="c">text <b>two</b></Card>
  <Theme.Provider value="dark"><Themed /></Theme.Provider>
  <Themed />
</div>;''',
  'islands': '''
function Counter({ start }) {
  const [count, setCount] = useState(start);
  const [open, setOpen] = useState(false);
  return <div class="counter">
    <h3>Static</h3>
    <button onClick={() => setCount(count + (1 + 1))}>+</button>
    <button onClick={() => setOpen(!open)}>o</button>
    <span>{count}</span> text {count * 2} more
    {open && <p class="x">open <b>now</b></p>}
    {count > 1 ? <em>many</em> : <em>few</em>}
    <input value={count} type="text" />
    <textarea>{count}</textarea>
  </div>;
}
export default () => <main><h1>x</h1><Counter start={1 + 1} /><Counter start={5}/></main>;''',
  'lists': '''
function Todo() {
  const [items, setItems] = useState([{id: 1, t: 'a'}, {id: 2, t: '<b>'}]);
  return <section><p>List</p><ul>
    {items.map(item => <li key={item.id}><i>-</i>{item.t}</li>)}
  </ul></section>;
}
export default Todo;''',
  'raw html': '''
export default () => <div><p dangerouslySetInnerHTML={{__html: '<b>x</b>'}} />
  <script>{'let a = 1;'}</script><style>{'p > b { color: red }'}</style></div>;''',
};

const _failing = {
  'undefined variable': 'export default () => <p><b>1</b>{nope}</p>;',
  'thrown': '''
function P() { const x = 1; throw 'no ' + (1 + 1); }
export default P;''',
  'misplaced break': '''
function P() { if (true) { break; } return 1; }
export default P;''',
};

String _render(String source, {required bool optimize}) {
  final runtime = LahgRuntime(root: Directory.current, optimize: optimize);
  try {
    final result = runtime.renderModuleSourceResult(
      '${Directory.current.path}/page.lah',
      source,
    );
    return [result.html, result.css, ...result.warnings].join('\n');
  } on LahgException catch (error) {
    return 'error: $error at ${error.span}';
  }
}

void _agreement() {
  for (final MapEntry(:key, :value) in {..._pages, ..._failing}.entries) {
    final plain = _render(value, optimize: false);
    final optimized = _render(value, optimize: true);
    _check(
      '$key renders',
      _failing.containsKey(key) == plain.startsWith('error'),
      plain,
    );
    if (key == 'islands') {
      // Constants in handlers are folded before the browser gets them.
      _check('unfolded handler', plain.contains('count + (1 + 1)'), plain);
      _equal(key, optimized, plain.replaceAll('count + (1 + 1)', 'count + 2'));
      continue;
    }
    _equal(key, optimized, plain);
  }
}

// ---------------------------------------------------------------------------
// Tree shaking
// ---------------------------------------------------------------------------

ShakenModules _shake(
  Map<String, String> sources, {
  List<String> entries = const ['page.lah'],
  Set<String> named = const {},
}) => shakeModules(
  sources,
  entries: entries,
  resolve: (from, specifier) => specifier.replaceFirst('./', ''),
  isNamedElsewhere: named.contains,
);

void _treeShaking() {
  const page = """
import { Used, helper as h } from './lib.lah';
import Idle from './idle.lah';
import Styled from './styled.lah';
import Calls from './calls.lah';
import './effect.lah';

export const route = '/p';
const unused = { a: 1 };
const chained = () => unused;
const kept = make();
function make() { return 1; }

export default () => <Used>{h(1)}</Used>;
""";
  const sources = {
    'page.lah': page,
    'lib.lah':
        "const inner = 2;\n"
        "export const helper = (a) => a + inner;\n"
        "export function Used({ children }) { return <p>{children}</p>; }\n"
        "export function Unused() { return <Deep />; }\n"
        "import Deep from './deep.lah';\n"
        "const one = 1; const two = [inner];\n",
    'deep.lah': 'export default () => 1;',
    'idle.lah': 'export default () => <i>idle</i>;',
    'styled.lah': "import './styled.css'; export default () => 1;",
    'styled.css': 'p { color: red }',
    'calls.lah': 'const now = clock(); export default () => 1;',
    'effect.lah': 'export const nothing = 1;',
    'orphan.lah': "import './orphan.css'; export default () => 1;",
    'orphan.css': 'i { color: red }',
  };
  final shaken = _shake(sources);
  _equal('unreachable files', shaken.removedFiles, [
    'deep.lah',
    'idle.lah',
    'orphan.css',
    'orphan.lah',
  ]);
  _equal('unused names', shaken.removedNames, {
    'effect.lah': ['nothing'],
    'lib.lah': ['Unused', 'Deep', 'one'],
    'page.lah': ['Idle', 'unused', 'chained'],
  });
  final text = shaken.sources['page.lah']!;
  _check('a stylesheet is an effect', text.contains('import Styled'), text);
  _check('a call is one', text.contains('import Calls'), text);
  _check('a bare import stays', text.contains("import './effect.lah'"), text);
  _check('route stays', text.contains("export const route = '/p';"), text);
  _check('a call stays', text.contains('const kept = make();'), text);
  _equal(
    'every line stays where it was',
    text.split('\n').indexWhere((line) => line.contains('<Used>')),
    page.split('\n').indexWhere((line) => line.contains('<Used>')),
  );
  _equal(
    'the column too, on a shared line',
    shaken.sources['lib.lah']!.split('\n')[5].indexOf('const two'),
    15,
  );
  _equal('twice makes no difference', _shake(shaken.sources).removedNames, {});

  final named = _shake(
    sources,
    entries: ['page.lah', 'lib.lah', 'orphan.lah'],
    named: {'Unused'},
  );
  _equal('named by Dart code', named.removedFiles, ['idle.lah']);
  _check('its import too', named.sources['lib.lah']!.contains('import Deep'));

  final reexported = _shake({
    'page.lah': "import { X } from './a.lah'; export default X;",
    'a.lah': "import { X } from './b.lah';",
    'b.lah': 'const X = () => 1; const Y = 1;',
  });
  _equal('an import that is imported again', reexported.removedNames, {
    'b.lah': ['Y'],
  });

  final circle = _shake({
    'page.lah': "import { a } from './a.lah'; export default () => a();",
    'a.lah': "import { b } from './b.lah'; const a = () => b; const z = 1;",
    'b.lah': "import { a } from './a.lah'; const b = () => a;",
  });
  _equal('a circle', circle.removedNames, {
    'a.lah': ['z'],
  });

  final listed = _shake({
    'page.lah':
        "import { a, c } from './a.lah';\n"
        'export default function Page() { return <p>{a}{c}</p>; }',
    'a.lah':
        'export { a, b, d as c };\n'
        'const a = 1; const b = 2; const d = 3; const e = 4;',
  });
  _equal('names in a list of exports', listed.removedNames, {
    'a.lah': ['b', 'e'],
  });
  _check(
    'a default function stays',
    listed.sources['page.lah']!.contains('function Page()'),
  );

  final passedOn = _shake({
    'page.lah':
        "import Main, { a } from './all.lah'; export default () => Main(a);",
    'all.lah':
        "export { a } from './a.lah';\n"
        "export { b } from './b.lah';\n"
        "export { Main as default } from './main.lah';\n"
        "export { default as Other } from './styled.lah';\n"
        'const own = 1;',
    'a.lah': 'const a = 1; const x = 2;',
    'b.lah': 'const b = 1;',
    'main.lah': 'const Main = (a) => a; const y = 1;',
    'styled.lah': "import './s.css'; export default 1;",
    's.css': 'p {}',
  });
  _equal('names that are passed on', passedOn.removedNames, {
    'a.lah': ['x'],
    'all.lah': ['b', 'own'],
    'main.lah': ['y'],
  });
  _equal('their files, but for those with styles', passedOn.removedFiles, [
    'b.lah',
  ]);
  _equal(
    'nothing of the statement is left',
    passedOn.sources['all.lah']!.split('\n')[1],
    '',
  );

  final broken = _shake({
    'page.lah': "import { a } from './a.lah'; export default () => {",
    'a.lah': 'const a = 1; const b = 2;',
  });
  _equal(
    'a module that does not parse keeps its imports',
    broken.sources.length,
    2,
  );
}

// ---------------------------------------------------------------------------
// Module graph
// ---------------------------------------------------------------------------

void _moduleGraph() {
  final graph = ModuleGraph()
    ..add('a', 'b')
    ..add('b', 'c')
    ..add('d', 'c')
    ..add('e', 'f');
  _equal('A → B → C: C affects', graph.affectedBy(['c']), '[a, b, c, d]');
  _equal('B affects', graph.affectedBy(['b']), '[a, b]');
  _equal('nothing imports A', graph.affectedBy(['a']), '[a]');
  _equal('unknown file', graph.affectedBy(['z']), '[z]');
  _equal('closure', graph.closureOf('a'), '[a, b, c]');
  _equal('importers', graph.importersOf('c'), '[b, d]');
  _equal('imports', graph.importsOf('b'), '[c]');

  graph
    ..add('c', 'a')
    ..add('c', 'c');
  _equal('a circle ends', graph.affectedBy(['a']), '[a, b, c, d]');
  _equal('its closure too', graph.closureOf('b'), '[a, b, c]');

  graph.remove('b');
  _equal('removed module', graph.affectedBy(['c']), '[c, d]');
  graph.reset('b');
  _equal('read again without imports', graph.importsOf('b'), '[]');
  graph.clear();
  _equal('cleared', graph.modules, '[]');
}

// ---------------------------------------------------------------------------
// Module cache
// ---------------------------------------------------------------------------

void _moduleCache() {
  final folder = Directory.systemTemp.createTempSync('lahg_cache_');
  try {
    final root = LahgRuntime.normalizePath(folder.absolute.path);
    var tick = 0;
    void write(String name, String text) => File('$root/$name')
      ..writeAsStringSync(text)
      ..setLastModifiedSync(DateTime(2024).add(Duration(seconds: ++tick)));
    void writeAll() {
      write('c.css', '.c { color: red }');
      write('c.lah', "import './c.css'; export const label = 'one';");
      write(
        'b.lah',
        "import { label } from './c.lah';\nexport default () => <b>{label}</b>;",
      );
      write(
        'a.lah',
        "import B from './b.lah';\nexport default () => <main><B /></main>;",
      );
      write('other.lah', 'export default () => <i>other</i>;');
    }

    writeAll();
    final runtime = LahgRuntime(root: folder);
    String html(String page, [LahgRuntime? by]) =>
        (by ?? runtime).renderModuleResult(page).html;

    _equal('first render', html('a.lah'), '<main><b>one</b></main>');
    html('other.lah');
    final other = runtime.loadModule('other.lah');
    final a = runtime.loadModule('a.lah');
    final b = runtime.loadModule('b.lah');
    _check('nothing changed', identical(runtime.loadModule('a.lah'), a));
    _equal('imports', runtime.graph.importsOf('$root/c.lah'), ['$root/c.css']);

    write('c.lah', "import './c.css'; export const label = 'two';");
    _equal('C changed: A renders it', html('a.lah'), '<main><b>two</b></main>');
    _check('A was evaluated again', !identical(runtime.loadModule('a.lah'), a));
    _check('and B', !identical(runtime.loadModule('b.lah'), b));
    _check('Other was not', identical(runtime.loadModule('other.lah'), other));

    write('c.css', '.c { color: blue }');
    _check(
      'stylesheet change',
      runtime.renderModuleResult('a.lah').css.contains('blue'),
    );

    _equal(
      'same output as a clean compile',
      html('a.lah'),
      html('a.lah', LahgRuntime(root: folder, cacheModules: false)),
    );

    File('$root/c.lah').deleteSync();
    _check('a removed import is reported', _throws(() => html('a.lah')));
    write('c.lah', "export const label = 'back';");
    _equal('and picked up again', html('a.lah'), '<main><b>back</b></main>');
    _equal(
      'an import that went away is gone from the graph',
      runtime.graph.importsOf('$root/c.lah'),
      '[]',
    );

    write('b.lah', 'export default () => <b>{');
    _check('a syntax error is reported', _throws(() => html('a.lah')));
    _check('every time', _throws(() => html('a.lah')));
    write('b.lah', 'export default () => <b>fixed</b>;');
    _equal('until it is fixed', html('a.lah'), '<main><b>fixed</b></main>');

    // Circles.
    write(
      'x.lah',
      "import { y } from './y.lah'; export const x = 'x'; export default () => <p>{y()}</p>;",
    );
    write(
      'y.lah',
      "import * from './x.lah'; export const y = () => 'y1';".replaceFirst(
        "import * from './x.lah';",
        "import './x.lah';",
      ),
    );
    _equal('circular import', html('x.lah'), '<p>y1</p>');
    write('y.lah', "import './x.lah'; export const y = () => 'y2';");
    _equal('circular import, changed', html('x.lah'), '<p>y2</p>');

    // Without watching, only what is asked for is read again.
    writeAll();
    final still = LahgRuntime(root: folder, watchFiles: false);
    html('a.lah', still);
    html('other.lah', still);
    write('c.lah', "import './c.css'; export const label = 'three';");
    write('c.css', '.c { color: green }');
    _equal('not watching', html('a.lah', still), '<main><b>one</b></main>');
    _equal(
      'invalidate says what it dropped',
      still.invalidate(['$root/c.lah']),
      ['$root/a.lah', '$root/b.lah', '$root/c.lah'],
    );
    _equal(
      'and the next load reads it',
      html('a.lah', still),
      '<main><b>three</b></main>',
    );
    _check(
      'the stylesheet was not asked for',
      still.renderModuleResult('a.lah').css.contains('red'),
    );
    still.clearCache();
    _check(
      'clearing forgets everything',
      still.renderModuleResult('a.lah').css.contains('green'),
    );
  } finally {
    folder.deleteSync(recursive: true);
  }
}

bool _throws(void Function() body) {
  try {
    body();
    return false;
  } on Exception {
    return true;
  }
}

// ---------------------------------------------------------------------------
// Handlers and misplaced statements
// ---------------------------------------------------------------------------

String _print(String source) => printExpression(
  (Parser('const x = $source;').parseProgram().single as VariableDeclaration)
      .initializer,
)!;

void _handlers() {
  const sources = {
    '(count + 1) * 2': '(count + 1) * 2',
    'count + 1 * 2': 'count + 1 * 2',
    'a - (b - c)': 'a - (b - c)',
    '(a - b) - c': 'a - b - c',
    '(a || b) && c': '(a || b) && c',
    '!(a && b)': '!(a && b)',
    '(a ? b : c) + 1': '(a ? b : c) + 1',
    '(a + b).length': '(a + b).length',
    '-(-a)': '-(-a)',
  };
  sources.forEach(
    (source, expected) => _equal(source, _print(source), expected),
  );

  final html = _render('''
function C() {
  let [n, setN] = useState(3);
  return <button onClick={() => { n *= n + 1; }}>{n}</button>;
}
export default C;''', optimize: true);
  _check('compound assignment', html.contains('n * (n + 1)'), html);

  _check(
    'return outside of a function',
    _render('return 1;', optimize: false).contains('outside of a function'),
  );
  _check(
    'break outside of a loop',
    _render(
      'function P() { break; } export default P;',
      optimize: false,
    ).contains('outside of a loop'),
  );
}
