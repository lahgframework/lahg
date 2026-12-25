import 'dart:async';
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
    return <Map<String, Object?>>[for (final row in result) _rowToMap(row)];
  }

  /// Synchronous [execute] for statements that produce no rows.
  ///
  /// Throws [StateError] while an async [transaction] started elsewhere is
  /// open: this method cannot wait for it, and the write would silently
  /// become part of it. Use [execute] where the two can meet.
  void executeSync(String sql, [List<Object?> params = const []]) {
    if (_active != null && _own == null) {
      throw StateError(
        'executeSync during an async transaction of another caller: '
        'use the async execute(), which waits for it',
      );
    }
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

  // One connection has one transaction at a time, and every statement on it
  // joins whatever is open. So while a transaction is open or queued, work
  // that does not belong to it waits its turn: joining would lose the write
  // when somebody else's transaction rolls back.
  //
  // What belongs to a transaction is decided by zone: its body runs in a
  // zone carrying the [_Transaction], which every await inside inherits.

  /// The transaction currently open on the connection.
  _Transaction? _active;

  /// Work queued behind, or running as, an async transaction.
  int _queued = 0;
  Future<void> _tail = Future<void>.value();

  /// The open transaction the calling code runs inside, or `null`.
  _Transaction? get _own {
    final transaction = Zone.current[this];
    return transaction is _Transaction && transaction.open ? transaction : null;
  }

  Future<T> _enqueue<T>(FutureOr<T> Function() work) {
    _queued++;
    final result = _tail.then((_) => work()).whenComplete(() => _queued--);
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<T> _inTurn<T>(T Function() statement) async =>
      _own != null || _queued == 0 ? statement() : await _enqueue(statement);

  @override
  Future<List<Map<String, Object?>>> select(
    String sql, [
    List<Object?> params = const [],
  ]) => _inTurn(() => selectSync(sql, params));

  @override
  Future<void> execute(String sql, [List<Object?> params = const []]) =>
      _inTurn(() => _db.execute(sql, params));

  /// Serializes transactions on this connection, and holds back every other
  /// async statement until the open one has committed or rolled back.
  ///
  /// Called inside [body], it nests: the inner transaction is a savepoint
  /// that rolls back alone when it throws.
  @override
  Future<T> transaction<T>(Future<T> Function(Database tx) body) {
    final outer = _own;
    if (outer == null) {
      return _enqueue(() => _run(body, 'BEGIN', 'COMMIT', 'ROLLBACK'));
    }
    final name = 'lahg_${++_savepoints}';
    final result = outer.tail.then(
      (_) => _run(
        body,
        'SAVEPOINT $name',
        'RELEASE $name',
        'ROLLBACK TO $name; RELEASE $name',
      ),
    );
    outer.tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  int _savepoints = 0;

  Future<T> _run<T>(
    Future<T> Function(Database tx) body,
    String begin,
    String commit,
    String rollback,
  ) async {
    final outer = _active;
    _db.execute(begin);
    final transaction = _active = _Transaction();
    try {
      final value = await runZoned(
        () => body(this),
        zoneValues: {this: transaction},
      );
      _db.execute(commit);
      return value;
    } catch (error) {
      _rollback(rollback);
      rethrow;
    } finally {
      transaction.open = false;
      _active = outer;
    }
  }

  void _rollback([String statement = 'ROLLBACK']) {
    try {
      _db.execute(statement);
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

/// One open async transaction (or nested savepoint) of a [SqliteDatabase].
class _Transaction {
  bool open = true;

  /// Serializes the savepoints nested directly inside this transaction.
  Future<void> tail = Future<void>.value();
}
