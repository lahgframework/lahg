/// `examples/library_app`, which uses all official packages and a plugin of its
/// own, built for production and used by a real browser.
@Timeout(Duration(minutes: 4))
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'command.dart';

void main() {
  final chromePath = findBrowser();
  final project = Directory('../examples/library_app').absolute;

  test('a production build of an application with plugins', () async {
    final folder = Directory.systemTemp.createTempSync('lahg_ecosystem_');
    addTearDown(() => deleteFolder(folder));
    // A build stays inside its project.
    const output = 'build/ecosystem_test';
    final built = Directory('${project.path}/$output');
    addTearDown(() => deleteFolder(built));
    final build = Command(project, ['build', '--out-dir', output]);
    expect(
      await build.exitCode,
      ExitCode.success,
      reason: build.output.join('\n'),
    );

    const secret = 'the-secret-of-this-test-0123456789';
    Command start([Map<String, String> more = const {}]) => Command(
      project,
      ['start', '--out-dir', output, '--port', '0'],
      environment: {
        'DATABASE_URL': 'sqlite:${folder.path}/library.db',
        ...more,
      },
    );

    // No secret, no server; and it says why.
    final refused = start();
    expect(await refused.exitCode, isNot(ExitCode.success));
    expect(refused.output.join('\n'), contains('APP_SECRET is not set'));

    final server = start({'APP_SECRET': secret});
    addTearDown(server.interrupt);
    final url = addressIn(await server.says('http://'));

    final chrome = await Browser.launch(chromePath);
    addTearDown(chrome.close);
    await chrome.open('$url/register');
    expect(await chrome.hydrationChanges(), isEmpty);
    expect(
      await chrome.eval(
        "getComputedStyle(document.querySelector('.lahg-button-primary'))"
        ".backgroundColor !== 'rgba(0, 0, 0, 0)'",
      ),
      isTrue,
      reason: 'the styles of lahg_ui are there',
    );
    await chrome.type('#email', 'ada@example.com');
    await chrome.type('#password', 'correct horse');
    await chrome.navigates(() => chrome.press('Enter'));

    await chrome.navigates(() => chrome.click('.tools a'));
    await chrome.click('#title');
    await chrome.press('Tab');
    await chrome.until("document.querySelector('#title-error')");
    await chrome.type('#title', 'Emma');
    await chrome.type('#author', 'Jane Austen');
    await chrome.click('#add');
    await chrome.until("document.querySelector('#message')");

    await chrome.navigates(() => chrome.click('main p a'));
    expect(await chrome.hydrationChanges(), isEmpty);
    await chrome.click('.books button');
    await chrome.until("document.querySelector('#remove').matches(':modal')");
    await chrome.press('Escape');
    // Its close event, which tells the page, comes a moment later.
    await chrome.until(
      "JSON.parse(document.querySelector('[data-lahg-state]')"
      ".dataset.lahgState).asking === null",
    );
    expect(await chrome.hasFocus('.books button'), isTrue);
    await chrome.click('.books button');
    await chrome.until("document.querySelector('#remove').open");
    await chrome.click('#remove .lahg-button-destructive');
    await chrome.until("document.querySelector('#empty')");
    expect(chrome.errors, isEmpty);

    // What the plugin added, and the health of the one with the database.
    final client = HttpClient();
    addTearDown(client.close);
    Future<String> get(String path) async {
      final response = await (await client.getUrl(Uri.parse('$url$path')))
          .close();
      return utf8.decodeStream(response);
    }

    expect(await get('/robots.txt'), contains('Disallow: /books'));

    // Nothing of the server is in what browsers get.
    final scripts = [
      for (final file in built.listSync(recursive: true).whereType<File>())
        if (file.path.endsWith('.js') || file.path.endsWith('.css'))
          file.readAsStringSync(),
    ];
    expect(scripts, isNotEmpty);
    for (final text in [...scripts, await get('/'), await get('/login')]) {
      for (final private in ['INSERT INTO', 'SELECT ', 'APP_SECRET', secret]) {
        expect(text, isNot(contains(private)));
      }
    }
    expect(server.output.join('\n'), isNot(contains(secret)));
    expect(server.output.join('\n'), isNot(contains('correct horse')));
  }, skip: chromePath == null ? 'no Chrome found' : null);
}
