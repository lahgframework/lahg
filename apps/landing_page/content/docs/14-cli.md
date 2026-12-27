---
title: CLI
description: Semua perintah lahg beserta opsinya, dari create dan dev sampai build, analyze, dan doctor.
section: Mulai
---

Perintah `lahg` membuat, mengembangkan, membangun, menjalankan, menguji, dan memeriksa aplikasi. Cara memasangnya ada di [Memulai](/docs/getting-started#memasang-perintah-lahg).

## Ringkasan

| Perintah | Kegunaan |
|---|---|
| `lahg create <name>` | Membuat aplikasi |
| `lahg dev` | Menjalankannya dan mengikuti perubahan berkas |
| `lahg build` | Membangunnya untuk produksi |
| `lahg start` | Menjalankan hasil build |
| `lahg test` | Menjalankan pengujian |
| `lahg analyze` | Memeriksa berkas `.lah` dan `.html` |
| `lahg format` | Merapikan berkas `.lah` |
| `lahg doctor` | Memeriksa pemasangan dan proyek |
| `lahg sdk info`, `verify`, `use` | Menampilkan dan memeriksa SDK yang terpasang, dan membuat proyek memakainya |
| `lahg language-server` | Melayani editor lewat LSP |

`lahg help <command>` menampilkan opsinya. `--version`, `--verbose` (`-v`), dan `--quiet` (`-q`) berlaku untuk semua perintah dan ditulis sebelum nama perintah.

Di dalam proyek, `dart run lahg_cli:lahg dev` melakukan hal yang sama tanpa pemasangan.

## lahg create

```console
lahg create <name> [--template minimal|ssr|fullstack|api] [--no-pub] [--lahg-path <folder>]
```

| Opsi | Arti |
|---|---|
| `--template`, `-t` | [Template](/docs/project-structure#template) yang dipakai; bawaannya `minimal`. |
| `--no-pub` | Tidak menjalankan `dart pub get`. |
| `--lahg-path` | Memakai paket dari checkout repository LAHG. |

Nama proyek harus menjadi nama paket Dart yang sah: huruf kecil, angka, dan `_`, tidak diawali angka. Nama boleh berupa path; bagian terakhirnya menjadi nama. Folder yang sudah berisi tidak ditimpa.

## lahg dev

```console
lahg dev [--host <address>] [--port <number>] [--open]
```

| Yang berubah | Akibatnya |
|---|---|
| `.lah`, `.html` | Halaman yang memakainya dimuat ulang |
| `.css` | Gaya diganti, halaman tetap |
| Berkas statis | Semua halaman dimuat ulang |
| Kode Dart | Aplikasi dikompilasi dan dijalankan ulang, lalu semua halaman dimuat ulang |
| `pubspec.yaml` | Konfigurasi dibaca lagi dan aplikasi dijalankan ulang |

Ini live reload, bukan hot reload: halaman yang dimuat ulang kehilangan state komponennya. Saat kode Dart tidak dapat dikompilasi, versi lama terus berjalan. Kesalahan tampil di terminal dan di atas halaman, lengkap dengan berkas dan barisnya.

`build/`, `test/`, folder tersembunyi, dan `node_modules` tidak diamati. Tambahkan folder di luar proyek dengan `watch` di [`pubspec.yaml`](/docs/configuration#pubspec-yaml).

> Dengan `--host 0.0.0.0`, semua orang di jaringan Anda dapat melihat pesan kesalahan, termasuk potongan sumbernya.

## lahg build

```console
lahg build [--out-dir <folder>] [--strict] [--no-minify] [--source-maps]
           [--no-cache] [--clear-cache] [--report <file>]
```

| Opsi | Arti |
|---|---|
| `--out-dir` | Folder hasil; bawaannya `build`. |
| `--strict` | Peringatan juga menggagalkan build. |
| `--no-minify` | Tidak memperkecil CSS dan runtime browser. |
| `--source-maps` | Menerbitkan source map runtime browser. |
| `--no-cache` | Tidak memakai hasil kompilasi sebelumnya. |
| `--clear-cache` | Mengosongkan simpanan itu. |
| `--report` | Menulis ukuran, alamat, dan waktu build ke berkas JSON. |

Hasilnya:

```text
build/
  lahg.json         keterangan build, dibaca lahg start
  assets.json       berkas statis, alamat, dan ukurannya
  lahg.js           runtime browser, bila ada halaman
  islands.js        kode untuk island, bila dipisahkan
  bin/server[.exe]  aplikasi yang sudah dikompilasi
  lib/              library native, misalnya SQLite
  app/              halaman, komponen, gaya, dan berkas statis
```

- Folder ini berjalan tanpa proyek dan tanpa Dart SDK, di sistem operasi dan jenis prosesor yang sama dengan tempat membangunnya.
- Modul yang tidak dipakai halaman mana pun tidak disertakan.
- `/style.css` mendapat alamat ber-hash yang dapat disimpan browser selama setahun. Alamat aslinya tetap berfungsi.
- Build yang gagal membiarkan build sebelumnya tetap ada.
- Berkas lain yang dibuka aplikasi sendiri tidak ikut disalin.

## lahg start

```console
lahg start [--host <address>] [--port <number>] [--out-dir <folder>]
```

Menjalankan hasil build dengan `LAHG_ENV=production`. Tanpa hasil build, perintah ini berhenti dengan pesan. Ctrl+C membiarkan request yang masih berjalan selesai lebih dulu.

## lahg test

```console
lahg test [argumen untuk dart test]
```

Menjalankan `dart test` dengan `LAHG_ENV=test`. Lihat [Pengujian](/docs/testing).

## lahg analyze

```console
lahg analyze [--strict] [--json]
```

Memeriksa semua halaman dan komponen tanpa menjalankan aplikasi. Setiap halaman dicoba tanpa datanya, jadi masalah yang baru muncul bersama data hanya terlihat di `lahg dev` dan di pengujian. `--strict` menjadikan peringatan sebagai kegagalan, `--json` mencetak hasilnya sebagai JSON. Arti kodenya ada di [`LahgErrorCodes`](/docs/api-compiler#lahgerrorcodes).

## lahg format

```console
lahg format [--check] [berkas atau folder]
```

Memperbaiki indentasi, spasi di akhir baris, dan baris kosong. Baris tidak dipecah atau digabung. Dengan `--check` tidak ada yang diubah, dan perintah gagal bila ada berkas yang belum rapi.

## lahg doctor

Memeriksa SDK, konfigurasi, dependency, sumber, dan port, lalu menyebutkan cara mengatasi setiap masalah. Perintah ini tidak mengubah apa pun dan tidak memakai jaringan.

## lahg sdk

| Perintah | Kegunaan |
|---|---|
| `lahg sdk info` | Menampilkan SDK yang terpasang |
| `lahg sdk verify` | Memeriksa apakah isinya utuh |
| `lahg sdk use` | Membuat proyek memakai paket dari SDK ini |

Jalankan `lahg sdk use` di proyek setelah meng-clone-nya, setelah menambah paket LAHG, dan setelah memasang SDK yang lebih baru. Pada kasus terakhir, ubah juga `ref` di `pubspec.yaml`. `pubspec_overrides.yaml` yang Anda tulis sendiri tidak diubah.

## Exit code

| Kode | Arti |
|---|---|
| 0 | Berhasil |
| 1 | Gagal |
| 2 | Argumen salah |
| 3 | Proyek atau konfigurasi salah |
| 4 | Aplikasi tidak dapat dikompilasi |
| 5 | Ada yang kurang atau menghalangi: SDK, dependency, atau port yang sedang dipakai |

`lahg test` dan `lahg start` meneruskan exit code program yang dijalankannya.

## Editor

[Ekstensi VS Code](https://github.com/lahgframework/lahg/tree/master/tools/lahg_vs_code_extension) menampilkan masalah saat Anda mengetik, melengkapi nama, melompat ke definisi, dan merapikan berkas. Editor lain dapat menjalankan `lahg language-server` untuk berkas `.lah`.
