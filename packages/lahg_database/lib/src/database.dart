import 'dart:async';

import 'sqlite.dart';

/// Opens a database [url] for a driver scheme registered via [Database.register].
typedef DatabaseFactory = Database Function(String url);

/// The persistence contract every lahg driver implements.
///
/// Deliberately thin: connect, select, execute, transaction, close. No query
/// builder, no ORM, no migrations — the driver owns its SQL dialect, and
/// applications keep full control of their queries.
///
/// The contract is **always asynchronous**. SQLite happens to be synchronous
/// (and its driver offers sync methods for lahg's synchronous page render),
/// but a Postgres driver speaks to a network socket and can never be sync.
/// Designing the interface async-first is what keeps future drivers pluggable
/// without breaking changes.
abstract class Database {
  /// Runs [sql] and returns every row as a map keyed by column name.
  ///
  /// Positional `?` placeholders are bound from [params].
  Future<List<Map<String, Object?>>> select(
    String sql, [
    List<Object?> params = const [],
  ]);

  /// Runs a statement that produces no rows (INSERT/UPDATE/DELETE/DDL).
  Future<void> execute(String sql, [List<Object?> params = const []]);

  /// Runs [body] inside a transaction: commits on success, rolls back when
  /// [body] throws. [body] receives the transaction handle (usually the same
  /// connection, scoped to the open transaction).
  Future<T> transaction<T>(Future<T> Function(Database tx) body);

  /// Closes the connection. Using the database afterwards is an error.
  Future<void> close();

  // ---------------------------------------------------------------------------
  // Driver registry
  // ---------------------------------------------------------------------------

  static final Map<String, DatabaseFactory> _drivers = <String, DatabaseFactory>{};
  static bool _builtinsRegistered = false;

  /// Registers [factory] for [scheme] (`postgres`, `mysql`, ...).
  ///
  /// Applications normally never call this — driver packages register
  /// themselves on first use of [connect].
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
      final known = _drivers.keys.isEmpty
          ? '(none)'
          : _drivers.keys.join(', ');
      throw FormatException(
        'no database driver registered for scheme "$scheme" in "$url" '
        '(known: $known)',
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
