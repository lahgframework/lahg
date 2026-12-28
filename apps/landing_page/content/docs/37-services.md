---
title: Service
description: Membagi kode server menjadi repository, service, dan server function, serta memakai paket Dart seperti Redis.
section: Server
---

Halaman ini membahas sisi server dari [halaman tugas](/docs/ui#halaman-yang-berbicara-dengan-server): bagaimana membaginya, dan bagaimana memakai paket Dart apa pun di dalamnya.

## Pembagian tugas

| Bagian | Ditulis dengan | Yang diketahuinya |
|---|---|---|
| Halaman dan komponen | `.lah` | Nama server function, dan apakah sesuatu sedang berjalan, berhasil, atau gagal |
| Server function | Dart | Siapa yang boleh memanggil, dan masukan yang sah |
| Service | Dart | Aturan aplikasi |
| Repository | Dart | SQL |

Sebuah klik turun melalui tabel ini, dan jawabannya kembali ke atas. Hanya baris pertama yang dikirim ke browser.

Pembagian ini adalah saran. LAHG tidak mencari class jenis tertentu, dan server function tanpa aturan sendiri boleh langsung memakai repository.

## Repository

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

/// Tabel tugas: hanya SQL.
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

[`Repository`](/docs/database#repository) memiliki `find`, `list`, `count`, `insert`, `update`, dan `delete`. Tambahkan method dengan SQL Anda sendiri bila itu tidak cukup.

## Service

`lib/task_service.dart`:

```dart
import 'package:lahg_server/lahg_server.dart';

import 'tasks.dart';

/// Yang dilakukan aplikasi dengan tugas.
class TaskService {
  TaskService(this._tasks);

  final Tasks _tasks;

  Future<List<Task>> list() => _tasks.list(orderBy: 'id');

  Future<Task> add(String title) async {
    if (await _tasks.count({'done': 0}) >= 20) {
      throw ApiException(
        status: 409,
        code: 'too_many_tasks',
        message: 'Selesaikan satu tugas sebelum menambah yang baru',
      );
    }
    return _tasks.insert({'title': title});
  }

  Future<void> finish(int id) async {
    await _tasks.update(id, {'done': 1});
  }

  Future<void> remove(int id) async {
    await _tasks.delete(id);
  }
}
```

Service adalah class biasa. Yang dibutuhkannya datang lewat constructor. [`ApiException`](/docs/api-server#apiexception) sampai ke halaman sebagai `error` dari action, beserta pesannya. Error lain tiba tanpa detail dan dicatat di log.

## Server function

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
      handler: (context, _) async => [
        for (final task in await context.read<TaskService>().list())
          task.toJson(),
      ],
    )
    ..serverFunction(
      'tasks.add',
      access: Access.public,
      input: Field.object({'title': Field.string(min: 1, max: 80, trim: true)}),
      handler: (context, input) async {
        final title = input['title']! as String;
        return (await context.read<TaskService>().add(title)).toJson();
      },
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

`access` dan `input` diperiksa sebelum handler berjalan. `Access.public` mengizinkan semua orang. Bila aplikasi memiliki akun, pakai [aturan lain](/docs/server-functions#akses), dan periksa di service apakah tugas itu milik pemanggilnya.

`cycle.query('tasks.list')`, `cycle.action('tasks.add')`, dan `reload: ['tasks.list']` merujuk ke nama-nama ini. Server [memberi peringatan](/docs/hooks#nama-dan-opsi-yang-salah) bila namanya tidak ada.

## Menyatukannya

`lib/app.dart`:

```dart
import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';

import 'task_functions.dart';
import 'task_service.dart';
import 'tasks.dart';

LahgServer createApp({int port = 8080, String database = 'data/app.db'}) =>
    LahgServer(
      root: '.',
      port: port,
      views: 'views',
      publicDir: 'public',
      routes: (app) {
        app
          ..provide<Database>((_) async {
            final opened = await SqliteDatabase.open(database);
            await Migrator(opened, [Tasks.migration]).migrate();
            return opened;
          }, dispose: (database) => database.close())
          ..provide<Tasks>((app) => Tasks(app.read<Database>()))
          ..provide<TaskService>((app) => TaskService(app.read<Tasks>()));
        taskFunctions(app);
      },
    );
```

`provide` membuat satu objek untuk seluruh server, menurut urutan ini, sebelum request pertama. `dispose` berjalan saat server berhenti, dengan urutan terbalik. Handler mengambil objeknya dengan `context.read<TaskService>()`.

> Satu objek melayani semua request secara bersamaan. Jangan menyimpan data milik satu pengunjung di field-nya.

## Paket lain: Redis

Klien untuk layanan luar juga sebuah service. Dengan paket `redis` dari pub.dev.

`lib/visits.dart`:

```dart
import 'package:redis/redis.dart';

/// Menghitung kunjungan di Redis, sehingga semua proses berbagi satu hitungan.
class Visits {
  Visits._(this._connection, this._redis);

  final RedisConnection _connection;
  final Command _redis;

  static Future<Visits> open(String host, int port) async {
    final connection = RedisConnection();
    return Visits._(connection, await connection.connect(host, port));
  }

  Future<int> add(String page) async =>
      await _redis.send_object(['INCR', 'visits:$page']) as int;

  Future<void> close() => _connection.close();
}
```

```dart
import 'package:lahg_server/lahg_server.dart';

import 'visits.dart';

void routes(Lahg app) {
  app.provide<Visits>(
    (_) => Visits.open('127.0.0.1', 6379),
    dispose: (visits) => visits.close(),
  );
}
```

`provide` menunggu sampai tersambung. Bila gagal, server tidak berjalan. Klien ini tidak menyambung lagi dengan sendirinya setelah koneksinya putus; tambahkan itu sebelum Anda mengandalkannya. Bagian lain aplikasi mengenal `Visits`, bukan Redis, sehingga pengujian dapat menyediakan yang lain.

Untuk hasil yang mahal dihitung ada [`lahg_cache`](/docs/cache). `CacheStore`-nya dapat Anda tulis dengan Redis.

## Pekerjaan yang lama

`Future` tidak membuat perhitungan berjalan berdampingan: selama menghitung, server tidak menjawab siapa pun. Dengan `Isolate.run`, server tetap menjawab.

`lib/reports.dart`:

```dart
import 'dart:isolate';

/// Pekerjaan berat berjalan di isolate sendiri, sehingga server tetap menjawab.
class Reports {
  Future<Map<String, int>> words(List<String> titles) =>
      Isolate.run(() => _count(titles));
}

Map<String, int> _count(List<String> titles) {
  final counts = <String, int>{};
  for (final title in titles) {
    for (final word in title.toLowerCase().split(' ')) {
      counts[word] = (counts[word] ?? 0) + 1;
    }
  }
  return counts;
}
```

Yang masuk dan keluar disalin. Berikan data biasa seperti di atas, bukan basis data, koneksi, atau request. Memulai isolate juga butuh waktu, jadi pakailah untuk pekerjaan yang benar-benar menahan request lain, bukan untuk setiap query.

Action yang menunggunya berstatus `busy` selama itu, dan action lain di halaman yang sama menunggu giliran.

## Pengujian

Service tidak memerlukan server.

`test/task_service_test.dart`:

```dart
import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:tasks_app/task_service.dart';
import 'package:tasks_app/tasks.dart';
import 'package:test/test.dart';

void main() {
  test('paling banyak dua puluh tugas terbuka', () async {
    final database = await SqliteDatabase.memory();
    addTearDown(database.close);
    await Migrator(database, [Tasks.migration]).migrate();
    final service = TaskService(Tasks(database));
    for (var i = 1; i <= 20; i++) {
      await service.add('Tugas $i');
    }
    await expectLater(service.add('Satu lagi'), throwsA(isA<ApiException>()));
    await service.finish(1);
    expect((await service.add('Satu lagi')).title, 'Satu lagi');
  });
}
```

Untuk memanggil server function dan menguji halaman, lihat [Pengujian](/docs/testing).
