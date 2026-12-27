---
title: Basis data
description: Menyambungkan SQLite atau PostgreSQL, menulis migrasi, dan menjalankan SQL dari aplikasi LAHG.
section: Paket
---

`lahg_db` membuka basis data saat server mulai, menjalankan migrasi, dan menutupnya setelah request terakhir. SQLite sudah termasuk, PostgreSQL adalah paket tambahan. Tidak ada ORM: Anda menulis SQL. Tambahkan paketnya seperti dijelaskan di [Struktur proyek](/docs/project-structure#menambah-paket).

## Menyambungkan

```dart
import 'dart:io';

import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';

PluginRegistry createPlugins() => PluginRegistry(environment: Platform.environment)
  ..register(
    DatabasePlugin(
      migrations: (dialect) => [
        Migration.sql(
          '0001_notes',
          'CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL)',
        ),
      ],
    ),
  );

LahgServer createApp({int port = 8080}) => LahgServer(
  root: '.',
  port: port,
  views: 'views',
  publicDir: 'public',
  plugins: createPlugins(),
  health: HealthChecks(checks: {'database': databaseAnswers}),
  routes: (app) => app.get(
    '/api/notes',
    handler: (request, params) async {
      final database = request.context.read<Database>();
      return JsonResult(await database.select('SELECT id, body FROM notes'));
    },
  ),
);
```

Berikan alamatnya lewat variabel lingkungan:

```console
DATABASE_URL=sqlite:data/app.db lahg dev
```

Di PowerShell:

```console
$env:DATABASE_URL = 'sqlite:data/app.db'
lahg dev
```

| Alamat | Basis data |
|---|---|
| `sqlite:data/app.db` | Berkas, relatif terhadap folder tempat server dijalankan. Foldernya dibuat bila belum ada. |
| `sqlite::memory:` | Di memori; cocok untuk pengujian |
| `postgres://user:password@host/name` | PostgreSQL, setelah [drivernya didaftarkan](#postgresql) |

## Pengaturan

| Pengaturan | Variabel | Bawaan |
|---|---|---|
| `url` | `DATABASE_URL` | wajib |
| `connectAttempts` | `DATABASE_CONNECT_ATTEMPTS` | 5 |
| `migrate` | `DATABASE_MIGRATE` | `true` |

Bila server basis data belum dapat dihubungi, plugin mencoba lagi dengan jeda yang terus berlipat dua. Bila basis data tidak dapat dibuka atau dimigrasikan, server LAHG tidak berjalan.

## Membaca dan menulis

```dart
import 'package:lahg_db/lahg_db.dart';

Future<void> example(Database database) async {
  await database.execute('INSERT INTO notes (body) VALUES (?)', ['Beli susu']);
  final rows = await database.select(
    'SELECT id, body FROM notes WHERE body LIKE ?',
    ['%susu%'],
  );
  for (final row in rows) {
    print('${row['id']}: ${row['body']}');
  }
}
```

`select` mengembalikan daftar map, `execute` jumlah baris yang berubah. Berikan nilai lewat `?`, juga di PostgreSQL. Jangan menyusun SQL dari teks milik pengunjung.

## Transaksi

```dart
import 'package:lahg_db/lahg_db.dart';

Future<void> transfer(Database database, int from, int to, int amount) =>
    database.transaction((tx) async {
      await tx.execute(
        'UPDATE accounts SET balance = balance - ? WHERE id = ?',
        [amount, from],
      );
      await tx.execute(
        'UPDATE accounts SET balance = balance + ? WHERE id = ?',
        [amount, to],
      );
    });
```

Transaksi disimpan saat fungsinya selesai, dan dibatalkan saat fungsinya melempar. `transaction` di dalam transaksi menjadi savepoint. `database.retryTransaction(...)` mengulanginya bila kalah dari transaksi lain yang berjalan bersamaan, sampai tiga kali secara keseluruhan.

## Migrasi

Setiap migrasi berjalan satu kali, menurut urutan id-nya. Id yang sudah dijalankan dicatat di tabel `lahg_migrations`.

- Jangan mengubah atau menghapus migrasi yang sudah dijalankan: server menolak berjalan. Tulis migrasi baru.
- Migrasi baru harus berada di urutan setelah yang sudah dijalankan. Awali id dengan nomor berdigit tetap, misalnya `0002_tags`.
- SQL dengan `DROP`, `TRUNCATE`, atau `DELETE FROM` tidak pernah dijalankan plugin. Jalankan sendiri dengan `Migrator(database, migrations).migrate(allowDestructive: true)`.
- Beberapa proses boleh mulai bersamaan. Yang lain menunggu proses yang sedang bermigrasi.
- Tidak ada migrasi mundur.

`Migration.fromDirectory(Directory('migrations'))` membaca berkas `.sql`. `Migration.run(id, (db) async {...})` menjalankan kode Dart. Paket lain menyediakan migrasinya sendiri, misalnya `DatabaseSessionStore.migration('0002_sessions')`, dan Anda memilih id-nya.

Dengan `migrate: false`, server menolak berjalan selama ada migrasi yang belum dijalankan. Cara ini cocok bila migrasi adalah langkah terpisah dalam deployment.

## Repository

`Repository` menyediakan operasi umum untuk satu tabel:

```dart
import 'package:lahg_db/lahg_db.dart';

typedef Note = ({int id, String body});

class Notes extends Repository<Note> {
  Notes(super.database) : super(table: 'notes');

  @override
  Note fromRow(Map<String, Object?> row) =>
      (id: row['id']! as int, body: row['body']! as String);
}

Future<void> example(Database database, int user) async {
  final notes = Notes(database);
  final note = await notes.insert({'user_id': user, 'body': 'Beli susu'});
  await notes.update(note.id, {'body': 'Beli kopi'}, where: {'user_id': user});
  final latest = await notes.list(
    where: {'user_id': user},
    orderBy: 'id',
    descending: true,
    limit: 20,
  );
  print(latest.length);
}
```

Dengan menulis pemiliknya di `where:`, pemeriksaan kepemilikan menjadi bagian dari pernyataan SQL-nya.

## PostgreSQL

Tambahkan `lahg_database_postgres`, lalu daftarkan sebelum server mulai:

```dart
import 'package:lahg_database_postgres/lahg_database_postgres.dart';

Future<void> main() async {
  PostgresDatabase.register();
  // lalu: await createApp().start();
}
```

Perbedaannya dengan SQLite:

- Bawaan `sslmode` adalah `verify-full`, dan `disable` untuk localhost.
- Setelah satu pernyataan gagal, transaksinya hanya dapat dibatalkan. Bungkus pernyataan itu dalam `transaction` di dalam transaksi bila Anda ingin melanjutkan.
- Bilangan `int` tidak masuk ke kolom `TEXT`.
- `NUMERIC` tiba sebagai `String`, waktu sebagai `DateTime`, dan `JSON` sudah diurai.
- `?` selalu berarti parameter. Untuk operator JSON `?`, tulis `jsonb_exists(col, 'key')`.

`dialect` di `migrations: (dialect) => [...]` memberi tahu basis data mana yang dipakai, untuk SQL yang berbeda.

## Kesalahan

Driver melempar [`DatabaseException`](/docs/api-database#databaseexception) dengan `kind`, misalnya `uniqueViolation`:

```dart
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';

Future<void> addTag(Database database, String name) async {
  try {
    await database.execute('INSERT INTO tags (name) VALUES (?)', [name]);
  } on DatabaseException catch (error) {
    if (error.kind != DatabaseErrorKind.uniqueViolation) rethrow;
    throw ApiException(
      status: 409,
      code: 'tag_exists',
      message: 'Tag ini sudah ada',
    );
  }
}
```

Pesannya menyebut tabel dan kolom, tidak pernah nilai atau alamat basis data. `cause` adalah error asli drivernya dan dapat memuat nilai.

## SQLite tanpa await

`SqliteDatabase` juga memiliki `selectSync`, `executeSync`, dan `transactionSync`. `executeSync` melempar `StateError` selama transaksi async milik pemanggil lain masih terbuka. Kunci asing hanya diperiksa bila basis data dibuka dengan `foreignKeys: true`. Rinciannya ada di [`SqliteDatabase`](/docs/api-database#sqlitedatabase).
