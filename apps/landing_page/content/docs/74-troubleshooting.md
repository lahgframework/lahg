---
title: Pemecahan masalah
description: Gejala yang sering muncul, penyebab, dan penyelesaiannya.
section: Pengujian dan rilis
---

Jalankan `lahg doctor` untuk memeriksa pemasangan dan `lahg analyze` untuk memeriksa berkas `.lah`.

## Pemasangan dan perintah

| Gejala | Penyelesaian |
|---|---|
| `lahg` tidak ditemukan | Tambahkan folder `bin` SDK, atau folder yang ditampilkan `dart install`, ke `PATH`. Buka terminal baru. |
| Port sedang digunakan | Hentikan `lahg dev` yang lain, atau gunakan `lahg dev --port 8081`. |
| Paket LAHG tidak ditemukan setelah proyek di-clone | Jalankan `lahg sdk use`, atau `dart pub get` jika LAHG dipasang dari git. |
| `lahg_cli from git is forbidden` | Proyek dibuat dengan arsip SDK. Jalankan `lahg sdk use`, atau ganti setiap `ref` paket LAHG dengan hash commit yang tercantum di pesan tersebut. |
| Versi perintah dan paket berbeda | Pasang versi perintah yang sesuai dengan `ref` di `pubspec.yaml`, atau perbarui `ref` semua paket LAHG. |
| Build sebelumnya tidak dapat diganti (Windows) | Hentikan `lahg start`, kemudian ulangi build. |

## Halaman

| Gejala | Penyelesaian |
|---|---|
| Tampilan tidak berubah meskipun state berubah | Periksa peringatan `does not follow the state in the browser`, kemudian gunakan [penulisan pengganti](/docs/state-and-islands#bagian-yang-mengikuti-state). |
| Tombol tidak bereaksi | Hapus perulangan, `if`, dan variabel dari [handler](/docs/state-and-islands#event). |
| `there is no server function "…"` | Samakan nama di komponen dengan nama di `serverFunction`. |
| `cannot call "map" of null` | Halaman tidak menerima props yang digunakan. Periksa fungsi `data`, atau tuliskan `(items ?? []).map(…)`. |
| `"switch" is not supported` atau `unexpected …` | Periksa [fitur yang tidak tersedia](/docs/syntax#fitur-yang-tidak-tersedia). |
| CSS satu halaman memengaruhi halaman lain | Awali selector dengan class milik komponen. |

## Session dan formulir

| Gejala | Penyelesaian |
|---|---|
| Formulir dijawab `403` | Tambahkan kolom [`_csrf`](/docs/sessions-and-sign-in#halaman-login-dan-pendaftaran). Di belakang proxy, teruskan header `Host`. |
| Status login hilang di `localhost` dengan Safari | Isi `SESSION_SECURE=false` selama pengembangan. |
| Status login hilang di server | Gunakan HTTPS dan simpan session di basis data. |

## Server

| Gejala | Penyelesaian |
|---|---|
| Hanya terlihat `Internal Server Error` | Rinciannya terdapat di log server, dengan `X-Request-Id` yang sama seperti pada jawaban. |
| `413 payload_too_large` | Naikkan `maxBodyBytes` di `LahgServer`. Nilai bawaannya 1 MiB. |
| Program tidak berjalan di server | Bangun aplikasi di sistem operasi dan jenis prosesor yang sama dengan server. |

## Melaporkan masalah

[Buka issue](https://github.com/lahgframework/lahg/issues) dengan contoh terkecil yang menunjukkan masalahnya, keluaran `lahg doctor`, dan versi LAHG. Laporkan celah keamanan secara pribadi, bukan melalui issue publik.
