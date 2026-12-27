---
title: Struktur proyek
description: Isi proyek yang dibuat lahg create, arti setiap folder, dan paket apa saja yang dapat ditambahkan.
section: Mulai
---

`lahg create` menulis proyek Dart biasa. Halaman ini menjelaskan isi setiap folder dan di mana menaruh kode Anda.

## Folder dan berkas

Proyek dari template `fullstack` tampak seperti ini:

```text
shop/
  bin/server.dart             menjalankan server
  lib/app.dart                menyusun aplikasi: route, data, server function
  lib/tasks.dart              tabel tugas
  views/index.lah             halaman /
  components/task_list.lah    komponen dengan state
  styles/site.css             stylesheet yang diimpor halaman
  public/favicon.svg          berkas untuk diunduh, di /favicon.svg
  test/app_test.dart          pengujian
  pubspec.yaml                dependency dan pengaturan perintah lahg
```

| Path | Isi |
|---|---|
| `bin/server.dart` | Program yang memanggil `createApp().start()`. |
| `lib/` | Kode Dart. `lib/app.dart` membuat [`LahgServer`](/docs/api-server#lahgserver). |
| `views/` | Halaman. `views/about.lah` tersedia di `/about`. |
| `components/` | Komponen yang dipakai halaman. Tidak menjadi route. |
| `styles/` | Stylesheet yang diimpor dari `.lah`. |
| `public/` | Satu-satunya folder yang berkasnya dapat diunduh siapa saja. |
| `data/` | Basis data, dibuat saat aplikasi mulai. Tidak masuk ke git. |
| `test/` | Pengujian Dart. |

Nama folder dapat diganti. `views` dan `publicDir` di `LahgServer` harus sama dengan `views` dan `public` di [`pubspec.yaml`](/docs/configuration#pubspec-yaml).

## Template

| Template | Isi |
|---|---|
| `minimal` | Satu halaman. Ini bawaannya. |
| `ssr` | Halaman dari data, komponen bersama, route dinamis, dan halaman 404 |
| `fullstack` | Komponen interaktif, server function, dan basis data SQLite |
| `api` | API JSON tanpa halaman |

## Fungsi createApp

Setiap template memiliki fungsi `createApp` di `lib/app.dart`. `bin/server.dart` memanggilnya, begitu pula pengujian:

```dart
import 'package:lahg_server/lahg_server.dart';

/// Menyusun aplikasi. Setiap halaman di `views/` menjadi route.
LahgServer createApp({int port = 8080}) =>
    LahgServer(root: '.', port: port, views: 'views', publicDir: 'public');
```

```dart
import 'package:shop/app.dart';

Future<void> main() async {
  await createApp().start();
}
```

Dengan `port: 0`, pengujian mendapat port bebas mana pun.

## Berkas yang tidak dilayani

Path berikut tidak pernah dapat dibuka lewat HTTP, di folder mana pun letaknya:

- segmen yang diawali `_`, misalnya `views/_draft.lah`;
- berkas dan folder tersembunyi, misalnya `.env`;
- folder bernama `data`;
- sumber `.lah` dan `.html`: halaman di-render, sumbernya tidak dikirim.

`404.lah` dan `500.lah` di `views/` adalah halaman kesalahan, bukan route.

## Menambah paket

Paket resmi tidak ada di pub.dev. Tulis alamat git-nya di `pubspec.yaml`, seperti yang dilakukan `lahg create` untuk `lahg_server`, dan pakai `ref` yang sama untuk semua paket LAHG:

```yaml
dependencies:
  lahg_server:
    git:
      url: https://github.com/lahgframework/lahg.git
      ref: v1.0.2
      path: packages/lahg_server
  lahg_ui:
    git:
      url: https://github.com/lahgframework/lahg.git
      ref: v1.0.2
      path: packages/lahg_ui
```

Bila Anda memakai arsip SDK, jalankan `lahg sdk use` setelah menambah paket. Perintah itu menulis `pubspec_overrides.yaml`, yang mengarahkan paket ke folder SDK di komputer ini, lalu menjalankan `dart pub get`. Berkas itu ada di `.gitignore`, jadi siapa pun yang meng-clone proyek Anda menjalankan `lahg sdk use` satu kali.

| Paket | Untuk apa |
|---|---|
| [`lahg_ui`](/docs/ui) | Komponen siap pakai |
| [`lahg_forms`](/docs/forms) | State dan pengiriman formulir |
| [`lahg_validation`](/docs/validation) | Memeriksa masukan; sudah termasuk dalam `lahg_server` |
| [`lahg_db`](/docs/database) | Basis data dan migrasi |
| [`lahg_session`](/docs/sessions-and-sign-in) | Session browser |
| [`lahg_auth`](/docs/sessions-and-sign-in) | Masuk dan keluar |
| [`lahg_cache`](/docs/cache) | Menyimpan hasil yang mahal |
| [`lahg_testing`](/docs/testing) | Pengujian, di `dev_dependencies` |
