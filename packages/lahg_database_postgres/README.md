# lahg_database_postgres

PostgreSQL driver for [`lahg_database`](../lahg_database), on top of
[`package:postgres`](https://pub.dev/packages/postgres).

```dart
import 'package:lahg_database_postgres/lahg_database_postgres.dart';

final db = await PostgresDatabase.open(PostgresConfig.fromEnv());
final rows = await db.select('SELECT * FROM notes WHERE user_id = ?', [7]);
await db.close();
```

`open` connects once, so wrong settings fail at startup. After
`PostgresDatabase.register()`, `Database.connect('postgres://...')` works too.

## Configuration

`PostgresConfig.fromEnv()` reads `DATABASE_URL`, or `PGHOST`, `PGPORT`,
`PGDATABASE`, `PGUSER`, `PGPASSWORD` and `PGSSLMODE`.

| Setting | Default |
| --- | --- |
| `sslMode` (`?sslmode=`) | `verify-full`; `disable` for localhost |
| `maxConnections` (`?max_connections=`) | 10 |
| `connectTimeout` | 10 s |
| `queryTimeout` | 30 s |

`toString()` and error messages leave the password out.

## Differences from SQLite

- Statements outside a transaction run in parallel on any pooled connection.
- After a failed statement a transaction can only be rolled back, even if the
  error was caught. Wrap the statement in a nested `transaction` to carry on.
- An `int` does not fit a `TEXT` column. Bytes must be a `Uint8List`; any other
  list is an array.
- `NUMERIC` arrives as a `String`, timestamps as `DateTime`, `JSON` decoded.
- `?` is always a placeholder: write `jsonb_exists(col, 'key')` instead of the
  JSON operator `?`.
- There is no synchronous API. Pages get their data from the async data provider.

## Testing

```sh
docker run --rm -d -p 127.0.0.1:55432:5432 -e POSTGRES_PASSWORD=lahg postgres:16-alpine
LAHG_TEST_POSTGRES_URL=postgres://postgres:lahg@127.0.0.1:55432/postgres dart test
```

Every test works in a schema and role of its own and drops both. Without the
variable, tests that need a server are skipped.
