# lahg_db

A database in a LAHG application: configuration, a connection that waits for a
database still starting, migrations at start, a health check. It exports
[`lahg_database`](../lahg_database), which has the `Database` interface, SQLite,
`Migrator` and `Repository`. There is no ORM: you write SQL.

```dart
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';

PluginRegistry createPlugins() => PluginRegistry(environment: Platform.environment)
  ..register(
    DatabasePlugin(migrations: (dialect) => [
      Migration.sql('0001_notes', 'CREATE TABLE notes (body TEXT NOT NULL)'),
    ]),
  );

final server = LahgServer(
  root: 'app',
  plugins: createPlugins(),
  health: HealthChecks(checks: {'database': databaseAnswers}),
  routes: (app) => app.get('/notes', handler: (request, _) async {
    final database = request.context.read<Database>();
    return JsonResult(await database.select('SELECT body FROM notes'));
  }),
);
```

## `DatabasePlugin` (`lahg.db`)

| Setting | Environment | Default |
|---|---|---|
| `url` (secret) | `DATABASE_URL` | required |
| `connectAttempts` | `DATABASE_CONNECT_ATTEMPTS` | 5 |
| `migrate` | `DATABASE_MIGRATE` | `true` |

The database opens when the server starts and closes after the last request.
Services of the application are created later and can use it. If it cannot be
opened or migrated, the server does not start.

With `migrate: false` the server refuses to start while migrations are missing.
Migrations that delete data are never applied by the plugin; run them with
`Migrator(...).migrate(allowDestructive: true)`.

Other packages that need tables (`DatabaseSessionStore.migration(id)`,
`AuthSchema.create`) leave the migration's id to you, because ids decide the order.

## PostgreSQL

SQLite is built in. For PostgreSQL add `lahg_database_postgres` and register it
before the server starts:

```dart
PostgresDatabase.register();   // now postgres://user:password@host/name works
```

## Without the plugin

```dart
final database = await openDatabase(DatabaseConfig.fromEnv(Platform.environment));
```

`openDatabase` tries again when a server cannot be reached, waiting twice as long
each time. A file that cannot be opened or a driver that is not registered fails at
once.

## Conflicts

`database.retryTransaction(body)` is `transaction(body)`, repeated (three times in
all) when it lost against a concurrent one. What `body` does outside the database
must bear being repeated.

## Errors

| | |
|---|---|
| `ConfigurationError` `LAHG_DB1002` | address missing or malformed, driver unknown |
| `DatabaseException` `LAHG_DB1001` | everything the database reports, by `kind` |

Neither contains the address, which may hold a password. `DatabaseConfig.url` is a
`ServerOnly` value. Code for the browser that imports this package does not
compile.

Run `dart run example/notes.dart`.
