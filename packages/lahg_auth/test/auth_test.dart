import 'package:lahg_auth/lahg_auth.dart';
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

String _page(String text) =>
    'function Page({ query }) { return <p>$text {query.problem}</p>; }\n'
    'export default Page;';

final _files = {
  'views/index.lah': _page('home'),
  'views/login.lah': _page('login'),
  'views/account.lah': _page('account'),
  'views/account/keys.lah': _page('keys'),
  'views/accounting.lah': _page('accounting'),
};

/// Accounts whose code is their name backwards.
CheckedBy _codes({String id = 'code'}) => CheckedBy(
  id,
  credentials: Field.object({
    'user': Field.string(min: 1, max: 20),
    'code': Field.string(max: 20),
  }),
  account: 'user',
  verify: (context, input) {
    final user = input['user']! as String;
    if (user == 'broken') throw StateError('the directory is down');
    return input['code'] == user.split('').reversed.join()
        ? Principal(user, roles: {if (user == 'ada') 'admin'})
        : null;
  },
);

void main() {
  Future<TestServer> start({
    List<AuthProvider> Function(Lahg app)? providers,
    Map<String, Object?> config = const {
      'protect': ['/account', '/account/*'],
    },
    void Function(Lahg app)? routes,
  }) => serveFiles(
    _files,
    plugins: PluginRegistry(log: (_) {})
      ..register(SessionPlugin())
      ..register(
        AuthPlugin(providers: providers ?? (_) => [_codes()]),
        config: config,
      ),
    routes: (app) {
      app.serverFunction(
        'who',
        access: Access.authenticated,
        input: Field.nothing(),
        handler: (context, _) => context.principal!.id,
      );
      routes?.call(app);
    },
  );

  const html = {'accept': 'text/html,*/*'};

  test('from the page that needs it to the form and back', () async {
    final server = await start();
    final ada = server.client();
    final sent = await ada.get('/account/keys?tab=2&x=a%26b', headers: html);
    expect(sent.status, 302);
    final login = Uri.parse(sent.header('location')!);
    expect(login.path, '/login');
    final next = login.queryParameters['next']!;
    expect(next, '/account/keys?tab=2&x=a%26b');

    final wrong = await ada.submit('/login', {
      'user': 'ada',
      'code': 'nope',
      'next': next,
    });
    expect(wrong.status, 303);
    final back = Uri.parse(wrong.header('location')!);
    expect(back.path, '/login');
    expect(back.queryParameters, {
      'problem': 'invalid_credentials',
      'next': next,
    });
    expect(ada.cookies, isEmpty);

    final right = await ada.submit('/login', {
      'user': 'ada',
      'code': 'ada',
      'next': next,
    });
    expect((right.status, right.header('location')), (303, next));
    expect((await ada.get(next, headers: html)).page.text, 'keys');
    expect((await ada.call('who')).data, 'ada');

    final cookies = {...ada.cookies};
    final out = await ada.submit('/logout', {});
    expect((out.status, out.header('location')), (303, '/'));
    expect(ada.cookies, isEmpty);
    // The old cookie is worth nothing any more.
    final thief = server.client()..cookies.addAll(cookies);
    expect((await thief.get('/account', headers: html)).status, 302);
  });

  test('JSON gets JSON', () async {
    final server = await start();
    final ada = server.client();
    final wrong = await ada.sendJson('POST', '/login', {
      'user': 'ada',
      'code': 'x',
    });
    expect(wrong.status, 401);
    expect(wrong.body, contains('invalid_credentials'));
    final invalid = await ada.sendJson('POST', '/login', {'user': 'ada'});
    expect(invalid.status, 422);
    final right = await ada.sendJson('POST', '/login', {
      'user': 'ada',
      'code': 'ada',
    });
    expect(right.json, {'id': 'ada'});
    expect((await ada.sendJson('POST', '/logout', {})).status, 204);
    expect((await ada.call('who')).status, 401);
  });

  test('guards what it was told to, however it is spelled', () async {
    final client = (await start()).client();
    for (final path in ['/', '/login', '/accounting']) {
      expect((await client.get(path, headers: html)).status, 200, reason: path);
    }
    for (final path in [
      '/account', '/account/', '/account/keys', '/account//keys', //
      '//account/keys', '/%61ccount/keys', '/x/../account/keys',
      '/account/index',
      '/account/nothing',
      '/Account',
      '/ACCOUNT/KEYS',
      '/views/account',
      '/VIEWS/account/keys',
      '/account.lah', '/account/keys.lah', '/account/index.lah',
    ]) {
      final answer = await client.get(path, headers: html);
      expect(answer.status, isNot(200), reason: path);
      expect(answer.body, isNot(contains('keys')), reason: path);
    }
    // Not a page: no detour.
    expect((await client.get('/account')).status, 401);
    expect((await client.sendJson('POST', '/account', {})).status, 401);
  });

  test('somebody else\'s site is no place to go next', () async {
    final server = await start();
    for (final next in [
      'https://evil.example/', '//evil.example', r'/\evil.example', //
      'javascript:alert(1)', 'account', ' /account', '/a\nb',
    ]) {
      final client = server.client();
      final wrong = await client.submit('/login', {
        'user': 'ada', 'code': 'x', 'next': next, //
      });
      expect(wrong.header('location'), '/login?problem=invalid_credentials');
      final right = await client.submit('/login', {
        'user': 'ada', 'code': 'ada', 'next': next, //
      });
      expect(right.header('location'), '/', reason: next);
    }
  });

  test('another site cannot sign a visitor in or out', () async {
    final client = (await start()).client();
    final answer = await client.submit(
      '/login',
      {'user': 'ada', 'code': 'ada'},
      headers: {'sec-fetch-site': 'cross-site'},
    );
    expect(answer.status, 403);
    expect(client.cookies, isEmpty);
  });

  test('guessing ends', () async {
    final server = await start();
    final client = server.client();
    Future<String?> attempt(String user, String code) async {
      final answer = await client.submit('/login', {
        'user': user,
        'code': code,
      });
      return Uri.parse(answer.header('location')!).queryParameters['problem'];
    }

    for (var i = 0; i < 10; i++) {
      expect(
        await attempt(i.isEven ? 'ada' : 'ADA', '$i'),
        'invalid_credentials',
      );
    }
    expect(await attempt('ada', 'ada'), 'too_many_attempts');
    expect(await attempt('bob', 'bob'), isNull);
  });

  test('a provider that fails is a failure, not a wrong password', () async {
    final client = (await start()).client();
    final answer = await client.submit('/login', {
      'user': 'broken',
      'code': '',
    });
    expect(answer.status, 500);
    expect(answer.body, isNot(contains('directory')));
  });

  test('several providers', () async {
    final server = await start(
      providers: (_) => [_codes(), _codes(id: 'other')],
    );
    final client = server.client();
    final other = await client.submit('/login', {
      'provider': 'other', 'user': 'bob', 'code': 'bob', //
    });
    expect(other.header('location'), '/');
    final unknown = await client.submit('/login', {
      'provider': 'none', 'user': 'bob', 'code': 'bob', //
    });
    expect(unknown.header('location'), '/login?problem=unknown_provider');
  });

  test('accounts in the database', () async {
    final server = await serveFiles(
      _files,
      plugins: PluginRegistry(log: (_) {})
        ..register(
          DatabasePlugin(
            migrations: (_) => [Migration.run('0001_users', AuthSchema.create)],
          ),
          config: {'url': 'sqlite::memory:'},
        )
        ..register(SessionPlugin())
        ..register(
          AuthPlugin(
            // Provided by the application, so created after all plugins.
            providers: (app) => [PasswordProvider(app.read<AuthService>())],
          ),
        ),
      routes: (app) => app
        ..provide<AuthService>((app) async {
          final auth = AuthService(
            app.read<Database>(),
            secret: 'test',
            rolesOf: (user) => ['member'],
          );
          await auth.register('ada@example.com', 'correct horse', name: 'Ada');
          return auth;
        })
        ..serverFunction(
          'me',
          access: Access.role('member'),
          input: Field.nothing(),
          handler: (context, _) => context.principal!.claims['name'],
        ),
    );
    final ada = server.client();
    for (final (email, password) in [
      ('ada@example.com', 'wrong'),
      ('nobody@example.com', 'correct horse'),
    ]) {
      final answer = await ada.submit('/login', {
        'email': email,
        'password': password,
      });
      expect(answer.header('location'), '/login?problem=invalid_credentials');
    }
    final right = await ada.submit('/login', {
      'email': ' Ada@example.com ',
      'password': 'correct horse',
    });
    expect(right.header('location'), '/');
    expect((await ada.call('me')).data, 'Ada');
  });

  test('requireSignIn with a rule of its own', () async {
    final server = await start(
      routes: (app) => app.get(
        '/admin',
        middleware: [requireSignIn(access: Access.role('admin'))],
        handler: (_, _) => const TextResult('secret'),
      ),
    );
    final bob = server.client();
    expect((await bob.get('/admin', headers: html)).status, 302);
    await bob.submit('/login', {'user': 'bob', 'code': 'bob'});
    expect((await bob.get('/admin', headers: html)).status, 403);
    final ada = server.client();
    await ada.submit('/login', {'user': 'ada', 'code': 'ada'});
    expect((await ada.get('/admin', headers: html)).body, 'secret');
  });

  group('refuses to start', () {
    for (final (what, config, message) in [
      (
        'when nobody could sign in',
        {
          'protect': ['/*'],
        },
        'nobody could sign in',
      ),
      ('with another site as home', {'home': '//evil.example'}, 'this site'),
      (
        'with paths that are none',
        {
          'protect': ['account'],
        },
        'starting with "/"',
      ),
    ]) {
      test(what, () async {
        await expectLater(
          startPlugins({
            SessionPlugin(): const {},
            AuthPlugin(providers: (_) => [_codes()]): config,
          }),
          throwsA(
            isA<PluginException>().having((e) => '$e', '', contains(message)),
          ),
        );
      });
    }

    test('without sessions', () async {
      await expectLater(
        startPlugins({
          AuthPlugin(providers: (_) => [_codes()]): const {},
        }),
        throwsA(isPluginException(PluginException.dependency)),
      );
    });

    test('without a provider, or with two of one name', () async {
      for (final providers in [
        <AuthProvider>[],
        [_codes(), _codes()],
      ]) {
        await expectLater(
          start(providers: (_) => providers),
          throwsA(predicate((e) => '$e'.contains('provider'))),
        );
      }
    });
  });

  test(
    'keeps to the lifecycle',
    () => checkPluginLifecycle(
      () => AuthPlugin(providers: (_) => [_codes()]),
      companions: () => [SessionPlugin()],
    ),
  );
}
