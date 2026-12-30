@Timeout(Duration(minutes: 3))
library;

import 'package:lahg_task_app/app.dart';
import 'package:lahg_task_app/task_service.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

Future<TestServer> _start({
  String? clientRuntime,
  Duration delay = Duration.zero,
}) => startServer(
  createApp(
    database: 'sqlite::memory:',
    port: 0,
    clientRuntime: clientRuntime,
    delay: delay,
  ),
);

void main() {
  test('the page is accessible', () async {
    final server = await _start();
    expect((await server.client().get('/')).page, isAccessible);
  });

  test('adds, finishes and removes', () async {
    final client = (await _start()).client();
    final added = await client.call('tasks.add', {'title': '  Tea '});
    expect(added.data, {'id': 1, 'title': 'Tea', 'done': false});
    await client.call('tasks.add', {'title': 'Bread'});
    await client.call('tasks.finish', {'id': 1});
    expect((await client.call('tasks.count', {})).data, {
      'open': 1,
      'total': 2,
    });
    expect((await client.call('tasks.remove', {'id': 2})).status, 200);
    expect((await client.call('tasks.list', {})).data, [
      {'id': 1, 'title': 'Tea', 'done': true},
    ]);
  });

  test('each task has a page of its own', () async {
    final client = (await _start()).client();
    await client.call('tasks.add', {'title': 'Tea & <b>'});
    final found = await client.get('/tasks/1');
    expect(found.status, 200);
    expect(found.body, contains('<h1>Tea &amp; &lt;b&gt;</h1>'));
    expect(found.page, isAccessible);
    for (final id in ['2', '0', '-1', 'x', '1.5', '99999999999999999999']) {
      final missing = await client.get('/tasks/$id');
      expect(missing.status, 404, reason: id);
      expect(missing.body, contains('There is nothing here'));
      expect(missing.page, isAccessible);
    }
  });

  test('refuses what the rules do not allow', () async {
    final client = (await _start()).client();
    await client.call('tasks.add', {'title': 'Tea'});
    final twice = await client.call('tasks.add', {'title': 'Tea'});
    expect(twice.status, 409);
    await client.call('tasks.remove', {'id': 1});
    expect((await client.call('tasks.add', {'title': ' '})).status, 422);
    expect((await client.call('tasks.finish', {'id': 7})).status, 404);
    // Gone is what removing is for.
    expect((await client.call('tasks.remove', {'id': 7})).status, 200);
    for (var i = 0; i < TaskService.maxOpen; i++) {
      await client.call('tasks.add', {'title': 'Task $i'});
    }
    expect((await client.call('tasks.add', {'title': 'More'})).status, 409);
    await client.call('tasks.finish', {'id': 2});
    expect((await client.call('tasks.add', {'title': 'More'})).status, 200);
  });

  test('has a title there again that was not added yet', () async {
    final server = await _start(clientRuntime: await buildClientRuntime());
    await server.client().call('tasks.add', {'title': 'Tea'});
    final browser = await openBrowser();
    Future<void> has(String title) =>
        browser.until("document.querySelector('#title')?.value === '$title'");
    await browser.open('${server.uri('/')}');
    await browser.type('#title', 'Bread');
    await browser.open('${server.uri('/tasks/1')}');
    await browser.open('${server.uri('/')}');
    await has('Bread');
    await browser.click('#add');
    await has('');
    await browser.open('${server.uri('/')}');
    await browser.until("document.querySelectorAll('.tasks li').length === 2");
    await has('');
  }, skip: findBrowser() == null ? 'needs Chrome' : null);

  test('shows what is busy', () async {
    final server = await _start(
      clientRuntime: await buildClientRuntime(),
      delay: const Duration(milliseconds: 700),
    );
    final browser = await openBrowser();
    Future<void> isBusy(String selector, String text) => browser.until(
      "(b => b?.disabled && b.innerText.trim() === '$text')"
      "(document.querySelector('$selector'))",
    );
    await browser.open('${server.uri('/')}');
    await browser.until("document.querySelector('#empty')");
    for (final title in ['Tea', 'Bread']) {
      await browser.type('#title', title);
      await browser.click('#add');
      await isBusy('#add', 'Adding…');
      await browser.until(
        "document.querySelector('#added')?.innerText.includes('$title')",
      );
    }
    expect(await browser.text('#add'), 'Add');

    // Each row is busy for itself, also while it waits for another. It says
    // that the task is done before the server does, and never takes that back.
    await browser.until("document.querySelectorAll('.tasks li').length === 2");
    final client = server.client();
    const badges = "document.querySelectorAll('.tasks .lahg-badge').length";
    await browser.click('[aria-label="Finish Tea"]');
    await browser.click('[aria-label="Finish Bread"]');
    await browser.until("$badges === 2");
    await browser.eval('''
      window.__least = 2;
      new MutationObserver(() => { window.__least = Math.min(window.__least, $badges); })
          .observe(document.querySelector('.tasks'), { childList: true, subtree: true });
    ''');
    expect((await client.call('tasks.count', {})).data, {
      'open': 2,
      'total': 2,
    });
    expect(await browser.text('#count'), '2 of 2 open');
    await browser.until(
      "document.querySelectorAll('.tasks .busy').length === 2",
    );
    await browser.until(
      "document.querySelectorAll('.tasks .busy').length === 1",
    );
    await browser.until(
      "document.querySelector('#count').innerText === '0 of 2 open'",
    );
    expect(await browser.eval('window.__least'), 2);

    await browser.click('[aria-label="Remove Tea"]');
    await browser.until("document.querySelector('#remove').open");
    await browser.click('#remove .lahg-button-destructive');
    await isBusy('#remove .lahg-button-destructive', 'Removing…');
    expect(await browser.eval("document.querySelector('#remove').open"), true);
    await browser.until("!document.querySelector('#remove').open");
    expect(browser.errors, isEmpty);

    // Refused, the task is not done after all.
    await client.call('tasks.add', {'title': 'Milk'});
    await browser.open('${server.uri('/')}');
    await browser.until("document.querySelectorAll('.tasks li').length === 2");
    await client.call('tasks.remove', {'id': 3});
    await browser.click('[aria-label="Finish Milk"]');
    await browser.until("$badges === 2");
    await browser.until(
      "document.querySelector('[aria-label=\"Finish Milk\"]')?.innerText.trim() "
      "=== 'Try again'",
    );
    expect(await browser.eval(badges), 1);
    expect(
      await browser.text('.tasks [role=alert]'),
      'This task is not there any more',
    );
  }, skip: findBrowser() == null ? 'needs Chrome' : null);

  test('shows what went wrong, at its place', () async {
    final server = await _start(clientRuntime: await buildClientRuntime());
    final other = server.client();
    for (final title in ['Tea', 'Bread']) {
      await other.call('tasks.add', {'title': title});
    }
    final browser = await openBrowser();
    Future<void> shows(String selector, String text) => browser.until(
      "document.querySelector('$selector')?.innerText.trim() === '$text'",
    );
    await browser.open('${server.uri('/')}');
    await shows('#count', '2 of 2 open');

    // Refused by a rule: what was typed stays, and nothing was added.
    await browser.type('#title', 'Tea');
    await browser.click('#add');
    await shows('#title-error', '“Tea” is on the list already');
    expect(await browser.eval("document.querySelector('#title').value"), 'Tea');

    // Somebody else was faster. Only this row says so.
    await other.call('tasks.remove', {'id': 2});
    await browser.click('[aria-label="Finish Bread"]');
    await shows(
      '.tasks .error [role=alert]',
      'This task is not there any more',
    );
    await shows('[aria-label="Finish Bread"]', 'Try again');
    await shows('[aria-label="Finish Tea"]', 'Finish');
    await browser.click('[aria-label="Remove Bread"]');
    await browser.until("document.querySelector('#remove').open");
    await browser.click('#remove .lahg-button-destructive');
    await browser.until("document.querySelectorAll('.tasks li').length === 1");

    // Without a server the dialog stays open.
    await other.call('tasks.add', {'title': 'Milk'});
    await browser.open('${server.uri('/')}');
    await browser.until("document.querySelectorAll('.tasks li').length === 2");
    await server.server.stop(force: true);
    await browser.click('[aria-label="Remove Tea"]');
    await browser.until("document.querySelector('#remove').open");
    await browser.click('#remove .lahg-button-destructive');
    await shows('#remove [role=alert]', 'The server cannot be reached');
    expect(await browser.eval("document.querySelector('#remove').open"), true);
    // The dialog of another task does not repeat it.
    await browser.click('#remove .lahg-button-outline');
    await browser.until("!document.querySelector('#remove').open");
    await browser.click('[aria-label="Remove Milk"]');
    await browser.until("document.querySelector('#remove').open");
    await browser.until("!document.querySelector('#remove [role=alert]')");
  }, skip: findBrowser() == null ? 'needs Chrome' : null);

  test('in the browser', () async {
    final server = await _start(clientRuntime: await buildClientRuntime());
    final browser = await openBrowser();
    Future<void> shows(String selector, String text) => browser.until(
      "document.querySelector('$selector')?.innerText.trim() === '$text'",
    );
    await browser.open('${server.uri('/')}');
    await shows('#empty', 'Nothing here.');
    await shows('#count', '0 of 0 open');

    // An empty title comes back as a message at the field.
    await browser.click('#add');
    await browser.until("document.querySelector('#title-error')");

    for (final (index, title) in ['Tea', 'Bread'].indexed) {
      await browser.type('#title', title);
      await browser.click('#add');
      await shows('.tasks li:nth-of-type(${index + 1}) .title', title);
      await browser.until("document.querySelector('#title').value === ''");
    }
    expect(await browser.eval("document.querySelector('#title-error')"), null);
    await shows('#count', '2 of 2 open');

    await browser.click('[aria-label="Finish Tea"]');
    await shows('#count', '1 of 2 open');
    await browser.until(
      "!document.querySelector('[aria-label=\"Finish Tea\"]')",
    );

    Future<void> show(String value, int count) async {
      await browser.navigates(
        () => browser.eval('''
          const field = document.querySelector('#show');
          field.value = '$value';
          field.dispatchEvent(new Event('change', { bubbles: true }));
        '''),
      );
      await browser.until(
        "document.querySelectorAll('.tasks li').length === $count",
      );
      expect(await browser.eval('location.search'), '?show=$value');
      expect(
        await browser.eval("document.querySelector('#show').value"),
        value,
      );
    }

    await show('open', 1);
    expect(await browser.text('.tasks .title'), 'Bread');
    await show('done', 1);
    expect(await browser.text('.tasks .title'), 'Tea');
    await show('all', 2);

    for (final title in ['Bread', 'Tea']) {
      await browser.click('[aria-label="Remove $title"]');
      await browser.until("document.querySelector('#remove').open");
      await browser.click('#remove .lahg-button-destructive');
      await browser.until("!document.querySelector('#remove').open");
    }
    await shows('#empty', 'Nothing here.');
    await shows('#count', '0 of 0 open');
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'needs Chrome' : null);

  test('from the list to a task and back', () async {
    final server = await _start(clientRuntime: await buildClientRuntime());
    final other = server.client();
    for (final title in ['Tea', 'Bread']) {
      await other.call('tasks.add', {'title': title});
    }
    final browser = await openBrowser();
    Future<void> shows(String selector, String text) => browser.until(
      "document.querySelector('$selector')?.innerText.trim() === '$text'",
    );
    Future<void> hasRows(int count) => browser.until(
      "document.querySelectorAll('.tasks li').length === $count",
    );
    await browser.open('${server.uri('/?show=open')}');
    await hasRows(2);
    await browser.navigates(
      () => browser.click('.tasks li:nth-of-type(1) .title'),
    );
    await shows('h1', 'Tea');
    expect(await browser.eval('location.pathname'), '/tasks/1');
    await shows('#status', 'Open');
    await browser.click('#finish');
    await shows('#status', 'Done');
    await browser.until("!document.querySelector('#finish')");

    // The list is as it was left, and knows what happened.
    await browser.click('#back');
    await shows('h1', 'What to do');
    await hasRows(1);
    expect(await browser.eval('location.search'), '?show=open');
    await shows('.tasks .title', 'Bread');

    await browser.navigates(() => browser.click('.tasks .title'));
    await shows('h1', 'Bread');
    await browser.click('#ask');
    await browser.until("document.querySelector('#remove').open");
    await browser.click('#remove .lahg-button-outline');
    await browser.until("!document.querySelector('#remove').open");
    await browser.click('#ask');
    await browser.until("document.querySelector('#remove').open");
    await browser.navigates(
      () => browser.click('#remove .lahg-button-destructive'),
    );
    await shows('h1', 'What to do');
    expect(await browser.eval('location.href'), '${server.uri('/')}');
    await hasRows(1);
    await shows('.tasks .title', 'Tea');
    expect(browser.errors, isEmpty);

    // Gone meanwhile, it says so and stays.
    await other.call('tasks.add', {'title': 'Milk'});
    await browser.open('${server.uri('/tasks/3')}');
    await other.call('tasks.remove', {'id': 3});
    await browser.click('#finish');
    await shows('#problem', 'This task is not there any more');
    expect(await browser.text('h1'), 'Milk');
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
