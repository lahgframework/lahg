// Tests for state that takes a detour: through constants, functions, reducers,
// contexts and hooks of the application's own. The markup either follows it in
// the browser, or the render says that it does not.
// Run with: dart run test/hooks_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

void main() {
  stdout.writeln('== state behind constants and hooks');
  _shown();
  _updates();
  _cells();
  _reported();
  _notReported();
  _private();
  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) exitCode = 1;
}

void _equal(String what, Object? actual, Object? expected) {
  _checks++;
  if ('$actual' == '$expected') return;
  _failures++;
  stdout.writeln('FAIL $what\n  expected: $expected\n  actual:   $actual');
}

/// Renders the component with [body], next to [parts].
RenderResult _render(String body, [String parts = '']) =>
    LahgRuntime(root: Directory.current).renderModuleSourceResult(
      '${Directory.current.path}/page.lah',
      '$parts\nfunction App(props, cycle) {\n$body\n}\nexport default App;',
    );

String _unescape(String text) => text
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

/// The values of `data-lahg-[name]` in [html].
List<String> _all(String html, String name) => [
  for (final match in RegExp('data-lahg-$name="([^"]*)"').allMatches(html))
    _unescape(match[1]!),
];

/// What the only binding of `<p>{[shown]}</p>` evaluates in the browser.
void _shown() {
  void shows(String what, String body, String expected, [String parts = '']) {
    final result = _render(body, parts);
    _equal(what, _all(result.html, 'bind'), [expected]);
    _equal('$what: warnings', result.warnings, const <String>[]);
  }

  const n = 'const [n, setN] = useState(1);';
  shows('a constant', '$n const d = n * 2; return <p>{d}</p>;', 'n * 2');
  shows(
    'a constant made of another',
    '$n const d = n * 2; const e = d + 1; return <p>{e}</p>;',
    'n * 2 + 1',
  );
  shows(
    'useMemo',
    '$n const d = useMemo(() => n * 2, [n]); return <p>{d}</p>;',
    'n * 2',
  );
  shows(
    'part of the state',
    "const [u] = useState({name: 'a'}); const { name } = u; return <p>{name}</p>;",
    'u.name',
  );
  shows(
    'with a default',
    "const [u] = useState({}); const { name = 'x' } = u; return <p>{name}</p>;",
    'u.name ?? "x"',
  );
  shows(
    'a hook that returns an object',
    'const c = useCount(3); return <p>{c.twice}</p>;',
    'n * 2',
    'function useCount(from) { $n return { n, twice: n * 2 }; }',
  );
  shows(
    'a hook that returns a list',
    'const [m] = useCount(3); return <p>{m}</p>;',
    'm',
    'function useCount(from) { $n return [n, setN]; }',
  );
  shows(
    'a hook in a hook',
    'const m = useTwice(); return <p>{m}</p>;',
    'n * 2',
    'function useCount() { $n return { n }; } '
        'function useTwice() { const { n } = useCount(); return n * 2; }',
  );
  shows(
    'a context',
    '$n return <Shared.Provider value={{ n, setN }}><Inner /></Shared.Provider>;',
    'n',
    'const Shared = createContext(null); '
        'function Inner() { const { n } = useContext(Shared); return <p>{n}</p>; }',
  );
  shows(
    'an object spread into props',
    "const [u] = useState({ name: 'a' }); return <Inner {...u} />;",
    'u.name',
    'function Inner({ name }) { return <p>{name}</p>; }',
  );
  shows(
    'a constant of the module',
    "$n return <p>{n > LIMIT ? 'over' : 'under'}</p>;",
    'n > 3 ? "over" : "under"',
    'const LIMIT = 3;',
  );
}

void _updates() {
  void does(
    String what,
    String body,
    Map<String, String>? expected, [
    String parts = '',
  ]) {
    final result = _render(body, parts);
    _equal(
      what,
      [for (final update in _all(result.html, 'update')) jsonDecode(update)],
      [?expected],
    );
    _equal('$what: warnings', result.warnings.length, expected == null ? 1 : 0);
  }

  String button(String handler, [String more = '']) =>
      'const [n, setN] = useState(1); const [m, setM] = useState(1); $more '
      'return <button onClick={$handler}>{n}{m}</button>;';

  does('a function of the state', button('() => setN((x) => x + 1)'), {
    'n': 'n + 1',
  });
  does(
    'a named one',
    button('() => setN(next)', 'const next = (x) => x * 2;'),
    {'n': 'n * 2'},
  );
  does('nothing', button('() => setN()'), {'n': 'null'});
  does(
    'useCallback',
    button('f', 'const f = useCallback(() => setN(2), []);'),
    {'n': '2'},
  );
  does('a swap', button('() => { setN(m); setM(n); }'), {'n': 'm', 'm': 'n'});
  // The browser would do it once.
  does(
    'the same change twice',
    button('() => { setN((x) => x + 1); setN((x) => x + 1); }'),
    null,
  );
  does('inside another call', button('() => [1].map(() => setN(2))'), null);
  does(
    'update of a cycle',
    'const c = cycle.state(1); '
        'return <button onClick={() => c.update((x) => x + 1)}>{c.value}</button>;',
    {'c': 'c + 1'},
  );

  String reducer(String action) =>
      'const [s, send] = useReducer(change, initial); '
      'return <button onClick={() => send($action)}>{s.n}</button>;';
  const change = r'''
const initial = { n: 1, list: ['a'] };
function change(state, action) {
  if (action.type === 'add') {
    const next = { by: action.by, name: 'x' };
    return { ...state, n: state.n + next.by };
  } else if (action.type === 'half') {
    const n = state.n / 2;
    if (n > 1) { return { ...state, n }; }
  }
  if (action.type === 'reset') return initial;
  return state;
}''';
  does('an action', reducer("{ type: 'add', by: 5 }"), {
    's': '{...s, n: s.n + 5}',
  }, change);
  does('a condition on the state', reducer("{ type: 'half' }"), {
    's': 's.n / 2 > 1 ? {...s, n: s.n / 2} : s',
  }, change);
  does('back to a constant', reducer("{ type: 'reset' }"), {
    's': '{n: 1, list: ["a"]}',
  }, change);
  does('an unknown action', reducer("{ type: 'other' }"), {'s': 's'}, change);
  does(
    'a name used again in a block',
    reducer('1'),
    {'s': 's.n ? 1 : 1'},
    'const initial = { n: 1 }; function change(state) '
        '{ const a = 1; if (state.n) { const a = 2; } return a; }',
  );
  does(
    'a reducer with a loop',
    reducer('1'),
    null,
    'const initial = { n: 1 }; function change(state) '
        '{ for (const x of [1]) { return { n: state.n + x }; } return state; }',
  );
}

/// Every piece of state has a name of its own, whatever the source calls it.
void _cells() {
  final twice = _render(
    'const a = useCount(1); const b = useCount(5); '
        'return <p><i>{a.n}</i><b>{b.n}</b><u onClick={b.add}/></p>;',
    'function useCount(from) { const [n, setN] = useState(from); '
        'return { n, add: () => setN(n + 1) }; }',
  );
  _equal('state', _all(twice.html, 'state').map(jsonDecode).toList(), [
    {'n': 1, 'n_2': 5},
  ]);
  _equal('bindings', _all(twice.html, 'bind'), ['n', 'n_2']);
  _equal('updates', _all(twice.html, 'update'), ['{"n_2":"n_2 + 1"}']);

  final rows = _render(
    'const [list] = useState([{ name: 1, all: [2] }]); '
        'return <div>{list.map((item) => <Row row={item} />)}</div>;',
    'function Row({ row }) { return <p>{row.all.map((item) => '
        '<i>{row.name}{item}</i>)}</p>; }',
  );
  _equal('rows inside rows: warnings', rows.warnings, const <String>[]);
  _equal('rows inside rows', _all(rows.html, 'bind').toSet(), {
    'item.name',
    'item_2',
  });
}

/// What is decided once, on the server, is said.
void _reported() {
  void reports(String what, String body, String message, [String parts = '']) {
    final warnings = _render(body, parts).warnings;
    _equal(
      what,
      warnings.length == 1 && warnings.single.contains(message)
          ? message
          : warnings,
      message,
    );
  }

  const n = 'const [n, setN] = useState(1);';
  const once = 'is decided once, on the server';
  const button = '<button onClick={() => setN(n + 1)}>+</button>';
  reports(
    'an early return',
    '$n if (n > 2) return <b/>; return $button;',
    once,
  );
  reports('one or the other', '$n return n > 2 ? <b/> : $button;', once);
  reports(
    'a variable that changes',
    "$n let t = 'a'; if (n > 2) t = 'b'; return <p>{t}$button</p>;",
    'does not follow the state',
  );
  reports(
    'useEffect',
    '$n useEffect(() => { setN(5); }, [n]); return <p>{n}</p>;',
    'effects do not run in the browser',
  );
  reports(
    'a function that reads the state',
    "$n const over = () => n > 2; return <p title={over() ? 'a' : 'b'}>$button</p>;",
    'does not follow the state',
  );
  reports(
    'useEffect without a list',
    '$n useEffect(() => { if (n < 3) setN(n + 1); }); return <p>{n}</p>;',
    'effects do not run in the browser',
  );
  for (final (handler, message) in const [
    ("{ setN(2); rpc('a', { n }); }", 'nothing else it does happens'),
    ("{ rpc('a', { n }); rpc('b', { n }); }", 'nothing else it does happens'),
    ("{ setN(2); rpc('a', { at: Date.now() }); }", 'rpc() args may only read'),
  ]) {
    reports(
      handler,
      '$n return <button onClick={() => $handler}>{n}</button>;',
      message,
    );
  }
  reports(
    'state of an island around',
    '$n return <div>$button<Inner n={n} /></div>;',
    'belongs to the state of a component around',
    'function Inner({ n }) { const [on, setOn] = useState(true); '
        'return <p onClick={() => setOn(!on)}>{n}{on ? 1 : 2}</p>; }',
  );
}

void _notReported() {
  void fine(String what, String body, [String parts = '']) =>
      _equal(what, _render(body, parts).warnings, const <String>[]);

  const n = 'const [n, setN] = useState(1);';
  fine(
    'a call of the server',
    '$n const log = (x) => x; return <button onClick={() => '
        "{ log(n); rpc('a', { n }, { data: setN }); }}>{n}</button>;",
  );
  fine(
    'an effect once',
    '$n useEffect(() => { setN(5); }, []); return <p>{n}</p>;',
  );
  fine(
    'an effect without state',
    '$n useEffect(() => {}, [n]); return <p>{n}</p>;',
  );
  fine(
    'a return that depends on a prop',
    '$n return <div>{n}<Inner on={false} /></div>;',
    'function Inner({ on }) { if (!on) return null; return <b/>; }',
  );
  fine(
    'a fixed prop of an island',
    '$n return <div>{n}<Inner label="a" /></div>;',
    'function Inner({ label }) { const [on, setOn] = useState(true); '
        'return <p onClick={() => setOn(!on)}>{label}{on ? 1 : 2}</p>; }',
  );
  fine(
    'a fixed object spread into props',
    "$n const field = { type: 'text' }; return <div>{n}<Inner {...field} /></div>;",
    "function Inner({ type }) { if (type === 'radio') return <b/>; return <i>{type}</i>; }",
  );
  fine(
    'a function that is a fixed prop',
    r"$n return <div>{n}<Inner at={2} href={(x) => '/' + x} /></div>;"
        .replaceFirst(r'$n', n),
    'function Inner({ at, href }) { if (!href) return null; '
        'return <a href={href(at)}>a</a>; }',
  );
  fine(
    'a function that returns markup',
    '$n return <div>{row(n)}</div>;',
    'function row(x) { return <b>{x}</b>; }',
  );
}

/// What the browser needs a part of does not take the rest along.
void _private() {
  final html = _render(
    'const [n, setN] = useState(0); return <button '
        'title={USERS[n].name} onClick={() => setN(USERS[n].next)}>{n}</button>;',
    "const USERS = [{ name: 'Ada', next: 0, hash: 'geheim' }];",
  ).html;
  _equal('the part is there', html.contains('Ada'), true);
  _equal('the rest is not', html.contains('geheim'), false);
}
