/// The development endpoints carry source code: who may use them.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/src/development/dev_channel.dart';
import 'package:lahg_cli/src/diagnostics/problem.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late DevChannel channel;
  late HttpServer server;
  late String address;

  setUp(() async {
    final folder = temporaryFolder();
    writeFiles(folder, {'client.js': 'client();'});
    channel = DevChannel(
      client: '${folder.path}/client.js',
      boot: 'b1',
      hosts: {'my-machine'},
    );
    server = await HttpServer.bind('127.0.0.1', 0);
    address = '127.0.0.1:${server.port}';
    server.listen((request) async {
      if (await channel.handle(request)) return;
      request.response.statusCode = 404;
      await request.response.close();
    });
  });
  tearDown(() async {
    await channel.close();
    await server.close(force: true);
  });

  Future<WebSocket> connect({String? origin, String? host}) =>
      WebSocket.connect(
        'ws://$address${DevChannel.socketUrl}',
        headers: {'origin': ?origin, 'host': ?host},
      );

  test('serves the client to pages of this server only', () async {
    const url = DevChannel.clientUrl;
    final fine = await get('http://$address$url');
    expect(fine.status, 200);
    expect(fine.body, 'client();');
    expect(fine.headers.value('cache-control'), 'no-store');
    for (final (host, status) in [
      ('localhost:${server.port}', 200),
      ('app.localhost:${server.port}', 200),
      ('my-machine:${server.port}', 200),
      ('evil.example:${server.port}', 403),
      ('localhost.evil.example', 403),
    ]) {
      final answer = await get('http://$address$url', headers: {'host': host});
      expect(answer.status, status, reason: host);
    }
    expect((await get('http://$address/other')).status, 404);
  });

  test('refuses connections from other sites', () async {
    for (final (origin, host) in [
      ('http://evil.example', null),
      ('http://127.0.0.1:1', null),
      ('null', null),
      (null, null),
      ('http://evil.example', 'evil.example'),
    ]) {
      await expectLater(
        connect(origin: origin, host: host),
        throwsA(isA<WebSocketException>()),
        reason: '$origin $host',
      );
    }
    expect(channel.connections, 0);
    expect(
      (await get('http://$address${DevChannel.socketUrl}')).status,
      anyOf(403, 426),
    );
  });

  test('tells pages what happens', () async {
    final socket = await connect(origin: 'http://$address');
    final messages = _Messages(socket);
    expect(await messages.next, {
      'type': 'hello',
      'boot': 'b1',
      'problems': [],
    });
    const problem = Problem(kind: ProblemKind.parser, message: 'm');
    channel.report(const [problem]);
    expect(await messages.next, {
      'type': 'problems',
      'problems': [problem.toJson()],
    });
    channel
      ..reload(['views/index.lah'])
      ..reload()
      ..restyle();
    expect(await messages.next, {
      'type': 'reload',
      'pages': ['views/index.lah'],
    });
    expect(await messages.next, {'type': 'reload'});
    expect(await messages.next, {'type': 'css'});

    // Someone who comes later learns what is wrong at once.
    final late = await connect(origin: 'http://$address');
    expect(await _Messages(late).next, containsPair('problems', hasLength(1)));
    expect(channel.connections, 2);
    await late.close();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(channel.connections, 1);
    await channel.close();
    await Future<void>.delayed(const Duration(milliseconds: 100));
    expect(socket.closeCode, WebSocketStatus.goingAway);
  });

  test('is added to documents, escaped', () {
    final document = channel.inject('<html><head></head><body></body></html>', [
      'views/"x".lah',
    ]);
    expect(document, contains('data-boot="b1"'));
    expect(document, isNot(contains('/"x"')));
    expect(document.indexOf('<script'), lessThan(document.indexOf('</head>')));
    expect(channel.inject('plain', const []), startsWith('<script'));
  });
}

/// The messages of a socket, one at a time.
class _Messages {
  _Messages(WebSocket socket) : _messages = socket.asBroadcastStream() {
    _messages.listen((message) => _waiting.add(jsonDecode(message as String)));
  }

  final Stream<Object?> _messages;
  final List<Object?> _waiting = [];

  Future<Object?> get next async {
    final deadline = DateTime.now().add(const Duration(seconds: 10));
    while (_waiting.isEmpty) {
      if (DateTime.now().isAfter(deadline)) fail('no message');
      await Future<void>.delayed(const Duration(milliseconds: 5));
    }
    return _waiting.removeAt(0);
  }
}
