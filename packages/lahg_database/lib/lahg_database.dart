/// Pluggable persistence for lahg applications.
///
/// The package is deliberately split into two ideas:
///
/// * [Database] — a **thin, always-asynchronous** driver interface with a
///   registry ([Database.connect], [Database.register]). Async-first is the
///   key extensibility decision: a SQLite driver can serve sync calls
///   trivially, but a network driver (Postgres) can never be synchronous, so
///   a sync contract would lock out every remote driver forever.
/// * [SqliteDatabase] — the built-in driver. SQLite is bundled by the
///   `sqlite3` package (no external installation) and additionally exposes a
///   **synchronous** API (`selectSync`, `executeSync`, `transactionSync`)
///   because lahg pages render synchronously and read rows in the render path.
///
/// ```dart
/// final db = Database.connect('sqlite:data/app.db');
/// await db.execute('CREATE TABLE IF NOT EXISTS notes (id INTEGER PRIMARY KEY, body TEXT)');
/// await db.execute('INSERT INTO notes (body) VALUES (?)', ['hello']);
/// final rows = await db.select('SELECT * FROM notes');
/// ```
///
/// Adding a driver later (e.g. `lahg_database_postgres`) means implementing
/// [Database] and calling `Database.register('postgres', ...)` — no breaking
/// change for applications, which only touch the URL passed to
/// [Database.connect].
library;

export 'src/database.dart';
export 'src/sqlite.dart';
