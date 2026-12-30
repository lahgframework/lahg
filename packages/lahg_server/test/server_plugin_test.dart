/// Plugins that extend the server, and compiler plugins as the server runs
/// them.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

/// A plugin made of functions, which writes down what happens to it.
class Probe extends LahgPlugin with ServerPlugin {
  Probe(
    String id,
    this._install, {
    this.events,
    this.requires = const {},
    this.start,
    this.stop,
  }) : info = PluginInfo(
         id: id,
         version: '1.0.0',
         description: 'A probe.',
         requires: requires,
       );

  @override
  final PluginInfo info;
  final Map<String, String> requires;
  final List<String>? events;
  final void Function(ServerExtensions server) _install;
  final FutureOr<void> Function(Lahg app)? start;
  final FutureOr<void> Function(Lahg app)? stop;

  void _note(String what) => events?.add('${info.id} $what');

  @override
  void initialize(PluginContext context) => _note('initialize');

  @override
  void install(ServerExtensions server) {
    _note('install');
    _install(server);
  }

  @override
  FutureOr<void> onStart(Lahg app) {
    _note('start');
    return start?.call(app);
  }

  @override
  FutureOr<void> onStop(Lahg app) {
    _note('stop');
    return stop?.call(app);
  }

  @override
  void dispose() => _note('dispose');
}

/// Replaces a word in modules and stylesheets.
class Replace extends LahgPlugin with CompilerPlugin {
  Replace(this.from, this.to);

  final String from;
  final String to;

  @override
  PluginInfo get info => const PluginInfo(
    id: 'test.replace',
    version: '1.0.0',
    description: 'Replaces a word.',
  );

  @override
  void transformSource(SourceEditor source) =>
      source.replaceAll(from, (_) => to);

  @override
  String transformStylesheet(String css, String path) =>
      css.replaceAll(from, to);

  @override
  bool get transformsDocuments => true;

  @override
  String transformDocument(String html, String path) =>
      html.replaceFirst('</body>', '<!-- $path --></body>');
}

class Greeting {
  Greeting(this.text);
  final String text;
}

PluginRegistry registryOf(List<LahgPlugin> plugins) {
  final registry = PluginRegistry();
  plugins.forEach(registry.register);
  return registry;
}

LahgServer serverWith(
  Directory root,
  List<LahgPlugin> plugins, {
  void Function(Lahg lahg)? routes,
  bool exposeErrors = false,
  String? publicDir,
}) => LahgServer(
  root: root,
  views: 'views',
  publicDir: publicDir,
  port: 0,
  exposeErrors: exposeErrors,
  plugins: registryOf(plugins),
  routes: routes,
);

void main() {
  test('starts and stops plugins around the services, and again', () async {
    final events = <String>[];
    final root = appWith({'views/index.lah': page('home')});
    final server = serverWith(
      root,
      [
        Probe('b', (server) {}, events: events, requires: {'a': '1.0.0'}),
        Probe(
          'a',
          (server) => server.provide<Greeting>((app) {
            events.add('greeting created');
            return Greeting('hi');
          }, dispose: (_) => events.add('greeting disposed')),
          events: events,
        ),
      ],
      routes: (lahg) => lahg.provide<StringBuffer>((app) {
        events.add('app service created');
        return StringBuffer(app.read<Greeting>().text);
      }, dispose: (_) => events.add('app service disposed')),
    );
    const expected = [
      'a initialize',
      'b initialize',
      'a install',
      'b install',
      'greeting created',
      'app service created',
      'a start',
      'b start',
      'b stop',
      'a stop',
      'app service disposed',
      'greeting disposed',
      'b dispose',
      'a dispose',
    ];
    await server.start();
    await server.stop();
    expect(events, expected);

    events.clear();
    await server.start();
    await server.stop();
    expect(events, expected);
  });

  test('runs middleware in the order of the plugins, before the app', () async {
    final order = <String>[];
    LahgMiddleware noting(String name) => (request, next) async {
      order.add('> $name');
      await next();
      order.add('< $name');
    };
    final server = await TestServer.start(
      serverWith(appWith({'views/index.lah': page('home')}), [
        Probe('one', (server) => server.use(noting('one'))),
        Probe('two', (server) => server.use(noting('two'))),
      ], routes: (lahg) => lahg.use(noting('app'))),
    );
    expect((await server.send('GET', '/')).body, contains('home'));
    expect(order, ['> one', '> two', '> app', '< app', '< two', '< one']);
  });

  group('routes', () {
    Probe offering(String id, Map<String, String> routes) =>
        Probe(id, (server) {
          routes.forEach(
            (pattern, text) => server.route(
              pattern,
              handler: (request, params) => TextResult('$text$params'),
            ),
          );
        });

    test('give way to everything the application has', () async {
      final server = await TestServer.start(
        serverWith(
          appWith({
            'views/index.lah': page('home'),
            'views/about.lah': page('about'),
            'views/post.lah': page(
              'declared',
              "export const route = '/posts/:id';\n",
            ),
            'public/logo.svg': '<svg></svg>',
          }),
          [
            offering('all', {'/*rest': 'plugin ', '/code': 'exact '}),
          ],
          publicDir: 'public',
          routes: (lahg) => lahg.get(
            '/code',
            handler: (request, params) => const TextResult('app'),
          ),
        ),
      );
      Future<String> at(String path) async =>
          (await server.send('GET', path)).body;
      expect(await at('/'), contains('home'));
      expect(await at('/about'), contains('about'));
      expect(await at('/posts/1'), contains('declared'));
      expect(await at('/logo.svg'), '<svg></svg>');
      expect(await at('/code'), 'app');
      expect(await at('/other/x'), 'plugin {rest: other/x}');
    });

    test('are guarded by the middleware of the application', () async {
      final server = await TestServer.start(
        serverWith(
          appWith({'views/index.lah': page('home')}),
          [
            offering('admin', {'/admin/plugin': 'secret'}),
          ],
          routes: (lahg) => lahg.use((request, next) async {
            if (request.uri.path.startsWith('/admin')) {
              throw ApiException(
                status: 403,
                code: 'forbidden',
                message: 'Forbidden',
              );
            }
            await next();
          }),
        ),
      );
      final reply = await server.send('GET', '/admin/plugin');
      expect(reply.status, 403);
      expect(reply.body, isNot(contains('secret')));
    });

    test('take part in HEAD, OPTIONS and 405', () async {
      final server = await TestServer.start(
        serverWith(
          appWith({
            'views/index.lah': page('home'),
            'views/login.lah': page('form'),
          }),
          [
            Probe('login', (server) {
              server
                ..route(
                  '/login',
                  methods: const {'POST'},
                  handler: (request, params) => const TextResult('posted'),
                )
                ..route(
                  '/status',
                  handler: (request, params) => const TextResult('fine'),
                );
            }),
          ],
        ),
      );
      expect((await server.send('GET', '/login')).body, contains('form'));
      expect((await server.send('POST', '/login')).body, 'posted');
      final refused = await server.send('PUT', '/login');
      expect(refused.status, 405);
      expect(refused['allow'], 'GET, HEAD, POST');
      final head = await server.send('HEAD', '/status');
      expect((head.status, head.body), (200, ''));
      expect(
        (await server.send('OPTIONS', '/status'))['allow'],
        'GET, HEAD, OPTIONS',
      );
    });

    test('of two plugins must not collide', () async {
      final events = <String>[];
      final server = serverWith(appWith({'views/index.lah': page('home')}), [
        Probe('first', (server) {}, events: events),
        offering('second', {'/x/:id': ''}),
        offering('third', {'/x/:name': ''}),
      ]);
      await expectLater(
        server.start(),
        throwsA(
          isA<PluginException>()
              .having((e) => e.pluginId, 'pluginId', 'third')
              .having((e) => e.message, 'message', contains('ambiguous')),
        ),
      );
      expect(events, ['first initialize', 'first install', 'first dispose']);
      expect(server.lifecycle.state, LifecycleState.failed);
    });

    test('below /_lahg are refused', () async {
      final server = serverWith(appWith({'views/index.lah': page('home')}), [
        offering('sly', {'/_lahg/rpc/x': ''}),
      ]);
      await expectLater(
        server.start(),
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            contains('belong to the framework'),
          ),
        ),
      );
    });
  });

  group('response hooks', () {
    test('see every kind of answer once, before it is sent', () async {
      final seen = <String>[];
      final server = await TestServer.start(
        serverWith(
          appWith({
            'views/index.lah': page('home'),
            'public/logo.svg': '<svg></svg>',
          }),
          [
            Probe('timing', (server) {
              server
                ..onRequest((request) => request.context.state['seen'] = 'yes')
                ..onResponse((request) {
                  seen.add(
                    '${request.uri.path} ${request.response.statusCode}',
                  );
                  request.response.headers.set(
                    'X-Seen',
                    '${request.context.state['seen']}',
                  );
                });
            }),
          ],
          publicDir: 'public',
          routes: (lahg) => lahg
            ..get('/json', handler: (r, p) => const JsonResult({'a': 1}))
            ..get('/empty', handler: (r, p) => const EmptyResult())
            ..get('/away', handler: (r, p) => const RedirectResult('/'))
            ..get(
              '/stream',
              handler: (r, p) =>
                  StreamResult(Stream.value(utf8.encode('streamed'))),
            )
            ..get('/fail', handler: (r, p) => throw StateError('secret')),
        ),
      );
      const statuses = {
        '/': 200,
        '/logo.svg': 200,
        '/json': 200,
        '/empty': 204,
        '/away': 302,
        '/stream': 200,
        '/fail': 500,
        '/missing': 404,
      };
      for (final MapEntry(key: path, value: status) in statuses.entries) {
        final reply = await server.send('GET', path);
        expect((path, reply.status), (path, status));
        expect((path, reply['x-seen']), (path, 'yes'));
      }
      expect(seen, [
        for (final MapEntry(:key, :value) in statuses.entries) '$key $value',
      ]);
    });

    test('that fail end in a 500 without running again', () async {
      var calls = 0;
      final server = await TestServer.start(
        serverWith(appWith({'views/index.lah': page('home')}), [
          Probe(
            'broken',
            (server) => server.onResponse((request) {
              calls++;
              throw StateError('secret detail');
            }),
          ),
        ]),
      );
      final reply = await server.send('GET', '/');
      expect(reply.status, 500);
      expect(reply.body, isNot(contains('secret detail')));
      expect(calls, 1);
    });
  });

  test('error handlers come after those of the application', () async {
    final server = await TestServer.start(
      serverWith(
        appWith({'views/index.lah': page('home')}),
        [
          Probe(
            'errors',
            (server) => server.onError(
              (request, error, stackTrace) => TextResult('plugin', status: 418),
            ),
          ),
        ],
        routes: (lahg) => lahg
          ..onError(
            (request, error, stackTrace) => error is FormatException
                ? const TextResult('app', status: 400)
                : null,
          )
          ..get('/a', handler: (r, p) => throw const FormatException())
          ..get('/b', handler: (r, p) => throw StateError('x')),
      ),
    );
    expect((await server.send('GET', '/a')).body, 'app');
    expect((await server.send('GET', '/b')).body, 'plugin');
  });

  group('failures', () {
    test('of onStart release everything and leave the port free', () async {
      final events = <String>[];
      final server = serverWith(appWith({'views/index.lah': page('home')}), [
        Probe(
          'good',
          (server) => server.provide<Greeting>(
            (app) => Greeting(''),
            dispose: (_) => events.add('greeting disposed'),
          ),
          events: events,
        ),
        Probe(
          'bad',
          (server) {},
          events: events,
          start: (app) => throw StateError('no'),
        ),
      ]);
      await expectLater(server.start(), throwsStateError);
      expect(server.isRunning, isFalse);
      expect(events.sublist(4), [
        'good start',
        'bad start',
        'good stop',
        'greeting disposed',
        'bad dispose',
        'good dispose',
      ]);
    });

    test('of onStop do not keep the rest open', () async {
      final events = <String>[];
      final server = serverWith(appWith({'views/index.lah': page('home')}), [
        Probe('good', (server) {}, events: events),
        Probe(
          'bad',
          (server) {},
          events: events,
          stop: (app) => throw StateError('no'),
        ),
      ]);
      await server.start();
      await server.stop();
      expect(events.skip(6), [
        'bad stop',
        'good stop',
        'bad dispose',
        'good dispose',
      ]);
    });

    test('include a service the application provides already', () async {
      final server = serverWith(appWith({'views/index.lah': page('home')}), [
        Probe(
          'twice',
          (server) => server.provide<Greeting>((app) => Greeting('')),
        ),
      ], routes: (lahg) => lahg.provide<Greeting>((app) => Greeting('app')));
      await expectLater(
        server.start(),
        throwsA(
          isA<PluginException>().having(
            (e) => e.message,
            'message',
            contains('Greeting is already provided'),
          ),
        ),
      );
    });

    test('include adding something after install()', () async {
      late ServerExtensions kept;
      final server = await TestServer.start(
        serverWith(appWith({'views/index.lah': page('home')}), [
          Probe('late', (server) => kept = server),
        ]),
      );
      expect(
        () => kept.use((r, next) => next()),
        throwsA(isA<LahgException>()),
      );
      expect((await server.send('GET', '/')).status, 200);
    });
  });

  group('compiler plugins', () {
    test('change pages, their routes, stylesheets and documents', () async {
      final server = await TestServer.start(
        serverWith(
          appWith({
            'views/index.lah': "import './site.css';\n${page('SITE')}",
            'views/site.css': '.SITE { color: red }',
            'views/other.lah': page('x', "export const route = '/SITE';\n"),
            'views/plain.html':
                '<!doctype html><html><head></head><body>p</body></html>',
          }),
          [Replace('SITE', 'acme')],
        ),
      );
      final home = (await server.send('GET', '/')).body;
      expect(home, contains('<p>acme</p>'));
      expect(home, contains('.acme'));
      expect(home, contains('<!-- views/index.lah --></body>'));
      expect((await server.send('GET', '/acme')).status, 200);
      expect(
        (await server.send('GET', '/plain')).body,
        contains('<!-- views/plain.html --></body>'),
      );
    });

    test('must be active before a page is rendered', () {
      final lahg = Lahg(
        root: appWith({'views/index.lah': page('home')}),
        views: 'views',
        plugins: registryOf([Replace('a', 'b')]),
      );
      expect(
        () => lahg.render('views/index.lah'),
        throwsA(isA<PluginException>()),
      );
    });

    test('leave alone what a build applied already', () async {
      final lahg = Lahg(
        root: appWith({'views/index.lah': page('SITE')}),
        views: 'views',
        plugins: registryOf([Replace('SITE', 'acme SITE')]),
        pluginsApplied: true,
      );
      await lahg.initialize();
      addTearDown(lahg.dispose);
      final html = lahg.render('views/index.lah');
      expect(html, contains('<p>SITE</p>'));
      expect(html, contains('<!-- views/index.lah -->'));
    });
  });
}
