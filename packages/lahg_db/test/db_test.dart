import 'dart:async';
import 'dart:io';

import 'package:lahg_database_postgres/lahg_database_postgres.dart';
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

/// A server that is not there for the first [failures] connections.
class _Late implements Database {
  _Late(this._inner);

  static int failures = 0;
  static int opened = 0;
  static int closed = 0;
  final Database _inner;

  static Database open(String url) {
    opened++;
    return _Late(SqliteDatabase.memory());
  }

  @override
  Future<List<Map<String, Object?>>> select(
    String sql, [
    List<Object?> params = const [],
  ]) async {
    if (failures > 0) {
      failures--;
      throw const DatabaseException(
        'connection refused',
        kind: DatabaseErrorKind.connection,
      );
    }
    return _inner.select(sql, params);
  }

  @override
  Future<void> close() {
    closed++;
    return _inner.close();
  }

  @override
  Future<int> execute(String sql, [List<Object?> params = const []]) =>
      _inner.execute(sql, params);

  @override
  Future<void> executeScript(String sql) => _inner.executeScript(sql);

  @override
  Future<T> transaction<T>(Future<T> Function(Database tx) body) =>
      _inner.transaction(body);

  @override
  SqlDialect get dialect => _inner.dialect;
}

const _conflict = DatabaseException('busy', kind: DatabaseErrorKind.conflict);

final _notes = Migration.sql('0001_notes', 'CREATE TABLE notes (body TEXT)');

void main() {
  setUpAll(() => Database.register('late', _Late.open));
  setUp(() => _Late.failures = _Late.opened = _Late.closed = 0);

  group('DatabaseConfig', () {
    test('reads the environment', () {
      final config = DatabaseConfig.fromEnv({
        'DATABASE_URL': 'postgres://me:hunter2@db/app',
        'DATABASE_CONNECT_ATTEMPTS': '9',
      });
      expect(config.scheme, 'postgres');
      expect(config.connectAttempts, 9);
      expect('$config', 'DatabaseConfig(postgres)');
      expect('${config.url}', isNot(contains('hunter2')));
      expect(
        DatabaseConfig.fromEnv(const {}, fallback: 'sqlite:a.db').scheme,
        'sqlite',
      );
    });

    test('refuses what cannot work, without repeating it', () {
      for (final make in [
        () => DatabaseConfig.fromEnv(const {}),
        () => DatabaseConfig('hunter2'),
        () => DatabaseConfig('sqlite:a', connectAttempts: 0),
        () => DatabaseConfig('sqlite:a', retryDelay: const Duration(days: -1)),
      ]) {
        expect(
          make,
          throwsA(
            isA<ConfigurationError>().having(
              (e) => '$e',
              'text',
              isNot(contains('hunter2')),
            ),
          ),
        );
      }
    });
  });

  group('openDatabase', () {
    DatabaseConfig late({int attempts = 3}) => DatabaseConfig(
      'late://me:hunter2@db/app',
      connectAttempts: attempts,
      retryDelay: const Duration(milliseconds: 1),
    );

    test('waits for a database that is still starting', () async {
      _Late.failures = 2;
      final log = <String>[];
      final database = await openDatabase(late(), log: log.add);
      addTearDown(database.close);
      expect(await database.select('SELECT 1 AS one'), [
        {'one': 1},
      ]);
      expect(log, hasLength(2));
      expect(log.first, contains('1 of 3'));
      expect(log.join(), isNot(contains('hunter2')));
      expect((_Late.opened, _Late.closed), (3, 2));
    });

    test('gives up in the end, leaving nothing open', () async {
      _Late.failures = 9;
      await expectLater(
        openDatabase(late()),
        throwsA(
          isA<DatabaseException>()
              .having((e) => e.kind, 'kind', DatabaseErrorKind.connection)
              .having((e) => '$e', 'text', isNot(contains('hunter2'))),
        ),
      );
      expect((_Late.opened, _Late.closed), (3, 3));
    });

    test('does not insist where that is no use', () async {
      await expectLater(
        openDatabase(DatabaseConfig('oracle://me:hunter2@db/app')),
        throwsA(
          isA<ConfigurationError>().having(
            (e) => '$e',
            'text',
            allOf(contains('"oracle"'), isNot(contains('hunter2'))),
          ),
        ),
      );
      // A folder where the file should be.
      final folder = projectWith({'a.db/x': ''});
      final watch = Stopwatch()..start();
      await expectLater(
        openDatabase(
          DatabaseConfig(
            'sqlite:${Uri.encodeFull('${folder.path}/a.db'.replaceAll(r'\', '/'))}',
          ),
        ),
        throwsA(isA<DatabaseException>()),
      );
      expect(watch.elapsedMilliseconds, lessThan(400));
    });
  });

  group('retryTransaction', () {
    late Database database;
    setUp(() async {
      database = SqliteDatabase.memory();
      await database.execute('CREATE TABLE t (n INTEGER)');
    });
    tearDown(() => database.close());

    test('repeats what lost, and only that', () async {
      var runs = 0;
      Future<int> run(Object error, int failures) {
        runs = 0;
        return database.retryTransaction((tx) async {
          await tx.execute('INSERT INTO t VALUES (1)');
          if (++runs <= failures) throw error;
          return runs;
        });
      }

      expect(await run(_conflict, 2), 3);
      expect(await database.select('SELECT n FROM t'), hasLength(1));
      await expectLater(run(_conflict, 3), throwsA(_conflict));
      expect(runs, 3);
      await expectLater(run(const FormatException(), 1), throwsFormatException);
      expect(runs, 1);
    });

    test('an inner one leaves it to the outer one', () async {
      var outer = 0, inner = 0;
      await database.retryTransaction((tx) async {
        outer++;
        await tx.retryTransaction((tx) async {
          inner++;
          if (outer == 1) throw _conflict;
        });
      });
      expect((outer, inner), (2, 2));
    });
  });

  group('DatabasePlugin', () {
    Future<TestServer> start(
      Map<String, Object?> config, {
      List<Migration>? migrations,
      List<String>? log,
      Map<String, String> environment = const {},
    }) async {
      final plugins =
          PluginRegistry(environment: environment, log: log?.add ?? (_) {})
            ..register(
              DatabasePlugin(migrations: (_) => migrations ?? [_notes]),
              config: config,
            );
      return serveFiles(
        {},
        plugins: plugins,
        routes: (app) => app
          ..provide<List<String>>((app) async {
            // The database is there for services of the application.
            await app.read<Database>().execute(
              "INSERT INTO notes VALUES ('a')",
            );
            return const [];
          })
          ..get(
            '/notes',
            handler: (request, _) async => JsonResult(
              await request.context.read<Database>().select(
                'SELECT body FROM notes',
              ),
            ),
          )
          ..get(
            '/health',
            handler: (request, _) async =>
                JsonResult(await databaseAnswers(app)),
          ),
      );
    }

    test('opens, migrates, serves and closes', () async {
      final log = <String>[];
      final server = await start(
        {'url': 'late://db'},
        environment: {'DATABASE_URL': 'oracle://db'},
        log: log,
      );
      final client = server.client();
      expect((await client.get('/notes')).json, [
        {'body': 'a'},
      ]);
      expect((await client.get('/health')).json, true);
      expect(log.single, contains('migrated: 0001_notes'));
      await server.server.stop();
      expect(_Late.closed, 1);
    });

    test('says what is missing when it may not migrate', () async {
      final folder = projectWith({});
      final url =
          'sqlite:${Uri.encodeFull('${folder.path}/a.db'.replaceAll(r'\', '/'))}';
      await expectLater(
        start({'url': url, 'migrate': false}),
        throwsA(predicate((error) => '$error'.contains('lacks 0001_notes'))),
      );
      final server = await start({'url': url});
      await server.server.stop();
      await start({'url': url, 'migrate': false});
    });

    test('never deletes data by itself', () async {
      await expectLater(
        start(
          {'url': 'late://db'},
          migrations: [_notes, Migration.sql('0002_away', 'DROP TABLE notes')],
        ),
        throwsA(predicate((error) => '$error'.contains('deletes data'))),
      );
      expect(_Late.closed, 1);
    });

    test('needs an address, and keeps it to itself', () async {
      await expectLater(
        startPlugins({DatabasePlugin(): const {}}),
        throwsA(
          isPluginException(PluginException.configuration)
              .having((e) => e.message, 'message', contains('DATABASE_URL')),
        ),
      );
      final plugin = DatabasePlugin();
      await startPlugins({
        plugin: {'url': 'late://me:hunter2@db'},
      });
      expect('${plugin.config}', isNot(contains('hunter2')));
    });

    test(
      'keeps to the lifecycle',
      () => checkPluginLifecycle(
        DatabasePlugin.new,
        config: {'url': 'sqlite::memory:'},
      ),
    );
  });

  final postgres = Platform.environment['LAHG_TEST_POSTGRES_URL'];
  test('works with PostgreSQL', () async {
    PostgresDatabase.register();
    final database = await openDatabase(DatabaseConfig(postgres!));
    addTearDown(database.close);
    expect(database.dialect, SqlDialect.postgres);
    expect(
      await database.retryTransaction((tx) => tx.select('SELECT 1 AS one')),
      [
        {'one': 1},
      ],
    );
  }, skip: postgres == null ? 'LAHG_TEST_POSTGRES_URL is not set' : null);

  test('PostgreSQL that is not there', () async {
    PostgresDatabase.register();
    final log = <String>[];
    await expectLater(
      openDatabase(
        DatabaseConfig(
          'postgres://me:hunter2@127.0.0.1:1/app',
          connectAttempts: 2,
          retryDelay: const Duration(milliseconds: 1),
        ),
        log: log.add,
      ),
      throwsA(
        isA<DatabaseException>().having(
          (e) => e.kind,
          'kind',
          DatabaseErrorKind.connection,
        ),
      ),
    );
    expect(log.single, isNot(contains('hunter2')));
  });
}
