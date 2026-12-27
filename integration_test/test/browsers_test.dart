/// The production build of `examples/library_app` in every browser engine:
/// Chromium, Firefox and WebKit.
///
/// `LAHG_TEST_BROWSERS=firefox,webkit` names the browsers that have to be
/// there. Without it the ones found are tested, and the others are reported
/// as skipped.
@Timeout(Duration(minutes: 4))
library;

import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:test/test.dart';

import 'browsers.dart';
import 'command.dart';

void main() {
  final project = Directory('../examples/library_app').absolute;
  final wanted = Platform.environment['LAHG_TEST_BROWSERS']?.split(',');
  final installed = {for (final one in installedBrowsers()) one.name: one};

  // A build stays inside its project.
  final output = 'build/browsers_test_$pid';
  late final Directory data;

  setUpAll(() async {
    data = Directory.systemTemp.createTempSync('lahg_browsers_');
    final build = Command(project, ['build', '--out-dir', output]);
    expect(
      await build.exitCode,
      ExitCode.success,
      reason: build.output.join('\n'),
    );
  });
  tearDownAll(() async {
    await deleteFolder(Directory('${project.path}/$output'));
    await deleteFolder(data);
  });

  for (final name in wanted ?? ['chrome', 'firefox', 'webkit', 'safari']) {
    final browser = installed[name];
    test(name, () async {
      if (browser == null) fail('$name was asked for, but not found');
      final server = Command(
        project,
        ['start', '--out-dir', output, '--port', '0'],
        environment: {
          'DATABASE_URL': 'sqlite:${data.path}/$name.db',
          'APP_SECRET': 'only-for-this-test-0123456789abcdef',
        },
      );
      addTearDown(server.interrupt);
      final url = addressIn(await server.says('http://'));
      final result = await visit(browser, url, _steps);
      printOnFailure('${result.userAgent}\ndone: ${result.steps}');
      expect(result.problem, isNull);
      expect(result.steps, _names);
    }, skip: browser == null && wanted == null ? '$name was not found' : null);
  }
}

/// Every step has to have been done.
final List<String> _names = [
  for (final match in RegExp("await step\\('([^']+)'").allMatches(_steps))
    match[1]!,
];

const String _steps = r'''
await step('the server renders the page', async () => {
  const sent = new DOMParser().parseFromString(
      await (await fetch('/register')).text(), 'text/html');
  equal(sent.querySelector('h1').textContent.trim(), 'Create an account', 'heading');
  await open('/register');
  equal(text('h1'), 'Create an account', 'heading shown');
});

await step('styles apply', async () => {
  const colour = frame.contentWindow
      .getComputedStyle(find('.lahg-button-primary')).backgroundColor;
  if (colour === 'rgba(0, 0, 0, 0)') throw Error('the button has no colour');
});

await step('a form signs in', async () => {
  type('#email', 'ada@example.com');
  type('#password', 'correct horse');
  await navigates(() => find('form[action="/register"]').requestSubmit(
      find('form[action="/register"] [type=submit]')));
  equal(path(), '/books', 'address');
  equal(text('#empty'), 'Nothing here.', 'the list');
});

await step('a link navigates', async () => {
  await navigates(() => click('.tools a'));
  equal(path(), '/books/new', 'address');
});

await step('leaving a field validates it', async () => {
  find('#title').focus();
  leave('#title');
  await until('the error', () => find('#title-error'));
});

await step('state follows the fields, and a server function answers', async () => {
  for (const title of ['Emma', 'Ulysses']) {
    type('#title', title);
    leave('#title');
    type('#author', 'Somebody');
    leave('#author');
    await until('no error', () => !find('#title-error'));
    click('#add');
    await until('the message', () => text('#message')?.includes(title));
  }
  equal(find('#title').value, '', 'the field after adding');
});

await step('an error of the server is shown', async () => {
  type('#title', 'Emma');
  type('#author', 'Somebody');
  click('#add');
  await until('the error', () => text('#title-error') === 'is on your list already');
});

await step('going back and forward', async () => {
  await navigates(() => click('main p a'));
  equal(path(), '/books', 'address');
  frame.contentWindow.history.back();
  await until('the page before', () => path() === '/books/new' && find('#title'));
  frame.contentWindow.history.forward();
  await until('the page after', () => path() === '/books' && find('.books'));
});

await step('hydration keeps the markup', async () => {
  await open('/books');
  const sent = new DOMParser().parseFromString(
      await (await fetch('/books')).text(), 'text/html');
  equal(find('.books').textContent.replace(/\s+/g, ' ').trim(),
      sent.querySelector('.books').textContent.replace(/\s+/g, ' ').trim(),
      'the list');
  equal([...page().querySelectorAll('.books strong')].map((e) => e.textContent),
      ['Emma', 'Ulysses'], 'the rows');
});

await step('a modal dialog opens and closes', async () => {
  click('[aria-label="Remove Emma"]');
  await until('the dialog', () => find('#remove').matches(':modal'));
  equal(text('#remove-text'), 'Emma will be gone from your list.', 'the question');
  find('#remove').close();
  await until('the state', () => JSON.parse(
      find('[data-lahg-state]').dataset.lahgState).asking === null);
});

await step('a row goes, the others stay the same elements', async () => {
  const row = find('[aria-label="Remove Ulysses"]').closest('li');
  click('[aria-label="Remove Emma"]');
  await until('the dialog', () => find('#remove').open);
  click('#remove .lahg-button-destructive');
  await until('one row', () => page().querySelectorAll('.books strong').length === 1);
  equal(row.isConnected, true, 'the row that stayed');
  equal(text('.books strong'), 'Ulysses', 'the row that stayed');
  click('[aria-label="Remove Ulysses"]');
  await until('the dialog', () => find('#remove').open);
  click('#remove .lahg-button-destructive');
  await until('no rows', () => find('#empty'));
});

await step('signing out ends the session', async () => {
  await navigates(() => click('#logout'));
  await open('/books');
  equal(path(), '/login', 'address');
});
''';
