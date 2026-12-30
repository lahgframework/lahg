/// Routing: matching, priority, groups, redirects, conflicts, middleware.
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

Lahg _lahg() => Lahg(root: appWith({'views/.keep': ''}), views: 'views');

RouteHandler _text(String text) =>
    (request, params) => TextResult(text);

Matcher _refuses(String message) => throwsA(
  isA<LahgException>().having((e) => e.message, 'message', contains(message)),
);

void main() {
  group('matching', () {
    Map<String, String>? match(String pattern, String path) {
      final table = _lahg().routes..get(pattern, handler: _text(''));
      return table.resolve(path, 'GET').match?.params;
    }

    test('compares whole segments', () {
      expect(match('/users/:id', '/users/7'), {'id': '7'});
      expect(match('/users/:id', '/users'), isNull);
      expect(match('/users/:id', '/users/7/edit'), isNull);
      expect(match('/users/:id', '/users-old/7'), isNull);
      expect(match('/files/*rest', '/files/a/b.txt'), {'rest': 'a/b.txt'});
      expect(match('users', '/users'), isEmpty);
      expect(match('/users/', '/users'), isEmpty);
    });

    test('static beats :param beats *rest, whatever the order', () {
      final table = _lahg().routes
        ..get('/a/*rest', handler: _text('rest'))
        ..get('/a/:id', handler: _text('param'))
        ..get('/a/new', handler: _text('static'))
        ..get('/a', handler: _text('exact'));
      String? pattern(String path) =>
          table.resolve(path, 'GET').match?.route.pattern;
      expect(pattern('/a/new'), '/a/new');
      expect(pattern('/a/7'), '/a/:id');
      expect(pattern('/a/7/x'), '/a/*rest');
      expect(pattern('/a'), '/a');
    });

    test('params arrive decoded; an encoded slash still separates', () async {
      final server = await serve(
        routes: (lahg) => lahg.get(
          '/u/:name',
          handler: (request, params) => TextResult(params['name']!),
        ),
      );
      expect((await server.get('/u/caf%C3%A9%20x')).body, 'café x');
      expect((await server.get('/u/a%2Fb')).status, 404);
    });
  });

  group('invalid patterns', () {
    final cases = {
      '/a//b': 'empty segment',
      '/a/../b': 'never matches',
      '/*rest/x': 'last segment',
      '/:id/:id': 'appears twice',
      '/:my-id': 'not a valid parameter',
      '/:': 'not a valid parameter',
      '/a?x=1': 'contains',
      r'/a\b': 'contains',
      '/caf%C3%A9': 'decoded',
    };
    cases.forEach((pattern, message) {
      test(pattern, () {
        expect(
          () => _lahg().get(pattern, handler: _text('')),
          _refuses(message),
        );
      });
    });
  });

  group('conflicts', () {
    test('same pattern and method', () {
      final lahg = _lahg()..get('/x', handler: _text(''));
      expect(() => lahg.get('/x/', handler: _text('')), _refuses('duplicate'));
      lahg.post('/x', handler: _text('')); // another method is fine
    });

    test('patterns differing only in parameter names', () {
      final lahg = _lahg()..get('/users/:id', handler: _text(''));
      expect(
        () => lahg.get('/users/:name', handler: _text('')),
        _refuses('ambiguous routes "/users/:id" and "/users/:name"'),
      );
      lahg.get('/users/new', handler: _text('')); // more specific
      lahg.delete('/users/:name', handler: _text('')); // other method
    });

    test('between and inside groups', () {
      final lahg = _lahg()..get('/api/x', handler: _text(''));
      expect(
        () => lahg.group('/api', (api) => api.get('/x', handler: _text(''))),
        _refuses('duplicate route "/api/x"'),
      );
    });

    test('between declared routes name both files, at start', () async {
      final server = LahgServer(
        root: appWith({
          'views/a.lah': page('A', "export const route = '/p/:x';"),
          'views/b.lah': page('B', "export const route = '/p/:y';"),
        }),
        port: 0,
        views: 'views',
      );
      await expectLater(
        server.start(),
        throwsA(
          isA<LahgException>().having(
            (e) => e.message,
            'message',
            allOf(contains('views/a.lah'), contains('views/b.lah')),
          ),
        ),
      );
      expect(server.lifecycle.state, LifecycleState.failed);
      expect(server.isRunning, isFalse);
    });

    test('between page files are reported with the winner', () {
      final lahg = Lahg(
        root: appWith({
          'views/about.lah': page('A'),
          'views/about/index.lah': page('B'),
          'views/both.lah': page('C'),
          'views/both.html': '<p>D</p>',
        }),
        views: 'views',
      );
      expect(lahg.pageConflicts, [
        'several page files answer /about: serving views/about.lah, '
            'ignoring views/about/index.lah',
        'views/both.html is not served: pages and components are .lah files; '
            'run "lahg migrate"',
      ]);
      expect(lahg.pages, ['/about', '/both']);
    });
  });

  group('only .lah files are pages:', () {
    const old = {
      'views/old.html': '<p>OLD</p>',
      'views/card.jsx': 'export default () => <p>OLD</p>;',
      'views/404.html': '<p>OLD</p>',
      'views/500.html': '<p>OLD</p>',
    };

    test('the start page, folders and pages of errors are found', () async {
      final server = await serve(
        files: {
          'views/index.lah': page('HOME'),
          'views/shop/index.lah': page('SHOP'),
          'views/Big.LAH': page('BIG'),
          'views/404.lah': page('LOST'),
        },
      );
      expect((await server.get('/')).body, contains('HOME'));
      expect((await server.get('/shop')).body, contains('SHOP'));
      expect((await server.get('/Big')).body, contains('BIG'));
      // Also where file names keep case apart, as on Linux.
      expect(server.server.lahg.resolvePage('/Big'), endsWith('/Big.LAH'));
      final lost = await server.get('/nowhere');
      expect((lost.status, lost.body.contains('LOST')), (404, true));
      expect(server.server.lahg.pageConflicts, isEmpty);
    });

    test('others have no address, also not as pages of errors', () async {
      final server = await serve(
        files: {...old, 'views/ok.lah': page('OK')},
        routes: (lahg) =>
            lahg.get('/boom', handler: (_, _) => throw StateError('x')),
      );
      expect(server.server.lahg.pages, ['/ok']);
      for (final path in ['/old', '/old.html', '/card', '/card.jsx', '/404']) {
        final answer = await server.get(path);
        expect((answer.status, answer.body), (404, 'Not Found'), reason: path);
      }
      final boom = await server.get('/boom');
      expect((boom.status, boom.body), (500, 'Internal Server Error'));
    });

    test('a route that names one fails, and says so only in development', () async {
      void routes(Lahg lahg) => lahg
        ..get('/a', file: 'views/old.html')
        ..get('/b', file: 'views/card.jsx');
      final files = {
        ...old,
        'views/c.lah':
            "export const routes = [{ route: '/c1', file: 'views/old.html' }];",
      };
      final closed = await serve(files: files, routes: routes);
      final open = await serve(
        files: files,
        routes: routes,
        exposeErrors: true,
      );
      for (final (path, name) in [
        ('/a', 'old.html'),
        ('/b', 'card.jsx'),
        ('/c1', 'old.html'),
      ]) {
        final answer = await closed.get(path);
        expect(answer.status, 500, reason: path);
        expect(answer.body, isNot(contains('OLD')), reason: path);
        expect(answer.body, isNot(contains(name)), reason: path);
        expect(
          (await open.get(path)).body,
          contains('$name is no .lah file'),
          reason: path,
        );
      }
    });

    test(
      'the server names those with a place of a page when it starts',
      () async {
        final written = _Lines();
        final server = await IOOverrides.runZoned(
          () => TestServer.start(
            LahgServer(
              root: appWith({
                ...old,
                'views/ok.lah': page('OK'),
                'views/_part.html': '<p>private</p>',
                'views/notes.txt': 'x',
                'components/card.jsx': '1;',
                'report/index.html': '<p>of a tool</p>',
              }),
              port: 0,
              views: 'views',
            ),
          ),
          stderr: () => written,
        );
        expect((await server.get('/ok')).status, 200);
        final named = [
          for (final line in written.lines)
            if (line.contains('is not served')) line,
        ];
        expect(named, hasLength(old.length));
        for (final path in old.keys) {
          expect(named.join('\n'), contains('$path is not served'));
        }
        expect(named.first, contains('run "lahg migrate"'));
      },
    );

    test('Lahg.render() shows index.lah, and no other kind', () {
      final root = appWith({...old, 'index.lah': page('ENTRY')});
      expect(Lahg(root: root).render(), contains('ENTRY'));
      expect(
        () => Lahg(root: root, entry: 'views/old.html').render(),
        throwsA(isA<LahgException>()),
      );
      expect(
        () => Lahg(root: appWith({'index.html': 'x'})).render(),
        throwsA(isA<LahgException>()),
      );
    });
  });

  group('the entry', () {
    Lahg app(Map<String, String> files, String entry, {String? views}) =>
        Lahg(root: appWith(files), views: views, entry: entry);

    test('is the page at /, whatever its name', () async {
      for (final entry in ['home.lah', 'views/home.lah', r'views\home.lah']) {
        final server = await TestServer.start(
          LahgServer(
            root: appWith({
              'views/home.lah': page('HOME'),
              'views/about.lah': page('ABOUT'),
              'views/shop/index.lah': page('SHOP'),
              'views/shop/home.lah': page('SHOP HOME'),
            }),
            port: 0,
            views: 'views',
            entry: entry,
          ),
        );
        for (final (path, text) in [
          ('/', 'HOME'),
          ('/home', 'HOME'),
          ('/views', 'HOME'),
          ('/about', 'ABOUT'),
          ('/shop', 'SHOP'),
          ('/shop/home', 'SHOP HOME'),
        ]) {
          expect(
            (await server.get(path)).body,
            contains('<p>$text</p>'),
            reason: '$entry $path',
          );
        }
        final lahg = server.server.lahg;
        expect(lahg.pages, ['/', '/about', '/shop', '/shop/home']);
        expect(lahg.pageConflicts, isEmpty);
        expect(lahg.render(), contains('HOME'));
        // Who may see a page is asked with one address for all of them.
        for (final path in [
          '/',
          '/home',
          '/home.lah',
          '/views/home',
          '/x/..',
        ]) {
          expect(lahg.pageAddressOf(path), '/', reason: path);
        }
      }
    });

    test('and the page of errors are found with an ending like .LAH', () {
      final lahg = app(
        {
          'views/Home.LAH': page('HOME'),
          'views/shop/index.Lah': page('SHOP'),
          'views/404.LAH': page('LOST'),
          'views/_part.LAH': page('PRIVATE'),
        },
        'Home.lah',
        views: 'views',
      );
      expect(lahg.pages, ['/', '/shop']);
      expect(lahg.pageConflicts, isEmpty);
      expect(lahg.resolvePage('/'), endsWith('/Home.LAH'));
      expect(lahg.resolvePage('/shop'), endsWith('/shop/index.Lah'));
      expect(lahg.resolvePage('/404'), isNull);
      expect(lahg.resolvePage('/404', errorPage: true), endsWith('/404.LAH'));
      expect(lahg.resolvePage('/_part'), isNull);
    });

    test('may be anywhere among the pages, and without a folder for them', () {
      final deep = app(
        {'views/shop/start.lah': page('START')},
        'views/shop/start.lah',
        views: 'views',
      );
      expect(deep.pages, ['/']);
      expect(deep.resolvePage('/'), endsWith('views/shop/start.lah'));
      final flat = app({'main.lah': page('MAIN')}, 'main.lah');
      expect(flat.pages, ['/']);
      expect(flat.resolvePage('/'), endsWith('/main.lah'));
    });

    test('makes index.lah a page as any other', () {
      final lahg = app(
        {'views/home.lah': page('HOME'), 'views/index.lah': page('INDEX')},
        'home.lah',
        views: 'views',
      );
      expect(lahg.pages, ['/', '/index']);
      expect(lahg.resolvePage('/index'), endsWith('views/index.lah'));
      expect(lahg.pageAddressOf('/index'), '/index');
      expect(lahg.pageConflicts, isEmpty);
    });

    test('is index.lah when none is set', () {
      final lahg = app(
        {'views/home.lah': page('HOME'), 'views/index.lah': page('INDEX')},
        'index.lah',
        views: 'views',
      );
      expect(lahg.pages, ['/', '/home']);
      expect(lahg.resolvePage('/'), endsWith('views/index.lah'));
    });

    test('that is not there or not to be shown is reported', () {
      for (final entry in [
        'hoem.lah', 'home', 'home.html', '_draft.lah', '404.lah', //
        '../secret.lah', 'components/card.lah', '',
      ]) {
        final lahg = app(
          {
            'secret.lah': page('SECRET'),
            'components/card.lah': page('SECRET'),
            'views/home.lah': page('HOME'),
            'views/_draft.lah': page('SECRET'),
            'views/404.lah': page('LOST'),
          },
          entry,
          views: 'views',
        );
        expect(lahg.resolvePage('/'), isNull, reason: entry);
        expect(
          lahg.pageConflicts.single,
          allOf(startsWith('there is no page '), contains('the entry')),
          reason: entry,
        );
      }
      // An API has no pages, and nobody has named one.
      expect(app({'lib/a.txt': ''}, 'index.lah').pageConflicts, isEmpty);
    });

    test('gives way to a route for / in Dart or in a page', () async {
      final inPage = await TestServer.start(
        LahgServer(
          root: appWith({
            'views/home.lah': page('HOME'),
            'views/other.lah': page('OTHER', "export const route = '/';"),
          }),
          port: 0,
          views: 'views',
          entry: 'home.lah',
          routes: (lahg) => lahg.get('/dart', handler: _text('DART')),
        ),
      );
      expect((await inPage.get('/')).body, contains('OTHER'));
      expect((await inPage.get('/home')).body, contains('HOME'));
    });
  });

  group('priority', () {
    test('code-first > declared > file-based', () async {
      final server = await serve(
        files: {
          'views/one.lah': page('FILE'),
          'views/two.lah': page('FILE'),
          'views/three.lah': page('FILE'),
          'views/d1.lah': page('DECLARED', "export const route = '/one';"),
          'views/d2.lah': page('DECLARED', "export const route = '/two';"),
        },
        routes: (lahg) => lahg.get('/one', handler: _text('CODE')),
      );
      expect((await server.get('/one')).body, 'CODE');
      expect((await server.get('/two')).body, contains('DECLARED'));
      expect((await server.get('/three')).body, contains('FILE'));
    });

    test('the layer decides before specificity does', () async {
      final server = await serve(
        files: {
          'views/x.lah': page('DECLARED', "export const route = '/blog/new';"),
        },
        routes: (lahg) => lahg.get('/blog/:slug', handler: _text('CODE')),
      );
      expect((await server.get('/blog/new')).body, 'CODE');
    });

    test('a layer only wins for methods it answers', () async {
      final server = await serve(
        files: {'views/contact.lah': page('FORM')},
        routes: (lahg) => lahg.post('/contact', handler: _text('SENT')),
      );
      expect((await server.get('/contact')).body, contains('FORM'));
      expect((await server.send('POST', '/contact')).body, 'SENT');
      final put = await server.send('PUT', '/contact');
      expect((put.status, put['allow']), (405, 'GET, HEAD, POST'));
    });
  });

  group('declared routes', () {
    List<String> declared(String source) => (Lahg(
      root: appWith({'views/p.lah': source}),
      views: 'views',
    )..declaredRoutes).declaredRoutes.map((route) => route.pattern).toList();

    test('come from the syntax tree, not from text that looks alike', () {
      expect(
        declared(page('x', "// export const route = '/comment';")),
        isEmpty,
      );
      expect(declared(page('x', "const route = '/not-exported';")), isEmpty);
      expect(
        declared(page('x', 'const s = "export const route = \'/string\'";')),
        isEmpty,
      );
      expect(
        declared(
          page('x', "export const routes = [{route: '/a'}, { route: `/b` },];"),
        ),
        ['/a', '/b'],
      );
    });

    final invalid = {
      "export const route = '/a' + '/b';": 'must be a string literal',
      'export const route = 7;': 'must be a string literal',
      "export const routes = '/a';": 'must be an array',
      "export const routes = [{path: '/a'}];": 'unknown key "path"',
      "export const routes = [{file: 'x.lah'}];": 'needs a "route"',
      "export const route = '/a//b';": 'empty segment',
    };
    invalid.forEach((source, message) {
      test('refuses $source', () {
        expect(() => declared(page('x', source)), _refuses(message));
      });
    });

    test('a page that does not parse leaves the others alone', () async {
      final server = await serve(
        files: {
          'views/ok.lah': page('OK', "export const route = '/fine';"),
          'views/broken.lah': "export const route = '/b';\nfunction (",
        },
      );
      expect((await server.get('/fine')).status, 200);
      expect((await server.get('/broken')).status, 500);
    });
  });

  group('groups', () {
    test('nest, and normalize prefixes', () async {
      final server = await serve(
        routes: (lahg) => lahg.group('api/', (api) {
          api.get('users', handler: _text('users'));
          api.group('/v2/', (v2) => v2.get('/', handler: _text('v2')));
        }),
      );
      expect((await server.get('/api/users')).body, 'users');
      expect((await server.get('/api/v2')).body, 'v2');
      expect((await server.get('/users')).status, 404);
    });
  });

  group('redirects', () {
    test('status, parameters and encoding', () async {
      final server = await serve(
        routes: (lahg) => lahg
          ..redirect('/old/:id', to: '/new/:id', status: 308)
          ..redirect('/docs/*rest', to: '/help/*rest')
          ..redirect('/files/*rest', to: '/f/:rest'),
      );
      final moved = await server.get('/old/a%20b%0d%0aX:%201');
      expect(moved.status, 400); // control characters never get this far
      final spaced = await server.get('/old/a%20b');
      expect((spaced.status, spaced['location']), (308, '/new/a%20b'));
      expect((await server.get('/files/a/b'))['location'], '/f/a/b');
    });

    test('refuse bad targets at registration', () {
      final lahg = _lahg();
      expect(() => lahg.redirect('/a', to: '//evil.example'), _refuses(''));
      expect(() => lahg.redirect('/a', to: r'/\evil.example'), _refuses(''));
      expect(
        () => lahg.redirect('/a', to: 'javascript:alert(1)'),
        _refuses(''),
      );
      expect(
        () => lahg.redirect('/a', to: 'https://other.example'),
        _refuses('allowExternal'),
      );
      expect(
        () =>
            lahg.redirect('/:host', to: 'https://:host/', allowExternal: true),
        _refuses(''),
      );
      expect(() => lahg.redirect('/a', to: '/b', status: 200), _refuses('200'));
      expect(() => lahg.redirect('/a', to: '/b/:id'), _refuses(':id'));
      expect(() => lahg.redirect('/a', to: '/a'), _refuses('itself'));
      lahg.redirect('/ok', to: 'https://other.example/x', allowExternal: true);
    });

    test('a handler cannot be talked into leaving the site', () async {
      final server = await serve(
        routes: (lahg) => lahg.get(
          '/login',
          handler: (request, params) =>
              RedirectResult(request.context.query['next'] ?? '/'),
        ),
      );
      expect((await server.get('/login?next=/home'))['location'], '/home');
      for (final next in [
        '//evil.example',
        'https://evil.example',
        '/%5Cevil.example',
        '%20//evil.example',
        '/x%0d%0aSet-Cookie:%20a=b',
        'javascript:alert(1)',
      ]) {
        final reply = await server.get('/login?next=$next');
        expect((next, reply.status), (next, 400));
        expect(reply['location'], isNull);
        expect(reply['set-cookie'], isNull);
      }
    });
  });

  group('middleware', () {
    LahgMiddleware trace(List<String> log, String name) =>
        (request, next) async {
          log.add('+$name');
          await next();
          log.add('-$name');
        };

    test('global, group, nested group, route; unwinding in reverse', () async {
      final log = <String>[];
      final server = await serve(
        routes: (lahg) {
          lahg.use(trace(log, 'global'));
          lahg.group('/a', (a) {
            a.group('/b', (b) {
              b.get(
                '/c',
                handler: (request, params) {
                  log.add('handler');
                  return const EmptyResult();
                },
                middleware: [trace(log, 'route')],
              );
              b.use(trace(log, 'inner'));
            });
          }, middleware: [trace(log, 'outer')]);
          lahg.get('/plain', handler: _text('plain'));
        },
      );
      await server.get('/a/b/c');
      expect(log, [
        '+global', '+outer', '+inner', '+route', 'handler', //
        '-route', '-inner', '-outer', '-global',
      ]);
      log.clear();
      await server.get('/plain');
      expect(log, ['+global', '-global']);
    });

    test('next() twice is an error, and the handler runs once', () async {
      var calls = 0;
      Object? caught;
      final server = await serve(
        routes: (lahg) => lahg
          ..use((request, next) async {
            await next();
            try {
              await next();
            } catch (error) {
              caught = error;
            }
          })
          ..get(
            '/',
            handler: (request, params) {
              calls++;
              return const TextResult('once');
            },
          ),
      );
      expect((await server.get('/')).body, 'once');
      expect(calls, 1);
      expect(caught, isStateError);
    });

    test('a next() nobody awaits is still finished and mapped', () async {
      final server = await serve(
        routes: (lahg) => lahg
          ..use((request, next) {
            next();
          })
          ..get(
            '/late',
            handler: (request, params) async {
              await Future<void>.delayed(Duration.zero);
              return const TextResult('late');
            },
          )
          ..get('/fails', handler: (request, params) async => throw 'x'),
      );
      expect((await server.get('/late')).body, 'late');
      expect((await server.get('/fails')).status, 500);
    });

    test('a middleware may give up waiting', () async {
      final gate = Completer<void>();
      final server = await serve(
        routes: (lahg) => lahg
          ..use((request, next) async {
            try {
              await next().timeout(const Duration(milliseconds: 20));
            } on TimeoutException {
              await request.context.send(
                const TextResult('too slow', status: 503),
              );
            }
          })
          ..get(
            '/slow',
            handler: (request, params) async {
              await gate.future;
              return const TextResult('late');
            },
          ),
      );
      final reply = await server.get('/slow');
      expect((reply.status, reply.body), (503, 'too slow'));
      gate.complete(); // the late answer must not disturb anything
      await pumpEventQueue();
      expect((await server.get('/none')).status, 404);
    });

    test('errors reach the middleware around them', () async {
      final server = await serve(
        routes: (lahg) => lahg.get(
          '/x',
          handler: (request, params) => throw StateError('inner'),
          middleware: [
            (request, next) async {
              try {
                await next();
              } on StateError {
                await request.context.send(
                  const JsonResult({'recovered': true}, status: 503),
                );
              }
            },
          ],
        ),
      );
      final reply = await server.get('/x');
      expect(reply.status, 503);
      expect(reply.json, {'recovered': true});
    });

    test('context: params, metadata, state, one per request', () async {
      final release = Completer<void>();
      final server = await serve(
        routes: (lahg) {
          lahg.use((request, next) async {
            request.context.state['user'] = request.headers.value('x-user');
            await next();
          });
          lahg.get(
            '/who/:id',
            metadata: {'role': 'admin'},
            middleware: [
              (request, next) async {
                request.context.state['role'] =
                    request.context.route!.metadata['role'];
                await next();
              },
            ],
            handler: (request, params) async {
              if (params['id'] == '1') await release.future;
              if (params['id'] == '2') release.complete();
              return JsonResult({
                ...request.context.state,
                'id': request.context.params['id'],
              });
            },
          );
        },
      );
      final first = server.get('/who/1', {'x-user': 'a'});
      final second = server.get('/who/2', {'x-user': 'b'});
      expect((await second).json, {'user': 'b', 'role': 'admin', 'id': '2'});
      expect((await first).json, {'user': 'a', 'role': 'admin', 'id': '1'});
    });

    test('logging: path only, and failures with their status', () async {
      final lines = <String>[];
      final server = await serve(
        routes: (lahg) => lahg
          ..use(logRequests(log: lines.add))
          ..get('/ok', handler: _text('ok'))
          ..get('/bad', handler: (request, params) => throw StateError('pw')),
      );
      await server.get('/ok?token=secret');
      await server.get('/bad');
      await server.get('/none');
      expect(lines, [
        matches(r'^GET /ok 200 \d+ms$'),
        matches(r'^GET /bad 500 \d+ms \(StateError\)$'),
        matches(r'^GET /none 404 \d+ms \(NotFoundException\)$'),
      ]);
    });
  });

  group('cors', () {
    test('credentials need explicit origins', () {
      expect(() => cors(credentials: true), throwsArgumentError);
    });

    test('credentials, exposed headers and Vary', () async {
      final server = await serve(
        routes: (lahg) => lahg
          ..use(
            cors(
              origins: ['https://app.example'],
              credentials: true,
              exposedHeaders: ['X-Total'],
            ),
          )
          ..get('/x', handler: _text('x')),
      );
      final good = await server.get('/x', {'origin': 'https://app.example'});
      expect(good['access-control-allow-origin'], 'https://app.example');
      expect(good['access-control-allow-credentials'], 'true');
      expect(good['access-control-expose-headers'], 'X-Total');
      expect(good['access-control-allow-methods'], isNull);

      final bad = await server.get('/x', {
        'origin': 'https://app.example.evil',
      });
      expect(bad['access-control-allow-origin'], isNull);
      expect(bad['access-control-allow-credentials'], isNull);
      expect(bad['vary'], 'Origin');

      final preflight = await server.send(
        'OPTIONS',
        '/x',
        headers: {
          'origin': 'https://app.example',
          'access-control-request-method': 'PUT',
        },
      );
      expect(preflight.status, HttpStatus.noContent);
      expect(preflight['access-control-allow-methods'], contains('PUT'));
    });
  });

  test('securityHeaders replaces the defaults where it is used', () async {
    final server = await serve(
      routes: (lahg) => lahg
        ..get('/plain', handler: _text(''))
        ..get(
          '/embed',
          handler: _text(''),
          middleware: [
            securityHeaders(
              contentSecurityPolicy: hydrationSafeCsp,
              frameOptions: null,
              headers: {'Permissions-Policy': 'camera=()'},
            ),
          ],
        ),
    );
    final plain = await server.get('/plain');
    expect(plain['x-frame-options'], 'SAMEORIGIN');
    expect(plain['content-security-policy'], isNull);
    final embed = await server.get('/embed');
    expect(embed['x-content-type-options'], 'nosniff');
    expect(embed['x-frame-options'], isNull);
    expect(embed['content-security-policy'], hydrationSafeCsp);
    expect(embed['permissions-policy'], 'camera=()');
  });
}

/// What a program writes to the terminal.
class _Lines implements Stdout {
  final List<String> lines = [];

  @override
  void writeln([Object? object = '']) => lines.add('$object');

  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}
