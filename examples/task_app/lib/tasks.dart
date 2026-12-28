import 'package:lahg_database/lahg_database.dart';

class Task {
  const Task(this.id, this.title, {required this.done});

  final int id;
  final String title;
  final bool done;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'done': done};
}

/// The tasks table: SQL and nothing else.
class Tasks extends Repository<Task> {
  Tasks(super.database) : super(table: 'tasks');

  static final Migration migration = Migration.sql('0001_tasks', '''
    CREATE TABLE tasks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      done INTEGER NOT NULL DEFAULT 0
    );
  ''');

  @override
  Task fromRow(Map<String, Object?> row) =>
      Task(row['id']! as int, row['title']! as String, done: row['done'] == 1);
}
