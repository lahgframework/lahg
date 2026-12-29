/// A page that opens an address with `cycle.navigator` where nothing answers:
/// the log says so when the page is rendered.
library;

import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

void main() {
  /// What the log says about a page that opens [address].
  Future<List<String>> logged(String address, [String values = '']) async {
    final lines = <String>[];
    final app = Lahg(
      root: appWith({
        'views/index.lah':
            'function Page(props, cycle) {\n'
            '  return <button onClick={() =>\n'
            "    cycle.navigator.to('$address'$values)}>a</button>;\n"
            '}\nexport default Page;',
        'views/about.lah':
            'function About() { return <p>a</p>; }\nexport default About;',
        'views/task.lah':
            "export const route = '/tasks/:id';\n"
            'function Task() { return <p>a</p>; }\nexport default Task;',
        'public/terms.pdf': 'x',
      }),
      views: 'views',
      publicDir: 'public',
      log: ServerLog(write: lines.add),
    );
    app
      ..get('/feed', handler: (_, _) => const JsonResult({}))
      ..post('/save', handler: (_, _) => const JsonResult({}));
    final http = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => http.close(force: true));
    http.listen(app.serve);
    final reply = await TestServer.forClient(http.port).send('GET', '/');
    expect(reply.status, 200, reason: reply.body);
    return lines.where((line) => line.contains('there is no')).toList();
  }

  test('an address where nothing answers', () async {
    expect(await logged('/abot'), [
      contains(
        'there is no page "/abot", did you mean "/about"? '
        '(views/index.lah:3:24)',
      ),
    ]);
    expect(await logged('/task/:id', ', { id: 1 }'), [
      contains('there is no page "/task/:id", did you mean "/tasks/:id"?'),
    ]);
    expect(await logged('/tasks/a/b'), [contains('no page "/tasks/a/b" (')]);
    // Only what a browser can open counts.
    expect(await logged('/save'), [contains('no page "/save"')]);
  });

  test('pages, routes, places and files are known', () async {
    for (final address in [
      '/',
      '/about',
      '/about?from=home#top',
      '/tasks/7',
      '/feed',
      '/terms.pdf',
    ]) {
      expect(await logged(address), isEmpty, reason: address);
    }
    expect(await logged('/tasks/:task', ', { task: 1 }'), isEmpty);
  });
}
