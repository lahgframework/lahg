---
title: Hook
description: Referensi hook di berkas .lah, dari useState dan useReducer sampai context, hook buatan sendiri, dan objek cycle.
section: Bahasa
---

Hook hanya dapat dipanggil di dalam komponen, atau di dalam fungsi yang dipanggil komponen. Di luar itu, pemanggilannya adalah kesalahan. Hook tidak perlu diimpor.

## Ringkasan

| Hook | Kembalian | Di browser |
|---|---|---|
| `useState(initial)` | `[value, setValue]` | Mengikuti state |
| `useReducer(reducer, initial, init)` | `[state, dispatch]` | Mengikuti state |
| `useMemo(fn, deps)` | Hasil `fn` | Mengikuti state yang dibacanya |
| `useCallback(fn, deps)` | `fn` | Sama seperti `fn` |
| `useContext(context)` | Nilai provider terdekat | Mengikuti state di dalam nilainya |
| `useRef(initial)` | `{current}` | Hanya di server |
| `useEffect(fn, deps)` | Tidak ada | Hanya di server |
| `useId()` | Id yang unik di halaman | Tetap |

## useState

```lah
function Quantity() {
  const [count, setCount] = useState(1);
  return (
    <p>
      {count} buah{' '}
      <button type="button" onClick={() => setCount((n) => n + 1)}>Tambah</button>
    </p>
  );
}

export default Quantity;
```

Setter menerima nilai baru, atau fungsi yang menerima nilai sebelumnya. [`cycle.state`](#cycle-state) melakukan hal yang sama dengan satu nama, dan dipakai di contoh lain di dokumentasi ini. Nilai awal harus dapat menjadi JSON. Nilai yang tidak dapat diubah menjadi teks, dengan peringatan `LAHG2002`.

## useReducer

Untuk state dengan beberapa macam perubahan. Reducer boleh memiliki konstanta dan `if`, tetapi tidak boleh memiliki perulangan.

```lah
function reducer(state, action) {
  if (action.type === 'add') return { count: state.count + action.by };
  if (action.type === 'reset') return { count: 0 };
  return state;
}

function Score() {
  const [state, dispatch] = useReducer(reducer, { count: 0 });
  return (
    <section>
      <p>Skor: {state.count}</p>
      <button type="button" onClick={() => dispatch({ type: 'add', by: 3 })}>Tambah 3</button>
      <button type="button" onClick={() => dispatch({ type: 'reset' })}>Ulangi</button>
    </section>
  );
}

export default Score;
```

Argumen ketiga adalah fungsi yang menghitung state awal dari argumen kedua.

## useMemo dan useCallback

Keduanya tersedia untuk kompatibilitas, sehingga kode yang sudah memakainya tetap berjalan. Nilai dari `useMemo` tetap mengikuti state, tetapi hanya bila ekspresinya dapat dihitung browser:

```lah
function Total({ price }) {
  const [count, setCount] = useState(1);
  const total = useMemo(() => price * count, [price, count]);
  return (
    <p>
      Total Rp{total}{' '}
      <button type="button" onClick={() => setCount(count + 1)}>Tambah</button>
    </p>
  );
}

export default Total;
```

Sebuah `const total = price * count` memberi hasil yang sama.

## Context

`createContext` menetapkan nilai bawaan, `Provider` menggantinya untuk semua yang ada di dalamnya, dan `useContext` membacanya.

```lah
const Currency = createContext('Rp');

function Price({ value }) {
  const currency = useContext(Currency);
  return <span>{currency}{value}</span>;
}

function Page() {
  return (
    <main>
      <title>Harga</title>
      <h1>Harga</h1>
      <Price value={12500} />
      <Currency.Provider value="US$">
        <Price value={1} />
      </Currency.Provider>
    </main>
  );
}

export default Page;
```

`useContext` hanya menerima nilai dari `createContext`.

## useRef dan useId

`useRef(initial)` menyimpan nilai di `current` selama satu render di server. Ref tidak memberi akses ke elemen di browser.

`useId()` memberi id yang unik di halaman, untuk menghubungkan label dan field:

```lah
function NameField({ value }) {
  const id = useId();
  return (
    <p>
      <label htmlFor={id}>Nama</label>
      <input id={id} name="name" value={value} />
    </p>
  );
}

export default NameField;
```

## useEffect

`useEffect` berjalan di server, satu kali per render, setelah markup selesai. Efek tidak pernah berjalan di browser: tidak ada timer dan tidak ada akses ke `document`.

- Hitung nilai yang bergantung pada state secara langsung, bukan dengan menyimpannya di state kedua.
- Lakukan pekerjaan milik sebuah event di handler event itu.

Efek yang mengubah state dilaporkan sebagai peringatan.

## Hook buatan sendiri

Fungsi dengan nama berawalan `use` dapat memanggil hook lain. Setiap pemakaian memiliki state sendiri, dan nilai yang dikembalikannya mengikuti state.

```lah
export function useCounter(first) {
  const [count, setCount] = useState(first);
  return { count, isMany: count > 9, add: () => setCount(count + 1) };
}

function Guests() {
  const guests = useCounter(8);
  return (
    <section>
      <p>{guests.count} tamu {guests.isMany && <strong>ramai</strong>}</p>
      <button type="button" onClick={guests.add}>Tambah</button>
    </section>
  );
}

export default Guests;
```

## Objek cycle

Komponen dapat menerima `cycle` sebagai parameter kedua. Method-nya tidak bergantung pada urutan pemanggilan, jadi boleh dipanggil di dalam kondisi.

| Method | Arti |
|---|---|
| `cycle.state(initial)` | Objek dengan `value`, `set(v)`, dan `update(fn)`. |
| `cycle.query(name, input)` | Data dari [server function](/docs/server-functions) dengan keadaannya. Lihat [cycle.query](#cycle-query). |
| `cycle.action(name, options)` | Pemanggilan [server function](/docs/server-functions) oleh sebuah event. Lihat [cycle.action](#cycle-action). |
| `cycle.service(name)` | Perwakilan [layanan](/docs/api-server#rpc-dan-service) di server, dipanggil dengan `call(method, args)`. |
| `cycle.memo(fn, deps)`, `cycle.ref(initial)`, `cycle.id()` | Sama seperti hook dengan nama itu. |
| `cycle.effect(fn, deps)`, `cycle.cleanup(fn)` | Efek di server. |

### cycle.state

`cycle.state` menyimpan nilai apa pun: teks, angka, daftar, atau objek. Baca dan ubah nilainya lewat `value`:

```lah
function Title(props, cycle) {
  const title = cycle.state('');
  return (
    <label>
      Judul
      <input value={title.value} onInput={(event) => title.value = event.target.value} />
      {title.value.length > 40 && <em>Terlalu panjang</em>}
    </label>
  );
}

export default Title;
```

`title.set('x')` sama dengan `title.value = 'x'`, dan `title.update((old) => …)` menerima fungsi atas nilai sebelumnya. Jika `{title}` ditulis tanpa `value`, LAHG menampilkan peringatan.

Hook buatan sendiri tidak menerima `cycle`, jadi di sana dipakai [`useState`](#usestate).

### cycle.query

`cycle.query` meminta data dari [server function](/docs/server-functions) segera setelah halaman terbuka. Halaman menampilkan keadaannya:

```lah
function TaskList({ page }, cycle) {
  const tasks = cycle.query('tasks.list', { page });
  return (
    <div>
      {tasks.isBusy && <p>Memuat…</p>}
      {tasks.isError && <p role="alert">{tasks.error.message}</p>}
      <ul>{tasks.data?.map((task) => <li key={task.id}>{task.title}</li>)}</ul>
    </div>
  );
}

export default TaskList;
```

| Bagian | Arti |
|---|---|
| `status` | `'busy'` di halaman yang dikirim, lalu `'success'` atau `'error'`. `isBusy`, `isSuccess`, dan `isError` menanyakan salah satunya. |
| `data` | Jawabannya, atau `null` sebelum jawaban pertama. |
| `error` | `{code, message, status, fields}` setelah gagal, selain itu `null`. `{tasks.error}` menampilkan pesannya. |

- Masukan adalah objek berisi teks, angka, boolean, daftar, dan objek. Masukan itu ada di dalam halaman, sehingga pengunjung dapat membaca dan mengubahnya. Server function yang memeriksanya.
- Nilai masukan ditentukan saat halaman dirender. State di dalamnya dilaporkan sebagai peringatan, karena query tidak mengikutinya. Jalankan sebuah [action](#cycle-action) di tempat state itu berubah.
- Query dengan nama dan masukan yang sama di satu halaman berbagi satu permintaan.
- Sebuah action menjalankan query lagi lewat [`reload`](#cycle-action).
- Saat pengunjung kembali ke halaman dengan tombol mundur atau maju, query dijalankan lagi. Data lama tetap tampil sampai jawabannya tiba.

Bentuk yang lebih panjang tetap berlaku: `cycle.query(() => cycle.service('tasks').call('list', {}), [])` sama dengan `cycle.query('tasks.list')`. Bentuk ini juga menerima layanan dari `app.service`, yang tidak memeriksa akses dan masukan.

Untuk data halaman, [`data`](/docs/data-and-streaming) di server biasanya lebih sederhana; dengan [`Deferred`](/docs/data-and-streaming#streaming) data itu juga boleh menyusul.

### cycle.action

`cycle.action` memanggil [server function](/docs/server-functions) saat sebuah event terjadi, dan mencatat keadaannya: `idle`, `busy`, `success`, atau `error`.

```lah
function Tasks({ start }, cycle) {
  const title = cycle.state('');
  const tasks = cycle.state(start);
  const add = cycle.action('tasks.add', { data: tasks, reset: ['title'] });
  const finish = cycle.action('tasks.finish', { data: tasks });
  return (
    <main>
      <title>Tugas</title>
      <h1>Tugas</h1>
      <form onSubmit={() => add.run({ title: title.value })}>
        <input aria-label="Judul" value={title.value} onInput={(e) => title.value = e.target.value} />
        <button type="submit" disabled={add.isBusy}>{add.isBusy ? 'Menyimpan…' : 'Tambah'}</button>
      </form>
      {add.isError && <p role="alert">{add.error.message}</p>}
      <ul>
        {tasks.value.map((task) => (
          <li key={task.id}>
            {task.title}{' '}
            <button
              type="button"
              disabled={finish.of(task.id).isBusy}
              onClick={() => finish.of(task.id).run({ id: task.id })}
            >
              Selesai
            </button>
          </li>
        ))}
      </ul>
    </main>
  );
}

export default Tasks;
```

| Bagian | Arti |
|---|---|
| `run(input)` | Memanggil server function; hanya untuk handler event. Selama action masih `busy`, `run` berikutnya diabaikan, sehingga klik kedua tidak menambahkan data dua kali. |
| `status` | `'idle'` sampai dijalankan pertama kali, lalu `'busy'`, kemudian `'success'` atau `'error'`. `isIdle`, `isBusy`, `isSuccess`, dan `isError` menanyakan salah satunya. |
| `data` | Jawaban terakhir, atau `null`. Nilainya bertahan selama pemanggilan berikutnya berjalan, dan bila pemanggilan itu gagal. |
| `error` | `{code, message, status, fields}` setelah gagal, selain itu `null`. |
| `of(key)` | Hal yang sama untuk satu baris daftar. Setiap kunci memiliki keadaan sendiri. |

Tiga opsi menentukan apa yang terjadi setelah berhasil, menurut urutan ini. Setelah gagal, tidak satu pun dijalankan.

| Opsi | Arti |
|---|---|
| `data: setTasks` | Jawaban juga disimpan ke state itu. |
| `reset: ['title']` | State komponen ini dengan nama tersebut kembali ke nilai awalnya: field dikosongkan, dialog ditutup. State yang berubah selama action berjalan tidak disentuh. |
| `reload: ['tasks.list']` | Setiap `cycle.query` di halaman yang memanggil server function itu dijalankan lagi, juga di komponen lain. Data lama tetap tampil sampai jawabannya tiba. |

Dengan `reload`, formulir dan daftar dapat menjadi dua komponen yang tidak saling mengenal:

```lah
function AddTask(props, cycle) {
  const title = cycle.state('');
  const add = cycle.action('tasks.add', { reset: ['title'], reload: ['tasks.list'] });
  return (
    <form onSubmit={() => add.run({ title: title.value })}>
      <input aria-label="Judul" value={title.value} onInput={(e) => title.value = e.target.value} />
      <button type="submit" disabled={add.isBusy}>Tambah</button>
    </form>
  );
}

function TaskList(props, cycle) {
  const tasks = cycle.query('tasks.list');
  return (
    <div>
      {tasks.isBusy
        ? <p>Memuat…</p>
        : <ul>{tasks.data?.map((task) => <li key={task.id}>{task.title}</li>)}</ul>}
      {tasks.isError && <p role="alert">Daftar ini belum diperbarui</p>}
    </div>
  );
}

function Page() {
  return (
    <main>
      <title>Tugas</title>
      <h1>Tugas</h1>
      <AddTask />
      <TaskList />
    </main>
  );
}

export default Page;
```

Beberapa action berjalan satu per satu menurut urutan klik. Masing-masing `busy` sejak diklik, juga selama menunggu giliran.

Satu handler menjalankan satu action, dan tidak memanggil setter lain.

Contoh yang lebih lengkap dengan `lahg_ui` ada di [Komponen UI](/docs/ui#halaman-yang-berbicara-dengan-server), dan kode Dart di baliknya di [Service](/docs/services).

### Nama dan opsi yang salah

Server mengenal server function-nya. Saat merender halaman yang memanggil nama yang tidak ada, baik di `cycle.query`, `cycle.action`, `reload`, maupun `rpc`, server mencatat peringatan:

```
Lahg warning: there is no server function "tasks.ad", did you mean "tasks.add"? (views/tasks.lah:3:28)
```

`lahg analyze` dan editor tidak mengenal server function, jadi keduanya tidak memeriksa nama. Yang mereka laporkan adalah hal yang tidak diterima `cycle`, misalnya opsi `relod` atau `reset` untuk state yang tidak ada di komponen itu, sebagai error `LAHG1018`. `lahg build` gagal karenanya.
