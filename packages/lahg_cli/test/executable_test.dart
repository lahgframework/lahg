/// The program itself: exit codes, streams and the editor's connection.
@Timeout(Duration(minutes: 2))
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  final script = File('bin/lahg.dart').absolute.path;

  test('ends with the exit code, errors on stderr', () async {
    final folder = temporaryFolder();
    final results = await Future.wait([
      for (final arguments in [
        ['--version'],
        ['nonsense'],
        ['build'],
      ])
        Process.run(Platform.resolvedExecutable, [
          'run',
          script,
          ...arguments,
        ], workingDirectory: folder.path),
    ]);
    expect(results.map((result) => result.exitCode), [0, 2, 3]);
    final dart = Platform.version.split(' ').first;
    expect(results[0].stdout.trim(), 'lahg $lahgCliVersion (Dart $dart)');
    expect(results[2].stdout, isEmpty);
    expect(results[2].stderr, contains('no lahg project'));
  });

  test('serves an editor', () async {
    final server = await Process.start(Platform.resolvedExecutable, [
      'run', script, 'language-server', '--stdio', //
    ]);
    addTearDown(server.kill);
    void send(Object message) {
      final body = utf8.encode(jsonEncode(message));
      server.stdin
        ..write('Content-Length: ${body.length}\r\n\r\n')
        ..add(body);
    }

    send({
      'jsonrpc': '2.0',
      'id': 1,
      'method': 'initialize',
      'params': {'rootUri': null, 'capabilities': <String, Object?>{}},
    });
    send({'jsonrpc': '2.0', 'method': 'initialized', 'params': {}});
    send({'jsonrpc': '2.0', 'id': 2, 'method': 'shutdown'});
    send({'jsonrpc': '2.0', 'method': 'exit'});
    final output = await utf8.decodeStream(server.stdout);
    expect(output, startsWith('Content-Length: '));
    expect(output, contains('"definitionProvider":true'));
    expect(output, contains('"version":"$lahgCliVersion"'));
    expect(await server.exitCode, 0);
  });
}
