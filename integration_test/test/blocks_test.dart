/// Lists and conditionals in every combination: whatever a visitor does, the
/// page shows what the server would render for the same state.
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
        <p>{pick ? <span>picked {pick}</span> : <span>nothing picked</span>}</p>
      </section>
      <nav>
        <button id="add" onClick={() => setItems([...items, { id: items.length + 10, name: `n${items.length}`, done: false, tags: [{ name: 'new', hot: open }] }])}>add</button>
        <button id="first" onClick={() => setItems([{ id: items.length + 50, name: 'first', done: true, tags: [] }, ...items])}>first</button>
        <button id="drop" onClick={() => setItems(items.slice(1))}>drop</button>
        <button id="turn" onClick={() => setItems([...items.slice(1), ...items.slice(0, 1)])}>turn</button>
        <button id="tag" onClick={() => setItems([...items.slice(0, -1), ...items.slice(-1).concat([])])}>tag</button>
        <button id="change" onClick={() => setItems([{ id: 1, name: 'changed', done: !open, tags: [{ name: 'x', hot: true }, { name: 'y', hot: false }] }, ...items.slice(1)])}>change</button>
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

void main() {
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
    final server = await serveFiles(
      {'views/index.lah': _page},
      clientRuntime: await buildClientRuntime(),
      data: (page, params, query) => {
        'start': jsonDecode(query['state'] ?? jsonEncode(start)),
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

    for (final (seed, state) in [
      (1, start),
      (2, {...start, 'items': <Object?>[]}),
      (3, {...start, 'open': true}),
      (4, {'items': <Object?>[], 'open': true, 'pick': 'x'}),
    ]) {
      final random = Random(seed);
      await browser.open(
        '${server.uri('/?state=${Uri.encodeQueryComponent(jsonEncode(state))}')}',
      );
      expect(await browser.hydrationChanges(), isEmpty);
      final done = <String>[];
      await compare(done);
      for (var i = 0; i < 40; i++) {
        final id = const [
          ...['add', 'first', 'drop', 'turn', 'tag', 'change', 'open'],
          ...['open', 'add', 'pick', 'pick', 'clear'],
        ][random.nextInt(12)];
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
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
