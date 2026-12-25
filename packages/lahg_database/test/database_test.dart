import 'dart:io';
import 'dart:isolate';

import 'package:lahg_database/lahg_database.dart';
import 'package:test/test.dart';

import 'contract.dart';

void main() {
  group('sqlite', () {
    databaseContract(() async => SqliteDatabase.memory(foreignKeys: true));
  });

  late Directory dir;
  setUp(() => dir = Directory.systemTemp.createTempSync('lahg_db_'));
  tearDown(() => dir.deleteSync(recursive: true));

  test('several processes can migrate at the same time', () async {
    final path = '${dir.path}/shared.db';
    final applied = await Future.wait([
      for (var i = 0; i < 4; i++) Isolate.run(() => _migrate(path)),
    ]);
    expect(applied.expand((ids) => ids).toList()..sort(), ['1', '2', '3']);
    final db = SqliteDatabase.open(path);
    expect(db.selectSync('SELECT x FROM t'), hasLength(1));
    await db.close();
  });

  test('migrations load from a directory in order', () async {
    File('${dir.path}/0002_b.sql')
        .writeAsStringSync('INSERT INTO t VALUES (1)');
    File('${dir.path}/0001_a.sql').writeAsStringSync('CREATE TABLE t (x INT)');
    File('${dir.path}/README.md').writeAsStringSync('ignored');
    final db = SqliteDatabase.memory();
    final migrator = Migrator(db, Migration.fromDirectory(dir));
    expect(await migrator.migrate(), ['0001_a', '0002_b']);
    await db.close();
  });

  test('openIn never leaves its directory', () async {
    for (final name in [
      '../x.db',
      r'..\x.db',
      '/etc/x',
      'C:x',
      'a/b',
      '',
      '.',
      '..',
      'x\u0000',
      'nul',
      'CON.db',
      '.hidden',
      'a.',
      'a\n',
    ]) {
      expect(
        () => SqliteDatabase.openIn(dir, name),
        throwsArgumentError,
        reason: name,
      );
    }
    final db = SqliteDatabase.openIn(dir, 'customer-1.db');
    db.executeSync('CREATE TABLE t (x INT)');
    await db.close();
    expect(File('${dir.path}/customer-1.db').existsSync(), isTrue);
  });

  test('connect opens an in-memory database', () async {
    final db = await Database.connect('sqlite::memory:');
    expect(await db.select('SELECT 1 AS x'), [
      {'x': 1},
    ]);
    await db.close();
  });

  test('connect never repeats credentials in its error', () {
    expect(
      () => Database.connect('mysql://root:hunter2@db/x'),
      throwsA(
        isA<FormatException>().having(
          (e) => '$e',
          'text',
          isNot(contains('hunter2')),
        ),
      ),
    );
  });

  test('a file that is no database is reported as such', () async {
    final file = File('${dir.path}/x.db')..writeAsStringSync('hello ' * 500);
    final db = SqliteDatabase.open(file.path);
    expect(
      () => db.selectSync('SELECT * FROM t'),
      throwsA(
        isA<DatabaseException>().having(
          (e) => e.kind,
          'kind',
          DatabaseErrorKind.connection,
        ),
      ),
    );
    await db.close();
  });

  test('close waits for the open transaction', () async {
    final path = '${dir.path}/x.db';
    final db = SqliteDatabase.open(path);
    db.executeSync('CREATE TABLE t (x INT)');
    final work = db.transaction((tx) async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
      await tx.execute('INSERT INTO t VALUES (1)');
    });
    await db.close();
    await work;
    final again = SqliteDatabase.open(path);
    expect(again.selectSync('SELECT x FROM t'), hasLength(1));
    await again.close();
  });

  test('many leading comments do not slow execute down', () async {
    final db = SqliteDatabase.memory();
    final watch = Stopwatch()..start();
    await db.execute('${'/* a */ ' * 200}CREATE TABLE t (x INT)');
    expect(watch.elapsed, lessThan(const Duration(seconds: 2)));
    await db.close();
  });
}

Future<List<String>> _migrate(String path) async {
  final db = SqliteDatabase.open(path);
  try {
    return await Migrator(db, [
      Migration.sql('1', 'CREATE TABLE t (x INT)'),
      Migration.sql('2', 'INSERT INTO t VALUES (1)'),
      Migration.sql('3', 'CREATE INDEX i ON t (x)'),
    ]).migrate();
  } finally {
    await db.close();
  }
}
