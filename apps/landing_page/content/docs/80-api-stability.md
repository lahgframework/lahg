---
title: Stabilitas API
description: Paket dan nama apa saja yang ada, mana yang dapat Anda andalkan, dan bagaimana versi mengubahnya.
section: Referensi API
---

Halaman ini menjelaskan susunan referensi API, arti tingkat *stable*, *advanced*, dan *internal*, serta cara paket diberi versi.

## Halaman referensi

| Halaman | Paket |
|---|---|
| [Server](/docs/api-server) | `lahg_server` |
| [Compiler](/docs/api-compiler) | `lahg_compiler` |
| [Core dan plugin](/docs/api-core) | `lahg_core` |
| [Basis data](/docs/api-database) | `lahg_database`, `lahg_database_postgres`, `lahg_db` |
| [Render](/docs/api-render) | `lahg_render` |
| [Paket resmi](/docs/api-packages) | `lahg_validation`, `lahg_forms`, `lahg_ui`, `lahg_session`, `lahg_auth`, `lahg_cache`, `lahg_testing`, serta ekspor `lahg_cli` dan `lahg_language_server` |

Referensi ini membahas nama yang dipakai aplikasi atau plugin. Repository mencatat setiap nama yang diekspor beserta signature-nya di [integration_test/api](https://github.com/lahgframework/lahg/tree/master/integration_test/api), satu berkas per paket. Sebuah pengujian di sana gagal bila kode dan catatan itu berbeda.

## Satu import untuk server

`lahg_server` mengekspor `lahg_core`, `lahg_compiler`, dan `lahg_validation`. Aplikasi biasanya cukup dengan satu import:

```dart
import 'package:lahg_server/lahg_server.dart';
```

Tingkat sebuah nama tetap sama dari paket mana pun Anda mengimpornya.

## Tingkat

| Tingkat | Janji |
|---|---|
| **Stable** | Hanya dihapus atau diubah di versi major, setelah masa deprecation. |
| **Advanced** | Dapat berubah di versi minor mana pun. Perubahannya dicatat di changelog. |
| **Internal** | Dapat berubah di versi minor mana pun tanpa pemberitahuan. |

### Stable

- Bahasa berkas `.lah` dan atributnya.
- `lahg_server`, `lahg_database`, `lahg_database_postgres`, `lahg_core`, dan paket resmi, kecuali nama yang disebut di bawah.
- Dari `lahg_compiler`: `LahgCompiler`, `CompilerOptions`, `CompilationResult`, `PageCompiler`, `RenderResult`, `Diagnostic`, `LahgErrorCodes`, `Deferred`, `HydrationPayload`, `CompilerPlugin`, dan `BuildPlugin`.
- Dari `lahg_render`: `ClientRuntime`.
- Perintah, opsi, exit code, dan pengaturan `lahg`.
- Variabel lingkungan.

### Advanced

- Bagian dalam compiler: pohon sintaks, `Lexer`, `Parser`, `Evaluator`, `LahgRuntime`, `RenderContext`, `AstRewriter`, `shakeModules`, `ModuleGraph`, dan para minifier.
- `lahg_language_server`.
- Fungsi island dari `lahg_render`.
- `ComponentLifecycle` dan `ComponentState` dari `lahg_core`. Keduanya menerangkan siklus hidup komponen kepada alat bantu; framework sendiri tidak memakainya.

Plugin yang menelusuri pohon sintaks sebaiknya tidak mendaftar semua jenis node dalam `switch` tanpa cabang default.

### Internal

- Library `lahg_core/language.dart`, `lahg_compiler/plugin_host.dart`, `lahg_server/host.dart`, `lahg_cli/dev_host.dart`, dan semua yang ada di bawah `src/`.
- Alamat di bawah `/_lahg/`.
- Format `lahg.json`, `assets.json`, `sdk.json`, dan payload hydration.
- Nama class yang dibuat otomatis, komentar, dan atribut yang ditulis compiler, seperti `data-lahg-each`, `data-lahg-block`, dan `data-lahg-bind`.
- Di `lahg_ui`: `choice`, `field-frame`, `message-dialog`, dan `utilities/`.

## Versi

Semua paket memiliki versi yang sama dan dirilis bersama. Pakai paket dari rilis yang sama: `lahg dev`, `lahg build`, dan `lahg doctor` menolak paket dengan versi minor yang berbeda.

Sejak 1.0.0, versi mengikuti [semantic versioning](https://semver.org).

| Rilis | Dapat berisi |
|---|---|
| Patch, 1.0.0 → 1.0.1 | Perbaikan |
| Minor, 1.0 → 1.1 | Penambahan, deprecation, serta perubahan pada yang advanced atau internal |
| Major, 1 → 2 | Penghapusan yang sudah deprecated |

### Perubahan yang bukan breaking change

Siapkan kode Anda untuk hal-hal ini:

- Sebuah class mendapat anggota baru. Implementasikan atau turunkan hanya tipe yang memang ditujukan untuk itu: `LahgPlugin` dengan `ServerPlugin`, `CompilerPlugin`, dan `BuildPlugin`, `Database`, `SessionStore`, `CacheStore`, `AuthProvider`, `FrameworkModule`, dan `Disposable`. Di versi minor, tipe-tipe ini tidak mendapat anggota baru tanpa implementasi bawaan.
- Sebuah fungsi mendapat parameter opsional baru, enum mendapat nilai baru, error mendapat kode baru, atau JSON yang dicetak `lahg` mendapat field baru.
- Kalimat sebuah pesan berubah. Bandingkan kodenya, bukan teksnya.
- Sebuah perbaikan mengubah tampilan halaman yang sebelumnya keliru, atau menolak sesuatu yang memang tidak pernah aman.

### Deprecation

Sesuatu yang stable tetap berfungsi setidaknya selama satu versi minor setelah deprecated. Nama itu ditandai `@Deprecated` beserta penggantinya dan versi yang menghapusnya, lalu dicatat di changelog dan panduan migrasi. Sesuatu yang tidak aman dapat dihapus lebih cepat; catatan rilis akan menyebutkannya.

| Deprecated | Penggantinya | Dihapus di |
|---|---|---|
| `islandDropsAttribute` (`lahg_render`) | `attributeText` yang menjawab `null` | 2.0.0 |

### Versi plugin

Versi di [`PluginInfo`](/docs/api-core#plugininfo) bukan versi paket. Versi itu menamai kontrak yang dijaga sebuah plugin untuk plugin lain yang mencantumkannya di `requires`, dan hanya berubah bersama kontrak tersebut. `lahg.db`, `lahg.session`, dan `lahg.auth` berada di 0.1.0.
