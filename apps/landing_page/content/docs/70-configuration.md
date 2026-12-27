---
title: Konfigurasi
description: Pengaturan perintah lahg di pubspec.yaml, argumen LahgServer, dan semua variabel lingkungan.
section: Operasional
---

Pengaturan berada di tiga tempat, menurut apa yang diaturnya. Nilai yang salah menghentikan program dengan pesan yang menyebut namanya.

| Tempat | Mengatur |
|---|---|
| `lahg:` di `pubspec.yaml` | Perintah `lahg`: folder, dan apa yang dibangun |
| Argumen `LahgServer` | Aplikasinya |
| Variabel lingkungan | Yang berbeda di setiap mesin |

Variabel lingkungan menang atas nilai di aplikasi, dan opsi perintah menang atas keduanya. [Plugin](#plugin) adalah pengecualian.

## pubspec.yaml

Semuanya opsional. Ini nilai bawaannya:

```yaml
lahg:
  entry: bin/server.dart   # program yang menjalankan LahgServer
  root: .                  # folder berisi views, components, dan berkas publik
  views: views             # halaman, relatif terhadap root
  public: public           # berkas statis, relatif terhadap root
  output: build            # tempat hasil lahg build
  strict: false            # peringatan menjadi kegagalan di build dan analyze
  watch: []                # folder tambahan untuk lahg dev, misalnya ../shared
  minify: true             # perkecil CSS dan runtime browser
  treeShaking: true        # tinggalkan yang tidak dipakai halaman mana pun
  codeSplitting: true      # muat kode island terpisah bila menguntungkan
  assetHashing: true       # alamat berkas berubah bersama isinya
  compilationCache: true   # pakai lagi hasil kompilasi sebelumnya
  sourceMaps: false        # terbitkan source map runtime browser
```

Tiga kunci lain tidak memiliki nilai bawaan:

| Kunci | Arti |
|---|---|
| `plugins` | Berkas Dart dengan `createPlugins()`. Lihat [Plugin](/docs/plugins#memasang-plugin). |
| `host` | Alamat server; tanpa kunci ini, yang dikatakan aplikasi |
| `port` | Port server; tanpa kunci ini, yang dikatakan aplikasi |

Path harus berada di dalam proyek, kecuali untuk `watch`. `views` dan `public` harus sama dengan `views` dan `publicDir` di `LahgServer`; `lahg dev` memperingatkan bila berbeda.

`host`, `port`, dan `strict` dapat diatur di beberapa tempat. Yang pertama ditemukan dipakai:

1. baris perintah: `--host`, `--port`, `--strict`
2. variabel: `LAHG_HOST`, `LAHG_PORT`, `LAHG_COMPILER_STRICT`
3. `pubspec.yaml`
4. argumen `LahgServer`, untuk `host` dan `port`

## LahgServer

| Argumen | Bawaan | Arti |
|---|---|---|
| `root` | wajib | Folder aplikasi |
| `views` | tidak ada | Folder halaman di `root`; tanpa ini seluruh `root` |
| `publicDir` | tidak ada | Satu-satunya folder yang berkasnya dapat diunduh. Selalu isi nilai ini. |
| `port` | 8080 | `0` memakai port bebas mana pun |
| `routes` | tidak ada | Route, server function, dan middleware |
| `data` | tidak ada | [Props halaman](/docs/data-and-streaming) |
| `plugins` | tidak ada | [`PluginRegistry`](/docs/plugins) |
| `clientRuntime` | dari perintah | Runtime browser, bila server berjalan tanpa `lahg` |
| `methodOverride` | `false` | `_method` di formulir |
| `maxBodyBytes` | 1 MiB | Body yang lebih besar dijawab `413` |
| `assetCacheControl` | `no-cache` | Untuk berkas statis tanpa alamat ber-hash |
| `watchFiles` | `true` | Memeriksa berkas yang berubah |
| `exposeErrors` | `false` | Detail error di jawaban. Jangan dipakai di produksi. |
| `health` | tidak ada | Yang diperiksa `/health/ready` |
| `log` | `false` | Mencatat request sebagai teks |
| `onStop` | tidak ada | Berjalan setelah request terakhir |
| `config` | nilai bawaan | [`ServerConfig`](/docs/api-core#serverconfig) dengan semua yang ada di tabel berikut |

Tipe setiap argumen ada di [`LahgServer`](/docs/api-server#lahgserver).

## Variabel lingkungan

Variabel ini dibaca aplikasi yang dijalankan `lahg dev`, `lahg start`, atau `build/bin/server`. Program yang dijalankan dengan cara lain meneruskannya sendiri:

```dart
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

Future<void> main() => LahgServer(
  root: '.',
  config: ServerConfig.fromEnv(Platform.environment),
).start();
```

Boolean ditulis `true`, `1`, `yes`, atau `false`, `0`, `no`. Durasi dalam detik.

| Variabel | Bawaan | Arti |
|---|---|---|
| `LAHG_ENV` | menurut perintah | `development`, `test`, atau `production` |
| `LAHG_HOST` | `127.0.0.1` | Alamat server; `0.0.0.0` untuk semua |
| `LAHG_PORT` | 8080 | Port |
| `LAHG_COMPRESSION` | `true` | gzip |
| `LAHG_ETAG` | `true` | `ETag` dan `304` |
| `LAHG_SERVE_STATIC` | `true` | Berkas statis |
| `LAHG_EXPOSE_ERRORS` | `false` | Seperti `exposeErrors` |
| `LAHG_LOG_FORMAT` | `text` | Atau `json` |
| `LAHG_LOG_LEVEL` | `info` | `debug`, `info`, `warning`, `error`, `off` |
| `LAHG_HEALTH_CHECKS` | `false` | `/health/live` dan `/health/ready` |
| `LAHG_MAX_REQUESTS` | 10000 | Request bersamaan; selebihnya dijawab `503`. `0`: tanpa batas |
| `LAHG_BODY_TIMEOUT` | 30 | Jeda terpanjang selama body diterima |
| `LAHG_RESPONSE_TIMEOUT` | 0 | Waktu terpanjang untuk satu jawaban; `0`: tanpa batas |
| `LAHG_IDLE_TIMEOUT` | 0 | Koneksi yang tidak dipakai; `0`: dua menit |
| `LAHG_SHUTDOWN_TIMEOUT` | 10 | Menunggu request yang masih berjalan saat berhenti |
| `LAHG_DRAIN_DELAY` | 0 | Tetap melayani selagi sudah menyatakan "tidak siap" |
| `LAHG_COMPILER_OPTIMIZE` | `true` | Menyederhanakan modul; hasilnya sama |

Perintah `lahg` sendiri membaca `LAHG_COMPILER_STRICT` (seperti `--strict`) dan `LAHG_OPEN_BROWSER` (seperti `lahg dev --open`).

> `FrameworkConfiguration.fromEnv` juga mengenal `LAHG_APP_NAME`, `LAHG_DEBUG`, `LAHG_COMPILER_CACHE`, `LAHG_RENDER_RUNTIME`, `LAHG_RENDER_ISLANDS`, dan `LAHG_WATCH`. Tidak ada bagian framework yang bertindak menurut nilainya.

## Plugin

Untuk plugin, nilai yang diberikan aplikasi saat mendaftarkannya menang. Variabelnya dibaca bila aplikasi tidak memberi nilai.

| Variabel | Plugin | Bawaan |
|---|---|---|
| `DATABASE_URL` | [`lahg.db`](/docs/database) | wajib |
| `DATABASE_CONNECT_ATTEMPTS` | `lahg.db` | 5 |
| `DATABASE_MIGRATE` | `lahg.db` | `true` |
| `SESSION_LIFETIME_HOURS` | [`lahg.session`](/docs/sessions-and-sign-in) | 168 |
| `SESSION_IDLE_MINUTES` | `lahg.session` | 1440 |
| `SESSION_SECURE` | `lahg.session` | `true`; `false` ditolak di produksi |

`PostgresConfig.fromEnv()` membaca `DATABASE_URL`, atau `PGHOST`, `PGPORT`, `PGUSER`, `PGPASSWORD`, `PGDATABASE`, dan `PGSSLMODE`.

## Berkas .env

LAHG tidak membaca berkas `.env`. Isi variabel lewat shell, pengelola layanan, atau platform Anda. Jangan menyimpan rahasia di `pubspec.yaml` atau repository.
