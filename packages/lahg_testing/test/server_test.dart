import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

class _Counter extends LahgPlugin with ServerPlugin {
  _Counter({this.leaky = false});

  /// Whether it forgets to let go.
  final bool leaky;
  bool _busy = false;

  @override
  PluginInfo get info => const PluginInfo(
    id: 'test.counter',
    version: '1.0.0',
    description: 'Counts.',
  );

  @override
  PluginConfigSchema get configSchema => const PluginConfigSchema({
    'from': PluginSetting.integer(defaultValue: 0, min: 0, env: 'FROM'),
  });

  @override
  void initialize(PluginContext context) {
    if (_busy) throw StateError('already running');
    _busy = true;
    context.log('counting');
  }

  @override
  void dispose() => _busy = leaky && _busy;

  @override
  void install(ServerExtensions server) => server.route(
    '/count',
    handler: (_, _) => JsonResult(config.integer('from')),
  );
}

void main() {
  test('a client keeps cookies and the CSRF token', () async {
    final server = await serveFiles(
      {
        'views/index.lah':
            'function Page() { return <p>Hi</p>; }\nexport default Page;',
      },
      routes: (app) => app
        ..useSessions(SessionManager(store: MemorySessionStore()))
        ..post(
          '/enter',
          handler: (request, _) async {
            final form = await request.context.form();
            await request.context.session.signIn(Principal(form['name']!));
            return const RedirectResult('/', status: 303);
          },
        )
        ..serverFunction(
          'whoami',
          access: Access.authenticated,
          input: Field.nothing(),
          handler: (context, _) => context.principal!.id,
        )
        ..serverFunction(
          'double',
          access: Access.public,
          input: Field.object({'n': Field.integer()}),
          handler: (_, input) => (input['n']! as int) * 2,
        ),
    );
    final ada = server.client();
    expect((await ada.call('whoami')).status, 401);
    final entered = await ada.submit('/enter', {'name': 'ada'});
    expect((entered.status, entered.header('location')), (303, '/'));
    expect(ada.cookies, hasLength(1));
    expect((await ada.call('whoami')).data, 'ada');
    expect((await ada.call('double', {'n': 4})).data, 8);
    final wrong = await ada.call('double', {'n': 'x'});
    expect(wrong.status, 422);
    expect(() => wrong.data, throwsA(isA<TestFailure>()));
    expect((await ada.get('/')).page.text, 'Hi');
    // Somebody else is somebody else, and no token means no access.
    expect((await server.client().call('whoami')).status, 401);
    ada.csrfToken = null;
    expect((await ada.call('whoami')).status, 403);
  });

  test('plugins start with their settings and are part of a server', () async {
    final log = <String>[];
    final plugins = await startPlugins(
      {
        _Counter(): {'from': 3},
      },
      environment: {'FROM': '9'},
      log: log.add,
    );
    expect(plugins.stateOf('test.counter'), PluginState.active);
    expect(log, ['[test.counter] counting']);
    final server = await serveFiles({}, plugins: plugins);
    expect((await server.client().get('/count')).json, 3);
  });

  test('settings that do not fit are found out', () async {
    await expectLater(
      startPlugins({
        _Counter(): {'from': -1},
      }),
      throwsA(isPluginException(PluginException.configuration)),
    );
  });

  test('the lifecycle of a plugin', () async {
    await checkPluginLifecycle(_Counter.new);
    await expectLater(
      checkPluginLifecycle(() => _Counter(leaky: true)),
      throwsA(isPluginException(PluginException.initialization)),
    );
  });
}
