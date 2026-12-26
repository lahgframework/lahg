import 'dart:async';

import 'package:lahg_core/lahg_core.dart';
import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart'
    show Lahg, ServerExtensions, ServerPlugin;

import 'config.dart';
import 'open.dart';

/// Opens the database when the server starts, brings its schema up to date,
/// and closes it after the last request.
///
/// ```dart
/// plugins.register(
///   DatabasePlugin(migrations: (dialect) => [Notes.migration(dialect)]),
///   config: {'url': 'sqlite:data/app.db'},
/// );
/// ```
///
/// Handlers and services get it with `read<Database>()`.
///
/// | setting | environment | |
/// |---|---|---|
/// | `url` | `DATABASE_URL` | required |
/// | `connectAttempts` | `DATABASE_CONNECT_ATTEMPTS` | 5 |
/// | `migrate` | `DATABASE_MIGRATE` | `true` |
///
/// With `migrate: false` the server does not start while there are
/// migrations to apply. Migrations that delete data are never applied here;
/// run them with a [Migrator] of your own.
class DatabasePlugin extends LahgPlugin with ServerPlugin {
  DatabasePlugin({this.migrations});

  /// The migrations of the application, in the flavour of the database.
  final Iterable<Migration> Function(SqlDialect dialect)? migrations;

  static const String id = 'lahg.db';

  @override
  PluginInfo get info => const PluginInfo(
    id: id,
    version: '0.1.0',
    description: 'Opens and migrates the database of the application.',
  );

  @override
  PluginConfigSchema get configSchema => const PluginConfigSchema({
    'url': PluginSetting.secret(
      required: true,
      env: 'DATABASE_URL',
      description: 'sqlite:data/app.db, postgres://user:password@host/name',
    ),
    'connectAttempts': PluginSetting.integer(
      defaultValue: 5,
      min: 1,
      max: 100,
      env: 'DATABASE_CONNECT_ATTEMPTS',
    ),
    'migrate': PluginSetting.boolean(
      defaultValue: true,
      env: 'DATABASE_MIGRATE',
    ),
  });

  late void Function(String message) _log;
  late DatabaseConfig _config;

  @override
  void initialize(PluginContext context) {
    _log = context.log;
    _config = DatabaseConfig(
      config.secret('url')!.value,
      connectAttempts: config.integer('connectAttempts'),
    );
  }

  @override
  void install(ServerExtensions server) => server.provide<Database>(
    (_) => _open(),
    dispose: (database) => database.close(),
  );

  Future<Database> _open() async {
    final database = await openDatabase(_config, log: _log);
    try {
      final migrator = Migrator(
        database,
        migrations?.call(database.dialect) ?? const [],
      );
      if (config.boolean('migrate')) {
        final applied = await migrator.migrate();
        if (applied.isNotEmpty) _log('migrated: ${applied.join(', ')}');
      } else {
        final open = [
          for (final migration in await migrator.status())
            if (migration.appliedAt == null) migration.id,
        ];
        if (open.isNotEmpty) {
          throw MigrationException(
            'the database lacks ${open.join(', ')}, and migrate is off',
          );
        }
      }
      return database;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }
}

/// A check for `HealthChecks`: whether the database answers.
///
/// ```dart
/// LahgServer(health: HealthChecks(checks: {'database': databaseAnswers}), ...)
/// ```
FutureOr<bool> databaseAnswers(Lahg app) async {
  await app.read<Database>().select('SELECT 1');
  return true;
}
