/// Components with state of their own inside of others: they follow the props
/// they are given, and what they are given to call changes the state around.
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _tasks = r'''
function Name({ task, onRename }, cycle) {
  const isWide = cycle.state(false);
  return <b className={isWide.value ? 'wide' : 'slim'} onClick={() => isWide.value = !isWide.value} onDoubleClick={() => onRename(task.title + '!')}>{task.title}</b>;
}

function Row({ task, index, count, onRemove, onRename, finish }, cycle) {
  const isEditing = cycle.state(false);
  const text = cycle.state(task.title);
  const last = cycle.state('');
  return (
    <li id={`row-${task.id}`} className={isEditing.value ? 'editing' : ''}>
      <i>{index + 1}/{count}</i> <Name task={task} onRename={onRename} />
      <button className="edit" onClick={() => isEditing.value = !isEditing.value}>edit</button>
      {isEditing.value && <input value={text.value} onInput={(e) => text.value = e.target.value} />}
      {isEditing.value && <button className="save" onClick={() => { onRename(text.value); last.value = task.title; isEditing.value = false; }}>save</button>}
      <button className="remove" onClick={onRemove}>remove</button>
      <button className="finish" disabled={finish.isBusy} onClick={() => finish.run({ id: task.id })}>{finish.status}</button>
      <em>{last.value}</em>
    </li>
  );
}

function Tasks({ start }, cycle) {
  const tasks = cycle.state(start);
  const finish = cycle.action('tasks.finish', { data: tasks });
  return (
    <main>
      <p id="titles">{tasks.value.map((task) => <span key={task.id}>{task.title};</span>)}</p>
      <p id="status">{finish.status}</p>
      <button id="add" onClick={() => tasks.value = [...tasks.value, { id: tasks.value.length + 10, title: `new ${tasks.value.length}` }]}>add</button>
      <button id="turn" onClick={() => tasks.value = [...tasks.value.slice(1), ...tasks.value.slice(0, 1)]}>turn</button>
      <ul>
        {tasks.value.map((task, index) => (
          <Row key={task.id} task={task} index={index} count={tasks.value.length} finish={finish}
            onRemove={() => tasks.value = [...tasks.value.slice(0, index), ...tasks.value.slice(index + 1)]}
            onRename={(title) => tasks.value = [...tasks.value.slice(0, index), { ...task, title }, ...tasks.value.slice(index + 1)]} />
        ))}
      </ul>
    </main>
  );
}
export default Tasks;
''';

const _page = r'''
const Theme = createContext('none');

function Editor({ text, onSave, children }, cycle) {
  const draft = cycle.state(text);
  return (
    <section>
      <input id="draft" value={draft.value} onInput={(e) => draft.value = e.target.value} />
      <button id="save" onClick={() => { onSave(draft.value); draft.value = ''; }}>save</button>
      {children}
    </section>
  );
}

function Deep({ n, setN }, cycle) {
  const own = cycle.state(1);
  const theme = useContext(Theme);
  return (
    <p>
      <button id="deep" onClick={() => { own.value++; setN(n + own.value); }}>deep</button>
      <span id="deep-n">{n} {own.value} {theme} {cycle.window.width > 0 ? 'wide' : 'none'}</span>
    </p>
  );
}

function Middle({ n, setN, add }, cycle) {
  const open = cycle.state(true);
  return (
    <div>
      <button id="toggle" onClick={() => open.value = !open.value}>toggle</button>
      <div>{open.value && <Deep n={n * 10} setN={setN} />}</div>
      <div>{n > 5 ? <strong id="many">many {n}</strong> : <u id="few">few {n}</u>}</div>
      <button id="act" disabled={add.isBusy} onClick={() => add.run({ n })}>act</button>
    </div>
  );
}

function Found({ text }, cycle) {
  const shown = cycle.state(true);
  const found = cycle.query('words.find', { text });
  return <p id="found" onClick={() => shown.value = !shown.value}>{shown.value ? found.data?.join(',') : 'hidden'}</p>;
}

function Page(props, cycle) {
  const [n, setN] = useState(1);
  const title = cycle.state('first');
  const isOpen = cycle.state(false);
  const theme = cycle.state('light');
  const add = cycle.action('n.add', { data: setN, reset: ['title'] });
  return (
    <main data-lahg-hydrate="HYDRATE">
      <p id="n">{n}</p>
      <p id="title">{title.value}</p>
      <button id="more" onClick={() => setN(n + 1)}>more</button>
      <button id="open" onClick={() => isOpen.value = !isOpen.value}>open</button>
      <button id="dark" onClick={() => theme.value = 'dark'}>dark</button>
      <Theme.Provider value={theme.value}><Middle n={n} setN={setN} add={add} /></Theme.Provider>
      <div>{isOpen.value && (
        <Editor text={title.value} onSave={(text) => title.value = text}>
          <button id="child" onClick={() => setN(100)}>{n} of {title.value}</button>
        </Editor>
      )}</div>
      QUERY
    </main>
  );
}
export default Page;
''';

const _streamed = r'''
function Page({ later, n, setN }, cycle) {
  const own = cycle.state(1);
  return (
    <section>
      <button id="own" onClick={() => own.value++}>own</button>
      <Await value={later}>{(text) => <p id="later" onClick={() => setN(n + own.value)}>{text} {n}</p>}</Await>
    </section>
  );
}

function Shell({ later }, cycle) {
  const [n, setN] = useState(7);
  return <main><button id="more" onClick={() => setN(n + 1)}>{n}</button><Page later={later} n={n} setN={setN} /></main>;
}
export default Shell;
''';

/// What the server functions were called with.
final List<String> _calls = [];

/// When the server functions that change something answer.
Completer<void>? _gate;

Future<Browser> _open(
  String page, [
  Map<String, Object?> data = const {},
]) async {
  _calls.clear();
  final rendered = LahgRuntime(root: Directory.current)
      .renderModuleSourceResult(
        '${Directory.current.path}/page.lah',
        page,
        props: data,
      );
  expect(rendered.warnings, isEmpty);
  final server = await serveFiles(
    {'views/index.lah': page},
    clientRuntime: await buildClientRuntime(),
    data: (page, params, query) => data,
    routes: (app) => app
      ..serverFunction(
        'tasks.finish',
        access: Access.public,
        input: Field.object({'id': Field.integer()}),
        handler: (context, input) async {
          _calls.add('finish ${input['id']}');
          await _gate?.future;
          return [
            {'id': 2, 'title': 'left'},
          ];
        },
      )
      ..serverFunction(
        'n.add',
        access: Access.public,
        input: Field.object({'n': Field.integer()}),
        handler: (context, input) {
          _calls.add('add ${input['n']}');
          return (input['n']! as int) + 50;
        },
      )
      ..serverFunction(
        'words.find',
        access: Access.public,
        input: Field.object({'text': Field.string()}),
        handler: (context, input) {
          _calls.add('find ${input['text']}');
          return ['${input['text']}s'];
        },
      ),
  );
  final browser = await openBrowser();
  await browser.open('${server.uri('/')}');
  return browser;
}

extension on Browser {
  Future<void> push(String selector, [int index = 0]) =>
      eval('document.querySelectorAll("$selector")[$index].click()');

  Future<void> write(String selector, String text) => eval("""
(() => {
  const field = document.querySelector('$selector');
  field.value = '$text';
  field.dispatchEvent(new Event('input', { bubbles: true }));
})()""");

  /// Waits until the elements for [selector] have the text [expected].
  Future<void> shows(String selector, String expected) async {
    final now =
        '[...document.querySelectorAll("$selector")]'
        '.map((e) => e.textContent.trim() + (e.disabled ? "*" : "")).join("|")';
    try {
      await until('$now === "$expected"');
    } catch (_) {
      expect(await eval(now), expected, reason: selector);
    }
  }
}

void main() {
  final skip = findBrowser() == null ? 'needs Chrome' : null;

  test('rows with state of their own', () async {
    final page = await _open(_tasks, {
      'start': [
        {'id': 1, 'title': 'one'},
        {'id': 2, 'title': 'two'},
      ],
    });
    await page.shows('li i', '1/2|2/2');

    // What is changed around them.
    await page.push('#add');
    await page.shows('li i', '1/3|2/3|3/3');
    await page.shows('li b', 'one|two|new 2');

    // State of its own begins with the props of the row, not of another one.
    await page.push('.edit', 2);
    await page.until('document.querySelector("input")?.value === "new 2"');

    // It stays with its row, which gets another place.
    await page.push('#turn');
    await page.shows('li b', 'two|new 2|one');
    await page.shows('li i', '1/3|2/3|3/3');
    await page.shows('li.editing b', 'new 2');

    // What the row was given to call changes what is around it.
    await page.write('input', 'three');
    await page.push('.save');
    await page.shows('#titles', 'two;three;one;');
    await page.shows('li b', 'two|three|one');
    await page.shows('li.editing', '');
    // Read after the change, but the row has it only when it is shown again.
    await page.shows('li em', '|new 2|');

    // One component further in.
    await page.push('li b', 0);
    await page.shows('b.wide', 'two');
    await page.eval(
      'document.querySelector("li b").dispatchEvent(new Event("dblclick", { bubbles: true }))',
    );
    await page.shows('#titles', 'two!;three;one;');
    await page.shows('b.wide', 'two!');

    await page.push('.remove', 1);
    await page.shows('#titles', 'two!;one;');
    await page.shows('li i', '1/2|2/2');

    // An action of the component around, whose answer takes the row away.
    _gate = Completer();
    await page.push('.finish', 1);
    await page.shows('#status, .finish', 'busy|busy*|busy*');
    await page.push('.finish', 0);
    _gate!.complete();
    await page.shows('#titles', 'left;');
    await page.shows('#status, .finish', 'success|success');
    expect(_calls, ['finish 1']);
    await page.shows('li b', 'left');
    await page.shows('li i', '1/1');
  }, skip: skip);

  test('a component that the server sends in pieces', () async {
    final server = await serveFiles(
      {'views/index.lah': _streamed},
      clientRuntime: await buildClientRuntime(),
      data: (page, params, query) => {
        'later': Deferred(
          Future.delayed(const Duration(milliseconds: 50), () => 'late'),
        ),
      },
    );
    final page = await openBrowser();
    await page.open('${server.uri('/')}');
    await page.shows('#later', 'late 7');
    await page.push('#more');
    await page.shows('#later', 'late 8');
    await page.push('#own');
    await page.push('#later');
    await page.shows('#more, #later', '10|late 10');
  }, skip: skip);

  for (final when in ['immediate', 'interaction']) {
    test('several components inside of each other, bound: $when', () async {
      final page = await _open(
        _page
            .replaceFirst('HYDRATE', when)
            .replaceFirst(
              'QUERY',
              when == 'immediate' ? '<Found text={title.value} />' : '',
            )
            // What follows the window or asks the server does not wait.
            .replaceFirst(
              "{cycle.window.width > 0 ? 'wide' : 'none'}",
              when == 'immediate'
                  ? "{cycle.window.width > 0 ? 'wide' : 'none'}"
                  : 'wide',
            ),
      );
      await page.shows('#deep-n', '10 1 light wide');
      expect(
        await page.eval(
          '[...document.querySelectorAll("[data-lahg-island]")]'
          '.map((e) => e.getAttribute("data-lahg-hydrate-status")).join()',
        ),
        when == 'immediate'
            ? 'hydrated,hydrated,hydrated,hydrated'
            : 'pending:interaction,,',
      );
      await page.click('#more');
      await page.shows('#n, #few, #deep-n', '2|20 1 light wide|few 2');

      await page.push('#deep');
      await page.shows('#n, #many, #deep-n', '22|220 2 light wide|many 22');
      await page.push('#dark');
      await page.shows('#deep-n', '220 2 dark wide');

      // Gone, changed and there again.
      await page.push('#toggle');
      await page.shows('#deep-n', '');
      await page.push('#more');
      await page.shows('#many', 'many 23');
      await page.push('#toggle');
      await page.shows('#deep-n', '230 1 dark wide');
      await page.push('#deep');
      await page.shows('#n, #many, #deep-n', '232|2320 2 dark wide|many 232');

      // Its first value is the one there is when it is opened.
      await page.push('#open');
      await page.until('document.querySelector("#draft")?.value === "first"');
      await page.write('#draft', 'second');
      await page.push('#save');
      await page.shows('#title, #child', 'second|232 of second');
      await page.until('document.querySelector("#draft").value === ""');
      await page.push('#open');
      await page.push('#open');
      await page.until('document.querySelector("#draft")?.value === "second"');
      await page.push('#child');
      await page.shows('#n, #child', '100|100 of second');

      if (when == 'immediate') {
        await page.shows('#found', 'seconds');
        await page.push('#found');
        await page.shows('#found', 'hidden');
        expect(_calls, ['find first', 'find second']);
        _calls.clear();
      }

      // `data` and `reset` are state of the component that has the action.
      await page.push('#act');
      await page.shows('#n, #child', '150|150 of first');
      expect(_calls.first, 'add 100');
    }, skip: skip);
  }
}
