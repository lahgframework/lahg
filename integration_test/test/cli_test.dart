/// A project's life with the lahg command: created, developed in a real
/// browser, built, run in production and tested. The commands run in this
/// process, everything they start is the real thing.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'command.dart';

void main() {
  final chromePath = findBrowser();
  late Directory folder;

  setUpAll(() => folder = Directory.systemTemp.createTempSync('lahg_life_'));
  tearDownAll(() => deleteFolder(folder));

  Future<(int, String, HttpHeaders)> get(String url) async {
    final client = HttpClient();
    try {
      final request = await client.getUrl(Uri.parse(url));
      request.headers.set(HttpHeaders.acceptHeader, 'text/html');
      final response = await request.close();
      final body = await utf8.decodeStream(response);
      return (response.statusCode, body, response.headers);
    } finally {
      client.close();
    }
  }

  test(
    'from "lahg create" to production',
    () async {
      // 1, 2: create a project and install its dependencies.
      final create = Command(folder, [
        'create',
        'shop',
        '--template',
        'fullstack',
        '--entry',
        'dashboard',
      ]);
      expect(
        await create.exitCode,
        ExitCode.success,
        reason: create.output.join('\n'),
      );
      final project = Directory('${folder.path}/shop');
      expect(
        File('${project.path}/.dart_tool/package_config.json').existsSync(),
        isTrue,
      );
      final list = File('${project.path}/components/task_list.lah');
      final style = File('${project.path}/styles/site.css');
      final app = File('${project.path}/lib/app.dart');
      void change(File file, Pattern from, String to) {
        final text = file.readAsStringSync();
        expect(text, contains(from));
        file.writeAsStringSync(text.replaceFirst(from, to));
      }

      // 3, 4: develop it.
      final dev = Command(project, ['dev', '--port', '0']);
      addTearDown(dev.interrupt);
      final url = addressIn(await dev.says('serving shop at'));
      final (status, body, _) = await get(url);
      expect(status, 200);
      expect(body, contains('<h1>Tasks</h1>'));
      expect(body, contains('/_lahg/dev/client.js'));

      final chrome = await Browser.launch(chromePath!);
      addTearDown(chrome.close);
      const overlay = "document.querySelector('lahg-dev-overlay')";
      await chrome.open('$url/');
      await chrome.type('#title', 'Buy milk');
      await chrome.click('#add');
      await chrome.until("document.querySelector('#tasks li')");

      // 5, 6, 7: a change reaches the browser, by itself.
      await chrome.navigates(
        () async => change(list, '>Add</button>', '>Add task</button>'),
      );
      expect(await chrome.text('#add'), 'Add task');
      expect(await chrome.text('#tasks span'), 'Buy milk');

      // New styles leave the page alone.
      await chrome.type('#title', 'half typed');
      await chrome.eval('window.__same = true');
      change(style, '#1c1e21', 'rgb(1, 2, 3)');
      await chrome.until(
        "getComputedStyle(document.body).color === 'rgb(1, 2, 3)'",
      );
      expect(await chrome.eval('window.__same'), isTrue);
      expect(
        await chrome.eval("document.querySelector('#title').value"),
        'half typed',
      );

      // 8, 9: a mistake in a component shows up with its place.
      change(list, '{task.title}</span>', '{task.title</span>');
      await chrome.until(overlay);
      final report =
          await chrome.eval('$overlay.shadowRoot.textContent') as String;
      expect(report, contains('components/task_list.lah:27:31'));
      expect(report, contains('<span>{task.title</span>'));
      await dev.says('components/task_list.lah:27:31');

      // 10, 11: fixing it brings the page back.
      await chrome.navigates(
        () async => change(list, '{task.title</span>', '{task.title}</span>'),
      );
      expect(await chrome.eval(overlay), isNull);
      expect(await chrome.text('#tasks span'), 'Buy milk');

      // The same for Dart code, while the last working version keeps running.
      // Compiling takes seconds, so the terminal is waited for first.
      change(app, 'return _tasks(tasks);', 'return nothing;');
      await dev.says('the last working version keeps running');
      await chrome.until(overlay);
      expect(
        await chrome.eval('$overlay.shadowRoot.textContent'),
        contains('lib/app.dart:'),
      );
      expect((await get(url)).$1, 200);
      await chrome.navigates(() async {
        change(app, 'return nothing;', 'return _tasks(tasks);');
        await dev.says('restarted');
      });
      expect(await chrome.eval(overlay), isNull);
      expect(chrome.errors, isEmpty);

      // Production is never entered by accident, nor development.
      final early = Command(project, ['start']);
      expect(await early.exitCode, ExitCode.failure);
      expect(early.output.join('\n'), contains('run "lahg build" first'));

      expect(await dev.interrupt(), ExitCode.success);
      await expectLater(get(url), throwsNoServer);

      // 12: build it.
      final build = Command(project, ['build']);
      expect(
        await build.exitCode,
        ExitCode.success,
        reason: build.output.join('\n'),
      );
      final built = Directory('${project.path}/build');
      for (final file in built.listSync(recursive: true).whereType<File>()) {
        final bytes = latin1.decode(file.readAsBytesSync());
        for (final trace in ['/_lahg/dev', 'lahg-dev-overlay', 'lahg_cli']) {
          expect(
            bytes.contains(trace),
            isFalse,
            reason: '${file.path}: $trace',
          );
        }
      }

      // 13, 14: run what was built, and only that.
      final hidden = list.renameSync('${list.path}.away');
      final start = Command(project, ['start', '--port', '0']);
      addTearDown(start.interrupt);
      final production = addressIn(await start.says('http://'));
      final (served, page, headers) = await get(production);
      expect(served, 200);
      expect(page, contains('Buy milk'));
      expect(page, isNot(contains('/_lahg/dev')));
      expect(headers.value('content-security-policy'), isNotNull);
      for (final path in [
        '/_lahg/dev/client.js',
        '/_lahg/dev/socket',
        '/components/task_list.lah',
        '/lahg.json',
        '/data/app.db',
      ]) {
        expect((await get('$production$path')).$1, 404, reason: path);
      }
      // A page answers under its file name as well, rendered.
      final (_, byName, _) = await get('$production/views/dashboard.lah');
      expect(byName, allOf(contains('<h1>'), isNot(contains('export'))));
      await chrome.open('$production/');
      await chrome.type('#title', 'Ship it');
      await chrome.click('#add');
      await chrome.until("document.querySelectorAll('#tasks li').length === 2");
      expect(chrome.errors, isEmpty);
      expect(await start.interrupt(), ExitCode.success);
      await expectLater(get(production), throwsNoServer);
      hidden.renameSync(list.path);

      // 15: run the project's own tests.
      final tests = Command(project, ['test']);
      expect(
        await tests.exitCode,
        ExitCode.success,
        reason: tests.output.join('\n'),
      );
    },
    skip: chromePath == null ? 'needs Chrome' : false,
    timeout: const Timeout(Duration(minutes: 5)),
  );
}
