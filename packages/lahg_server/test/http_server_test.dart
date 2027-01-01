/// The HTTP layer over real sockets: requests, responses, static files,
/// errors, rendering and the server lifecycle.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

String? _code(Reply reply) =>
    ((reply.json as Map)['error'] as Map)['code'] as String?;

void main() {
  test('a root outside the working directory is found', () async {
    // Next to the package rather than in the system's temporary directory,
    // which may be on another drive and then has no relative path.
    final here = Directory.current;
    final root = Directory('.dart_tool').createTempSync('lahg_root_');
    addTearDown(() => root.deleteSync(recursive: true));
    write(root, 'views/index.lah', page('found'));
    final name = here.uri.pathSegments.lastWhere((s) => s.isNotEmpty);
    final server = await serve(root: Directory('../$name/${root.path}'));
    expect((await server.get('/')).body, contains('found'));
  });

  test('a root written with "./" is found', () async {
    final root = Directory('.dart_tool').createTempSync('lahg_root_');
    addTearDown(() => root.deleteSync(recursive: true));
    write(root, 'views/index.lah', page('found'));
    final server = await serve(root: Directory('./${root.path}'));
    expect((await server.get('/')).body, contains('found'));
  });

  group('request body', () {
    late TestServer server;
    setUp(() async {
      server = await serve(
        maxBodyBytes: 64,
        routes: (lahg) => lahg
          ..post(
            '/body',
            handler: (request, params) async {
              final value = await request.context.body();
              return JsonResult({
                'type': switch (value) {
                  null => 'null',
                  String() => 'text',
                  List<int>() => 'bytes',
                  Map() => 'map',
                  _ => 'other',
                },
                'value': value,
              });
            },
          )
          ..post(
            '/form',
            handler: (request, params) async =>
                JsonResult(await request.form()),
          )
          ..post(
            '/large',
            handler: (request, params) async =>
                JsonResult((await request.bytes()).length),
            middleware: [
              (request, next) {
                request.maxBodyBytes = 1000;
                return next();
              },
            ],
          )
          ..post(
            '/stream',
            handler: (request, params) async {
              var size = 0;
              await for (final chunk in request.readStream(maxBytes: 200000)) {
                size += chunk.length;
              }
              await expectLater(request.text(), throwsStateError);
              return JsonResult(size);
            },
          ),
      );
    });

    Future<Reply> post(String path, String? type, Object body) =>
        server.send('POST', path, headers: {'content-type': ?type}, body: body);

    test('is decoded by content type', () async {
      expect((await post('/body', 'application/json', '{"a":1}')).json, {
        'type': 'map',
        'value': {'a': 1},
      });
      expect(
        (await post(
          '/body',
          'application/x-www-form-urlencoded',
          'a=1&b=x+y',
        )).json,
        {
          'type': 'map',
          'value': {'a': '1', 'b': 'x y'},
        },
      );
      expect((await post('/body', 'text/plain', 'hé')).json, {
        'type': 'text',
        'value': 'hé',
      });
      expect((await post('/body', 'application/octet-stream', [0, 255])).json, {
        'type': 'bytes',
        'value': [0, 255],
      });
      expect((await post('/body', 'application/json', '')).json, {
        'type': 'null',
        'value': null,
      });
      expect(
        (await post('/body', 'text/plain; charset=iso-8859-1', [0xe9])).json,
        {'type': 'text', 'value': 'é'},
      );
    });

    test('unsupported types and charsets answer 415', () async {
      final xml = await post('/body', 'application/xml', '<a/>');
      expect((xml.status, _code(xml)), (415, 'unsupported_media_type'));
      final charset = await post('/body', 'text/plain; charset=klingon', 'x');
      expect((charset.status, _code(charset)), (415, 'unsupported_charset'));
    });

    test('malformed bodies answer 400', () async {
      final json = await post('/body', 'application/json', '{"a":');
      expect((json.status, _code(json)), (400, 'invalid_json'));
      final form = await post(
        '/form',
        'application/x-www-form-urlencoded',
        'a=%zz',
      );
      expect((form.status, _code(form)), (400, 'invalid_form'));
    });

    test('the limit is configurable per server and per route', () async {
      final big = 'x' * 65;
      final refused = await post('/body', 'text/plain', big);
      expect((refused.status, _code(refused)), (413, 'payload_too_large'));
      expect((await post('/large', 'text/plain', big)).json, 65);
      final chunked = await server.send(
        'POST',
        '/body',
        headers: {'content-type': 'text/plain', 'transfer-encoding': 'chunked'},
        body: big,
      );
      expect(chunked.status, 413);
    });

    test('can be streamed, once, up to its limit', () async {
      expect((await post('/stream', null, 'y' * 150000)).json, 150000);
      expect((await post('/stream', null, 'y' * 200001)).status, 413);
    });
  });

  group('request target', () {
    test('query, repeated keys, malformed input', () async {
      final server = await serve(
        routes: (lahg) => lahg.get(
          '/q',
          handler: (request, params) => JsonResult([
            request.context.query,
            request.context.queryAll['t'],
          ]),
        ),
      );
      expect((await server.get('/q?t=a&t=b&s=x%20y')).json, [
        {'t': 'b', 's': 'x y'},
        ['a', 'b'],
      ]);
      expect(await server.raw('/q?x=%ff'), startsWith('HTTP/1.1 400'));
      expect(await server.raw('/%ff'), startsWith('HTTP/1.1 400'));
      expect(await server.raw('/q%00'), startsWith('HTTP/1.1 400'));
    });
  });

  group('responses', () {
    late TestServer server;
    setUp(() async {
      server = await serve(
        routes: (lahg) => lahg
          ..get('/html', handler: (r, p) => const HtmlResult('<p>é</p>'))
          ..get('/json', handler: (r, p) => const JsonResult({'a': 'é'}))
          ..get(
            '/text',
            handler: (r, p) => const TextResult(
              '€',
              mime: 'text/csv',
              status: 201,
              headers: {'X-Total': '1'},
            ),
          )
          ..get(
            '/bytes',
            handler: (r, p) =>
                const BytesResult([0, 1, 255], mime: 'image/png'),
          )
          ..get('/empty', handler: (r, p) => const EmptyResult())
          ..get(
            '/stream',
            handler: (r, p) => StreamResult(
              Stream.fromIterable([utf8.encode('a'), utf8.encode('b')]),
              mime: 'text/plain',
            ),
          )
          ..get(
            '/inject',
            handler: (r, p) =>
                const TextResult('x', headers: {'X-A': 'a\r\nSet-Cookie: b=c'}),
          )
          ..get('/unencodable', handler: (r, p) => JsonResult(Object())),
      );
    });

    test('type, length, status and headers', () async {
      final html = await server.get('/html');
      expect((html.mime, html.body), ('text/html', '<p>é</p>'));
      expect(html.headers.contentLength, 9);
      expect((await server.get('/json')).body, '{"a":"é"}');
      final text = await server.get('/text');
      expect((text.status, text.body, text['x-total']), (201, '€', '1'));
      expect(text['content-type'], 'text/csv; charset=utf-8');
      final bytes = await server.get('/bytes');
      expect(bytes.mime, 'image/png');
      expect(bytes.bytes, [0, 1, 255]);
      final empty = await server.get('/empty');
      expect((empty.status, empty.mime), (204, null));
      expect(empty.bytes, isEmpty);
      final stream = await server.get('/stream');
      expect((stream.body, stream['transfer-encoding']), ('ab', 'chunked'));
    });

    test('HEAD has the headers of GET and no body', () async {
      for (final path in ['/html', '/json', '/text', '/bytes']) {
        final get = await server.get(path);
        final head = await server.send('HEAD', path);
        expect(head.status, get.status);
        expect(head.headers.contentLength, get.headers.contentLength);
        expect(head['content-type'], get['content-type']);
        expect(head.bytes, isEmpty);
      }
      final raw = await server.raw('/stream', method: 'HEAD');
      expect(raw, endsWith('\r\n\r\n'));
    });

    test('a header value cannot add a header', () async {
      final reply = await server.get('/inject');
      expect((reply.status, reply['set-cookie']), (500, null));
    });

    test('a value JSON cannot encode is a clean 500', () async {
      expect((await server.get('/unencodable')).body, 'Internal Server Error');
    });

    test('a body that fails halfway never looks complete', () async {
      final server = await serve(
        routes: (lahg) => lahg
          ..get(
            '/stream',
            handler: (r, p) => StreamResult(() async* {
              yield utf8.encode('part');
              throw StateError('disk');
            }()),
          )
          ..get(
            '/write',
            handler: (request, params) {
              request.response.write('part');
              throw StateError('late');
            },
          ),
      );
      for (final path in ['/stream', '/write']) {
        final raw = await server.raw(path);
        // The terminating chunk is what says "complete". Only the body is
        // looked at: the last header may end with a zero, too.
        final body = raw.substring(raw.indexOf('\r\n\r\n') + 4);
        expect(body, isNot(contains('0\r\n\r\n')), reason: path);
        expect(raw, isNot(contains('Internal Server Error')), reason: path);
      }
      expect((await server.get('/missing')).status, 404); // still serving
    });
  });

  group('methods', () {
    late TestServer server;
    setUp(() async {
      server = await serve(
        files: {'views/index.lah': page('HOME'), 'public/a.css': 'a{}'},
        routes: (lahg) => lahg
          ..patch('/item', handler: (r, p) => const TextResult('patched'))
          ..route(
            '/dav',
            methods: {'PROPFIND'},
            handler: (r, p) => const TextResult('dav'),
          )
          ..options(
            '/custom',
            handler: (r, p) => const TextResult('custom options'),
          ),
      );
    });

    test('404 without a resource, 405 with one', () async {
      expect((await server.send('POST', '/nothing')).status, 404);
      for (final path in ['/', '/a.css']) {
        final reply = await server.send('POST', path);
        expect((reply.status, reply['allow']), (405, 'GET, HEAD'));
      }
      expect((await server.send('PATCH', '/item')).body, 'patched');
      expect((await server.get('/item'))['allow'], 'PATCH');
    });

    test('OPTIONS', () async {
      final item = await server.send('OPTIONS', '/item');
      expect((item.status, item['allow']), (204, 'OPTIONS, PATCH'));
      expect(
        (await server.send('OPTIONS', '/'))['allow'],
        'GET, HEAD, OPTIONS',
      );
      expect((await server.send('OPTIONS', '/nothing')).status, 404);
      expect((await server.send('OPTIONS', '/custom')).body, 'custom options');
      expect(await server.raw('*', method: 'OPTIONS'), contains('204'));
    });

    test('unknown methods answer 501 unless a route takes them', () async {
      expect((await server.send('BREW', '/')).status, 501);
      expect((await server.send('BREW', '/nothing')).status, 501);
      expect((await server.send('PROPFIND', '/dav')).body, 'dav');
    });
  });

  group('static files', () {
    test('MIME types', () {
      const types = {
        'html': 'text/html',
        'css': 'text/css',
        'js': 'text/javascript',
        'json': 'application/json',
        'png': 'image/png',
        'JPEG': 'image/jpeg',
        'svg': 'image/svg+xml',
        'webp': 'image/webp',
        'ico': 'image/x-icon',
        'woff': 'font/woff',
        'woff2': 'font/woff2',
        'txt': 'text/plain',
        'xyz': 'application/octet-stream',
      };
      types.forEach((extension, type) {
        expect(contentTypeFor('/a.b/x.$extension').mimeType, type);
      });
    });

    test('validators and 304', () async {
      final server = await serve(files: {'public/a.css': 'a{}'});
      final first = await server.get('/a.css');
      expect((first.status, first.mime, first.body), (200, 'text/css', 'a{}'));
      expect(first['cache-control'], 'no-cache');

      final etag = first['etag']!;
      final same = await server.get('/a.css', {'if-none-match': '"x", $etag'});
      expect((same.status, same['etag']), (304, etag));
      expect(same.bytes, isEmpty);
      expect(
        (await server.get('/a.css', {'if-none-match': '"x"'})).status,
        200,
      );
      final modified = first['last-modified']!;
      expect(
        (await server.get('/a.css', {'if-modified-since': modified})).status,
        304,
      );
      expect(
        (await server.get('/a.css', {
          'if-modified-since': modified,
          'if-none-match': '"x"',
        })).status,
        200,
      );

      write(server.server.lahg.root, 'public/a.css', 'a{color:red}');
      expect((await server.get('/a.css', {'if-none-match': etag})).status, 200);
    });

    test('large files arrive whole', () async {
      final root = appWith({'views/.keep': ''});
      final content = List.generate(1000003, (i) => i % 251);
      File('${root.path}/public/big.bin')
        ..parent.createSync()
        ..writeAsBytesSync(content);
      final server = await serve(root: root);
      final reply = await server.get('/big.bin');
      expect(reply.headers.contentLength, content.length);
      expect(reply.bytes, content);
    });

    // Every one of these files exists; none may be readable.
    final private = {
      'secret.txt': 'TOPSECRET',
      'data/app.db': 'TOPSECRET',
      'data/export.json': 'TOPSECRET',
      '.env': 'TOPSECRET',
      '_internal/keys.json': 'TOPSECRET',
      'views/_draft.lah':
          'function D() { return <p>TOPSECRET</p>; }\n'
          'export default D;',
      'views/data/report.lah': page('TOPSECRET'),
      'views/.hidden/x.lah': page('TOPSECRET'),
      'public/_wip.css': 'TOPSECRET',
      'public/data/x.json': 'TOPSECRET',
      'public/.npmrc': 'TOPSECRET',
      'views/old.html': '<p>TOPSECRET</p>',
      'views/old.jsx': '/* TOPSECRET */',
      'public/page.lah': '/* TOPSECRET */',
      'public/part.jsx': '/* TOPSECRET */',
      'public/whole.html': '<p>TOPSECRET</p>',
      'public/ok.css': 'fine',
    };
    const attacks = [
      '/../secret.txt', '/%2e%2e/secret.txt', '/..%2fsecret.txt', //
      r'/..\secret.txt', '/..%5csecret.txt', '/%2e%2e%5csecret.txt',
      '/%252e%252e/secret.txt', '/....//secret.txt', '/./../secret.txt',
      '/a/../../secret.txt', '/secret.txt%00.css', '/secret.txt',
      '/public/../secret.txt', '//secret.txt',
      '/../data/app.db', '/data/app.db', '/DATA/app.db', '/data%2fapp.db',
      '/data/export.json', '/Data/export.json', '/data./export.json',
      '/.env', '/%2eenv', '/_internal/keys.json', '/%5finternal/keys.json',
      '/_draft', '/_draft.lah', '/x/../_draft', '/data/report',
      '/data/report.lah', '/DATA/report', '/.hidden/x', '/views/_draft',
      '/views/data/report', '/_wip.css', '/%5fwip.css', '/data/x.json',
      '/.npmrc', '/page.lah', '/page.lah.', '/page.lah%20',
      r'/page.lah::$DATA', '/PAGE.LAH', '/old', '/old.html', '/old.jsx',
      '/part.jsx', '/PART.JSX', '/whole.html', '/whole', '/whole.html.',
    ];
    for (final publicDir in ['public', null]) {
      test('hostile paths (publicDir: $publicDir)', () async {
        final server = await serve(files: private, publicDir: publicDir);
        final leaked = <String>[];
        final replies = await Future.wait(attacks.map(server.raw));
        for (var i = 0; i < attacks.length; i++) {
          // Without a publicDir any .txt under the root is public by design.
          if (publicDir == null && attacks[i].contains('secret.txt')) continue;
          expect(
            replies[i],
            matches(RegExp(r'^HTTP/1\.1 (400|404) ')),
            reason: attacks[i],
          );
          if (replies[i].contains('TOPSECRET')) leaked.add(attacks[i]);
        }
        expect(leaked, isEmpty);
        expect(server.server.lahg.pages, isEmpty);
      });
    }

    test('links cannot reach outside or into private files', () async {
      final outside = appWith({
        'x.css': 'TOPSECRET',
        'p.lah': page('TOPSECRET'),
      });
      final root = appWith({
        'views/real.lah': page('REAL'),
        'data/db.css': 'TOPSECRET',
        'public/real.css': 'fine',
      });
      void link(String name, String target) =>
          Link('${root.path}/$name').createSync(target);
      try {
        link('public/out.css', '${outside.path}/x.css');
        link('public/outdir', outside.path);
        link('public/db.css', '${root.path}/data/db.css');
        link('views/out.lah', '${outside.path}/p.lah');
        link('views/loop', '${root.path}/views');
        link('public/alias.css', '${root.path}/public/real.css');
      } on FileSystemException {
        markTestSkipped('this account may not create symbolic links');
        return;
      }
      for (final publicDir in ['public', null]) {
        final server = await serve(root: root, publicDir: publicDir);
        final prefix = publicDir == null ? '/public' : '';
        for (final path in ['/out.css', '/outdir/x.css', '/db.css']) {
          expect((await server.get('$prefix$path')).status, 404, reason: path);
        }
        expect((await server.get('/out')).status, 404);
        expect((await server.get('$prefix/alias.css')).body, 'fine');
        expect(server.server.lahg.pages, contains('/real'));
        expect(server.server.lahg.pages, isNot(contains('/out')));
      }
    });
  });

  group('errors', () {
    void routes(Lahg lahg) => lahg
      ..get('/boom', handler: (r, p) => throw StateError('at C:\\secret\\x'))
      ..get(
        '/busy',
        handler: (r, p) =>
            throw ApiException(status: 503, code: 'busy', message: 'try again'),
      )
      ..get(
        '/denied',
        handler: (r, p) =>
            throw ApiException(status: 403, code: 'denied', message: 'no'),
      );

    test('reveal nothing by default', () async {
      final server = await serve(
        routes: routes,
        files: {'views/broken.lah': 'function ('},
        clientRuntime: '/very/private/lahg.js',
      );
      final boom = await server.get('/boom');
      expect((boom.status, boom.body), (500, 'Internal Server Error'));
      final broken = await server.get('/broken');
      expect((broken.status, broken.body), (500, 'Internal Server Error'));
      final runtime = await server.get(clientRuntimeUrl);
      expect(runtime.status, 404);
      expect(runtime.body, isNot(contains('private')));
      expect(_code(await server.get('/busy')), 'busy');
      expect((await server.get('/busy')).status, 503);
      expect((await server.get('/denied')).status, 403);
    });

    test('what page data does not find', () async {
      const files = {
        'views/item.lah':
            "export const route = '/item/:id';\n"
            'export default ({ name }) => <h1>{name}</h1>;',
      };
      Map<String, Object?> data(
        String page,
        Map<String, String> params,
        Map<String, String> query,
      ) => switch (params['id']) {
        null || 'tea' => {'name': 'Tea', 'shop': 'Voltra'},
        'gone' => throw NotFoundException('gone'),
        'mine' => throw ApiException.forbidden(),
        _ => throw ApiException.notFound('no such item'),
      };

      final server = await serve(
        files: {
          ...files,
          'views/404.lah':
              'export default ({ shop }) => <h1>Lost in {shop}</h1>;',
        },
        data: data,
        routes: (lahg) => lahg.get(
          '/api-like',
          handler: (r, p) => throw ApiException.notFound('no such row'),
        ),
      );
      expect((await server.get('/item/tea')).body, contains('<h1>Tea</h1>'));
      for (final path in ['/item/x', '/item/gone', '/nowhere']) {
        final page = await server.get(path, {'accept': 'text/html'});
        expect(page.status, 404, reason: path);
        expect(page.body, contains('Lost in Voltra'), reason: path);
      }
      // Who asks for JSON gets it, with what was wrong.
      final json = await server.get('/item/x', {'accept': 'application/json'});
      expect((json.status, _code(json)), (404, 'not_found'));
      expect(json.body, contains('no such item'));
      // Other failures, and those of routes, are what they were.
      expect(_code(await server.get('/item/mine')), 'permission_denied');
      expect(_code(await server.get('/api-like')), 'not_found');

      // The data may be what does not work.
      final failing = await serve(
        files: {
          ...files,
          'views/404.lah':
              'export default ({ shop }) => <h1>Lost {shop}!</h1>;',
          'views/500.lah':
              'export default ({ shop }) => <h1>Sorry {shop}!</h1>;',
        },
        data: (page, params, query) => throw StateError('no database'),
      );
      expect((await failing.get('/nothing')).body, contains('<h1>Lost !</h1>'));
      final sorry = await failing.get('/item/tea');
      expect(sorry.status, 500);
      expect(sorry.body, contains('<h1>Sorry !</h1>'));

      final plain = await serve(files: files, data: data);
      final missing = await plain.get('/item/x');
      expect((missing.status, missing.body), (404, 'Not Found'));
    });

    test('custom 404 and 500 pages', () async {
      final server = await serve(
        routes: routes,
        files: {'views/404.lah': page('LOST'), 'views/500.lah': page('SORRY')},
      );
      final lost = await server.get('/nothing');
      expect((lost.status, lost.mime), (404, 'text/html'));
      expect(lost.body, contains('LOST'));
      final boom = await server.get('/boom');
      expect((boom.status, boom.mime), (500, 'text/html'));
      expect(boom.body, allOf(contains('SORRY'), isNot(contains('secret'))));
      expect((await server.get('/500')).status, 404);
      expect(server.server.lahg.pages, isEmpty);
    });

    test('error pages that fail do not recurse', () async {
      const broken = 'function P() { throw "again"; }\nexport default P;';
      final server = await serve(
        routes: routes,
        files: {'views/404.lah': broken, 'views/500.lah': broken},
      );
      final lost = await server.get('/nothing');
      expect((lost.status, lost.body), (404, 'Not Found'));
      final boom = await server.get('/boom');
      expect((boom.status, boom.body), (500, 'Internal Server Error'));
    });

    test('onError: first answer wins, a failing one falls back', () async {
      final asked = <String>[];
      final server = await serve(
        routes: (lahg) {
          routes(lahg);
          lahg
            ..onError((request, error, stackTrace) {
              asked.add('first');
              return null;
            })
            ..onError((request, error, stackTrace) {
              if (error is NotFoundException) throw StateError('handler bug');
              return error is StateError
                  ? const TextResult('teapot', status: 418)
                  : null;
            });
        },
      );
      final boom = await server.get('/boom');
      expect((boom.status, boom.body), (418, 'teapot'));
      expect((await server.get('/nothing')).status, 404);
      expect((await server.get('/busy')).status, 503);
      expect(asked, hasLength(3));
    });
  });

  test('rendering: CSS, hydration, runtime, props and status', () async {
    final root = appWith({
      'build/lahg.js': '/* runtime */',
      'views/style.css': '.big { font-size: 9px; }',
      'views/counter.lah': '''
import './style.css';
function Counter({ params, query, start }) {
  const [n, setN] = useState(start);
  return <button class="big" onClick={() => setN(n + 1)}>{params.id}:{query.q}:{n}</button>;
}
export default Counter;
export const route = '/counter/:id';
''',
      'views/plain.lah': page('PLAIN'),
    });
    final live = await serve(
      root: root,
      clientRuntime: '${root.path}/build/lahg.js',
      data: (page, params, query) async => {'start': 41, 'params': 'shadowed'},
    );
    final reply = await live.get('/counter/7?q=hi');
    expect((reply.status, reply.mime), (200, 'text/html'));
    expect(reply.body, contains('font-size: 9px'));
    expect(reply.body, contains(clientRuntimeTag));
    expect(reply.body, contains('data-lahg-'));
    expect(reply.body, contains('data-lahg-state='));
    expect(reply.body.replaceAll(RegExp('<[^>]*>'), ''), contains('7:hi:41'));

    final head = await live.send('HEAD', '/counter/7?q=hi');
    expect(head.headers.contentLength, reply.bytes.length);
    expect((await live.get('/plain')).body, isNot(contains('<script')));

    final script = await live.get(clientRuntimeUrl);
    expect((script.status, script.body), (200, '/* runtime */'));
    final cached = await live.get(clientRuntimeUrl, {
      'if-none-match': script['etag']!,
    });
    expect(cached.status, 304);
  });

  group('lifecycle', () {
    /// A server whose `/slow` waits for [gate]; [entered] says it got there.
    ({LahgServer server, Completer<void> entered, Completer<void> gate}) slow({
      FutureOr<void> Function()? onStop,
    }) {
      final entered = Completer<void>();
      final gate = Completer<void>();
      final server = LahgServer(
        root: appWith({'views/.keep': ''}),
        port: 0,
        views: 'views',
        onStop: onStop,
        routes: (lahg) => lahg.get(
          '/slow',
          handler: (request, params) async {
            entered.complete();
            await gate.future;
            return const TextResult('finished');
          },
        ),
      );
      return (server: server, entered: entered, gate: gate);
    }

    test('stop waits for active requests, then runs onStop', () async {
      final events = <String>[];
      final app = slow(onStop: () => events.add('onStop'));
      final client = await TestServer.start(app.server);
      final reply = client.get('/slow').then((reply) {
        events.add(reply.body);
      });
      await app.entered.future;
      expect(app.server.activeRequests, 1);

      final stopped = app.server.stop().then((_) => events.add('stopped'));
      expect(app.server.lifecycle.state, LifecycleState.stopping);
      await expectLater(client.get('/slow'), throwsA(isA<SocketException>()));
      expect(events, isEmpty); // still waiting for the first request

      app.gate.complete();
      await Future.wait([reply, stopped]);
      expect(events.indexOf('onStop'), lessThan(events.indexOf('stopped')));
      expect(events, contains('finished'));
      expect(app.server.lifecycle.state, LifecycleState.stopped);
      expect(app.server.activeRequests, 0);
    });

    test('the timeout, or a later force, cuts requests off', () async {
      for (final force in [false, true]) {
        final app = slow();
        final client = await TestServer.start(app.server);
        final reply = expectLater(
          client.get('/slow'),
          throwsA(isA<HttpException>()),
        );
        await app.entered.future;
        final graceful = app.server.stop(
          timeout: force
              ? const Duration(hours: 1)
              : const Duration(milliseconds: 20),
        );
        if (force) await app.server.stop(force: true);
        await graceful;
        await reply;
        expect(app.server.lifecycle.state, LifecycleState.stopped);
        app.gate.complete(); // the late answer goes nowhere, quietly
        await pumpEventQueue();
      }
    });

    test('stop during start stops the server that comes up', () async {
      final app = slow();
      final starting = app.server.start();
      await app.server.stop();
      await starting;
      expect(app.server.isRunning, isFalse);
      expect(app.server.lifecycle.state, LifecycleState.stopped);
    });

    test('a taken port is reported and can be retried', () async {
      final blocker = await ServerSocket.bind('127.0.0.1', 0);
      final server = LahgServer(
        root: appWith({'views/.keep': ''}),
        port: blocker.port,
      );
      await expectLater(server.start(), throwsA(isA<SocketException>()));
      expect(server.lifecycle.state, LifecycleState.failed);
      await blocker.close();
      await server.start();
      expect(server.isRunning, isTrue);
      await server.stop();
    });

    test('a client that leaves early does not bring the server down', () async {
      final app = slow();
      final client = await TestServer.start(app.server);
      final socket = await Socket.connect('127.0.0.1', client.port);
      socket.write('GET /slow HTTP/1.1\r\nHost: x\r\n\r\n');
      await app.entered.future;
      socket.destroy();
      app.gate.complete();
      expect((await client.get('/nothing')).status, 404);
    });
  });
}
