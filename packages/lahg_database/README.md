# lahg_database

Pluggable persistence for lahg applications: a **thin async `Database`
interface** with a **built-in SQLite driver**, migrations and an optional
repository class. PostgreSQL is a package of its own,
[`lahg_database_postgres`](../lahg_database_postgres).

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
`close`, and `executeScript` for schema files. No query builder and no ORM:
drivers own their SQL dialect (`db.dialect`) and applications keep full control
of their queries. `execute` returns the number of changed rows.

## Transactions

```dart
await db.transaction((tx) async {
  await tx.execute('UPDATE accounts SET balance = balance - ? WHERE id = ?', [10, 1]);
  await tx.execute('UPDATE accounts SET balance = balance + ? WHERE id = ?', [10, 2]);
});
```

It commits when the callback returns and rolls back when it throws. Calls on
`db` itself inside the callback join the transaction, so repositories need no
handle. A nested `transaction` is a savepoint that rolls back alone. `tx` is
unusable once the transaction has ended.

## Migrations

```dart
await Migrator(db, [
  Migration.sql('0001_notes', 'CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT)'),
  Migration.run('0002_import', (db) async { ... }),
]).migrate();
```

`Migration.fromDirectory(Directory('migrations'))` reads `*.sql` files.

- Applied ids are recorded in `lahg_migrations`; each migration runs once, in
  the order of its id, in one transaction with its record.
- `migrate()` refuses to run when an applied migration was edited or removed, or
  a new one sorts before one already applied. `status()` shows why.
- SQL containing `DROP`, `TRUNCATE` or `DELETE FROM` needs
  `migrate(allowDestructive: true)`. Mark a Dart migration that deletes data
  with `destructive: true`; it cannot be detected.
- Several instances may start at once. The others wait for the one migrating, no
  longer than the driver's query timeout.
- There are no down migrations: write a new one.

## Repositories

```dart
class Notes extends Repository<Note> {
  Notes(super.database) : super(table: 'notes');

  @override
  Note fromRow(Map<String, Object?> row) =>
      Note(id: row['id']! as int, body: row['body']! as String);
}

final note = await notes.insert({'user_id': 7, 'body': 'Hi'});
await notes.update(note.id, {'body': 'Hello'}, where: {'user_id': 7});
await notes.list(where: {'user_id': 7}, orderBy: 'id', descending: true, limit: 20);
```

Also `find`, `findBy`, `count`, `delete` and `query` for your own SQL. Putting
the owner into `where:` makes the ownership check part of the statement.

## Errors

Drivers throw `DatabaseException` with a `kind` (`uniqueViolation`,
`foreignKeyViolation`, `notNullViolation`, `checkViolation`, `conflict`,
`connection`, `timeout`, `other`). `isRetryable` is true for a transaction that
lost against a concurrent one. The message names tables and columns but never
values; `cause` is the driver's own error and may contain them.

## Adding a driver

Implement `Database` and register its URL scheme with
`Database.register('mysql', open)`. `test/contract.dart` holds the tests every
driver must pass.

## SQLite notes

* SQLite is **bundled** by the [`sqlite3`](https://pub.dev/packages/sqlite3)
  package (native libraries ship with the pub package): no system
  installation, no build configuration, Windows/macOS/Linux/web supported.
* `SqliteDatabase.open(path)` creates the parent directory and the file;
  `.memory()` keeps everything in memory. SQLite ignores foreign keys unless
  opened with `foreignKeys: true`.
* `SqliteDatabase.openIn(directory, name)` is for names that come from users: it
  refuses any that would leave the directory.
* In `sqlite:` URLs, `%20` and other escapes are decoded.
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
dart test                 # from packages/lahg_database
dart run test/test.dart
dart run example/sqlite.dart
```
