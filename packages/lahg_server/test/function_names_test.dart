/// A page that calls a server function there is not: the log says so when the
/// page is rendered, not only when somebody clicks.
library;

import 'dart:io';

import 'package:lahg_core/lahg_core.dart' show closestName;
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

/// What the log says about a page with [line], on a server with `tasks.list`
/// and `tasks.add`.
Future<List<String>> _logged(
  String line, {
  void Function(Lahg app)? routes,
}) async {
  final lines = <String>[];
  final app = Lahg(
    root: appWith({
      'tasks.lah':
          'function Page({ query }, cycle) {\n  $line\n'
          '  return <p>{a.status}</p>;\n}\nexport default Page;',
    }),
    log: ServerLog(write: lines.add),
  );
  app
    ..rpc('tasks.list', (_) => {})
    ..rpc('tasks.add', (_) => {});
  routes?.call(app);
  app.get('/tasks', file: 'tasks.lah');
  final http = await HttpServer.bind('127.0.0.1', 0);
  addTearDown(() => http.close(force: true));
  http.listen(app.serve);
  final reply = await TestServer.forClient(http.port).send('GET', '/tasks');
  expect(reply.status, 200, reason: reply.body);
  return lines.where((line) => line.contains('server function')).toList();
}

void main() {
  test('an unknown name is logged with its place and a suggestion', () async {
    expect(await _logged("const a = cycle.action('tasks.ad');"), [
      contains(
        'there is no server function "tasks.ad", did you mean "tasks.add"? '
        '(tasks.lah:2:26)',
      ),
    ]);
    expect(await _logged("const a = cycle.query('mail.send');"), [
      contains('there is no server function "mail.send" (tasks.lah:2:25)'),
    ]);
  });

  test('a known name is not', () async {
    expect(
      await _logged(
        "const a = cycle.action('tasks.add', { reload: ['tasks.list'] });",
      ),
      isEmpty,
    );
  });

  test('nor one that a route of the application answers', () async {
    const line = "const a = cycle.action('mail.send');";
    expect(
      await _logged(
        line,
        routes: (app) => app.post(
          '/_lahg/rpc/:name',
          handler: (_, _) => const JsonResult({}),
        ),
      ),
      isEmpty,
    );
    // A page or a GET route is no answer to a call.
    expect(
      await _logged(
        line,
        routes: (app) => app.get(
          '/_lahg/rpc/:name',
          handler: (_, _) => const JsonResult({}),
        ),
      ),
      hasLength(1),
    );
  });

  test('the closest name', () {
    const names = ['tasks.list', 'tasks.add', 'users.add'];
    expect(closestName('tasks.lst', names), 'tasks.list');
    expect(closestName('Tasks.Add', names), 'tasks.add');
    expect(closestName('task.add', names), 'tasks.add');
    expect(closestName('mail.send', names), null);
    expect(closestName('titel', const ['title']), 'title', reason: 'swapped');
    expect(closestName('tilet', const ['title']), null);
    expect(closestName('x', names), null);
    expect(closestName('tasks.add', const []), null);
  });
}
