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

Fungsi pada atribut seperti `onClick`, `onInput`, `onChange`, dan `onSubmit` disebut *handler*. Handler berisi salah satu dari tiga hal berikut:

- satu atau beberapa perubahan state;
- satu pemanggilan [action](/docs/server-functions);
- satu [perpindahan halaman](/docs/routing#berpindah-halaman).

Perulangan, `if`, dan variabel tidak didukung di dalam handler. Tuliskan kondisi di dalam nilainya:

```lah
function Stepper(props, cycle) {
  const count = cycle.state(1);
  return (
    <button type="button" onClick={() => count.value = count.value < 10 ? count.value + 1 : 10}>
      {count.value}
    </button>
  );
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
      <ul>{items.value.map((item) => !item.done && <li key={item.id}>{item.name}</li>)}</ul>
    </section>
  );
}

export default Basket;
```

## Bagian yang mengikuti state

Browser memperbarui teks, atribut, `&&`, `? :`, `map`, dan konstanta seperti `const total = price * count.value`.

Bagian berikut hanya dihitung satu kali di server:

| Penulisan | Pengganti |
|---|---|
| `items.value.filter(…).map(…)` | Kondisi di dalam `map`, seperti pada contoh `Basket` |
| `if (open.value) return <A />` | `<div>{open.value ? <A /> : <B />}</div>` |
| `let label` yang diisi ulang di dalam `if` | `const label = open.value ? 'a' : 'b'` |
| `{format(count.value)}` dengan fungsi buatan sendiri | Ekspresi langsung di dalam markup |

Perintah `lahg dev` dan `lahg analyze` menampilkan peringatan `does not follow the state in the browser` untuk penulisan tersebut. Peringatan ini tidak mencakup semua kasus, sehingga hasilnya tetap perlu diperiksa di browser.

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

Browser menyimpan nilai tersebut selama tab terbuka, juga setelah pengguna keluar dari akunnya. Jangan menggunakannya untuk data pribadi.

Tanpa `share`, komponen anak yang memiliki state sendiri tidak dapat mengubah state induknya. Komponen yang membaca data yang sama dari server tidak perlu berbagi state; gunakan [`cycle.query`](/docs/server-functions).
