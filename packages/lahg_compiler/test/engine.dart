// Test harness for the lahg compiler engine (no external dependencies).
//
// Categories: happy path, negative, edge case, regression.
// Document rendering, routing and HTTP tests live in lahg_server.
// Run with: dart run test/test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  _section('Happy path');
  _happyPath();

  _section('Negative');
  await _negative();

  _section('Language extensions');
  _languageExtensions();

  _section('Hooks, context and islands');
  _islands();

  _section('Structural blocks (conditionals)');
  await _conditionalBlocks();

  _section('Structural blocks (each)');
  _eachBlocks();

  _section('UICycle (lifecycle state)');
  _uiCycle();

  _section('Async render');
  await _asyncRender();

  _section('RenderResult isolation');
  _renderResults();

  _section('Edge cases');
  _edgeCases();

  _section('Regression');
  _regression();

  _section('Cache invalidation');
  _cacheInvalidation();

  _section('Package imports — happy path');
  _packageHappyPath();

  _section('Package imports — negative');
  _packageNegative();

  _section('Package imports — edge cases');
  _packageEdgeCases();

  _section('Package imports — regression');
  _packageRegression();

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
    '% keeps the sign of its left side',
    runtime.renderJsx('<p>{-1 % 3}</p>'),
    '<p>-1</p>',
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

  final redClass = 'lahg${contentHash('color: red;')}';

  _expect(
    'css tagged template returns a content-hashed class',
    runtime.renderJsx('<p className={css`color: red;`}>x</p>'),
    '<p class="$redClass">x</p>',
  );

  _expect(
    'css tagged template registers a rule',
    runtime.css.render(),
    '.$redClass {color: red;}',
  );

  _expect(
    'the same declarations hash to the same class in any registry',
    CssRegistry().register('color: red;'),
    redClass,
  );

  _expect(
    'different declarations hash to different classes',
    CssRegistry().register('color: blue;') == redClass,
    false,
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

  _expect('css registry deduplicates', () {
    final registry = CssRegistry();
    registry.register('a { color: red; }');
    registry.register('a { color: red; }');
    return registry.render();
  }(), 'a { color: red; }');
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

  // Only .lah files are modules, whether they are there or not.
  final dir = Directory.systemTemp.createTempSync('lahg_foreign_');
  try {
    void write(String name, String text) =>
        File('${dir.path}/$name').writeAsStringSync(text);
    const component = 'export default () => <b>card</b>;';
    write('card.jsx', component);
    write('page.html', '<p>page</p>');
    write('card.lah', component);
    write('CARD2.LAH', component);
    for (final name in ['card.jsx', 'page.html', 'gone.jsx']) {
      _expectThrows(
        '$name is no module',
        () => LahgRuntime(root: dir.path).renderModule(name),
        (error) =>
            error is LahgException &&
            error.message.contains('$name is no .lah file'),
      );
      write('uses.lah', "import C from './$name';\nexport default () => <C/>;");
      _expectThrows(
        '$name cannot be imported',
        () => LahgRuntime(root: dir.path).renderModule('uses.lah'),
        (error) => error is LahgException && error.message.contains(name),
      );
    }
    for (final name in ['card.lah', 'CARD2.LAH']) {
      _expect(
        '$name is one',
        LahgRuntime(root: dir.path).renderModule(name),
        '<b>card</b>',
      );
    }
  } finally {
    dir.deleteSync(recursive: true);
  }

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
    () => _withTempModule('throw.lah', '''
function Bad() {
  throw 'boom';
}
export default Bad;
''', (runtime, path) => runtime.renderModule(path)),
    (error) => error is LahgException && error.message.contains('boom'),
  );

  _expectThrows(
    'missing imported stylesheet raises LahgException',
    () => _withTempModule('missing_css.lah', '''
import './nope.css';
export default <p>x</p>;
''', (runtime, path) => runtime.renderModule(path)),
    (error) => error is LahgException,
  );

  _expectThrows(
    'module without default export raises LahgException',
    () => _withTempModule('no_default.lah', '''
function App() {
  return <p>x</p>;
}
''', (runtime, path) => runtime.renderModule(path)),
    (error) => error is LahgException,
  );
}

// ---------------------------------------------------------------------------
// Language extensions: loops, destructuring, rest/spread, try, assignments
// ---------------------------------------------------------------------------

void _languageExtensions() {
  final runtime = LahgRuntime(root: Directory.current);

  _expect(
    'for / while / do-while with break and continue',
    _withTempModule('loops.lah', '''
function App() {
  let out = '';
  for (let i = 0; i < 5; i++) {
    if (i === 2) continue;
    if (i === 4) break;
    out += i;
  }
  let n = 0;
  while (n < 3) { n += 1; }
  let d = 0;
  do { d += 1; } while (d < 2);
  return <p>{out}-{n}-{d}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path)),
    '<p>013-3-2</p>',
  );

  _expect(
    'for...of and for...in',
    _withTempModule('iterate.lah', '''
function App() {
  const items = ['a', 'b', 'c'];
  let out = '';
  for (const item of items) out += item;
  const obj = { x: 1, y: 2 };
  let keys = '';
  for (const key in obj) keys += key;
  return <p>{out}/{keys}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path)),
    '<p>abc/xy</p>',
  );

  _expect(
    'destructuring declarations with defaults and renaming',
    _withTempModule('destructuring.lah', '''
function App() {
  const [a, b = 9] = [1];
  const { x, y: z } = { x: 5, y: 6 };
  return <p>{a}{b}{x}{z}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path)),
    '<p>1956</p>',
  );

  _expect(
    'object shorthand, rest parameters and spread arguments',
    _withTempModule('rest.lah', '''
function App() {
  const name = 'dunia';
  const greeting = { name };
  function total(...nums) {
    let sum = 0;
    for (const n of nums) sum += n;
    return sum;
  }
  const parts = [1, 2];
  return <p>{greeting.name} {total(...parts, 3)}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path)),
    '<p>dunia 6</p>',
  );

  _expect(
    'try / catch / finally',
    _withTempModule('trycatch.lah', '''
function App() {
  let msg = '';
  try {
    throw 'ups';
  } catch (error) {
    msg = error;
  } finally {
    msg += '!';
  }
  return <p>{msg}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path)),
    '<p>ups!</p>',
  );

  _expect(
    'assignment, update and logical assignment operators',
    _withTempModule('assign.lah', '''
function App() {
  let a = null;
  a ??= 'default';
  let b = 0;
  b ||= 'isi';
  let c = 'x';
  c &&= 'y';
  let count = 1;
  count++;
  --count;
  count += 4;
  return <p>{a}|{b}|{c}|{count}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path)),
    '<p>default|isi|y|5</p>',
  );

  _expect(
    'optional chaining short-circuits on null',
    runtime.renderJsx('<p>{null?.x ?? "kosong"}</p>'),
    '<p>kosong</p>',
  );

  _expect(
    'optional chaining still reads when the target exists',
    runtime.renderJsx('<p>{{ a: { b: 2 } }.a?.b}</p>'),
    '<p>2</p>',
  );

  _expect(
    'a block statement scopes its declarations',
    _withTempModule('block.lah', '''
function App() {
  let value = 'luar';
  {
    let value = 'dalam';
    value = value + '!';
  }
  return <p>{value}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path)),
    '<p>luar</p>',
  );

  _expectThrows(
    'await is rejected with a pointer to the async API',
    () => runtime.renderJsx('<p>{await load()}</p>'),
    (error) =>
        error is ParseException && '$error'.contains('renderModuleAsync'),
  );

  _expectThrows(
    'async functions are rejected with a helpful message',
    () => runtime.renderJsx('<p>{async () => 1}</p>'),
    (error) => error is ParseException && '$error'.contains('Dart'),
  );
}

// ---------------------------------------------------------------------------
// Hooks, context API and islands
// ---------------------------------------------------------------------------

void _islands() {
  final counter = _withTempModule('counter.lah', '''
function Counter() {
  const [count, setCount] = useState(0);
  return <button onClick={() => setCount(count + 1)}>{count}</button>;
}
export default Counter;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'stateful component marks its root element as an island',
    counter.contains('data-lahg-island="island-1"'),
    true,
  );
  _expect(
    'initial state is serialised into the markup',
    counter.contains('data-lahg-state="{&quot;count&quot;:0}"'),
    true,
  );
  _expect(
    'a handler derives a declarative update',
    counter.contains(
      'data-lahg-update="{&quot;count&quot;:&quot;count + 1&quot;}"',
    ),
    true,
  );
  _expect(
    'the handler is bound to its DOM event',
    counter.contains('data-lahg-on="{&quot;click&quot;:[&quot;count&quot;]}"'),
    true,
  );
  _expect(
    'a single state child becomes an auto binding',
    counter.contains('data-lahg-bind="count"'),
    true,
  );
  _expect(
    'the counter still renders its current value',
    counter.endsWith('>0</button>'),
    true,
  );

  final mixed = _withTempModule('mixed.lah', '''
function Mixed() {
  const [q, setQ] = useState(0);
  return (
    <div>
      <p>count: {q} items</p>
      <p>{1 + 1} static</p>
      <p>{q > 0 && <b>yes</b>} tail</p>
      <p>{q}</p>
      <textarea>pre{q}post</textarea>
    </div>
  );
}
export default Mixed;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'a reactive child among static text gets its own span binding',
    mixed.contains('count: <span data-lahg-bind="q">0</span> items'),
    true,
  );
  _expect(
    'a static expression among children is not wrapped',
    mixed.contains('>2 static</p>'),
    true,
  );
  _expect(
    'a JSX-containing expression stays unwrapped (no binding source)',
    !mixed.contains('<span data-lahg-bind="q > 0'),
    true,
  );
  _expect(
    'a lone expression child still binds on the host element',
    mixed.contains('<p data-lahg-bind="q">0</p>'),
    true,
  );
  _expect(
    'raw-text elements never get a span wrapper',
    mixed.contains('<textarea>pre0post</textarea>') &&
        !mixed.contains('<textarea>pre<span'),
    true,
  );

  final remote = _withTempModule('remote.lah', '''
function Remote() {
  const [count, setCount] = useState(0);
  return (
    <div>
      <button onClick={() => rpc('counter.sync', {count: count})}>{count}</button>
      <button onClick={() => { setCount(count + 1); rpc('counter.push', {}); }}>push</button>
    </div>
  );
}
export default Remote;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'rpc() derives a data-lahg-rpc binding with the action name',
    remote.contains('data-lahg-rpc=') && remote.contains('counter.sync'),
    true,
  );
  _expect(
    'the args travel as source, to evaluate against live state',
    remote.contains('&quot;args&quot;:&quot;{count'),
    true,
  );
  _expect(
    'rpc() owns its event — no local update is derived for it',
    remote.contains('counter.push') &&
        !remote.contains('data-lahg-on') &&
        !remote.contains('data-lahg-update'),
    true,
  );

  // service('name').method(args) compiles to the same data-lahg-rpc shape.
  final svc = _withTempModule('service.lah', '''
function Svc() {
  const [count, setCount] = useState(0);
  return (
    <div>
      <button onClick={() => service('todos').toggle({id: count})}>{count}</button>
      <button onClick={() => service('auth').login({user: count})}>login</button>
    </div>
  );
}
export default Svc;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'service() derives a data-lahg-rpc binding with name.method action',
    svc.contains('data-lahg-rpc=') &&
        svc.contains('todos.toggle') &&
        svc.contains('auth.login'),
    true,
  );
  _expect(
    'service() args travel as source, like rpc()',
    svc.contains('&quot;args&quot;:&quot;{id'),
    true,
  );
  _expect(
    'service() owns its event — no local update is derived for it',
    svc.contains('todos.toggle') &&
        !svc.contains('data-lahg-on') &&
        !svc.contains('data-lahg-update'),
    true,
  );

  // A last argument names the setters for the outcome.
  final outcome = _withTempModule('outcome.lah', '''
function Notes() {
  const [note, setNote] = useState(null);
  const [problem, setProblem] = useState(null);
  const [saving, setSaving] = useState(false);
  return (
    <div>
      <button onClick={() => rpc('notes.add', {id: 1}, {data: setNote, error: setProblem, busy: setSaving})}>{saving}</button>
      <button onClick={() => service('notes').drop({id: 1}, {error: setProblem})}>x</button>
      <button onClick={() => rpc('notes.bad', {id: 1}, {data: note})}>x</button>
      <button onClick={() => rpc('notes.worse', {id: 1}, {other: setNote})}>x</button>
    </div>
  );
}
export default Notes;
''', (runtime, path) => runtime.renderModule(path));
  final payloads = outcome.replaceAll('&quot;', '"');
  _expect(
    'rpc() names the state keys receiving the outcome',
    payloads.contains('"data":"note","error":"problem","busy":"saving"'),
    true,
  );
  _expect(
    'service() takes the same outcome setters',
    payloads.contains('"action":"notes.drop"') &&
        payloads.contains('"error":"problem"}}'),
    true,
  );
  _expect(
    'anything but a setter there drops the binding',
    payloads.contains('notes.bad') || payloads.contains('notes.worse'),
    false,
  );

  // Handlers inside a list read its item, on the server's rows and in the
  // template new rows are made from; the payload describes neither.
  final rows = _withTempModule('rows.lah', '''
function Rows() {
  const [notes, setNotes] = useState([{id: 7}]);
  const [picked, setPicked] = useState(0);
  return (
    <ul>
      {notes.map((note, i) => (
        <li key={note.id}>
          <button onClick={() => rpc('notes.drop', {id: note.id, at: i})}>x</button>
          <b onClick={() => setPicked(note.id)}>y</b>
          <i onClick={() => rpc('notes.bad', {id: other.id})}>z</i>
        </li>
      ))}
    </ul>
  );
}
export default Rows;
''', (runtime, path) => runtime.renderModule(path)).replaceAll('&quot;', '"');
  _expect(
    'handlers in a list may read the item and the index',
    (
      '"args":"{id: note.id, at: i}"'.allMatches(rows).length,
      '{"picked":"note.id"}'.allMatches(rows).length,
      rows.contains('notes.bad'),
    ),
    (2, 2, false),
  );

  final plain = _withTempModule('plain.lah', '''
function App() {
  return <p>halo</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'stateless components get no island marker',
    plain.contains('data-lahg-island'),
    false,
  );

  final fragment = _withTempModule('fragment_island.lah', '''
function Frag() {
  const [open] = useState(true);
  return <><span>a</span><span>b</span></>;
}
export default Frag;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'a fragment island is wrapped in a marker element',
    fragment.startsWith('<div data-lahg-island="island-1"') &&
        fragment.endsWith('</div>'),
    true,
  );

  final search = _withTempModule('search.lah', '''
function Search() {
  const [query, setQuery] = useState('');
  return <input value={query} onChange={(event) => setQuery(event.target.value)} />;
}
export default Search;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'a stateful value attribute becomes an auto binding',
    search.contains('data-lahg-value="query"'),
    true,
  );
  _expect(
    r'the handler parameter is renamed to $event',
    search.contains(r'&quot;$event.target.value&quot;'),
    true,
  );

  final themed = _withTempModule('theme.lah', '''
const Theme = createContext('terang');
function Inner() {
  const value = useContext(Theme);
  return <b>{value}</b>;
}
function App() {
  return <Theme.Provider value="gelap"><Inner /></Theme.Provider>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'a Provider supplies the value to useContext',
    themed,
    '<b>gelap</b>',
  );

  final themeDefault = _withTempModule('theme_default.lah', '''
const Theme = createContext('terang');
function Inner() {
  return <b>{useContext(Theme)}</b>;
}
export default Inner;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'useContext falls back to the default value',
    themeDefault,
    '<b>terang</b>',
  );

  final hooks = _withTempModule('hooks.lah', '''
function Form() {
  const id = useId();
  const label = useMemo(() => 'Label', []);
  const box = useRef('awal');
  return <label htmlFor={id}>{label}-{box.current}</label>;
}
export default Form;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'useId, useMemo and useRef work during render',
    hooks,
    '<label for=":r1:">Label-awal</label>',
  );

  final effects = <String>[];
  _withTempModule(
    'effect.lah',
    '''
function App() {
  const [n] = useState(0);
  useEffect(() => { record('run'); }, []);
  return <p>{n}</p>;
}
export default App;
''',
    (runtime, path) {
      runtime.renderModuleResult(
        path,
        globals: {
          'record': (List<Object?> args) {
            effects.add('${args.first}');
            return null;
          },
        },
      );
    },
  );
  _expect('useEffect runs after the render', effects, <String>['run']);

  final warned = _withTempModule('warned.lah', '''
function reversed(text) {
  let out = '';
  for (const char of text.split('')) out = char + out;
  return out;
}
function Bad() {
  const [q, setQ] = useState('ab');
  return <button onClick={() => setQ(reversed(q))}>{q}</button>;
}
export default Bad;
''', (runtime, path) => runtime.renderModuleResult(path));
  _expect(
    'handlers the browser cannot evaluate are reported as warnings',
    warned.warnings.isNotEmpty,
    true,
  );
  _expect(
    'the island is still rendered when a handler cannot be derived',
    warned.html.contains('data-lahg-island'),
    true,
  );

  final manual = _withTempModule('manual.lah', '''
function Manual() {
  const [count, setCount] = useState(0);
  return <button onClick={() => setCount(count + 1)} data-lahg-update="custom">{count}</button>;
}
export default Manual;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'manual data-lahg attributes win over derived ones',
    manual.contains('data-lahg-on'),
    false,
  );

  final isolated = _withTempModule('island_result.lah', '''
function Counter() {
  const [count, setCount] = useState(0);
  return <button onClick={() => setCount(count + 1)}>{count}</button>;
}
export default Counter;
''', (runtime, path) => runtime.renderModuleResult(path));
  _expect(
    'RenderResult reports the island state',
    isolated.state,
    <String, Map<String, Object?>>{
      'island-1': <String, Object?>{'count': 0},
    },
  );
  _expect(
    'RenderResult reports no warnings for a clean island',
    isolated.warnings,
    <String>[],
  );

  final callbackHook = _withTempModule('use_callback.lah', '''
function App() {
  const fn = useCallback(() => 42, []);
  return <p>{fn()}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect('useCallback returns stable callable', callbackHook, '<p>42</p>');

  final reducerHook = _withTempModule('use_reducer.lah', r'''
function App() {
  function reducer(state, action) { return state + action; }
  const [count, dispatch] = useReducer(reducer, 1);
  return <p>{count}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModuleResult(path));
  _expect(
    'useReducer renders initial state',
    reducerHook.html.contains('>1</p>'),
    true,
  );
  _expect(
    'useReducer registers island state',
    reducerHook.state,
    <String, Map<String, Object?>>{
      'island-1': <String, Object?>{'count': 1},
    },
  );

  final layoutEffect = <String>[];
  _withTempModule(
    'layout_effect.lah',
    '''
function App() {
  useLayoutEffect(() => { record('layout'); }, []);
  return <p>ok</p>;
}
export default App;
''',
    (runtime, path) {
      runtime.renderModuleResult(
        path,
        globals: {
          'record': (List<Object?> args) {
            layoutEffect.add('${args.first}');
            return null;
          },
        },
      );
    },
  );
  _expect('useLayoutEffect runs like effect on SSR', layoutEffect, <String>[
    'layout',
  ]);

  final extraHooks = _withTempModule('extra_hooks.lah', '''
function App() {
  const v = useDeferredValue('hello');
  useDebugValue(v);
  const [pending, start] = useTransition();
  return <p>{v}-{pending ? 'yes' : 'no'}</p>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'useDeferredValue/useDebugValue/useTransition work',
    extraHooks,
    '<p>hello-no</p>',
  );
}

// ---------------------------------------------------------------------------
// Async render: Futures resolved at render boundaries
// ---------------------------------------------------------------------------

Future<void> _asyncRender() async {
  final runtime = LahgRuntime(root: Directory.current);

  _expect(
    'async globals are awaited before rendering',
    (await runtime.renderJsxResultAsync(
      '<p>{user.name}</p>',
      globals: {
        'user': Future.value({'name': 'Ayu'}),
      },
    )).html,
    '<p>Ayu</p>',
  );

  _expect(
    'expression containers may yield a Future',
    await runtime.renderJsxAsync(
      '<p>{pending()}</p>',
      globals: {'pending': (List<Object?> args) => Future.value('nanti')},
    ),
    '<p>nanti</p>',
  );

  _expectThrows(
    'the synchronous renderer rejects async values with a clear error',
    () => runtime.renderJsx(
      '<p>{pending()}</p>',
      globals: {'pending': (List<Object?> args) => Future.value('nanti')},
    ),
    (error) => error is LahgException && '$error'.contains('renderModuleAsync'),
  );

  final dir = _tempDir();
  try {
    File('${dir.path}${Platform.pathSeparator}async.lah').writeAsStringSync('''
function App() {
  return loadName();
}
export default App;
''');
    final asyncRuntime = LahgRuntime(root: dir.path);
    _expect(
      'a component may return a Future',
      await asyncRuntime.renderModuleAsync(
        'async.lah',
        globals: {'loadName': (List<Object?> args) => Future.value('Budi')},
      ),
      'Budi',
    );

    _expect(
      'renderModuleResultAsync isolates its CSS',
      (await asyncRuntime.renderModuleResultAsync(
        'async.lah',
        globals: {'loadName': (List<Object?> args) => Future.value('Budi')},
      )).css,
      '',
    );

    File('${dir.path}${Platform.pathSeparator}async_mixed.lah')
        .writeAsStringSync('''
function Counter() {
  const [count, setCount] = useState(0);
  return <p>total: {count} left</p>;
}
export default Counter;
''');
    _expect(
      'the async renderer wraps reactive children too',
      (await asyncRuntime.renderModuleAsync('async_mixed.lah'))
          .contains('total: <span data-lahg-bind="count">0</span> left'),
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
// UICycle: lifecycle-based state (replaces React-style hooks)
// ---------------------------------------------------------------------------

Future<void> _conditionalBlocks() async {
  final showFalse = _withTempModule('show_false.lah', r'''
function App() {
  const [on, setOn] = useState(false);
  return <div>{on && <p className="yes">YES</p>}</div>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    '&& false renders no live branch but emits template',
    showFalse.contains('<!--lahg:block:island-1-b0-->') &&
        showFalse.contains('<!--/lahg:block-->') &&
        showFalse.contains(
          '<template data-lahg-block="if" data-lahg-block-id="island-1-b0" '
          'data-lahg-test="on" data-lahg-kind="show" data-lahg-branch="1">',
        ) &&
        !showFalse.contains('<p class="yes">YES</p></div>'),
    true,
  );

  final showTrue = _withTempModule('show_true.lah', r'''
function App() {
  const [on, setOn] = useState(true);
  return <div>{on && <p className="yes">YES</p>}</div>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    '&& true renders live branch and template',
    showTrue.contains(
          '<!--lahg:block:island-1-b0--><p class="yes">YES</p><template',
        ) &&
        showTrue.contains('data-lahg-kind="show"'),
    true,
  );

  final ternary = _withTempModule('ternary.lah', r'''
function App() {
  const [on, setOn] = useState(true);
  return <div>{on ? <span className="a">A</span> : <span className="b">B</span>}</div>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'ternary renders live branch and both templates',
    ternary.contains(
          '<!--lahg:block:island-1-b0--><span class="a">A</span><template',
        ) &&
        ternary.contains('data-lahg-kind="ternary" data-lahg-branch="0">') &&
        ternary.contains(
          'data-lahg-branch="1"><span class="b">B</span></template><!--/lahg:block-->',
        ),
    true,
  );

  final fallback = _withTempModule('cond_fallback.lah', r'''
function App() {
  const [on, setOn] = useState(false);
  return <div>{[on].reduce((a, x) => a || x, false) && <p className="yes">YES</p>}</div>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'non-printable test falls back to static (no block markers)',
    !fallback.contains('lahg:block:') &&
        !fallback.contains('data-lahg-block="if"'),
    true,
  );

  final unsafe = _withTempModule('unsafe.lah', r'''
function App() {
  const [user, setUser] = useState(null);
  return <div>{user && <b>{user.name}</b>}</div>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'null-guard conditional renders without crash (block emitted)',
    unsafe.contains('<!--lahg:block:island-1-b0-->') &&
        unsafe.contains('data-lahg-test="user"') &&
        unsafe.contains('<!--/lahg:block-->'),
    true,
  );

  final crashy = _withTempModule('crashy.lah', r'''
function App() {
  const [on, setOn] = useState(false);
  return <div>{on && <b>{missing.value}</b>}</div>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'template render failure degrades to static (no crash)',
    !crashy.contains('lahg:block:') &&
        crashy.contains('data-lahg-island="island-1"'),
    true,
  );
}

void _eachBlocks() {
  final list = _withTempModule('list.lah', r'''
function App() {
  const [items, setItems] = useState([{id: 1, name: 'A'}, {id: 2, name: 'B'}]);
  return <ul>{items.map((item) => <li key={item.id}>{item.name}</li>)}</ul>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'each block emits markers',
    list.contains('<!--lahg:each:island-1-b0-->') &&
        list.contains('<!--/lahg:each:island-1-b0-->'),
    true,
  );
  _expect(
    'each block emits keyed item attr',
    list.contains('data-lahg-k="1"') && list.contains('data-lahg-k="2"'),
    true,
  );
  _expect(
    'each block emits template',
    list.contains('<template data-lahg-block="each"') &&
        list.contains('data-lahg-each="items"') &&
        list.contains('data-lahg-item="item"') &&
        list.contains('data-lahg-key="item.id"'),
    true,
  );
  _expect(
    'each item has scoped bind',
    list.contains('data-lahg-bind="item.name"'),
    true,
  );

  final noKey = _withTempModule('list_nokey.lah', r'''
function App() {
  const [items, setItems] = useState(['x', 'y']);
  return <ul>{items.map((item) => <li>{item}</li>)}</ul>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'each without key still emits block',
    noKey.contains('data-lahg-block="each"') &&
        noKey.contains('data-lahg-each="items"'),
    true,
  );
  _expect(
    'each without key omits key attr',
    noKey.contains('data-lahg-key='),
    false,
  );
  _expect(
    'each without key has index fallback keys',
    noKey.contains('data-lahg-k="0"') && noKey.contains('data-lahg-k="1"'),
    true,
  );

  final badSource = _withTempModule('list_bad.lah', r'''
function App() {
  const items = [1, 2];
  return <ul>{items.map((item) => <li key={item}>{item}</li>)}</ul>;
}
export default App;
''', (runtime, path) => runtime.renderModule(path));
  _expect(
    'non-state map source does not emit each block',
    badSource.contains('data-lahg-block="each"'),
    false,
  );
}

void _uiCycle() {
  // --- cycle.state() ---
  final stateful = _withTempModule('cycle_state.lah', '''
function Counter(props, cycle) {
  const count = cycle.state(0);
  return <button onClick={() => count.set(count.value + 1)}>{count.value}</button>;
}
export default Counter;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.state() creates an island',
    stateful.contains('data-lahg-island="island-1"'),
    true,
  );
  _expect(
    'cycle.state() serialises initial value',
    stateful.contains('data-lahg-state="{&quot;count&quot;:0}"'),
    true,
  );
  _expect(
    'cycle.state() renders current value',
    stateful.endsWith('>0</button>'),
    true,
  );

  // --- cycle.state() with explicit key ---
  final keyed = _withTempModule('cycle_keyed.lah', '''
function Counter(props, cycle) {
  const count = cycle.state(42, {key: 'count'});
  return <span>{count.value}</span>;
}
export default Counter;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.state({key}) uses the explicit key',
    keyed.contains('data-lahg-state="{&quot;count&quot;:42}"'),
    true,
  );

  // --- cycle.state().set() in handler ---
  final setter = _withTempModule('cycle_set.lah', '''
function Counter(props, cycle) {
  const count = cycle.state(0);
  return <button onClick={() => count.set(99)}>{count.value}</button>;
}
export default Counter;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.state().set() derives an update',
    setter.contains('data-lahg-update'),
    true,
  );

  // --- cycle.state().update() ---
  final updater = _withTempModule('cycle_update.lah', '''
function Counter(props, cycle) {
  const count = cycle.state(10);
  return <button onClick={() => count.update((prev) => prev + 5)}>{count.value}</button>;
}
export default Counter;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.state().update() renders initial value',
    updater.contains('>10</button>'),
    true,
  );

  // --- cycle.memo() ---
  final memoized = _withTempModule('cycle_memo.lah', '''
function Double(props, cycle) {
  const value = props.value || 0;
  const doubled = cycle.memo(() => value * 2, [value]);
  return <span>{doubled}</span>;
}
export default Double;
''', (runtime, path) => runtime.renderModule(path, props: {'value': 21}));

  _expect(
    'cycle.memo() computes and renders',
    memoized.contains('>42</span>'),
    true,
  );

  // --- cycle.ref() ---
  final refComp = _withTempModule('cycle_ref.lah', '''
function Input(props, cycle) {
  const inputRef = cycle.ref(null);
  return <input ref={inputRef} />;
}
export default Input;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.ref() renders without error',
    refComp.contains('<input'),
    true,
  );

  // --- cycle.id() ---
  final idComp = _withTempModule('cycle_id.lah', '''
function Labeled(props, cycle) {
  const id = cycle.id();
  return <label htmlFor={id}>Name</label>;
}
export default Labeled;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.id() produces a deterministic id',
    idComp.contains('for=":r'),
    true,
  );

  // --- cycle.query() with sync result ---
  final querySync = _withTempModule('cycle_query_sync.lah', '''
function Data(props, cycle) {
  const result = cycle.query(() => ({items: [1, 2, 3]}), []);
  if (result.isBusy) return <p>loading...</p>;
  if (result.isError) return <p>error</p>;
  return <ul>{result.data.items.map(i => <li>{i}</li>)}</ul>;
}
export default Data;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.query() with sync result renders success',
    querySync.contains('>1</li>') &&
        querySync.contains('>2</li>') &&
        querySync.contains('>3</li>') &&
        querySync.contains('data-lahg-each="result.data.items"'),
    true,
  );

  // --- cycle.query() with error ---
  final queryError = _withTempModule('cycle_query_error.lah', '''
function Data(props, cycle) {
  const result = cycle.query(() => { throw 'boom'; }, []);
  if (result.isError) return <p>failed: {result.error}</p>;
  return <p>ok</p>;
}
export default Data;
''', (runtime, path) => runtime.renderModule(path));

  _expect('cycle.query() catches errors', queryError.contains('failed:'), true);

  // --- cycle.effect() runs after render ---
  final effectLogs = <String>[];
  final withEffect = _withTempModule(
    'cycle_effect.lah',
    '''
function Tracked(props, cycle) {
  const count = cycle.state(0);
  cycle.effect(() => {
    logEffect(count.value);
  }, [count.value]);
  return <span>{count.value}</span>;
}
export default Tracked;
''',
    (runtime, path) => runtime.renderModule(
      path,
      globals: {
        'logEffect': (List<Object?> args) {
          effectLogs.add('${args.first}');
          return null;
        },
      },
    ),
  );

  _expect(
    'cycle.effect() runs after render',
    effectLogs.isNotEmpty && effectLogs.first == '0',
    true,
  );
  _expect(
    'cycle.effect() component still renders',
    withEffect.contains('>0</span>'),
    true,
  );

  // --- backward compatibility: useState still works ---
  final legacy = _withTempModule('legacy_hooks.lah', '''
function Legacy() {
  const [count, setCount] = useState(0);
  return <button onClick={() => setCount(count + 1)}>{count}</button>;
}
export default Legacy;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'useState still works alongside cycle',
    legacy.contains('data-lahg-island') && legacy.contains('>0</button>'),
    true,
  );

  // --- component without cycle parameter still works ---
  final noCycle = _withTempModule('no_cycle.lah', '''
function Simple() {
  return <p>halo</p>;
}
export default Simple;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'component without cycle parameter works',
    noCycle.contains('<p>halo</p>'),
    true,
  );

  // --- cycle.service() ---
  final serviceComp = _withTempModule('cycle_service.lah', '''
function Todos(props, cycle) {
  const stub = cycle.service('todos');
  return <p>service: {stub.name}</p>;
}
export default Todos;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.service() returns a stub with the service name',
    serviceComp.contains('service: todos'),
    true,
  );

  // --- cycle.service().call() with cycle.query() handles the Future ---
  final serviceCall = _withTempModule('cycle_service_call.lah', '''
function Todos(props, cycle) {
  const stub = cycle.service('todos');
  const result = cycle.query(() => stub.call('list', {page: 1}), []);
  if (result.isBusy) return <p>loading...</p>;
  return <p>result: {result.data}</p>;
}
export default Todos;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.service().call() with cycle.query() renders busy state on server',
    serviceCall.contains('loading'),
    true,
  );
  _expect(
    'cycle.service().call() emits data-lahg-query for browser',
    serviceCall.contains('data-lahg-query'),
    true,
  );
}

// ---------------------------------------------------------------------------
// RenderResult: per-render CSS, warnings and state
// ---------------------------------------------------------------------------

void _renderResults() {
  final runtime = LahgRuntime(root: Directory.current);

  final first = runtime.renderJsxResult(
    '<p className={css`color: red;`}>x</p>',
  );
  _expect('a result carries its own CSS', first.css.isNotEmpty, true);
  _expect(
    'a result carries a ready-made style tag',
    first.styleTag().startsWith('<style>'),
    true,
  );
  _expect(
    'a result carries the island state map',
    first.state,
    <String, Map<String, Object?>>{},
  );

  final second = runtime.renderJsxResult('<p>y</p>');
  _expect(
    'a later render does not see the previous render CSS',
    second.css,
    '',
  );

  runtime.renderJsx('<p>{who}</p>', globals: {'who': 'sementara'});
  _expectThrows(
    'globals do not leak into the next render',
    () => runtime.renderJsx('<p>{who}</p>'),
    (error) => error is LahgException,
  );

  _expect(
    'globals are visible inside component bodies',
    _withTempModule('globals.lah', '''
function Greeting() {
  return <p>{who}</p>;
}
export default Greeting;
''', (runtime, path) => runtime.renderModule(path, globals: {'who': 'Rina'})),
    '<p>Rina</p>',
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
    _withTempModule('null_component.lah', '''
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
    _withTempModule('string_component.lah', '''
function Text() {
  return 'a & b';
}
export default Text;
''', (runtime, path) => runtime.renderModule(path)),
    'a &amp; b',
  );

  _expect(
    'dangerouslySetInnerHTML injects raw markup',
    runtime.renderJsx(
      '<div dangerouslySetInnerHTML={{ __html: \'<b>ok</b>\' }} />',
    ),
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
    _withTempModule('destructure.lah', '''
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
  _expect('fragment closing tag', runtimeOf().renderJsx('<>only</>'), 'only');

  // 5. Module paths must not be doubled when the root is relative, and named
  //    imports must resolve cross-module components.
  _expect('relative module paths resolve exactly once', () {
    final dir = _tempDir();
    File('${dir.path}/leaf.lah')
        .writeAsStringSync('function Leaf() {\n  return <b>leaf</b>;\n}\n');
    File('${dir.path}/root.lah').writeAsStringSync('''
import { Leaf } from './leaf.lah';
export default <div><Leaf /></div>;
''');
    final runtime = LahgRuntime(root: dir.path);
    return runtime.renderModule('root.lah');
  }(), '<div><b>leaf</b></div>');

  _expectThrows(
    'importing a non-existent named export raises LahgException',
    () {
      final dir = _tempDir();
      File('${dir.path}/m.lah').writeAsStringSync('export default <p>x</p>;');
      File('${dir.path}/n.lah').writeAsStringSync('''
import { Missing } from './m.lah';
export default <div>{Missing}</div>;
''');
      return LahgRuntime(root: dir.path).renderModule('${dir.path}/n.lah');
    },
    (error) => error is LahgException && error.message.contains('Missing'),
  );

  // 6. `export default <jsx>;` (expression, not identifier) works.
  _expect(
    'default export can be a JSX expression',
    _withTempModule(
      'expr_default.lah',
      'export default <b>langsung</b>;',
      (runtime, path) => runtime.renderModule(path),
    ),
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
    'retry.lah',
    "import './gone.lah';\nexport default <b>x</b>;",
    (runtime, path) {
      var firstError = '';
      try {
        runtime.renderModule(path);
      } catch (error) {
        firstError = error.runtimeType.toString();
      }
      _expect(
        'failed module raises on the first load',
        firstError,
        'LahgException',
      );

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
    final child = '${dir.path}${Platform.pathSeparator}child.lah';
    final page = '${dir.path}${Platform.pathSeparator}page.lah';
    final sheet = '${dir.path}${Platform.pathSeparator}s.css';

    File(child).writeAsStringSync('export default () => <b>awal</b>;');
    File(sheet).writeAsStringSync('.warna { color: red; }');
    File(page).writeAsStringSync(
      "import Child from './child.lah';\nimport './s.css';\nexport default <div><Child /></div>;",
    );

    final runtime = LahgRuntime(root: dir.path);
    _expect(
      'first render reads the files',
      runtime.renderModule(page),
      '<div><b>awal</b></div>',
    );
    _expect(
      'stylesheet is collected',
      runtime.css.render().contains('color: red'),
      true,
    );
    _expect(
      'unchanged files are served from the cache',
      runtime.renderModule(page),
      '<div><b>awal</b></div>',
    );

    // 1. The module itself changes.
    _rewrite(
      page,
      "import Child from './child.lah';\nimport './s.css';\nexport default <div id=\"v2\"><Child /></div>;",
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
    file.setLastModifiedSync(stamp.add(const Duration(seconds: 2)));
  } catch (_) {
    // Best effort — most file systems already report a new timestamp.
  }
}

// ---------------------------------------------------------------------------
// Package imports — happy path: `package:<name>/...` resolved through
// package_config.json, side by side with ordinary relative imports
// ---------------------------------------------------------------------------

void _packageHappyPath() {
  final f = _packageFixture();
  try {
    _writePackageConfig(f.app);
    final page = f.page;
    final runtime = LahgRuntime(root: f.app);
    _expect(
      'a package: specifier resolves through package_config.json',
      runtime.renderModule(page),
      '<div><b>dari paket</b><i>lokal</i></div>',
    );

    final css = runtime.css.render();
    _expect(
      'a package stylesheet is keyed by its package name',
      css.contains('/* package:demo_ui/theme.css */'),
      true,
    );
    _expect(
      'an app stylesheet keeps its relative key',
      css.contains('/* local.css */'),
      true,
    );
    _expect(
      'a stylesheet imported relatively inside a package keeps its package key',
      css.contains('/* package:demo_ui/badge.css */'),
      true,
    );

    final isolated = runtime.renderModuleResult(page);
    _expect(
      'an isolated render replays package stylesheets',
      isolated.css.contains('/* package:demo_ui/theme.css */'),
      true,
    );
    _expect(
      'the isolated document still carries the package component',
      isolated.html.contains('<b>dari paket</b>'),
      true,
    );

    // The parser is also checked against a *real* pub-generated config — the
    // one this package itself was resolved with — not only a hand-written
    // one, so `rootUri`/`packageUri` stay compatible with `pub get`.
    final packageRoot = Directory(Platform.script.toFilePath()).parent.parent;
    final real = PackageConfig.find(packageRoot);
    _expect(
      'a pub-generated package_config.json is understood',
      real != null && real.libDirOf('lahg_compiler') != null,
      true,
    );
    final realLib = real?.libDirOf('lahg_compiler');
    _expect(
      'the package root resolves to its lib/ directory',
      realLib == null
          ? false
          : File('${LahgRuntime.normalizePath('$realLib/')}/lahg_compiler.dart')
                .existsSync(),
      true,
    );
  } finally {
    f.cleanup();
  }
}

// ---------------------------------------------------------------------------
// Package imports — negative: every way a package specifier can fail
// ---------------------------------------------------------------------------

void _packageNegative() {
  final f = _packageFixture();
  try {
    _writePackageConfig(f.app);
    final runtime = LahgRuntime(root: f.app);
    String module(String name, String source) {
      _writeFile(f.app, name, source);
      return '${f.app}${Platform.pathSeparator}$name';
    }

    _expectThrows(
      'a package that is not listed is refused',
      () => runtime.renderModule(
        module(
          'unknown.lah',
          "import X from 'package:ghost_ui/x.lah';\nexport default <p>x</p>;",
        ),
      ),
      (error) => error is LahgException && error.message.contains('"ghost_ui"'),
    );
    _expectThrows(
      'a specifier without a path is refused',
      () => runtime.renderModule(
        module(
          'malformed.lah',
          "import X from 'package:demo_ui';\nexport default <p>x</p>;",
        ),
      ),
      (error) =>
          error is LahgException &&
          error.message.contains('invalid package specifier'),
    );
    _expectThrows(
      'a specifier with an empty path is refused',
      () => runtime.renderModule(
        module(
          'empty.lah',
          "import X from 'package:demo_ui/';\nexport default <p>x</p>;",
        ),
      ),
      (error) =>
          error is LahgException &&
          error.message.contains('invalid package specifier'),
    );
    _expectThrows(
      'a path that climbs out of the package is refused',
      () => runtime.renderModule(
        module(
          'escape.lah',
          "import X from 'package:demo_ui/../../app/local.lah';\nexport default <p>x</p>;",
        ),
      ),
      (error) =>
          error is LahgException && error.message.contains('escapes package'),
    );
    _expectThrows(
      'a missing file inside a listed package is refused',
      () => runtime.renderModule(
        module(
          'absent.lah',
          "import X from 'package:demo_ui/absent.lah';\nexport default <p>x</p>;",
        ),
      ),
      (error) =>
          error is LahgException && error.message.contains('module not found'),
    );
    _expectThrows(
      'a missing package stylesheet names its package key',
      () => runtime.renderModule(
        module(
          'nocss.lah',
          "import 'package:demo_ui/absent.css';\nexport default <p>x</p>;",
        ),
      ),
      (error) =>
          error is LahgException &&
          error.message.contains(
            'stylesheet not found: package:demo_ui/absent.css',
          ),
    );
    _expectThrows(
      'a missing named export in a package names its package key',
      () => runtime.renderModule(
        module(
          'noexport.lah',
          "import { nada } from 'package:demo_ui/tone.lah';\nexport default <p>{nada}</p>;",
        ),
      ),
      (error) =>
          error is LahgException &&
          error.message.contains(
            'module package:demo_ui/tone.lah has no export "nada"',
          ),
    );
  } finally {
    f.cleanup();
  }

  // A root with no config at all: the failure is explicit rather than a
  // silent downgrade to relative-only imports — and because the miss is
  // never remembered, writing the config afterwards needs no restart.
  final bare = _packageFixture();
  try {
    final bareRuntime = LahgRuntime(root: bare.app);
    _expectThrows(
      'a missing package_config.json is reported, not ignored',
      () => bareRuntime.renderModule(bare.page),
      (error) =>
          error is LahgException &&
          error.message.contains('package_config.json'),
    );

    _writePackageConfig(bare.app);
    _expect(
      'a config written after the failure is picked up without a restart',
      bareRuntime.renderModule(bare.page),
      '<div><b>dari paket</b><i>lokal</i></div>',
    );
  } finally {
    bare.cleanup();
  }

  // A config that exists but cannot be parsed is a hard error, never a
  // silent fallback to relative-only imports.
  final broken = _packageFixture();
  try {
    _writePackageConfig(broken.app, broken: true);
    final brokenRuntime = LahgRuntime(root: broken.app);
    _expectThrows(
      'an unparsable package_config.json is a hard error',
      () => brokenRuntime.renderModule(broken.page),
      (error) =>
          error is LahgException &&
          error.message.contains('package_config.json'),
    );
  } finally {
    broken.cleanup();
  }
}

// ---------------------------------------------------------------------------
// Package imports — edge cases: specifiers, configs and layouts at the edge
// ---------------------------------------------------------------------------

void _packageEdgeCases() {
  // A path nested inside lib/, and a `..` that stays inside the package.
  final nested = _packageFixture();
  try {
    _writePackageConfig(nested.app);
    final runtime = LahgRuntime(root: nested.app);

    _writeFile(
      nested.app,
      'nested.lah',
      "import P from 'package:demo_ui/sub/panel.lah';\nexport default <div><P /></div>;",
    );
    _expect(
      'a nested path inside lib/ resolves',
      runtime.renderModule('${nested.app}${Platform.pathSeparator}nested.lah'),
      '<div><u>panel</u></div>',
    );

    _writeFile(
      nested.app,
      'dotdot.lah',
      "import B from 'package:demo_ui/sub/../badge.lah';\nexport default <div><B /></div>;",
    );
    _expect(
      'a .. that stays inside the package is allowed',
      runtime.renderModule('${nested.app}${Platform.pathSeparator}dotdot.lah'),
      '<div><b>dari paket</b></div>',
    );

    _writeFile(
      nested.app,
      'nocache.lah',
      "import B from 'package:demo_ui/badge.lah';\nexport default <div><B /></div>;",
    );
    final uncached = LahgRuntime(root: nested.app, cacheModules: false);
    _expect(
      'package resolution does not depend on the module cache',
      uncached.renderModule(
        '${nested.app}${Platform.pathSeparator}nocache.lah',
      ),
      '<div><b>dari paket</b></div>',
    );
  } finally {
    nested.cleanup();
  }

  // `rootUri` as an absolute file: URI, the form `pub get` writes for a
  // package outside the workspace.
  final uri = _packageFixture();
  try {
    _writePackageConfig(
      uri.app,
      packages:
          '[${_packageEntry('demo_ui', Uri.file('${uri.dir}${Platform.pathSeparator}pkg').toString())}]',
    );
    _expect(
      'a file: URI rootUri resolves',
      LahgRuntime(root: uri.app).renderModule(uri.page),
      '<div><b>dari paket</b><i>lokal</i></div>',
    );
  } finally {
    uri.cleanup();
  }

  // A package whose files do not live under lib/.
  final web = _packageFixture();
  try {
    _writeFile(
      web.dir,
      'pkg/web/panel.lah',
      'export default () => <u>web</u>;',
    );
    _writePackageConfig(
      web.app,
      packages: '[${_packageEntry('demo_ui', '../../pkg', 'web/')}]',
    );
    _writeFile(
      web.app,
      'web.lah',
      "import P from 'package:demo_ui/panel.lah';\nexport default <div><P /></div>;",
    );
    _expect(
      'packageUri decides where specifiers resolve',
      LahgRuntime(root: web.app)
          .renderModule('${web.app}${Platform.pathSeparator}web.lah'),
      '<div><u>web</u></div>',
    );
  } finally {
    web.cleanup();
  }

  // The config sits one level above the app root: the walk-up finds it.
  final ancestor = _packageFixture();
  try {
    _writePackageConfig(
      ancestor.dir,
      packages: '[${_packageEntry('demo_ui', '../pkg')}]',
    );
    _expect(
      'a config in an ancestor directory is found',
      LahgRuntime(root: ancestor.app).renderModule(ancestor.page),
      '<div><b>dari paket</b><i>lokal</i></div>',
    );
  } finally {
    ancestor.cleanup();
  }

  // A package that imports another package.
  final two = _packageFixture();
  try {
    _writeFile(two.dir, 'extra/lib/angka.lah', 'export default 7;');
    _writeFile(
      two.lib,
      'sum.lah',
      "import angka from 'package:demo_extra/angka.lah';\n"
          'export default () => <b>{angka}</b>;',
    );
    _writePackageConfig(
      two.app,
      packages:
          '[${_packageEntry('demo_ui', '../../pkg')},${_packageEntry('demo_extra', '../../extra')}]',
    );
    _writeFile(
      two.app,
      'sum.lah',
      "import Sum from 'package:demo_ui/sum.lah';\nexport default <div><Sum /></div>;",
    );
    _expect(
      'a package may import another package',
      LahgRuntime(root: two.app)
          .renderModule('${two.app}${Platform.pathSeparator}sum.lah'),
      '<div><b>7</b></div>',
    );
  } finally {
    two.cleanup();
  }
}

// ---------------------------------------------------------------------------
// Package imports — regression: the old specifier behaviour is untouched
// ---------------------------------------------------------------------------

void _packageRegression() {
  final f = _packageFixture();
  try {
    _writePackageConfig(f.app);
    final runtime = LahgRuntime(root: f.app);
    // Renders the page first, so its stylesheet (and the package's) is in
    // the registry the assertions below read.
    runtime.renderModule(f.page);

    // Relative specifiers never enter the package machinery: `../` still
    // reaches outside the app root exactly as it always has.
    _writeFile(
      f.app,
      'relatif.lah',
      "import Tone from '../pkg/lib/tone.lah';\nexport default <div>{Tone}</div>;",
    );
    _expect(
      'a relative ../ import still reaches outside the root',
      runtime.renderModule('${f.app}${Platform.pathSeparator}relatif.lah'),
      '<div>dari paket</div>',
    );

    // The guardrail that keeps the two forms apart: a bare specifier is a
    // path, never a package name.
    _writeFile(
      f.app,
      'bare.lah',
      "import X from 'demo_ui/badge.lah';\nexport default <p>x</p>;",
    );
    final relativeTarget = '${f.app}/demo_ui/badge.lah'.replaceAll(
      Platform.pathSeparator,
      '/',
    );
    _expectThrows(
      'a bare specifier stays relative, never a package',
      () => runtime.renderModule('${f.app}${Platform.pathSeparator}bare.lah'),
      (error) =>
          error is LahgException &&
          error.message.contains('module not found: $relativeTarget'),
    );

    // CSS keys for app files are unchanged, and no absolute server path
    // leaks into the stylesheet.
    final css = runtime.css.render();
    _expect(
      'an app stylesheet keeps its relative key',
      css.contains('/* local.css */'),
      true,
    );
    _expect(
      'no absolute app path lands in the CSS',
      css.contains(f.app.replaceAll(Platform.pathSeparator, '/')),
      false,
    );

    // A file that is neither under the app nor inside a package keeps the
    // absolute key it has always had.
    _writeFile(f.dir, 'stray.css', '.stray { color: olive; }');
    _writeFile(
      f.app,
      'stray.lah',
      "import '../stray.css';\nexport default <p>s</p>;",
    );
    runtime.renderModule('${f.app}${Platform.pathSeparator}stray.lah');
    final strayKey = '${f.dir}/stray.css'.replaceAll(
      Platform.pathSeparator,
      '/',
    );
    _expect(
      'a file outside the app and any package keeps its absolute key',
      runtime.css.render().contains('/* $strayKey */'),
      true,
    );

    // Package modules take part in mtime invalidation like any other
    // dependency: they live outside the app root, but the stamp is keyed by
    // absolute path, so editing one re-renders every importer.
    _rewrite(
      '${f.lib}${Platform.pathSeparator}tone.lah',
      "export default 'sudah diubah';",
    );
    _expect(
      'editing a package module invalidates its importers',
      runtime.renderModule(f.page),
      '<div><b>sudah diubah</b><i>lokal</i></div>',
    );
    _expect(
      'an unchanged package module is served from the cache',
      runtime.renderModule(f.page),
      '<div><b>sudah diubah</b><i>lokal</i></div>',
    );
  } finally {
    f.cleanup();
  }
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

LahgRuntime runtimeOf() => LahgRuntime(root: Directory.current);

Directory _tempDir() => Directory.systemTemp.createTempSync('lahg_test');

/// Writes [source] to `<dir>/<relative>` (slashes are path separators),
/// creating parent directories on the way.
void _writeFile(String dir, String relative, String source) {
  final file = File(
    '$dir${Platform.pathSeparator}${relative.replaceAll('/', Platform.pathSeparator)}',
  );
  file.parent.createSync(recursive: true);
  file.writeAsStringSync(source);
}

/// The `packages` array used by most package-import tests: `demo_ui` onto
/// the sibling `pkg/` directory of the temp app.
const String _defaultPackages =
    '[{"name":"demo_ui","rootUri":"../../pkg","packageUri":"lib/","languageVersion":"3.14"}]';

/// One `package_config.json` entry.
String _packageEntry(
  String name,
  String rootUri, [
  String packageUri = 'lib/',
]) =>
    '{"name":"$name","rootUri":"$rootUri","packageUri":"$packageUri","languageVersion":"3.14"}';

/// Writes `<dir>/.dart_tool/package_config.json` — the file `pub get`
/// writes, and the only thing `package:` specifiers are resolved against.
void _writePackageConfig(
  String dir, {
  String packages = _defaultPackages,
  bool broken = false,
}) {
  _writeFile(
    dir,
    '.dart_tool/package_config.json',
    broken
        ? '{ this is not json'
        : '{\n'
              '  "configVersion": 2,\n'
              '  "packages": $packages,\n'
              '  "generator": "lahg_test"\n'
              '}\n',
  );
}

/// Filesystem layout shared by the package-import tests:
///
/// ```text
/// <tmp>/app/page.lah          package: and relative imports, side by side
/// <tmp>/app/local.lah, local.css
/// <tmp>/pkg/lib/tone.lah      the package's value export
/// <tmp>/pkg/lib/badge.lah     imports ./badge.css and ./tone.lah relatively
/// <tmp>/pkg/lib/badge.css, theme.css, sub/panel.lah
/// ```
///
/// No config is written: [_writePackageConfig] decides where it lives, so a
/// test can put it in an ancestor directory or omit it entirely.
({String dir, String app, String lib, String page, void Function() cleanup})
_packageFixture() {
  final dir = _tempDir();
  final base = dir.path;
  final app = '$base${Platform.pathSeparator}app';
  final lib = '$base${Platform.pathSeparator}pkg${Platform.pathSeparator}lib';
  final page = '$app${Platform.pathSeparator}page.lah';

  _writeFile(base, 'pkg/lib/tone.lah', "export default 'dari paket';");
  _writeFile(
    base,
    'pkg/lib/badge.lah',
    "import './badge.css';\n"
        "import tone from './tone.lah';\n"
        'export default () => <b>{tone}</b>;',
  );
  _writeFile(base, 'pkg/lib/badge.css', '.badge { font-weight: bold; }');
  _writeFile(base, 'pkg/lib/theme.css', '.badge { color: teal; }');
  _writeFile(
    base,
    'pkg/lib/sub/panel.lah',
    'export default () => <u>panel</u>;',
  );

  _writeFile(base, 'app/local.lah', 'export default () => <i>lokal</i>;');
  _writeFile(base, 'app/local.css', '.app { color: red; }');
  _writeFile(base, 'app/page.lah', '''
import Badge from 'package:demo_ui/badge.lah';
import Local from './local.lah';
import 'package:demo_ui/theme.css';
import './local.css';
export default <div><Badge /><Local /></div>;
''');

  return (
    dir: dir.path,
    app: app,
    lib: lib,
    page: page,
    cleanup: () {
      try {
        dir.deleteSync(recursive: true);
      } catch (_) {
        // best effort
      }
    },
  );
}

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
  final passed = _deepEquals(actual, expected);
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     actual:   $actual\n     expected: $expected'}',
  );
}

/// Structural equality, so maps and lists compare by content (Dart's `==`
/// on collections is identity).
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
