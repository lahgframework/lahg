import 'dart:io';

import 'package:lahg_auth/lahg_auth.dart';
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

import 'books.dart';
import 'house_rules.dart';

/// The plugins of the application. The server calls this, and `lahg build`,
/// `lahg dev` and `lahg analyze` do for those that concern compiling.
PluginRegistry createPlugins([
  Map<String, String>? environment,
]) => PluginRegistry(environment: environment ?? Platform.environment)
  ..register(HouseRules())
  ..register(
    DatabasePlugin(
      migrations: (dialect) => [
        Migration.run('0001_users', AuthSchema.create),
        DatabaseSessionStore.migration('0002_sessions'),
        Books.migration(dialect),
      ],
    ),
  )
  ..register(
    SessionPlugin(store: (app) => DatabaseSessionStore(app.read<Database>())),
  )
  ..register(
    AuthPlugin(providers: (app) => [PasswordProvider(app.read<AuthService>())]),
    config: {
      'home': '/books',
      'protect': ['/books', '/books/*'],
    },
  );
