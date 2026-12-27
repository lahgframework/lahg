---
title: Middleware
description: Menjalankan kode di sekitar request, untuk seluruh aplikasi, satu group, atau satu route.
section: Server
---

Middleware adalah fungsi yang menerima request dan `next`. Memanggil `next` meneruskan request; tidak memanggilnya berarti middleware itu sendiri yang menjawab.

## Menulis middleware

```dart
import 'package:lahg_server/lahg_server.dart';

LahgMiddleware requireApiKey(String key) => (request, next) async {
  if (request.headers.value('x-api-key') != key) {
    return request.context.send(
      const JsonResult({'error': 'kunci salah'}, status: 401),
    );
  }
  request.context.state['client'] = 'partner';
  await next();
};
```

- Jawab dengan `request.context.send(result)`.
- Tunggu `next()` dengan `await`. Memanggilnya dua kali melempar `StateError`.
- Titipkan nilai untuk handler di `request.context.state`.
- Exception dari handler melewati `next()`, jadi `try` dan `finally` di sekitarnya bekerja seperti biasa.

## Memasang middleware

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  // Untuk semua request, termasuk halaman dan berkas statis.
  app.use(logRequests());

  // Untuk satu route.
  app.get(
    '/report',
    handler: (request, params) => const TextResult('laporan'),
    middleware: [authorize(Access.authenticated)],
  );

  // Untuk satu group.
  app.group('/partner', (partner) {
    partner.use(rateLimit(max: 60));
    partner.get('/stock', handler: (request, params) => const JsonResult([]));
  });
}
```

Urutannya: plugin, `app.use`, group dari luar ke dalam, route, lalu handler. Setelah handler selesai, urutannya berbalik. Middleware dari `app.use` berjalan menurut urutan pendaftaran.

> Middleware group berlaku untuk route di group itu, bukan untuk awalan alamatnya. Halaman di `views/` hanya dijangkau oleh `app.use`.

## Middleware bawaan

| Fungsi | Kegunaan |
|---|---|
| [`logRequests()`](/docs/api-server#logrequests) | Satu baris log per request |
| [`cors()`](/docs/api-server#cors) | Mengizinkan situs lain membaca jawaban |
| [`rateLimit()`](/docs/api-server#ratelimit) | Membatasi jumlah request |
| [`securityHeaders()`](/docs/api-server#securityheaders) | Mengatur header keamanan |
| [`cache()`](/docs/api-server#cache) | Menulis `Cache-Control` |
| [`authenticate()`](/docs/api-server#authenticate-dan-authorize) | Mengenali pemanggil, misalnya dari API key |
| [`authorize()`](/docs/api-server#authenticate-dan-authorize) | Menolak pemanggil yang tidak berhak |
| [`requireSignIn()`](/docs/api-packages#fungsi-bantu) | Mengarahkan pengunjung ke halaman login; dari `lahg_auth` |

## Urutan yang disarankan

1. `logRequests()`, agar mengukur semuanya.
2. `cors()`, agar request preflight dijawab sebelum pemeriksaan lain.
3. `useSessions(...)` atau `SessionPlugin`, yang menentukan `context.principal`.
4. `authorize(...)` dan middleware Anda sendiri.

Middleware dari plugin berjalan sebelum milik aplikasi, termasuk sebelum `cors()`.

## Metadata route

Middleware dapat membaca keterangan yang ditulis di sebuah route:

```dart
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

Future<void> checkPlan(HttpRequest request, Future<void> Function() next) async {
  final plan = request.context.route?.metadata['plan'];
  if (plan == 'pro' && request.context.principal == null) {
    throw ApiException.unauthenticated();
  }
  await next();
}

void routes(Lahg app) {
  app.get(
    '/export',
    handler: (request, params) => const TextResult('data'),
    middleware: [checkPlan],
    metadata: {'plan': 'pro'},
  );
}
```

`context.route` baru diketahui setelah routing. Karena itu, baca metadata di middleware route atau group. Middleware dari `app.use` baru dapat membacanya setelah `next()`.
