import 'dart:async';

import 'sqlite.dart';

/// Opens a database [url] for a driver scheme registered via [Database.register].
typedef DatabaseFactory = Database Function(String url);

/// SQL flavour of a [Database], for the few statements that differ.
enum SqlDialect { sqlite, postgres }

/// The persistence contract every lahg driver implements.
///
/// Deliberately thin: connect, select, execute, transaction, close. No query
/// builder and no ORM — the driver owns its SQL dialect, and applications keep
/// full control of their queries. `Migrator` and `Repository` are optional
/// helpers on top of it.
///
/// Failures reported by the database arrive as `DatabaseException`.
///
/// The contract is **always asynchronous**. SQLite happens to be synchronous
/// (and its driver offers sync methods for lahg's synchronous page render),
/// but a Postgres driver speaks to a network socket and can never be sync.
/// Designing the interface async-first is what keeps future drivers pluggable
/// without breaking changes.
abstract class Database {
  /// The SQL flavour this database speaks.
  SqlDialect get dialect;

  /// Runs [sql] and returns every row as a map keyed by column name.
  ///
  /// Positional `?` placeholders are bound from [params]. Values always go
  /// there, never into [sql]: that is what rules out SQL injection.
  Future<List<Map<String, Object?>>> select(
    String sql, [
    List<Object?> params = const [],
  ]);

  /// Runs a statement that produces no rows (INSERT/UPDATE/DELETE/DDL) and
  /// returns how many rows it changed (`0` for DDL).
  Future<int> execute(String sql, [List<Object?> params = const []]);

  /// Runs several statements separated by `;`, without parameters — schema
  /// files and migrations. Not atomic unless called inside [transaction].
  Future<void> executeScript(String sql);

  /// Runs [body] inside a transaction: commits on success, rolls back when
  /// [body] throws, and rethrows its error.
  ///
  /// * [body] receives the transaction's own handle, unusable once the
  ///   transaction ended.
  /// * Calls on this database made *inside* [body], however deep, join the
  ///   transaction as well — a repository needs no handle passed to it, and
  ///   no statement can end up on another connection by accident.
  /// * Calling [transaction] inside [body] nests: the inner one is a savepoint
  ///   that rolls back alone when it throws.
  Future<T> transaction<T>(Future<T> Function(Database tx) body);

  /// Closes the connection. Using the database afterwards is an error.
  Future<void> close();

  // ---------------------------------------------------------------------------
  // Driver registry
  // ---------------------------------------------------------------------------

  static final Map<String, DatabaseFactory> _drivers =
      <String, DatabaseFactory>{};
  static bool _builtinsRegistered = false;

  /// Registers [factory] for [scheme] (`postgres`, `mysql`, ...).
  ///
  /// Driver packages document the call that registers them, e.g.
  /// `PostgresDatabase.register()`.
  static void register(String scheme, DatabaseFactory factory) {
    _drivers[scheme] = factory;
  }

  /// Opens [url] with the driver registered for its scheme:
  ///
  /// * `sqlite:data/todos.db` — bundled SQLite file (built in)
  /// * `postgres://user:pass@host:5432/app` — a registered driver
  ///
  /// Throws [FormatException] when no driver knows the scheme.
  static Database connect(String url) {
    _registerBuiltins();
    final scheme = Uri.parse(url).scheme;
    final factory = _drivers[scheme];
    if (factory == null) {
      final known = _drivers.keys.isEmpty ? '(none)' : _drivers.keys.join(', ');
      throw FormatException(
        // Not the URL itself: it may carry a password.
        'no database driver registered for scheme "$scheme" (known: $known)',
      );
    }
    return factory(url);
  }

  static void _registerBuiltins() {
    if (_builtinsRegistered) return;
    _builtinsRegistered = true;
    _drivers['sqlite'] = SqliteDatabase.openUrl;
  }
}
