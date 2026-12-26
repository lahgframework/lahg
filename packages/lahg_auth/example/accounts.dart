import 'dart:io';

import 'package:lahg_auth/lahg_auth.dart';
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

/// Accounts with a password, sessions in a database, and a page only for
/// those who signed in:
///
///     dart run example/accounts.dart
///
/// The pages are in `example/accounts/views`.
LahgServer build({
  int port = 8080,
  String database = 'sqlite::memory:',
  Directory? root,
}) => LahgServer(
  root: root ?? Directory.fromUri(Platform.script.resolve('accounts')),
  port: port,
  views: 'views',
  plugins: PluginRegistry()
    ..register(
      DatabasePlugin(
        migrations: (dialect) => [
          Migration.run('0001_users', AuthSchema.create),
          DatabaseSessionStore.migration('0002_sessions'),
        ],
      ),
      config: {'url': database},
    )
    ..register(
      SessionPlugin(store: (app) => DatabaseSessionStore(app.read<Database>())),
    )
    ..register(
      AuthPlugin(
        providers: (app) => [PasswordProvider(app.read<AuthService>())],
      ),
      config: {
        'home': '/account',
        'protect': ['/account'],
      },
    ),
  data: (page, params, query) => {
    'email': LahgContext.current?.principal?.claims['email'],
  },
  routes: (app) => app
    ..provide<AuthService>(
      // Outside of an example the secret comes from the environment.
      (app) => AuthService(app.read<Database>(), secret: randomToken()),
    )
    ..post(
      '/register',
      middleware: [rateLimit(max: 20, window: const Duration(hours: 1))],
      handler: (request, _) async {
        final context = request.context;
        final auth = context.read<AuthService>();
        final input = await context.validBody(_account);
        final user = await auth.register(
          input['email']! as String,
          input['password']! as String,
        );
        await context.session.signIn(await auth.principalOf(user));
        return const RedirectResult('/account', status: HttpStatus.seeOther);
      },
    ),
);

final _account = Field.object({
  'email': Field.email(),
  'password': Field.string(min: 8, max: 200),
});

Future<void> main() async {
  final http = await build().start();
  print('http://localhost:${http.port}');
}
