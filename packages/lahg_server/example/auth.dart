// Accounts and sessions: sign in and out, a protected endpoint, a protected
// server function.
//
//   dart run example/auth.dart
//   curl -c jar localhost:8080/api/me                         -> 401
//   curl -c jar -i localhost:8080/api/login \
//     -H 'content-type: application/json' \
//     -d '{"email": "ada@example.com", "password": "correct horse"}'
//   curl -b jar localhost:8080/api/me                         -> 200
//
// State-changing requests of a signed-in user also need the header
// X-Lahg-CSRF with the value the login answered in the same header.

import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';

final _credentials = Field.object({
  'email': Field.string(max: 200),
  'password': Field.string(max: 200),
});

Future<LahgServer> build({int port = 8080}) async {
  final db = SqliteDatabase.memory();
  await Migrator(db, [
    Migration.run('0001_users', AuthSchema.create),
    DatabaseSessionStore.migration('0002_sessions'),
  ]).migrate();

  final auth = AuthService(
    db,
    secret: randomToken(), // from the environment in a real application
    rolesOf: (user) => [if (user['email'] == 'ada@example.com') 'admin'],
  );
  await auth.register('ada@example.com', 'correct horse', name: 'Ada');
  await auth.register('bob@example.com', 'battery staple', name: 'Bob');

  return LahgServer(
    root: 'example',
    views: 'views',
    port: port,
    onStop: db.close,
    routes: (lahg) => lahg
      ..useSessions(
        SessionManager(
          store: DatabaseSessionStore(db),
          // A removed account or role takes effect with the next request.
          loadPrincipal: auth.principalById,
        ),
      )
      ..api('/api', (api) {
        api
          ..post(
            '/login',
            handler: (request, _) async {
              final context = request.context;
              final input = await context.validBody(_credentials);
              final user = await auth.login(
                input['email']! as String,
                input['password']! as String,
                address: request.connectionInfo?.remoteAddress.address ?? '',
              );
              await context.session.signIn(await auth.principalOf(user));
              return JsonResult({'name': user['name']});
            },
          )
          ..post(
            '/logout',
            handler: (request, _) async {
              await request.context.session.signOut();
              return const EmptyResult();
            },
          )
          ..get(
            '/me',
            middleware: [authorize(Access.authenticated)],
            handler: (request, _) =>
                JsonResult(request.context.principal!.claims),
          );
      })
      ..serverFunction(
        'admin.userCount',
        access: Access.role('admin'),
        input: Field.nothing(),
        handler: (context, _) async =>
            (await db.select('SELECT COUNT(*) AS n FROM users')).single['n'],
      ),
  );
}

Future<void> main() async {
  final server = await (await build()).start();
  print('http://localhost:${server.port}/api/me');
}
