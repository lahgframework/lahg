---
title: Keamanan
description: Apa yang dilindungi LAHG dengan sendirinya, dan apa yang harus Anda atur sendiri.
section: Server
---

Halaman ini merangkum perlindungan yang sudah aktif, batasnya, dan keputusan yang tetap menjadi milik Anda.

## Yang sudah aktif

| Perlindungan | Keterangan |
|---|---|
| Escape teks dan atribut | Nilai dalam `{…}` tidak dapat menjadi markup atau skrip. Pengecualiannya ada di [Nilai dari pengunjung](/docs/language#nilai-dari-pengunjung). |
| Path privat | Segmen berawalan `_`, dotfile, folder `data`, dan sumber `.lah` tidak pernah dilayani. |
| Batas body | 1 MiB, dan 30 detik untuk jeda terpanjang selama body diterima. |
| Header | `X-Content-Type-Options`, `X-Frame-Options`, dan `Referrer-Policy` di setiap jawaban. |
| Error | Klien tidak melihat SQL, stack trace, atau detail koneksi. |
| Pengalihan | Hanya ke situs yang sama, kecuali diizinkan. |
| Pemanggilan server | Hanya JSON, hanya nama yang terdaftar, dengan akses dan masukan yang diperiksa. |
| Cookie session | `HttpOnly`, `Secure`, `SameSite=Lax`, dan hanya berisi pengenal acak. Store hanya menyimpan SHA-256-nya. |

## Yang harus Anda atur

- **Isi `publicDir`.** Tanpa nilai ini, jenis berkas web yang dikenal, termasuk `.json` dan `.txt`, dilayani dari seluruh `root`.
- **Pakai HTTPS di produksi.** Server LAHG berbicara HTTP; TLS disediakan proxy di depannya. Cookie session memerlukannya.
- **Jangan menyalakan `exposeErrors`** di luar pengembangan.
- **Isi `LAHG_ENV=production`.** Plugin menolak pengaturan yang tidak aman dengan nilai itu. `lahg start` mengisinya, `bin/server` tidak.
- **Simpan rahasia di lingkungan**, bukan di `pubspec.yaml` atau repository. Bungkus dengan [`ServerOnly`](/docs/api-core#serveronly).

## CSRF

Begitu session terpasang, setiap request selain `GET`, `HEAD`, dan `OPTIONS` harus datang dari situs Anda, dan di dalam session harus membawa tokennya. Runtime browser mengirimnya sendiri. Formulir biasa menyertakannya sebagai field:

```lah
function LogoutForm({ csrfToken }) {
  return (
    <form method="post" action="/logout">
      <input type="hidden" name="_csrf" value={csrfToken} />
      <button type="submit">Keluar</button>
    </form>
  );
}

export default LogoutForm;
```

`csrfToken` tersedia sebagai prop halaman. Program lain mengirim header `X-Lahg-CSRF`. Formulir multipart juga harus memakai header itu, karena body-nya tidak diurai.

Untuk webhook dan situs lain yang Anda percaya, atur [`CsrfProtection`](/docs/api-server#csrfprotection), atau `trustedOrigins` dan `csrfExempt` pada `SessionPlugin`. Session tidak dimuat di path yang dikecualikan, jadi periksa pengirimnya sendiri di sana.

## Content-Security-Policy

LAHG tidak mengirim kebijakan ini dengan sendirinya. `hydrationSafeCsp` adalah kebijakan yang cocok untuk halaman LAHG: gaya inline diizinkan, skrip inline tidak.

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.use(
    securityHeaders(
      frameOptions: 'DENY',
      contentSecurityPolicy: hydrationSafeCsp,
      headers: {'Strict-Transport-Security': 'max-age=31536000'},
    ),
  );
}
```

Kebijakan buatan Anda harus mengizinkan `script-src 'self'`, karena runtime dimuat dari situs Anda sendiri.

## CORS

`cors()` tanpa argumen mengizinkan semua situs membaca jawaban. Itu hanya cocok untuk data publik. Untuk request dengan cookie atau `Authorization`, sebutkan situsnya:

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.use(cors(origins: ['https://app.example'], credentials: true));
}
```

## Membatasi percobaan

`rateLimit(max: 60)` membatasi request per alamat jaringan. Login dibatasi 10 percobaan dalam 15 menit untuk satu akun dari satu alamat. Hitungannya disimpan per proses.

> Di belakang proxy, semua pengunjung tampak memiliki satu alamat. LAHG tidak membaca `X-Forwarded-For`, karena siapa pun dapat mengirimnya. Isi `rateLimit(key: ...)` dengan header yang ditulis proxy Anda, dan batasi login di proxy juga.

## Data pribadi di cache

Kebijakan `CachePolicy.public` otomatis menjadi `private, no-cache` bila jawabannya menyangkut session, pengguna, `Authorization`, atau cookie baru. Data yang pribadi karena alasan lain memerlukan `CachePolicy.private`. Di [`lahg_cache`](/docs/cache), sertakan id pengguna di kunci untuk data milik satu orang.

## Melaporkan celah keamanan

Laporkan celah keamanan secara pribadi, bukan lewat issue publik di repository.
