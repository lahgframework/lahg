import 'package:lahg_db/lahg_db.dart';

class Notes extends Repository<String> {
  Notes(super.database) : super(table: 'notes');

  static final migration = Migration.sql(
    '0001_notes',
    'CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL)',
  );

  @override
  String fromRow(Map<String, Object?> row) => row['body']! as String;
}

Future<void> main() async {
  final database = await openDatabase(DatabaseConfig('sqlite::memory:'));
  try {
    await Migrator(database, [Notes.migration]).migrate();
    final notes = Notes(database);
    await database.retryTransaction((tx) async {
      await notes.insert({'body': 'Buy milk'});
      await notes.insert({'body': 'Water the plants'});
    });
    print(await notes.list(orderBy: 'id')); // [Buy milk, Water the plants]
  } finally {
    await database.close();
  }
}
