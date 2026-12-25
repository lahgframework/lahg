import 'package:lahg_database/lahg_database.dart';

class Note {
  const Note({required this.id, required this.owner, required this.title});

  final int id;
  final int owner;
  final String title;

  /// What a client gets to see.
  Map<String, Object?> toJson() => {'id': id, 'title': title};
}

/// The notes table. Every method takes the owner, so no query can reach
/// somebody else's notes.
class Notes extends Repository<Note> {
  Notes(super.database) : super(table: 'notes');

  static Migration migration(SqlDialect dialect) {
    final id = switch (dialect) {
      SqlDialect.sqlite => 'INTEGER PRIMARY KEY AUTOINCREMENT',
      SqlDialect.postgres => 'BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY',
    };
    return Migration.sql('0003_notes', '''
      CREATE TABLE notes (
        id $id,
        owner BIGINT NOT NULL REFERENCES users (id),
        title TEXT NOT NULL,
        UNIQUE (owner, title)
      );
      CREATE TABLE note_counts (
        owner BIGINT PRIMARY KEY REFERENCES users (id),
        total INTEGER NOT NULL CHECK (total <= 100)
      );
    ''');
  }

  @override
  Note fromRow(Map<String, Object?> row) => Note(
    id: row['id']! as int,
    owner: row['owner']! as int,
    title: row['title']! as String,
  );

  Future<List<Note>> of(int owner) =>
      list(where: {'owner': owner}, descending: true);

  /// Adds a note and counts it, both or neither: the counter refuses the
  /// 101st note, which undoes the insert as well.
  Future<Note> add(int owner, String title) => database.transaction((tx) async {
    final note = await insert({'owner': owner, 'title': title});
    await tx.execute(
      'INSERT INTO note_counts (owner, total) VALUES (?, 1) '
      'ON CONFLICT (owner) DO UPDATE SET total = note_counts.total + 1',
      [owner],
    );
    return note;
  });

  /// Deletes a note of [owner]; `false` when there is no such note.
  Future<bool> remove(int owner, int id) => database.transaction((tx) async {
    if (!await delete(id, where: {'owner': owner})) return false;
    await tx.execute(
      'UPDATE note_counts SET total = total - 1 WHERE owner = ?',
      [owner],
    );
    return true;
  });
}
