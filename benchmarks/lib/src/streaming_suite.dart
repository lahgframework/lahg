/// Pages that are sent before all of their data is there.
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

import 'fixtures.dart';
import 'measure.dart';

/// How long the slow part of the page takes.
const Duration _wait = Duration(milliseconds: 40);

/// Time to the first and to the last byte of the same page, once waiting for
/// all of its data and once streamed.
Future<List<Metric>> streamingSuite() => inTemporaryFolder((folder) async {
  writePages(folder);
  File('${folder.path}/views/streamed.lah').writeAsStringSync('''
function Streamed({ rows }) {
  return <div><h1>Rows</h1><Await value={rows}>{(all) => <ul>{all.map((row) => <li key={row.id}>{row.name}, {row.email}</li>)}</ul>}</Await></div>;
}

export default Streamed;
''');
  File('${folder.path}/views/waiting.lah').writeAsStringSync('''
function Waiting({ rows }) {
  return <div><h1>Rows</h1><ul>{rows.map((row) => <li key={row.id}>{row.name}, {row.email}</li>)}</ul></div>;
}

export default Waiting;
''');
  Future<Object?> slow() =>
      Future.delayed(_wait, () => pageData('dynamic')['rows']);
  final server = LahgServer(
    root: folder.path,
    views: 'views',
    port: 0,
    watchFiles: false,
    data: (page, params, query) async => page.contains('streamed')
        ? {'rows': Deferred(slow())}
        : {'rows': await slow()},
  );
  final http = await server.start();
  final client = HttpClient();
  try {
    final metrics = <Metric>[];
    for (final page in const ['waiting', 'streamed']) {
      final first = <double>[];
      final last = <double>[];
      for (var i = 0; i < 25; i++) {
        final watch = Stopwatch()..start();
        final request = await client.get('127.0.0.1', http.port, '/$page');
        final response = await request.close();
        double? started;
        await for (final _ in response) {
          started ??= watch.elapsedMicroseconds / 1000;
        }
        // The first ones warm up.
        if (i < 5) continue;
        first.add(started!);
        last.add(watch.elapsedMicroseconds / 1000);
      }
      metrics
        ..add(summarize('streaming.$page-first-byte', first, 'ms'))
        ..add(summarize('streaming.$page-complete', last, 'ms'));
    }
    return metrics;
  } finally {
    client.close(force: true);
    await server.stop(force: true);
  }
});
