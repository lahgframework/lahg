---
title: Bahasa LAH
description: Definisi LAH (Logic-Augmented Hypertext), sintaks yang tersedia di berkas .lah, yang tidak ada, dan perbedaannya dengan JavaScript.
section: Bahasa
---

**LAH (Logic-Augmented Hypertext)** adalah bahasa pemrograman deklaratif yang menggabungkan logika aplikasi dengan markup hiperteks untuk membangun antarmuka web interaktif.

Kode LAH ditulis dalam berkas `.lah`, dan setiap berkas merupakan modul yang berisi komponen. Sintaksnya mirip dengan JSX, sehingga berkas berakhiran `.jsx` juga diterima. LAHG menjalankan modul tersebut di server, lalu browser menghitung ulang ekspresi yang bergantung pada state. Aturannya mengikuti JavaScript, kecuali yang disebutkan di halaman ini.

## Modul dan komponen

Komponen adalah fungsi dengan nama berhuruf kapital yang mengembalikan markup. Export default sebuah berkas di `views/` menjadi halaman.

```lah
import Badge from 'package:lahg_ui/primitives/badge.lah';
import '../styles/site.css';

function Product({ name, price, children }) {
  return (
    <article>
      <h2>{name}</h2>
      <p>Rp{price} {price < 10000 && <Badge tone="success">hemat</Badge>}</p>
      {children}
    </article>
  );
}

function Products({ products = [] }) {
  return (
    <main>
      <title>Produk</title>
      <h1>Produk</h1>
      {products.map((product) => (
        <Product key={product.id} name={product.name} price={product.price}>
          <a href={'/products/' + product.id}>Lihat</a>
        </Product>
      ))}
    </main>
  );
}

export default Products;
```

- Berkas ini tidak memuat `<html>` atau `<body>`. Server menambahkannya, lalu memindahkan `<title>`, `<meta>`, dan `<link>` ke `<head>`.
- Tanpa `<title>`, nama berkas menjadi judul.
- Berkas yang sama menjadi komponen biasa saat diimpor modul lain.
- `children` adalah isi di antara tag, dan `undefined` bila tidak ada.

## Yang tersedia

| Bagian | Isi |
|---|---|
| Modul | `import` berkas `.lah` dan `.css` dengan path relatif atau `package:name/path`; `export`, `export default` |
| Deklarasi | `function`, `const`, `let`, `var`, arrow function, destructuring satu tingkat dengan nilai bawaan dan `...rest` |
| Pernyataan | `if`, `for`, `for…of`, `for…in`, `while`, `do…while`, `break`, `continue`, `return`, `throw`, `try…catch…finally` |
| Ekspresi | Literal, template, `?:`, `&&`, `\|\|`, `??`, `?.`, spread, computed key, penugasan, `++`, `typeof` |
| Pada teks | `length`, `at`, `charAt`, `charCodeAt`, `concat`, `endsWith`, `includes`, `indexOf`, `lastIndexOf`, `padEnd`, `padStart`, `repeat`, `replace`, `replaceAll`, `slice`, `split`, `startsWith`, `substring`, `toLowerCase`, `toUpperCase`, `trim`, `trimEnd`, `trimStart` |
| Pada daftar | `length`, `at`, `concat`, `fill`, `includes`, `indexOf`, `join`, `lastIndexOf`, `reverse`, `slice`; dengan fungsi: `every`, `filter`, `forEach`, `map`, `reduce`, `some` |
| Pada bilangan | `toFixed`, `toPrecision`, `toString` |
| Hook | `useState`, `useReducer`, `useMemo`, `useCallback`, `useRef`, `useEffect`, `useId`, `createContext` dengan `useContext`; lihat [Hook](/docs/hooks) |

## Yang tidak ada

- `async` dan `await`, `class`, `new`, `switch`, dan ekspresi reguler.
- Objek global JavaScript: `Math`, `JSON`, `Object`, `Date`, `console`, `window`.
- `sort`, `find`, `findIndex`, dan `flat` pada daftar.

Memakainya adalah kesalahan, dan untuk sebagian pesannya menyebutkan penggantinya. Siapkan data di Dart, lalu kirim sebagai [props](/docs/data-and-streaming).

## Perbedaan dengan JavaScript

- `==` sama dengan `===`: `1 == '1'` bernilai `false`. Daftar dan objek dianggap sama bila isinya sama.
- `undefined` adalah `null`.
- Menulis ke indeks daftar yang bukan bilangan bulat, atau jauh melewati akhirnya, adalah kesalahan.
- Props dan nilai lain dari Dart yang tidak dapat diubah menolak perubahan dengan pesan.
- Perulangan berhenti dengan kesalahan setelah 1.000.000 putaran. Rekursi tanpa akhir juga berakhir dengan kesalahan.

## Markup

`className` menjadi `class`, dan `htmlFor` menjadi `for`. `style={{ fontSize: 12 }}` menjadi `font-size: 12px`. Nilai `true` menghasilkan atribut kosong; `false`, `null`, dan `undefined` tidak menghasilkan atribut. Pengecualiannya `aria-*`, `contentEditable`, `draggable`, dan `spellCheck`, yang mendapat teks `true` atau `false`.

`value` pada `<select>` dan `<textarea>` bekerja seperti pada `<input>`.

### Nilai dari pengunjung

| Tulisan | Keamanan |
|---|---|
| `{text}`, `title={text}` | Aman, apa pun isinya. |
| `href={text}` | Alamat yang diawali `javascript:` dilumpuhkan, juga di `src`, `action`, dan sejenisnya. |
| `{...values}` | Nama yang menjadi skrip (`onclick`) atau merusak tag dibuang. Nama lain lolos, termasuk `srcdoc` dan `data-lahg-*`. **Jangan melakukan spread atas objek kiriman pengunjung.** |
| `dangerouslySetInnerHTML={{ __html: text }}` | Tidak di-escape sama sekali. |
| `` css`color: ${text}` `` | Tidak dapat keluar dari stylesheet, tetapi dapat mengubah tampilan dan memuat alamat. **Jangan menaruh teks pengunjung di sini.** Pakai `style={{ color: text }}`. |

Teks di dalam `<script>` dan `<style>` juga di-escape. Pakai berkas untuk keduanya.

## CSS

```lah
import './price.css';

function Price({ value }) {
  return (
    <p className="price">
      <span style={{ fontSize: 12 }}>Harga</span>
      <strong className={css`color: #2456c7;`}>Rp{value}</strong>
    </p>
  );
}

export default Price;
```

- Stylesheet yang diimpor masuk ke `<head>` satu kali, menurut urutan import.
- `` css`...` `` dengan deklarasi menghasilkan nama class. Template yang berisi `{` didaftarkan sebagai aturan biasa.
- Awali selector dengan class milik komponen. Selector umum seperti `body` berlaku untuk seluruh halaman.

## JavaScript buatan sendiri

Skrip di `public/` bekerja seperti di halaman mana pun. Dari sebuah komponen, Anda tidak dapat menjalankan JavaScript buatan sendiri.
