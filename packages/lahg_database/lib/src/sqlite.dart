import 'dart:io';

import 'package:sqlite3/sqlite3.dart' as sql;

import 'database.dart';

/// Built-in SQLite driver for [Database].
///
/// SQLite is bundled by the `sqlite3` package (native libraries ship with
/// the pub package — no system installation, no build configuration), which
/// makes `sqlite:` the zero-setup default for lahg applications.
///
/// Besides the asynchronous [Database] contract, this driver exposes a
/// **synchronous** API — `selectSync`, `executeSync`, `transactionSync` —
/// because lahg pages render synchronously: a page reads its rows inside the
/// render path where awaiting is not available. Request handlers are free to
/// use either side.
///
/// ```dart
/// final db = SqliteDatabase.open('data/todos.db');
/// final rows = db.selectSync('SELECT * FROM todos WHERE selesai = ?', [0]);
/// ```
class SqliteDatabase implements Database {
  SqliteDatabase._(this._db, this.path);

  /// Opens (creating when missing) the database file at [path] and returns a
  /// ready connection.
  factory SqliteDatabase.open(String path) {
    final file = File(path);
    if (file.parent.path.isNotEmpty) {
      file.parent.createSync(recursive: true);
    }
    return SqliteDatabase._(sql.sqlite3.open(path), path);
  }

  /// Driver entry point for `Database.connect('sqlite:path/to.db')`.
  factory SqliteDatabase.openUrl(String url) {
    final path = Uri.parse(url).path;
    if (path.isEmpty) {
      throw FormatException('sqlite url must carry a file path: "$url"');
    }
    return SqliteDatabase.open(path);
  }

  /// The file path this connection was opened with.
  final String path;

  final sql.Database _db;

  // ---------------------------------------------------------------------------
  // Synchronous API — for lahg's synchronous page render path
  // ---------------------------------------------------------------------------

  /// Synchronous [select]: runs [sql] and returns rows keyed by column name.
  List<Map<String, Object?>> selectSync(
    String sql, [
    List<Object?> params = const [],
  ]) {
    final result = _db.select(sql, params);
    return <Map<String, Object?>>[
      for (final row in result) _rowToMap(row),
    ];
  }

  /// Synchronous [execute] for statements that produce no rows.
  void executeSync(String sql, [List<Object?> params = const []]) {
    _db.execute(sql, params);
  }

  /// Synchronous transaction: [body] runs between BEGIN/COMMIT, rolling back
  /// when it throws. Because [body] never yields, no other request can
  /// interleave statements on this connection while it runs.
  T transactionSync<T>(T Function(SqliteDatabase tx) body) {
    executeSync('BEGIN');
    try {
      final value = body(this);
      executeSync('COMMIT');
      return value;
    } catch (error) {
      _rollback();
      rethrow;
    }
  }

  static Map<String, Object?> _rowToMap(sql.Row row) =>
      Map<String, Object?>.from(row);

  // ---------------------------------------------------------------------------
  // Database (async contract)
  // ---------------------------------------------------------------------------

  @override
  Future<List<Map<String, Object?>>> select(
    String sql, [
    List<Object?> params = const [],
  ]) async =>
      selectSync(sql, params);

  @override
  Future<void> execute(String sql, [List<Object?> params = const []]) async {
    executeSync(sql, params);
  }

  /// Serializes transactions on this connection: the handle is shared, so a
  /// second transaction must wait for the first one to commit or roll back
  /// instead of interleaving statements inside it.
  @override
  Future<T> transaction<T>(Future<T> Function(Database tx) body) {
    final result = _tail.then((_) => _runTransaction(body));
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<T> _runTransaction<T>(Future<T> Function(Database tx) body) async {
    executeSync('BEGIN');
    try {
      final value = await body(this);
      executeSync('COMMIT');
      return value;
    } catch (error) {
      _rollback();
      rethrow;
    }
  }

  Future<void> _tail = Future<void>.value();

  void _rollback() {
    try {
      executeSync('ROLLBACK');
    } catch (_) {
      // Already rolled back by SQLite (e.g. a failed statement auto-rolls a
      // transaction) — nothing left to undo.
    }
  }

  @override
  Future<void> close() async {
    _db.close();
  }
}
