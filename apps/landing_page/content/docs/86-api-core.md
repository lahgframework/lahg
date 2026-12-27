---
title: API core dan plugin
description: Referensi lahg_core, yaitu konfigurasi, nilai rahasia, error, siklus hidup, dan dasar setiap plugin.
section: Referensi API
---

`lahg_core` berisi hal yang dipakai bersama oleh paket lain. Paket ini hanya bergantung pada Dart SDK, dan `lahg_server` mengekspor semuanya.

```dart
import 'package:lahg_core/lahg_core.dart';
```

Semua nama di sini stable, kecuali `ComponentLifecycle` dan `ComponentState` yang bertingkat advanced. Library `package:lahg_core/language.dart` bersifat internal.

## Konfigurasi

Objek konfigurasi tidak dapat diubah setelah dibuat. `copyWith` menghasilkan salinan dengan perubahan, `validate()` memeriksa nilainya, dan `fromEnv` membacanya dari variabel lingkungan. Daftar variabelnya ada di [Konfigurasi](/docs/configuration).

### ServerConfig

```dart
ServerConfig({
  String host = '127.0.0.1',
  int port = 8080,
  bool exposeErrors = false,
  bool serveStatic = true,
  bool compression = true,
  bool etags = true,
  LogFormat logFormat = LogFormat.text,
  LogLevel logLevel = LogLevel.info,
  bool healthChecks = false,
  int maxConcurrentRequests = 10000,
  Duration bodyTimeout = const Duration(seconds: 30),
  Duration responseTimeout = Duration.zero,
  Duration idleTimeout = Duration.zero,
  Duration shutdownTimeout = const Duration(seconds: 10),
  Duration drainDelay = Duration.zero,
})
ServerConfig.fromEnv([Map<String, String>? env, ServerConfig defaults = const ServerConfig()])
```

| Parameter | Arti |
|---|---|
| `host` | Alamat yang didengarkan; `0.0.0.0` untuk semua. |
| `port` | 0 sampai 65535; `0` memilih port bebas. |
| `exposeErrors` | Menyertakan detail error dalam jawaban. Jangan dipakai di produksi. |
| `serveStatic` | Melayani berkas statis. |
| `compression` | gzip untuk teks berukuran 1 KB ke atas. |
| `etags` | `ETag` dan `304` untuk jawaban yang utuh. |
| `logFormat` | `LogFormat.text` atau `LogFormat.json`. |
| `logLevel` | `LogLevel.debug`, `info`, `warning`, `error`, atau `off`. |
| `healthChecks` | Menjawab `/health/live` dan `/health/ready`. |
| `maxConcurrentRequests` | Selebihnya langsung mendapat `503`; `0` berarti tanpa batas. |
| `bodyTimeout` | Jeda terpanjang selama body diterima. |
| `responseTimeout` | Waktu terlama untuk satu jawaban; nol berarti tanpa batas. |
| `idleTimeout` | Umur koneksi yang menganggur; nol berarti dua menit. |
| `shutdownTimeout` | Lama server menunggu request berjalan saat berhenti. |
| `drainDelay` | Lama server tetap menerima request setelah menyatakan diri tidak siap. |

Nilai yang tidak valid melempar `ConfigurationError` dengan kode `LAHG_CORE1120` sampai `LAHG_CORE1124`.

```dart
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

LahgServer createApp() => LahgServer(
  root: '.',
  config: ServerConfig.fromEnv(
    Platform.environment,
    const ServerConfig(port: 3000, healthChecks: true),
  ),
);
```

### CompilerConfig

```dart
CompilerConfig({bool cacheModules = true, bool warningsAsErrors = false, bool optimize = true})
```

Pengaturan compiler dari lingkungan: `LAHG_COMPILER_CACHE`, `LAHG_COMPILER_STRICT`, dan `LAHG_COMPILER_OPTIMIZE`.

> `LahgCompiler(config: ...)` menyimpan dan memeriksa objek ini, tetapi belum menerapkannya pada kompilasi. Agar peringatan dianggap error, pakai `CompilerOptions(warningsAsErrors: true)`.

### Konfigurasi lain

| Class | Parameter dan bawaan |
|---|---|
| `ApplicationConfig` | `name = 'lahg-app'`, `environment = 'production'`, `debug = false` |
| `RenderConfig` | `clientRuntime = true`, `islands = true` |
| `DevConfig` | `watch = false`, `openBrowser = false` |
| `FrameworkConfiguration` | `application`, `compiler`, `render`, `server`, `dev`: kelimanya dalam satu objek |
| `FrameworkConfig` | Class dasar, dengan `readEnv`, `readInt`, dan `readBool` untuk konfigurasi buatan Anda |

`FrameworkConfiguration.fromEnv(env)` ditujukan untuk program yang membaca objek itu sendiri. Server tidak membaca `RenderConfig`, `DevConfig`, maupun `ApplicationConfig.name`.

`readInt` melempar `ConfigurationError` dengan kode `LAHG_CORE1101` sampai `LAHG_CORE1103` untuk nilai yang bukan bilangan atau di luar batas, `readBool` dengan `LAHG_CORE1104`.

## Nilai rahasia

### ServerOnly

```dart
ServerOnly<T>(T value)
```

Membungkus nilai yang tidak boleh meninggalkan server, seperti kunci API. `value` membacanya. Di log dan halaman nilai ini tampil sebagai `[server-only]`, dan mengubahnya menjadi JSON melempar `StateError`.

```dart
import 'dart:io';

import 'package:lahg_core/lahg_core.dart';

void main() {
  final apiKey = ServerOnly(Platform.environment['API_KEY'] ?? '');
  print('kunci: $apiKey'); // kunci: [server-only]
}
```

`ServerOnly` mencegah kelalaian. Setelah Anda membaca `value`, menjaganya menjadi tanggung jawab kode Anda.

## Error

### FrameworkException

```dart
FrameworkException(String message, {String code = 'LAHG_CORE0000', Object? cause, StackTrace? stackTrace})
```

Dasar semua error framework. `code` tidak berubah antarrilis, `message` dapat berubah, dan `cause` berisi error asalnya. Turunannya:

| Class | Kode bawaan | Kapan |
|---|---|---|
| `ConfigurationError` | `LAHG_CORE1001` | Konfigurasi salah atau tidak ada |
| `CompilerError` | `LAHG_CORE1002` | Compiler gagal atau salah dipakai |
| `RuntimeError` | `LAHG_CORE1003` | Kegagalan saat evaluasi |
| `RenderingError` | `LAHG_CORE1004` | Kegagalan saat render |
| `ServerError` | `LAHG_CORE1005` | Kegagalan server HTTP |
| `LifecycleError` | `LAHG_CORE1006` | Urutan siklus hidup yang salah |
| `PluginException` | lihat [di bawah](#pluginexception) | Kegagalan plugin |

Paket lain menurunkan error-nya dari class yang sama: `ValidationException`, [`DatabaseException`](/docs/api-database#databaseexception), dan `CacheException`.

## Siklus hidup

### ApplicationLifecycle

Tahap sebuah server, tersedia sebagai `server.lifecycle`.

```dart
ApplicationLifecycle({void Function(LifecycleState, LifecycleState)? onStateChange})
```

| Anggota | Arti |
|---|---|
| `state` | `created`, `initialized`, `starting`, `running`, `stopping`, `stopped`, atau `failed`. |
| `canTransition(LifecycleState to)` | Apakah tahap itu boleh menyusul. |
| `transition(LifecycleState to)` | Berpindah tahap, atau melempar `LifecycleError` (`LAHG_CORE1010`). |
| `fail({cause, stackTrace})` | Berpindah ke `failed`. |
| `reset()` | Kembali dari `failed` ke `created`. |
| `isReady`, `isStopped` | Ringkasan tahap. |

### Kontrak lain

| Tipe | Isi |
|---|---|
| `Disposable` | `dispose()` |
| `FrameworkModule` | `initialize()`, `dispose()`, `isInitialized` |
| `FrameworkDiagnostic` | `code`, `message`, `file`, `line`, `column`, `isError`: bentuk umum sebuah diagnostic |

## Plugin

Panduan menulis plugin ada di [Plugin](/docs/plugins).

### LahgPlugin

Class dasar setiap plugin.

| Anggota | Arti |
|---|---|
| `info` | Identitas plugin, sebuah [`PluginInfo`](#plugininfo). Wajib diimplementasikan. |
| `configSchema` | Pengaturan yang dikenalnya. Bawaannya kosong. |
| `initialize(PluginContext context)` | Menyiapkan yang dibutuhkan, setelah plugin di `requires`. |
| `dispose()` | Melepasnya. Juga berjalan bila `initialize` gagal di tengah jalan. |
| `config` | Nilai pengaturan, dapat dibaca sejak `initialize` sampai `dispose`. |
| `extensionPoints` | Bagian yang diperluas; diisi oleh mixin. |

Yang diperluas ditentukan oleh mixin-nya: [`ServerPlugin`](/docs/api-server#serverplugin), [`CompilerPlugin`](/docs/api-compiler#compilerplugin), [`BuildPlugin`](/docs/api-compiler#buildplugin), atau beberapa sekaligus.

### PluginInfo

```dart
PluginInfo({required String id, required String version, required String description, Map<String, String> requires = const {}, int apiVersion = pluginApiVersion})
```

| Parameter | Arti |
|---|---|
| `id` | Kata huruf kecil yang dihubungkan `.`, `-`, atau `_`, diawali nama Anda: `acme.audit`. |
| `version` | `major.minor.patch`. |
| `description` | Satu kalimat tentang kegunaannya. |
| `requires` | Plugin yang harus ada, menurut id, beserta versi terendahnya. |
| `apiVersion` | Versi kontrak plugin; sekarang 1. |

`requires` juga menerima versi yang lebih baru dengan nomor major yang sama. Sebelum 1.0.0, nomor minor juga harus sama.

### PluginConfigSchema dan PluginSetting

```dart
PluginConfigSchema(Map<String, PluginSetting> settings)
PluginSetting.string({String? defaultValue, bool required = false, String? env, Set<String>? allowed, String? description})
PluginSetting.integer({int? defaultValue, bool required = false, String? env, int? min, int? max, String? description})
PluginSetting.boolean({bool? defaultValue, bool required = false, String? env, String? description})
PluginSetting.strings({List<String>? defaultValue, bool required = false, String? env, Set<String>? allowed, String? description})
PluginSetting.secret({bool required = false, String? env, String? description})
```

`env` menamai variabel lingkungan yang dibaca bila aplikasi tidak mengisi nilainya. Untuk `strings`, variabel itu memuat beberapa nilai yang dipisahkan koma. `secret` tidak memiliki nilai bawaan dan tidak pernah muncul dalam pesan.

### PluginConfig

Nilai yang sudah diperiksa. Pembacaannya bertipe:

| Method | Kembalian |
|---|---|
| `string(name)` | `String` |
| `integer(name)` | `int` |
| `boolean(name)` | `bool` |
| `strings(name)` | `List<String>` |
| `secret(name)` | `ServerOnly<String>?` |
| `has(name)` | Apakah nilainya ada |

Nama yang tidak ada di skema, atau tipe yang salah, melempar `ArgumentError`.

### PluginContext

Diterima oleh `initialize`.

| Anggota | Arti |
|---|---|
| `config` | Pengaturan plugin. |
| `isProduction` | Apakah aplikasi berjalan di produksi. |
| `plugin<T>()` | Plugin aktif yang disebut di `requires`. |
| `onDispose(release)` | Menjalankan `release` saat plugin dilepas, yang terakhir lebih dulu. |
| `log(message)` | Menulis ke log aplikasi. |

### PluginRegistry

```dart
PluginRegistry({Map<String, String> environment = const {}, bool? isProduction, void Function(String)? log})
void register(LahgPlugin plugin, {Map<String, Object?> config = const {}})
```

Kumpulan plugin satu aplikasi. Berikan kepada `LahgServer(plugins: ...)`.

| Parameter | Arti |
|---|---|
| `environment` | Variabel lingkungan yang dibaca pengaturan, biasanya `Platform.environment`. |
| `isProduction` | Bawaannya `true` bila `LAHG_ENV` bernilai `production` atau `prod`. |
| `log` | Penerima pesan plugin; server memakai log-nya sendiri bila kosong. |

| Anggota | Arti |
|---|---|
| `initialize()`, `dispose()` | Menjalankan dan melepas semua plugin. `LahgServer` memanggilnya untuk Anda. |
| `plugins` | Semua plugin menurut urutan pendaftaran. |
| `stateOf(id)` | Tahap sebuah plugin (`PluginState`), atau `null`. |
| `has<T>()`, `active<T>()` | Plugin menurut tipenya. |

`register` memeriksa id, versi, dan pengaturan, lalu melempar `PluginException` bila ada yang salah.

```dart
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

PluginRegistry createPlugins() => PluginRegistry(environment: Platform.environment)
  ..register(SessionPlugin(), config: {'idleMinutes': 60});
```

### PluginException

`pluginId` menamai plugin-nya, `cause` berisi error asalnya.

| Kode | Konstanta | Arti |
|---|---|---|
| `LAHG_PLUGIN1001` | `PluginException.invalid` | Id atau versi salah bentuk, atau plugin dibuat untuk kontrak lain |
| `LAHG_PLUGIN1002` | `PluginException.duplicate` | Dua plugin dengan id yang sama |
| `LAHG_PLUGIN1003` | `PluginException.configuration` | Pengaturan tidak valid |
| `LAHG_PLUGIN1004` | `PluginException.dependency` | Plugin yang dibutuhkan tidak ada atau versinya tidak cocok |
| `LAHG_PLUGIN1005` | `PluginException.cycle` | Plugin saling membutuhkan |
| `LAHG_PLUGIN1006` | `PluginException.initialization` | `initialize` gagal |
| `LAHG_PLUGIN1007` | `PluginException.disposal` | `dispose` gagal |
| `LAHG_PLUGIN1008` | `PluginException.lifecycle` | Terlalu cepat atau terlambat untuk pemanggilan ini |
| `LAHG_PLUGIN1009` | `PluginException.hook` | Method plugin gagal atau mengembalikan sesuatu yang tidak dapat dipakai |
