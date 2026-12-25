import 'dart:async';
import 'dart:io';

import 'package:sqlite3/sqlite3.dart' as sql;

import 'database.dart';
import 'exception.dart';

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
  ///
  /// [path] is trusted: never build it from user input — see [openIn].
  /// `:memory:` opens a private in-memory database (see [memory]).
  ///
  /// [foreignKeys] turns on enforcement of `REFERENCES`, which SQLite leaves
  /// off by default. [busyTimeout] is how long a statement waits while
  /// another process holds the file.
  factory SqliteDatabase.open(
    String path, {
    bool foreignKeys = false,
    Duration busyTimeout = const Duration(seconds: 5),
  }) {
    if (path != ':memory:') File(path).parent.createSync(recursive: true);
    return _guard(() {
      final db = sql.sqlite3.open(path);
      db.execute('PRAGMA busy_timeout = ${busyTimeout.inMilliseconds}');
      if (foreignKeys) db.execute('PRAGMA foreign_keys = ON');
      return SqliteDatabase._(db, path);
    });
  }

  /// An empty database that lives in memory until [close] — for tests.
  factory SqliteDatabase.memory({bool foreignKeys = false}) =>
      SqliteDatabase.open(':memory:', foreignKeys: foreignKeys);

  /// Opens the file [name] inside [directory], for names that come from
  /// outside the program (one database per customer, say).
  ///
  /// [name] must be a plain file name of letters, digits, `.`, `_` and `-`
  /// starting with a letter or digit, and must not be a symbolic link:
  /// nothing outside [directory] can be reached. Throws an [ArgumentError]
  /// otherwise.
  factory SqliteDatabase.openIn(
    Directory directory,
    String name, {
    bool foreignKeys = false,
  }) {
    final path = '${directory.path}/$name';
    if (!_plainName.hasMatch(name) ||
        name.endsWith('.') ||
        _deviceName.hasMatch(name) ||
        FileSystemEntity.isLinkSync(path)) {
      throw ArgumentError.value(name, 'name', 'not a plain file name');
    }
    return SqliteDatabase.open(path, foreignKeys: foreignKeys);
  }

  static final RegExp _plainName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

  /// Names Windows maps to devices, with any extension (`nul.db`).
  static final RegExp _deviceName = RegExp(
    r'^(con|prn|aux|nul|com\d|lpt\d)(\.|$)',
    caseSensitive: false,
  );

  /// Driver entry point for `Database.connect('sqlite:path/to.db')` and
  /// `Database.connect('sqlite::memory:')`.
  factory SqliteDatabase.openUrl(String url) {
    final path = Uri.decodeComponent(Uri.parse(url).path);
    if (path.isEmpty) {
      throw FormatException('sqlite url must carry a file path: "$url"');
    }
    return SqliteDatabase.open(path);
  }

  /// The file path this connection was opened with.
  final String path;

  @override
  SqlDialect get dialect => SqlDialect.sqlite;

  /// Runs [work], reporting SQLite's failures as [DatabaseException].
  static T _guard<T>(T Function() work) {
    try {
      return work();
    } on sql.SqliteException catch (error, stackTrace) {
      // `error.message` names the constraint; the full text would repeat the
      // statement with its parameters.
      Error.throwWithStackTrace(
        DatabaseException(
          error.message,
          kind: switch (error.extendedResultCode) {
            1555 || 2067 || 2579 => DatabaseErrorKind.uniqueViolation,
            787 => DatabaseErrorKind.foreignKeyViolation,
            // Also reported for RAISE() in a trigger, hence the text.
            1811 when error.message.contains('FOREIGN KEY') =>
              DatabaseErrorKind.foreignKeyViolation,
            1299 => DatabaseErrorKind.notNullViolation,
            275 => DatabaseErrorKind.checkViolation,
            _ => switch (error.resultCode) {
              5 || 6 => DatabaseErrorKind.conflict,
              14 || 23 || 26 => DatabaseErrorKind.connection,
              _ => DatabaseErrorKind.other,
            },
          },
          cause: error,
          stackTrace: stackTrace,
        ),
        stackTrace,
      );
    }
  }

  final sql.Database _db;

  // ---------------------------------------------------------------------------
  // Synchronous API — for lahg's synchronous page render path
  // ---------------------------------------------------------------------------

  /// Synchronous [select]: runs [sql] and returns rows keyed by column name.
  List<Map<String, Object?>> selectSync(
    String sql, [
    List<Object?> params = const [],
  ]) {
    final result = _guard(() => _db.select(sql, params));
    return <Map<String, Object?>>[for (final row in result) _rowToMap(row)];
  }

  /// Synchronous [execute] for statements that produce no rows.
  ///
  /// Throws [StateError] while an async [transaction] started elsewhere is
  /// open: this method cannot wait for it, and the write would silently
  /// become part of it. Use [execute] where the two can meet.
  int executeSync(String sql, [List<Object?> params = const []]) {
    if (_active != null && _own == null) {
      throw StateError(
        'executeSync during an async transaction of another caller: '
        'use the async execute(), which waits for it',
      );
    }
    return _executeNow(sql, params);
  }

  int _executeNow(String sql, List<Object?> params) => _guard(() {
    _db.execute(sql, params);
    // SQLite keeps the count of the last INSERT/UPDATE/DELETE around, so ask
    // only after one of those.
    return _changesRows.hasMatch(sql) ? _db.updatedRows : 0;
  });

  static final RegExp _changesRows = RegExp(
    r'^(\s|--[^\n]*\n|/\*([^*]|\*(?!/))*\*/)*(insert|update|delete|replace|with)\b',
    caseSensitive: false,
  );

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
  Future<int> execute(String sql, [List<Object?> params = const []]) =>
      _inTurn(() => _executeNow(sql, params));

  @override
  Future<void> executeScript(String sql) =>
      _inTurn(() => _guard(() => _db.execute(sql)));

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
    _guard(() => _db.execute(begin));
    final transaction = _active = _Transaction(this);
    try {
      final value = await transaction.enter(() => body(transaction));
      _guard(() => _db.execute(commit));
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
    // Work already accepted finishes first; closing underneath an open
    // transaction would lose it halfway.
    while (_queued > 0 && _own == null) {
      await _tail;
    }
    _db.close();
  }
}

/// One open async transaction (or nested savepoint) of a [SqliteDatabase].
///
/// The handle a transaction body receives. It works from any zone while the
/// transaction is open, and never afterwards.
class _Transaction implements Database {
  _Transaction(this.database);

  final SqliteDatabase database;

  bool open = true;

  /// Runs [work] as part of this transaction.
  T enter<T>(T Function() work) {
    if (!open) throw StateError('this transaction has already ended');
    return runZoned(work, zoneValues: {database: this});
  }

  @override
  SqlDialect get dialect => database.dialect;

  @override
  Future<List<Map<String, Object?>>> select(
    String sql, [
    List<Object?> params = const [],
  ]) => enter(() => database.select(sql, params));

  @override
  Future<int> execute(String sql, [List<Object?> params = const []]) =>
      enter(() => database.execute(sql, params));

  @override
  Future<void> executeScript(String sql) =>
      enter(() => database.executeScript(sql));

  @override
  Future<T> transaction<T>(Future<T> Function(Database tx) body) =>
      enter(() => database.transaction(body));

  @override
  Future<void> close() =>
      throw StateError('close the database, not its transaction');

  /// Serializes the savepoints nested directly inside this transaction.
  Future<void> tail = Future<void>.value();
}
