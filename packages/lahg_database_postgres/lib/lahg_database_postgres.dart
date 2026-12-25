/// PostgreSQL driver for `package:lahg_database`.
///
/// ```dart
/// final db = await PostgresDatabase.open(PostgresConfig.fromEnv());
/// final rows = await db.select('SELECT * FROM notes WHERE user_id = ?', [7]);
/// await db.close();
/// ```
///
/// The contract is that of [Database]. Where PostgreSQL differs from SQLite:
///
/// * Statements outside a transaction run on any connection of the pool, so
///   they run in parallel; SQLite runs them one after another.
/// * After a failed statement a transaction can only be rolled back, even if
///   the error was caught. Wrap the statement in a nested `transaction` to
///   carry on.
/// * Parameters are typed by the server: an `int` does not fit a `TEXT`
///   column. Bytes must be a `Uint8List`; any other list is an array.
/// * `NUMERIC` arrives as a `String`, dates and timestamps as `DateTime`,
///   `JSON` decoded.
/// * `?` is always a placeholder. Write `jsonb_exists(col, 'key')` instead of
///   the JSON operator `?`.
library;

export 'package:lahg_database/lahg_database.dart';

export 'src/config.dart';
export 'src/postgres.dart';
