---
title: Memulai
description: Pasang perintah lahg, buat aplikasi pertama, lalu tulis halaman, komponen interaktif, dan server function.
section: Mulai
---

Halaman ini membawa Anda dari pemasangan sampai aplikasi yang memanggil server. Anda memerlukan [Dart SDK](https://dart.dev/get-dart) 3.14 atau yang lebih baru. Node.js dan paket JavaScript tidak diperlukan.

## Memasang perintah lahg

Arsip SDK berisi perintah `lahg`, semua paket, dan dokumentasinya. Untuk v1.2.0 tersedia arsip Linux x64 dan Windows x64. Untuk macOS dan platform lain, [pasang dari git](#dari-git).

### Linux x64

```console
url=https://github.com/lahgframework/lahg/releases/download/v1.2.0
file=lahg-sdk-1.2.0-linux-x64.tar.gz
curl -L -O "$url/$file" -O "$url/$file.sha256"
sha256sum -c "$file.sha256"
tar -xzf "$file"
export PATH="$PATH:$PWD/lahg-sdk-1.2.0/bin"
lahg sdk verify
```

`sha256sum` harus menjawab `OK`. Baris `export` hanya berlaku untuk terminal ini; tambahkan ke profil shell Anda agar menetap.

### Windows x64

Jalankan di PowerShell:

```console
$url = 'https://github.com/lahgframework/lahg/releases/download/v1.2.0'
$file = 'lahg-sdk-1.2.0-windows-x64.tar.gz'
curl.exe -L -O "$url/$file" -O "$url/$file.sha256"
(Get-FileHash $file).Hash -eq (-split (Get-Content "$file.sha256"))[0]
tar -xzf $file
$env:PATH += ";$PWD\lahg-sdk-1.2.0\bin"
lahg sdk verify
```

Perbandingan checksum harus menghasilkan `True`. Perubahan `PATH` hanya berlaku untuk jendela ini.

Program di dalam arsip tidak ditandatangani. Windows mungkin bertanya sebelum menjalankan program yang diunduh lewat browser.

### Dari git

```console
dart install 'lahg_cli@{git: {url: https://github.com/lahgframework/lahg.git, ref: v1.2.0, path: packages/lahg_cli}}'
lahg doctor
```

Dart mengompilasi perintah itu di mesin Anda. Bila `dart install` menyebutkan sebuah folder, tambahkan folder itu ke `PATH` sebelum menjalankan `lahg doctor`.

> v1.2.0 tidak diuji di macOS maupun di Safari sebelum dirilis.

Apa pun cara memasangnya, `lahg doctor` menunjukkan apa yang masih kurang. Paket LAHG tidak ada di pub.dev; proyek Anda mengambilnya dari tempat yang sama dengan perintah `lahg`.

## Membuat aplikasi

```console
lahg create shop --template fullstack
cd shop
lahg dev
```

Buka alamat yang ditampilkan. Halamannya berupa daftar tugas yang disimpan di basis data SQLite. Biarkan `lahg dev` berjalan: halaman ikut berubah saat Anda menyimpan berkas, dan kesalahan muncul di terminal serta di atas halaman.

Template lain adalah `minimal`, `ssr`, dan `api`. Isi proyeknya dijelaskan di [Struktur proyek](/docs/project-structure).

## Menulis halaman

Berkas `.lah` adalah modul dalam [bahasa LAH](/docs/language). Export default-nya adalah halaman. Simpan kode ini sebagai `views/about.lah`, lalu buka `/about`:

```lah
function About({ query }) {
  return (
    <main>
      <title>Tentang</title>
      <h1>Tentang {query && query.name ? query.name : 'kami'}</h1>
      <p>Dirender di server.</p>
    </main>
  );
}

export default About;
```

`/about?name=Mira` menampilkan nama Mira. Halaman ini tidak membutuhkan skrip, jadi tidak ada skrip yang dikirim.

## Menambah interaksi

Komponen yang memakai `useState` disebut *island*: server me-render-nya, lalu browser menjaganya tetap interaktif. Simpan sebagai `views/basket.lah`:

```lah
function Basket() {
  const [items, setItems] = useState([{ id: 1, name: 'Teh' }]);
  const [name, setName] = useState('');
  return (
    <main>
      <title>Keranjang</title>
      <h1>Keranjang</h1>
      <form onSubmit={() => { setItems([...items, { id: items.length + 1, name: name }]); setName(''); }}>
        <label htmlFor="name">Nama barang</label>
        <input id="name" value={name} onInput={(e) => setName(e.target.value)} />
        <button type="submit" disabled={name === ''}>Tambah</button>
      </form>
      {items.length > 0
        ? <ul>{items.map((item) => <li key={item.id}>{item.name}</li>)}</ul>
        : <p>Belum ada barang.</p>}
      <button type="button" onClick={() => setItems([])}>Kosongkan</button>
    </main>
  );
}

export default Basket;
```

Kode Anda tidak dikompilasi untuk browser. Server mengirim perubahan yang harus terjadi sebagai data, dan satu runtime yang sama di semua halaman menjalankannya. Karena itu, yang dapat dilakukan browser menjadi bagian dari bahasa ini; aturannya ada di [State dan island](/docs/state-and-islands). Bila halaman memuat sesuatu yang tidak dapat dilakukan browser, `lahg dev` menampilkan peringatan dan `lahg build --strict` gagal.

## Memanggil server

Server function memiliki nama, menyatakan siapa yang boleh memanggilnya, dan memeriksa masukannya. Daftarkan dengan `serverFunction` di `lib/app.dart`. Di proyek `fullstack` tempatnya di fungsi `_serverFunctions`; di proyek lain langsung di `routes`, seperti ini:

```dart
import 'package:lahg_server/lahg_server.dart';

LahgServer createApp() => LahgServer(
  root: '.',
  views: 'views',
  publicDir: 'public',
  routes: (app) {
    app.serverFunction(
      'greet',
      access: Access.public,
      input: Field.object({'name': Field.string(min: 1, max: 40, trim: true)}),
      handler: (context, input) => 'Halo ${input['name']}!',
    );
  },
);
```

Panggil dari komponen dengan `rpc`:

```lah
function Greeting() {
  const [name, setName] = useState('');
  const [answer, setAnswer] = useState('');
  const [problem, setProblem] = useState(null);
  return (
    <form onSubmit={() => rpc('greet', { name: name }, { data: setAnswer, error: setProblem })}>
      <label htmlFor="name">Nama Anda</label>
      <input id="name" value={name} onInput={(e) => setName(e.target.value)} />
      <button type="submit">Sapa</button>
      <p role="status">{problem ? problem.message : answer}</p>
    </form>
  );
}

export default Greeting;
```

Semua yang dikirim browser diperiksa dengan `input` sebelum kode Anda melihatnya. Jangan memercayai id atau peran yang datang dari sana: siapa pemanggilnya ada di `context.principal`.

## Menguji, membangun, dan menjalankan

```console
lahg test
lahg build
lahg start
```

Folder `build/` sudah lengkap: ia tidak membutuhkan proyek maupun Dart SDK. Cara menaruhnya di server ada di [Deployment](/docs/deployment).

## Langkah berikutnya

- [Bahasa LAH](/docs/language): apa saja yang dapat ditulis di berkas `.lah`.
- [Routing](/docs/routing): alamat halaman dan route di Dart.
- [Server function](/docs/server-functions): akses, masukan, dan kesalahan.
- [Basis data](/docs/database): SQLite, PostgreSQL, dan migrasi.
- Aplikasi untuk dibaca: [fullstack_app](https://github.com/lahgframework/lahg/tree/master/examples/fullstack_app) dan [library_app](https://github.com/lahgframework/lahg/tree/master/examples/library_app).
