// Needs a server: LAHG_TEST_POSTGRES_URL=postgres://user:pw@localhost/db
// Every test works in a schema of its own, dropped afterwards.

import 'dart:async';
import 'dart:io';
import 'dart:typed_data';

import 'package:lahg_database_postgres/lahg_database_postgres.dart';
import 'package:test/test.dart';

import '../../lahg_database/test/contract.dart';
import 'support.dart';

final _url = Platform.environment['LAHG_TEST_POSTGRES_URL'];

void main() {
  group('postgres', () {
    late PostgresDatabase admin;
    late String schema;

    late PostgresConfig own;

    /// A pool whose connections all start in the test's schema.
    PostgresDatabase connect({
      int maxConnections = 10,
      Duration? queryTimeout,
    }) => PostgresDatabase(
      PostgresConfig(
        host: own.host,
        port: own.port,
        database: own.database,
        username: own.username,
        password: own.password,
        sslMode: own.sslMode,
        maxConnections: maxConnections,
        queryTimeout: queryTimeout ?? own.queryTimeout,
      ),
    );

    setUp(() async {
      final (config, drop) = await isolatedSchema(_url!);
      addTearDown(drop);
      own = config;
      schema = config.username!;
      admin = await PostgresDatabase.open(PostgresConfig.fromUrl(_url!));
      addTearDown(admin.close);
    });

    // A group of its own: it opens a database for every test in it.
    group('contract', () => databaseContract(() async => connect()));

    test('several instances can migrate at the same time', () async {
      final instances = [for (var i = 0; i < 4; i++) connect()];
      final applied = await Future.wait([
        for (final db in instances)
          Migrator(db, [
            Migration.sql('1', 'CREATE TABLE t (x INT)'),
            Migration.sql(
              '2',
              'INSERT INTO t VALUES (1); SELECT pg_sleep(0.2)',
            ),
            Migration.sql('3', 'CREATE INDEX i ON t (x)'),
          ]).migrate(),
      ]);
      expect(applied.expand((ids) => ids).toList()..sort(), ['1', '2', '3']);
      expect(await instances.first.select('SELECT x FROM t'), hasLength(1));
      await Future.wait([for (final db in instances) db.close()]);
    });

    test('maps the common types', () async {
      final db = connect();
      await db.executeScript('''
        CREATE TYPE mood AS ENUM ('sad', 'happy');
        CREATE TABLE t (i BIGINT, d DOUBLE PRECISION, b BOOLEAN, n NUMERIC,
          at TIMESTAMPTZ, j JSONB, raw BYTEA, m mood, a INTEGER[]);
      ''');
      final at = DateTime.utc(2026, 1, 2, 3, 4, 5);
      final raw = Uint8List.fromList([0, 1, 255]);
      await db.execute(
        "INSERT INTO t VALUES (?, ?, ?, ?, ?, ?, ?, 'happy', ?)",
        [
          1 << 40,
          1.5,
          true,
          '12.30',
          at,
          {
            'k': [1],
          },
          raw,
          [1, 2],
        ],
      );
      expect((await db.select('SELECT * FROM t')).single, {
        'i': 1 << 40,
        'd': 1.5,
        'b': true,
        'n': '12.30',
        'at': at,
        'j': {
          'k': [1],
        },
        'raw': raw,
        'm': 'happy',
        'a': [1, 2],
      });
      await db.close();
    });

    test('error messages leave out the value that did not fit', () async {
      final db = connect();
      await expectLater(
        db.select("SELECT CAST(CAST(? AS TEXT) AS INTEGER)", ['secret-value']),
        throwsA(
          isA<DatabaseException>().having(
            (e) => '$e',
            'text',
            isNot(contains('secret-value')),
          ),
        ),
      );
      await db.close();
    });

    test('statements beyond the pool size wait instead of failing', () async {
      final db = connect(maxConnections: 2);
      final rows = await Future.wait([
        for (var i = 0; i < 20; i++)
          db.select('SELECT pg_sleep(0.02), $i AS i'),
      ]);
      expect(rows.map((r) => r.single['i']), [for (var i = 0; i < 20; i++) i]);
      final open = await admin.select(
        'SELECT COUNT(*) AS n FROM pg_stat_activity WHERE usename = ?',
        [schema],
      );
      expect(open.single['n'], lessThanOrEqualTo(2));
      await db.close();
    });

    test('close finishes running work and leaves no connection', () async {
      final db = connect();
      await db.execute('CREATE TABLE t (x INTEGER)');
      final started = Completer<void>();
      final work = db.transaction((tx) async {
        started.complete();
        await tx.select('SELECT pg_sleep(0.2)');
        await tx.execute('INSERT INTO t VALUES (1)');
      });
      await started.future;
      await db.close();
      await work;
      expect((await admin.select('SELECT x FROM $schema.t')), hasLength(1));
      // The server notices a closed socket a moment later.
      Future<Object?> open() async => (await admin.select(
        'SELECT COUNT(*) AS n FROM pg_stat_activity WHERE usename = ?',
        [schema],
      )).single['n'];
      for (var i = 0; i < 50 && await open() != 0; i++) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
      }
      expect(await open(), 0);
      await expectLater(db.select('SELECT 1'), throwsA(anything));
    });

    test('a slow statement times out and the pool stays usable', () async {
      final db = connect(queryTimeout: const Duration(milliseconds: 200));
      await expectLater(
        db.select('SELECT pg_sleep(5)'),
        throwsA(
          isA<DatabaseException>().having(
            (e) => e.kind,
            'kind',
            DatabaseErrorKind.timeout,
          ),
        ),
      );
      expect(await db.select('SELECT 1 AS x'), [
        {'x': 1},
      ]);
      await db.close();
    });

    test('lost connections are replaced', () async {
      final db = connect(maxConnections: 1);
      await db.select('SELECT 1');
      await admin.select(
        'SELECT pg_terminate_backend(pid) FROM pg_stat_activity '
        'WHERE usename = ?',
        [schema],
      );
      await Future<void>.delayed(const Duration(milliseconds: 100));
      expect(await db.select('SELECT 1 AS x'), [
        {'x': 1},
      ]);
      await db.close();
    });

    test('a wrong password is a connection error', () async {
      final config = PostgresConfig.fromUrl(_url!);
      await expectLater(
        PostgresDatabase.open(
          PostgresConfig(
            host: config.host,
            port: config.port,
            database: config.database,
            username: schema,
            password: 'wrong-password',
            sslMode: config.sslMode,
          ),
        ),
        throwsA(
          isA<DatabaseException>()
              .having((e) => e.kind, 'kind', DatabaseErrorKind.connection)
              .having((e) => '$e', 'text', isNot(contains('wrong-password'))),
        ),
      );
    });

    test('Database.connect works once registered', () async {
      PostgresDatabase.register();
      final db = await Database.connect(_url!);
      expect(await db.select('SELECT 1 AS x'), [
        {'x': 1},
      ]);
      await db.close();
    });
  }, skip: _url == null ? 'set LAHG_TEST_POSTGRES_URL to run' : null);

  test('an unreachable server is a connection error', () async {
    final free = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = free.port;
    await free.close();
    await expectLater(
      PostgresDatabase.open(
        PostgresConfig(host: '127.0.0.1', port: port, database: 'x'),
      ),
      throwsA(
        isA<DatabaseException>().having(
          (e) => e.kind,
          'kind',
          DatabaseErrorKind.connection,
        ),
      ),
    );
  });

  group('config', () {
    test('reads a URL', () {
      final config = PostgresConfig.fromUrl(
        'postgres://us%40er:p%3Aw%2F@db.example:6000/app?sslmode=require&max_connections=3',
      );
      expect(config.host, 'db.example');
      expect(config.port, 6000);
      expect(config.database, 'app');
      expect(config.username, 'us@er');
      expect(config.password, 'p:w/');
      expect(config.sslMode, SslMode.require);
      expect(config.maxConnections, 3);
      expect('$config', 'postgres://db.example:6000/app');
    });

    test('verifies certificates unless the server is local', () {
      SslMode mode(String host) =>
          PostgresConfig.fromUrl('postgres://$host/app').sslMode;
      expect(mode('db.example'), SslMode.verifyFull);
      expect(mode('localhost'), SslMode.disable);
    });

    test('reads the environment', () {
      expect(
        PostgresConfig.fromEnv({'PGDATABASE': 'app', 'PGPORT': '1'}).port,
        1,
      );
      expect(
        PostgresConfig.fromEnv({'DATABASE_URL': 'postgres://h/x'}).database,
        'x',
      );
      expect(() => PostgresConfig.fromEnv({}), throwsFormatException);
    });

    test('errors never repeat the password', () {
      for (final url in [
        'http://u:hunter2@h/x',
        'postgres://u:hunter2@h',
        'postgres://u:hunter2@/x',
        'postgres://u:hunter2@h/x?sslmode=prefer',
        'postgres://u:hunter2@h:99999/x',
      ]) {
        expect(
          () => PostgresConfig.fromUrl(url),
          throwsA(predicate((e) => !'$e'.contains('hunter2'))),
          reason: url,
        );
      }
    });
  });
}
