// Tests for lahg_database — run with: dart run test/test.dart

import 'dart:io';

import 'package:lahg_database/lahg_database.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  stdout.writeln('== lahg_database');

  final dir = Directory.systemTemp.createTempSync('lahg_database_test');
  final path = '${dir.path}${Platform.pathSeparator}todos.db';

  try {
    // Open & schema ---------------------------------------------------------
    final db = SqliteDatabase.open(path);
    _expect('open() creates the database file', File(path).existsSync(), true);

    db.executeSync('''
      CREATE TABLE IF NOT EXISTS todos (
        id      INTEGER PRIMARY KEY AUTOINCREMENT,
        judul   TEXT NOT NULL,
        selesai INTEGER NOT NULL DEFAULT 0,
        waktu   TEXT NOT NULL
      )
    ''');
    _expect('executeSync creates the table', _tableExists(db, 'todos'), true);

    // Sync writes & reads ---------------------------------------------------
    db.executeSync(
      'INSERT INTO todos (judul, selesai, waktu) VALUES (?, ?, ?)',
      ['Tulis route', 1, 'Senin, 14:00'],
    );
    db.executeSync(
      'INSERT INTO todos (judul, selesai, waktu) VALUES (?, ?, ?)',
      ['Uji integration', 0, 'Hari ini, 16:45'],
    );

    final rows = db.selectSync(
      'SELECT judul, selesai, waktu FROM todos ORDER BY id',
    );
    _expect('selectSync returns one map per row', rows.length, 2);
    _expect(
      'rows are keyed by column name',
      rows.first.containsKey('judul') && rows.first.containsKey('selesai'),
      true,
      detail: '${rows.first}',
    );
    _expect('int columns come back as int', rows.first['selesai'], 1);
    _expect(
      'text columns come back as String',
      rows.first['judul'],
      'Tulis route',
    );

    final filtered = db.selectSync(
      'SELECT judul FROM todos WHERE selesai = ?',
      [0],
    );
    _expect(
      'positional parameters filter rows',
      filtered.length == 1 && filtered.first['judul'] == 'Uji integration',
      true,
      detail: '$filtered',
    );

    // Sync transaction ------------------------------------------------------
    final committed = db.transactionSync((tx) {
      tx.executeSync(
        'INSERT INTO todos (judul, selesai, waktu) VALUES (?, 0, ?)',
        ['Transaksi masuk', 'Hari ini, 10:00'],
      );
      return tx.selectSync('SELECT COUNT(*) AS n FROM todos').first['n'];
    });
    _expect('transactionSync commits on success', committed, 3);

    var rolledBack = false;
    try {
      db.transactionSync((tx) {
        tx.executeSync(
          'INSERT INTO todos (judul, selesai, waktu) VALUES (?, 0, ?)',
          ['Tidak jadi', 'Hari ini, 11:00'],
        );
        throw StateError('gagal');
      });
    } on StateError {
      rolledBack = true;
    }
    _expect('transactionSync rethrows the error', rolledBack, true);
    _expect(
      'transactionSync rolls back on throw',
      db.selectSync('SELECT COUNT(*) AS n FROM todos').first['n'],
      3,
    );

    // Async contract --------------------------------------------------------
    final asyncRows = await db.select('SELECT COUNT(*) AS n FROM todos');
    _expect(
      'async select answers through the Database contract',
      asyncRows.first['n'],
      3,
    );

    await db.execute(
      'INSERT INTO todos (judul, selesai, waktu) VALUES (?, 0, ?)',
      ['Async insert', 'Hari ini, 12:00'],
    );
    _expect(
      'async execute writes rows',
      db.selectSync('SELECT COUNT(*) AS n FROM todos').first['n'],
      4,
    );

    final txResult = await db.transaction((tx) async {
      await tx.execute('DELETE FROM todos WHERE judul = ?', ['Async insert']);
      return tx.select('SELECT COUNT(*) AS n FROM todos');
    });
    _expect('async transaction commits', txResult.first['n'], 3);

    var asyncRollback = false;
    try {
      await db.transaction((tx) async {
        await tx.execute('DELETE FROM todos');
        throw StateError('gagal');
      });
    } on StateError {
      asyncRollback = true;
    }
    _expect(
      'async transaction rolls back on throw',
      asyncRollback &&
          db.selectSync('SELECT COUNT(*) AS n FROM todos').first['n'] == 3,
      true,
    );

    // Persistence -----------------------------------------------------------
    await db.close();
    final reopened = SqliteDatabase.open(path);
    _expect(
      'rows survive closing and reopening the file',
      reopened.selectSync('SELECT COUNT(*) AS n FROM todos').first['n'],
      3,
    );
    await reopened.close();

    // Driver registry -------------------------------------------------------
    final connected = Database.connect('sqlite:$path');
    _expect(
      'Database.connect("sqlite:...") returns the SQLite driver',
      connected is SqliteDatabase,
      true,
    );
    await connected.close();

    var unknownThrew = false;
    try {
      Database.connect('postgres://localhost/app');
    } on FormatException {
      unknownThrew = true;
    }
    _expect(
      'connect with an unknown scheme throws FormatException',
      unknownThrew,
      true,
    );

    Database.register('memory', (_) => SqliteDatabase.open(':memory:'));
    final custom = Database.connect('memory:demo') as SqliteDatabase;
    custom.executeSync('CREATE TABLE t (x INTEGER)');
    _expect(
      'a custom driver registered through the registry works',
      custom.selectSync('SELECT COUNT(*) AS n FROM t').first['n'],
      0,
    );
    await custom.close();
  } finally {
    if (dir.existsSync()) dir.deleteSync(recursive: true);
  }

  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

bool _tableExists(SqliteDatabase db, String name) {
  final rows = db.selectSync(
    "SELECT name FROM sqlite_master WHERE type = 'table' AND name = ?",
    [name],
  );
  return rows.isNotEmpty;
}

void _expect(String name, Object? actual, Object? expected, {String? detail}) {
  _checks++;
  final passed = actual == expected;
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     actual:   $actual\n     expected: $expected${detail == null ? '' : '\n     $detail'}'}',
  );
  if (!passed) {
    stdout.writeln('$_checks checks so far, $_failures failed');
  }
}
