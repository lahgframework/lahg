---
title: Sintaks LAH
description: Penulisan modul, ekspresi, markup, kondisi, daftar, dan CSS di berkas .lah.
section: Bahasa LAH
---

Sintaks LAH menyerupai JavaScript dan JSX. Contoh berikut menggunakan sebagian besar unsurnya:

```lah
import './product.css';

function Product({ name, price, children }) {
  const cheap = price < 10000;
  return (
    <article className="product">
      <h2>{name}</h2>
      <p>Rp{price} {cheap && <strong>Hemat</strong>}</p>
      {children}
    </article>
  );
}

function Products({ products = [] }) {
  return (
    <main>
      <title>Produk</title>
      <h1>Produk</h1>
      {products.length === 0
        ? <p>Belum ada produk.</p>
        : products.map((product) => (
          <Product key={product.id} name={product.name} price={product.price}>
            <a href={'/products/' + product.id}>Lihat</a>
          </Product>
        ))}
    </main>
  );
}

export default Products;
```

## Modul

- `import` menerima berkas `.lah` dan `.css`, dengan alamat relatif atau `package:nama/berkas`.
- `export default` menentukan komponen utama. `export` di depan fungsi atau konstanta menyediakan nama tambahan.
- Berkas di `views/` cukup memuat isi halaman. Elemen `<title>`, `<meta>`, dan `<link>` dipindahkan ke `<head>` secara otomatis. Untuk menentukan bahasa halaman, kembalikan `<html lang="id">` sebagai elemen terluar.

## Ekspresi

| Unsur | Yang tersedia |
|---|---|
| Deklarasi | `const`, `let`, `function`, arrow function, destructuring dengan nilai bawaan dan `...rest` |
| Pernyataan | `if`, `for`, `for…of`, `while`, `return`, `throw`, `try…catch` |
| Operator | aritmetika, perbandingan, `&&`, `\|\|`, `??`, `?.`, `? :`, `...` |
| Teks | `length`, `includes`, `startsWith`, `endsWith`, `indexOf`, `replace`, `replaceAll`, `slice`, `split`, `trim`, `toLowerCase`, `toUpperCase`, `padStart`, `repeat` |
| Daftar | `length`, `map`, `filter`, `find`, `findIndex`, `reduce`, `some`, `every`, `forEach`, `includes`, `indexOf`, `join`, `slice`, `concat`, `reverse`, `toSpliced` |
| Bilangan | `toFixed`, `toPrecision` |

## Markup

- Tuliskan `className` untuk `class` dan `htmlFor` untuk `for`.
- Nilai selain teks ditulis dalam kurung kurawal: `disabled={true}`, `style={{ fontSize: 12 }}`.
- Atribut dengan nilai `false` atau `null` tidak ditulis ke HTML. Untuk `aria-*`, nilai `false` tetap ditulis sebagai teks.
- Komponen mengembalikan satu elemen. Gunakan `<>…</>` untuk mengelompokkan beberapa elemen.
- `children` berisi markup di antara tag pembuka dan penutup komponen.

## Kondisi dan daftar

| Kebutuhan | Penulisan |
|---|---|
| Menampilkan jika benar | `{open && <p>Isi</p>}` |
| Memilih salah satu | `{open ? <p>Isi</p> : <p>Tertutup</p>}` |
| Menampilkan daftar | `{items.map((item) => <li key={item.id}>{item.name}</li>)}` |
| Nilai pengganti | `{name ?? 'Tanpa nama'}` |

Berikan `key` yang unik dan tetap pada setiap baris daftar.

## CSS

Stylesheet yang diimpor dimuat satu kali untuk setiap halaman. Selector di dalamnya berlaku untuk seluruh halaman. Awali setiap selector dengan class milik komponen.

`` css`…` `` menghasilkan class untuk satu elemen:

```lah
function Price({ value }) {
  return <strong className={css`color: #2456c7;`}>Rp{value}</strong>;
}

export default Price;
```

## Data dari pengguna

Nilai dalam `{…}` aman untuk teks dan atribut, karena karakter khususnya diubah secara otomatis. Tiga penulisan berikut merupakan pengecualian dan tidak boleh menerima data dari pengguna:

- `dangerouslySetInnerHTML={{ __html: text }}`;
- `{...values}` pada elemen;
- `` css`color: ${text}` ``.

## Fitur yang tidak tersedia

- `async`, `await`, `class`, `new`, `switch`, dan ekspresi reguler;
- objek `Math`, `JSON`, `Date`, `console`, `document`, dan `window`; gunakan [elemen dan jendela](/docs/state-and-islands#elemen-tombol-dan-waktu) dari `cycle`;
- `sort`, `find`, dan `flat` pada daftar;
- JavaScript buatan sendiri di dalam komponen.

Siapkan data yang memerlukan fitur tersebut di Dart, kemudian kirimkan sebagai [props](/docs/routing#data-halaman).

## Perbedaan dengan JavaScript

- `==` sama dengan `===`, sehingga `1 == '1'` bernilai `false`.
- Dua daftar atau objek dianggap sama jika isinya sama.
- `undefined` sama dengan `null`.
