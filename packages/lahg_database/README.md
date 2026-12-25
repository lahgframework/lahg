# lahg_database

Pluggable persistence for lahg applications: a **thin async `Database`
interface** with a **built-in SQLite driver**. Postgres and other drivers plug
in later without touching application code.

```dart
import 'package:lahg_database/lahg_database.dart';

final db = Database.connect('sqlite:data/todos.db');
await db.execute(
  'CREATE TABLE IF NOT EXISTS todos ('
  'id INTEGER PRIMARY KEY AUTOINCREMENT, judul TEXT NOT NULL, selesai INTEGER)',
);
await db.execute('INSERT INTO todos (judul, selesai) VALUES (?, 0)', ['halo']);
final rows = await db.select('SELECT * FROM todos WHERE selesai = ?', [0]);
```

## Why two APIs?

| | For | Methods |
|---|---|---|
| **Async contract** (`Database`) | request handlers, any driver | `select`, `execute`, `transaction`, `close` |
| **Sync API** (`SqliteDatabase`) | lahg's *synchronous* page render path | `selectSync`, `executeSync`, `transactionSync` |

lahg pages render synchronously — a page reads its rows where `await` is not
available — so the SQLite driver offers sync methods next to the async
contract. Handlers may use either side.

## The interface is async on purpose

SQLite is synchronous, but Postgres speaks to a network socket and never can
be. The contract is therefore **async-first**: a sync contract would lock out
every remote driver forever, while an async one costs the SQLite driver only a
trivial wrapper. That single decision is what keeps drivers pluggable.

The interface stays deliberately thin — `select`, `execute`, `transaction`,
`close`. No query builder, no ORM, no migrations: drivers own their SQL
dialect and applications keep full control of their queries.

## Adding a driver

```dart
class PostgresDatabase implements Database { ... }

Database.register('postgres', (url) => PostgresDatabase.connect(url));
// or in a lahg_database_postgres package, on first connect:
Database.connect('postgres://user:pass@host:5432/app');
```

Applications only ever touch the URL passed to `Database.connect` — switching
drivers is a one-line change, never a breaking one.

## SQLite notes

* SQLite is **bundled** by the [`sqlite3`](https://pub.dev/packages/sqlite3)
  package (native libraries ship with the pub package): no system
  installation, no build configuration, Windows/macOS/Linux/web supported.
* `SqliteDatabase.open(path)` creates the parent directory and the file.
* Positional `?` parameters are supported by both `select` and `execute`.
* The async `transaction` serializes on the connection, and async `select` /
  `execute` calls from other requests wait until it has ended — nobody else's
  write can be lost in its rollback.
* `transaction` inside a transaction nests as a savepoint.
* `executeSync` cannot wait, so it throws a `StateError` while another
  caller's async transaction is open. `selectSync` stays available, and may
  see that transaction's uncommitted rows.
* Transactions roll back automatically when the callback throws.

## Testing

```sh
dart run test/test.dart   # from packages/lahg_database
```
