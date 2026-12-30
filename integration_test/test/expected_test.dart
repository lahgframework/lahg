/// `expect` of an action: the page shows what the server is going to say, and
/// takes back what it refuses.
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _page = r'''
function Row({ task, remove, finish, onRename }, cycle) {
  const isOpen = cycle.state(false);
  return (
    <li className={isOpen.value ? 'open' : ''}>
      <b onClick={() => isOpen.value = !isOpen.value}>{task.title}{task.done && '+'}</b>
      <button className="finish" onClick={() => finish.of(task.id).run({ id: task.id })}>finish</button>
      <button className="remove" onClick={() => remove.of(task.id).run({ id: task.id })}>remove</button>
      {finish.of(task.id).isError && <em>{finish.of(task.id).error.message}</em>}
      {remove.of(task.id).isError && <em>{remove.of(task.id).error.message}</em>}
    </li>
  );
}

function Tasks(props, cycle) {
  const tasks = cycle.query('tasks.list');
  const finish = cycle.action('tasks.finish', {
    reload: ['tasks.list'],
    expect: { tasks: (list, { id }) => list.map((task) => task.id === id ? { ...task, done: true } : task) },
  });
  const remove = cycle.action('tasks.remove', {
    reload: ['tasks.list'],
    expect: { tasks: (list, { id }) => list.filter((task) => task.id !== id) },
  });
  return (
    <section>
      <p id="left">{tasks.data?.filter((task) => !task.done).length} left</p>
      <ul>{tasks.data?.map((task) => <Row key={task.id} task={task} finish={finish} remove={remove} />)}</ul>
    </section>
  );
}

function Notes({ start }, cycle) {
  const notes = cycle.state(start);
  const text = cycle.state('');
  const add = cycle.action('notes.add', {
    data: notes,
    expect: { notes: (list, input) => [...list, `${input.text}…`] },
  });
  const submit = () => {
    add.of(text.value).run({ text: text.value });
    text.value = '';
  };
  return (
    <form onSubmit={submit}>
      <input value={text.value} onInput={(e) => text.value = e.target.value} />
      <p id="notes">{notes.value.join(' ')}</p>
      <button id="own" type="button" onClick={() => notes.value = [...notes.value, 'own']}>own</button>
    </form>
  );
}

function Page({ start }) {
  return <main><Tasks /><Notes start={start} /></main>;
}
export default Page;
''';

void main() {
  test(
    'in the browser',
    skip: findBrowser() == null ? 'needs Chrome' : null,
    () async {
      var tasks = [
        for (final (i, title) in ['a', 'b', 'c'].indexed)
          {'id': i + 1, 'title': title, 'done': false},
      ];
      final notes = ['n'];
      // The answers wait for these, one after the other.
      final gates = <Completer<bool>>[];
      Future<void> answer() async {
        final gate = Completer<bool>();
        gates.add(gate);
        if (!await gate.future) {
          throw ApiException.conflict('refused');
        }
      }

      final id = Field.object({'id': Field.integer()});
      final server = await serveFiles(
        {'views/index.lah': _page},
        clientRuntime: await buildClientRuntime(),
        data: (page, params, query) => {'start': notes},
        routes: (app) => app
          ..serverFunction(
            'tasks.list',
            access: Access.public,
            input: Field.object({}),
            handler: (context, input) => tasks,
          )
          ..serverFunction(
            'tasks.finish',
            access: Access.public,
            input: id,
            handler: (context, input) async {
              await answer();
              tasks = [
                for (final task in tasks)
                  {...task, if (task['id'] == input['id']) 'done': true},
              ];
              return null;
            },
          )
          ..serverFunction(
            'tasks.remove',
            access: Access.public,
            input: id,
            handler: (context, input) async {
              await answer();
              tasks = [
                for (final task in tasks)
                  if (task['id'] != input['id']) task,
              ];
              return null;
            },
          )
          ..serverFunction(
            'notes.add',
            access: Access.public,
            input: Field.object({'text': Field.string()}),
            handler: (context, input) async {
              await answer();
              notes.add('${input['text']}!');
              return notes;
            },
          ),
      );
      final browser = await openBrowser();
      await browser.open('${server.uri('/')}');

      Future<String> shown(String selector) async =>
          (await browser.eval(
                '[...document.querySelectorAll("$selector")]'
                '.map((e) => e.textContent).join(" ")',
              ))!
              as String;
      Future<void> shows(String selector, String text) async {
        final limit = DateTime.now().add(const Duration(seconds: 5));
        while (await shown(selector) != text) {
          if (DateTime.now().isAfter(limit)) {
            expect(await shown(selector), text, reason: selector);
          }
          await Future<void>.delayed(const Duration(milliseconds: 10));
        }
      }

      Future<void> click(String selector, [int index = 0]) => browser.eval(
        'document.querySelectorAll("$selector")[$index].click()',
      );
      var answered = 0;
      Future<void> say(bool isDone) async {
        while (gates.length <= answered) {
          await Future<void>.delayed(const Duration(milliseconds: 5));
        }
        gates[answered++].complete(isDone);
      }

      await shows('li b', 'a b c');
      await click('li b', 1);

      // Three at once: shown before any answer.
      await click('.finish');
      await click('.finish', 1);
      await click('.remove', 2);
      await shows('li b', 'a+ b+');
      expect(await shown('#left'), '0 left');
      expect(await shown('.open b'), 'b+');

      // The first is refused, and only that is taken back.
      await say(false);
      await shows('li em', 'refused');
      expect(await shown('li b'), 'a b+');
      expect(await shown('#left'), '1 left');
      await say(true);
      await shows('li b', 'a b+');
      await say(false);
      await shows('li b', 'a b+ c');
      expect(await shown('li em'), 'refused refused');
      expect(await shown('.open b'), 'b+');

      // Again, and it stays with what the server has then.
      await click('.finish');
      await shows('li b', 'a+ b+ c');
      await say(true);
      await shows('li em', 'refused');
      await browser.eval('new Promise((done) => setTimeout(done, 100))');
      expect(await shown('li b'), 'a+ b+ c');

      // An answer that is the new value itself.
      Future<void> add(String text) => browser.eval('''
(() => {
  const field = document.querySelector('input');
  field.value = '$text';
  field.dispatchEvent(new Event('input', { bubbles: true }));
  document.querySelector('form').requestSubmit();
})()''');
      await add('x');
      await add('y');
      await add('z');
      await shows('#notes', 'n x… y… z…');
      await say(true);
      await shows('#notes', 'n x! y… z…');
      await say(false);
      await shows('#notes', 'n x! z…');
      // What the visitor did meanwhile is not lost with it.
      await click('#own');
      await shows('#notes', 'n x! z… own');
      await say(true);
      await shows('#notes', 'n x! z!');
      expect([
        for (final message in browser.messages) '$message',
      ], everyElement(contains('409')));
    },
  );
}
