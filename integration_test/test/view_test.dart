/// `view` of queries and actions: one piece of the page for each status.
@Timeout(Duration(minutes: 2))
library;

import 'dart:async';

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _page = r'''
function Tasks(props, cycle) {
  const tasks = cycle.query('tasks.list');
  const slow = cycle.query('tasks.list', { slow: true });
  const add = cycle.action('tasks.add', { reload: ['tasks.list'] });
  const finish = cycle.action('tasks.finish');
  return (
    <main>
      <section id="list">
        {tasks.view({
          idle: <i>not yet</i>,
          busy: <i>wait</i>,
          error: (problem) => <b>{problem.message}</b>,
          success: (tasks) => {
            const last = tasks[tasks.length - 1];
            return (
              <ul title={last.title}>
                {tasks.map((task) => (
                  <li key={task.id}>
                    {task.title}{' '}
                    <button className="finish" onClick={() => finish.of(task.id).run({ id: task.id })}>
                      {finish.of(task.id).view({
                        idle: 'Finish',
                        busy: 'Saving',
                        error: ({ message }) => message,
                        success: ({ title }) => `Done ${title}`,
                      })}
                    </button>
                  </li>
                ))}
              </ul>
            );
          },
        })}
      </section>
      <p id="count" className={slow.view({ busy: 'grey', success: 'black', error: 'red' })}>
        {slow.view({ busy: 'counting', error: 'unknown', success: (all) => all.length })}
      </p>
      <section id="added">
        {add.view({
          busy: <i>adding</i>,
          error: ({ message }) => <b>{message}</b>,
          success: (task) => <u>added {task.title}</u>,
        })}
      </section>
      <button id="add" onClick={() => add.run({ title: 'Bread' })}>Add</button>
    </main>
  );
}
export default Tasks;
''';

void main() {
  final skip = findBrowser() == null ? 'needs Chrome' : null;

  test('shows the case of the status, and nothing of the others', () async {
    final tasks = <Map<String, Object?>>[
      {'id': 1, 'title': 'Tea'},
    ];
    var gate = Completer<void>();
    var fails = false;
    void next() {
      gate.complete();
      gate = Completer<void>();
    }

    final server = await serveFiles(
      {'views/index.lah': _page},
      clientRuntime: await buildClientRuntime(),
      routes: (app) => app
        ..serverFunction(
          'tasks.list',
          access: Access.public,
          input: Field.object({'slow': Field.boolean().optional()}),
          handler: (context, input) async {
            await gate.future;
            if (fails) throw ApiException.conflict('No list');
            return tasks;
          },
        )
        ..serverFunction(
          'tasks.add',
          access: Access.public,
          input: Field.object({'title': Field.string()}),
          handler: (context, input) async {
            await gate.future;
            if (fails) throw ApiException.conflict('Full');
            tasks.add({'id': tasks.length + 1, 'title': input['title']});
            return tasks.last;
          },
        )
        ..serverFunction(
          'tasks.finish',
          access: Access.public,
          input: Field.object({'id': Field.integer()}),
          handler: (context, input) async {
            await gate.future;
            if (input['id'] == 2) throw ApiException.conflict('Locked');
            return tasks.first;
          },
        ),
    );
    final sent = await server.client().get('/');
    final shown = sent.body.replaceAll(
      RegExp('<template.*?</template>', dotAll: true),
      '',
    );
    expect(shown, contains('<i>not yet</i>'));
    expect(shown, isNot(contains('<i>wait</i>')));
    expect(shown, contains('counting'));

    final browser = await openBrowser();
    Future<Object?> text(String selector) => browser.eval(
      'document.querySelector("$selector").innerText.trim().replace(/\\s+/g, " ")',
    );
    Future<void> until(String selector, String text) => browser.until(
      'document.querySelector("$selector").innerText.trim()'
      '.replace(/\\s+/g, " ") === "$text"',
    );

    /// Answers what has been asked, until the page shows [expected].
    Future<void> answers(String selector, String expected) async {
      for (var i = 0; i < 500 && await text(selector) != expected; i++) {
        next();
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await text(selector), expected);
    }

    Future<void> click(String selector, [int index = 0]) =>
        browser.eval('document.querySelectorAll("$selector")[$index].click()');

    await browser.open('${server.uri('/')}');
    await until('#list', 'wait');
    expect(await text('#count'), 'counting');
    expect(await text('#added'), '');
    await answers('#list', 'Tea Finish');
    await answers('#count', '1');
    expect(
      await browser.eval('document.querySelector("#count").className'),
      'black',
    );
    expect(await browser.eval('document.querySelector("ul").title'), 'Tea');

    await click('#add');
    await until('#added', 'adding');
    await answers('#added', 'added Bread');
    await answers('#list', 'Tea Finish Bread Finish');
    expect(await browser.eval('document.querySelector("ul").title'), 'Bread');

    await click('.finish');
    await until('#list', 'Tea Saving Bread Finish');
    await answers('#list', 'Tea Done Tea Bread Finish');
    await click('.finish', 1);
    await until('#list', 'Tea Done Tea Bread Saving');
    await answers('#list', 'Tea Done Tea Bread Locked');

    fails = true;
    await click('#add');
    await until('#added', 'adding');
    await answers('#added', 'Full');

    await browser.open('${server.uri('/')}');
    await until('#list', 'wait');
    await answers('#list', 'No list');
    await answers('#count', 'unknown');
  }, skip: skip);
}
