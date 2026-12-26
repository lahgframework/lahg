/// A database as part of a LAHG application.
///
/// The interface, SQLite, migrations and repositories come from
/// `lahg_database`, which this library exports. Added here is what an
/// application needs around them: [DatabaseConfig], [openDatabase] with
/// patience for a database that is still starting, [DatabasePlugin], and
/// [TransactionRetry.retryTransaction].
///
/// PostgreSQL is a package of its own: call `PostgresDatabase.register()`
/// from `lahg_database_postgres` first.
///
/// For the server only. A browser program that reaches this package does not
/// compile.
library;

export 'package:lahg_database/lahg_database.dart';

export 'src/config.dart';
export 'src/open.dart';
export 'src/plugin.dart';
