---
title: Data dan streaming
description: Memberi halaman datanya dari Dart, mengirim bagian yang lambat belakangan, dan mengganti sebagian halaman tanpa memuat ulang.
section: Server
---

Berkas `.lah` tidak dapat memanggil Dart. Data sampai ke halaman sebagai props, dari fungsi `data` di `LahgServer`.

## Props dari data

```dart
import 'package:lahg_server/lahg_server.dart';

const articles = {'dart': 'Mengenal Dart', 'lahg': 'Mengenal LAHG'};

LahgServer createApp() => LahgServer(
  root: '.',
  views: 'views',
  publicDir: 'public',
  data: (page, params, query) async => switch (page) {
    'views/index.lah' => {
      'articles': [
        for (final MapEntry(:key, :value) in articles.entries)
          {'slug': key, 'title': value},
      ],
    },
    'views/article.lah' => {
      'title': articles[params['slug']] ?? (throw NotFoundException()),
    },
    _ => const {},
  },
);
```

`page` adalah path berkas halaman relatif terhadap `root`, `params` parameter route, dan `query` query string. Kembaliannya boleh berupa `Future`.

```lah
function Home({ articles }) {
  return (
    <main>
      <title>Artikel</title>
      <h1>Artikel</h1>
      <ul>
        {(articles ?? []).map((article) => (
          <li key={article.slug}><a href={'/articles/' + article.slug}>{article.title}</a></li>
        ))}
      </ul>
    </main>
  );
}

export default Home;
```

- `params` dan `query` selalu ada sebagai props. `data` tidak dapat menggantinya.
- `data` berjalan untuk setiap halaman `.lah`, tidak untuk kerangka `.html`.
- Lempar `NotFoundException` untuk menampilkan halaman 404.
- Kirim nilai yang dapat menjadi JSON: teks, bilangan, daftar, dan map. Bungkus nilai rahasia dengan [`ServerOnly`](/docs/api-core#serveronly) agar tidak dapat ikut terkirim.

## Layanan dan konteks

Ambil layanan dari request yang sedang berjalan:

```dart
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';

Future<Map<String, Object?>> pageData(
  String page,
  Map<String, String> params,
  Map<String, String> query,
) async {
  final context = LahgContext.current!;
  if (page != 'views/account.lah') return const {};
  final rows = await context.read<Database>().select(
    'SELECT title FROM notes WHERE user_id = ?',
    [context.principal?.id],
  );
  return {'notes': rows};
}
```

Berikan sebagai `LahgServer(data: pageData)`.

## Streaming

Browser dapat menampilkan halaman sebelum semua datanya ada. Bungkus data yang boleh menyusul dengan `Deferred`:

```dart
import 'package:lahg_server/lahg_server.dart';

Future<List<Map<String, Object?>>> loadComments(String slug) async => [
  {'text': 'Bagus'},
];

LahgServer createApp() => LahgServer(
  root: '.',
  views: 'views',
  data: (page, params, query) => {
    'title': 'Mengenal LAHG',
    'comments': Deferred(loadComments(params['slug'] ?? '')),
  },
);
```

Tampilkan dengan `<Await>`:

```lah
function Article({ title, comments }) {
  return (
    <main>
      <title>{title}</title>
      <h1>{title}</h1>
      <h2>Komentar</h2>
      <Await value={comments} error={<p>Komentar tidak tersedia.</p>}>
        {(list) => <ul>{list.map((comment) => <li>{comment.text}</li>)}</ul>}
      </Await>
    </main>
  );
}

export default Article;
```

Semua yang ada di atas `<Await>` dikirim lebih dulu bila datanya belum siap, sisanya menyusul menurut urutan halaman. Bila semua data sudah siap, halaman dikirim utuh.

- Status dan header sudah tetap begitu bagian pertama terkirim. Tunggu dengan `await` apa pun yang mungkin menjawab `404` atau mengalihkan.
- Bila data gagal, isi `error` ditampilkan. Tanpa `error`, koneksi diputus, agar browser tidak menganggap potongan halaman sebagai halaman utuh.
- Island menjadi interaktif setelah halaman lengkap.
- Halaman yang dikirim bertahap tidak memiliki `ETag`.
- `<title>` dan `<meta>` di dalam `<Await>` datang terlambat untuk `<head>`, dan dilaporkan sebagai peringatan.

Di belakang proxy, matikan buffering agar potongan itu langsung sampai. Lihat [Deployment](/docs/deployment#di-belakang-proxy).

## Mengubah data

Ada dua cara, dan keduanya dapat dipakai bersama:

| Cara | Kapan |
|---|---|
| Formulir biasa ke route `post`, dijawab dengan pengalihan `303` | Harus bekerja tanpa JavaScript |
| [Server function](/docs/server-functions) | Halaman tetap terbuka dan state-nya ikut berubah |

## Mengganti sebagian halaman

Atribut `data-lahg-*` mengirim request dan mengganti satu elemen dengan isi jawabannya. Elemen itu diambil dari halaman lengkap yang dijawab server, jadi Anda tidak perlu membuat potongan halaman sendiri.

```lah
function Item({ id, title }) {
  return (
    <form
      method="post"
      action={'/todos/' + id}
      data-lahg-delete={'/todos/' + id}
      data-lahg-target="#todos"
      data-lahg-confirm="Hapus tugas ini?"
    >
      <span>{title}</span>
      <input type="hidden" name="_method" value="delete" />
      <button type="submit">Hapus</button>
    </form>
  );
}

function Todos({ todos }) {
  return (
    <main>
      <title>Tugas</title>
      <h1>Tugas</h1>
      <div id="todos">{(todos ?? []).map((todo) => <Item key={todo.id} id={todo.id} title={todo.title} />)}</div>
    </main>
  );
}

export default Todos;
```

| Atribut | Arti |
|---|---|
| `data-lahg-get`, `-post`, `-put`, `-patch`, `-delete` | Method dan alamat request. Formulir mengirim isinya. |
| `data-lahg-target` | Selector elemen yang diganti; bawaannya elemen itu sendiri. |
| `data-lahg-swap` | `outerHTML` (bawaan), `innerHTML`, atau `beforeend`. |
| `data-lahg-on` | Event pemicu; bawaannya `click`, atau `submit` untuk formulir. |
| `data-lahg-confirm` | Pertanyaan sebelum mengirim. |
| `data-lahg-loading` | Class pada elemen sasaran selama request berjalan. |

Server menjawab request itu seperti request biasa: ubah datanya, lalu alihkan dengan `303` ke halamannya. Tanpa JavaScript, formulir di atas tetap bekerja, asalkan [`methodOverride`](/docs/requests-and-results#put-dan-delete-dari-formulir) menyala. `request.isRuntimeRequest` memberi tahu apakah runtime yang mengirimnya.

## Menampilkan item dari daftar panjang

`data-lahg-scroll-to` menggulir elemen ke item pertama di dalamnya yang cocok dengan selector:

```lah
function Menu({ pages, current }) {
  return (
    <nav className="menu" aria-label="Halaman" data-lahg-scroll-to="[aria-current]">
      {pages.map((page) => (
        <a key={page.href} href={page.href} aria-current={page.href === current ? 'page' : null}>{page.title}</a>
      ))}
    </nav>
  );
}

export default Menu;
```

Elemen itu harus dapat digulir, misalnya dengan `max-height` dan `overflow-y: auto`. Ini terjadi satu kali, saat halaman dimuat atau saat elemennya baru masuk ke halaman. Halaman itu sendiri tidak ikut bergeser.

## Menyalin teks

Tombol dengan `data-lahg-copy` menyalin teks elemen terdekat yang cocok dengan selector-nya:

```html
<p>
  <button type="button" data-lahg-copy="code" data-lahg-copied="Tersalin" data-lahg-uncopied="Dipilih, tetapi tidak tersalin">Salin</button>
  <span role="status"></span>
  <code>dart pub get</code>
</p>
```

Elemen `role="status"` di sebelah tombol menampilkan hasilnya selama dua detik. Browser hanya menyalin di `https:` dan `localhost`. Bila browser menolak, teksnya dipilih. Untuk kode sumber ada [`CodeBlock`](/docs/ui#composite).
