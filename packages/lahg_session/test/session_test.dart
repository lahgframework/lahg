import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _visits = SessionKey<int>('visits');
const _notice = SessionKey<String>('notice');
final _since = SessionKey<DateTime>(
  'since',
  encode: (time) => time.toIso8601String(),
  decode: (json) => DateTime.parse(json as String),
);

void _routes(Lahg app) => app
  ..serverFunction(
    'visit',
    access: Access.public,
    input: Field.nothing(),
    handler: (context, _) async {
      final visits = (context.session.read(_visits) ?? 0) + 1;
      await context.session.write(_visits, visits);
      return visits;
    },
  )
  ..serverFunction(
    'enter',
    access: Access.public,
    input: Field.object({'id': Field.string()}),
    handler: (context, input) =>
        context.session.signIn(Principal(input['id']! as String)),
  )
  ..serverFunction(
    'who',
    access: Access.public,
    input: Field.nothing(),
    handler: (context, _) => context.principal?.id,
  )
  ..serverFunction(
    'lock',
    access: Access.public,
    input: Field.object({'id': Field.string()}),
    handler: (context, input) =>
        context.read<Sessions>().endAllOf(input['id']! as String),
  );

void main() {
  Future<TestServer> start(
    SessionPlugin plugin, [
    Map<String, Object?> config = const {},
    List<(LahgPlugin, Map<String, Object?>)> before = const [],
  ]) {
    final plugins = PluginRegistry(log: (_) {});
    for (final (other, config) in before) {
      plugins.register(other, config: config);
    }
    plugins.register(plugin, config: config);
    return serveFiles({}, plugins: plugins, routes: _routes);
  }

  test(
    'keeps values for one visitor, in a cookie scripts cannot read',
    () async {
      final server = await start(SessionPlugin());
      final ada = server.client();
      expect((await ada.call('visit')).data, 1);
      final cookie = ada.cookies.values.single;
      expect(cookie.name, '__Host-lahg');
      expect((cookie.httpOnly, cookie.secure, cookie.path), (true, true, '/'));
      expect('$cookie', contains('SameSite=Lax'));
      expect((await ada.call('visit')).data, 2);
      expect((await server.client().call('visit')).data, 1);
      // Somebody else's page cannot act for the visitor.
      ada.csrfToken = null;
      expect((await ada.call('visit')).status, 403);
    },
  );

  test('settings reach the cookie', () async {
    final server = await start(SessionPlugin(), {
      'secure': false,
      'sameSite': 'strict',
      'cookieName': 'sid',
      'lifetimeHours': 1,
    });
    final client = server.client();
    await client.call('visit');
    final cookie = client.cookies['sid']!;
    expect(cookie.secure, isFalse);
    expect(cookie.maxAge, inInclusiveRange(3590, 3600));
    expect('$cookie', contains('SameSite=Strict'));
  });

  test('sessions in a database, ended from outside', () async {
    final folder = projectWith({});
    final url =
        'sqlite:${Uri.encodeFull('${folder.path}/a.db'.replaceAll(r'\', '/'))}';
    Future<TestServer> run() => start(
      SessionPlugin(
        store: (app) => DatabaseSessionStore(app.read<Database>()),
        loadPrincipal: (app, id) => Principal(id.toUpperCase()),
      ),
      const {},
      [
        (
          DatabasePlugin(
            migrations: (_) => [
              DatabaseSessionStore.migration('0001_sessions'),
            ],
          ),
          {'url': url},
        ),
      ],
    );
    final first = await run();
    final ada = first.client();
    expect((await ada.call('enter', {'id': 'ada'})).status, 200);
    expect((await ada.call('who')).data, 'ADA');
    await first.server.stop();

    // Another instance, or the same one after a restart.
    final second = await run();
    final later = second.client()
      ..cookies.addAll(ada.cookies)
      ..csrfToken = ada.csrfToken;
    expect((await later.call('who')).data, 'ADA');
    expect((await second.client().call('lock', {'id': 'ada'})).status, 200);
    expect((await later.call('who')).data, isNull);
  });

  test('typed values', () async {
    final now = DateTime.utc(2026);
    final seen = <Object?>[];
    final plugins = PluginRegistry(log: (_) {})..register(SessionPlugin());
    final server = await serveFiles(
      {},
      plugins: plugins,
      routes: (app) => app.get(
        '/',
        handler: (request, _) async {
          final session = request.context.session;
          seen.add(session.read(_since));
          await session.write(_since, now);
          seen.add(session.read(_since));
          await session.write(_notice, 'Saved');
          seen
            ..add(await session.take(_notice))
            ..add(await session.take(_notice));
          // Written by an earlier version of the application.
          await session.set('visits', 'many');
          await session.set('since', 'long ago');
          seen
            ..add(session.read(_visits))
            ..add(session.read(_since));
          await session.write(_visits, null);
          seen.add(session.values.keys.toList());
          return const TextResult('');
        },
      ),
    );
    await server.client().get('/');
    expect(seen, [
      null, now, 'Saved', null, null, null, //
      ['since'],
    ]);
  });

  group('settings that would not be safe, or not work:', () {
    for (final (config, production, message) in [
      ({'secure': false}, true, 'must stay on in production'),
      ({'secure': false, 'sameSite': 'none'}, false, 'needs "secure"'),
      ({'secure': false, 'cookieName': '__Host-a'}, false, 'needs "secure"'),
      ({'cookieName': 'a b'}, false, 'not a valid cookie name'),
      (
        {
          'trustedOrigins': ['*'],
        },
        false,
        'takes origins',
      ),
      (
        {
          'trustedOrigins': ['https://*.example.com'],
        },
        false,
        'takes origins',
      ),
      (
        {
          'trustedOrigins': ['https://a.example/'],
        },
        false,
        'takes origins',
      ),
      (
        {
          'csrfExempt': ['hooks'],
        },
        false,
        'starting with "/"',
      ),
      ({'sameSite': 'any'}, false, 'one of lax, strict, none'),
      ({'lifetimeHours': 0}, false, 'at least 1'),
      ({'idle': 5}, false, 'unknown setting "idle"'),
    ]) {
      test('$config', () async {
        await expectLater(
          startPlugins({SessionPlugin(): config}, isProduction: production),
          throwsA(
            isA<PluginException>().having((e) => '$e', '', contains(message)),
          ),
        );
      });
    }
  });

  test('warns when production keeps sessions in memory', () async {
    final log = <String>[];
    await startPlugins(
      {SessionPlugin(): const {}},
      isProduction: true,
      log: log.add,
    );
    expect(log.single, contains('kept in memory'));
    log.clear();
    await startPlugins(
      {SessionPlugin(store: (_) => MemorySessionStore()): const {}},
      isProduction: true,
      log: log.add,
    );
    expect(log, isEmpty);
  });

  test('keeps to the lifecycle', () => checkPluginLifecycle(SessionPlugin.new));
}
