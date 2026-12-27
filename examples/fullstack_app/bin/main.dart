// Run from the repository root:
//
//   dart run examples/fullstack_app/bin/main.dart
//
// Environment:
//   APP_SECRET     key protecting stored bearer tokens; required in production
//   DATABASE_URL   postgres://...; without it SQLite in examples/fullstack_app/data
//   PORT           8080 by default

import 'dart:async';
import 'dart:io';

import 'package:lahg_database_postgres/lahg_database_postgres.dart';
import 'package:lahg_fullstack_app/app.dart';
import 'package:lahg_render/lahg_render.dart';
import 'package:lahg_server/lahg_server.dart';

const _root = 'examples/fullstack_app';

Future<void> main() async {
  final env = Platform.environment;
  final runtime = ClientRuntime();
  await runtime.ensureBuilt();

  final server = createApp(
    root: _root,
    port: int.parse(env['PORT'] ?? '8080'),
    secret: ServerOnly(env['APP_SECRET'] ?? randomToken()),
    clientRuntime: runtime.artifact.path,
    openDatabase: () => env.containsKey('DATABASE_URL')
        ? PostgresDatabase.open(PostgresConfig.fromEnv(env))
        : SqliteDatabase.open('$_root/data/app.db', foreignKeys: true),
  );
  final http = await server.start();
  print('http://localhost:${http.port}');

  // Ctrl+C: answer what is running, then close the database.
  late final StreamSubscription<ProcessSignal> signals;
  signals = ProcessSignal.sigint.watch().listen((_) async {
    await signals.cancel();
    await server.stop();
  });
}
