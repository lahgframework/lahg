---
title: API basis data
description: Referensi lahg_database, driver SQLite dan PostgreSQL, migrasi, Repository, serta DatabasePlugin dari lahg_db.
section: Referensi API
---

Tiga paket bekerja bersama:

| Paket | Isi |
|---|---|
| `lahg_database` | Kontrak `Database`, driver SQLite, migrasi, dan `Repository` |
| `lahg_database_postgres` | Driver PostgreSQL |
| `lahg_db` | Plugin untuk aplikasi LAHG; mengekspor `lahg_database` |

Semua nama di halaman ini stable. Panduannya ada di [Basis data](/docs/database).

## Database

Kontrak yang dipenuhi setiap driver. Tidak ada query builder maupun ORM: Anda menulis SQL.

```dart
Future<List<Map<String, Object?>>> select(String sql, [List<Object?> params = const []])
Future<int> execute(String sql, [List<Object?> params = const []])
Future<void> executeScript(String sql)
Future<T> transaction<T>(Future<T> Function(Database) body)
Future<void> close()
SqlDialect get dialect
static Database connect(String url)
static void register(String scheme, Database Function(String) factory)
```

| Anggota | Arti |
|---|---|
| `select` | Menjalankan query dan mengembalikan setiap baris sebagai map menurut nama kolom. |
| `execute` | Menjalankan perintah tanpa baris hasil; mengembalikan jumlah baris yang berubah. |
| `executeScript` | Menjalankan beberapa perintah yang dipisahkan `;`, tanpa parameter. |
| `transaction` | Menyimpan bila `body` selesai, membatalkan bila `body` melempar error. |
| `close` | Menutup koneksi. |
| `dialect` | `SqlDialect.sqlite` atau `SqlDialect.postgres`. |
| `Database.connect` | Membuka alamat dengan driver yang terdaftar untuk skemanya. `FormatException` bila tidak ada. |
| `Database.register` | Mendaftarkan driver untuk sebuah skema alamat. |

Tulis `?` di SQL dan berikan nilainya lewat `params`. Jangan menyusun nilai ke dalam teks SQL.

Pemanggilan pada `Database` yang sama di dalam `body` ikut dalam transaksi itu. `transaction` di dalam transaksi adalah savepoint yang dapat batal sendiri. Objek yang diterima `body` tidak dapat dipakai setelah transaksi berakhir.

```dart
import 'package:lahg_database/lahg_database.dart';

Future<void> transfer(Database db, int from, int to, int amount) =>
    db.transaction((tx) async {
      const sql = 'UPDATE accounts SET balance = balance + ? WHERE id = ?';
      await tx.execute(sql, [-amount, from]);
      await tx.execute(sql, [amount, to]);
    });
```

## DatabaseException

```dart
DatabaseException(String message, {DatabaseErrorKind kind = DatabaseErrorKind.other, Object? cause, StackTrace? stackTrace})
```

Semua kegagalan dari basis data, dengan kode `LAHG_DB1001`. `message` menyebut tabel dan kolom, tidak pernah nilainya. `cause` adalah error dari driver dan dapat memuat nilai.

| `kind` | Arti |
|---|---|
| `uniqueViolation` | Nilai unik atau primary key sudah ada |
| `foreignKeyViolation` | Baris yang dirujuk tidak ada, atau masih dirujuk |
| `notNullViolation` | Kolom wajib tidak diisi |
| `checkViolation` | Ditolak oleh `CHECK` |
| `conflict` | Kalah dari transaksi lain; mencoba lagi mungkin berhasil |
| `connection` | Basis data tidak dapat dihubungi |
| `timeout` | Melebihi batas waktu |
| `other` | Selain itu, misalnya SQL yang salah |

`isRetryable` bernilai `true` untuk `conflict`.

## SQLite

### SqliteDatabase

SQLite sudah termasuk; tidak ada yang perlu dipasang.

```dart
SqliteDatabase.open(String path, {bool foreignKeys = false, Duration busyTimeout = const Duration(seconds: 5)})
SqliteDatabase.memory({bool foreignKeys = false})
SqliteDatabase.openIn(Directory directory, String name, {bool foreignKeys = false})
SqliteDatabase.openUrl(String url)
```

| Constructor | Arti |
|---|---|
| `open` | Membuka berkas; membuatnya beserta foldernya bila belum ada. Jangan menyusun `path` dari masukan pengguna. |
| `memory` | Basis data kosong di memori, untuk pengujian. |
| `openIn` | Untuk nama berkas yang berasal dari luar program. Nama yang keluar dari `directory` melempar `ArgumentError`. |
| `openUrl` | Dipakai oleh `Database.connect('sqlite:data/app.db')`. |

SQLite mengabaikan foreign key kecuali `foreignKeys: true`. `busyTimeout` adalah lama menunggu bila proses lain sedang memegang berkasnya.

Selain kontrak `Database`, driver ini memiliki method sinkron:

```dart
List<Map<String, Object?>> selectSync(String sql, [List<Object?> params = const []])
int executeSync(String sql, [List<Object?> params = const []])
T transactionSync<T>(T Function(SqliteDatabase) body)
```

`executeSync` melempar `StateError` selama transaksi asinkron milik pemanggil lain masih terbuka.

## PostgreSQL

### PostgresDatabase

```dart
PostgresDatabase(PostgresConfig config)
static Future<PostgresDatabase> open(PostgresConfig config)
static void register()
```

| Anggota | Arti |
|---|---|
| `PostgresDatabase(config)` | Membuat pool tanpa menghubungi server. |
| `PostgresDatabase.open(config)` | Membuat pool dan memastikan server menjawab. |
| `PostgresDatabase.register()` | Membuat `Database.connect('postgres://...')` memakai driver ini. |

### PostgresConfig

```dart
PostgresConfig({required String host, int port = 5432, required String database, String? username, String? password, SslMode? sslMode, int maxConnections = 10, Duration connectTimeout = const Duration(seconds: 10), Duration queryTimeout = const Duration(seconds: 30)})
PostgresConfig.fromUrl(String url)
PostgresConfig.fromEnv([Map<String, String>? environment])
```

| Pengaturan | Bawaan | Di alamat |
|---|---|---|
| `sslMode` | `verifyFull`; `disable` untuk localhost | `?sslmode=verify-full`, `require`, `disable` |
| `maxConnections` | 10 | `?max_connections=20` |
| `connectTimeout` | 10 detik | |
| `queryTimeout` | 30 detik | |

`fromEnv` membaca `DATABASE_URL`, atau `PGHOST`, `PGPORT`, `PGDATABASE`, `PGUSER`, `PGPASSWORD`, dan `PGSSLMODE`. Alamat yang salah melempar `FormatException`, `host` atau `database` yang kosong `ArgumentError`. `toString()` tidak memuat kata sandi.

```dart
import 'package:lahg_database_postgres/lahg_database_postgres.dart';

Future<void> main() async {
  final db = await PostgresDatabase.open(PostgresConfig.fromEnv());
  final rows = await db.select('SELECT * FROM notes WHERE user_id = ?', [7]);
  print(rows.length);
  await db.close();
}
```

## Migrasi

### Migration

```dart
Migration.sql(String id, String sql, {bool? destructive})
Migration.run(String id, Future<void> Function(Database) run, {bool destructive = false})
static List<Migration> fromDirectory(Directory directory)
```

Satu langkah perubahan skema. `id` terdiri dari huruf, angka, `.`, `_`, dan `-`; urutan id sebagai teks menentukan urutan jalannya.

| Anggota | Arti |
|---|---|
| `Migration.sql` | Perintah SQL yang dipisahkan `;`. `DROP`, `TRUNCATE`, dan `DELETE FROM` dikenali sebagai `destructive`. |
| `Migration.run` | Migrasi dalam Dart. Tandai sendiri dengan `destructive: true` bila menghapus data. |
| `Migration.fromDirectory` | Semua berkas `*.sql` di sebuah folder; nama berkas menjadi id. |
| `checksum` | Sidik SQL-nya, untuk mengetahui perubahan kemudian. |

Id yang salah bentuk, atau SQL yang memuat `BEGIN`, `COMMIT`, atau `ROLLBACK`, melempar `ArgumentError`.

### Migrator

```dart
Migrator(Database database, Iterable<Migration> migrations)
Future<List<String>> migrate({bool allowDestructive = false})
Future<List<MigrationStatus>> status()
```

`migrate` menjalankan migrasi yang belum diterapkan dan mengembalikan id-nya. Setiap migrasi berjalan dalam satu transaksi bersama catatannya di tabel `lahg_migrations`. `status` mengembalikan `MigrationStatus` untuk setiap migrasi: `id`, `appliedAt`, `isApplied`, dan `problem`.

`migrate` melempar `MigrationException` tanpa mengubah apa pun bila:

- migrasi yang sudah diterapkan diubah atau dihapus dari kode;
- migrasi baru berurutan sebelum yang sudah diterapkan;
- sebuah migrasi menghapus data dan `allowDestructive` tidak diisi.

Bila sebuah migrasi gagal, migrasi itu dibatalkan dan yang sebelumnya tetap berlaku. Id ganda melempar `ArgumentError` dari constructor.

```dart
import 'package:lahg_database/lahg_database.dart';

Future<void> main() async {
  final db = SqliteDatabase.open('data/app.db');
  final applied = await Migrator(db, [
    Migration.sql(
      '0001_notes',
      'CREATE TABLE notes (id INTEGER PRIMARY KEY, body TEXT NOT NULL)',
    ),
  ]).migrate();
  print('diterapkan: $applied');
  await db.close();
}
```

## Repository

Mengubah baris satu tabel menjadi objek. Pemakaiannya opsional.

```dart
Repository<T>(Database database, {required String table, String primaryKey = 'id'})
```

| Method | Arti |
|---|---|
| `fromRow(Map<String, Object?> row)` | Membuat objek dari satu baris. Wajib diimplementasikan. |
| `find(Object id)` | Baris dengan primary key itu, atau `null`. |
| `findBy(Map<String, Object?> where)` | Baris pertama yang cocok, atau `null`. |
| `list({where, orderBy, descending, limit, offset})` | Baris yang cocok, diurutkan menurut `orderBy` atau primary key. |
| `count([where])` | Jumlah baris yang cocok. |
| `insert(Map<String, Object?> values)` | Menambah baris dan mengembalikannya seperti yang tersimpan. |
| `update(Object id, Map<String, Object?> values, {where})` | Mengubah baris dan mengembalikannya, atau `null` bila tidak ada yang cocok. |
| `delete(Object id, {where})` | Menghapus baris; `true` bila ada yang terhapus. |
| `query(String sql, [params])` | SQL Anda sendiri, dengan hasil sebagai objek. |

Nilai `null` di `where` berarti `IS NULL`. `offset` hanya berlaku bersama `limit`. Nama tabel dan kolom harus berupa pengenal biasa; selain itu `ArgumentError`. Map `values` yang kosong juga melempar `ArgumentError`.

```dart
import 'package:lahg_database/lahg_database.dart';

class Note {
  const Note(this.id, this.body);

  final int id;
  final String body;
}

class Notes extends Repository<Note> {
  Notes(super.database) : super(table: 'notes');

  @override
  Note fromRow(Map<String, Object?> row) =>
      Note(row['id']! as int, row['body']! as String);

  Future<List<Note>> latestOf(String userId) => list(
    where: {'user_id': userId},
    orderBy: 'id',
    descending: true,
    limit: 20,
  );
}
```

## lahg_db

### DatabasePlugin

```dart
DatabasePlugin({Iterable<Migration> Function(SqlDialect)? migrations})
```

Plugin `lahg.db`: membuka basis data saat server mulai, menerapkan migrasi, dan menutupnya setelah request terakhir. Handler mengambilnya dengan `context.read<Database>()`.

| Pengaturan | Variabel | Bawaan | Arti |
|---|---|---|---|
| `url` | `DATABASE_URL` | wajib | `sqlite:data/app.db` atau `postgres://user:password@host/name` |
| `connectAttempts` | `DATABASE_CONNECT_ATTEMPTS` | 5 | Berapa kali mencoba menghubungi, 1 sampai 100 |
| `migrate` | `DATABASE_MIGRATE` | `true` | Dengan `false`, server menolak berjalan bila masih ada migrasi yang belum diterapkan |

Migrasi yang menghapus data tidak pernah dijalankan plugin ini. Jalankan sendiri dengan `Migrator(...).migrate(allowDestructive: true)`.

### DatabaseConfig dan openDatabase

```dart
DatabaseConfig(String url, {int connectAttempts = 5, Duration retryDelay = const Duration(milliseconds: 500)})
DatabaseConfig.fromEnv(Map<String, String> environment, {String? fallback})
Future<Database> openDatabase(DatabaseConfig config, {void Function(String)? log})
```

Membuka basis data tanpa plugin. `openDatabase` memastikan basis data menjawab, dan mencoba lagi bila server belum dapat dihubungi. Jedanya dimulai dari `retryDelay` dan berlipat dua setiap kali, paling lama sepuluh detik. Berkas SQLite yang tidak dapat dibuka langsung gagal.

Alamat yang tidak ada atau salah bentuk, serta driver yang tidak dikenal, melempar `ConfigurationError` dengan kode `LAHG_DB1002`.

### retryTransaction

```dart
Future<T> retryTransaction<T>(Future<T> Function(Database) body, {int attempts = 3})
```

Extension pada `Database`. Sama seperti `transaction`, tetapi mengulang `body` bila kalah dari transaksi lain. Yang dilakukan `body` di luar basis data harus aman bila diulang.

### databaseAnswers

```dart
FutureOr<bool> databaseAnswers(Lahg app)
```

Pemeriksaan untuk [`HealthChecks`](/docs/api-server#healthchecks): `HealthChecks(checks: {'database': databaseAnswers})`.
