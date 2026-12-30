---
title: Pengantar LAH
description: Definisi LAH, bagian-bagian sebuah berkas .lah, dan komponen pertama.
section: Bahasa LAH
---

**LAH (Logic-Augmented Hypertext)** adalah bahasa pemrograman deklaratif yang menggabungkan logika aplikasi dengan markup hiperteks untuk membangun antarmuka web interaktif.

Kode LAH ditulis dalam berkas berakhiran `.lah`. Setiap berkas merupakan modul yang umumnya berisi *komponen*, yaitu fungsi yang menerima data dan mengembalikan markup. Dengan demikian, struktur tampilan, data, dan tanggapan terhadap tindakan pengguna ditulis di satu tempat.

## Komponen pertama

`components/greeting.lah`:

```lah
function Greeting({ name }) {
  return <p>Selamat datang, {name}.</p>;
}

export default Greeting;
```

`views/index.lah`:

```lah
import Greeting from '../components/greeting.lah';

function Home() {
  return (
    <main>
      <title>Beranda</title>
      <h1>Beranda</h1>
      <Greeting name="Mira" />
    </main>
  );
}

export default Home;
```

Komponen `Home` adalah halaman, karena berkasnya berada di folder `views/`. Halaman tersebut menggunakan `Greeting` seperti sebuah elemen HTML dan mengirimkan nilai `name` kepadanya.

## Bagian sebuah berkas

| Bagian | Contoh | Fungsi |
|---|---|---|
| Import | `import Greeting from '…'` | Mengambil komponen atau CSS dari berkas lain |
| Komponen | `function Greeting(…)` | Fungsi dengan nama berhuruf awal kapital |
| Props | `{ name }` | Data yang diterima komponen |
| Markup | `return <p>…</p>` | Struktur tampilan |
| Ekspresi | `{name}` | Nilai yang disisipkan ke dalam markup |
| Export | `export default Greeting` | Komponen yang dapat digunakan berkas lain |

## Menambah interaksi

Komponen menerima objek `cycle` sebagai parameter kedua. Method `cycle.state` membuat *state*, yaitu nilai yang dapat berubah selama halaman terbuka.

`components/greeting.lah`:

```lah
function Greeting({ name }, cycle) {
  const open = cycle.state(false);
  return (
    <section>
      <p>Selamat datang, {name}.</p>
      <button type="button" onClick={() => open.value = !open.value}>
        {open.value ? 'Tutup' : 'Selengkapnya'}
      </button>
      {open.value && <p>Anda masuk sebagai anggota.</p>}
    </section>
  );
}

export default Greeting;
```

Tombol mengubah `open.value`. Teks tombol dan paragraf terakhir mengikuti nilai tersebut secara otomatis, tanpa kode untuk mencari dan mengubah elemen.

## Cara kerja

Server menyusun halaman menjadi HTML yang lengkap. Jika halaman memiliki state, browser memperbarui bagian yang bergantung pada state tersebut. Jika tidak, halaman dikirim tanpa skrip.

LAH digunakan untuk tampilan dan interaksi. Pekerjaan lain, seperti membaca basis data dan memeriksa hak akses, ditulis dengan Dart di server.

## Langkah berikutnya

- [Sintaks LAH](/docs/syntax): ekspresi, kondisi, daftar, dan CSS.
- [State dan event](/docs/state-and-islands): interaksi di browser.
