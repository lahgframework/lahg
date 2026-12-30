---
title: Server function
description: Fungsi Dart yang dipanggil komponen berdasarkan namanya, dengan pemeriksaan akses dan masukan.
section: Aplikasi
---

Mulai dari halaman ini sampai [Pengujian](/docs/testing), contoh-contohnya membangun satu aplikasi daftar tugas dari proyek yang dibuat dengan `lahg create tugas`.

## Mendaftarkan server function

`lib/task_functions.dart`:

```dart
import 'package:lahg_server/lahg_server.dart';

final _tasks = <Map<String, Object?>>[];

void taskFunctions(Lahg app) => app
  ..serverFunction(
    'tasks.list',
    access: Access.public,
    input: Field.nothing(),
    handler: (context, input) => _tasks,
  )
  ..serverFunction(
    'tasks.add',
    access: Access.public,
    input: Field.object({'title': Field.string(min: 1, max: 80, trim: true)}),
    handler: (context, input) {
      final task = {'id': _tasks.length + 1, 'title': input['title']};
      _tasks.add(task);
      return task;
    },
  );
```

`lib/app.dart`:

```dart
import 'package:lahg_server/lahg_server.dart';

import 'task_functions.dart';

LahgServer createApp({int port = 8080}) => LahgServer(
  root: '.',
  port: port,
  views: 'views',
  publicDir: 'public',
  routes: taskFunctions,
);
```

Akses dan masukan diperiksa sebelum `handler` dijalankan. Browser hanya dapat memanggil nama yang terdaftar.

## Memuat data

`components/task_list.lah`:

```lah
function TaskList(props, cycle) {
  const tasks = cycle.query('tasks.list');
  return (
    <section>
      {tasks.isBusy && <p>Memuat…</p>}
      {tasks.isError && <p role="alert">{tasks.error.message}</p>}
      <ul>{tasks.data?.map((task) => <li key={task.id}>{task.title}</li>)}</ul>
    </section>
  );
}

export default TaskList;
```

`cycle.query(nama, masukan)` memanggil server function segera setelah halaman terbuka. Jika masukan berisi state, data dimuat ulang setiap kali state tersebut berubah:

`components/search.lah`:

```lah
function Search(props, cycle) {
  const text = cycle.state('');
  const found = cycle.query('tasks.find', { text: text.value });
  return (
    <section>
      <input aria-label="Cari" value={text.value} onInput={(e) => text.value = e.target.value} />
      <ul>{found.data?.map((task) => <li key={task.id}>{task.title}</li>)}</ul>
    </section>
  );
}

export default Search;
```

Selama pengguna mengetik, browser menunggu jeda singkat sebelum memanggil server. Data sebelumnya tetap ditampilkan sampai jawaban baru tiba.

## Mengubah data

`components/add_task.lah`:

```lah
function AddTask(props, cycle) {
  const title = cycle.state('');
  const add = cycle.action('tasks.add', { reset: ['title'], reload: ['tasks.list'] });
  return (
    <form onSubmit={() => add.run({ title: title.value })}>
      <label htmlFor="title">Tugas baru</label>
      <input id="title" value={title.value} onInput={(e) => title.value = e.target.value} />
      <button type="submit" disabled={add.isBusy}>Tambah</button>
      {add.isError && <p role="alert">{add.error.message}</p>}
    </form>
  );
}

export default AddTask;
```

`views/index.lah`:

```lah
import AddTask from '../components/add_task.lah';
import TaskList from '../components/task_list.lah';

function Home() {
  return (
    <main>
      <title>Tugas</title>
      <h1>Tugas</h1>
      <AddTask />
      <TaskList />
    </main>
  );
}

export default Home;
```

`cycle.action(nama, opsi)` menyiapkan pemanggilan, dan `run(masukan)` menjalankannya dari sebuah handler. Setelah berhasil, opsi berikut dijalankan secara berurutan:

| Opsi | Akibat |
|---|---|
| `data: tasks` | Jawaban disimpan ke state `tasks`. |
| `reset: ['title']` | State `title` kembali ke nilai awalnya. |
| `reload: ['tasks.list']` | Setiap query dengan nama tersebut di halaman dimuat ulang, termasuk di komponen lain. |
| `open: '/tasks/:id'` | Halaman tersebut dibuka, dengan `:id` dari jawaban. |

Opsi `expect` menampilkan hasil sejak tombol ditekan, dan membatalkannya jika server menolak. Fungsinya menerima nilai saat ini dan masukan dari `run`:

```lah
function Tasks(props, cycle) {
  const tasks = cycle.query('tasks.list');
  const remove = cycle.action('tasks.remove', {
    reload: ['tasks.list'],
    expect: { tasks: (list, { id }) => list.filter((task) => task.id !== id) },
  });
  return (
    <ul>
      {tasks.data?.map((task) => (
        <li key={task.id}>
          {task.title}
          <button type="button" onClick={() => remove.of(task.id).run({ id: task.id })}>Hapus</button>
        </li>
      ))}
    </ul>
  );
}

export default Tasks;
```

## Status pemanggilan

| Properti | Isi |
|---|---|
| `isIdle` | `true` sebelum action dijalankan; hanya pada action |
| `isBusy` | `true` selama pemanggilan berjalan |
| `isSuccess`, `isError` | Hasil pemanggilan terakhir |
| `data` | Jawaban terakhir, atau `null` |
| `error` | `message`, `code`, `status`, dan `fields` yang memuat pesan untuk setiap kolom |

Selama `isBusy` bernilai `true`, `run` berikutnya diabaikan. Untuk tombol di dalam daftar, gunakan `action.of(task.id)` agar setiap baris memiliki status sendiri.

## Akses

| Aturan | Pemanggil yang diizinkan |
|---|---|
| `Access.public` | Semua orang |
| `Access.authenticated` | Pengguna yang sudah masuk |
| `Access.role('admin')` | Pengguna dengan peran tersebut |

Aturan ini memeriksa pemanggil, bukan datanya. Periksa pemilik data di dalam handler:

```dart
import 'package:lahg_server/lahg_server.dart';

void checkOwner(LahgContext context, String ownerId) =>
    context.ensure(ownerId == context.principal?.id, hide: true);
```

Dengan `hide: true`, pemanggil lain menerima jawaban `404`. Identitas pengguna selalu diambil dari `context.principal`, tidak pernah dari masukan.

## Pemeriksaan masukan

| Validator | Masukan yang diterima |
|---|---|
| `Field.string(min:, max:, trim:)` | Teks |
| `Field.integer(min:, max:)`, `Field.number()` | Bilangan |
| `Field.boolean()` | `true` atau `false` |
| `Field.email()`, `Field.date()` | Alamat surel, tanggal `2026-01-31` |
| `Field.list(item)` | Daftar |
| `Field.object({...})` | Objek; kolom yang tidak disebutkan ditolak |
| `Field.nothing()` | Tanpa masukan |

Semua kolom wajib diisi. Gunakan `.optional()` atau `.withDefault(nilai)` untuk kolom yang boleh kosong. Pesan bawaan berbahasa Inggris dan dapat diganti dengan `.withMessage('…')`.

## Kesalahan

`ApiException` mengirim pesan kepada pemanggil. Kesalahan lain dijawab `500` tanpa rincian dan dicatat di log server.

```dart
import 'package:lahg_server/lahg_server.dart';

Never tooMany() => throw ApiException(
  status: 409,
  code: 'too_many_tasks',
  message: 'Selesaikan satu tugas terlebih dahulu',
);
```
