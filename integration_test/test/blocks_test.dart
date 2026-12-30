/// Lists and conditionals in every combination, and state that takes a detour
/// through constants, hooks and contexts: whatever a visitor does, the page
/// shows what the server would render for the same state.
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:math';

import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _page = r'''
function Tag({ tag }) {
  return <i className={tag.hot ? 'hot' : 'cold'}>{tag.name}</i>;
}

const Name = ({ name, big }) => <b style={{ width: big ? 20 : 10, color: 'red' }}>{name}</b>;

function Box({ when, children }) {
  return <div>{when && children}</div>;
}

function Page({ start }) {
  const [items, setItems] = useState(start.items);
  const [open, setOpen] = useState(start.open);
  const [pick, setPick] = useState(start.pick);
  return (
    <main>
      <section id="show">
        <div>{items.length > 0 ? <ul>{items.map((item) => <li key={item.id}>{item.name}</li>)}</ul> : <p>none</p>}</div>
        <div>{open && <ol>{items.map((item, i) => <li key={item.id}>{i}: {item.name}</li>)}</ol>}</div>
        <div>{open ? <div>{items.length > 1 ? <b>many</b> : <b>few</b>}</div> : <em>closed</em>}</div>
        <ul>{items.map((item) => <li key={item.id}>{item.done ? <s>{item.name}</s> : <b>{item.name}</b>} <span>{open && <u>open</u>}</span></li>)}</ul>
        <ul>{items.map((item, i) => <li key={item.id}>{item.name}: {item.tags.map((tag) => <Tag key={tag.name} tag={tag} />)}{item.tags.length === 0 && <em>no tags in {i}</em>}</li>)}</ul>
        <ul>{items.map((item) => <li key={item.id}>{item.tags.length > 0 && <span>{item.tags.map((tag) => <b key={tag.name}>{tag.hot ? <u>{tag.name}</u> : <i>{item.name}/{tag.name}</i>}</b>)}</span>}</li>)}</ul>
        <ul>{items.map((item) => item.done ? <li key={item.id}>done {item.name}</li> : <li key={item.id} className="todo">{item.name} {open ? 'open' : 'closed'}</li>)}</ul>
        <ul>{items.map((item) => item.done && <li key={item.id}>{item.name}</li>)}</ul>
        <dl>{items.map((item, i) => <><dt>{i} {item.name}</dt><dd>{item.tags.length}</dd></>)}</dl>
        <ul>{items.map(({ id, name, tags }) => <li key={id}><Name name={name} big={tags.length > 0} /></li>)}</ul>
        <ul>{items.map((item) => { return <li key={item.id}>{item.name.toUpperCase()}</li>; })}</ul>
        <ol>{items.length > 0 && items.map((item) => <li key={item.name}>{item.name}</li>)}</ol>
        <div>{items.length > 3 ? <b>more</b> : items.length > 1 ? items.map((item) => <i>{item.name}</i>) : <u>{items.length}</u>}</div>
        <p>{items.map((item) => item.tags.map((tag) => `${item.name}-${tag.name} `))}</p>
        <Box when={open}>{items.map((item) => <i key={item.id}>{item.name}</i>)}<b>{pick || <u>nothing</u>}</b></Box>
        <div style={{ width: `${items.length * 10}%`, '--n': items.length }}><>{open && <b>{items.length}</b>}{items.length}</></div>
        <h2>{items[0] && <b>{items[0].name.toUpperCase()}</b>}</h2>
        <ul>{items.filter((item) => item.done).map((item, i) => <li key={item.id}>{i} {item.name}</li>)}</ul>
        <p>{items.filter(({ done }) => !done).length} left, {items.some((item) => item.done) ? 'some' : 'none'} {items.every((item) => item.tags.length > 0) && 'all'} {items.find((item) => item.name === pick)?.id} {items.findIndex((item) => item.name === pick)} {items.map((item, i) => `${i}${item.name}`).join(', ')}</p>
        <ul>{items.map((item) => <li key={item.id}>{items.filter((other) => other.id < item.id).length} {item.tags.filter((tag) => tag.hot === open).map((tag) => <i key={tag.name}>{tag.name}</i>)}</li>)}</ul>
        <p className={items.filter((item) => item.tags.some((tag) => tag.hot && item.done)).length > 0 ? 'hot' : 'cold'}>{items.filter((item) => { if (open) return true; return item.done; }).length}</p>
        <p>{pick ? <span>picked {pick}</span> : <span>nothing picked</span>}</p>
      </section>
      <nav>
        <button id="add" onClick={() => setItems([...items, { id: items.length + 10, name: `n${items.length}`, done: false, tags: [{ name: 'new', hot: open }] }])}>add</button>
        <button id="first" onClick={() => setItems([{ id: items.length + 50, name: 'first', done: true, tags: [] }, ...items])}>first</button>
        <button id="drop" onClick={() => setItems(items.slice(1))}>drop</button>
        <button id="turn" onClick={() => setItems([...items.slice(1), ...items.slice(0, 1)])}>turn</button>
        <button id="tag" onClick={() => setItems([...items.slice(0, -1), ...items.slice(-1).concat([])])}>tag</button>
        <button id="change" onClick={() => setItems([{ id: 1, name: 'changed', done: !open, tags: [{ name: 'x', hot: true }, { name: 'y', hot: false }] }, ...items.slice(1)])}>change</button>
        <button id="flip" onClick={() => setItems(items.map((item) => ({ ...item, done: !item.done })))}>flip</button>
        <button id="undone" onClick={() => setItems(items.filter((item) => !item.done))}>undone</button>
        <div>{items.map((item) => <button key={item.id} className="pick" onClick={() => setItems(items.filter((other) => other.id !== item.id))}>x</button>)}</div>
        <button id="clear" onClick={() => setItems([])}>clear</button>
        <button id="open" onClick={() => setOpen(!open)}>open</button>
        <div>{items.map((item) => <button key={item.id} className="pick" onClick={() => setPick(item.name)}>{item.done ? 'done' : 'do'}</button>)}</div>
        <div>{items.map((item) => item.done ? <button key={item.id} className="pick" onClick={() => setItems([{ ...item, done: false }])}>only</button> : <button key={item.id} className="pick" onClick={() => setPick(item.name)}>{item.name}</button>)}</div>
        <div>{items.map((item) => <p key={item.id}>{item.tags.map((tag) => <button key={tag.name} className="pick" onClick={() => setPick(`${item.name} ${tag.name}`)}>t</button>)}</p>)}</div>
      </nav>
    </main>
  );
}
export default Page;
''';

const _hooks = r'''
const LIMIT = 3;
const EMPTY = { next: 1, items: [], note: { by: ['nobody'] } };
const Settings = createContext({ dark: false });
const Size = createContext('small');

function useCounter(first, step) {
  const [n, setN] = useState(first);
  const twice = n * 2;
  const add = () => setN(n + step);
  return { n, twice, add, lessen: () => setN((value) => value - 1) };
}

function usePair(a, b) {
  const [left, setLeft] = useState(a);
  const [right, setRight] = useState(b);
  return [left, right, () => { setLeft(right); setRight(left); }];
}

function useSettings() {
  return useContext(Settings);
}

function change(state, { type, name }) {
  if (type === 'add') {
    const next = { id: state.next, name, done: false };
    return { ...state, next: state.next + 1, items: [...state.items, next] };
  }
  if (type === 'drop') return { ...state, items: state.items.slice(1) };
  else if (type === 'clear') return { ...state, items: [] };
  if (type === 'reset') { return EMPTY; }
  return state;
}

function Switch() {
  const { dark, setDark } = useSettings();
  const size = useContext(Size);
  const label = dark ? 'dark' : 'light';
  return <p className={label}>{label} {size} <button id="dark" onClick={() => setDark(!dark)}>switch</button></p>;
}

function row(item, mark) {
  const text = `${mark}${item.name}`;
  return <b>{text}</b>;
}

function Cells({ line }) {
  return <tr>{line.cells.map((item, i) => <td key={i}>{line.name}/{item}/{i}</td>)}</tr>;
}

function Page({ start }) {
  const [dark, setDark] = useState(start.dark);
  const [state, dispatch] = useReducer(change, start.state);
  const first = useCounter(start.n, 1);
  const second = useCounter(start.n_2, 5);
  const [left, right, swap] = usePair(start.left, start.right);
  const { items } = state;
  const [head, tail = 'no second'] = items;
  const count = items.length;
  const many = count > LIMIT;
  const sum = useMemo(() => first.n + second.n, [first.n, second.n]);
  const words = useMemo(() => { const w = many ? 'many' : 'few'; return `${w} (${sum})`; }, [many, sum]);
  const list = items.map((item, i) => <li key={item.id}>{i + first.n}: {row(item, left)}</li>);
  const note = many && <em>more than {LIMIT}</em>;
  const both = <u>{first.twice} and {second.twice}</u>;
  const add = useCallback(() => dispatch({ type: 'add', name: words }), [words]);
  const lines = [{ name: 'one', cells: [1, 2] }, { name: 'two', cells: [3] }];
  return (
    <Settings.Provider value={{ dark, setDark }}>
      <main>
        <section id="show">
          <Size.Provider value={many ? 'large' : 'small'}><Switch /></Size.Provider>
          <p>{sum}</p><p>{words}</p><p>{count} {many ? 'many' : 'few'}</p>
          <ul>{list}</ul><div>{note}</div><div>{both}</div>
          <p>{head ? head.name : 'nothing'}, {tail.name}</p>
          <p title={left + right}>{left}{right}</p>
          <table>{lines.map((item) => <Cells line={item} />)}</table>
          <ul>{items.map((state) => <li key={state.id}>{state.name} {count} {first.n}</li>)}</ul>
        </section>
        <button id="add" onClick={add}>add</button>
        <button id="drop" onClick={() => dispatch({ type: 'drop' })}>drop</button>
        <button id="clear" onClick={() => dispatch({ type: 'clear' })}>clear</button>
        <button id="reset" onClick={() => dispatch({ type: 'reset' })}>reset</button>
        <button id="other" onClick={() => dispatch({ type: 'other' })}>other</button>
        <button id="first" onClick={first.add}>first</button>
        <button id="second" onClick={second.add}>second</button>
        <button id="less" onClick={() => second.lessen()}>less</button>
        <button id="swap" onClick={swap}>swap</button>
      </main>
    </Settings.Provider>
  );
}
export default Page;
''';

const _cycle = r'''
function Field({ label, state }) {
  return <label>{label} <input value={state.value} onInput={(event) => state.set(event.target.value)} /></label>;
}

function Page({ start }, cycle) {
  const title = cycle.state(start.title);
  const items = cycle.state(start.items);
  const user = cycle.state(start.user);
  const open = cycle.state(start.open);
  const n = cycle.state(start.n);
  const asking = cycle.state(start.asking);
  const long = title.value.length > 3;
  return (
    <main>
      <section id="show">
        <h1 className={long ? 'long' : 'short'}>{title.value}</h1>
        <p>{title.value ? <b>{title.value.toUpperCase()}</b> : <i>no title</i>}</p>
        <ul>{items.value.map((item) => <li key={item.id}>{item.name} {n.value}</li>)}</ul>
        <p>{items.value.length}: {user.value.name}, {user.value.tags.join('/')}</p>
        <div>{open.value && <nav>{title.value} {n.value}</nav>}</div>
        <div>{asking.value !== null && <em>{asking.value.name}?</em>}</div>
        <Field label="Title" state={title} />
      </section>
      <button id="title" onClick={() => title.set(title.value + 'x')}>title</button>
      <button id="empty" onClick={() => title.set('')}>empty</button>
      <button id="add" onClick={() => items.set([...items.value, { id: n.value + 10, name: title.value }])}>add</button>
      <button id="drop" onClick={() => items.update((list) => list.slice(1))}>drop</button>
      <button id="user" onClick={() => user.set({ ...user.value, name: title.value, tags: [...user.value.tags, 'n'] })}>user</button>
      <button id="open" onClick={() => open.set(!open.value)}>open</button>
      <button id="n" onClick={() => n.update((value) => value + 1)}>n</button>
      <div>{items.value.map((item) => <button key={item.id} className="pick" onClick={() => asking.set(item)}>ask</button>)}</div>
      <button id="answer" onClick={() => asking.set(null)}>answer</button>
    </main>
  );
}
export default Page;
''';

/// What `#show` displays: tags, classes and text, without what is only there
/// for the runtime.
const _shown = r'''
((root) => {
  const print = (node) => {
    if (node.nodeType === 3) return node.data;
    if (node.nodeType !== 1 || node.localName === 'template') return '';
    const inner = [...node.childNodes].map(print).join('');
    // A bare span around an expression is the runtime's.
    if (node.localName === 'span' && node.hasAttribute('data-lahg-bind')) return inner;
    const name = [node.getAttribute('class'), node.getAttribute('style')].filter(Boolean).join(' ');
    return `<${node.localName}${name ? '.' + name : ''}>${inner}</${node.localName}>`;
  };
  return print(root.querySelector('#show'));
})''';

/// Clicks at random on [page] for each of [starts], a state it can begin with,
/// and compares it with what the server renders for the state it is in.
Future<void> _compare(
  String page, {
  required List<Map<String, Object?>> starts,
  required List<String> buttons,
}) async {
  final server = await serveFiles(
    {'views/index.lah': page},
    clientRuntime: await buildClientRuntime(),
    data: (page, params, query) => {
      'start': jsonDecode(query['state'] ?? jsonEncode(starts.first)),
    },
  );
  final browser = await openBrowser();

  Future<void> compare(List<String> done) async {
    final difference = await browser.eval('''
(async () => {
  const shown = $_shown;
  // The browser renders after the event that changed the state.
  await new Promise((done) => setTimeout(done, 0));
  const state = document.querySelector('[data-lahg-state]').dataset.lahgState;
  const answer = await fetch('/?state=' + encodeURIComponent(state));
  const page = new DOMParser().parseFromString(await answer.text(), 'text/html');
  const here = shown(document), there = shown(page);
  return here === there ? null : 'state ' + state + '\\nbrowser ' + here + '\\nserver  ' + there;
})()''');
    if (difference != null) {
      fail('after ${done.join(', ')}:\n$difference');
    }
  }

  for (final (index, state) in starts.indexed) {
    final random = Random(index + 1);
    await browser.open(
      '${server.uri('/?state=${Uri.encodeQueryComponent(jsonEncode(state))}')}',
    );
    expect(await browser.hydrationChanges(), isEmpty);
    // A button that does nothing would never show a difference.
    expect(
      await browser.eval(
        '[...document.querySelectorAll("button:not([data-lahg-on])")]'
        '.map((button) => button.outerHTML).join()',
      ),
      '',
    );
    final done = <String>[];
    await compare(done);
    for (var i = 0; i < 40; i++) {
      final id = buttons[random.nextInt(buttons.length)];
      done.add(id);
      await browser.eval(
        id == 'pick'
            ? '(() => { const all = document.querySelectorAll(".pick"); '
                  'all[${random.nextInt(1000)} % (all.length || 1)]?.click(); })()'
            : 'document.querySelector("#$id").click()',
      );
      await compare(done);
    }
  }
  expect(browser.errors, isEmpty);
  expect(browser.messages, isEmpty);
}

void main() {
  final skip = findBrowser() == null ? 'needs Chrome' : null;

  test('the browser shows what the server renders', () async {
    const start = {
      'items': <Object?>[
        {
          'id': 1,
          'name': 'a',
          'done': true,
          'tags': [
            {'name': 't', 'hot': false},
          ],
        },
        {'id': 2, 'name': 'b', 'done': false, 'tags': <Object?>[]},
      ],
      'open': false,
      'pick': null,
    };
    await _compare(
      _page,
      starts: [
        start,
        {...start, 'items': <Object?>[]},
        {...start, 'open': true},
        {'items': <Object?>[], 'open': true, 'pick': 'x'},
      ],
      buttons: const [
        ...['add', 'first', 'drop', 'turn', 'tag', 'change', 'open'],
        ...['open', 'add', 'pick', 'pick', 'clear', 'flip', 'undone'],
      ],
    );
  }, skip: skip);

  test('also through constants, hooks and contexts', () async {
    const start = {
      'dark': false,
      'state': {
        'next': 3,
        'items': [
          {'id': 1, 'name': 'a', 'done': false},
          {'id': 2, 'name': 'b', 'done': false},
        ],
      },
      'n': 1,
      'n_2': 10,
      'left': 'l',
      'right': 'r',
    };
    await _compare(
      _hooks,
      starts: [
        start,
        {
          ...start,
          'dark': true,
          'state': {'next': 1, 'items': <Object?>[]},
        },
      ],
      buttons: const [
        ...['add', 'add', 'add', 'drop', 'clear', 'reset', 'other', 'dark'],
        ...['first', 'second', 'less', 'swap'],
      ],
    );
  }, skip: skip);

  test('a component with state in a conditional and in a list', () async {
    final server = await serveFiles({
      'views/index.lah': r'''
function Counter({ id, from }) {
  const [n, setN] = useState(from);
  return <button id={id} onClick={() => setN(n + 1)}>{n}</button>;
}
function Page() {
  const [open, setOpen] = useState(true);
  const [more, setMore] = useState(false);
  const [rows, setRows] = useState(['r1']);
  return (
    <main>
      <div id="show">{open && <Counter id="a" from={10} />} {more && <Counter id="b" from={20} />} {rows.map((row) => <i key={row} id={row}><Counter from={30} /></i>)}</div>
      <button id="open" onClick={() => setOpen(!open)}>open</button>
      <button id="more" onClick={() => setMore(!more)}>more</button>
      <button id="row" onClick={() => setRows([...rows, 'r2'])}>row</button>
    </main>
  );
}
export default Page;
''',
    }, clientRuntime: await buildClientRuntime());
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');
    Future<Object?> after(List<String> clicks) async {
      for (final button in clicks) {
        await browser.eval('document.querySelector("$button").click()');
        await browser.eval('new Promise((done) => setTimeout(done, 20))');
      }
      return browser.eval(
        '[...document.querySelectorAll("#show button")]'
        '.map((button) => button.textContent).join(" ")',
      );
    }

    expect(await after([]), '10 30');
    expect(await after(['#a', '#a', '#r1 button']), '12 31');
    expect(await after(['#more', '#b', '#row']), '12 21 31 30');
    expect(await after(['#open']), '21 31 30');
    // What comes back starts anew, and works.
    expect(await after(['#open', '#a', '#r2 button']), '11 21 31 31');
    expect(browser.errors, isEmpty);
    expect(browser.messages, isEmpty);
  }, skip: skip);

  test('every row has ids of its own', () async {
    final server = await serveFiles({
      'views/index.lah': r'''
function Field({ label, hint, list }, cycle) {
  const id = useId();
  const isOpen = cycle.state(false);
  return (
    <div>
      <label htmlFor={id}>{label}</label>
      <input id={id} aria-describedby={isOpen.value ? id + '-hint' : null} aria-details={list} />
      <button onClick={() => isOpen.value = true}>?</button>
      <div>{isOpen.value && <p id={id + '-hint'}>{hint}</p>}</div>
    </div>
  );
}

function Page(props, cycle) {
  const own = useId();
  const items = cycle.state([{ name: 'a', tags: ['x', 'y'] }]);
  return (
    <main>
      <ul id={own}>{items.value.map((item) => (
        <li key={item.name}>
          <Field label={item.name} hint={'about ' + item.name} list={own} />
          {item.tags.map((tag) => <Field key={tag} label={item.name + tag} hint={'about ' + tag} list={own} />)}
        </li>
      ))}</ul>
      <button id="add" onClick={() => items.value = [...items.value, { name: `n${items.value.length}`, tags: ['x', 'y'] }]}>add</button>
    </main>
  );
}
export default Page;
''',
    }, clientRuntime: await buildClientRuntime());
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');
    await browser.click('#add');
    await browser.click('#add');
    await browser.click('#add');
    await browser.until("document.querySelectorAll('li').length === 4");
    await browser.eval(
      "document.querySelectorAll('li button').forEach((b) => b.click())",
    );
    await browser.until(
      "document.querySelectorAll('li p').length === "
      "document.querySelectorAll('li input').length",
    );
    final wrong = await browser.eval('''
(() => {
  const wrong = [];
  const ids = [...document.querySelectorAll('[id]')].map((e) => e.id);
  if (new Set(ids).size !== ids.length) wrong.push('twice: ' + ids);
  const list = document.querySelector('ul').id;
  for (const input of document.querySelectorAll('li input')) {
    const box = input.parentNode;
    if (input.labels[0] !== box.querySelector('label')) wrong.push('label of ' + input.id);
    if (document.getElementById(input.getAttribute('aria-describedby')) !== box.querySelector('p')) wrong.push('hint of ' + input.id);
    if (input.getAttribute('aria-details') !== list) wrong.push('list of ' + input.id);
  }
  return wrong.join('; ') + ' ' + document.querySelectorAll('li input').length;
})()''');
    expect(wrong, ' 12');
    expect(browser.messages, isEmpty);
  }, skip: skip);

  test('the state of a cycle, whatever its type', () async {
    const start = {
      'title': 'Tea',
      'items': [
        {'id': 1, 'name': 'a'},
      ],
      'user': {
        'name': 'Ada',
        'tags': ['x', 'y'],
      },
      'open': false,
      'n': 0,
      'asking': null,
    };
    await _compare(
      _cycle,
      starts: [
        start,
        {...start, 'title': '', 'items': <Object?>[], 'open': true},
      ],
      buttons: const [
        ...['title', 'empty', 'add', 'add', 'drop', 'user', 'open', 'n'],
        ...['pick', 'pick', 'answer'],
      ],
    );
  }, skip: skip);

  test('a field shows what is typed into the state of a cycle', () async {
    final server = await serveFiles({
      'views/index.lah': r'''
function Page(props, cycle) {
  const title = cycle.state('');
  return <main><input value={title.value} onInput={(event) => title.set(event.target.value)} /><p>{title.value}</p></main>;
}
export default Page;
''',
    }, clientRuntime: await buildClientRuntime());
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');
    expect(
      await browser.eval('''
(async () => {
  const field = document.querySelector('input');
  for (const letter of 'Milk') {
    field.value += letter;
    field.dispatchEvent(new Event('input', { bubbles: true }));
    await new Promise((done) => setTimeout(done, 0));
  }
  return field.value + ' ' + document.querySelector('p').textContent;
})()'''),
      'Milk Milk',
    );
  }, skip: skip);

  test('a query, once it is answered', () async {
    final server = await serveFiles(
      {
        'views/index.lah': r'''
function Todos({ method }, cycle) {
  const stub = cycle.service('todos');
  const todos = cycle.query(() => stub.call(method, {}), []);
  return (
    <div id="show">
      {todos.isBusy
        ? <p>wait</p>
        : todos.isError
          ? <p>failed</p>
          : <ul>{todos.data.items.map((todo) => <li key={todo.id}>{todo.title}</li>)}</ul>}
      {todos.isSuccess && <b>{todos.data.items.length}</b>}
    </div>
  );
}
export default Todos;
''',
      },
      clientRuntime: await buildClientRuntime(),
      data: (page, params, query) => {'method': query['method'] ?? 'list'},
      routes: (app) => app.service('todos', (todos) {
        todos.method(
          'list',
          (call) => {
            'items': [
              {'id': 1, 'title': 'Tea'},
              {'id': 2, 'title': 'Milk'},
            ],
          },
        );
      }),
    );
    final browser = await openBrowser();
    const text = 'document.querySelector("#show").textContent.trim()';
    for (final (method, expected) in [
      ('list', 'TeaMilk2'),
      ('gone', 'failed'),
    ]) {
      await browser.open('${server.uri('/?method=$method')}');
      await browser.until('$text !== "wait"');
      expect(await browser.eval(text), expected);
    }
  }, skip: skip);
}
