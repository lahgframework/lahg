import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:lahg_database/lahg_database.dart';
import 'package:postgres/postgres.dart' as pg;

import 'config.dart';

/// A pool of PostgreSQL connections (see the library documentation).
class PostgresDatabase implements Database {
  /// Creates the pool without connecting: the first statement does.
  PostgresDatabase(this.config)
    : _pool = pg.Pool<void>.withEndpoints(
        [
          pg.Endpoint(
            host: config.host,
            port: config.port,
            database: config.database,
            username: config.username,
            password: config.password,
          ),
        ],
        settings: pg.PoolSettings(
          applicationName: 'lahg',
          maxConnectionCount: config.maxConnections,
          sslMode: config.sslMode,
          connectTimeout: config.connectTimeout,
          queryTimeout: config.queryTimeout,
          // Survive a database restart without failing the next request.
          idleCheckAfter: const Duration(seconds: 30),
        ),
      );

  /// Creates the pool and checks that the server answers, so wrong settings
  /// fail at startup instead of on the first request.
  static Future<PostgresDatabase> open(PostgresConfig config) async {
    final database = PostgresDatabase(config);
    try {
      await database.select('SELECT 1');
      return database;
    } catch (_) {
      await database.close();
      rethrow;
    }
  }

  /// Makes `Database.connect('postgres://...')` use this driver.
  static void register() {
    for (final scheme in const ['postgres', 'postgresql']) {
      Database.register(
        scheme,
        (url) => PostgresDatabase(PostgresConfig.fromUrl(url)),
      );
    }
  }

  final PostgresConfig config;
  final pg.Pool<void> _pool;

  @override
  SqlDialect get dialect => SqlDialect.postgres;

  /// The open transaction the calling code runs inside, or `null`.
  _Transaction? get _own {
    final transaction = Zone.current[this];
    return transaction is _Transaction && transaction.open ? transaction : null;
  }

  @override
  Future<List<Map<String, Object?>>> select(
    String sql, [
    List<Object?> params = const [],
  ]) async => _rows(await _run(_own?.session ?? _pool, sql, params));

  @override
  Future<int> execute(String sql, [List<Object?> params = const []]) async =>
      (await _run(_own?.session ?? _pool, sql, params)).affectedRows;

  @override
  Future<void> executeScript(String sql) => _guard(
    () => (_own?.session ?? _pool).execute(
      sql,
      queryMode: pg.QueryMode.simple,
      ignoreRows: true,
    ),
  );

  @override
  Future<T> transaction<T>(Future<T> Function(Database tx) body) {
    final outer = _own;
    if (outer != null) return outer.nest(body);

    // Errors of the body must come out unchanged; only what the driver itself
    // reports (BEGIN, COMMIT, a lost connection) is translated.
    Object? thrown;
    return _guard(
      () => _pool.runTx((session) async {
        final transaction = _Transaction(this, session);
        try {
          return await transaction.enter(() => body(transaction));
        } catch (error) {
          thrown = error;
          rethrow;
        } finally {
          transaction.open = false;
        }
      }),
      unless: (error) => identical(error, thrown),
    );
  }

  /// Waits for running statements and transactions, then closes every
  /// connection.
  @override
  Future<void> close() => _pool.close();

  static Future<pg.Result> _run(
    pg.Session session,
    String sql,
    List<Object?> params,
  ) => _guard(
    () => session.execute(
      params.isEmpty ? sql : pg.Sql.indexed(sql, substitution: '?'),
      parameters: params.isEmpty
          ? null
          : [
              for (final value in params)
                value is Uint8List
                    ? pg.TypedValue(pg.Type.byteArray, value)
                    : value,
            ],
    ),
  );

  static List<Map<String, Object?>> _rows(pg.Result result) => [
    for (final row in result)
      {
        for (final MapEntry(:key, :value) in row.toColumnMap().entries)
          // Types the driver does not know, enums above all, are text.
          key: value is pg.UndecodedBytes ? utf8.decode(value.bytes) : value,
      },
  ];

  static Future<T> _guard<T>(
    Future<T> Function() work, {
    bool Function(Object error)? unless,
  }) async {
    try {
      return await work();
    } catch (error, stackTrace) {
      if (unless?.call(error) ?? false) rethrow;
      final (kind, message) = switch (error) {
        pg.ServerException(:final code, :final message) => (
          _kindOf(code ?? ''),
          // The server's `detail` repeats row values, and so does the message
          // of class 22 (data exceptions). Both stay in `cause`.
          (code ?? '').startsWith('22')
              ? 'a value does not fit its column type (SQLSTATE $code)'
              : message,
        ),
        TimeoutException() => (
          DatabaseErrorKind.timeout,
          'the database did not answer in time',
        ),
        SocketException() || TlsException() => (
          DatabaseErrorKind.connection,
          'the database cannot be reached',
        ),
        pg.PgException(:final message)
            when message.startsWith('Could not infer') =>
          (
            DatabaseErrorKind.other,
            'a parameter has a type the database cannot store',
          ),
        pg.PgException(:final message) => (
          _aboutConnection.hasMatch(message)
              ? DatabaseErrorKind.connection
              : DatabaseErrorKind.other,
          message,
        ),
        _ => (null, ''),
      };
      if (kind == null) rethrow; // misuse: closed pool, wrong parameters
      Error.throwWithStackTrace(
        DatabaseException(
          message,
          kind: kind,
          cause: error,
          stackTrace: stackTrace,
        ),
        stackTrace,
      );
    }
  }

  /// Errors raised by the driver itself carry no code.
  static final RegExp _aboutConnection = RegExp(
    r'connection|socket|server|SCRAM|certificate|SSL|pool is closing',
    caseSensitive: false,
  );

  /// SQLSTATE codes: https://www.postgresql.org/docs/current/errcodes-appendix.html
  static DatabaseErrorKind _kindOf(String code) => switch (code) {
    '23505' => DatabaseErrorKind.uniqueViolation,
    '23503' || '23001' => DatabaseErrorKind.foreignKeyViolation,
    '23502' => DatabaseErrorKind.notNullViolation,
    '23514' => DatabaseErrorKind.checkViolation,
    '40001' || '40P01' || '55P03' => DatabaseErrorKind.conflict,
    '57014' => DatabaseErrorKind.timeout,
    _ when code.startsWith('08') || code.startsWith('28') =>
      DatabaseErrorKind.connection,
    '53300' ||
    '57P01' ||
    '57P02' ||
    '57P03' ||
    '3D000' => DatabaseErrorKind.connection,
    _ => DatabaseErrorKind.other,
  };
}

/// One transaction, bound to the connection it began on.
class _Transaction implements Database {
  _Transaction(this.database, this.session);

  final PostgresDatabase database;
  final pg.TxSession session;

  bool open = true;
  int _savepoints = 0;

  /// Serializes savepoints: they share one connection, so two at once would
  /// roll back each other's work.
  Future<void> _tail = Future<void>.value();

  /// Runs [work] as part of this transaction.
  T enter<T>(T Function() work) {
    if (!open) throw StateError('this transaction has already ended');
    return runZoned(work, zoneValues: {database: this});
  }

  Future<T> nest<T>(Future<T> Function(Database tx) body) {
    final result = _tail.then((_) => _savepoint(body));
    _tail = result.then((_) {}, onError: (_) {});
    return result;
  }

  Future<T> _savepoint<T>(Future<T> Function(Database tx) body) async {
    final name = 'lahg_${++_savepoints}';
    await PostgresDatabase._run(session, 'SAVEPOINT $name', const []);
    final inner = _Transaction(database, session)
      .._savepoints = _savepoints * 1000;
    try {
      final value = await inner.enter(() => body(inner));
      await PostgresDatabase._run(session, 'RELEASE $name', const []);
      return value;
    } catch (_) {
      // Released too: rolling back leaves the savepoint itself in place, where
      // it would shadow an outer one of the same name.
      await PostgresDatabase._run(session, 'ROLLBACK TO $name', const []);
      await PostgresDatabase._run(session, 'RELEASE $name', const []);
      rethrow;
    } finally {
      inner.open = false;
    }
  }

  @override
  SqlDialect get dialect => SqlDialect.postgres;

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
}
