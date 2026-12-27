---
title: Pemecahan masalah
description: Gejala yang sering muncul, penyebabnya, dan cara mengatasinya.
section: Operasional
---

Mulailah dengan dua perintah: `lahg doctor` memeriksa pemasangan dan proyek, `lahg analyze` memeriksa halaman dan komponen.

## Perintah lahg

**`lahg` tidak ditemukan.** Tambahkan folder yang dicetak `dart install`, atau folder `bin` dari arsip SDK, ke `PATH`. Lalu buka terminal baru.

**`lahg dev` pertama kali lama.** Perintah itu mengompilasi runtime browser satu kali, ke `.dart_tool/lahg/`.

**`cannot tell where the lahg packages are`.** Perintahnya dipasang dengan cara lain dari yang ada di [Memulai](/docs/getting-started#memasang-perintah-lahg). Pakai `--lahg-path`.

**Port sedang dipakai.** Mungkin ada `lahg dev` lain. Hentikan, atau pakai `--port`. `--port 0` memakai port bebas mana pun.

**Perubahan tidak terdeteksi.** `lahg dev --verbose` menampilkan folder yang diamati. Berkas di luar proyek memerlukan `watch` di [`pubspec.yaml`](/docs/configuration#pubspec-yaml).

**`the previous build cannot be replaced`.** Di Windows, program yang sedang berjalan tidak dapat diganti. Hentikan `lahg start` lebih dulu.

## Halaman

**Sesuatu tidak berubah padahal state-nya berubah.** Cari peringatan `does not follow the state in the browser` di terminal `lahg dev`. Penyebab yang umum adalah `filter`, atau fungsi buatan sendiri, di sekitar state. [State dan island](/docs/state-and-islands) menunjukkan penggantinya. Periksa juga apakah nilainya memang state: `let` di dalam komponen dihitung satu kali, di server.

**Tombol tidak melakukan apa-apa.** Handler dengan perulangan, syarat di sekitar setter, atau variabel dilaporkan sebagai peringatan dan tidak disertakan. Bila tidak ada peringatan, buka konsol browser.

**Tidak ada yang interaktif di halaman.** `/_lahg/runtime.js` harus termuat. Server yang Anda jalankan tanpa perintah `lahg` memerlukan `clientRuntime:`. Content-Security-Policy harus mengizinkan `script-src 'self'`; [`hydrationSafeCsp`](/docs/security#content-security-policy) mengizinkannya.

**`cannot call "map" of null`.** Halaman tidak menerima prop itu. Periksa fungsi `data` di `LahgServer`, atau tulis `(items ?? []).map(…)`.

**`unexpected …` atau `"switch" is not supported`.** Bahasa .lah tidak memuat seluruh JavaScript. Lihat [yang tidak ada](/docs/language).

**Gaya satu halaman muncul di halaman lain.** Stylesheet dengan selector berlaku untuk setiap halaman. Awali selector dengan class milik komponennya.

**Stylesheet atau skrip lama tetap dipakai.** `lahg build` menulis alamat ber-hash di halaman. Di kode Dart, pakai `lahg.asset('/style.css')`. Periksa juga proxy yang menyimpan cache bertentangan dengan `Cache-Control`.

## Session dan formulir

**Pengguna tidak tetap masuk di `http://localhost` dengan Safari.** Cookie session bersifat `Secure`. Chrome dan Firefox mengecualikan `localhost`, Safari tidak. Isi `SESSION_SECURE=false` untuk pengembangan.

**Pengguna tidak tetap masuk di server.** Alamatnya harus `https://`. Bila sudah, periksa apakah session disimpan di basis data. Session di memori hilang setiap kali server dimulai ulang, dan tidak dikenal proses kedua.

**Formulir dijawab `403`.** Formulirnya memerlukan token:

```lah
function DeleteForm({ csrfToken }) {
  return (
    <form method="post" action="/delete">
      <input type="hidden" name="_csrf" value={csrfToken} />
      <button type="submit">Hapus</button>
    </form>
  );
}

export default DeleteForm;
```

Di belakang proxy, header `Host` harus tiba tanpa perubahan. Program lain mengirim header `X-Lahg-CSRF`. Lihat [CSRF](/docs/security#csrf).

## Server

| Gejala | Penyebab dan cara mengatasinya |
|---|---|
| `413 payload_too_large` | Naikkan `maxBodyBytes`, untuk server atau untuk satu route. Proxy memiliki batas sendiri. |
| `400 incomplete_body` di log | Klien pergi selagi mengirim. Tidak ada yang salah di server. |
| `503` saat ramai | Request bersamaan melebihi `LAHG_MAX_REQUESTS`, atau basis datanya sibuk (`database_error`). SQLite menerima satu penulis setiap kali. |
| Server tidak berjalan karena konfigurasi | Pesannya menyebut nama pengaturan dan asalnya. Di produksi, `SESSION_SECURE=false` dan wildcard di `trustedOrigins` ditolak. |
| Hanya terlihat `Internal Server Error` | Memang itu yang boleh dilihat pengunjung. Detailnya ada di log, dengan `X-Request-Id` dari jawabannya. |

## Build

**`lahg build` gagal karena peringatan.** `strict` menyala, di `pubspec.yaml` atau sebagai `--strict`.

**Halaman berfungsi di `lahg dev`, tetapi tidak setelah `lahg build`.** Tulis nama halaman yang dibuka dari kode Dart secara utuh. `render('mail/${kind}.lah')` mempertahankan semua modul yang mungkin; `render(name)` dengan nama dari tempat lain mungkin menunjuk modul yang ditinggalkan. Dengan `treeShaking: false` Anda dapat memastikannya.

**Programnya tidak berjalan di server.** Program itu berjalan di sistem tempat ia dibangun. Untuk Linux, bangun di Linux dengan jenis prosesor yang sama.

## Melaporkan masalah

[Buka issue](https://github.com/lahgframework/lahg/issues) dengan halaman terkecil yang menunjukkan masalahnya, keluaran `lahg doctor`, versi dari `lahg --version`, dan nama browser. Laporkan celah keamanan secara pribadi, bukan di issue publik.
