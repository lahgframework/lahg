/// Compression, validators, caching, streaming pages, limits, health checks
/// and the log.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/host.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_server/src/delivery.dart';
import 'package:test/test.dart';

import 'http_support.dart';

/// A client that leaves bodies as they were sent.
Future<Reply> rawGet(
  TestServer server,
  String path, {
  Map<String, String> headers = const {},
  String method = 'GET',
  String? accept = 'gzip',
}) async {
  final client = HttpClient()..autoUncompress = false;
  try {
    final request = await client.openUrl(method, server.uri(path));
    request.followRedirects = false;
    if (accept == null) {
      request.headers.removeAll('accept-encoding');
    } else {
      request.headers.set('accept-encoding', accept);
    }
    headers.forEach(request.headers.set);
    final response = await request.close();
    final bytes = await response.expand((chunk) => chunk).toList();
    return Reply(response.statusCode, response.headers, bytes);
  } finally {
    client.close(force: true);
  }
}

/// [source] as a browser reads it: whatever can be decompressed at once.
Stream<List<int>> _unzipped(Stream<List<int>> source) async* {
  final filter = RawZLibFilter.inflateFilter(gzip: true);
  await for (final chunk in source) {
    filter.process(chunk, 0, chunk.length);
    var piece = filter.processed();
    while (piece != null) {
      yield piece;
      piece = filter.processed();
    }
  }
}

Future<void> _until(bool Function() condition) async {
  final clock = Stopwatch()..start();
  while (!condition()) {
    if (clock.elapsed > const Duration(seconds: 5)) fail('never happened');
    await Future<void>.delayed(const Duration(milliseconds: 5));
  }
}

Future<TestServer> start({
  Map<String, String> files = const {},
  Directory? root,
  void Function(Lahg lahg)? routes,
  ServerConfig config = const ServerConfig(),
  PageDataProvider? data,
  HealthChecks? health,
  bool watchFiles = true,
  FutureOr<void> Function()? onStop,
}) => TestServer.start(
  LahgServer(
    root: root ?? appWith({'views/.keep': '', ...files}),
    port: 0,
    views: 'views',
    publicDir: 'public',
    routes: routes,
    config: config,
    data: data,
    health: health,
    watchFiles: watchFiles,
    onStop: onStop,
  ),
);

void main() {
  test('a page does not name the folder of the server', () async {
    // Relative, with a segment like the `.` that applications start with.
    final parent = Directory('.dart_tool')..createSync();
    final folder = parent.createTempSync('lahg_root_');
    addTearDown(() => folder.deleteSync(recursive: true));
    write(folder, 'site.css', 'p { color: red; }');
    write(folder, 'views/index.lah', "import '../site.css';\n${page('hi')}");
    final server = await serve(
      root: Directory('./${folder.path.replaceAll(r'\', '/')}'),
    );
    final body = (await server.send('GET', '/')).body;
    expect(body, contains('/* site.css */'));
    expect(body, isNot(contains('lahg_root_')));
  });

  final long = List.generate(400, (i) => 'line $i of a text').join('\n');

  group('Accept-Encoding', () {
    test('is negotiated by quality', () async {
      final server = await start(
        routes: (lahg) => lahg.get('/', handler: (_, _) => TextResult(long)),
      );
      for (final (accept, zipped) in [
        ('gzip', true),
        ('GZip', true),
        ('x-gzip', true),
        ('br, gzip;q=0.5', true),
        ('*', true),
        ('*;q=0.1', true),
        ('gzip, identity', true),
        (null, false),
        ('br', false),
        ('identity', false),
        ('gzip;q=0', false),
        ('gzip; q=0.0, *', false),
        ('gzip;q=0.2, identity;q=0.8', false),
        ('gzip;q=x', false),
      ]) {
        final reply = await rawGet(server, '/', accept: accept);
        expect(
          reply['content-encoding'],
          zipped ? 'gzip' : null,
          reason: accept,
        );
        expect(reply['vary'], 'Accept-Encoding', reason: accept);
        expect(reply.headers.contentLength, reply.bytes.length);
        final bytes = zipped ? gzip.decode(reply.bytes) : reply.bytes;
        expect(utf8.decode(bytes), long);
      }
    });
  });

  group('compression', () {
    test('leaves out what it does not help or would break', () async {
      final server = await start(
        routes: (lahg) => lahg
          ..get('/small', handler: (_, _) => const TextResult('hi'))
          ..get(
            '/png',
            handler: (_, _) =>
                BytesResult(utf8.encode(long), mime: 'image/png'),
          )
          ..get(
            '/encoded',
            handler: (_, _) => BytesResult(
              gzip.encode(utf8.encode(long)),
              mime: 'text/plain',
              headers: const {'content-encoding': 'gzip'},
            ),
          )
          ..get(
            '/as-is',
            handler: (_, _) => TextResult(
              long,
              headers: const {'cache-control': 'no-transform'},
            ),
          ),
      );
      final small = await rawGet(server, '/small');
      expect((small['content-encoding'], small['vary']), (null, null));
      expect((await rawGet(server, '/png'))['content-encoding'], isNull);
      expect((await rawGet(server, '/as-is'))['content-encoding'], isNull);
      final encoded = await rawGet(server, '/encoded');
      expect(encoded.headers['content-encoding'], ['gzip']);
      expect(utf8.decode(gzip.decode(encoded.bytes)), long);
    });

    test('of a large body happens on the way', () async {
      final huge = long * 100;
      final server = await start(
        routes: (lahg) => lahg.get('/', handler: (_, _) => TextResult(huge)),
      );
      final reply = await rawGet(server, '/');
      expect(reply['content-encoding'], 'gzip');
      expect(reply.headers.chunkedTransferEncoding, isTrue);
      expect(utf8.decode(gzip.decode(reply.bytes)), huge);
      final head = await rawGet(server, '/', method: 'HEAD');
      expect((head['content-encoding'], head.bytes.length), ('gzip', 0));
    });

    test('of a stream keeps each piece readable at once', () async {
      final pieces = StreamController<List<int>>();
      final server = await start(
        routes: (lahg) => lahg
          ..get(
            '/',
            handler: (_, _) =>
                StreamResult(pieces.stream, mime: 'application/json'),
          )
          ..get(
            '/events',
            handler: (_, _) => StreamResult(
              Stream.value(utf8.encode(long)),
              mime: 'text/event-stream',
            ),
          ),
      );
      final events = await rawGet(server, '/events');
      expect(events['content-encoding'], isNull);

      final client = HttpClient()..autoUncompress = false;
      addTearDown(() => client.close(force: true));
      pieces.add(utf8.encode('[1,' * 4000));
      final response = await (await client.getUrl(server.uri('/'))).close();
      expect(response.headers.value('content-encoding'), 'gzip');
      final text = StreamIterator(_unzipped(response).transform(utf8.decoder));
      var seen = '';
      while (seen.length < 12000) {
        expect(await text.moveNext(), isTrue);
        seen += text.current;
      }
      pieces.add(utf8.encode('2]'));
      await pieces.close();
      while (await text.moveNext()) {
        seen += text.current;
      }
      expect(seen, '${'[1,' * 4000}2]');
    });

    test('can be turned off', () async {
      final server = await start(
        files: {'public/a.css': 'a { color: red } ' * 100},
        config: const ServerConfig(compression: false, etags: false),
        routes: (lahg) => lahg.get('/', handler: (_, _) => TextResult(long)),
      );
      final reply = await rawGet(server, '/');
      expect(
        (reply['content-encoding'], reply['vary'], reply['etag']),
        (null, null, null),
      );
      expect((await rawGet(server, '/a.css'))['content-encoding'], isNull);
    });

    test('of a static file is kept until the file changes', () async {
      final css = 'a { color: red }\n' * 200;
      final root = appWith({'views/.keep': '', 'public/a.css': css});
      final server = await start(root: root);
      final replies = await Future.wait([
        for (var i = 0; i < 8; i++) rawGet(server, '/a.css'),
      ]);
      for (final reply in replies) {
        expect(utf8.decode(gzip.decode(reply.bytes)), css);
        expect(reply.headers.contentLength, reply.bytes.length);
      }
      final plain = await rawGet(server, '/a.css', accept: null);
      expect(plain.body, css);
      expect(plain['etag'], isNot(replies.first['etag']));

      final file = write(root, 'public/a.css', 'b { color: blue }\n' * 200);
      file.setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      final changed = await rawGet(server, '/a.css');
      expect(utf8.decode(gzip.decode(changed.bytes)), startsWith('b {'));
      expect(changed['etag'], isNot(replies.first['etag']));
    });

    test('of static files uses bounded memory', () async {
      final cache = CompressedFiles(maxBytes: 100);
      var reads = 0;
      Future<List<int>> content(int seed) async {
        reads++;
        return List.generate(40, (i) => (i * 37 + seed * 91) % 251);
      }

      // Each takes about 60 bytes, so only one fits.
      await Future.wait([
        for (var i = 0; i < 5; i++) cache.of('a', '1', () => content(1)),
      ]);
      expect(reads, 1);
      await cache.of('b', '1', () => content(2));
      await cache.of('b', '1', () => content(2));
      expect(reads, 2);
      await cache.of('a', '1', () => content(1));
      expect(reads, 3);
      await expectLater(
        cache.of('c', '1', () async => throw StateError('gone')),
        throwsStateError,
      );
      expect(await cache.of('c', '1', () => content(3)), isNotEmpty);
    });
  });

  group('validators', () {
    test('answer 304 for the same content in the same encoding', () async {
      var text = long;
      final server = await start(
        files: {'views/index.lah': page('x' * 2000)},
        routes: (lahg) => lahg.get('/api', handler: (_, _) => TextResult(text)),
      );
      for (final path in ['/', '/api']) {
        final zipped = await rawGet(server, path);
        final plain = await rawGet(server, path, accept: null);
        expect(zipped['etag'], isNot(plain['etag']), reason: path);
        final same = await rawGet(
          server,
          path,
          headers: {'if-none-match': '"x", W/${zipped['etag']}'},
        );
        expect((same.status, same.bytes.length), (304, 0));
        expect(same['etag'], zipped['etag']);
        expect(same['vary'], 'Accept-Encoding');
        expect(same['content-encoding'], isNull);
        // The other encoding is another representation.
        final other = await rawGet(
          server,
          path,
          headers: {'if-none-match': plain['etag']!},
        );
        expect(other.status, 200);
      }
      final tag = (await rawGet(server, '/api'))['etag']!;
      text = '$long!';
      final changed = await rawGet(
        server,
        '/api',
        headers: {'if-none-match': tag},
      );
      expect(changed.status, 200);
      expect(utf8.decode(gzip.decode(changed.bytes)), text);
    });

    test('are left out where they could mislead', () async {
      final server = await start(
        routes: (lahg) => lahg
          ..get(
            '/cookie',
            handler: (request, _) {
              request.context.setCookie('a', 'b');
              return const TextResult('x');
            },
          )
          ..get(
            '/no-store',
            handler: (_, _) =>
                const TextResult('x', headers: {'cache-control': 'no-store'}),
          )
          ..get(
            '/teapot',
            handler: (_, _) => const TextResult('x', status: 418),
          )
          ..get(
            '/own',
            handler: (_, _) => const TextResult('x', headers: {'etag': '"v1"'}),
          )
          ..get('/plain', handler: (_, _) => const TextResult('x'))
          ..post('/', handler: (_, _) => const TextResult('x')),
      );
      for (final path in ['/cookie', '/no-store', '/teapot']) {
        expect((await server.get(path))['etag'], isNull, reason: path);
      }
      expect((await server.get('/own'))['etag'], '"v1"');
      expect((await server.send('POST', '/'))['etag'], isNull);
      expect((await server.get('/plain'))['etag'], isNotNull);
      final signedIn = await server.get('/plain', {
        'authorization': 'Bearer x',
      });
      expect(signedIn['etag'], isNull);
    });
  });

  group('cache policies', () {
    test('describe themselves', () {
      expect(
        const CachePolicy.public(
          maxAge: Duration(minutes: 1),
          sharedMaxAge: Duration(hours: 1),
          staleWhileRevalidate: Duration(seconds: 30),
          immutable: true,
        ).header,
        'public, max-age=60, s-maxage=3600, stale-while-revalidate=30, '
        'immutable',
      );
      expect(
        const CachePolicy.private(maxAge: Duration(minutes: 1)).header,
        'private, max-age=60',
      );
      expect(const CachePolicy.revalidate().header, 'private, no-cache');
      expect(const CachePolicy.noStore().header, 'no-store');
    });

    test('never make a personal answer public', () async {
      final sessions = SessionManager(
        store: MemorySessionStore(),
        secure: false,
      );
      const public = CachePolicy.public(maxAge: Duration(minutes: 1));
      final server = await start(
        routes: (lahg) => lahg
          ..useSessions(sessions)
          ..group('/c', middleware: [cache(public)], (routes) {
            routes
              ..get('/page', handler: (_, _) => const TextResult('x'))
              ..get(
                '/own',
                handler: (_, _) => const TextResult(
                  'x',
                  headers: {'cache-control': 'no-store'},
                ),
              )
              ..get('/fails', handler: (_, _) => throw ApiException.notFound())
              ..get(
                '/gone',
                handler: (_, _) => const TextResult('x', status: 404),
              )
              ..get(
                '/cookie',
                handler: (request, _) {
                  request.context.setCookie('a', 'b');
                  return const TextResult('x');
                },
              )
              ..get(
                '/start',
                handler: (request, _) async {
                  await request.context.session.set('a', 1);
                  return const TextResult('x');
                },
              )
              ..get(
                '/inner',
                middleware: [cache(const CachePolicy.noStore())],
                handler: (_, _) => const TextResult('x'),
              );
          }),
      );
      Future<String?> of(
        String path, [
        Map<String, String> h = const {},
      ]) async => (await server.get(path, h))['cache-control'];
      expect(await of('/c/page'), 'public, max-age=60');
      expect(await of('/c/own'), 'no-store');
      expect(await of('/c/inner'), 'no-store');
      expect(await of('/c/fails'), isNot(contains('public')));
      expect(await of('/c/gone'), isNull);
      expect(await of('/c/cookie'), 'private, no-cache');
      expect(
        await of('/c/page', {'authorization': 'Bearer x'}),
        'private, no-cache',
      );
      final started = await server.get('/c/start');
      expect(started['cache-control'], 'private, no-cache');
      final cookie = started['set-cookie']!.split(';').first;
      expect(await of('/c/page', {'cookie': cookie}), 'private, no-cache');
    });
  });

  group('streaming pages', () {
    const source = '''
function Post({ title, comments }) {
  return <main><title>{title}</title><h1>{title}</h1>
    <Await value={comments}>{(list) => <ul>{list.map((c) => <li>{c}</li>)}</ul>}</Await>
  </main>;
}
export default Post;
''';

    Future<(TestServer, Completer<List<String>>)> post({
      void Function(Lahg lahg)? routes,
      String view = source,
      ServerConfig config = const ServerConfig(),
    }) async {
      final comments = Completer<List<String>>();
      final server = await start(
        files: {'views/post.lah': view},
        config: config,
        routes: routes,
        data: (page, params, query) => {
          'title': 'Hello',
          'comments': Deferred(comments.future),
        },
      );
      return (server, comments);
    }

    test('send what is ready before the rest is', () async {
      for (final accept in ['gzip', 'identity']) {
        final (server, comments) = await post();
        final client = HttpClient()..autoUncompress = false;
        addTearDown(() => client.close(force: true));
        final request = await client.getUrl(server.uri('/post'));
        request.headers.set('accept-encoding', accept);
        final response = await request.close();
        expect(response.statusCode, 200);
        expect(response.headers.chunkedTransferEncoding, isTrue);
        expect(
          response.headers.value('content-encoding'),
          accept == 'gzip' ? 'gzip' : null,
        );
        final text = StreamIterator(
          (accept == 'gzip' ? _unzipped(response) : response.cast<List<int>>())
              .transform(utf8.decoder),
        );
        var html = '';
        while (!html.contains('<h1>Hello</h1>')) {
          expect(await text.moveNext(), isTrue);
          html += text.current;
        }
        expect(html, contains('<title>Hello</title>'));
        expect(html, isNot(contains('</html>')));
        comments.complete(['one', '<two>']);
        while (await text.moveNext()) {
          html += text.current;
        }
        expect(html, contains('<ul><li>one</li><li>&lt;two&gt;</li></ul>'));
        expect(html.trimRight(), endsWith('</html>'));
      }
    });

    test('are complete at once for HEAD', () async {
      final (server, comments) = await post();
      comments.complete(['one']);
      final head = await rawGet(server, '/post', method: 'HEAD', accept: null);
      expect(head.status, 200);
      expect(head.headers.contentLength, greaterThan(100));
    });

    test('break off when the rest fails', () async {
      final (server, comments) = await post();
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      final response = await (await client.getUrl(server.uri('/post'))).close();
      expect(response.statusCode, 200);
      final body = response.transform(utf8.decoder).join();
      comments.completeError(StateError('database password=hunter2'));
      await expectLater(body, throwsA(isA<HttpException>()));
      // The server is fine.
      expect((await server.get('/nothing')).status, 404);
    });

    test('that fail before anything is sent get an error page', () async {
      final server = await start(
        files: {
          'views/p.lah': 'function P({ v }) { return <p>{v.map((x) => x)}</p>; }\nexport default P;',
        },
        data: (_, _, _) => {
          'v': Deferred(Future.value([1])),
        },
      );
      final reply = await server.get('/p');
      expect((reply.status, reply.body), (500, 'Internal Server Error'));
    });

    test('get the runtime when only the rest is interactive', () async {
      const view = '''
function Counter({ n }) { const [c, setC] = useState(n); return <button onClick={() => setC(c + 1)}>{c}</button>; }
function P({ comments }) { return <main><p>x</p><Await value={comments}>{(l) => <Counter n={l.length} />}</Await></main>; }
export default P;
''';
      final comments = Completer<List<String>>();
      final server = await TestServer.start(
        LahgServer(
          root: appWith({'views/post.lah': view}),
          port: 0,
          views: 'views',
          clientRuntime: 'missing.js',
          data: (_, _, _) => {'comments': Deferred(comments.future)},
        ),
      );
      Timer(const Duration(milliseconds: 50), () => comments.complete(['a']));
      final html = (await server.get('/post')).body;
      expect(clientRuntimeTag.allMatches(html), hasLength(1));
      expect(html, contains('__lahg_hydration__'));
      expect(
        html.indexOf(clientRuntimeTag),
        greaterThan(html.indexOf('island-1')),
      );
    });

    test('stop when the client leaves', () async {
      final second = Completer<int>();
      var asked = 0;
      final done = Completer<void>();
      final server = await start(
        files: {
          'views/p.lah': '''
function P({ a, b, ask }) { return <div>{a}<Await value={b}>{(x) => <p>{ask()}</p>}</Await></div>; }
export default P;
''',
        },
        routes: (lahg) => lahg.use((request, next) async {
          request.context.onDone(done.complete);
          await next();
        }),
        data: (_, _, _) => {
          'a': Deferred(Future.value('x')),
          'b': Deferred(second.future),
          'ask': (List<Object?> _) => ++asked,
        },
      );
      final socket = await Socket.connect('127.0.0.1', server.port);
      socket.write('GET /p HTTP/1.1\r\nHost: x\r\n\r\n');
      await socket.first;
      socket.destroy();
      await Future<void>.delayed(const Duration(milliseconds: 100));
      second.complete(1);
      // Nothing hangs, and the request is over for the server too.
      await done.future.timeout(const Duration(seconds: 5));
      expect(server.server.activeRequests, lessThanOrEqualTo(1));
    });
  });

  group('limits', () {
    test('refuse requests beyond the maximum at once', () async {
      final gate = Completer<void>();
      final server = await start(
        config: const ServerConfig(
          maxConcurrentRequests: 2,
          healthChecks: true,
        ),
        routes: (lahg) => lahg.get(
          '/',
          handler: (_, _) async {
            await gate.future;
            return const TextResult('ok');
          },
        ),
      );
      final waiting = [server.get('/'), server.get('/')];
      await _until(() => server.server.activeRequests == 2);
      final refused = await server.get('/');
      expect((refused.status, refused['retry-after']), (503, '1'));
      // Being busy is not being dead.
      expect((await server.get('/health/live')).status, 200);
      gate.complete();
      expect(
        [for (final r in await Future.wait(waiting)) r.status],
        [200, 200],
      );
      expect((await server.get('/')).status, 200);
    });

    test('give up on a body that does not arrive', () async {
      final server = await start(
        config: const ServerConfig(bodyTimeout: Duration(milliseconds: 200)),
        routes: (lahg) => lahg.post(
          '/',
          handler: (request, _) async => TextResult(await request.text()),
        ),
      );
      final socket = await Socket.connect('127.0.0.1', server.port);
      addTearDown(socket.destroy);
      socket.write(
        'POST / HTTP/1.1\r\nHost: x\r\nContent-Length: 10\r\n\r\nabc',
      );
      final answer = await latin1.decoder
          .bind(socket)
          .join()
          .timeout(const Duration(seconds: 5));
      // dart:io hangs up rather than answer a request it has not read.
      expect(answer, anyOf(isEmpty, contains('408')));
      expect((await server.send('POST', '/', body: 'abc')).body, 'abc');
      await _until(() => server.server.activeRequests == 0);
    });

    test('end an answer that takes too long', () async {
      var cancelled = false;
      final server = await start(
        config: const ServerConfig(
          responseTimeout: Duration(milliseconds: 200),
        ),
        routes: (lahg) => lahg.get(
          '/',
          handler: (request, _) async {
            await request.context.cancelled;
            cancelled = true;
            return const TextResult('late');
          },
        ),
      );
      await expectLater(server.get('/'), throwsA(isA<IOException>()));
      // The client may notice a moment before the handler does.
      await _until(() => cancelled);
    });
  });

  group('health checks', () {
    test('are off unless asked for', () async {
      final server = await start();
      expect((await server.get('/health/live')).status, 404);
    });

    test('say whether the checks pass, and nothing else', () async {
      var up = true;
      var runs = 0;
      final server = await start(
        health: HealthChecks(
          livePath: '/up',
          checks: {
            'database at db.internal': (app) async {
              runs++;
              await Future<void>.delayed(const Duration(milliseconds: 20));
              return up ? true : throw StateError('no route to db.internal');
            },
          },
        ),
      );
      final ready = await server.get('/health/ready');
      expect((ready.status, ready.body), (200, '{"status":"ok"}'));
      expect(ready['cache-control'], 'no-store');
      expect(runs, 1);
      up = false;
      final replies = await Future.wait([
        for (var i = 0; i < 5; i++) server.get('/health/ready'),
      ]);
      for (final reply in replies) {
        expect((reply.status, reply.body), (503, '{"status":"unavailable"}'));
      }
      expect(runs, lessThan(6));
      expect((await server.get('/up')).status, 200);
      expect((await server.send('POST', '/up')).status, 404);
    });

    test('announce a stop before requests are refused', () async {
      final server = await start(
        config: const ServerConfig(
          healthChecks: true,
          drainDelay: Duration(milliseconds: 400),
        ),
        routes: (lahg) =>
            lahg.get('/', handler: (_, _) => const TextResult('ok')),
      );
      final stopping = server.server.stop();
      expect((await server.get('/health/ready')).status, 503);
      expect((await server.get('/health/live')).status, 200);
      expect((await server.get('/')).status, 200);
      await stopping;
      await expectLater(server.get('/'), throwsA(isA<SocketException>()));
    });
  });

  group('log', () {
    test('has one JSON object for each request', () async {
      final lines = <String>[];
      final lahg =
          Lahg(
              root: appWith({'index.html': 'hi'}),
              log: ServerLog(format: LogFormat.json, write: lines.add),
            )
            ..use(logRequests())
            ..get(
              '/fails',
              handler: (_, _) =>
                  throw StateError('cannot open postgres://me:pw@db/x\nline 2'),
            )
            ..post(
              '/login',
              handler: (request, _) async {
                await request.text();
                throw ApiException(
                  code: 'bad',
                  message: 'wrong password=hunter2',
                );
              },
            );
      final http = await HttpServer.bind('127.0.0.1', 0);
      addTearDown(() => http.close(force: true));
      http.listen(lahg.serve);
      final client = HttpClient();
      addTearDown(() => client.close(force: true));
      Future<void> send(String method, String path) async {
        final request = await client.openUrl(
          method,
          Uri.parse('http://127.0.0.1:${http.port}$path'),
        );
        request.headers.set('authorization', 'Bearer topsecret123');
        if (method == 'POST') request.write('user=a&password=hunter2');
        await (await request.close()).drain<void>();
      }

      await send('GET', '/?token=topsecret123');
      await send('GET', '/fails');
      await send('POST', '/login');
      await Future<void>.delayed(const Duration(milliseconds: 20));
      final entries = [
        for (final line in lines) jsonDecode(line) as Map<String, Object?>,
      ];
      expect(
        [
          for (final e in entries)
            '${e['level']} ${'${e['message']}'.split(RegExp(r'[:\[]')).first.trim()} '
                '${e['status']}',
        ],
        [
          'info request 200',
          'error Lahg error null',
          'error request 500',
          'warning Lahg API error null',
          'info request 400',
        ],
      );
      final first = entries.first;
      expect(first['method'], 'GET');
      expect(first['path'], '/');
      expect(first['requestId'], isA<String>());
      expect(first['durationMs'], isA<num>());
      expect(DateTime.parse(first['time']! as String).isUtc, isTrue);
      expect((entries[1]['error']! as Map)['type'], 'StateError');
      expect(entries[1]['requestId'], entries[2]['requestId']);
      final all = lines.join();
      for (final secret in ['topsecret', 'hunter2', 'me:pw']) {
        expect(all, isNot(contains(secret)));
      }
    });

    test('leaves out what is below its level', () {
      final lines = <String>[];
      ServerLog(level: LogLevel.error, write: lines.add)
        ..add(LogLevel.warning, 'a')
        ..add(LogLevel.error, 'b');
      ServerLog(level: LogLevel.off, write: lines.add).add(LogLevel.error, 'c');
      expect(lines, ['b']);
    });

    test('keeps what only looks like a secret', () {
      for (final text in [
        'Parse error: unexpected token: }',
        'The CSRF token is missing',
        'at C:/x/password_page.lah:3',
      ]) {
        expect(ServerLog.redact(text), text);
      }
      expect(
        ServerLog.redact('{"api_key": "abc", "n": 1} access_token=zz&x=1'),
        '{"api_key": "***", "n": 1} access_token=***&x=1',
      );
    });
  });

  group('configuration', () {
    test('of the environment wins over what the app says', () async {
      final host = _Host(
        const HostSettings(
          environment: {'LAHG_LOG_FORMAT': 'json', 'LAHG_MAX_REQUESTS': '7'},
        ),
      );
      final server = host.run(
        () => LahgServer(
          root: '.',
          shutdownTimeout: const Duration(seconds: 3),
          config: const ServerConfig(maxConcurrentRequests: 5, etags: false),
        ),
      );
      expect(server.config.maxConcurrentRequests, 7);
      expect(server.config.etags, isFalse);
      expect(server.shutdownTimeout, const Duration(seconds: 3));
      expect(server.lahg.log.isJson, isTrue);
    });
  });

  group('without watchFiles', () {
    test('files are read once, until invalidate()', () async {
      final root = appWith({
        'views/index.lah':
            "import './a.css';\nimport { word } from '../lib/w.jsx';\n"
            'function P() { return <p>{word}</p>; }\nexport default P;',
        'views/a.css': 'p { color: red }',
        'views/plain.html': '<html><head></head><body>one</body></html>',
        'lib/w.jsx': "export const word = 'one';",
        'public/s.txt': 'one',
      });
      final server = await start(root: root, watchFiles: false);
      Future<String> body(String path) async => (await server.get(path)).body;
      expect(await body('/'), allOf(contains('one'), contains('red')));
      expect(await body('/plain'), contains('one'));

      void later(String path, String text) => write(
        root,
        path,
        text,
      ).setLastModifiedSync(DateTime.now().add(const Duration(minutes: 1)));
      later('lib/w.jsx', "export const word = 'two';");
      later('views/a.css', 'p { color: blue }');
      later('views/plain.html', '<html><head></head><body>two</body></html>');
      later('public/new.txt', 'new');
      later(
        'views/b.lah',
        "function B() { return <p>b</p>; }\nexport default B;\nexport const route = '/bb';",
      );
      expect(await body('/'), allOf(contains('one'), contains('red')));
      expect(await body('/plain'), contains('one'));
      expect(await body('/new.txt'), 'new');
      expect((await server.get('/bb')).status, 404);

      server.server.lahg.invalidate();
      expect(await body('/'), allOf(contains('two'), contains('blue')));
      expect(await body('/plain'), contains('two'));
      expect((await server.get('/bb')).status, 200);
    });

    test('a file that is gone is not found', () async {
      final root = appWith({'views/index.lah': page('x'), 'public/a.txt': 'a'});
      final server = await start(root: root, watchFiles: false);
      expect((await server.get('/a.txt')).status, 200);
      File('${root.path}/public/a.txt').deleteSync();
      expect((await server.get('/a.txt')).status, 404);
    });
  });
}

class _Host extends LahgHost {
  _Host(this._settings);
  final HostSettings _settings;

  @override
  HostSettings settings() => _settings;
}
