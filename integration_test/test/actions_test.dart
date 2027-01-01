/// `cycle.action()` from the page to the server function and back.
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _tasks = r'''
function Row({ task, finish }) {
  return (
    <li>
      {task.title}
      <button className="finish" disabled={finish.isBusy} onClick={() => finish.run({ id: task.id })}>
        {finish.isBusy ? 'Saving' : finish.isSuccess ? 'Done' : 'Finish'}
      </button>
      {finish.isError && <em>{finish.error.message}</em>}
    </li>
  );
}

function Tasks({ start }, cycle) {
  const [title, setTitle] = useState('');
  const [tasks, setTasks] = useState(start);
  const add = cycle.action('tasks.add', { data: setTasks });
  const finish = cycle.action('tasks.finish');
  return (
    <main>
      <form onSubmit={(event) => { event.preventDefault(); add.run({ title }); }}>
        <input name="title" value={title} onInput={(event) => setTitle(event.target.value)} />
        <button id="add" disabled={add.isBusy}>{add.isBusy ? 'Saving' : 'Add'}</button>
      </form>
      <p id="status">{add.status}</p>
      {add.isError && <p id="problem">{add.error.message}: {add.error.fields.title}</p>}
      <ul>{tasks.map((task) => <Row key={task.id} task={task} finish={finish.of(task.id)} />)}</ul>
    </main>
  );
}
export default Tasks;
''';

const _query = r'''
function Page(props, cycle) {
  const tasks = cycle.query(() => cycle.service('todos').call('list', {}), []);
  return (
    <>
      <p id="show">{tasks.isBusy ? 'wait' : tasks.data.items.join(', ')}</p>
      <p>end</p>
    </>
  );
}
export default Page;
''';

/// A form with a dialog and a list, each a component with state of its own.
const _reload = r'''
function AddNote(props, cycle) {
  const [title, setTitle] = useState('');
  const [asking, setAsking] = useState(false);
  const add = cycle.action('notes.add', { reload: ['notes.list'], reset: ['title', 'asking'] });
  return (
    <section>
      <input value={title} onInput={(event) => setTitle(event.target.value)} />
      <button id="ask" onClick={() => setAsking(true)}>Add</button>
      {asking && <button id="sure" onClick={() => add.run({ title })}>Sure</button>}
      {add.isError && <em>{add.error.message}</em>}
    </section>
  );
}

function Notes({ id }, cycle) {
  const notes = cycle.query('notes.list', { from: 1 });
  return (
    <div>
      <p id={id}>{notes.isBusy ? 'wait' : notes.data?.join(', ')}</p>
      <ul>{notes.data?.map((note) => <li key={note}>{note}</li>)}</ul>
      {notes.isError && <strong>{notes.error.message}/{notes.error}</strong>}
    </div>
  );
}

function Page() {
  return <main><AddNote /><Notes id="one" /><Notes id="two" /></main>;
}
export default Page;
''';

void main() {
  final skip = findBrowser() == null ? 'needs Chrome' : null;

  test('a form and the rows of a list, with a status each', () async {
    final tasks = <Map<String, Object?>>[
      {'id': 1, 'title': 'Tea'},
      {'id': 2, 'title': 'Milk'},
    ];
    // Each call waits until the test lets it go on.
    final calls = <String>[];
    var gate = Completer<void>();
    Future<void> turn(String call) {
      calls.add(call);
      return gate.future;
    }

    void next() {
      gate.complete();
      gate = Completer<void>();
    }

    /// The page says that it is busy before the server has the call.
    Future<void> arrived(int count) async {
      while (calls.length < count) {
        await Future<void>.delayed(const Duration(milliseconds: 10));
      }
    }

    final server = await serveFiles(
      {'views/index.lah': _tasks},
      clientRuntime: await buildClientRuntime(),
      data: (page, params, query) => {'start': tasks},
      routes: (app) => app
        ..serverFunction(
          'tasks.add',
          access: Access.public,
          input: Field.object({'title': Field.string(min: 1, max: 20)}),
          handler: (context, input) async {
            await turn('add ${input['title']}');
            tasks.add({'id': tasks.length + 1, 'title': input['title']});
            return tasks;
          },
        )
        ..serverFunction(
          'tasks.finish',
          access: Access.public,
          input: Field.object({'id': Field.integer()}),
          handler: (context, input) async {
            await turn('finish ${input['id']}');
            if (input['id'] == 2) throw ApiException.conflict('It is locked');
            return null;
          },
        ),
    );
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');

    Future<Object?> texts(String selector) => browser.eval(
      '[...document.querySelectorAll("$selector")]'
      '.map((e) => e.textContent.trim() + (e.disabled ? "*" : "")).join("|")',
    );
    Future<void> click(String selector, [int index = 0]) =>
        browser.eval('document.querySelectorAll("$selector")[$index].click()');
    Future<void> write(String text) => browser.eval('''
(() => {
  const field = document.querySelector('input');
  field.value = '$text';
  field.dispatchEvent(new Event('input', { bubbles: true }));
})()''');
    Future<void> until(String selector, String text) => browser.until(
      '[...document.querySelectorAll("$selector")]'
      '.map((e) => e.textContent.trim() + (e.disabled ? "*" : "")).join("|") '
      '=== "$text"',
    );

    expect(await texts('#add, #status, .finish'), 'Add|idle|Finish|Finish');

    // The input is refused before the function runs.
    await click('#add');
    await until('#status', 'error');
    expect(calls, isEmpty);
    expect(await texts('#problem'), startsWith('Some values are not valid: '));
    expect(await texts('#add'), 'Add');

    await write('Bread');
    await click('#add');
    await until('#add', 'Saving*');
    expect(await texts('#problem'), '');
    await browser.eval("document.querySelector('form').requestSubmit()");
    await arrived(1);
    next();
    await until('#status', 'success');
    expect(calls, ['add Bread'], reason: 'sent once');
    expect(await texts('#add'), 'Add');
    expect(await texts('.finish'), 'Finish|Finish|Finish');

    // Rows, the last of which the browser made.
    calls.clear();
    await click('.finish', 1);
    await click('.finish', 2);
    await until('.finish', 'Finish|Saving*|Saving*');
    await arrived(1);
    next();
    await until('.finish', 'Finish|Finish|Saving*');
    expect(await texts('em'), 'It is locked');
    await arrived(2);
    next();
    await until('.finish', 'Finish|Finish|Done');
    expect(calls, ['finish 2', 'finish 3']);
  }, skip: skip);

  test('an action loads the lists of other components again', () async {
    final notes = ['none', 'Tea'];
    var asked = 0;
    var isLocked = false;
    final server = await serveFiles(
      {'views/index.lah': _reload},
      clientRuntime: await buildClientRuntime(),
      routes: (app) => app
        ..serverFunction(
          'notes.list',
          access: Access.public,
          input: Field.object({'from': Field.integer()}),
          handler: (context, input) {
            asked++;
            if (isLocked) throw ApiException.conflict('It is locked');
            return notes.sublist(input['from']! as int);
          },
        )
        ..serverFunction(
          'notes.add',
          access: Access.public,
          input: Field.object({'title': Field.string(min: 1)}),
          handler: (context, input) {
            notes.add(input['title']! as String);
            return null;
          },
        ),
    );
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');
    Future<void> shows(String text) => browser.until(
      '["one", "two"].every((id) => '
      'document.getElementById(id).textContent === "$text")',
    );
    const field = 'document.querySelector("input")';
    Future<void> add(String title) => browser.eval('''
(async () => {
  $field.value = '$title';
  $field.dispatchEvent(new Event('input', { bubbles: true }));
  document.querySelector('#ask').click();
  await new Promise((done) => setTimeout(done, 20));
  document.querySelector('#sure').click();
})()''');
    const left =
        '$field.value + "|" + (document.querySelector("#sure") !== null) + "|" '
        '+ (document.querySelector("em")?.textContent ?? "")';

    await shows('Tea');
    expect(asked, 1, reason: 'both lists share one request');
    await add('Milk');
    await shows('Tea, Milk');
    expect(asked, 2);
    expect(
      await browser.eval(
        '[...document.querySelectorAll("li")].map((e) => e.textContent).join()',
      ),
      'Tea,Milk,Tea,Milk',
    );
    expect(await browser.eval(left), '|false|');

    // Without a title it fails, and the dialog stays.
    await add('');
    await browser.until('document.querySelector("em") !== null');
    expect(await browser.eval(left), '|true|Some values are not valid');
    expect(asked, 2, reason: 'a failure loads nothing again');

    isLocked = true;
    await add('Bread');
    await browser.until('document.querySelector("strong") !== null');
    expect(
      await browser.eval('document.querySelector("strong").textContent'),
      'It is locked/It is locked',
    );
    await shows('Tea, Milk');
  }, skip: skip);

  test('a query of a component that is a fragment', () async {
    final server = await serveFiles(
      {'views/index.lah': _query},
      clientRuntime: await buildClientRuntime(),
      routes: (app) => app.service('todos', (todos) {
        todos.method(
          'list',
          (call) => {
            'items': ['Tea', 'Milk'],
          },
        );
      }),
    );
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');
    await browser.until(
      'document.querySelector("#show").textContent !== "wait"',
    );
    expect(
      await browser.eval('document.querySelector("#show").textContent'),
      'Tea, Milk',
    );
  }, skip: skip);
}
