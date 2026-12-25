// SQLite: queries, a transaction, migrations.
//
//   dart run example/sqlite.dart

import 'package:lahg_database/lahg_database.dart';

Future<void> main() async {
  final db = SqliteDatabase.memory(); // or .open('data/shop.db')

  await Migrator(db, [
    Migration.sql('0001_accounts', '''
      CREATE TABLE accounts (
        name TEXT PRIMARY KEY,
        balance INTEGER NOT NULL CHECK (balance >= 0)
      );
      INSERT INTO accounts VALUES ('ada', 100), ('bob', 0);
    '''),
  ]).migrate();

  // Values are always parameters, never part of the SQL text.
  final rows = await db.select('SELECT * FROM accounts WHERE name = ?', [
    'ada',
  ]);
  print(rows); // [{name: ada, balance: 100}]

  await transfer(db, from: 'ada', to: 'bob', amount: 30);
  try {
    await transfer(db, from: 'ada', to: 'bob', amount: 500);
  } on DatabaseException catch (error) {
    print(error.kind); // DatabaseErrorKind.checkViolation
  }
  // The failed transfer left nothing behind:
  print(await db.select('SELECT * FROM accounts ORDER BY name'));
  // [{name: ada, balance: 70}, {name: bob, balance: 30}]

  await db.close();
}

/// Both updates happen, or neither.
Future<void> transfer(
  Database db, {
  required String from,
  required String to,
  required int amount,
}) => db.transaction((tx) async {
  const change = 'UPDATE accounts SET balance = balance + ? WHERE name = ?';
  await tx.execute(change, [amount, to]);
  await tx.execute(change, [-amount, from]);
});
