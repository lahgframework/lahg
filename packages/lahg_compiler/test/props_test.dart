// Tests for props inside islands: state and handlers given to a component
// reach the elements it renders, in terms the browser can evaluate.
// Run with: dart run test/props_test.dart

import 'dart:convert';
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

void main() {
  stdout.writeln('== props inside islands');
  _patterns();
  _bindings();
  _handlers();
  _names();
  _children();
  _lists();
  _fields();
  _rows();
  _values();
  _boundaries();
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

const _button = r'''
function Button({ variant = 'primary', busy, disabled, className, children, ...rest }) {
  const base = 'btn btn-' + variant;
  return <button {...rest} className={className ? base + ' ' + className : base} disabled={busy || disabled}>{children}</button>;
}
''';

/// Renders [body] as the body of a component with state, next to [parts].
RenderResult _render(String body, {String parts = _button}) {
  final runtime = LahgRuntime(root: Directory.current);
  return runtime.renderModuleSourceResult(
    '${Directory.current.path}/page.lah',
    '$parts\nfunction App() {\n$body\n}\nexport default App;',
  );
}

/// The `data-lahg-*` attributes of the element with [marker] in its tag,
/// decoded where they hold JSON.
Map<String, Object?> _bindingsOf(String html, String marker) {
  final tag = RegExp('<[a-z]+[^>]*$marker[^>]*>').firstMatch(html)?.group(0);
  if (tag == null) return {'missing': marker};
  return {
    for (final match in RegExp('data-lahg-([a-z]+)="([^"]*)"').allMatches(tag))
      if (!const {'island', 'state'}.contains(match[1]))
        match[1]!: switch (_unescape(match[2]!)) {
          final text when text.startsWith('{') => jsonDecode(text),
          final text => text,
        },
  };
}

String _unescape(String text) => text
    .replaceAll('&quot;', '"')
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

void _patterns() {
  String page(String source) =>
      _render('return <p>{show()}</p>;', parts: source).html;

  _equal(
    'rename, default and rest in parameters',
    page(r'''function f({ a, b: c, d = 4, ...rest }) {
      return [a, c, d, rest.b === undefined, rest.e, rest.g].join(' ');
    }
    function show() { return f({ a: 1, b: 2, e: 5, g: 6 }); }'''),
    '<p>1 2 4 true 5 6</p>',
  );
  _equal(
    'array patterns in parameters',
    page('''function f([a, b = 2, ...rest]) { return [a, b, rest.length].join(' '); }
    function show() { return f([1, null, 3, 4]); }'''),
    '<p>1 2 2</p>',
  );
  _equal(
    'rest in declarations',
    page('''function show() {
      const { a, ...others } = { a: 1, b: 2, c: 3 };
      const [first, ...more] = [7, 8, 9];
      return [a, others.a === undefined, others.b, others.c, first, more.join('')].join(' ');
    }'''),
    '<p>1 true 2 3 7 89</p>',
  );
  for (final source in const [
    'function f({ ...rest, a }) { return 1; }',
    'const [...rest, a] = [1, 2];',
  ]) {
    var error = '';
    try {
      _render('return null;', parts: source);
    } on ParseException catch (e) {
      error = '$e';
    }
    _equal(
      'rest comes last: $source',
      error.contains('a rest element must be the last one'),
      true,
    );
  }
}

void _bindings() {
  final html = _render(r'''
  const [count, setCount] = useState(0);
  const [text, setText] = useState('a');
  return <div>
    <Button data-id="own" busy={count > 9} disabled={text === ''}>x</Button>
    <Button data-id="none" variant="ghost" busy={false}>x</Button>
    <Button data-id="class" className={count > 1 ? 'many' : ''}>x</Button>
    <Button data-id="spread" title={'n: ' + count} aria-label={text}>x</Button>
  </div>;''').html;
  _equal('an expression of state', _bindingsOf(html, 'data-id="own"'), {
    'attrs': {'disabled': 'count > 9 || text === ""'},
  });
  _equal('props without state', _bindingsOf(html, 'data-id="none"'), {});
  _equal(
    'props without state render',
    html.contains('<button data-id="none" class="btn btn-ghost">x</button>'),
    true,
  );
  _equal('fixed parts become literals', _bindingsOf(html, 'data-id="class"'), {
    'class':
        '(count > 1 ? "many" : "") ? "btn btn-primary " + '
        '(count > 1 ? "many" : "") : "btn btn-primary"',
  });
  _equal('attributes from ...rest', _bindingsOf(html, 'data-id="spread"'), {
    'attrs': {'title': '"n: " + count', 'aria-label': 'text'},
  });

  final deep = _render(
    r'''
  const [open, setOpen] = useState(false);
  return <Outer on={open} label="Menu" />;''',
    parts: r'''
function Inner(props) {
  const { on, ...others } = props;
  const word = on ? 'shown' : 'hidden';
  return <i id="deep" {...others} data-x={word + '!'} htmlFor={props.on ? 'a' : 'b'}>{props.label} {word}</i>;
}
function Outer(props) { const p = props; return <Inner on={!p.on} label={p.label} />; }''',
  ).html;
  _equal('through several components', _bindingsOf(deep, 'id="deep"'), {
    'attrs': {
      'data-x': '(!open ? "shown" : "hidden") + "!"',
      'for': '!open ? "a" : "b"',
    },
  });
  _equal(
    'text among other text',
    _unescape(deep).contains(
      '>Menu <span data-lahg-bind="!open ? "shown" : "hidden"">shown</span></i>',
    ),
    true,
  );

  final fallback = _render(
    r'''
  const [size, setSize] = useState(null);
  return <Box size={size} />;''',
    parts:
        "function Box({ size = 'm' }) { return <i id=\"b\" title={size}/>; }",
  ).html;
  _equal('a default in place of state', _bindingsOf(fallback, 'id="b"'), {
    'attrs': {'title': 'size ?? "m"'},
  });
  _equal('its first value', fallback.contains('title="m"'), true);
}

void _handlers() {
  final result = _render(
    r'''
  const [count, setCount] = useState(0);
  const [query, setQuery] = useState('');
  const [found, setFound] = useState(null);
  const reset = () => { setCount(0); setQuery(''); };
  return <div>
    <Button data-id="inline" onClick={() => setCount(count + 1)}>x</Button>
    <Button data-id="named" onClick={reset}>x</Button>
    <Button data-id="calls" onClick={() => reset()}>x</Button>
    <Button data-id="rpc" onClick={() => rpc('a.find', { q: query, n: 2 }, { data: setFound })}>x</Button>
    <Field value={query} onChange={setQuery} onPick={(item, by) => setCount(item + by + count)} />
  </div>;''',
    parts:
        '$_button\n'
        r'''
function Field({ value, onChange, onPick, onLeave }) {
  const step = 3;
  return <label>
    <input id="i" value={value} onInput={(e) => onChange && onChange(e.target.value)} onBlur={() => onLeave && onLeave()} />
    <Button data-id="pick" onClick={() => onPick(value.length, step)}>x</Button>
    <Button data-id="maybe" onClick={() => onLeave?.()}>x</Button>
  </label>;
}''',
  );
  final html = result.html;
  Map<String, Object?> click(Map<String, String> updates) => {
    'update': updates,
    'on': {'click': updates.keys.toList()},
  };
  _equal(
    'an arrow function',
    _bindingsOf(html, 'data-id="inline"'),
    click({'count': 'count + 1'}),
  );
  final reset = click({'count': '0', 'query': '""'});
  _equal('a local function', _bindingsOf(html, 'data-id="named"'), reset);
  _equal('a call of one', _bindingsOf(html, 'data-id="calls"'), reset);
  _equal('a server call', _bindingsOf(html, 'data-id="rpc"'), {
    'rpc': {
      'click': {
        'action': 'a.find',
        'args': '{q: query, n: 2}',
        'data': 'found',
      },
    },
  });
  _equal('a setter as a callback', _bindingsOf(html, 'id="i"'), {
    'update': {'query': r'$event.target.value'},
    'on': {
      'input': ['query'],
    },
    'value': 'query',
  });
  _equal(
    'arguments of a callback',
    _bindingsOf(html, 'data-id="pick"'),
    click({'count': 'query.length + 3 + count'}),
  );
  _equal('a callback nobody gave', _bindingsOf(html, 'data-id="maybe"'), {});
  _equal('no warnings', result.warnings, []);

  final recursive = _render('''
  const [n, setN] = useState(0);
  const loop = () => loop();
  return <div><Button onClick={loop}>{n}</Button></div>;''');
  _equal('recursion ends', recursive.html.contains('data-lahg-on'), false);

  final broken = _render('''
  const [n, setN] = useState(0);
  return <div><Button onClick={() => setN(compute(n))}>{n}</Button></div>;''');
  _equal('what the browser cannot do is reported', broken.warnings, [
    'event handler onClick updates island state in a way the browser runtime '
        'cannot evaluate',
  ]);
}

void _names() {
  // Every name inside `Row` is also a piece of state around it.
  final html = _render(
    r'''
  const [count, setCount] = useState(1);
  const [label, setLabel] = useState('outer');
  const [option, setOption] = useState('o');
  return <Row count={7} label={count} />;''',
    parts: r'''
function Row({ count, label, option }) {
  const names = ['a', 'b'];
  return <p id="p" title={count} lang={label} dir={option}>{names.map((option) => <i title={option}/>)}</p>;
}''',
  ).html;
  _equal('props hide state of the same name', _bindingsOf(html, 'id="p"'), {
    'attrs': {'lang': 'count'},
  });
  _equal('so do parameters', html.contains('<i title="a"></i>'), true);

  final changed = _render(
    r'''
  const [on, setOn] = useState(true);
  return <Box on={on} />;''',
    parts: r'''
function Box({ on }) {
  let word = 'off';
  if (on) word = 'on';
  return <i id="b" title={word} lang={word + on} />;
}''',
  ).html;
  _equal(
    'a variable that changes is left alone',
    _bindingsOf(changed, 'id="b"'),
    {},
  );
  _equal('and rendered', changed.contains('title="on" lang="ontrue"'), true);
}

void _children() {
  final html = _render(
    r'''
  const [busy, setBusy] = useState(false);
  const [n, setN] = useState(2);
  return <div>
    <Button>{busy ? 'Saving' : 'Save'} {n}</Button>
    <Button>{busy && <b>!</b>}</Button>
    <Text>{n}</Text>
  </div>;''',
    parts:
        '$_button\n'
        'function Text({ children }) { return <textarea>{children}</textarea>; }',
  ).html;
  final plain = _unescape(html);
  _equal(
    'children follow the state',
    plain.contains(
      '<span data-lahg-bind="busy ? "Saving" : "Save"">Save</span> '
      '<span data-lahg-bind="n">2</span></button>',
    ),
    true,
  );
  _equal('conditional children', plain.contains('data-lahg-test="busy"'), true);
  _equal(
    'no markup in raw text',
    html.contains('<textarea>2</textarea>'),
    true,
  );
  final outside = LahgRuntime(root: Directory.current).renderModuleSourceResult(
    '${Directory.current.path}/page.lah',
    '$_button function App() { return <Button title="t">a {1}</Button>; }\n'
        'export default App;',
  );
  _equal(
    'nothing is added without state',
    outside.html,
    '<button title="t" class="btn btn-primary">a 1</button>',
  );
}

void _lists() {
  final html = _render(
    r'''
  const [items, setItems] = useState([{ id: 1, name: 'a' }]);
  const [picked, setPicked] = useState(0);
  return <ul>{items.map((item) => <Row key={item.id} todo={item} on={picked === item.id} onPick={(id) => setPicked(id)} />)}</ul>;''',
    parts:
        '$_button\n'
        r'''
function Row({ todo, on, onPick }) {
  return <li className={on ? 'on' : ''}><i title={todo.name}/><Button data-id="r" onClick={() => onPick(todo.id)}>x</Button></li>;
}''',
  ).html;
  _equal('an item given to a component', _bindingsOf(html, 'data-id="r"'), {
    'update': {'picked': 'item.id'},
    'on': {
      'click': ['picked'],
    },
  });
  _equal(
    'its properties',
    '&quot;title&quot;:&quot;item.name&quot;'.allMatches(html).length,
    2, // the row and the template for new ones
  );
  _equal(
    'state and item together',
    html.contains('data-lahg-class="picked === item.id ? '),
    true,
  );
}

void _fields() {
  final html = _render(
    r'''
  const [form, setForm] = useState({values: {email: '', name: 'x'}, touched: {}});
  return <div><Field name="email" form={form} setForm={setForm} /></div>;''',
    parts: r'''
function Field({ name, form, setForm }) {
  return <input id="f" title={form.values[name]}
    onInput={(e) => setForm({...form, values: {...form.values, [name]: e.target.value}})}
    onBlur={() => setForm({...form, touched: {...form.touched, [name]: true}})} />;
}''',
  ).html;
  _equal('one field of many, and two events', _bindingsOf(html, 'id="f"'), {
    'update': {
      'form': r'{...form, values: {...form.values, ...{email: $event.target.value}}}',
      'blur form': '{...form, touched: {...form.touched, ...{email: true}}}',
    },
    'on': {
      'input': ['form'],
      'blur': ['form'],
    },
    'attrs': {'title': 'form.values["email"]'},
  });
  _equal(
    'a key from the row',
    _render(
      r'''
  const [on, setOn] = useState({});
  const items = [{id: 'a'}];
  return <ul>{items.map((item) => <li key={item.id}><i data-id="k" onClick={() => setOn({...on, [item.id]: !on[item.id]})}/></li>)}</ul>;''',
    ).html.contains('...{a: !on['),
    true,
  );
  _equal(
    'computed keys while rendering',
    _render(r'''
  const key = 'b';
  const all = {a: 1, [key]: 2, [key + 'c']: 3};
  return <p>{all.b + all.bc}</p>;''').html.contains('>5</p>'),
    true,
  );
}

void _rows() {
  final result = _render(
    r'''
  const [page, setPage] = useState(1);
  const pages = [1, 2];
  const twice = page * 2;
  return <div><Pages all={pages} current={page} onPick={setPage} />
    {pages.map((p) => <i data-id="own" title={twice + p} onClick={() => setPage(p)}/>)}
    <i data-id="twice" onClick={() => setPage(twice)}/></div>;''',
    parts: r'''
function Pages({ all, current, onPick }) {
  return <nav>{all.map((p) => <b data-id="of" className={p === current ? 'on' : ''} onClick={() => onPick(p)}/>)}</nav>;
}''',
  );
  final html = result.html;
  final own = _bindingsOf(html, 'data-id="own"');
  _equal('what they show', own.remove('attrs'), {'title': 'page * 2 + 1'});
  _equal('rows of a fixed list', own, {
    'update': {'page': '1'},
    'on': {
      'click': ['page'],
    },
  });
  _equal(
    'and in a component',
    [
      for (final match in RegExp(
        'data-lahg-update="([^"]*)"',
      ).allMatches(html.substring(0, html.indexOf('</nav>'))))
        match[1]!.replaceAll('&quot;', '"'),
    ],
    ['{"page":"1"}', '{"page":"2"}'],
  );
  _equal(
    'compared with the state',
    html.contains('data-lahg-class="2 === page ? '),
    true,
  );
  _equal(
    'a constant made of state is not fixed',
    _bindingsOf(html, 'data-id="twice"'),
    {
      'update': {'page': 'page * 2'},
      'on': {
        'click': ['page'],
      },
    },
  );
}

/// `value` of elements for which HTML has no such attribute: right from the
/// start, not only once a script runs.
void _values() {
  final html = _render(r'''
  const [v, setV] = useState('b"');
  return <div>
    <select id="s" value={v} onChange={(e) => setV(e.target.value)}><option value="a">A</option><option value='b"'>B</option></select>
    <select id="t" value="Two"><option>One</option><option> Two </option></select>
    <select id="m" multiple value={[1, '3']}>{[1, 2, 3].map((n) => <option value={n}>{n}</option>)}</select>
    <select id="n" value={null}><option selected>One</option></select>
    <textarea id="a" value={v} />
    <textarea id="b" value={'\n</textarea>'} />
  </div>;''').html;
  void has(String what, String part) =>
      _equal(what, html.contains(part) ? '' : html, '');
  has('the option of a state', '<option value="a">A</option><option selected');
  has('an option without a value', '<option selected=""> Two </option>');
  has('one of them', '<option value="2">2</option>');
  _equal('as many as were chosen', 'selected=""'.allMatches(html).length, 5);
  has('text of a textarea', '>b&quot;</textarea>');
  has('that cannot end it', '>\n\n&lt;/textarea&gt;</textarea>');
  _equal(
    'and no value attribute',
    RegExp(r'<(select|textarea)[^>]* value=').hasMatch(html),
    false,
  );
}

void _boundaries() {
  final result = _render(
    r'''
  const [n, setN] = useState(0);
  return <div><Toggle label="menu" count={n} onDone={() => setN(1)} /></div>;''',
    parts: r'''
function Toggle({ label, count, onDone }) {
  const [open, setOpen] = useState(false);
  return <div>
    <button id="t" title={(open ? 'Hide ' : 'Show ') + label} lang={count} onClick={() => setOpen(!open)}/>
    <button id="d" onClick={onDone}/>
  </div>;
}''',
  );
  _equal(
    'own state with a prop that changes',
    _bindingsOf(result.html, 'id="t"'),
    {
      'update': {'open': '!open'},
      'on': {
        'click': ['open'],
      },
      'attrs': {'title': '(open ? "Hide " : "Show ") + "menu"', 'lang': r'n$'},
    },
  );
  _equal(
    'state of the island around is changed',
    _bindingsOf(result.html, 'id="d"'),
    {
      'update': {r'n$': '1'},
      'on': {
        'click': [r'n$'],
      },
    },
  );
  _equal(
    'which it has a name for',
    RegExp('data-lahg-props="([^"]*)"').firstMatch(result.html)?[1],
    '{&quot;n\$&quot;:&quot;n&quot;}',
  );
  _equal('and nothing to report', result.warnings, const <String>[]);

  // A dead button must not go unnoticed, however deep its reason is.
  for (final (handler, dead) in [
    ('() => { for (const x of [1]) { setN(x); } }', true),
    ('() => { const next = later(n); setN(next); }', true),
    ('() => { if (later(n)) { rpc("save", {n}); } }', true),
    ('() => { const next = n + 1; setN(next); }', false),
    ('() => { if (n) { rpc("save", {n}); } }', false),
    ('() => { const next = n + 1; outer(next); }', false),
    ('() => { const text = "seen"; log(text); }', false),
  ]) {
    final result = _render('''
  const [n, setN] = useState(0);
  const inner = () => setN(1);
  const outer = () => inner();
  const log = (text) => text;
  return <button onClick={$handler}>{n}</button>;''');
    _equal('reported: $handler', result.warnings.length, dead ? 1 : 0);
  }

  // Components can tell whether there is something between their tags, and a
  // spread brings it along.
  for (final (use, expected) in [
    ('<Inner />', '<i>none</i>'),
    ('<Inner></Inner>', '<i>none</i>'),
    ('<Inner>\n  </Inner>', '<i>none</i>'),
    ('<Inner>a<b>c</b></Inner>', '<i>a<b>c</b></i>'),
    ('<Outer />', '<i>none</i>'),
    ('<Outer>a</Outer>', '<i>a</i>'),
    ('<Inner children="a" />', '<i>a</i>'),
    ('<Inner children="a">b</Inner>', '<i>b</i>'),
  ]) {
    _equal(
      'children of $use',
      _render(
        '  return <p>$use</p>;',
        parts:
            "function Inner({ children }) { return <i>{children ? children : 'none'}</i>; }\n"
            'function Outer({ ...rest }) { return <Inner {...rest} />; }\n',
      ).html,
      '<p>$expected</p>',
    );
  }

  // Text over several lines: a space next to a tag is a space between words.
  for (final (text, expected) in [
    ('<b>a</b> b\n      c', '<b>a</b> b c'),
    ('a\n      b <b>c</b>', 'a b <b>c</b>'),
    ('\n      a\n\n      b\n    ', 'a b'),
    ('\n      <b>a</b>  \n    ', '<b>a</b>'),
    ('<b>a</b>\n      <b>b</b>', '<b>a</b><b>b</b>'),
    (' a ', ' a '),
  ]) {
    _equal(
      'text $text',
      _render('  return <p>$text</p>;').html,
      '<p>$expected</p>',
    );
  }
}
