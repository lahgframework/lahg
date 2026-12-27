---
title: Plugin
description: Memasang plugin di aplikasi LAHG, dan menulis plugin untuk server, compiler, atau build.
section: Paket
---

Plugin menambahkan sesuatu ke aplikasi: route, middleware, layanan, sintaks baru, pemeriksaan, atau berkas dalam build. Halaman ini menjelaskan cara memasangnya dan cara menulisnya.

## Memasang plugin

```dart
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

PluginRegistry createPlugins() => PluginRegistry(environment: Platform.environment)
  ..register(SessionPlugin(), config: {'idleMinutes': 60});

LahgServer createApp() => LahgServer(root: '.', plugins: createPlugins());
```

`LahgServer` memulai plugin sebelum yang lain, dan menghentikannya setelah request terakhir.

Plugin yang mengubah kompilasi halaman atau ikut serta dalam build juga diperlukan oleh perintah `lahg`. Tunjukkan letaknya di `pubspec.yaml`:

```yaml
lahg:
  plugins: lib/plugins.dart # berisi PluginRegistry createPlugins()
```

Perintah itu hanya memulai plugin compiler dan build, serta yang diperlukannya, jadi build tidak memerlukan basis data atau rahasia. Tanpa kunci ini, `lahg build` tidak mengenal plugin Anda.

## Menulis plugin

```dart
import 'package:lahg_server/lahg_server.dart';

class Greeting extends LahgPlugin with ServerPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.greeting',
    version: '1.0.0',
    description: 'Menyapa.',
  );

  @override
  PluginConfigSchema get configSchema => const PluginConfigSchema({
    'text': PluginSetting.string(defaultValue: 'Halo'),
  });

  @override
  void install(ServerExtensions server) => server.route(
    '/hello',
    handler: (request, params) => TextResult(config.string('text')),
  );
}
```

Mixin menentukan apa yang diperluas:

| Mixin | Dari | Untuk |
|---|---|---|
| `ServerPlugin` | `lahg_server` | Route, middleware, layanan |
| `CompilerPlugin` | `lahg_compiler` | Sintaks, pemeriksaan, gaya, dokumen |
| `BuildPlugin` | `lahg_compiler` | Berkas dalam build |

Satu plugin boleh memakai beberapa mixin, atau tidak sama sekali bila hanya menyediakan sesuatu untuk plugin lain. `lahg_server` mengekspor ketiganya.

## Pengaturan plugin

`PluginSetting.string`, `integer`, `boolean`, `strings`, dan `secret` menerima `required`, `env`, dan batas yang sesuai jenisnya. Nilai dari aplikasi menang atas variabel lingkungan, dan variabel lingkungan menang atas nilai bawaan.

Nama yang tidak dikenal, jenis yang salah, dan nilai yang tidak ada dilaporkan sekaligus oleh `register()`, sebelum apa pun berjalan. `secret` dibaca sebagai [`ServerOnly<String>`](/docs/api-core#serveronly), dan nilainya tidak muncul di pesan, log, atau halaman.

## Siklus hidup

| Tahap | Yang terjadi |
|---|---|
| `registered` | Id, versi, dan pengaturan sah |
| `initializing` | `initialize(context)` berjalan, setelah plugin yang disebut di `requires` |
| `active` | Hook dapat dipanggil |
| `disposing` | Yang didaftarkan dengan `context.onDispose`, dari yang terakhir; lalu `dispose()` |
| `disposed` | Dapat dimulai lagi |
| `failed` | `initialize` gagal; semua yang sudah diperoleh dilepas |

Plugin dimulai menurut urutan pendaftaran, kecuali yang diperlukan plugin lain didahulukan, dan dihentikan dalam urutan terbalik. Bila satu gagal dimulai, yang sudah berjalan dilepas dan aplikasi tidak berjalan.

```dart
import 'dart:async';

import 'package:lahg_core/lahg_core.dart';

class Ticker extends LahgPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.ticker',
    version: '1.0.0',
    description: 'Mencatat setiap menit.',
  );

  @override
  void initialize(PluginContext context) {
    final timer = Timer.periodic(
      const Duration(minutes: 1),
      (_) => context.log('tick'),
    );
    context.onDispose(timer.cancel); // juga bila langkah berikutnya gagal
  }
}
```

## Plugin server

`install(server)` menambahkan bagian berikut. Semuanya dilepas saat server berhenti.

| | |
|---|---|
| `use(middleware)` | Di sekitar setiap request, sebelum middleware aplikasi |
| `route(pattern, handler:)` | Untuk alamat yang tidak ditangani route, halaman, atau berkas aplikasi |
| `provide<T>(create, dispose:)` | Layanan; layanan aplikasi boleh memakainya |
| `onRequest(hook)`, `onResponse(hook)` | Melihat request, mengubah header jawaban |
| `onError(handler)` | Error yang tidak ditangani aplikasi |

`onStart(app)` berjalan setelah semua layanan ada, dan `onStop(app)` selagi semuanya masih ada. Route aplikasi selalu menang atas route plugin. Header keamanan dan batas framework tidak dapat dimatikan plugin. `onResponse` tidak berjalan untuk jawaban yang ditulis handler langsung ke `request.response`.

## Plugin compiler

Untuk setiap modul berjalan berturut-turut `transformSource` (teks), `transformModule` (pohon sintaks), dan `check` (melaporkan masalah). `transformStylesheet` berjalan untuk setiap stylesheet yang diimpor, dan `transformDocument` untuk setiap halaman yang selesai.

```dart
import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_core/lahg_core.dart';

class Stamp extends LahgPlugin with CompilerPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.stamp',
    version: '1.0.0',
    description: 'Mengganti @year dengan tahun.',
  );

  @override
  void transformSource(SourceEditor source) =>
      source.replaceAll('@year', (_) => '2026');
}
```

- Masukan yang sama harus memberi hasil yang sama. `lahg build` menyimpan hasilnya.
- Kesalahan dilaporkan menurut letak di teks asli.
- Export, atribut `data-lahg-*`, dan data hydration harus tetap ada. Plugin yang menghapusnya dihentikan dengan pesan.
- Editor tidak menjalankan plugin, jadi sintaks baru tampak sebagai kesalahan di sana.
- Modul dari paket juga lewat. `module.path`-nya diawali `package:`.

## Plugin build

`beforeBuild` boleh menulis berkas ke proyek. `processFile` mengubah satu berkas statis, `finishFiles` menambah, mengganti, atau menghapus beberapa. `afterBuild` berjalan setelah build baru berada di tempatnya. Kegagalan sebelum `afterBuild` membiarkan build lama tetap ada.

```dart
import 'package:lahg_server/lahg_server.dart';

class Robots extends LahgPlugin with BuildPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.robots',
    version: '1.0.0',
    description: 'Menulis robots.txt.',
  );

  @override
  void finishFiles(StaticFiles files, BuildContext build) =>
      files.writeText('/robots.txt', 'User-agent: *\nAllow: /\n');
}
```

## Membagikan plugin

Plugin adalah paket Dart biasa.

- Awali `id` dengan nama Anda, misalnya `acme.greeting`. Awalan `lahg.` dipakai paket resmi.
- `requires: {'lahg.session': '0.1.0'}` menerima versi plugin yang lebih baru dengan nomor major yang sama; sebelum 1.0.0, dengan nomor minor yang sama. Nomor ini berasal dari `PluginInfo` plugin itu, bukan dari versi paketnya.
- Bergantunglah pada `lahg_core` saja bila Anda hanya memerlukan pengaturan dan siklus hidup.
- Sebutkan pengaturan, variabel, route, dan header yang ditambahkannya.

Setiap kegagalan adalah [`PluginException`](/docs/api-core#pluginexception) yang menyebut nama pluginnya. Cara mengujinya ada di [Pengujian](/docs/testing#menguji-plugin).
