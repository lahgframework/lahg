---
title: API render
description: Bagaimana satu runtime browser menjalankan perubahan state yang dikirim sebagai data, dan cara mengompilasi runtime itu dengan ClientRuntime.
section: Referensi API
---

`lahg_render` berisi runtime browser LAHG: satu skrip yang dipakai bersama oleh semua halaman interaktif. Runtime ditulis dalam Dart dan dikompilasi menjadi JavaScript oleh Dart SDK.

## Cara runtime bekerja

Kode aplikasi Anda tidak dikompilasi untuk browser. Yang dikompilasi hanya runtime ini, dan isinya sama untuk setiap aplikasi.

Saat server me-render komponen dengan state, compiler membaca handler dan markup komponen itu, lalu menuliskan hasilnya sebagai data di halaman:

| Yang dikirim | Contoh |
|---|---|
| State awal | `{"count": 0}` |
| Event dan state yang diubahnya | `{"click": ["count"]}` |
| Ekspresi untuk nilai barunya | `{"count": "count + 1"}` |
| Ekspresi untuk teks dan atribut yang mengikutinya | `count` |

Runtime membaca data itu, menunggu event, menghitung ekspresinya, dan memperbarui bagian halaman yang membaca state tersebut. Ekspresi dihitung oleh evaluator milik runtime sendiri, bukan sebagai JavaScript. Operator dan method-nya sama dengan yang dipakai server, sehingga keduanya memberi hasil yang sama.

Akibatnya bagi Anda:

- Halaman tanpa island dan tanpa atribut `data-lahg-` tidak memuat skrip sama sekali.
- Menambah komponen tidak menambah ukuran skrip; yang bertambah adalah data di halaman itu.
- Browser hanya dapat melakukan apa yang dikenal evaluator. Batasnya ada di [State dan island](/docs/state-and-islands), dan `lahg analyze` melaporkan kode yang melewatinya.
- Server function tidak ikut dikirim. Halaman hanya memuat namanya.

Bentuk data ini bersifat internal dan dapat berubah di versi minor. Jangan menulis atau membacanya sendiri.

> Atribut seperti `data-lahg-get` dan `data-lahg-target`, yang mengganti sebagian halaman tanpa memuat ulang, boleh Anda tulis sendiri. Lihat [Data dan streaming](/docs/data-and-streaming#mengganti-sebagian-halaman).

## ClientRuntime

`ClientRuntime` mengompilasi runtime dan memeriksa apakah hasilnya masih baru. Nama ini satu-satunya yang stable di `lahg_render`. `lahg dev` dan `lahg build` memakainya untuk Anda; pakai sendiri hanya bila server berjalan tanpa perintah `lahg`.

```dart
ClientRuntime({Directory? packageRoot, File? output, File? packages, String? dart})
```

| Parameter | Bawaan | Arti |
|---|---|---|
| `packageRoot` | dicari dari folder kerja ke atas | Folder paket `lahg_render`. |
| `output` | `build/lahg.js` di paket itu | Tempat hasil kompilasi. |
| `packages` | milik `packageRoot` | `package_config.json` untuk mengompilasi. |
| `dart` | program yang sedang berjalan | Perintah `dart` yang dipakai. |

Constructor melempar `LahgClientException` bila paketnya tidak ditemukan.

| Anggota | Arti |
|---|---|
| `ensureBuilt()` | Mengompilasi bila perlu; mengembalikan `BuildResult`. Aman dipanggil setiap kali server mulai. |
| `build({bool force = false})` | Sama; `force: true` selalu mengompilasi. |
| `buildForProduction(Directory directory, {bool split = true, bool minify = true, bool sourceMaps = false, digest})` | Menulis runtime untuk produksi; mengembalikan `ProductionRuntime`. |
| `artifact` | Berkas hasilnya. |
| `isBuilt`, `isStale` | Apakah hasilnya ada, dan apakah sudah usang. |
| `sizeBytes`, `gzipBytes` | Ukurannya. |
| `ClientRuntime.findPackageRoot()` | Folder paket, dicari dari folder kerja ke atas. |

`build` melempar `LahgClientException` bila Dart SDK gagal mengompilasi.

```dart
import 'package:lahg_render/lahg_render.dart';
import 'package:lahg_server/lahg_server.dart';

Future<void> main() async {
  final runtime = ClientRuntime();
  final result = await runtime.ensureBuilt();
  print('runtime: ${result.gzipBytes} byte setelah gzip');

  await LahgServer(
    root: '.',
    views: 'views',
    publicDir: 'public',
    clientRuntime: runtime.artifact.path,
  ).start();
}
```

### Objek hasil

| Class | Anggota |
|---|---|
| `BuildResult` | `built` (apakah dikompilasi ulang), `bytes`, `gzipBytes`, `elapsed` |
| `ProductionRuntime` | `main`, `islands` (atau `null`), `scripts` |
| `RuntimeScript` | `file`, `url`, `sourceMap` |

Dengan `split: true`, kode untuk island menjadi skrip kedua yang hanya diambil halaman yang memiliki island. `lahg build` memakainya hanya bila ada halaman yang diuntungkan.

## Nama tingkat lanjut

Paket ini juga mengekspor bagian dalam runtime, sehingga dapat diuji tanpa browser. Nama-nama ini dapat berubah di versi minor mana pun.

| Kelompok | Nama |
|---|---|
| Evaluasi ekspresi island | `evaluateIsland` dan fungsi island lain, `IslandException` |
| Payload hydration | `ClientPayload`, `IslandRecord`, `HydrationPlan`, `HydrationMismatch`, `HydrationErrorCodes` |
| State reaktif | `ReactiveState`, `ReactiveContext`, `Effect`, `ScopedState` |
| Pembaruan daftar | `ReconcileHost`, `ReconcileResult` |
| Pemanggilan layanan | `ServiceStub`, `ServiceStubConfig`, `ServiceStubException` |

`islandDropsAttribute` sudah deprecated dan akan dihapus di 2.0.0; pakai `attributeText` yang menjawab `null`.
