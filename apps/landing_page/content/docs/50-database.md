---
title: Basis data
description: Penyimpanan data dengan SQLite atau PostgreSQL, migrasi, repository, dan service.
section: Aplikasi
---

Tambahkan [paket](/docs/getting-started#menambah-paket-lahg) `lahg_database`. SQLite sudah termasuk di dalamnya. Contoh berikut memindahkan daftar tugas dari memori ke basis data.

## Tabel dan migrasi

`lib/tasks.dart`:

```dart
import 'package:lahg_database/lahg_database.dart';

class Task {
  const Task(this.id, this.title, {required this.done});

  final int id;
  final String title;
  final bool done;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'done': done};
}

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
```

`Repository` menyediakan `find`, `list`, `count`, `insert`, `update`, dan `delete` untuk satu tabel.

Setiap migrasi dijalankan satu kali menurut urutan id-nya. Jangan mengubah migrasi yang sudah dijalankan; tambahkan migrasi baru, misalnya `0002_due_date`. Migrasi yang menghapus data, seperti `DROP`, ditolak kecuali dijalankan dengan `migrate(allowDestructive: true)`.

## Aturan aplikasi

Tempatkan aturan aplikasi di sebuah service, yaitu class Dart biasa:

`lib/task_service.dart`:

```dart
import 'package:lahg_server/lahg_server.dart';

import 'tasks.dart';

class TaskService {
  TaskService(this._tasks);

  final Tasks _tasks;

  Future<List<Task>> list() => _tasks.list(orderBy: 'id');

  Future<void> add(String title) async {
    if (await _tasks.count({'done': 0}) >= 20) {
      throw ApiException(
        status: 409,
        code: 'too_many_tasks',
        message: 'Selesaikan satu tugas terlebih dahulu',
      );
    }
    await _tasks.insert({'title': title});
  }

  Future<void> finish(int id) => _tasks.update(id, {'done': 1});

  Future<void> remove(int id) => _tasks.delete(id);
}
```

`lib/task_functions.dart`:

```dart
import 'package:lahg_server/lahg_server.dart';

import 'task_service.dart';

void taskFunctions(Lahg app) {
  final id = Field.object({'id': Field.integer()});
  app
    ..serverFunction(
      'tasks.list',
      access: Access.public,
      input: Field.nothing(),
      handler: (context, input) async => [
        for (final task in await context.read<TaskService>().list())
          task.toJson(),
      ],
    )
    ..serverFunction(
      'tasks.add',
      access: Access.public,
      input: Field.object({'title': Field.string(min: 1, max: 80, trim: true)}),
      handler: (context, input) =>
          context.read<TaskService>().add(input['title']! as String),
    )
    ..serverFunction(
      'tasks.finish',
      access: Access.public,
      input: id,
      handler: (context, input) =>
          context.read<TaskService>().finish(input['id']! as int),
    )
    ..serverFunction(
      'tasks.remove',
      access: Access.public,
      input: id,
      handler: (context, input) =>
          context.read<TaskService>().remove(input['id']! as int),
    );
}
```

## Menghubungkan basis data

`lib/app.dart`:

```dart
import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';

import 'task_functions.dart';
import 'task_service.dart';
import 'tasks.dart';

LahgServer createApp({
  int port = 8080,
  String database = 'sqlite:data/app.db',
}) => LahgServer(
  root: '.',
  port: port,
  views: 'views',
  publicDir: 'public',
  routes: (app) {
    app
      ..provide<Database>((_) async {
        final opened = Database.connect(database);
        await Migrator(opened, [Tasks.migration]).migrate();
        return opened;
      }, dispose: (database) => database.close())
      ..provide<TaskService>((app) => TaskService(Tasks(app.read<Database>())));
    taskFunctions(app);
  },
);
```

`provide` membuat satu objek saat server dimulai, dan `context.read` mengambilnya. Objek tersebut melayani semua permintaan, sehingga tidak boleh menyimpan data milik satu pengguna.

Paket lain dari pub.dev, misalnya klien Redis, didaftarkan dengan cara yang sama. Jalankan perhitungan yang lama dengan `Isolate.run` agar server tetap dapat melayani permintaan lain.

## SQL

```dart
import 'package:lahg_database/lahg_database.dart';

Future<List<Map<String, Object?>>> search(Database database, String text) =>
    database.select('SELECT id, title FROM tasks WHERE title LIKE ?', ['%$text%']);

Future<void> finishAll(Database database) => database.transaction((tx) async {
  await tx.execute('UPDATE tasks SET done = ?', [1]);
});
```

Kirimkan nilai melalui `?`. Jangan menggabungkan teks dari pengguna ke dalam SQL. Transaksi dibatalkan jika fungsinya gagal.

## PostgreSQL

Tambahkan paket `lahg_database_postgres`, kemudian daftarkan di `bin/server.dart` sebelum server dimulai:

```dart
import 'package:lahg_database_postgres/lahg_database_postgres.dart';

void main() {
  PostgresDatabase.register();
  // Kemudian jalankan createApp(database: 'postgres://…').start().
}
```

Ambil alamat basis data dari variabel lingkungan, karena alamat tersebut memuat kata sandi. SQL di dalam migrasi harus sesuai dengan basis data yang digunakan.
