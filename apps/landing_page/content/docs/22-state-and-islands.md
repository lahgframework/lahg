---
title: State dan event
description: Menyimpan nilai yang berubah, menanggapi tindakan pengguna, dan membagikan state antarkomponen.
section: Bahasa LAH
---

Contoh berikut menyimpan jumlah di dalam state:

`components/counter.lah`:

```lah
function Counter({ start = 0 }, cycle) {
  const count = cycle.state(start);
  return (
    <section>
      <p>Jumlah: {count.value}</p>
      <button type="button" onClick={() => count.value++}>Tambah</button>
      <button type="button" disabled={count.value === 0} onClick={() => count.value = 0}>Ulangi</button>
    </section>
  );
}

export default Counter;
```

`cycle.state` menerima nilai awal: teks, bilangan, boolean, daftar, atau objek. Nilainya dibaca dan diubah melalui `.value`. Komponen yang memiliki state disebut *island*.

> State dikirim ke browser. Jangan menyimpan data rahasia di dalamnya.

## Event

Fungsi pada atribut seperti `onClick`, `onInput`, `onChange`, dan `onSubmit` disebut *handler*. Handler menjalankan langkah-langkah berikut secara berurutan:

- perubahan state;
- pemanggilan [action](/docs/server-functions);
- [perpindahan halaman](/docs/routing#berpindah-halaman);
- tindakan pada [elemen](#elemen-tombol-dan-waktu), misalnya memindahkan fokus.

Handler dapat menggunakan `if`, `return`, konstanta, dan variabel. Perulangan dan `try` tidak didukung:

```lah
function Stepper(props, cycle) {
  const count = cycle.state(1);
  const next = () => {
    if (count.value === 10) return;
    count.value++;
  };
  return <button type="button" onClick={next}>{count.value}</button>;
}

export default Stepper;
```

## Kolom isian

Hubungkan `value` atau `checked` dengan state, kemudian perbarui state melalui event:

`components/newsletter.lah`:

```lah
function Newsletter(props, cycle) {
  const email = cycle.state('');
  const agreed = cycle.state(false);
  return (
    <form method="post" action="/newsletter">
      <label htmlFor="email">Surel</label>
      <input id="email" name="email" type="email" value={email.value}
        onInput={(e) => email.value = e.target.value} />
      <label>
        <input type="checkbox" checked={agreed.value} onChange={(e) => agreed.value = e.target.checked} />
        Saya setuju
      </label>
      <button type="submit" disabled={email.value === '' || !agreed.value}>Daftar</button>
    </form>
  );
}

export default Newsletter;
```

## Daftar

Ganti daftar dengan daftar baru untuk menambah atau mengosongkan isinya:

`components/basket.lah`:

```lah
function Basket(props, cycle) {
  const items = cycle.state([{ id: 1, name: 'Teh', done: false }]);
  const name = cycle.state('');
  return (
    <section>
      <input aria-label="Barang" value={name.value} onInput={(e) => name.value = e.target.value} />
      <button type="button" disabled={name.value === ''}
        onClick={() => { items.value = [...items.value, { id: items.value.length + 1, name: name.value, done: false }]; name.value = ''; }}>
        Tambah
      </button>
      <button type="button" onClick={() => items.value = []}>Kosongkan</button>
      <ul>{items.value.filter((item) => !item.done).map((item) => <li key={item.id}>{item.name}</li>)}</ul>
    </section>
  );
}

export default Basket;
```

## Bagian yang mengikuti state

Browser memperbarui teks, atribut, `&&`, `? :`, `map`, `filter`, `find`, `some`, `every`, dan konstanta seperti `const total = price * count.value`.

Bagian berikut hanya dihitung satu kali di server:

| Penulisan | Pengganti |
|---|---|
| `items.value.reduce(…)` | Nilai dari server function, atau state tersendiri |
| `if (open.value) return <A />` | `<div>{open.value ? <A /> : <B />}</div>` |
| `let label` yang diisi ulang di dalam `if` | `const label = open.value ? 'a' : 'b'` |
| `{format(count.value)}` dengan fungsi buatan sendiri | Ekspresi langsung di dalam markup |

Perintah `lahg dev` dan `lahg analyze` menampilkan peringatan `does not follow the state in the browser` untuk penulisan tersebut. Peringatan ini tidak mencakup semua kasus, sehingga hasilnya tetap perlu diperiksa di browser.

## Elemen, tombol, dan waktu

`cycle` juga menyediakan akses ke elemen, event di seluruh halaman, waktu, dan jendela browser:

`components/search.lah`:

```lah
function Search(props, cycle) {
  const text = cycle.state('');
  const note = cycle.state('');
  const field = cycle.element();
  cycle.on('keydown', () => field.focus(), { key: 'F2' });
  cycle.after(3000, () => note.value = '', { when: note.value });
  const clear = () => {
    text.value = '';
    note.value = 'Isian dikosongkan.';
    field.focus();
  };
  return (
    <section>
      <input ref={field} aria-label="Cari" value={text.value} onInput={(e) => text.value = e.target.value} />
      <button type="button" onClick={clear}>Kosongkan</button>
      <p role="status">{note.value}</p>
      {!cycle.window.isOnline && <p>Tidak ada jaringan.</p>}
    </section>
  );
}

export default Search;
```

| Penulisan | Kegunaan |
|---|---|
| `cycle.element()` | Elemen yang diberi `ref`. Handler dapat memanggil `focus`, `select`, `scrollIntoView`, `showPopover`, `placeBy`, dan lainnya, serta membaca ukuran dan posisinya. |
| `cycle.on(event, handler, { key, outside, when })` | Event di seluruh halaman selama komponen ditampilkan. |
| `cycle.after(ms, handler, { when })` | Menjalankan handler satu kali setelah waktu tertentu. |
| `cycle.every(ms, handler, { when })` | Menjalankan handler berulang kali. |
| `onEnterView`, `onLeaveView` | Atribut elemen: handler berjalan saat elemen mulai terlihat di layar, dan saat tidak terlihat lagi. |
| `cycle.window` | Ukuran, posisi gulir, jaringan, dan preferensi tampilan. |

Daftar lengkapnya tersedia di [referensi bahasa](https://github.com/lahgframework/lahg/blob/master/docs/language.md#elements-keys-and-the-window).

## Berbagi state

Simpan state di komponen induk, kemudian kirimkan nilai dan fungsi pengubahnya sebagai props:

```lah
function Panel({ open, onToggle, children }) {
  return (
    <section>
      <button type="button" aria-expanded={open} onClick={onToggle}>{open ? 'Tutup' : 'Buka'}</button>
      {open && <div>{children}</div>}
    </section>
  );
}

function Details(props, cycle) {
  const open = cycle.state(false);
  return (
    <Panel open={open.value} onToggle={() => open.value = !open.value}>
      <p>Dikirim dalam dua hari.</p>
    </Panel>
  );
}

export default Details;
```

Komponen yang masing-masing memiliki state dapat memakai state yang sama dengan memberinya nama melalui `share`:

`components/filter.lah`:

```lah
function Toggle(props, cycle) {
  const open = cycle.state(false, { share: 'filter' });
  return <button type="button" onClick={() => open.value = !open.value}>Filter</button>;
}

function Filter(props, cycle) {
  const open = cycle.state(false, { share: 'filter' });
  return (
    <section>
      <Toggle />
      {open.value && <p>Pilih kategori.</p>}
    </section>
  );
}

export default Filter;
```

Tuliskan nilai awal yang sama di setiap komponen. Nilai tersebut berlaku selama halaman terbuka dan kembali ke nilai awal setelah halaman dimuat ulang.

Tambahkan `keep: true` agar nilai tetap ada di halaman lain dan setelah halaman dimuat ulang, misalnya untuk draf isian:

```lah
const title = cycle.state('', { share: 'new-task', keep: true });
```

Browser menyimpan nilai tersebut selama tab terbuka. Nilai yang ditulis pengguna yang sudah masuk dihapus setelah pengguna keluar dari akunnya. Jangan menyimpan kata sandi atau data rahasia.

Komponen anak tidak memerlukan `share`: komponen tersebut mengikuti props yang diterimanya, juga ketika memiliki state sendiri, dan fungsi yang diterimanya dapat mengubah state induknya. Komponen yang membaca data yang sama dari server tidak perlu berbagi state; gunakan [`cycle.query`](/docs/server-functions).
