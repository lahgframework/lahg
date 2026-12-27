// Persistensi aplikasi todo — SQLite lewat paket lahg_database.
//
// Database milik aplikasi, jadi filenya berada di dalam folder app:
// `examples/todo_app/data/todos.db`. Direktori `data/` adalah area privat — lahg tidak
// pernah menyervenya sebagai aset statis, jadi file ini tak bisa diunduh
// lewat HTTP meski berada di bawah root web.
//
// Halaman `.lah` tidak bisa mengimpor Dart, jadi baca dilakukan oleh
// `data:` provider di main.dart yang menyalakan `allTodos()` sebagai prop.

import 'package:lahg_database/lahg_database.dart';

const _dbPath = 'examples/todo_app/data/todos.db';

late final SqliteDatabase _db;

/// Membuka database, membuat tabel saat pertama jalan, dan menanam data awal.
void openStore() {
  _db = SqliteDatabase.open(_dbPath);
  _db.executeSync('''
    CREATE TABLE IF NOT EXISTS todos (
      id      INTEGER PRIMARY KEY AUTOINCREMENT,
      judul   TEXT NOT NULL,
      selesai INTEGER NOT NULL DEFAULT 0,
      waktu   TEXT NOT NULL
    )
  ''');
  final count = _db.selectSync('SELECT COUNT(*) AS n FROM todos').first['n'];
  if (count == 0) _seed();
}

void _seed() {
  const seed = <List<Object?>>[
    ['Rancang struktur views/components/partials', 1, 'Senin, 09:15'],
    ['Tulis route code-first di main.dart', 1, 'Senin, 14:00'],
    ['Implementasi halaman daftar tugas', 0, 'Hari ini, 08:30'],
    ['Tambah tugas lewat form statis', 0, 'Hari ini, 10:00'],
    ['Uji integration test lewat HTTP', 0, 'Hari ini, 16:45'],
  ];
  _db.transactionSync((tx) {
    for (final row in seed) {
      tx.executeSync(
        'INSERT INTO todos (judul, selesai, waktu) VALUES (?, ?, ?)',
        row,
      );
    }
  });
}

/// Semua tugas (urut id) untuk prop halaman — `selesai` berupa bool.
List<Map<String, Object?>> allTodos() {
  final rows = _db.selectSync(
    'SELECT id, judul, selesai, waktu FROM todos ORDER BY id',
  );
  return <Map<String, Object?>>[
    for (final row in rows)
      {
        'id': row['id'],
        'judul': row['judul'],
        'selesai': row['selesai'] == 1,
        'waktu': row['waktu'],
      },
  ];
}

/// Menyimpan tugas baru (belum selesai) dengan waktu sekarang.
void addTodo(String judul) {
  final now = DateTime.now();
  final jam =
      '${now.hour.toString().padLeft(2, '0')}'
      ':${now.minute.toString().padLeft(2, '0')}';
  _db.executeSync(
    'INSERT INTO todos (judul, selesai, waktu) VALUES (?, 0, ?)',
    [judul, 'Hari ini, $jam'],
  );
}

/// Menghapus satu tugas; id yang tak dikenal tidak membuat error.
void deleteTodo(int id) {
  _db.executeSync('DELETE FROM todos WHERE id = ?', [id]);
}

/// Menukar status selesai/belum selesai satu tugas.
void toggleTodo(int id) {
  _db.executeSync('UPDATE todos SET selesai = 1 - selesai WHERE id = ?', [id]);
}
