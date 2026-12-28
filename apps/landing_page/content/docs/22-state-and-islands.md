---
title: State dan island
description: Apa yang mengikuti state di browser, apa yang hanya dihitung di server, dan cara menulis handler.
section: Bahasa
---

Komponen yang memiliki state disebut *island*. Server me-render-nya menjadi HTML, dan browser memperbarui bagian yang membaca state itu. Halaman ini menjelaskan apa yang dapat berubah di browser dan apa yang tidak.

## Island pertama

```lah
function Counter({ start = 0 }, cycle) {
  const count = cycle.state(start);
  return (
    <section>
      <p>Jumlah: {count.value}</p>
      <button type="button" disabled={count.value === 0} onClick={() => count.value--}>Kurangi</button>
      <button type="button" onClick={() => count.value++}>Tambah</button>
    </section>
  );
}

export default Counter;
```

State dibuat dengan `cycle.state`, lalu dibaca dan diubah lewat `.value`. [`useState`](/docs/hooks#usestate) melakukan hal yang sama dengan dua nama, `count` dan `setCount`; keduanya boleh dipakai.

Server mengirim HTML dengan nilai awal, beserta state dan ekspresi yang memakainya sebagai data. Kode komponennya tidak dikirim. Bagaimana runtime menjalankan data itu dijelaskan di [API render](/docs/api-render#cara-runtime-bekerja).

> State ikut dikirim ke browser. Jangan menaruh sesuatu yang rahasia di dalamnya.

## Yang mengikuti state

| Bagian | Contoh |
|---|---|
| Teks dan atribut | `{count + 1}`, `disabled={name === ''}`, `className={open ? 'on' : 'off'}`, `style={{ width: size }}` |
| Kondisi | `open && <p />`, `a ? <A /> : b ? <B /> : <C />`, `name \|\| <i>tanpa nama</i>` |
| Daftar | `items.map((item, i) => …)` dengan satu elemen, beberapa elemen dalam `<>…</>`, kondisi, teks, atau daftar lain per baris |
| Komponen | State boleh diteruskan sebagai props dan `children` melalui komponen yang tidak memiliki state sendiri |
| Konstanta | `const total = price * count`, juga lewat `useMemo`, context, atau hook buatan Anda |

Beri setiap baris sebuah `key`. Baris yang bertahan menyimpan elemennya, beserta fokus dan teks yang sedang dipilih.

## Yang hanya dihitung di server

Method yang menerima fungsi, selain `map` untuk daftar, tidak dihitung ulang di browser. `items.filter((i) => i.done)` benar pada halaman yang dikirim, lalu tidak berubah lagi. Hal yang sama berlaku untuk fungsi buatan Anda, dan untuk `map` yang callback-nya memiliki variabel atau `if` sebelum `return`. Server mencatat peringatan:

```text
{items.filter(…).map(…)} does not follow the state in the browser, which cannot evaluate it
```

Pindahkan kondisinya ke dalam baris:

```lah
function Open(props, cycle) {
  const items = cycle.state([{ id: 1, name: 'Teh', done: false }]);
  return (
    <main>
      <title>Belum selesai</title>
      <h1>Belum selesai</h1>
      <ul>{items.value.map((item) => !item.done && <li key={item.id}>{item.name}</li>)}</ul>
      <button type="button" onClick={() => items.value = []}>Kosongkan</button>
    </main>
  );
}

export default Open;
```

Pilihan lain: minta [server function](/docs/server-functions) mengembalikan daftar yang sudah jadi, atau simpan hasilnya sebagai state kedua.

### Keputusan yang dibuat sekali

- `if`, `return` lebih awal, dan `return a ? <B /> : <C />` diputuskan satu kali di server. Kembalikan satu elemen dan taruh kondisinya di dalam: `<div>{a ? <B /> : <C />}</div>`.
- Variabel yang diisi ulang, seperti `let label = 'a'; if (open) label = 'b';`, mempertahankan nilainya. Tulis `const label = open ? 'b' : 'a'`.
- `useEffect` berjalan di server dan tidak pernah di browser. Lihat [Hook](/docs/hooks#useeffect).

## Handler

Handler mengubah state, satu setelah yang lain:

- `cycle.state` lewat `value`: `name.value = ''` atau `count.value++`;
- `useState` lewat setter, dengan sebuah nilai atau fungsi atas state sebelumnya: `setName('')`, `setCount((count) => count + 1)`;
- [reducer](/docs/hooks#usereducer) lewat action.

Atau handler menjalankan satu [action](/docs/hooks#cycle-action), atau memanggil `rpc()` satu kali. `rpc()` mengubah state lewat `{data: setNote, error: setError, busy: setBusy}`. Perubahan lain di handler yang sama tidak berpengaruh.

Perulangan, kondisi di sekitar perubahan, dan variabel di dalam handler dilaporkan sebagai peringatan, karena handler seperti itu tidak akan berbuat apa-apa di browser. Taruh kondisinya di dalam nilainya: `count.value = count.value < 10 ? count.value + 1 : count.value`.

### Yang dapat dibaca dari event

`e.type`, dan dari `e.target`: `name`, `value`, `checked`, `type`, `href`, dan `validationMessage`.

```lah
function Newsletter(props, cycle) {
  const email = cycle.state('');
  const agreed = cycle.state(false);
  return (
    <form method="post" action="/newsletter">
      <label htmlFor="email">Surel</label>
      <input id="email" name="email" type="email" value={email.value} onInput={(e) => email.value = e.target.value} />
      <label>
        <input type="checkbox" checked={agreed.value} onChange={(e) => agreed.value = e.target.checked} /> Saya setuju
      </label>
      <button type="submit" disabled={email.value === '' || !agreed.value}>Daftar</button>
    </form>
  );
}

export default Newsletter;
```

### Field yang sudah terisi

Pengunjung dapat mengetik sebelum skrip halaman berjalan, dan browser mengisi kembali apa yang pernah diketik saat pengunjung kembali ke halaman. Teks itu diteruskan ke `onInput` dan `onChange` milik field, seakan-akan baru diketik, sehingga state mengetahuinya. Handler yang memanggil server tidak dijalankan untuk ini: tidak ada yang dikirim hanya karena halaman ditampilkan.

## Beberapa island

Komponen dengan state sendiri adalah island sendiri. Komponen itu tidak dapat mengubah state island di sekelilingnya, dan compiler memperingatkan bila Anda mencobanya. Simpan state di halaman, lalu teruskan nilainya dan fungsi yang mengubahnya:

```lah
function Toggle({ open, onToggle, children }) {
  return (
    <section>
      <button type="button" aria-expanded={open} onClick={onToggle}>{open ? 'Tutup' : 'Buka'}</button>
      {open && <div>{children}</div>}
    </section>
  );
}

function Page(props, cycle) {
  const open = cycle.state(false);
  return (
    <main>
      <title>Rincian</title>
      <h1>Rincian</h1>
      <Toggle open={open.value} onToggle={() => open.value = !open.value}>
        <p>Dikirim dalam dua hari.</p>
      </Toggle>
    </main>
  );
}

export default Page;
```

Di dalam baris sebuah daftar, komponen dengan state sendiri memulai baris baru dengan state yang dikirim bersama baris pertama.

## Menunda sebuah island

Atribut `data-lahg-hydrate` pada elemen terluar komponen menunda island itu:

| Nilai | Island aktif saat |
|---|---|
| `visibility` | terlihat di layar |
| `interaction` | pengunjung menyentuhnya |
| `idle` | browser sedang tidak sibuk |

Event yang datang lebih awal disimpan, lalu dijalankan setelah island aktif.

## Menemukan masalah

`lahg dev` menampilkan peringatan di terminal. `lahg analyze` dan `lahg build` melaporkannya dengan letaknya sebagai `LAHG2001`, dan gagal bila memakai `--strict`. Keduanya mencoba setiap halaman tanpa datanya. Masalah yang baru muncul bersama data tertangkap oleh `lahg dev` dan oleh pengujian dengan [`renderComponent`](/docs/testing#menguji-komponen), yang juga gagal karena peringatan ini.

> Tidak semua kasus dilaporkan. Bila state hanya dibaca di dalam fungsi yang Anda berikan ke `filter`, misalnya `names.filter((name) => name.includes(query))` dengan `names` bukan state, v1.3.0 tidak memberi peringatan, dan daftarnya tetap tidak berubah di browser.
