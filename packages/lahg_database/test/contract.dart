// The behaviour every driver must show. Run by `database_test.dart` for SQLite
// and by `lahg_database_postgres` for PostgreSQL.

import 'dart:async';

import 'package:lahg_database/lahg_database.dart';
import 'package:test/test.dart';

class Item {
  Item(this.id, this.name, this.owner);
  final int id;
  final String name;
  final int? owner;
}

class Items extends Repository<Item> {
  Items(super.database) : super(table: 'items');

  @override
  Item fromRow(Map<String, Object?> row) =>
      Item(row['id']! as int, row['name']! as String, row['owner'] as int?);
}

/// [open] returns a database without any tables; it is closed afterwards.
void databaseContract(Future<Database> Function() open) {
  late Database db;

  Future<List<Object?>> names() async => [
    for (final row in await db.select('SELECT name FROM items ORDER BY name'))
      row['name'],
  ];

  setUp(() async {
    db = await open();
    final id = switch (db.dialect) {
      SqlDialect.sqlite => 'INTEGER PRIMARY KEY AUTOINCREMENT',
      SqlDialect.postgres => 'BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY',
    };
    await db.executeScript('''
      CREATE TABLE owners (id INTEGER PRIMARY KEY);
      CREATE TABLE items (
        id $id,
        name TEXT NOT NULL UNIQUE,
        owner INTEGER REFERENCES owners (id),
        amount INTEGER NOT NULL DEFAULT 0 CHECK (amount >= 0)
      );
      INSERT INTO owners VALUES (1);
      INSERT INTO owners VALUES (2);
    ''');
  });
  tearDown(() => db.close());

  Matcher fails(DatabaseErrorKind kind) =>
      throwsA(isA<DatabaseException>().having((e) => e.kind, 'kind', kind));

  Future<int> add(String name, {Database? on, int? owner}) => (on ?? db)
      .execute('INSERT INTO items (name, owner) VALUES (?, ?)', [name, owner]);

  group('statements', () {
    test('bind values, so SQL inside them is just text', () async {
      const hostile = "x'); DROP TABLE items; -- ?";
      await add(hostile);
      expect(await names(), [hostile]);
      expect(
        await db.select('SELECT id FROM items WHERE name = ?', ["' OR '1'='1"]),
        isEmpty,
      );
    });

    test('return rows by column name, NULL as null', () async {
      await add('a');
      expect(
        (await db.select('SELECT name, owner, amount FROM items')).single,
        {'name': 'a', 'owner': null, 'amount': 0},
      );
    });

    test('execute returns the number of changed rows', () async {
      expect(await add('a'), 1);
      await add('b');
      expect(await db.execute('UPDATE items SET amount = 1'), 2);
      expect(await db.execute('DELETE FROM items WHERE name = ?', ['zz']), 0);
      expect(await db.execute('CREATE TABLE other (x INTEGER)'), 0);
    });
  });

  group('errors', () {
    test('are classified', () async {
      await add('a');
      await expectLater(add('a'), fails(DatabaseErrorKind.uniqueViolation));
      await expectLater(
        add('b', owner: 99),
        fails(DatabaseErrorKind.foreignKeyViolation),
      );
      await expectLater(
        db.execute('INSERT INTO items (name) VALUES (?)', [null]),
        fails(DatabaseErrorKind.notNullViolation),
      );
      await expectLater(
        db.execute('INSERT INTO items (name, amount) VALUES (?, ?)', ['c', -1]),
        fails(DatabaseErrorKind.checkViolation),
      );
      await expectLater(db.select('SELEC 1'), fails(DatabaseErrorKind.other));
      expect(await names(), ['a']);
    });

    test('never show values, not even in toString', () async {
      await add('secret-value');
      final error = await add('secret-value')
          .then<Object?>((_) => null, onError: (Object e) => e);
      expect('$error', contains('items'));
      expect('$error', isNot(contains('secret-value')));
    });

    test('also come out of a SELECT with RETURNING', () async {
      await add('a');
      await expectLater(
        db.select('INSERT INTO items (name) VALUES (?) RETURNING id', ['a']),
        fails(DatabaseErrorKind.uniqueViolation),
      );
    });
  });

  group('transactions', () {
    test('commit and return the value of the body', () async {
      final value = await db.transaction((tx) async {
        await add('a', on: tx);
        await add('b', on: tx);
        return 7;
      });
      expect(value, 7);
      expect(await names(), ['a', 'b']);
    });

    test('roll back and rethrow the very same error', () async {
      final boom = StateError('boom');
      await expectLater(
        db.transaction((tx) async {
          await add('a', on: tx);
          throw boom;
        }),
        throwsA(same(boom)),
      );
      expect(await names(), isEmpty);
      await add('after');
      expect(await names(), ['after']);
    });

    test('roll back on a failed statement', () async {
      await expectLater(
        db.transaction((tx) async {
          await add('a', on: tx);
          await add('a', on: tx);
        }),
        fails(DatabaseErrorKind.uniqueViolation),
      );
      expect(await names(), isEmpty);
    });

    test('include calls on the database made inside the body', () async {
      await expectLater(
        db.transaction((tx) async {
          await Items(db).insert({'name': 'a'});
          expect(await names(), ['a']);
          throw StateError('undo');
        }),
        throwsStateError,
      );
      expect(await names(), isEmpty);
    });

    test('do not include work of other callers', () async {
      final inside = Completer<void>();
      final leave = Completer<void>();
      final failing = db.transaction((tx) async {
        await add('doomed', on: tx);
        inside.complete();
        await leave.future;
        throw StateError('undo');
      });
      final failed = expectLater(failing, throwsStateError);
      await inside.future;
      final other = add('kept');
      // Neither visible to others nor taking their work along.
      final seen = names();
      leave.complete();
      await failed;
      await other;
      expect(await seen, isNot(contains('doomed')));
      expect(await names(), ['kept']);
    });

    test('run concurrently without losing updates', () async {
      await add('counter');
      await Future.wait([
        for (var i = 0; i < 20; i++)
          db.transaction((tx) async {
            await tx.execute('UPDATE items SET amount = amount + 1');
            await tx.select('SELECT amount FROM items');
          }),
      ]);
      final rows = await db.select('SELECT amount FROM items');
      expect(rows.single['amount'], 20);
    });

    test('nest: only the inner one rolls back', () async {
      await db.transaction((tx) async {
        await add('outer', on: tx);
        await expectLater(
          tx.transaction((inner) async {
            await add('inner', on: inner);
            await add('outer', on: inner);
          }),
          fails(DatabaseErrorKind.uniqueViolation),
        );
        await tx.transaction((inner) => add('second', on: inner));
      });
      expect(await names(), ['outer', 'second']);
    });

    test('nest deeply: a middle one takes its inner ones along', () async {
      await db.transaction((tx) async {
        await add('1', on: tx);
        await expectLater(
          tx.transaction((middle) async {
            await add('2', on: middle);
            await expectLater(
              middle.transaction((inner) async {
                await add('3', on: inner);
                throw StateError('inner');
              }),
              throwsStateError,
            );
            await middle.transaction((inner) => add('4', on: inner));
            throw StateError('middle');
          }),
          throwsStateError,
        );
        await add('5', on: tx);
      });
      expect(await names(), ['1', '5']);
    });

    test('nest in parallel, one after the other', () async {
      await db.transaction((tx) async {
        await Future.wait([
          for (var i = 0; i < 6; i++)
            tx
                .transaction<void>((inner) async {
                  await add('$i', on: inner);
                  if (i.isOdd) throw StateError('odd');
                })
                .catchError((_) {}),
        ]);
      });
      expect(await names(), ['0', '2', '4']);
    });

    test('the handle is dead once the transaction ended', () async {
      late Database leaked;
      await db.transaction((tx) async => leaked = tx);
      expect(() => leaked.select('SELECT 1'), throwsStateError);
      expect(() => leaked.close(), throwsStateError);
    });
  });

  group('migrations', () {
    final first = Migration.sql('0001_a', 'CREATE TABLE a (x INTEGER);');
    final second = Migration.sql(
      '0002_b',
      'CREATE TABLE b (x INTEGER); INSERT INTO b VALUES (1);',
    );

    Matcher refuses(String text) => throwsA(
      isA<MigrationException>().having(
        (e) => e.message,
        'message',
        contains(text),
      ),
    );

    test('run once each, in the order of their ids', () async {
      final migrator = Migrator(db, [second, first]);
      expect((await migrator.status()).map((s) => s.isApplied), [false, false]);
      expect(await migrator.migrate(), ['0001_a', '0002_b']);
      expect(await migrator.migrate(), isEmpty);
      final status = await migrator.status();
      expect(status.map((s) => s.id), ['0001_a', '0002_b']);
      expect(status.every((s) => s.isApplied && s.problem == null), isTrue);
      expect(await db.select('SELECT x FROM b'), hasLength(1));
    });

    test('a failure undoes that migration only and can be retried', () async {
      final broken = Migration.sql(
        '0002_b',
        'CREATE TABLE b (x INTEGER); INSERT INTO nowhere VALUES (1);',
      );
      await expectLater(
        Migrator(db, [first, broken]).migrate(),
        refuses('"0002_b" failed'),
      );
      await db.select('SELECT x FROM a');
      await expectLater(
        db.select('SELECT x FROM b'),
        throwsA(isA<DatabaseException>()),
      );
      expect(await Migrator(db, [first, second]).migrate(), ['0002_b']);
    });

    test('Dart migrations run in the transaction too', () async {
      final migrator = Migrator(db, [
        Migration.run('0001_x', (tx) async {
          await add('a', on: tx);
          throw StateError('no');
        }),
      ]);
      await expectLater(migrator.migrate(), refuses('failed'));
      expect(await names(), isEmpty);
      expect((await migrator.status()).single.isApplied, isFalse);
    });

    test('refuse edited, vanished and late migrations', () async {
      await Migrator(db, [first, second]).migrate();
      final edited = Migration.sql('0001_a', 'CREATE TABLE a (y INTEGER);');
      await expectLater(
        Migrator(db, [edited, second]).migrate(),
        refuses('edited'),
      );
      await expectLater(Migrator(db, [first]).migrate(), refuses('missing'));
      await expectLater(
        Migrator(db, [
          first,
          second,
          Migration.sql('0001_b', 'CREATE TABLE c (x INTEGER)'),
        ]).migrate(),
        refuses('would run after'),
      );
    });

    test('delete data only when told to', () async {
      await Migrator(db, [first]).migrate();
      final migrator = Migrator(db, [
        first,
        Migration.sql('0002_drop', '-- gone\nDROP TABLE a;'),
      ]);
      await expectLater(migrator.migrate(), refuses('deletes data'));
      await db.select('SELECT x FROM a');
      expect(await migrator.migrate(allowDestructive: true), ['0002_drop']);
    });

    test('reject bad definitions', () {
      expect(() => Migrator(db, [first, first]), throwsArgumentError);
      expect(() => Migration.sql('../x', 'SELECT 1'), throwsArgumentError);
      for (final sql in ['BEGIN; SELECT 1', 'SELECT 1; commit;', 'ROLLBACK']) {
        expect(() => Migration.sql('1', sql), throwsArgumentError, reason: sql);
      }
      // Not a transaction: the body of a trigger, a comment, a clause.
      Migration.sql(
        '1',
        'CREATE TRIGGER t AFTER INSERT ON a BEGIN SELECT 1; END;',
      );
      Migration.sql('1', '-- commit;\nSELECT 1');
      expect(
        Migration.sql(
          '1',
          'CREATE TABLE t (x INT REFERENCES a ON DELETE CASCADE)',
        ).destructive,
        isFalse,
      );
      expect(
        Migration.sql('1', 'A;\r\nB').checksum,
        Migration.sql('1', 'A;\nB').checksum,
      );
    });
  });

  group('repository', () {
    test('creates, reads, updates and deletes', () async {
      final items = Items(db);
      final a = await items.insert({'name': 'a', 'owner': 1});
      final b = await items.insert({'name': 'b'});
      expect((await items.find(a.id))!.name, 'a');
      expect(await items.find(999), isNull);
      expect((await items.findBy({'owner': null}))!.id, b.id);
      expect(await items.count(), 2);
      expect(await items.count({'owner': 1}), 1);
      expect((await items.list(descending: true)).map((i) => i.name), [
        'b',
        'a',
      ]);
      expect((await items.list(limit: 1, offset: 1)).single.name, 'b');
      expect((await items.update(a.id, {'name': 'c'}))!.name, 'c');
      expect(await items.delete(a.id), isTrue);
      expect(await items.delete(a.id), isFalse);
      expect((await items.query('SELECT * FROM items')).single.name, 'b');
    });

    test('limits changes to rows matching where', () async {
      final items = Items(db);
      final item = await items.insert({'name': 'a', 'owner': 1});
      expect(
        await items.update(item.id, {'name': 'x'}, where: {'owner': 2}),
        isNull,
      );
      expect(await items.delete(item.id, where: {'owner': 2}), isFalse);
      // A condition on the key cannot replace the key itself.
      final other = await items.insert({'name': 'b', 'owner': 1});
      expect(await items.delete(999, where: {'id': other.id}), isFalse);
      expect(await names(), ['a', 'b']);
    });

    test('takes only plain identifiers as names', () async {
      final items = Items(db);
      const hostile = 'name = name; DROP TABLE items; --';
      expect(() => items.list(orderBy: hostile), throwsArgumentError);
      expect(() => items.list(where: {hostile: 1}), throwsArgumentError);
      await expectLater(items.insert({hostile: 1}), throwsArgumentError);
      await expectLater(items.update(1, {hostile: 1}), throwsArgumentError);
      expect(await items.count(), 0);
    });
  });
}
