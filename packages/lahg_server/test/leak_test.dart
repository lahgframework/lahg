/// What is over is let go of: requests however they end, stopped servers,
/// and the values that pages were rendered with.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

/// How many of [objects] are still in memory after enough garbage for the
/// collector to have looked at everything.
Future<int> _kept(List<WeakReference<Object>> objects) async {
  var kept = objects.length;
  for (var i = 0; i < 60 && kept > 0; i++) {
    final garbage = [for (var j = 0; j < 40; j++) List.filled(100000, j)];
    if (garbage.length != 40) break;
    await Future<void>.delayed(const Duration(milliseconds: 5));
    kept = objects.where((object) => object.target != null).length;
  }
  return kept;
}

Future<void> _until(bool Function() condition, String what) async {
  final deadline = DateTime.now().add(const Duration(seconds: 10));
  while (!condition()) {
    if (DateTime.now().isAfter(deadline)) fail('never happened: $what');
    await Future<void>.delayed(const Duration(milliseconds: 10));
  }
}

void main() {
  test('requests are let go of, however they end', () async {
    const rounds = 40;
    final contexts = <WeakReference<Object>>[];
    var closed = 0;
    final server = await serve(
      files: {
        'views/page.lah':
            'function Page({ query }) {\n'
            '  const [text, setText] = useState(query.q);\n'
            '  return <button className={css({ width: query.q })} '
            'onClick={() => setText("a")}>{text}</button>;\n'
            '}\nexport default Page;',
      },
      routes: (app) => app
        ..use((request, next) {
          contexts.add(WeakReference(request.context));
          return next();
        })
        ..useSessions(
          SessionManager(store: MemorySessionStore(), secure: false),
        )
        ..get('/fails', handler: (_, _) => throw StateError('on purpose'))
        ..post(
          '/upload',
          handler: (request, _) async => TextResult(await request.text()),
        )
        ..get(
          '/endless',
          handler: (request, _) {
            late final StreamController<List<int>> source;
            Timer? timer;
            source = StreamController(
              onListen: () => timer = Timer.periodic(
                const Duration(milliseconds: 2),
                (_) => source.add(utf8.encode('x' * 1000)),
              ),
              onCancel: () {
                timer?.cancel();
                closed++;
              },
            );
            return StreamResult(source.stream);
          },
        ),
    );

    Future<void> abandon(String request) async {
      final socket = await Socket.connect('127.0.0.1', server.port);
      unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
      final answered = Completer<void>();
      socket.listen(
        (_) => answered.isCompleted ? null : answered.complete(),
        onError: (Object _) {},
      );
      socket.write(request);
      await socket.flush();
      if (request.startsWith('GET')) await answered.future;
      socket.destroy();
    }

    for (var i = 0; i < rounds; i++) {
      await Future.wait([
        server.get('/page?q=${i}px'),
        server.get('/missing/$i'),
        server.get('/fails'),
        server.send('POST', '/upload', body: 'text $i'),
        abandon('GET /endless HTTP/1.1\r\nHost: x\r\n\r\n'),
        abandon(
          'POST /upload HTTP/1.1\r\nHost: x\r\nContent-Length: 999\r\n\r\n$i',
        ),
      ]);
    }
    await _until(() => server.server.activeRequests == 0, 'no active requests');
    expect(closed, rounds, reason: 'abandoned streams are cancelled');
    await _until(
      () => server.server.server!.connectionsInfo().total == 0,
      'no open connections',
    );
    expect(contexts, hasLength(greaterThanOrEqualTo(rounds * 5)));
    // The last few may still be held by a connection just closed.
    expect(await _kept(contexts), lessThanOrEqualTo(6));
    expect(
      server.server.lahg.css.render().length,
      lessThan(500),
      reason: 'styles made from requests do not pile up',
    );
  });

  test('a client that leaves while sending is no server error', () async {
    final lines = <String>[];
    final entered = Completer<void>();
    final app =
        Lahg(
          root: appWith({'index.lah': page('hi')}),
          log: ServerLog(write: lines.add),
        )..post(
          '/upload',
          handler: (request, _) async {
            entered.complete();
            return TextResult(await request.text());
          },
        );
    final http = await HttpServer.bind('127.0.0.1', 0);
    addTearDown(() => http.close(force: true));
    http.listen(app.serve);
    final socket = await Socket.connect('127.0.0.1', http.port);
    unawaited(socket.done.then<void>((_) {}, onError: (Object _) {}));
    socket.write(
      'POST /upload HTTP/1.1\r\nHost: x\r\nContent-Length: 999\r\n\r\nabc',
    );
    await entered.future;
    socket.destroy();
    await _until(() => lines.isNotEmpty, 'a line in the log');
    await Future<void>.delayed(const Duration(milliseconds: 50));
    expect(lines.single, contains('incomplete_body'));
  });

  test('stopped servers are let go of', () async {
    final servers = <WeakReference<Object>>[];
    final services = <WeakReference<Object>>[];
    var disposed = 0;
    final root = appWith({'views/index.lah': page('hi')});
    Future<void> once() async {
      final server = LahgServer(
        root: root,
        port: 0,
        views: 'views',
        log: false,
        routes: (app) => app
          ..provide<List<int>>(
            (_) => List.filled(1000, 0),
            dispose: (_) => disposed++,
          ),
      );
      servers.add(WeakReference(server));
      final http = await server.start();
      services.add(WeakReference(server.lahg.read<List<int>>()));
      final client = HttpClient();
      final request = await client.get('127.0.0.1', http.port, '/');
      expect(await utf8.decodeStream(await request.close()), contains('hi'));
      client.close();
      await server.stop();
    }

    for (var i = 0; i < 12; i++) {
      await once();
    }
    expect(disposed, 12);
    expect(await _kept(services), lessThanOrEqualTo(1));
    expect(await _kept(servers), lessThanOrEqualTo(1));
  });
}
