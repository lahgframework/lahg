/// `lahg dev` with a real application in a process of its own.
@Timeout(Duration(minutes: 3))
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late Directory project;
  late Command dev;
  late String url;

  String read(String path) => File('${project.path}/$path').readAsStringSync();
  void write(String path, String text) => writeFiles(project, {path: text});
  void change(String path, String from, String to) {
    expect(read(path), contains(from));
    write(path, read(path).replaceFirst(from, to));
  }

  Future<void> start([List<String> more = const []]) async {
    dev = Command(project, ['dev', '--port', '0', ...more]);
    addTearDown(dev.interrupt);
    url = addressIn(await dev.says('http://'));
  }

  Future<void> stop() async {
    final page = (await get(url)).body;
    expect((await get(url)).body, page, reason: 'says which server it is');
    expect(await dev.interrupt(), ExitCode.success, reason: dev.output);
    // Its port is free, and a server of another test may have it by now.
    String? after;
    try {
      after = (await get(url)).body;
    } on SocketException {
      after = null;
    } on HttpException {
      after = null;
    }
    expect(after, isNot(page));
  }

  test('pages, styles, static files and configuration', () async {
    project = await createProject('ssr');
    await start();
    expect((await get('$url/posts/hello')).body, contains('<h1>Hello</h1>'));
    final messages = await _listen(url);

    // Only pages made of what changed are concerned.
    change('views/post.lah', 'All posts', 'Back');
    expect(await messages.next('reload'), {
      'type': 'reload',
      'pages': ['views/post.lah'],
    });
    expect((await get('$url/posts/hello')).body, contains('Back'));
    change('styles/site.css', '40rem', '50rem');
    expect(
      (await messages.next('css'))['pages'],
      containsAll(['views/404.lah', 'views/home.lah', 'views/post.lah']),
    );
    write('public/new.txt', 'new');
    expect(await messages.next('reload'), {'type': 'reload'});
    expect((await get('$url/new.txt')).body, 'new');

    // A new page is a new route; a deleted one is none any more.
    write(
      'views/about.lah',
      'function A() { return <h1>About</h1>; }\nexport default A;\n',
    );
    await messages.next('reload');
    expect((await get('$url/about')).body, contains('<h1>About</h1>'));
    File('${project.path}/views/about.lah').deleteSync();
    await messages.next('reload');
    expect((await get('$url/about')).status, 404);

    // Every broken file is reported, and disappears when it is fixed.
    final (index, post) = (read('views/home.lah'), read('views/post.lah'));
    write('views/home.lah', index.replaceFirst('</ul>', ''));
    var problems = (await messages.next('problems'))['problems']! as List;
    expect(problems, hasLength(1));
    write('views/post.lah', post.replaceFirst('{post.text}', "{'oops}"));
    problems = (await messages.next('problems'))['problems']! as List;
    expect(problems.map((p) => (p as Map)['file']), [
      'views/home.lah',
      'views/post.lah',
    ]);
    expect((problems.last as Map)['kind'], 'lexer');
    expect((problems.last as Map)['line'], 9);
    final broken = await get(url);
    expect(broken.status, 500);
    expect(broken.body, contains('id="lahg-problems"'));
    expect(broken.body, contains('views/home.lah:'));
    write('views/post.lah', post);
    expect((await messages.next('problems'))['problems'], hasLength(1));
    write('views/home.lah', index);
    expect((await messages.next('problems'))['problems'], isEmpty);
    await messages.next('reload');
    expect((await get(url)).status, 200);

    // Something wrong with the project itself does not stop the server.
    change('pubspec.yaml', '  port: 8080', '  port: lots');
    problems = (await messages.next('problems'))['problems']! as List;
    expect((problems.single as Map)['kind'], 'configuration');
    expect((await get(url)).status, 200);
    final lines = dev.lines.length;
    change('pubspec.yaml', '  port: lots', '  port: 8080');
    await dev.says('all problems are fixed', from: lines);

    await stop();
    expect(await messages.closed, isTrue);
  });

  test('Dart code', () async {
    project = await createProject('api');
    await start();
    expect((await get('$url/health')).body, '{"status":"ok"}');

    // Several saves while it compiles end with the last one.
    final first = dev.lines.length;
    for (final status in ['a', 'b', 'c']) {
      write(
        'lib/app.dart',
        read('lib/app.dart')
            .replaceFirst(RegExp("'status': '[^']*'"), "'status': '$status'"),
      );
      await Future<void>.delayed(const Duration(milliseconds: 700));
    }
    await dev.says('restarted', from: first);
    expect((await get('$url/health')).body, '{"status":"c"}');
    expect(
      dev.lines.skip(first).where((l) => l.contains('restarted')),
      hasLength(1),
    );

    // Code that does not compile leaves the last version running.
    final good = read('lib/items.dart');
    var from = dev.lines.length;
    write('lib/items.dart', good.replaceFirst('_items.values', '_item.values'));
    await dev.says('lib/items.dart:15:29', from: from);
    await dev.says('keeps running', from: from);
    expect((await get('$url/health')).body, '{"status":"c"}');

    // Code that compiles but fails to start is shown in its place, on the
    // same address.
    from = dev.lines.length;
    write('lib/items.dart', good);
    change('bin/server.dart', 'await create', "throw 'no key';\n  create");
    await dev.says('showing the problem at $url', from: from);
    final report = await get(url);
    expect(report.status, 500);
    expect(report.body, contains('no key'));
    expect(report.body, contains('bin/server.dart:4:3'));

    // And so is a program that ends by itself.
    from = dev.lines.length;
    change('bin/server.dart', "throw 'no key';\n  create", 'await create');
    await dev.says('restarted', from: from);
    expect((await get('$url/health')).status, 200);
    from = dev.lines.length;
    change(
      'lib/app.dart',
      "(_, _) => const JsonResult({'status': 'c'})",
      '(_, _) => exit(3)',
    );
    await dev.says('restarted', from: from);
    await get('$url/health').then<void>((_) {}, onError: (_) {});
    await dev.says('ended with exit code 3', from: from);
    from = dev.lines.length;
    change(
      'lib/app.dart',
      '(_, _) => exit(3)',
      "(_, _) => const JsonResult({'status': 'd'})",
    );
    await dev.says('restarted', from: from);
    expect((await get('$url/health')).body, '{"status":"d"}');
    await stop();
  });

  test('an application that is broken from the start', () async {
    project = await createProject('minimal');
    change('lib/app.dart', "publicDir: 'public'", "publicDir: 'public', x: 1");
    await start();
    final report = await get(url);
    expect(report.status, 500);
    expect(report.body, contains("No named parameter with the name"));
    expect(report.body, contains('lib/app.dart:'));
    change('lib/app.dart', ', x: 1', '');
    await dev.says('serving app at $url');
    expect((await get(url)).body, contains('<h1>app</h1>'));

    // A port in use is not something an edit would fix.
    final port = Uri.parse(url).port;
    final second = Command(project, ['dev', '--port', '$port']);
    expect(await second.exitCode, ExitCode.environment, reason: second.output);
    expect(second.output, contains('--port'));
    expect((await get(url)).status, 200);
    await stop();
  });
}

/// A browser's connection to the development server at [url].
Future<_Listener> _listen(String url) async => _Listener(
  await WebSocket.connect(
    '${url.replaceFirst('http', 'ws')}/_lahg/dev/socket',
    headers: {'origin': url},
  ),
);

class _Listener {
  _Listener(WebSocket socket) {
    closed = socket
        .forEach(
          (message) => _messages.add(
            jsonDecode(message as String) as Map<String, Object?>,
          ),
        )
        .then((_) => true);
  }

  final List<Map<String, Object?>> _messages = [];
  late final Future<bool> closed;

  /// Waits for the next message, which must be of this [type].
  Future<Map<String, Object?>> next(String type) async {
    final deadline = DateTime.now().add(const Duration(seconds: 20));
    while (true) {
      _messages.removeWhere((message) => message['type'] == 'hello');
      if (_messages.isNotEmpty) {
        final message = _messages.removeAt(0);
        expect(message['type'], type, reason: '$message');
        return message;
      }
      if (DateTime.now().isAfter(deadline)) fail('no "$type" message');
      await Future<void>.delayed(const Duration(milliseconds: 10));
    }
  }
}
