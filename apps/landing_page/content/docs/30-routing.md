---
title: Halaman dan data
description: Alamat halaman, data dari Dart, formulir, dan API JSON.
section: Aplikasi
---

Setiap berkas di folder `views/` menjadi halaman dengan alamat yang sesuai:

| Berkas | Alamat |
|---|---|
| `views/home.lah` | `/`, karena `entry` di `lib/app.dart` berisi `home.lah` |
| `views/about.lah` | `/about` |
| `views/blog/index.lah` | `/blog` |
| `views/_draft.lah` | Tidak tersedia, karena diawali `_` |
| `views/404.lah`, `views/500.lah` | Halaman kesalahan |

Jika `entry` tidak diisi, halaman utama adalah `views/index.lah`.

## Alamat dengan parameter

Tuliskan pola alamat di dalam berkas. `:slug` cocok dengan satu bagian alamat:

`views/article.lah`:

```lah
export const route = '/articles/:slug';

function Article({ title, params, query }) {
  return (
    <main>
      <title>{title}</title>
      <h1>{title}</h1>
      <p>Alamat: {params.slug}, halaman {query.page ?? 1}</p>
    </main>
  );
}

export default Article;
```

Setiap halaman menerima `params` dari pola alamat dan `query` dari bagian setelah `?`. Keduanya berisi teks.

## Data halaman

Fungsi `data` di `lib/app.dart` menentukan props setiap halaman. Parameter `page` berisi lokasi berkas halaman, misalnya `views/article.lah`:

`lib/app.dart`:

```dart
import 'package:lahg_server/lahg_server.dart';

const articles = {'dart': 'Mengenal Dart', 'lah': 'Mengenal LAH'};

LahgServer createApp({int port = 8080}) => LahgServer(
  root: '.',
  port: port,
  views: 'views',
  publicDir: 'public',
  data: (page, params, query) async => switch (page) {
    'views/article.lah' => {
      'title': articles[params['slug']] ?? (throw NotFoundException()),
    },
    _ => const {},
  },
);
```

- Nilainya berupa teks, bilangan, boolean, daftar, dan map.
- Fungsi `data` dapat menggunakan `await`. Ambil layanan yang didaftarkan dengan [`provide`](/docs/database#menghubungkan-basis-data) melalui `LahgContext.current!.read<TaskService>()`.
- `NotFoundException` menampilkan halaman 404.
- `ApiException.notFound()` di dalam `data:` juga menampilkan halaman 404 di browser.
- Halaman kesalahan menerima data halaman dari `data:`, seperti halaman lain.

Data yang dimuat atau diubah setelah halaman terbuka menggunakan [server function](/docs/server-functions).

## Berpindah halaman

Gunakan tautan `<a href="/articles/dart">` untuk berpindah halaman. Tautan bekerja tanpa skrip dan dapat dibuka di tab baru.

Jika perpindahan ditentukan oleh sebuah handler, gunakan `cycle.navigator`:

`components/article_tools.lah`:

```lah
function ArticleTools({ order = 'terbaru' }, cycle) {
  return (
    <div>
      <button type="button" onClick={() => cycle.navigator.back()}>Kembali</button>
      <select aria-label="Artikel" onChange={(e) => cycle.navigator.to('/articles/:slug', { slug: e.target.value })}>
        <option value="">Pilih artikel</option>
        <option value="dart">Mengenal Dart</option>
        <option value="lah">Mengenal LAH</option>
      </select>
      <select aria-label="Urutan" value={order}
        onChange={(e) => cycle.navigator.setQuery({ order: e.target.value, page: null })}>
        <option value="terbaru">Terbaru</option>
        <option value="judul">Judul</option>
      </select>
    </div>
  );
}

export default ArticleTools;
```

| Method | Akibat |
|---|---|
| `to(alamat, nilai)` | Membuka halaman lain di situs yang sama. |
| `replace(alamat, nilai)` | Seperti `to`, tetapi menggantikan halaman ini di riwayat browser. |
| `back()` | Kembali ke halaman sebelumnya. |
| `setQuery(nilai)` | Membuka halaman ini dengan nilai baru setelah `?`. |

- Browser memuat halaman secara penuh. State kembali ke nilai awal, dan query dipanggil ulang.
- `setQuery` sesuai untuk saringan, urutan, dan nomor halaman, karena alamatnya dapat dibagikan. Nama yang tidak disebutkan tidak berubah; `null` menghapusnya. Halaman menerima nilainya melalui `query`, misalnya untuk `<ArticleTools order={query.order} />`.
- Handler yang berpindah halaman tidak dapat memuat perintah lain.

Untuk berpindah setelah sebuah action berhasil, gunakan [opsi `open`](/docs/server-functions#mengubah-data).

Agar satu halaman memudar ke halaman berikutnya, tambahkan aturan berikut ke stylesheet yang dipakai semua halaman:

```css
@media (prefers-reduced-motion: no-preference) {
  @view-transition {
    navigation: auto;
  }
}
```

Browser yang belum mendukungnya menampilkan halaman berikutnya seperti biasa.

## Formulir

Formulir biasa bekerja tanpa skrip. Daftarkan penerimanya di `routes`, kemudian alihkan pengguna dengan status `303` agar pemuatan ulang halaman tidak mengirim formulir dua kali:

```dart
import 'package:lahg_server/lahg_server.dart';

final contact = Field.object({
  'email': Field.email(),
  'message': Field.string(min: 1, max: 1000),
});

void routes(Lahg app) {
  app.post('/contact', handler: (request, params) async {
    final input = await request.context.validBody(contact);
    app.log.add(LogLevel.info, 'pesan dari ${input['email']}');
    return const RedirectResult('/thanks', status: 303);
  });
}
```

Berikan fungsi tersebut sebagai `LahgServer(routes: routes)`. `validBody` memeriksa masukan. Jika masukan tidak sesuai, jawabannya berupa JSON dengan status `422`, bukan halaman. Gunakan atribut seperti `required` dan `type="email"` untuk mencegahnya, atau [server function](/docs/server-functions) untuk menampilkan pesan di dalam formulir.

Formulir dengan unggahan berkas (multipart) tidak didukung.

## API JSON

Gunakan `app.api` untuk klien selain halaman LAH:

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.api('/api', (api) {
    api.get('/articles/:id', handler: (request, params) {
      return JsonResult({'id': params['id']});
    });
  });
}
```

Kesalahan di bawah `/api` dijawab dalam bentuk JSON.
