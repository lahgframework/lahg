---
title: Routing
description: Bagaimana sebuah alamat menemukan halaman atau handler-nya, dari berkas di views sampai route di Dart.
section: Server
---

Sebuah halaman mendapat alamat dari letak berkasnya, dari deklarasi di dalam berkas itu, atau dari kode Dart. Signature lengkap ada di [API server](/docs/api-server#routing).

## Alamat dari letak berkas

Dengan `views: 'views'`, setiap berkas `.lah` dan `.html` di folder itu menjadi route:

| Berkas | Alamat |
|---|---|
| `views/index.lah` | `/` |
| `views/about.lah` | `/about` |
| `views/blog/index.lah` | `/blog` |
| `views/blog/first.lah` | `/blog/first` |
| `views/_draft.lah` | tidak ada; segmen yang diawali `_` bersifat privat |
| `views/404.lah`, `views/500.lah` | tidak ada; dipakai sebagai halaman kesalahan |

Bila `about.html` dan `about.lah` sama-sama ada, `about.lah` yang dipakai. Bila `about.lah` berdampingan dengan `about/index.lah`, server memberi peringatan saat mulai dan menyebutkan berkas yang dilayani.

## Alamat di dalam berkas

Tulis pola alamat sebagai export agar tidak bergantung pada letak berkas:

```lah
export const route = '/articles/:slug';

function Article({ params }) {
  return (
    <main>
      <title>{params.slug}</title>
      <h1>{params.slug}</h1>
    </main>
  );
}

export default Article;
```

Beberapa alamat sekaligus:

```lah
export const routes = [{ route: '/team' }, { route: '/people', file: 'views/people.lah' }];
```

Nilainya harus berupa string literal, karena dibaca tanpa menjalankan modulnya.

## Route di Dart

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.get('/about-us', file: 'views/about.lah');
  app.get('/search', handler: (request, params) {
    return TextResult('hasil untuk ${request.query['q'] ?? ''}');
  });
  app.post('/contact', handler: (request, params) async {
    final fields = await request.form();
    app.log.add(LogLevel.info, 'pesan dari ${fields['email']}');
    return const RedirectResult('/thanks', status: 303);
  });
  app.redirect('/post/:slug', to: '/articles/:slug');
}
```

Berikan fungsi ini sebagai `LahgServer(routes: routes)`. Method yang tersedia: `get`, `post`, `put`, `patch`, `delete`, `options`, `any`, `route`, `redirect`, `group`, dan `api`.

## Pola

| Segmen | Contoh | Cocok dengan |
|---|---|---|
| Tetap | `/about` | teks itu saja |
| `:param` | `/articles/:slug` | satu segmen |
| `*rest` | `/files/*path` | semua sisanya; hanya di akhir |

Handler menerima parameter sebagai map. Halaman menerimanya sebagai prop `params`, dan query string sebagai prop `query`. Path di-decode sebelum dicocokkan, jadi `/` yang di-encode tetap memisahkan segmen.

## Urutan pencarian

1. Route dari Dart.
2. Route yang dideklarasikan di berkas halaman.
3. Halaman menurut letak berkasnya.
4. Berkas statis.
5. Route dari plugin.
6. Halaman 404.

Lapisan yang lebih tinggi selalu menang untuk method yang dijawabnya, sekalipun polanya kurang spesifik. Di dalam satu lapisan, pola yang lebih spesifik menang: segmen tetap, lalu `:param`, lalu `*rest`.

## Route yang bertabrakan

Dua route di lapisan yang sama untuk request yang sama adalah kesalahan. `LahgException` menyebutkan keduanya: saat pendaftaran untuk route dari Dart, saat `start()` untuk route di berkas halaman. Yang termasuk tabrakan atau pola tidak valid:

- pola dan method yang sama dua kali; `GET /x` bersama `POST /x` tidak bertabrakan;
- pola yang hanya berbeda nama parameter, seperti `/users/:id` dan `/users/:name`;
- pola yang tidak mungkin, seperti `/a//b`, `/*rest/x`, `/:id/:id`, atau `/a?b`.

## Group

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.group('/admin', middleware: [authorize(Access.role('admin'))], (admin) {
    admin.get('/dashboard', file: 'views/_admin/dashboard.lah');
    admin.group('/reports', (reports) {
      reports.get('/daily', file: 'views/_admin/daily.lah');
    });
  });
}
```

Group dapat bersarang: route terakhir di atas berada di `/admin/reports/daily`.

> Middleware sebuah group hanya berlaku untuk route yang didaftarkan di dalamnya. Halaman di `views/admin/` tidak ikut terjaga hanya karena alamatnya sama. Taruh halaman seperti itu di folder berawalan `_`, atau jaga dengan `app.use`.

Untuk API JSON, pakai `app.api('/api', ...)`. Semua kegagalan di bawah awalan itu, termasuk alamat yang tidak dikenal, dijawab sebagai JSON.

## Jawaban otomatis

| Request | Jawaban |
|---|---|
| `HEAD` | Header yang sama dengan `GET`, tanpa body |
| `OPTIONS` | `204` dengan `Allow`, kecuali Anda mendaftarkan route `options` |
| Path ada, method tidak | `405` dengan `Allow` |
| Method tidak dikenal | `501` |
| Tidak ada apa-apa di path itu | `404` |

## Pengalihan

`redirect` dan `RedirectResult` hanya menerima alamat di situs yang sama. Alamat seperti `//evil.example` dan `javascript:` ditolak, sehingga `RedirectResult(request.query['next'] ?? '/')` aman. Untuk alamat tetap di situs lain, isi `allowExternal: true`.
