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
  _programs();
  _elements();
  _window();
  _reactions();
  _cells();
  _actions();
  _markers();
  _queries();
  _reported();
  _linked();
  _notReported();
  _unknownFunctions();
  _navigator();
  _opened();
  _sharedState();
  _private();
  _texts();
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

  // The browser holds the plain value, whatever its type.
  const title = "const title = cycle.state('a');";
  shows('a cycle state', '$title return <p>{title.value}</p>;', 'title');
  shows(
    'part of a cycle state',
    "const user = cycle.state({ name: 'a' }); return <p>{user.value.name}</p>;",
    'user.name',
  );
  shows(
    'what a cycle state calls value itself',
    'const field = cycle.state({ value: 7 }); '
        'return <p>{field.value.value}</p>;',
    'field.value',
  );
  shows(
    'a pattern on a cycle state',
    "const user = cycle.state({ name: 'a' }); "
        'const { name } = user.value; return <p>{name}</p>;',
    'user.name',
  );
  shows(
    'a constant made of a cycle state',
    '$title const loud = title.value.toUpperCase(); return <p>{loud}</p>;',
    'title.toUpperCase()',
  );
  shows(
    'a cycle state of a condition',
    'const n = props.big ? cycle.state(2) : cycle.state(1); '
        'return <p>{n.value}</p>;',
    'n',
  );
  shows(
    'the value of a cycle state as a prop',
    '$title return <Inner name={title.value} />;',
    'title',
    'function Inner({ name }) { return <p>{name}</p>; }',
  );
  shows(
    'a cycle state as a prop',
    '$title return <Inner name={title} />;',
    'title',
    'function Inner({ name }) { return <p>{name.value}</p>; }',
  );
  shows(
    'a cycle state in a context',
    '$title return <Shared.Provider value={{ title }}><Inner /></Shared.Provider>;',
    'title',
    'const Shared = createContext(null); '
        'function Inner() { const { title } = useContext(Shared); '
        'return <p>{title.value}</p>; }',
  );
}

/// Handlers that do more than set each part of the state once, or than one call.
/// What [body] is refused with.
void _refuses(String body, String expected) {
  String? message;
  try {
    _render(body);
  } on CycleUseException catch (error) {
    message = error.message;
  } on LahgException catch (error) {
    message = 'another: $error';
  }
  _checks++;
  if (message?.contains(expected) ?? false) return;
  _failures++;
  stdout.writeln('FAIL $body\n  expected: $expected\n  actual:   $message');
}

/// `cycle.element()` and the elements of an event.
void _elements() {
  void does(
    String event,
    String handler,
    List<Object?> expected, {
    String events = '',
  }) {
    final result = _render(
      "const n = cycle.state(1); const s = cycle.state('li');"
      'const box = cycle.element(); const other = cycle.element();'
      'const enter = (at) => at.focus();'
      'const wide = (w) => { n.value = w; };'
      'return <div ref={box}><i ref={other}>{n.value}</i>'
      '<button $event={(e) => $handler}>{s.value}</button></div>;',
    );
    final runs = _all(result.html, 'run').map(jsonDecode).toList();
    _equal(handler, runs.isEmpty ? null : (runs.single as Map).values.single, [
      ...expected,
    ]);
    _equal('$handler: warnings', result.warnings, const <String>[]);
    _equal('$handler: refs', _all(result.html, 'ref'), ['e1', 'e2']);
    _equal('$handler: events', _all(result.html, 'events'), [
      if (events.isNotEmpty) events,
    ]);
  }

  Map<String, Object?> dom(String name, [String? args, String at = 'e1']) => {
    'dom': name,
    'at': at,
    'with': ?args,
  };
  Map<String, Object?> read(int n, String of, [String at = 'e1']) => {
    'read': '\$$n',
    'of': of,
    'at': at,
  };
  Map<String, Object?> set(String key, String to) => {'set': key, 'to': to};

  does('onClick', 'box.focus()', [dom('focus')]);
  does('onClick', 'enter(box)', [dom('focus')]);
  does('onClick', '{ n.value = 2; box.scrollTo({ top: n.value }); }', [
    set('n', '2'),
    dom('scrollTo', '[{top: n}]'),
  ]);
  does('onClick', "box.placeBy(other, 'top')", [
    dom('placeBy', '[{at: "e2"}, "top"]'),
  ]);
  does('onClick', "other.placeBy(box.find('b'))", [
    dom('placeBy', '[{at: "e1", find: "b"}]', 'e2'),
  ]);
  does('onClick', "box.find('li').click()", [
    {'dom': 'click', 'at': 'e1', 'find': '"li"'},
  ]);
  does('onClick', '{ const first = box.find(s.value); first.focus(); }', [
    {'dom': 'focus', 'at': 'e1', 'find': 's'},
  ]);
  does('onClick', 'n.value > 1 && box.blur()', [
    {
      'if': 'n > 1',
      'then': [dom('blur')],
    },
  ]);

  // What is read of an element is read before it is used.
  does('onClick', '{ n.value = box.width; }', [
    read(0, 'width'),
    set('n', r'$0'),
  ]);
  does('onClick', '{ n.value = box.width + box.width * box.height; }', [
    read(0, 'width'),
    read(1, 'height'),
    set('n', r'$0 + $0 * $1'),
  ]);
  does('onClick', 'wide(box.width)', [
    read(1, 'width'),
    {'let': r'$0', 'to': r'$1'},
    set('n', r'$0'),
  ]);
  does('onClick', '{ if (box.isOpen) box.hidePopover(); }', [
    read(0, 'isOpen'),
    {
      'if': r'$0',
      'then': [dom('hidePopover')],
    },
  ]);
  does('onClick', '{ box.isOpen ? n.set(1) : n.set(2); }', [
    read(0, 'isOpen'),
    {
      'if': r'$0',
      'then': [set('n', '1')],
      'else': [set('n', '2')],
    },
  ]);
  does('onClick', "rpc('a.b', { w: box.width })", [
    read(0, 'width'),
    {
      'call': {'action': 'a.b', 'args': r'{w: $0}'},
    },
  ]);

  // Those of the event.
  does('onFocus', 'e.target.select()', [
    dom('select', null, r'$target'),
  ], events: 'focus');
  does('onScroll', '{ n.value = e.currentTarget.scrollTop; }', [
    read(0, 'scrollTop', r'$current'),
    set('n', r'$0'),
  ], events: 'scroll');
  does(
    'onKeyDown',
    "{ if (e.key === 'Enter') { e.preventDefault(); box.click(); } }",
    [
      {
        'if': r'$event.key === "Enter"',
        'then': [
          {'prevent': true},
          dom('click'),
        ],
      },
    ],
    events: 'keydown',
  );

  // A question, asked only when the answer matters.
  Map<String, Object?> ask(int held, String text) => {
    'read': '\$$held',
    'window': 'confirm',
    'with': '[$text]',
  };
  does('onClick', "{ if (cycle.window.confirm('Sure?')) n.value = 2; }", [
    ask(0, '"Sure?"'),
    {
      'if': r'$0',
      'then': [set('n', '2')],
    },
  ]);
  does('onClick', "cycle.window.confirm('Sure?') && rpc('a.b', {})", [
    ask(0, '"Sure?"'),
    {
      'if': r'$0',
      'then': [
        {
          'call': {'action': 'a.b', 'args': '{}'},
        },
      ],
    },
  ]);
  does(
    'onClick',
    r'{ if (!cycle.window.confirm(`Take ${s.value}?`)) return; n.value++; }',
    [
      ask(0, r'`Take ${s}?`'),
      {
        'if': r'!$0',
        'then': [
          {'stop': true},
        ],
      },
      set('n', 'n + 1'),
    ],
  );
  does(
    'onClick',
    "{ if (n.value > 1 && !cycle.window.confirm('Sure?')) return; "
        "s.value = ''; }",
    [
      {'let': r'$0', 'to': 'n > 1'},
      {
        'if': r'$0',
        'then': [
          ask(1, '"Sure?"'),
          {'let': r'$0', 'to': r'!$1'},
        ],
      },
      {
        'if': r'$0',
        'then': [
          {'stop': true},
        ],
      },
      set('s', '""'),
    ],
  );
  does(
    'onClick',
    "{ const isSure = n.value < 2 || cycle.window.confirm('Sure?'); "
        'if (isSure) n.value++; }',
    [
      {'let': r'$0', 'to': 'n < 2'},
      {
        'if': r'!$0',
        'then': [
          ask(2, '"Sure?"'),
          {'let': r'$0', 'to': r'$2'},
        ],
      },
      {'let': r'$1', 'to': r'$0'},
      {
        'if': r'$1',
        'then': [set('n', 'n + 1')],
      },
    ],
  );

  // A component without state has a handler in the browser, too.
  final alone = _render(
    'const a = cycle.element();'
    'return <><input ref={a} /><b onClick={() => a.focus()}>x</b></>;',
  );
  _equal('without state', _all(alone.html, 'run').length, 1);
  _equal('without state: island', _all(alone.html, 'island').length, 1);
  final selects = _render(
    'return <input onFocus={(e) => e.target.select()} />;',
  );
  _equal('e.target alone', _all(selects.html, 'events'), ['focus']);

  // Given to components, and by them to an element.
  final given = _render(
    'const n = cycle.state(1); const a = cycle.element();'
        'return <Field ref={a} go={() => a.focus()} n={n.value} />;',
    'function Field({ go, n, ...rest }) '
        '{ return <label onClick={go}>{n}<input {...rest} /></label>; }',
  );
  _equal('a spread ref', _all(given.html, 'ref'), ['e1']);
  _equal('a spread ref: warnings', given.warnings, const <String>[]);

  // Names of events.
  final other = _render(
    'const n = cycle.state(1);'
    'return <p onTap={() => n.set(2)} onResize={() => n.set(3)}>{n.value}</p>;',
  );
  _equal('unknown events', other.warnings.length, 2);
  _equal('unknown events', _all(other.html, 'on'), const <String>[]);
  final double = _render(
    'const n = cycle.state(1);'
    'return <p onDoubleClick={() => n.set(2)}>{n.value}</p>;',
  );
  _equal('double click', _all(double.html, 'on'), ['{"dblclick":["n"]}']);
  _equal('double click', _all(double.html, 'events'), ['dblclick']);
  final late = _render(
    'const n = cycle.state(1);'
    'return <p onWheel={(e) => { e.preventDefault(); n.value++; }}>'
    '{n.value}</p>;',
  );
  _equal('a passive event', late.warnings.length, 1);

  const box = 'const n = cycle.state(1); const box = cycle.element();';
  String click(String handler) =>
      '$box return <p ref={box} onClick={() => $handler}>{n.value}</p>;';
  _refuses(click('box.jump()'), 'an element has no "jump"');
  _refuses(click('box.focus(1)'), 'focus() of an element takes nothing');
  _refuses(click('box.scrollTo({ y: 1 })'), 'has no option "y"');
  _refuses(click("box.placeBy('#a')"), 'takes the element to be next to');
  _refuses(click("box.placeBy(box, 'under')"), 'has no side "under"');
  _refuses(click('box.find().focus()'), 'find() takes one selector');
  _refuses(click("box.find('a').find('b').focus()"), 'one selector for both');
  _refuses(click('{ cycle.element(); }'), 'belongs in the body');
  _refuses('$box return <p ref={box}>{box.width}</p>;', 'only known in the');
  _refuses(click('cycle.window.confirm() && n.set(2)'), 'confirm()');
  _refuses(
    "$box return <p ref={box}>{cycle.window.confirm('a')}</p>;",
    'for event handlers',
  );
  _refuses(
    '$box box.focus(); return <p ref={box}>x</p>;',
    'for event handlers',
  );
}

/// `cycle.window`.
void _window() {
  void shows(String what, String body, String bind, String window) {
    final result = _render(body);
    _equal(what, _all(result.html, 'bind'), [bind]);
    _equal('$what: window', _all(result.html, 'window'), [window]);
    _equal('$what: warnings', result.warnings, const <String>[]);
    _equal(
      '$what: first',
      (jsonDecode(_all(result.html, 'state').first) as Map).length,
      (jsonDecode(window) as Map).length,
    );
  }

  const width = '{"window_width":"width"}';
  shows(
    'in markup',
    'return <p>{cycle.window.width}</p>;',
    'window_width',
    width,
  );
  shows(
    'a constant',
    'const w = cycle.window.width; return <p>{w > 600}</p>;',
    'window_width > 600',
    width,
  );
  shows(
    'taken out',
    'const { width } = cycle.window; return <p>{width}</p>;',
    'window_width',
    width,
  );
  shows(
    'another name',
    'const w = cycle.window; return <p>{w.width}</p>;',
    'window_width',
    width,
  );
  final whole = _render(
    'return <Size of={cycle.window} />;',
    'const Size = ({ of }) => <p>{of.width}</p>;',
  );
  _equal('passed on', _all(whole.html, 'bind'), ['window_width']);
  _equal(
    'passed on: all values',
    (jsonDecode(_all(whole.html, 'window').single) as Map).length,
    8,
  );

  final up = _render(
    'return <b onClick={() => cycle.window.scrollTo({ top: 0, smooth: true })}>'
    'Up</b>;',
  );
  _equal('a method', _all(up.html, 'run'), [
    '{"click":[{"window":"scrollTo","with":"[{top: 0, smooth: true}]"}]}',
  ]);
  _equal('a method: no state', _all(up.html, 'state'), ['{}']);

  _refuses('return <p>{cycle.window.size}</p>;', 'cycle.window has no "size"');
  _refuses(
    'return <b onClick={() => cycle.window.close()}>x</b>;',
    'cycle.window has no "close"',
  );
  _refuses(
    'return <b onClick={() => cycle.window.setTitle()}>x</b>;',
    'takes 1 argument',
  );
}

/// `cycle.on`, `cycle.after` and `cycle.every`.
void _reactions() {
  void writes(String call, String name, Map<String, Object?> expected) {
    final result = _render(
      "const n = cycle.state(1); const t = cycle.state('');"
      'const a = cycle.element(); $call; return <p ref={a}>{n.value}{t.value}</p>;',
    );
    _equal(call, _all(result.html, name).map(jsonDecode).toList(), [
      [expected],
    ]);
    _equal('$call: warnings', result.warnings, const <String>[]);
  }

  const steps = [
    {'set': 'n', 'to': '2'},
  ];
  writes("cycle.on('keydown', () => n.set(2), { key: 'Escape' })", 'listen', {
    'on': 'keydown',
    'keys': ['Escape'],
    'steps': steps,
  });
  writes(
    "cycle.on('click', () => n.set(2), { outside: [a], when: t.value })",
    'listen',
    {
      'on': 'click',
      'outside': ['e1'],
      'when': 't',
      'steps': steps,
    },
  );
  writes("cycle.on('resize', (e) => { n.value = e.type; })", 'listen', {
    'on': 'resize',
    'steps': [
      {'set': 'n', 'to': r'$event.type'},
    ],
  });
  writes('cycle.after(500, () => n.set(2), { when: t.value })', 'timers', {
    'after': '500',
    'when': 't',
    'steps': steps,
  });
  writes('cycle.every(n.value * 1000, () => n.set(2))', 'timers', {
    'every': 'n * 1000',
    'steps': steps,
  });

  // In a component without state, on its own element.
  final inside = _render(
    "const m = cycle.state('a');"
        'return <div><Note text={m.value} onEnd={() => m.set(null)} /></div>;',
    'function Note({ text, onEnd }, cycle) {'
        'cycle.after(100, onEnd, { when: text }); return <p>{text}</p>; }',
  );
  final note = RegExp('<p[^>]*>').firstMatch(inside.html)![0]!;
  _equal('inside', _all(note, 'timers'), [
    '[{"after":"100","when":"m","steps":[{"set":"m","to":"null"}]}]',
  ]);
  _equal('inside: warnings', inside.warnings, const <String>[]);

  // Without an element of its own.
  final wrapped = _render(
    'const n = cycle.state(1); cycle.every(100, () => n.value++);'
    'return <>{n.value}</>;',
  );
  _equal('a fragment', _all(wrapped.html, 'timers').length, 1);
  final nothing = _render(
    'const n = cycle.state(1); return <p>{n.value}<Tick go={() => n.set(2)} /><b>x</b></p>;',
    'function Tick({ go }, cycle) { cycle.every(100, go); return null; }',
  );
  _equal('nothing shown', nothing.warnings.length, 1);
  _equal('nothing shown', _all(nothing.html, 'timers'), const <String>[]);
  final without = _render(
    'const n = cycle.state(1); return <p>{n.value}<Tick /></p>;',
    'function Tick({ go }, cycle) { cycle.every(100, go); return <b>x</b>; }',
  );
  _equal('no handler', without.warnings, const <String>[]);
  _equal('no handler', _all(without.html, 'timers'), const <String>[]);

  final loops = _render(
    'const n = cycle.state(1);'
    'cycle.every(100, () => { for (const i of [1]) n.set(i); });'
    'return <p>{n.value}</p>;',
  );
  _equal('a loop', loops.warnings.length, 1);

  const n = 'const n = cycle.state(1); const f = () => n.set(2);';
  String body(String call) => '$n $call; return <p>{n.value}</p>;';
  _refuses(body("cycle.on('tap', f)"), 'knows no event "tap"');
  _refuses(
    body("cycle.on('enterview', f)"),
    'is about one element: give that one onEnterView',
  );
  _refuses(body("cycle.on('onKeyDown', f)"), 'but "keydown"');
  _refuses(body("cycle.on('keydown', f, { key: 'Esc' })"), 'is no key');
  _refuses(body("cycle.on('click', f, { key: 'Enter' })"), 'only keydown and');
  _refuses(
    body("cycle.on('click', f, { outside: '#a' })"),
    'takes elements for',
  );
  _refuses(body("cycle.on('click', f, { once: true })"), 'no option "once"');
  _refuses(body("cycle.on('click', 5)"), 'takes a function second');
  _refuses(body("cycle.after('soon', f)"), 'number of milliseconds first');
  _refuses(body('cycle.every(1, f)'), 'at least 10');
  _refuses(
    '$n return <p onClick={() => cycle.after(5, f)}>{n.value}</p>;',
    'cycle.after() belongs in the body',
  );
  _refuses(
    '$n return <p>{n.value}{[1].map(() => { cycle.on("click", f); return 1; })}</p>;',
    'belongs in the body',
  );
}

void _programs() {
  /// Checks the steps of a click on a button with [handler]; [others] are what
  /// the button has in place of them.
  void does(String handler, Object? expected, {String others = ''}) {
    final result = _render(
      "const n = cycle.state(1); const t = cycle.state('a'); "
      "const add = cycle.action('a.b'); const task = { id: 7, secret: 'x' };"
      "function commit(v) { t.value = ''; n.value = v; }"
      'const early = () => { if (n.value) return; n.value = 7; };'
      'const double = (v) => { v = v * 2; n.value = v; };'
      'return <button onClick={(e) => $handler}>{n.value}{t.value}</button>;',
    );
    final steps = [
      for (final run in _all(result.html, 'run'))
        (jsonDecode(run) as Map)['click'],
    ];
    _equal(handler, steps, [?expected]);
    _equal('$handler: warnings', result.warnings, const <String>[]);
    if (others.isNotEmpty) {
      _equal('$handler: $others', _all(result.html, others).length, 1);
    }
  }

  Map<String, Object?> set(String key, String to) => {'set': key, 'to': to};
  Map<String, Object?> hold(int n, String to) => {'let': '\$$n', 'to': to};
  Map<String, Object?> run([String args = '{}']) => {
    'call': {'action': 'a.b', 'args': args, 'into': 'add'},
  };
  Map<String, Object?> go(String to) => {
    'go': {'method': 'to', 'address': '"$to"'},
  };
  const stop = {'stop': true};

  // Conditions.
  does('{ if (n.value > 9) { n.value = 0; } else { n.value++; } }', [
    {
      'if': 'n > 9',
      'then': [set('n', '0')],
      'else': [set('n', 'n + 1')],
    },
  ]);
  does('{ if (!t.value) return; add.run({ title: t.value }); }', [
    {
      'if': '!t',
      'then': [stop],
    },
    run('{title: t}'),
  ]);
  does("n.value > 3 ? add.run() : cycle.navigator.to('/a')", [
    {
      'if': 'n > 3',
      'then': [run()],
      'else': [go('/a')],
    },
  ]);
  does('n.value && n.value--', [
    {
      'if': 'n',
      'then': [set('n', 'n - 1')],
    },
  ]);
  does('n.value || (n.value = 3)', [
    {
      'if': 'n',
      'then': <Object?>[],
      'else': [set('n', '3')],
    },
  ]);
  does('{ if (task.id === 7) { n.value++; n.value++; } }', [
    set('n', 'n + 1'),
    set('n', 'n + 1'),
  ]);
  // One after the other.
  does("{ add.run({ title: t.value }); t.value = ''; }", [
    run('{title: t}'),
    set('t', '""'),
  ]);
  does("{ t.value = 'x'; cycle.navigator.to('/a'); }", [
    set('t', '"x"'),
    go('/a'),
  ]);
  does("{ rpc('a.b', {}); rpc('c.d', { n: n.value }); }", [
    {
      'call': {'action': 'a.b', 'args': '{}'},
    },
    {
      'call': {'action': 'c.d', 'args': '{n: n}'},
    },
  ]);
  // Constants and variables.
  does("{ const v = t.value.trim(); t.value = ''; n.value = v; }", [
    hold(0, 't.trim()'),
    set('t', '""'),
    set('n', r'$0'),
  ]);
  does('{ let k = 1; if (t.value) k += 2; n.value = k; }', [
    hold(0, '1'),
    {
      'if': 't',
      'then': [hold(0, r'$0 + 2')],
    },
    set('n', r'$0'),
  ]);
  does('{ const { value, name = "b" } = e.target; t.value = value + name; }', [
    hold(0, r'$event.target.value'),
    hold(1, r'$event.target.name ?? "b"'),
    set('t', r'$0 + $1'),
  ]);
  does('{ const { id } = task; n.value = id; }', [set('n', '7')]);
  does('{ const unused = t.value; n.value++; n.value++; }', [
    set('n', 'n + 1'),
    set('n', 'n + 1'),
  ]);
  does("{ const nav = cycle.navigator; t.value = 'x'; nav.to('/a'); }", [
    set('t', '"x"'),
    go('/a'),
  ]);
  // Functions: what they are given is read before they change something.
  does('commit(t.value)', [hold(0, 't'), set('t', '""'), set('n', r'$0')]);
  does("{ early(); t.value = 'b'; }", [
    {
      'do': [
        {
          'if': 'n',
          'then': [stop],
        },
        set('n', '7'),
      ],
    },
    set('t', '"b"'),
  ]);
  does('{ function f() { n.value = z; } const z = t.value; f(); }', [
    hold(0, 't'),
    set('n', r'$0'),
  ]);
  // What one attribute can say stays as it was.
  does('{ if (true) { add.run(); } }', null, others: 'rpc');
  does("{ if (true) { cycle.navigator.to('/a'); } }", null, others: 'go');
  does("{ n.value = 3; t.value = 'b'; }", null, others: 'update');
  does('{ e.preventDefault(); if (n.value) console.log(1); }', [
    {'prevent': true},
  ]);

  _equal(
    'only what a handler reads of an object is in the page',
    _render(
      "const n = cycle.state(1); const task = { id: 7, secret: 'x' };"
      'return <button onClick={() => { const it = task; n.value++; '
      'n.value = it.id; }}>{n.value}</button>;',
    ).html.contains('secret'),
    false,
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
  does('inside another call', button('() => [1].map(() => setN(2))'), null);
  does(
    'update of a cycle',
    'const c = cycle.state(1); '
        'return <button onClick={() => c.update((x) => x + 1)}>{c.value}</button>;',
    {'c': 'c + 1'},
  );
  does(
    'set of a cycle',
    "const c = cycle.state('a'); "
        "return <button onClick={() => c.set(c.value + 'b')}>{c.value}</button>;",
    {'c': 'c + "b"'},
  );
  does(
    'the value of a cycle assigned',
    'const c = cycle.state(1); '
        'return <button onClick={() => { c.value = 2; }}>{c.value}</button>;',
    {'c': '2'},
  );
  does(
    'set of a cycle that was passed on',
    'const c = cycle.state([1]); return <Inner list={c} />;',
    {'c': '[...c, 2]'},
    'function Inner({ list }) { return <button '
        'onClick={() => list.set([...list.value, 2])}>{list.value.length}</button>; }',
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
  for (final (what, markup) in [
    ('written there', "{ busy: <b>a</b>, error: <i>b</i> }[t.status]"),
    ('of a constant', 'views[t.status]'),
    ('in a list', '[<b>a</b>, <i>b</i>][n]'),
  ]) {
    reports(
      'markup looked up by state, $what',
      "$n const t = cycle.query('a.b'); "
          'const views = { busy: <b>a</b>, error: <i>b</i> }; '
          'return <div>{$markup}$button</div>;',
      'stays the one that the server chose',
    );
  }
  for (final call in [
    '[n, 2].toSorted()[0]',
    "'a'.toUpprCase()",
    'n.round()',
  ]) {
    reports(
      'a handler with a method there is not, $call',
      '$n return <button onClick={() => setN($call)}>{n}</button>;',
      'cannot evaluate',
    );
    _equal(
      'which the page does not have, $call',
      _render('$n return <button onClick={() => setN($call)}>{n}</button>;')
          .html
          .contains('data-lahg-on'),
      false,
    );
  }
  const q = "const q = cycle.query('a.b'); const a = cycle.action('a.c');";
  for (final (what, call, tests, start) in [
    (
      'a view',
      'q.view({ busy: <i>w</i>, error: (e) => <b>{e.message}</b>, success: (q) => <u>{q.n}</u> })',
      ['q.status === "busy"', 'q.status === "error"', 'q.status === "success"'],
      '<i>w</i>',
    ),
    (
      'a view with idle',
      'q.view({ idle: <i>s</i>, busy: <i>w</i> })',
      ['q.status === "busy" && !q.asked', 'q.status === "busy" && q.asked'],
      '<i>s</i>',
    ),
    (
      'a view of an action',
      'a.view({ idle: <i>s</i>, success: ({ n }) => { const m = n + 1; return <b>{m}</b>; } })',
      ['a.status === "idle"', 'a.status === "success"'],
      '<i>s</i>',
    ),
  ]) {
    final result = _render('$q return <div>{$call}</div>;');
    final shown = result.html.replaceAll(RegExp('<template.*?</template>'), '');
    _equal(what, _all(result.html, 'test'), tests);
    _equal('$what: in the page', shown.contains(start), true);
    _equal('$what: warnings', result.warnings, const <String>[]);
  }
  for (final (what, body, expected) in [
    (
      'a view without markup',
      "return <p>{q.view({ busy: 'w', success: ({ n }) => n * 2 })}</p>;",
      'q.data.n * 2',
    ),
    (
      'a view of a constant name',
      "const text = q.view({ busy: 'w', success: (d) => d }); return <p>{text}</p>;",
      'q.data',
    ),
  ]) {
    final result = _render('$q $body');
    _equal(what, _all(result.html, 'bind'), [
      'q.status === "busy" ? "w" : q.status === "success" ? $expected : null',
    ]);
    _equal('$what: warnings', result.warnings, const <String>[]);
  }
  reports(
    'a view that is returned',
    '$q return q.view({ busy: <i>w</i>, error: <b>e</b> });',
    'what a component returns depends on {q.status}',
  );
  reports(
    'a view with cases that are not written into it',
    '$q const cases = { busy: <i>w</i> }; return <div>{q.view(cases)}</div>;',
    '{q.view(…)} does not follow the state',
  );
  _equal(
    'a view of an answer that is there',
    _render(
      'const q = cycle.query(() => [1, 2], []); '
      'return <div>{q.view({ idle: <i>s</i>, success: (l) => <b>{l.length}</b> })}</div>;',
    ).html.contains('>2</b>'),
    true,
  );
  reports(
    'useEffect without a list',
    '$n useEffect(() => { if (n < 3) setN(n + 1); }); return <p>{n}</p>;',
    'effects do not run in the browser',
  );
  reports(
    'state in the input of a query, in what the browser cannot do',
    "$n const t = cycle.query('a.b', { n: [n].reduce((a, x) => a + x, 1) }); "
        'return <button onClick={() => setN(2)}>{n}{t.status}</button>;',
    'is asked with the first value',
  );
  const add = "const add = cycle.action('a.b');";
  reports(
    'an action shown as a whole',
    '$add return <p>{add}</p>;',
    'use a part of it',
  );
  reports(
    'the action of a row shown as a whole',
    '$add const [l] = useState([1]); '
        'return <p>{l.map((i) => <b key={i}>{add.of(i)}</b>)}</p>;',
    'use a part of it',
  );
  reports(
    'an action with two inputs',
    '$n $add return <button onClick={() => add.run(n, 2)}>{n}</button>;',
    'takes one object',
  );
  reports(
    'the function of an action as the handler',
    '$add return <button onClick={add.run}>a</button>;',
    'run() of an action',
  );
  const cycle = "const t = cycle.state('a');";
  for (final (shown, message) in const [
    ('<p>{t}</p>', 'write {t.value}'),
    ('<p>{t}{1}</p>', 'write {t.value}'),
    ("<p>{t + '!'}</p>", 'write {t.value}'),
    ('<input value={t} />', 'write {t.value}'),
    ('<p>{t && <b>x</b>}</p>', 'write {t.value}'),
    ('<p>{t.map((i) => <b key={i}>{i}</b>)}</p>', 'write {t.value}'),
    ('<Inner name={t} />', 'write {t.value}'),
  ]) {
    reports(
      'a cycle state without its value: $shown',
      '$cycle return $shown;',
      message,
      'function Inner({ name }) { return <p>{name}</p>; }',
    );
  }
  for (final (handler, message) in const [
    ('{ for (const i of [1, 2]) setN(i); }', 'not in loops'),
    ('{ try { setN(2); } catch (e) {} }', 'not in loops or try'),
    ('{ const at = Date.now(); setN(at); }', 'only the server can work out'),
    ('{ if (window.innerWidth > 9) setN(2); }', 'cannot evaluate'),
    ('{ const { a, ...rest } = props; setN(rest); }', 'cannot evaluate'),
    ("{ setN(2); rpc('a', { at: Date.now() }); }", 'rpc() args may only read'),
  ]) {
    reports(
      handler,
      '$n return <button onClick={() => $handler}>{n}</button>;',
      message,
    );
  }
  reports(
    'an early return because of the state around',
    '$n return <main>$button<Inner n={n} /></main>;',
    once,
    'function Inner({ n }) { const [own, setOwn] = useState(1); '
        'if (n > 2) return <b />; '
        'return <p onClick={() => setOwn(own + 1)}>{own}</p>; }',
  );
  reports(
    'the first value of a state in a row that is added later',
    'const [l, setL] = useState([1]); '
        'return <main><button onClick={() => setL([...l, 2])}>+</button>'
        '{l.map((i) => <Inner key={i} n={i} />)}</main>;',
    'is worked out on the server',
    'const twice = (n) => { for (const x of [1]) return n * 2; }; '
        'function Inner({ n }) { const [own, setOwn] = useState(twice(n)); '
        'return <p onClick={() => setOwn(own + 1)}>{own}</p>; }',
  );
}

/// What a component with state has of the one around it.
void _linked() {
  void links(
    String what,
    String body,
    String parts, {
    List<Map<String, String>> props = const [],
    List<Map<String, String>> first = const [],
    List<String>? shown,
  }) {
    final result = _render(body, parts);
    List<Object?> all(String name) => [
      for (final value in _all(result.html, name)) jsonDecode(value),
    ];
    _equal(what, all('props'), props);
    _equal('$what: first values', all('first'), first);
    if (shown != null) _equal('$what: shown', _all(result.html, 'bind'), shown);
    _equal('$what: warnings', result.warnings, const <String>[]);
    _equal('$what: no mark is left', result.html.contains('\u0000'), false);
  }

  const n = 'const [n, setN] = useState(1);';
  const button = '<button onClick={() => setN(n + 1)}>+</button>';
  const inner =
      'function Inner({ n }) { const [on, setOn] = useState(true); '
      'return <p onClick={() => setOn(!on)}>{n}</p>; }';
  links(
    'a prop',
    '$n return <div>$button<Inner n={n} /></div>;',
    inner,
    props: [
      {r'n$': 'n'},
    ],
    shown: [r'n$'],
  );
  links(
    'a prop without state',
    '$n return <div>$button<Inner n={5} /></div>;',
    inner,
  );
  links(
    'a component that is no single element',
    '$n return <div>$button<Inner n={n} /></div>;',
    'function Inner({ n }) { const [on, setOn] = useState(true); '
        'return <><i>{n}</i><b onClick={() => setOn(!on)}>{on ? 1 : 2}</b></>; }',
    props: [
      {r'n$': 'n'},
    ],
    shown: [r'n$', 'on ? 1 : 2'],
  );
  links(
    'state with the same name in both',
    '$n return <div>$button<Inner m={n} /></div>;',
    'function Inner({ m }) { const [n, setN] = useState(true); '
        'return <p onClick={() => setN(!n)}>{m && n}</p>; }',
    props: [
      {r'n$': 'n'},
    ],
    shown: [r'n$ && n'],
  );
  links(
    'through a component that does not use it',
    '$n return <div>$button<Middle n={n} /></div>;',
    '$inner function Middle({ n }) { const [on, setOn] = useState(true); '
        'return <div onClick={() => setOn(!on)}><Inner n={n + 1} /></div>; }',
    props: [
      {r'n$': 'n'},
      {r'n$': r'n$'},
    ],
    shown: [r'n$ + 1'],
  );
  links(
    'the input of a query',
    '$n return <main>$button<Inner n={n} /></main>;',
    "function Inner({ n }, cycle) { const t = cycle.query('a.b', { n }); "
        'return <p>{t.status}</p>; }',
    props: [
      {r'n$': 'n'},
    ],
  );
  links(
    'what is between its tags',
    '$n return <main><Box>{n}{\' \'}</Box></main>;',
    'function Box({ children }) { const [on, setOn] = useState(true); '
        'return <p onClick={() => setOn(!on)}>{children}</p>; }',
    props: [
      {r'n$': 'n'},
    ],
    shown: [r'n$'],
  );
  const row = {r'item$': 'item', r'i$': 'i'};
  links(
    'a row, whose name is that of a state in it',
    'const [l, setL] = useState([{ name: 1 }]); '
        'return <ul onClick={() => setL([...l, { name: 2 }])}>'
        '{l.map((item, i) => <Row key={i} row={item} at={i} />)}</ul>;',
    'function Row({ row, at }) { const [item, setItem] = useState(row.name); '
        'return <li onClick={() => setItem(at)}>{item}{row.name}</li>; }',
    props: [
      {r'i$': 'i', r'item$': 'item'},
      row,
    ],
    first: [
      {'item': r'item$.name'},
    ],
    shown: ['item', r'item$.name', 'item', r'item$.name'],
  );
}

/// What the browser is told about `cycle.action()`.
void _actions() {
  void runs(
    String what,
    String body,
    Map<String, String> expected, {
    String parts = '',
    String event = 'click',
  }) {
    final result = _render(body, parts);
    final rpcs = _all(result.html, 'rpc');
    _equal(what, rpcs.isEmpty ? null : jsonDecode(rpcs.first), {
      event: expected,
    });
    _equal('$what: warnings', result.warnings, const <String>[]);
  }

  void shows(String what, String body, String expected, [String parts = '']) {
    final result = _render(body, parts);
    _equal(what, _all(result.html, 'bind').first, expected);
    _equal('$what: warnings', result.warnings, const <String>[]);
  }

  void fails(String what, String body, String message) {
    try {
      _render(body);
      _equal(what, 'no error', message);
    } catch (error) {
      _equal('$what ($error)', '$error'.contains(message), true);
    }
  }

  const add =
      "const add = cycle.action('tasks.add'); "
      "const [title, setTitle] = useState('a');";
  const addTitle = {
    'action': 'tasks.add',
    'args': '{title: title}',
    'into': 'add',
  };
  runs(
    'an action',
    '$add return <button onClick={() => add.run({ title })}>Add</button>;',
    addTitle,
  );
  runs(
    'an action of a form',
    '$add return <form onSubmit={(e) => { e.preventDefault(); '
        'add.run({ title }); }}><button>Add</button></form>;',
    addTitle,
    event: 'submit',
  );
  runs(
    'an action without input',
    '$add return <button onClick={() => add.run()}>Add</button>;',
    {'action': 'tasks.add', 'args': '{}', 'into': 'add'},
  );
  runs(
    'an action taken apart',
    "const { run } = cycle.action('tasks.add'); "
        'return <button onClick={() => run({ a: 1 })}>Add</button>;',
    {'action': 'tasks.add', 'args': '{a: 1}', 'into': 'h0'},
  );
  runs(
    'an action as a prop',
    '$add return <Inner save={add} title={title} />;',
    addTitle,
    parts:
        'function Inner({ save, title }) { return <button '
        'onClick={() => save.run({ title })}>Add</button>; }',
  );
  runs(
    'an action of a hook',
    "const list = useTasks(cycle, 'tasks'); "
        'return <button onClick={() => list.add.run({})}>Add</button>;',
    {'action': 'tasks.add', 'args': '{}', 'into': 'add'},
    parts:
        "function useTasks(cycle, name) { const add = cycle.action(name + '.add'); "
        'return { add }; }',
  );
  for (final (target, name) in const [
    ('const [all, setAll] = useState([]);', 'setAll'),
    ('const all = cycle.state([]);', 'all'),
  ]) {
    runs(
      'an action with a place for the answer: $target',
      "$target const load = cycle.action('tasks.list', { data: $name }); "
          'return <button onClick={() => load.run()}>Load</button>;',
      {'action': 'tasks.list', 'args': '{}', 'into': 'load', 'data': 'all'},
    );
  }

  runs(
    'an action with what follows a success',
    'const [title, setTitle] = useState(""); const asking = cycle.state(null); '
        "const add = cycle.action('tasks.add', "
        "{ reload: ['tasks.list', 'tasks.count'], reset: ['title', 'asking'] }); "
        'return <button onClick={() => add.run({ title })}>Add</button>;',
    {...addTitle, 'reset': 'title asking', 'reload': 'tasks.list tasks.count'},
  );
  runs(
    'one name instead of a list, for state declared later',
    "const add = cycle.action('tasks.add', { reload: 'tasks.list', reset: 'title' }); "
        'const [title, setTitle] = useState(""); '
        'return <button onClick={() => add.run({ title })}>Add</button>;',
    {...addTitle, 'reset': 'title', 'reload': 'tasks.list'},
  );
  runs(
    'what it is going to change',
    "const tasks = cycle.query('tasks.list'); const [title, setTitle] = useState(''); "
        "const count = cycle.state(0); const me = 'Ann'; "
        "const add = cycle.action('tasks.add', { expect: { "
        'tasks: (list, { title }) => [...list, { id: 0, title, by: me }], '
        'count: (n) => { if (n > 9) return n; return n + 1; } } }); '
        'return <button onClick={() => add.run({ title })}>Add</button>;',
    {
      ...addTitle,
      'expect:tasks.data':
          r'[...$was, {id: 0, title: $input.title, by: "Ann"}]',
      'expect:count': r'$was > 9 ? $was : $was + 1',
    },
  );
  runs(
    'what a function of a list makes of it',
    "const [title, setTitle] = useState('');"
        "const add = cycle.action('tasks.add', { expect: { tasks: rename } }); "
        "const tasks = cycle.state([{ name: 'a' }]); "
        'return <button onClick={() => add.run({ title })}>Add</button>;',
    {
      ...addTitle,
      'expect:tasks':
          r'$was.map(($item1, $index1) => $item1.name === "a" ? '
          r'{...$item1, title: $input.title} : $index1)',
    },
    parts:
        'const rename = (list, input) => list.map((task, i) => '
        "task.name === 'a' ? { ...task, title: input.title } : i);",
  );
  // Both hooks have a title, and each means its own.
  runs(
    'state of the hook the action is in',
    'const a = useField(cycle); const b = useField(cycle); '
        'return <button onClick={() => b.add.run({ title: b.title })}>{a.title}</button>;',
    {
      'action': 'tasks.add',
      'args': '{title: title_2}',
      'into': 'add_2',
      'reset': 'title_2',
    },
    parts:
        'function useField(cycle) { const [title, setTitle] = useState(""); '
        "const add = cycle.action('tasks.add', { reset: ['title'] }); "
        'return { title, add }; }',
  );
  runs(
    'state a hook was told the name of',
    "const [title, setTitle] = useState(''); const add = useAdd(cycle, ['title']); "
        'return <button onClick={() => add.run({ title })}>Add</button>;',
    {...addTitle, 'reset': 'title'},
    parts:
        'function useAdd(cycle, reset) { '
        "const add = cycle.action('tasks.add', { reset }); return add; }",
  );

  const list =
      "const [tasks] = useState([{ id: 7 }]); "
      "const finish = cycle.action('tasks.finish');";
  const finishRow = {
    'action': 'tasks.finish',
    'args': '{id: task.id}',
    'into': 'finish',
    'key': 'task.id',
  };
  runs(
    'an action of a row',
    '$list return <ul>{tasks.map((task) => <li key={task.id}><button '
        'onClick={() => finish.of(task.id).run({ id: task.id })}>x</button></li>)}</ul>;',
    finishRow,
  );
  runs(
    'an action of a row as a prop',
    '$list return <ul>{tasks.map((task) => '
        '<Row key={task.id} task={task} finish={finish.of(task.id)} />)}</ul>;',
    finishRow,
    parts:
        'function Row({ task, finish }) { return <li><button '
        'onClick={() => finish.run({ id: task.id })}>x</button></li>; }',
  );

  shows(
    'the status of an action',
    "$add return <p>{add.isBusy ? 'Saving' : 'Add'}</p>;",
    'add.status === "busy" ? "Saving" : "Add"',
  );
  shows(
    'a part of an action taken apart',
    "const { isBusy } = cycle.action('tasks.add'); "
        "return <p>{isBusy ? 'Saving' : 'Add'}</p>;",
    'h0.status === "busy" ? "Saving" : "Add"',
  );
  shows(
    'the error of an action',
    '$add return <p>{add.error?.message}</p>;',
    'add.error?.message',
  );
  shows(
    'the status of a row',
    '$list return <ul>{tasks.map((task) => <li key={task.id}>'
        "{finish.of(task.id).isBusy ? 'Saving' : 'Done'}</li>)}</ul>;",
    'finish.of[task.id].status === "busy" ? "Saving" : "Done"',
  );
  // One that never ran has no state in the browser.
  shows(
    'a row that did nothing yet',
    '$list return <ul>{tasks.map((task) => <li key={task.id}>'
        "{finish.of(task.id).isIdle ? 'Finish' : 'Wait'}</li>)}</ul>;",
    '(finish.of[task.id].status ?? "idle") === "idle" ? "Finish" : "Wait"',
  );
  _equal(
    'an action is idle in the first markup',
    _render("$add return <p>{add.status}{add.isIdle ? '!' : '?'}</p>;").html
        .replaceAll(RegExp('<[^>]*>'), ''),
    'idle!',
  );

  fails('an action without a name', 'cycle.action(); return <p/>;', 'the name');
  fails(
    'an action whose name is a path',
    "cycle.action('../x'); return <p/>;",
    'the name',
  );
  fails(
    'an unknown option',
    "cycle.action('a.b', { dta: 1 }); return <p/>;",
    'no option "dta"',
  );
  fails(
    'a function as a name to load again',
    "cycle.action('a.b', { reload: [() => 1] }); return <p/>;",
    'reload takes names',
  );
  for (final (name, state) in const [
    ('titel', "const [title] = useState('');"),
    ('setTitle', "const [title, setTitle] = useState('');"),
    ('other', "const other = cycle.action('a.c');"),
  ]) {
    fails(
      'a reset of $name',
      "$state const add = cycle.action('a.b', { reset: ['$name'] }); "
          'return <button onClick={() => add.run()}>a</button>;',
      'reset names "$name"',
    );
  }
  for (final (what, expect, message) in const [
    ('of nothing', '{ x: (x) => x }', 'expect names "x"'),
    ('of an action', '{ other: (x) => x }', 'expect names "other"'),
    ('without a function', '{ n: 1 }', 'expect has a function'),
    ('alone', '(x) => x', 'expect has a function'),
  ]) {
    fails(
      'something expected $what',
      "const n = cycle.state(1); const other = cycle.action('a.c'); "
          "const add = cycle.action('a.b', { expect: $expect }); "
          'return <button onClick={() => add.run()}>a</button>;',
      message,
    );
  }
  _equal(
    'something expected that only the server can work out',
    [
      for (final warning in _render(
        'const n = cycle.state([1]); '
        "const add = cycle.action('a.b', { expect: { n: (n) => n.reduce((a, b) => a + b) } }); "
        'return <button onClick={() => add.run()}>a</button>;',
      ).warnings)
        warning.contains('expects of "n" is not shown before the answer'),
    ],
    [true],
  );
  fails(
    'an answer for something that is no state',
    "cycle.action('a.b', { data: 1 }); return <p/>;",
    'data is the setter',
  );
  fails(
    'an action run by the render',
    "const add = cycle.action('a.b'); add.run(); return <p/>;",
    'for event handlers',
  );
}

/// The element that stands for an island names all the browser needs, whether
/// it is the component's own or one around `<>…</>`.
void _markers() {
  const query =
      "const t = cycle.query(() => cycle.service('tasks').call('list', {}), []);";
  for (final (what, markup) in const [
    ('an element', '<p>{t.status}</p>'),
    ('a fragment', '<><p>{t.status}</p><p>b</p></>'),
  ]) {
    final html = _render('$query return $markup;').html;
    _equal('the query of $what', _all(html, 'query'), [
      '[{"service":"tasks","method":"list","args":"{}","key":"t",'
          '"slot":"pending"}]',
    ]);
  }
  // Taken apart it has no name, and the answer still finds the state it is for.
  final html = _render(
    "const { data, isBusy } = cycle.query(() => cycle.service('a').call('b', {}), []); "
    "return <p>{isBusy ? 'wait' : data.name}</p>;",
  ).html;
  _equal('a query taken apart', _all(html, 'bind'), [
    'query_h0.status === "busy" ? "wait" : query_h0.data.name',
  ]);
  _equal('the query of a query taken apart', _all(html, 'query'), [
    '[{"service":"a","method":"b","args":"{}","key":"query_h0","slot":"pending"}]',
  ]);
}

/// `cycle.query('tasks.list', {…})`, by name instead of through a function.
void _queries() {
  void asks(String what, String body, String expected, [String parts = '']) {
    final result = _render(body, parts);
    _equal(what, _all(result.html, 'query').firstOrNull, expected);
    _equal('$what: warnings', result.warnings, const <String>[]);
  }

  const show = "return <p>{t.isBusy ? 'wait' : t.data.length}</p>;";
  asks(
    'a query by name',
    "const t = cycle.query('tasks.list', { page: 2 }); $show",
    '[{"service":"tasks","method":"list","args":"{\\"page\\":2}","key":"t","slot":"h0"}]',
  );
  asks(
    'a query without input',
    "const t = cycle.query('tasks.list'); $show",
    '[{"service":"tasks","method":"list","args":"{}","key":"t","slot":"h0"}]',
  );
  asks(
    'a query of a function without a dot',
    "const t = cycle.query('tasks'); $show",
    '[{"service":"","method":"tasks","args":"{}","key":"t","slot":"h0"}]',
  );
  asks(
    'a query of a function with several dots',
    "const t = cycle.query('shop.tasks.list'); $show",
    '[{"service":"shop.tasks","method":"list","args":"{}","key":"t","slot":"h0"}]',
  );
  asks(
    'a query of a hook, with a prop as input',
    'return <Tasks page={3} />;',
    '[{"service":"tasks","method":"list","args":"{\\"page\\":3}","key":"t","slot":"h0"}]',
    'function useTasks(cycle, page) { '
        "const t = cycle.query('tasks.list', { page }); return t; } "
        'function Tasks({ page }, cycle) { const t = useTasks(cycle, page); $show }',
  );
  asks(
    'both forms next to each other',
    "const t = cycle.query('a.b'); "
        "const u = cycle.query(() => cycle.service('c').call('d', {}), []); $show",
    '[{"service":"a","method":"b","args":"{}","key":"t","slot":"h0"},'
        '{"service":"c","method":"d","args":"{}","key":"u","slot":"pending"}]',
  );

  // State in the input goes to the browser as such; the rest is worked out.
  void follows(String what, String body, String expected, [String parts = '']) {
    final result = _render(body, parts);
    final queries = jsonDecode(_all(result.html, 'query').single) as List;
    _equal(what, (queries.last as Map)['args'], expected);
    _equal('$what: warnings', result.warnings, const <String>[]);
    final payload = result.hydration!.toJson()['islands']! as List;
    _equal(
      '$what: payload',
      (((payload.single as Map)['queries'] as List).last as Map)['args'],
      expected,
    );
  }

  const state = "const by = cycle.state('all');";
  follows(
    'state as input',
    "$state const t = cycle.query('tasks.list', { by: by.value }); $show",
    '{by: by}',
  );
  follows(
    'next to what is fixed, behind a constant, in the second query',
    "$state const page = 2; const input = { by: by.value.trim(), page }; "
        "const u = cycle.query('a.b'); "
        "const t = cycle.query('tasks.list', input); $show",
    '{by: by.trim(), page: 2}',
  );
  follows(
    'in a hook',
    '$state const t = useTasks(cycle, by.value); $show',
    '{by: by}',
    "function useTasks(cycle, by) { return cycle.query('tasks.list', { by }); }",
  );
  final html = _render(
    "const t = cycle.query('tasks.list'); "
    "return <p>{t.status}{t.isBusy ? '!' : '?'}</p>;",
  ).html;
  _equal(
    'it is busy in the markup',
    html.replaceAll(RegExp('<[^>]*>'), ''),
    'busy!',
  );

  for (final (call, message) in const [
    ("cycle.query('../x')", 'the name of a server function'),
    ("cycle.query('')", 'the name of a server function'),
    ("cycle.query('a.b', [])", 'an object as its input'),
    ("cycle.query('a.b', 3)", 'an object as its input'),
    ("cycle.query('a.b', { by: () => 1 })", 'cannot be sent'),
  ]) {
    try {
      _render('$call; return <p/>;');
      _equal(call, 'no error', message);
    } catch (error) {
      _equal('$call ($error)', '$error'.contains(message), true);
    }
  }

  // Failed on the server already, it says so in the form the browser has.
  final failed = _render(
    "const t = cycle.query(() => { throw 'boom'; }, []); "
    'return <p>{t.error.message}/{t.error}/{t.error.code}</p>;',
  ).html.replaceAll(RegExp('<[^>]*>'), '');
  _equal('the error of a query', failed, 'boom/boom/query_failed');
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

/// Names of server functions are checked by whoever has the functions.
void _unknownFunctions() {
  const known = {'tasks.list', 'tasks.add'};
  List<String> warnings(String body, {bool checked = true}) {
    final runtime = LahgRuntime(root: Directory.current);
    if (checked) {
      runtime.checkServerFunction = (name) =>
          known.contains(name) ? null : 'no $name';
    }
    return runtime
        .renderModuleSourceResult(
          '${Directory.current.path}/page.lah',
          'function App(props, cycle) {\n$body\n}\nexport default App;',
        )
        .warnings;
  }

  void warns(String what, String body, List<String> expected) =>
      _equal(what, warnings(body), expected);

  warns(
    'known names',
    "const list = cycle.query('tasks.list'); "
        "const add = cycle.action('tasks.add', { reload: ['tasks.list'] }); "
        'return <button onClick={() => add.run({})}>{list.status}</button>;',
    [],
  );
  warns(
    'an unknown query',
    "const list = cycle.query('tasks.lst'); return <p>{list.status}</p>;",
    ['no tasks.lst (page.lah:2:26)'],
  );
  warns(
    'an unknown action',
    "const add = cycle.action('tasks.ad'); return <p>{add.isBusy}</p>;",
    ['no tasks.ad (page.lah:2:26)'],
  );
  warns(
    'unknown names to reload',
    "const add = cycle.action('tasks.add', "
        "{ reload: ['tasks.list', 'tasks.all'] }); return <p>{add.isBusy}</p>;",
    ['no tasks.all (page.lah:2:64)'],
  );
  warns(
    'one unknown name to reload',
    "const add = cycle.action('tasks.add', { reload: 'tasks.all' }); "
        'return <p>{add.isBusy}</p>;',
    ['no tasks.all (page.lah:2:49)'],
  );
  warns(
    'an unknown name in rpc()',
    "const [n, setN] = useState(1); return <button onClick={() => "
        "rpc('tasks.ad', { n }, { data: setN })}>{n}</button>;",
    ['no tasks.ad (page.lah:2:66)'],
  );
  _equal(
    'without a server nothing is said',
    warnings(
      "const list = cycle.query('tasks.lst'); return <p>{list.status}</p>;",
      checked: false,
    ),
    const <String>[],
  );
}

/// `cycle.action('tasks.add', { open: '/tasks/:id' })`.
void _opened() {
  RenderResult render(String options, [String before = '']) =>
      (LahgRuntime(root: Directory.current)
            ..checkAddress = (address) =>
                address.startsWith('/tasks') ? null : 'no page $address')
          .renderModuleSourceResult(
            '${Directory.current.path}/page.lah',
            'function App({ next }, cycle) {\n$before\n'
                "const add = cycle.action('a.b', { $options }); return "
                '<button onClick={() => add.run()}>a</button>;\n}\n'
                'export default App;',
          );
  String rpc(String extra) =>
      '[{"click":{"action":"a.b","args":"{}","into":"add"$extra}}]';

  final fine = render("open: '/tasks/:id'");
  _equal('a page to open', _all(fine.html, 'rpc'), rpc(',"open":"/tasks/:id"'));
  _equal('a page to open: warnings', fine.warnings, const <String>[]);
  for (final none in ['open: next', "open: next ?? ''", 'open: null']) {
    _equal('$none is none', _all(render(none).html, 'rpc'), rpc(''));
  }
  _equal('an unknown page to open', render("open: '/taks'").warnings, [
    'no page /taks (page.lah:3:41)',
  ]);
  final follows = render(
    "open: all.value ? '/tasks' : '/tasks/open'",
    'const all = cycle.state(true);',
  ).warnings;
  _equal('a page that follows the state', follows.length, 1);
  _equal('$follows', '$follows'.contains('does not follow it'), true);
  for (final (wrong, message) in const [
    ("open: 'https://a.test'", 'takes an address of this site'),
    ("open: 'tasks'", 'takes an address of this site'),
    ('open: 3', 'open takes an address'),
    ("open: () => '/tasks'", 'open takes an address'),
    ("goTo: '/tasks'", 'it takes data, reset, reload, open and expect'),
  ]) {
    try {
      render(wrong);
      _equal(wrong, 'no error', message);
    } on CycleUseException catch (error) {
      _equal('$wrong ($error)', error.message.contains(message), true);
    }
  }
}

/// `cycle.navigator` in event handlers.
void _navigator() {
  const known = {'/tasks', '/tasks/:id'};
  RenderResult render(String body, [String parts = '']) {
    final runtime = LahgRuntime(root: Directory.current)
      ..checkAddress = (address) =>
          known.contains(address) ? null : 'no page $address';
    return runtime.renderModuleSourceResult(
      '${Directory.current.path}/page.lah',
      '$parts\nfunction App(props, cycle) {\n$body\n}\nexport default App;',
    );
  }

  String button(String call) =>
      'return <button onClick={() => $call}>a</button>;';

  void goes(String what, String body, List<String> expected, [String? parts]) {
    final result = render(body, parts ?? '');
    _equal(what, _all(result.html, 'go'), expected);
    _equal('$what: warnings', result.warnings, const <String>[]);
    _equal('$what: islands', result.html.contains('data-lahg-island'), true);
  }

  const toTasks = r'{"click":{"method":"to","address":"\"/tasks\""}}';
  const back = '{"click":{"method":"back"}}';
  goes('an address', button("cycle.navigator.to('/tasks')"), [toTasks]);
  goes('back', button('cycle.navigator.back()'), [back]);
  goes(
    'a value from the state',
    'const id = cycle.state(3); return <button onClick={() => '
        "cycle.navigator.replace('/tasks/:id', { id: id.value })}>a</button>;",
    [
      r'{"click":{"method":"replace","address":"\"/tasks/:id\"",'
          '"values":"{id: id}"}}',
    ],
  );
  goes(
    'what the field holds',
    "return <select onChange={(e) => cycle.navigator.to('/tasks/:id', "
        '{ id: e.target.value })}></select>;',
    [
      r'{"change":{"method":"to","address":"\"/tasks/:id\"",'
          r'"values":"{id: $event.target.value}"}}',
    ],
  );
  goes(
    'an address that depends on the state',
    'const all = cycle.state(true); return <button onClick={() => '
        "cycle.navigator.to(all.value ? '/a' : '/b')}>a</button>;",
    [r'{"click":{"method":"to","address":"all ? \"/a\" : \"/b\""}}'],
  );
  goes(
    'rows of a list in the state',
    'const rows = cycle.state([{ id: 1 }]); return <ul>{rows.value.map((t) => '
        "<li key={t.id} onClick={() => cycle.navigator.to('/tasks/:id', "
        '{ id: t.id })}>{t.id}</li>)}</ul>;',
    List.filled(
      2, // the row and the example for the browser
      r'{"click":{"method":"to","address":"\"/tasks/:id\"",'
      '"values":"{id: t.id}"}}',
    ),
  );

  goes(
    'the query of the address',
    "return <select onChange={(e) => cycle.navigator.setQuery({ "
        'filter: e.target.value, page: null })}></select>;',
    [
      '{"change":{"method":"setQuery",'
          r'"values":"{filter: $event.target.value, page: null}"}}',
    ],
  );
  goes(
    'an object from the state as the query',
    "const by = cycle.state({ q: 'a' }); return <button onClick={() => "
        'cycle.navigator.setQuery(by.value)}>a</button>;',
    ['{"click":{"method":"setQuery","values":"by"}}'],
  );

  // Other names for the same thing.
  goes(
    'the navigator in a constant',
    'const nav = cycle.navigator; ${button("nav.to('/tasks')")}',
    [toTasks],
  );
  goes(
    'a method taken out',
    'const { back } = cycle.navigator; ${button('back()')}',
    [back],
  );
  goes('the navigator as a parameter', 'return <Back />;', [
    back,
  ], 'function Back(props, { navigator }) { ${button('navigator.back()')} }');
  goes('a function of the module', button('open(cycle)'), [
    toTasks,
  ], "function open(cycle) { cycle.navigator.to('/tasks'); }");
  const pressed =
      "return <Press onPress={() => cycle.navigator.to('/tasks')} />;";
  goes(
    'a handler passed on',
    pressed,
    [toTasks],
    'function Press({ onPress }) { return <button onClick={onPress}>a</button>; }',
  );
  goes(
    'a handler passed to a component with state',
    pressed,
    [toTasks],
    'function Press({ onPress }, cycle) { const n = cycle.state(0); '
        'return <button onClick={() => onPress()}>{n.value}</button>; }',
  );

  // Inside of an island a component stays part of it: what it is given goes on
  // following the state.
  final inside = render(
    'const n = cycle.state(1); return <div><Row id={n.value} /></div>;',
    'function Row({ id }, cycle) { return <button onClick={() => '
        "cycle.navigator.to('/tasks/:id', { id })}>{id}</button>; }",
  ).html;
  _equal('one island', 'data-lahg-island'.allMatches(inside).length, 1);
  _equal('its text follows', _all(inside, 'bind'), ['n']);
  _equal(
    'without the navigator there is no island',
    render('return <button onClick={() => 1}>a</button>;').html,
    '<button>a</button>',
  );

  void warns(String what, String body, String expected) {
    final warnings = render(body).warnings;
    _equal('$what: one warning', warnings.length, 1);
    _equal('$what ($warnings)', '$warnings'.contains(expected), true);
  }

  warns(
    'an unknown page',
    button("cycle.navigator.to('/taks')"),
    'no page /taks (page.lah:3:',
  );
  warns(
    'an action runs as well',
    "const add = cycle.action('a.b'); return <button onClick={() => "
        "{ add.run(); cycle.navigator.to('/tasks'); }}>a</button>;",
    'only the call happens',
  );
  final condition = render(
    'const n = cycle.state(1); return <button onClick={() => '
    "n.value && cycle.navigator.to('/tasks')}>a</button>;",
  );
  _equal('a condition', _all(condition.html, 'run'), [
    r'{"click":[{"if":"n","then":[{"go":{"method":"to","address":"\"/tasks\""}}]}]}',
  ]);
  _equal('a condition: warnings', condition.warnings, const <String>[]);
  final never = render(
    'return <button onClick={() => { if (props.a) cycle.navigator.back(); }}>'
    'a</button>;',
  );
  _equal(
    'one the server can decide',
    never.html.contains('data-lahg-go'),
    false,
  );
  _equal('one the server can decide: warnings', never.warnings, const []);
  warns(
    'the method itself as the handler',
    'return <button onClick={cycle.navigator.back}>a</button>;',
    'cannot evaluate',
  );
  warns(
    'what the browser cannot know',
    "return <button onClick={() => cycle.navigator.to([1].reduce((a, x) => x))}>a</button>;",
    'may only read island state',
  );

  for (final (call, message) in const [
    ("cycle.navigator.push('/a')", 'it has to, replace, back and setQuery'),
    ('cycle.navigator.to()', 'takes an address'),
    ("cycle.navigator.to('/a', {}, 1)", 'takes an address'),
    ("cycle.navigator.back('/a')", 'takes nothing'),
    ("cycle.navigator.to('tasks')", 'an address of this site'),
    ("cycle.navigator.to('https://a.test')", 'an address of this site'),
    ("cycle.navigator.replace('//a.test')", 'an address of this site'),
    ('cycle.navigator.setQuery()', 'takes an object of texts'),
    ("cycle.navigator.setQuery('a=b')", 'takes an object of texts'),
    ('cycle.navigator.setQuery({}, {})', 'takes an object of texts'),
    ('cycle.navigator.setQuery({ a: [1] })', 'takes an object of texts'),
    ('cycle.navigator.to(3)', 'an address of this site'),
    ("cycle.navigator.to('/tasks/:id')", 'needs a value for ":id"'),
    ("cycle.navigator.to('/tasks/:id', { it: 1 })", 'needs a value for ":id"'),
    ("cycle.navigator.to('/tasks', { id: 1 })", 'has no place ":id"'),
  ]) {
    try {
      render(button(call));
      _equal(call, 'no error', message);
    } on CycleUseException catch (error) {
      _equal('$call ($error)', error.message.contains(message), true);
      _equal('$call: place', error.span?.start.line, 3);
    }
  }
  try {
    render("cycle.navigator.to('/tasks'); return <p/>;");
    _equal('during the render', 'no error', 'an error');
  } on CycleUseException catch (error) {
    _equal('$error', error.message.contains('is for event handlers'), true);
  }
}

/// `cycle.state(first, { share: 'name' })`.
void _sharedState() {
  const panel = "const open = cycle.state(false, { share: 'panel' });";
  const other =
      "function Other(props, cycle) { const isOpen = cycle.state(false, { share: 'panel' });"
      ' return <button onClick={() => isOpen.value = !isOpen.value}>{isOpen.value}</button>; }';

  final result = _render(
    '$panel return <main><p>{open.value}</p><Other /></main>;',
    other,
  );
  _equal('no warnings', result.warnings, []);
  _equal('each island says what it shares', _all(result.html, 'share'), [
    '{"open":"panel"}',
    '{"isOpen":"panel"}',
  ]);
  _equal('and changes its own', _all(result.html, 'update'), [
    '{"isOpen":"!isOpen"}',
  ]);
  _equal(
    'state that is not shared says nothing',
    _render('const n = cycle.state(1); return <p>{n.value}</p>;').html
        .contains('data-lahg-share'),
    false,
  );
  _equal(
    'a name is taken from what the page knows',
    _all(
      _render(
        "const id = 7; const n = cycle.state(1, { share: `note-\${id}` }); return <p>{n.value}</p>;",
      ).html,
      'share',
    ),
    ['{"n":"note-7"}'],
  );

  // The first one rendered has the say, so the page agrees with itself.
  RenderResult both(String first, String second) => _render(
    'const a = cycle.state($first, { share: "list" }); '
        'return <main><b>{a.value.length}</b><Other /></main>;',
    'function Other(props, cycle) { const b = cycle.state($second, { share: "list" }); '
        'return <i>{b.value.length}</i>; }',
  );
  _equal('the same twice', both('[{ a: 1 }]', '[{ a: 1 }]').warnings, []);
  final differs = both('[1, 2]', '[]');
  _equal('the first counts', differs.html.contains('>2</i>'), true);
  _equal('and that is said once', differs.warnings.length, 1);
  _equal(
    'with both places (${differs.warnings})',
    '${differs.warnings}'.contains('rendered before it (page.lah:3:') &&
        '${differs.warnings}'.contains('(page.lah:1:'),
    true,
  );

  List<String> names(String first, String second) => _render(
    "const a = cycle.state(1, { share: '$first' }); return <p>{a.value}<Other /></p>;",
    "function Other(props, cycle) { const b = cycle.state(1, { share: '$second' }); "
        'return <i>{b.value}</i>; }',
  ).warnings;
  final misspelled = names('panelOpen', 'panelOpne');
  _equal('a misspelled name: $misspelled', misspelled.length, 1);
  _equal('says which', '$misspelled'.contains('did you mean "'), true);
  _equal('other names', names('panel', 'draft'), []);
  _equal('numbered names', names('tab-1', 'tab-2'), []);

  // Kept for the other pages.
  final kept = _render(
    "const a = cycle.state('', { share: 'draft-a', keep: true }); "
    "const b = cycle.state('', { share: 'other', keep: false }); "
    "const c = cycle.state('', { share: 'draft-c', keep: true }); "
    'return <p>{a.value}{b.value}{c.value}</p>;',
  );
  _equal('the names that are kept', _all(kept.html, 'keep'), [
    'draft-a draft-c',
  ]);
  // The other place may be on another page.
  _equal('similar names that are kept', kept.warnings, []);
  final partly = _render(
    "const a = cycle.state('', { share: 'draft', keep: true }); return <p>{a.value}<Other /></p>;",
    "function Other(props, cycle) { const b = cycle.state('', { share: 'draft' }); "
        'return <i>{b.value}</i>; }',
  ).warnings;
  _equal('kept in one place only: $partly', partly.length, 1);
  _equal('says so', '$partly'.contains('keep: true in one place'), true);

  // New rows are copies of one template, with one name.
  List<String> rows(String list) => _render(
    'const all = $list; return <ul>{all.map((id) => <Row key={id} id={id} />)}</ul>;',
    "function Row({ id }, cycle) { const n = cycle.state(1, { share: `row-\${id}` }); "
        'return <li>{n.value}</li>; }',
  ).warnings;
  _equal('rows that stay', rows('[1, 2]'), []);
  final changing = rows('cycle.state([1, 2]).value');
  _equal('rows that change: $changing', changing.length, 1);
  _equal('why', '$changing'.contains('would all share the same'), true);

  // A template is no part of the page yet.
  final hidden = _render(
    '$panel return <main>{open.value && <Other />}</main>;',
    other.replaceFirst('cycle.state(false', 'cycle.state(true'),
  );
  _equal('in a template', hidden.warnings, []);
  _equal('which shares, too', _all(hidden.html, 'share').length, 2);

  for (final (call, message) in const [
    ('cycle.state(1, { keep: true })', 'keep needs share'),
    ("cycle.state(1, { share: 'a', keep: 'yes' })", 'keep is true or false'),
    ("cycle.state(1, { shared: 'a' })", 'has no option "shared"'),
    ("cycle.state(1, 'a')", 'takes an object as its options'),
    ('cycle.state(1, { share: true })', 'share takes a name'),
    ("cycle.state(1, { share: '' })", 'share takes a name'),
    ("cycle.state(1, { share: 'a b' })", 'share takes a name'),
    ('cycle.state(1, { share: null })', 'share takes a name'),
  ]) {
    try {
      _render('const n = $call; return <p>{n.value}</p>;');
      _equal(call, 'no error', message);
    } on CycleUseException catch (error) {
      _equal('$call ($error)', error.message.contains(message), true);
      _equal('$call: place', error.span?.start.line, 3);
    }
  }
}

/// The new state of a handler is JSON, whatever is in its texts.
void _texts() {
  for (final text in [
    'plain',
    r'a "b" \\ c',
    'Grüße – \u2028 😀',
    r'\n </b>',
  ]) {
    final html = _render(
      "const [t, setT] = useState(''); return <button "
      "onClick={() => setT('$text')}>{t}</button>;",
    ).html;
    String attribute(String name) =>
        _unescape(RegExp('$name="([^"]*)"').firstMatch(html)!.group(1)!);
    final updates = jsonDecode(attribute('data-lahg-update')) as Map;
    _equal('keys for $text', updates.keys.join(), 't');
    final value = jsonDecode(updates['t'] as String);
    _equal(
      'the text $text',
      value,
      jsonDecode('"${text.replaceAll('"', r'\"')}"'),
    );
    _equal('its event', attribute('data-lahg-on'), '{"click":["t"]}');
  }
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

  // A style is on the page anyway, so one that was given goes along with it.
  const look =
      "const LOOK = { top: 2, color: 'red' }; const USER = { hash: 'geheim' };";
  String? styleOf(String style) {
    final result = _render(
      'const n = cycle.state(1); return <p style={$style} '
      'onClick={() => n.value++}>{n.value}</p>;',
      look,
    );
    _equal('$style: warnings', result.warnings, const <String>[]);
    final attrs = _all(result.html, 'attrs').singleOrNull;
    return attrs == null ? null : (jsonDecode(attrs) as Map)['style'] as String;
  }

  _equal(
    'a style with another one in it',
    styleOf('{ ...LOOK, left: n.value }'),
    '{...{top: 2, color: "red"}, left: n}',
  );
  _equal(
    'a style chosen by state',
    styleOf('n.value > 1 ? LOOK : { ...LOOK, top: 0 }'),
    'n > 1 ? {top: 2, color: "red"} : {...{top: 2, color: "red"}, top: 0}',
  );
  _equal('a style that stays', styleOf('{ ...LOOK, left: 1 }'), null);

  // Anywhere else it is not said aloud, and the developer hears that.
  final other = _render(
    'const n = cycle.state(1); return <p data-user={{ ...USER, n: n.value }.n} '
    'title={{ ...USER, n: n.value }.hash ? 1 : n.value} onClick={() => n.value++}>{n.value}</p>;',
    look,
  );
  _equal('not in others', other.html.contains('geheim'), false);
  _equal(
    'which is reported',
    other.warnings.every((w) => w.contains('does not follow the state')) &&
        other.warnings.isNotEmpty,
    true,
  );
}
