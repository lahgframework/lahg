---
title: Halaman dan data
description: Alamat halaman, data dari Dart, formulir, dan API JSON.
section: Aplikasi
---

Setiap berkas di folder `views/` menjadi halaman dengan alamat yang sesuai:

| Berkas | Alamat |
|---|---|
| `views/index.lah` | `/` |
| `views/about.lah` | `/about` |
| `views/blog/index.lah` | `/blog` |
| `views/_draft.lah` | Tidak tersedia, karena diawali `_` |
| `views/404.lah`, `views/500.lah` | Halaman kesalahan |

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

Data yang dimuat atau diubah setelah halaman terbuka menggunakan [server function](/docs/server-functions).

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
