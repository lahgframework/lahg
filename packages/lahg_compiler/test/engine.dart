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
// Language extensions: loops, destructuring, rest/spread, try, assignments
// ---------------------------------------------------------------------------

void _languageExtensions() {
  final runtime = LahgRuntime(root: Directory.current);

  _expect(
    'for / while / do-while with break and continue',
    _withTempModule('loops.jsx', '''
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
    _withTempModule('iterate.jsx', '''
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
    _withTempModule('destructuring.jsx', '''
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
    _withTempModule('rest.jsx', '''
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
    _withTempModule('trycatch.jsx', '''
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
    _withTempModule('assign.jsx', '''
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
    _withTempModule('block.jsx', '''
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
  final counter = _withTempModule('counter.jsx', '''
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
    counter.contains('data-lahg-update="{&quot;count&quot;:&quot;count + 1&quot;}"'),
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

  final remote = _withTempModule('remote.jsx', '''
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
  final svc = _withTempModule('service.jsx', '''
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

  final plain = _withTempModule('plain.jsx', '''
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

  final fragment = _withTempModule('fragment_island.jsx', '''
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

  final search = _withTempModule('search.jsx', '''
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

  final themed = _withTempModule('theme.jsx', '''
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
  _expect('a Provider supplies the value to useContext', themed, '<b>gelap</b>');

  final themeDefault = _withTempModule('theme_default.jsx', '''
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

  final hooks = _withTempModule('hooks.jsx', '''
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
  _withTempModule('effect.jsx', '''
function App() {
  const [n] = useState(0);
  useEffect(() => { record('run'); }, []);
  return <p>{n}</p>;
}
export default App;
''', (runtime, path) {
    runtime.renderModuleResult(
      path,
      globals: {
        'record': (List<Object?> args) {
          effects.add('${args.first}');
          return null;
        },
      },
    );
  });
  _expect('useEffect runs after the render', effects, <String>['run']);

  final warned = _withTempModule('warned.jsx', '''
function Bad({ title }) {
  const [q, setQ] = useState('');
  return <button onClick={() => setQ(title)}>{q}</button>;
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

  final manual = _withTempModule('manual.jsx', '''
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

  final isolated = _withTempModule('island_result.jsx', '''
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
      globals: {'user': Future.value({'name': 'Ayu'})},
    ))
        .html,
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
    (error) =>
        error is LahgException && '$error'.contains('renderModuleAsync'),
  );

  final dir = _tempDir();
  try {
    File('${dir.path}${Platform.pathSeparator}async.jsx').writeAsStringSync('''
function App() {
  return loadName();
}
export default App;
''');
    final asyncRuntime = LahgRuntime(root: dir.path);
    _expect(
      'a component may return a Future',
      await asyncRuntime.renderModuleAsync(
        'async.jsx',
        globals: {
          'loadName': (List<Object?> args) => Future.value('Budi'),
        },
      ),
      'Budi',
    );

    _expect(
      'renderModuleResultAsync isolates its CSS',
      (await asyncRuntime.renderModuleResultAsync(
        'async.jsx',
        globals: {
          'loadName': (List<Object?> args) => Future.value('Budi'),
        },
      ))
          .css,
      '',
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

void _uiCycle() {
  // --- cycle.state() ---
  final stateful = _withTempModule('cycle_state.jsx', '''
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
  final keyed = _withTempModule('cycle_keyed.jsx', '''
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
  final setter = _withTempModule('cycle_set.jsx', '''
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
  final updater = _withTempModule('cycle_update.jsx', '''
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
  final memoized = _withTempModule('cycle_memo.jsx', '''
function Double(props, cycle) {
  const value = props.value || 0;
  const doubled = cycle.memo(() => value * 2, [value]);
  return <span>{doubled}</span>;
}
export default Double;
''', (runtime, path) => runtime.renderModule(
    path, props: {'value': 21},
  ));

  _expect(
    'cycle.memo() computes and renders',
    memoized.contains('>42</span>'),
    true,
  );

  // --- cycle.ref() ---
  final refComp = _withTempModule('cycle_ref.jsx', '''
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
  final idComp = _withTempModule('cycle_id.jsx', '''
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
  final querySync = _withTempModule('cycle_query_sync.jsx', '''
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
    querySync.contains('<li>1</li>') &&
        querySync.contains('<li>2</li>') &&
        querySync.contains('<li>3</li>'),
    true,
  );

  // --- cycle.query() with error ---
  final queryError = _withTempModule('cycle_query_error.jsx', '''
function Data(props, cycle) {
  const result = cycle.query(() => { throw 'boom'; }, []);
  if (result.isError) return <p>failed: {result.error}</p>;
  return <p>ok</p>;
}
export default Data;
''', (runtime, path) => runtime.renderModule(path));

  _expect(
    'cycle.query() catches errors',
    queryError.contains('failed:'),
    true,
  );

  // --- cycle.effect() runs after render ---
  final effectLogs = <String>[];
  final withEffect = _withTempModule('cycle_effect.jsx', '''
function Tracked(props, cycle) {
  const count = cycle.state(0);
  cycle.effect(() => {
    logEffect(count.value);
  }, [count.value]);
  return <span>{count.value}</span>;
}
export default Tracked;
''', (runtime, path) => runtime.renderModule(
    path,
    globals: {
      'logEffect': (List<Object?> args) {
        effectLogs.add('${args.first}');
        return null;
      },
    },
  ));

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
  final legacy = _withTempModule('legacy_hooks.jsx', '''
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
  final noCycle = _withTempModule('no_cycle.jsx', '''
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
  final serviceComp = _withTempModule('cycle_service.jsx', '''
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
  final serviceCall = _withTempModule('cycle_service_call.jsx', '''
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
    _withTempModule('globals.jsx', '''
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
