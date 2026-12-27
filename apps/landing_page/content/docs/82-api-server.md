---
title: API server
description: Referensi lahg_server, mulai dari LahgServer, routing, dan request sampai server function, session, error, dan log.
section: Referensi API
---

`lahg_server` me-render halaman dan melayaninya lewat HTTP. Import berikut juga mengekspor `lahg_core`, `lahg_compiler`, dan `lahg_validation`:

```dart
import 'package:lahg_server/lahg_server.dart';
```

Semua nama di halaman ini stable, kecuali yang disebut di [bagian terakhir](#nama-tingkat-lanjut).

Beberapa tipe dipakai di banyak signature:

| Tipe | Definisi |
|---|---|
| `RouteHandler` | `FutureOr<RouteResult?> Function(HttpRequest, Map<String, String>)`; map berisi parameter route |
| `LahgMiddleware` | `FutureOr<void> Function(HttpRequest, Future<void> Function())`; argumen kedua adalah `next` |
| `PageDataProvider` | `FutureOr<Map<String, Object?>> Function(String, Map<String, String>, Map<String, String>)`; halaman, `params`, `query` |
| `LahgErrorHandler` | `FutureOr<RouteResult?> Function(HttpRequest, Object, StackTrace)` |
| `Authenticator` | `FutureOr<Principal?> Function(LahgContext)` |
| `HealthCheck` | `FutureOr<bool> Function(Lahg)` |
| `RpcHandler` | `FutureOr<Map<String, Object?>> Function(RpcRequest)` |

## Aplikasi dan server

### LahgServer

Server HTTP lengkap untuk satu aplikasi: membuka port, menjalankan plugin dan layanan, lalu berhenti dengan tertib.

```dart
LahgServer({
  required Object root,
  int? port,
  String entry = 'index.html',
  bool? serveStatic,
  bool? exposeErrors,
  String? views,
  String? publicDir,
  PageDataProvider? data,
  String? clientRuntime,
  void Function(Lahg)? routes,
  bool methodOverride = false,
  int maxBodyBytes = defaultMaxBodyBytes,
  String assetCacheControl = 'no-cache',
  bool watchFiles = true,
  Duration? idleTimeout,
  Duration? shutdownTimeout,
  FutureOr<void> Function()? onStop,
  HealthChecks? health,
  bool log = false,
  ServerConfig? config,
  PluginRegistry? plugins,
})
```

| Parameter | Bawaan | Arti |
|---|---|---|
| `root` | wajib | Folder aplikasi, sebagai `String` atau `Directory`. |
| `port` | `config.port` | Port yang dibuka; `0` memilih port bebas mana pun. |
| `entry` | `'index.html'` | Berkas yang di-render `Lahg.render()` tanpa argumen. |
| `views` | tidak ada | Folder halaman di dalam `root`. Tanpa nilai ini, seluruh `root` berisi halaman. |
| `publicDir` | tidak ada | Satu-satunya folder yang berkasnya boleh diunduh. Sebaiknya selalu diisi. |
| `serveStatic` | `config.serveStatic` | Apakah berkas statis dilayani. |
| `exposeErrors` | `config.exposeErrors` | Menyertakan detail error dalam jawaban. Jangan dipakai di produksi. |
| `data` | tidak ada | Menghasilkan props halaman. Lihat [Data dan streaming](/docs/data-and-streaming). |
| `clientRuntime` | dari perintah `lahg` | Path runtime browser yang sudah dikompilasi, bila server berjalan tanpa `lahg`. |
| `routes` | tidak ada | Menerima [`Lahg`](#lahg) untuk mendaftarkan route, middleware, dan server function. |
| `methodOverride` | `false` | Membaca method dari field `_method` pada formulir. |
| `maxBodyBytes` | 1 MiB | Body yang lebih besar ditolak dengan `413`. |
| `assetCacheControl` | `'no-cache'` | Header `Cache-Control` untuk berkas statis tanpa alamat ber-hash. |
| `watchFiles` | `true` | Memeriksa perubahan berkas pada setiap request. |
| `idleTimeout` | dari `config` | Batas waktu koneksi yang menganggur; tanpa nilai, 2 menit. |
| `shutdownTimeout` | dari `config` | Lama `stop()` menunggu request yang masih berjalan. |
| `onStop` | tidak ada | Dijalankan setelah request terakhir. |
| `health` | tidak ada | Menyalakan [health check](#healthchecks). |
| `log` | `false` | Mencatat request sebagai teks. |
| `config` | `ServerConfig()` | Pengaturan server lainnya, lihat [`ServerConfig`](/docs/api-core#serverconfig). |
| `plugins` | tidak ada | [`PluginRegistry`](/docs/api-core#pluginregistry) aplikasi. |

Argumen yang Anda isi menang atas `config`. Variabel lingkungan `LAHG_*` menang atas keduanya bila server dijalankan oleh `lahg dev`, `lahg start`, atau hasil `lahg build`.

| Anggota | Arti |
|---|---|
| `start({InternetAddress? address})` | Menjalankan plugin dan layanan, lalu membuka port. Mengembalikan `HttpServer`. |
| `stop({bool force = false, Duration? timeout})` | Berhenti menerima request, menunggu yang berjalan, lalu melepas layanan. Aman dipanggil dua kali. |
| `isRunning` | `true` sampai `stop()`. |
| `lahg` | Aplikasi [`Lahg`](#lahg) di dalamnya. |
| `server` | `HttpServer` yang terbuka, atau `null`. |
| `host`, `port`, `config` | Pengaturan yang berlaku. |
| `activeRequests` | Jumlah request yang sedang dijawab. |
| `lifecycle` | [`ApplicationLifecycle`](/docs/api-core#applicationlifecycle) server. |

`start` melempar `ServerError` dengan kode `LAHG_CORE1201` bila dipanggil lagi sementara `start` pertama belum selesai. Bila port tidak dapat dibuka, error dari `dart:io` diteruskan. Memanggil `start` pada server yang sudah berjalan mengembalikan server yang sama.

```dart
import 'package:lahg_server/lahg_server.dart';

LahgServer createApp() => LahgServer(
  root: '.',
  views: 'views',
  publicDir: 'public',
  data: (page, params, query) => {'title': 'Toko'},
  routes: (app) {
    app.get('/ping', handler: (request, params) => const TextResult('pong'));
  },
);

Future<void> main() async {
  final server = createApp();
  await server.start();
  print('http://${server.host}:${server.server!.port}');
}
```

### Lahg

Aplikasi tanpa port: route, halaman, middleware, dan layanan. `LahgServer` membuatnya untuk Anda dan memberikannya kepada `routes`. Buat sendiri hanya bila Anda menjalankan `HttpServer` sendiri atau me-render halaman tanpa server.

```dart
Lahg({
  required Object root,
  String entry = 'index.html',
  bool serveStatic = true,
  bool exposeErrors = false,
  String? views,
  String? publicDir,
  PageDataProvider? data,
  String? clientRuntime,
  bool methodOverride = false,
  int maxBodyBytes = defaultMaxBodyBytes,
  String assetCacheControl = 'no-cache',
  bool watchFiles = true,
  Duration bodyTimeout = const Duration(seconds: 30),
  BuildAssets? assets,
  bool compression = true,
  bool etags = true,
  ServerLog? log,
  CssRegistry? css,
  bool cacheModules = true,
  bool optimize = true,
  PluginRegistry? plugins,
  bool pluginsApplied = false,
})
```

Parameter dengan nama yang sama berarti sama seperti pada `LahgServer`. Sisanya diisi oleh `LahgServer` atau `lahg build`.

Anggota menurut kegunaannya:

| Kegunaan | Anggota |
|---|---|
| Route | `get`, `post`, `put`, `patch`, `delete`, `options`, `any`, `route`, `redirect`, `group`, `api`; lihat [Routing](#routing) |
| Middleware dan error | `use(middleware)`, `onError(handler)`, `useSessions(sessions)` |
| Pemanggilan dari browser | `serverFunction`, `rpc`, `service`; lihat [Server function](#server-function) |
| Layanan | `provide<T>`, `read<T>()` |
| Alamat | `asset(path)`, `pageAddressOf(urlPath)`, `resolvePage(urlPath)`, `resolveAsset(urlPath)`, `pages`, `pageFiles`, `pageConflicts`, `declaredRoutes` |
| Render | `render([path])`, `renderPage(file, params, query)`, `renderPageAsync(file, params, query)`, `respond(request)`, `compiler` |
| Siklus hidup | `initialize()`, `dispose()`, `serve(request)`, `invalidate()` |
| Log | `log`, sebuah [`ServerLog`](#serverlog) |

`asset('/logo.svg')` mengembalikan alamat sebuah berkas statis untuk kode Dart yang menulis HTML atau header sendiri. Di hasil build alamat itu memuat hash isinya; di tempat lain nilainya sama dengan argumennya. Halaman tidak perlu memanggilnya.

`renderPage` bersifat sinkron dan melempar `LahgException` bila `data` mengembalikan `Future`; pakai `renderPageAsync`.

`invalidate()` membuang hasil pemindaian berkas. Anda memerlukannya hanya bila memindahkan banyak berkas sekaligus, atau setelah perubahan apa pun bila `watchFiles` bernilai `false`.

```dart
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

Future<void> main() async {
  final app = Lahg(root: '.', views: 'views', publicDir: 'public');
  await app.initialize();
  final server = await HttpServer.bind('127.0.0.1', 8080);
  await for (final request in server) {
    app.serve(request);
  }
}
```

### provide dan read

Mendaftarkan sebuah layanan yang hidup selama server berjalan, misalnya basis data atau klien surel.

```dart
void provide<T extends Object>(FutureOr<T> Function(Lahg) create, {FutureOr<void> Function(T)? dispose})
T read<T extends Object>()
```

`start()` membuat layanan sesuai urutan pendaftaran, sebelum koneksi pertama diterima. `stop()` melepasnya dalam urutan terbalik. Bila satu layanan gagal dibuat, yang sebelumnya dilepas dan server tidak berjalan.

`provide` melempar `LahgException` bila tipe `T` sudah terdaftar atau server sudah mulai berjalan. `read` melemparnya bila layanan tidak ada atau belum dibuat. Di dalam handler, pakai `context.read<T>()`.

```dart
class Clock {
  DateTime now() => DateTime.now();
}

void routes(Lahg app) {
  app.provide<Clock>((app) => Clock());
  app.get(
    '/time',
    handler: (request, params) =>
        JsonResult({'now': '${request.context.read<Clock>().now()}'}),
  );
}
```

## Routing

Aturan pencocokan dijelaskan di [Routing](/docs/routing). Bagian ini mencatat method-nya.

### Mendaftarkan route

`Lahg` dan `RouteGroup` memiliki method yang sama. Semuanya mengembalikan `RouteTable`, tempat route itu didaftarkan.

```dart
RouteTable get(String pattern, {String? file, RouteHandler? handler, List<LahgMiddleware> middleware = const [], Map<String, Object?> metadata = const {}})
RouteTable post(String pattern, {RouteHandler? handler, Set<String>? methods, List<LahgMiddleware> middleware = const [], Map<String, Object?> metadata = const {}})
RouteTable put(String pattern, {RouteHandler? handler, List<LahgMiddleware> middleware = const [], Map<String, Object?> metadata = const {}})
RouteTable patch(String pattern, {RouteHandler? handler, List<LahgMiddleware> middleware = const [], Map<String, Object?> metadata = const {}})
RouteTable delete(String pattern, {RouteHandler? handler, List<LahgMiddleware> middleware = const [], Map<String, Object?> metadata = const {}})
RouteTable options(String pattern, {RouteHandler? handler, List<LahgMiddleware> middleware = const [], Map<String, Object?> metadata = const {}})
RouteTable any(String pattern, {RouteHandler? handler, List<LahgMiddleware> middleware = const [], Map<String, Object?> metadata = const {}})
RouteTable route(String pattern, {required Set<String> methods, required RouteHandler? handler, List<LahgMiddleware> middleware = const [], Map<String, Object?> metadata = const {}})
```

| Parameter | Arti |
|---|---|
| `pattern` | Path dengan segmen tetap, `:param`, atau `*rest` di akhir. |
| `file` | Halaman yang di-render, relatif terhadap `root`. Hanya pada `get`. |
| `handler` | Fungsi yang menjawab request. |
| `methods` | Method HTTP yang dijawab. Pada `post`, bawaannya hanya `POST`. |
| `middleware` | Middleware untuk route ini saja. |
| `metadata` | Nilai bebas yang dapat dibaca middleware lewat `context.route?.metadata`. |

`get` menerima tepat salah satu dari `file` dan `handler`, dan melempar `ArgumentError` bila keduanya atau tidak satu pun diisi. Route `get` juga menjawab `HEAD`. `any` menjawab `GET`, `HEAD`, `POST`, `PUT`, `DELETE`, dan `PATCH`.

Pola yang tidak valid, atau pola yang bertabrakan dengan route lain untuk method yang sama, melempar `LahgException` saat didaftarkan.

### redirect

```dart
RouteTable redirect(String pattern, {required String to, int status = HttpStatus.found, bool allowExternal = false})
```

`to` dapat memakai parameter dari `pattern`. Status yang diterima: 301, 302, 303, 307, dan 308. Alamat di luar situs ditolak saat pendaftaran, kecuali `allowExternal: true`.

```dart
void routes(Lahg app) {
  app.redirect('/post/:slug', to: '/articles/:slug', status: 301);
}
```

### group dan api

```dart
RouteTable group(String prefix, void Function(RouteGroup) build, {List<LahgMiddleware> middleware = const []})
RouteTable api(String prefix, void Function(RouteGroup) build, {List<LahgMiddleware> middleware = const []})
```

`group` menambahkan awalan dan middleware ke semua route di dalamnya. `api` sama, dengan satu tambahan: setiap kegagalan di bawah awalan itu dijawab sebagai JSON, termasuk path yang tidak dikenal. `api` hanya ada pada `Lahg`.

`RouteGroup.use(middleware)` menambahkan middleware ke group dari dalam `build`. Middleware group hanya berlaku untuk route yang didaftarkan di group itu, bukan untuk halaman yang kebetulan berada di bawah awalan yang sama.

```dart
void routes(Lahg app) {
  app.api('/api', middleware: [authorize(Access.authenticated)], (api) {
    api.get('/me', handler: (request, params) {
      return JsonResult(request.context.principal!.toJson());
    });
  });
}
```

### Route dan RouteTable

`Route` adalah satu route yang terdaftar: `pattern`, `methods`, `metadata`, `middleware`, dan `declaredIn` (berkas halaman yang mendeklarasikannya, atau `null`). `RouteTable.patterns` memberi semua pola, `explicit` route dari kode, dan `declared` route dari berkas halaman. `RouteTable.resolve(path, method)` mengembalikan `RouteResolution` dengan `match` dan `allowed`.

## Result

Handler mengembalikan sebuah `RouteResult`. Handler yang menulis sendiri ke `request.response` mengembalikan `null`.

```dart
HtmlResult(String body, {int status = HttpStatus.ok, Map<String, String> headers = const {}})
TextResult(String body, {int status = HttpStatus.ok, String mime = 'text/plain; charset=utf-8', Map<String, String> headers = const {}})
JsonResult(Object? value, {int status = HttpStatus.ok, Map<String, String> headers = const {}})
BytesResult(List<int> bytes, {int status = HttpStatus.ok, String mime = 'application/octet-stream', Map<String, String> headers = const {}})
EmptyResult({int status = HttpStatus.noContent, Map<String, String> headers = const {}})
StreamResult(Stream<List<int>> stream, {int status = HttpStatus.ok, String mime = 'application/octet-stream', int? contentLength, Map<String, String> headers = const {}})
RedirectResult(String location, {int status = HttpStatus.found, bool allowExternal = false})
```

| Class | Kegunaan |
|---|---|
| `HtmlResult` | HTML yang sudah jadi. Teksnya tidak di-escape. |
| `TextResult` | Teks. |
| `JsonResult` | Nilai apa pun yang dapat diubah `jsonEncode`. |
| `BytesResult` | Data biner di memori. |
| `EmptyResult` | Jawaban tanpa body. |
| `StreamResult` | Data dari stream. Dikirim bertahap (chunked) kecuali `contentLength` diisi. |
| `RedirectResult` | Pengalihan. Alamat di luar situs dijawab `400 unsafe_redirect` kecuali `allowExternal: true`. |
| `WrittenResult` | Menandai bahwa jawaban sudah ditulis. |

`HttpStatus.ok` adalah 200, `HttpStatus.noContent` 204, dan `HttpStatus.found` 302.

```dart
void routes(Lahg app) {
  app.get('/export', handler: (request, params) {
    return const TextResult(
      'id,nama\n1,Teh\n',
      mime: 'text/csv; charset=utf-8',
      headers: {'Content-Disposition': 'attachment; filename="teh.csv"'},
    );
  });
}
```

`isLocalRedirect(location)` memeriksa apakah sebuah alamat tetap berada di situs yang sama. Pakai fungsi ini untuk alamat "kembali ke" yang Anda simpan.

## Request

Extension `LahgRequest` menambahkan anggota berikut ke `HttpRequest`. Body dibaca satu kali dan dibagi ke semua pemanggil.

| Anggota | Kembalian | Error |
|---|---|---|
| `text({int? maxBytes})` | `Future<String>` | `415 unsupported_charset` |
| `json({int? maxBytes})` | Nilai JSON; `null` bila kosong | `400 invalid_json` |
| `form({int? maxBytes})` | `Future<Map<String, String>>` dari formulir urlencoded | `415 unsupported_media_type`, `400 invalid_form` |
| `bytes({int? maxBytes})` | `Future<Uint8List>` | |
| `body({int? maxBytes})` | Hasil sesuai `Content-Type`; `null` bila kosong | `415 unsupported_media_type` |
| `readStream({int? maxBytes})` | `Stream<List<int>>` untuk body yang terlalu besar bagi memori | |
| `query` | Query string; nilai terakhir menang | `400 invalid_query` |
| `queryAll` | Semua nilai per kunci | `400 invalid_query` |
| `normalizedPath` | Path seperti yang dilihat routing | `400 invalid_path` |
| `effectiveMethod` | Method yang dipakai routing, termasuk `_method` | |
| `isRuntimeRequest` | Apakah runtime browser LAHG yang mengirimnya | |
| `user` | Pengguna yang dipasang `requireAuth` | |
| `maxBodyBytes`, `bodyTimeout` | Batas untuk request ini; dapat diubah middleware | |
| `context` | [`LahgContext`](#lahgcontext) milik request ini | |

Semua pembaca body juga dapat menjawab `413 payload_too_large`, `408 request_timeout`, dan `400 incomplete_body`. Setelah `readStream`, pembaca lain melempar `StateError`. Body multipart tidak diurai.

## LahgContext

Satu objek per request, dipakai bersama oleh middleware, handler, dan server function. Ambil dari `request.context`, atau dari `LahgContext.current` bila kode Anda tidak menerimanya.

| Anggota | Arti |
|---|---|
| `id` | Identitas request, sama dengan header `X-Request-Id`. |
| `request`, `method`, `uri`, `path`, `headers`, `contentType` | Bagian-bagian request. |
| `params`, `query`, `queryAll` | Parameter route dan query string. |
| `route` | Route yang cocok, atau `null`. |
| `principal` | Pemanggil yang sudah dikenali, atau `null`. |
| `session` | [`Session`](#session). Melempar `StateError` bila session tidak dipasang. |
| `sessionOrNull` | `Session`, atau `null`. |
| `state` | Map untuk nilai Anda sendiri selama request ini. |
| `read<T>()` | Layanan dari `provide<T>`. |
| `ensure(bool allowed, {bool hide = false})` | Menolak request bila `allowed` bernilai `false`. |
| `validBody<T>(Validator<T> validator, {int? maxBytes})` | Body JSON atau formulir yang sudah diperiksa. |
| `validQuery<T>(Validator<T> validator)` | Query yang sudah diperiksa. |
| `validParams<T>(Validator<T> validator)` | Parameter route yang sudah diperiksa. |
| `text`, `json`, `form`, `bytes`, `body` | Sama seperti pada request. |
| `send(RouteResult result)` | Menjawab dari middleware. |
| `onDone(cleanup)` | Menjalankan `cleanup` setelah request selesai. |
| `isCancelled`, `cancelled` | Server sedang dimatikan dan waktu tunggunya habis. |

`ensure` melempar `401` untuk pemanggil anonim, `403` untuk yang lain, dan selalu `404` dengan `hide: true` agar keberadaan data tidak terungkap. `validBody` dan `validQuery` melempar `422 validation_error`; `validParams` melempar `404`.

```dart
void routes(Lahg app) {
  final input = Field.object({'title': Field.string(min: 1, max: 80)});
  app.post('/notes', handler: (request, params) async {
    final context = request.context;
    context.ensure(context.principal != null);
    final values = await context.validBody(input);
    return JsonResult({'title': values['title']}, status: 201);
  });
}
```

> `isCancelled` tidak memberi tahu bahwa klien memutus koneksi. LAHG tidak mendeteksi hal itu.

### Cookie

Extension `LahgCookies` pada `LahgContext`:

```dart
String? cookie(String name)
void setCookie(String name, String value, {Duration? maxAge, String path = '/', String? domain, bool httpOnly = true, bool secure = true, SameSite sameSite = SameSite.lax})
void deleteCookie(String name, {String path = '/', String? domain, bool secure = true})
```

`SameSite` berasal dari `dart:io`. Panggil `setCookie` sebelum jawaban dikirim. Cookie tanpa `maxAge` hilang saat browser ditutup.

## Middleware

Pasang dengan `app.use(...)`, `middleware: [...]` pada route atau group, atau `RouteGroup.use`. Penjelasannya ada di [Middleware](/docs/middleware).

### logRequests

```dart
LahgMiddleware logRequests({void Function(String)? log})
```

Mencatat satu baris per request: method, path, status, dan lamanya.

### cors

```dart
LahgMiddleware cors({
  Iterable<String> origins = const ['*'],
  Iterable<String> methods = const ['GET', 'HEAD', 'POST', 'PUT', 'PATCH', 'DELETE'],
  Iterable<String> requestHeaders = const ['Content-Type', 'Authorization'],
  Iterable<String> exposedHeaders = const [],
  bool credentials = false,
  int maxAge = 86400,
})
```

Mengizinkan situs lain membaca jawaban, dan menjawab request preflight. `maxAge` dalam detik. `credentials: true` bersama `'*'` melempar `ArgumentError`: sebutkan origin-nya satu per satu.

### rateLimit

```dart
LahgMiddleware rateLimit({required int max, Duration window = const Duration(minutes: 1), String Function(HttpRequest)? key})
```

Menjawab `429 rate_limited` dengan `Retry-After` setelah `max` request dalam satu `window`. Tanpa `key`, hitungannya per alamat jaringan. Hitungan disimpan per proses; di belakang proxy, isi `key` sendiri.

`RateLimiter({required int max, required Duration window})` adalah penghitungnya, untuk pemakaian di luar middleware. `hit(key)` mengembalikan `null` selama masih dalam batas, atau lama menunggu. `reset(key)` menghapus hitungan.

### securityHeaders

```dart
LahgMiddleware securityHeaders({
  String? contentSecurityPolicy,
  String? frameOptions = 'SAMEORIGIN',
  String? referrerPolicy = 'strict-origin-when-cross-origin',
  Map<String, String> headers = const {},
})
```

Mengganti header keamanan bawaan. Konstanta `hydrationSafeCsp` adalah Content-Security-Policy yang cocok untuk halaman LAHG. LAHG tidak mengirim kebijakan itu dengan sendirinya.

### cache

```dart
LahgMiddleware cache(CachePolicy policy)
```

Menulis `Cache-Control` untuk jawaban yang berhasil.

```dart
CachePolicy.public({required Duration maxAge, Duration? sharedMaxAge, Duration? staleWhileRevalidate, bool immutable = false})
CachePolicy.private({required Duration maxAge, Duration? staleWhileRevalidate, bool immutable = false})
CachePolicy.revalidate()
CachePolicy.noStore()
```

Kebijakan `public` berubah menjadi `private, no-cache` bila jawabannya menyangkut session, pengguna, header `Authorization`, atau cookie baru.

```dart
void routes(Lahg app) {
  app.get(
    '/news',
    file: 'views/news.lah',
    middleware: [cache(const CachePolicy.public(maxAge: Duration(minutes: 5)))],
  );
}
```

### authenticate dan authorize

```dart
LahgMiddleware authenticate(Iterable<Authenticator> authenticators)
LahgMiddleware authorize(Access access)
```

`authenticate` mencoba setiap `Authenticator` untuk mengisi `context.principal`, misalnya dari API key. `authorize` menolak pemanggil yang tidak memenuhi [`Access`](#access).

### requireAuth dan optionalAuth

```dart
AuthMiddleware requireAuth(AuthService auth, {Iterable<String> public = const []})
AuthMiddleware optionalAuth(AuthService auth)
```

Memeriksa bearer token dari [`AuthService`](#authservice), dari header `Authorization` atau cookie `token`. `requireAuth` menjawab `401` tanpa token yang sah, kecuali untuk path di `public` (`'/login'` atau `'/assets/*'`), untuk `login` dan `register` milik layanan auth, dan untuk runtime browser. `optionalAuth` meneruskan request anonim.

## Server function

Panduannya ada di [Server function](/docs/server-functions).

### serverFunction

```dart
void serverFunction<T>(String name, {
  required Access access,
  required Validator<T> input,
  required FutureOr<Object?> Function(LahgContext, T) handler,
})
```

| Parameter | Arti |
|---|---|
| `name` | Huruf, angka, `.`, `_`, dan `-`, diawali huruf atau angka. |
| `access` | Siapa yang boleh memanggil. Wajib, agar tidak ada yang terbuka karena lupa. |
| `input` | [Validator](/docs/api-packages#validator) untuk argumennya. |
| `handler` | Menerima konteks dan nilai yang sudah diperiksa; mengembalikan nilai JSON apa pun. |

Pemanggilan diperiksa berurutan: nama (`404 unknown_action`), akses (`401`, `403`), masukan (`422`), baru kemudian handler. Nama ganda atau tidak valid melempar `LahgException` saat didaftarkan.

```dart
void routes(Lahg app) {
  app.serverFunction(
    'price.total',
    access: Access.public,
    input: Field.object({'count': Field.integer(min: 1, max: 99)}),
    handler: (context, input) => (input['count']! as int) * 12500,
  );
}
```

### Access

Aturan tentang siapa yang boleh memanggil server function atau route.

| Aturan | Siapa yang lolos |
|---|---|
| `Access.public` | Semua orang |
| `Access.authenticated` | Setiap pemanggil yang sudah masuk |
| `Access.role(String role)` | Pemilik peran itu |
| `Access.anyRole(Set<String> roles)` | Pemilik setidaknya satu peran |
| `Access.where(test)` | Pemanggil yang sudah masuk dan untuknya `test(context, principal)` bernilai `true` |

`check(context)` memeriksa aturan dari kode Anda sendiri. Pemanggil anonim mendapat `401 authentication_required`, yang lain `403 permission_denied`.

### rpc dan service

```dart
void rpc(String name, RpcHandler handler)
void service(String name, void Function(Service) build)
```

Bentuk yang lebih tua: handler menerima [`RpcRequest`](#rpcrequest) dan mengembalikan state island yang baru. `service` mengelompokkan beberapa aksi dengan nama `<service>.<method>` lewat `Service.method(name, handler)`. Keduanya tidak memeriksa akses maupun masukan. Untuk kode baru, pakai `serverFunction`.

### RpcRequest

Berisi `name`, `args`, `request`, dan `callService(serviceName, method, args)` untuk memanggil layanan lain di server.

## Session dan login

Panduannya ada di [Session dan login](/docs/sessions-and-sign-in). Paket [`lahg_session`](/docs/api-packages#lahg-session) dan [`lahg_auth`](/docs/api-packages#lahg-auth) memasang bagian ini sebagai plugin.

### SessionManager

```dart
SessionManager({
  required SessionStore store,
  String? cookieName,
  bool secure = true,
  SameSite sameSite = SameSite.lax,
  Duration lifetime = const Duration(days: 7),
  Duration idleTimeout = const Duration(hours: 24),
  FutureOr<Principal?> Function(String)? loadPrincipal,
  CsrfProtection? csrf,
  DateTime Function()? clock,
})
```

Berikan kepada `app.useSessions(...)`, setelah `cors()` dan sebelum middleware yang menanyakan siapa pemanggilnya.

| Parameter | Arti |
|---|---|
| `store` | Tempat session disimpan. |
| `cookieName` | Bawaannya `__Host-lahg`, atau `lahg_session` bila `secure` bernilai `false`. |
| `secure` | Cookie hanya dikirim lewat HTTPS (dan di `localhost`). |
| `lifetime` | Umur terpanjang sebuah session. |
| `idleTimeout` | Session berakhir bila tidak dipakai selama ini. |
| `loadPrincipal` | Memuat ulang pemanggil pada setiap request, sehingga perubahan peran langsung berlaku. |
| `csrf` | [Perlindungan CSRF](#csrfprotection). |
| `clock` | Jam pengganti untuk pengujian. |

### Session

| Anggota | Arti |
|---|---|
| `session['name']` | Membaca nilai. |
| `values` | Semua nilai. |
| `set(String name, Object? value)` | Menyimpan nilai JSON; `null` menghapusnya. |
| `signIn(Principal principal)` | Mencatat pemanggil dan mengganti identitas session. |
| `signOut()` | Mengakhiri session. |
| `rotate()` | Mengganti identitas session. |
| `exists` | Apakah session sudah tersimpan. |
| `csrfToken` | Token untuk formulir, atau `null`. |

`set`, `signIn`, `signOut`, dan `rotate` mengembalikan `Future`. Tunggu dengan `await` sebelum menjawab request.

```dart
void routes(Lahg app) {
  app.useSessions(SessionManager(store: MemorySessionStore(), secure: false));
  app.post('/theme', handler: (request, params) async {
    final fields = await request.form();
    await request.context.session.set('theme', fields['theme']);
    return const RedirectResult('/', status: 303);
  });
}
```

### SessionStore

Kontrak penyimpanan session. Dua implementasi tersedia:

| Class | Kegunaan |
|---|---|
| `MemorySessionStore()` | Untuk pengembangan dan pengujian. Hilang saat server berhenti, dan tidak dibagi antarproses. |
| `DatabaseSessionStore(Database database)` | Untuk produksi. Skema tabelnya dari `DatabaseSessionStore.migration(id)`. |

Untuk penyimpanan lain, implementasikan `create`, `read`, `update`, `delete`, `deleteExpired`, dan `deleteForPrincipal`. `update` harus atomik. Datanya adalah `SessionRecord` dengan `createdAt`, `lastSeenAt`, `expiresAt`, `principal`, dan `values`.

### CsrfProtection

```dart
CsrfProtection({Iterable<String> trustedOrigins = const [], Iterable<String> exempt = const [], Duration tokenLifetime = const Duration(hours: 12)})
```

Berlaku otomatis begitu session dipasang, untuk setiap request selain `GET`, `HEAD`, dan `OPTIONS`. `trustedOrigins` mendaftar situs lain yang boleh mengirim request, `exempt` path yang dikecualikan, misalnya `'/hooks/*'`. Session tidak dimuat di path yang dikecualikan.

Token dikirim dalam field formulir `csrfField` (`_csrf`) atau header `csrfHeader` (`X-Lahg-CSRF`). Penolakan berstatus `403` dengan kode `csrf_origin`, `csrf_missing`, `csrf_invalid`, atau `csrf_expired`.

### Principal

```dart
Principal(Object id, {Iterable<String> roles = const [], Map<String, Object?> claims = const {}})
```

Pemanggil yang sudah dikenali. `id` disimpan sebagai `String`. `roles` adalah himpunan peran, `claims` nilai tambahan yang dapat menjadi JSON. `hasRole(role)` memeriksa satu peran; `toJson()` dan `Principal.fromJson(json)` mengubahnya dari dan ke JSON.

### AuthService

Akun dengan surel dan kata sandi di basis data, beserta bearer token.

```dart
AuthService(Database db, {
  required String secret,
  int tokenTtlHours = 24,
  int maxLoginAttempts = 10,
  Duration loginWindow = const Duration(minutes: 15),
  FutureOr<Iterable<String>> Function(Map<String, Object?>)? rolesOf,
})
```

| Anggota | Arti |
|---|---|
| `login(email, password, {address})` | Memeriksa kata sandi dan mengembalikan pengguna: `id`, `email`, `name`. |
| `register(email, password, {name})` | Membuat akun. |
| `principalOf(user)` | `Principal` untuk seorang pengguna, dengan peran dari `rolesOf`. |
| `principalById(principalId)` | Untuk `loadPrincipal` pada `SessionManager`. |
| `authenticator` | Membaca bearer token; untuk `authenticate([auth.authenticator])`. |
| `verifyToken(token)` | Pengguna di balik sebuah token. |
| `invalidateAllSessions(userId)` | Membatalkan semua token pengguna. |
| `build` | Untuk `app.service('auth', auth.build)`: `login`, `logout`, `verify`, dan `register`. |

| Kode | Kapan |
|---|---|
| `400 missing_fields` | Surel atau kata sandi kosong |
| `400 weak_password` | Kata sandi kurang dari 8 karakter |
| `401 invalid_credentials` | Surel atau kata sandi salah |
| `401 missing_token`, `invalid_token`, `expired_token` | Dari `verifyToken` |
| `409 email_taken` | Surel sudah terdaftar |
| `429 too_many_attempts` | Lebih dari `maxLoginAttempts` percobaan dalam `loginWindow` |

`AuthSchema.create(db)` membuat tabel `users` dan `sessions` yang dibutuhkannya. Kata sandi disimpan sebagai PBKDF2-HMAC-SHA256.

## Error

### ApiException

Kegagalan dengan status dan kode yang boleh diketahui klien. Lempar dari handler, middleware, atau server function.

```dart
ApiException({int status = HttpStatus.badRequest, required String code, required String message, Object? details, Map<String, String> headers = const {}})
```

| Constructor | Status dan kode |
|---|---|
| `ApiException.validation(Map<String, String> fields)` | `422 validation_error` |
| `ApiException.unauthenticated([message])` | `401 authentication_required` |
| `ApiException.forbidden([message])` | `403 permission_denied` |
| `ApiException.notFound([message])` | `404 not_found` |
| `ApiException.conflict([message])` | `409 conflict` |
| `ApiException.rateLimited({Duration retryAfter})` | `429 rate_limited`; bawaannya satu menit |
| `ApiException.from(Object error)` | Apa yang boleh diketahui klien tentang error apa pun |

`message` dikirim ke klien, jadi jangan menaruh rahasia di dalamnya.

```dart
void routes(Lahg app) {
  app.post('/orders', handler: (request, params) {
    throw ApiException(
      status: 409,
      code: 'out_of_stock',
      message: 'Stok habis',
    );
  });
}
```

### NotFoundException

`NotFoundException([String message = 'Not Found'])` menjawab request dengan halaman 404 aplikasi. Lempar juga dari `data` bila yang dicari halaman tidak ada.

### Error lain dan jawabannya

| Error | Status dan kode |
|---|---|
| `ValidationException` | `422 validation_error` |
| `DatabaseException` untuk nilai unik atau foreign key | `409 conflict` |
| `DatabaseException` untuk koneksi, batas waktu, atau konflik | `503 database_error` |
| `DatabaseException` lainnya | `500 database_error` |
| Selain itu | `500 internal_error` |

Klien server function dan route `api`, serta request yang meminta `application/json`, mendapat JSON:

```json
{"error": {"code": "not_found", "message": "Not found"}}
```

Request lain mendapat halaman `404.lah` atau `500.lah`, atau teks bila halaman itu tidak ada. `ApiException` selalu dijawab sebagai JSON.

`app.onError(handler)` memberi Anda kesempatan menjawab lebih dulu. Handler ditanya sesuai urutan pendaftaran; hasil pertama yang bukan `null` menjadi jawaban.

```dart
void routes(Lahg app) {
  app.onError((request, error, stackTrace) {
    if (error is! FormatException) return null;
    return const JsonResult({'error': 'format'}, status: 400);
  });
}
```

## Health check dan log

### HealthChecks

```dart
HealthChecks({
  String livePath = '/health/live',
  String readyPath = '/health/ready',
  Map<String, HealthCheck> checks = const {},
  Duration timeout = const Duration(seconds: 5),
})
```

`livePath` menjawab `200` selama proses hidup. `readyPath` menjawab `200` hanya bila semua `checks` berhasil dan server tidak sedang berhenti; selain itu `503`. Sebuah pemeriksaan gagal bila mengembalikan `false`, melempar error, atau melebihi `timeout`. Jawabannya hanya `{"status":"ok"}` atau `{"status":"unavailable"}`; nama pemeriksaan yang gagal ada di log. Path yang tidak diawali `/` melempar `ArgumentError`.

```dart
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';

LahgServer createApp(PluginRegistry plugins) => LahgServer(
  root: '.',
  plugins: plugins,
  health: HealthChecks(checks: {'database': databaseAnswers}),
);
```

### ServerLog

```dart
ServerLog({LogFormat format = LogFormat.text, LogLevel level = LogLevel.info, void Function(String)? write})
```

Log server, tersedia sebagai `app.log`. Format `text` ditulis ke stderr, `json` ke stdout dengan satu objek per baris.

| Anggota | Arti |
|---|---|
| `add(LogLevel level, String message, {LahgContext? request, Object? error, StackTrace? stackTrace, Map<String, Object?> fields})` | Menulis satu entri. `request`, `error`, dan `fields` hanya muncul dalam format `json`. |
| `ServerLog.current` | Log dari server tempat kode ini berjalan. |
| `ServerLog.redact(String text)` | Teks tanpa kredensial yang dikenali di dalamnya. |
| `writes(LogLevel level)` | Apakah entri pada tingkat ini ditulis. |

```dart
void routes(Lahg app) {
  app.post('/import', handler: (request, params) {
    app.log.add(LogLevel.warning, 'impor dimulai', request: request.context);
    return const EmptyResult();
  });
}
```

## Plugin server

### ServerPlugin

Mixin untuk [`LahgPlugin`](/docs/api-core#lahgplugin) yang ikut menjawab request.

| Method | Kapan |
|---|---|
| `install(ServerExtensions server)` | Setiap kali server dijalankan, sebelum layanan dibuat. Wajib diimplementasikan. |
| `onStart(Lahg app)` | Semuanya siap; koneksi belum diterima. |
| `onStop(Lahg app)` | Request terakhir sudah dijawab; layanan masih ada. |

### ServerExtensions

Yang dapat ditambahkan sebuah plugin di `install`:

| Anggota | Arti |
|---|---|
| `isProduction` | Apakah aplikasi berjalan di produksi. |
| `use(middleware)` | Middleware di sekitar semua request, sebelum milik aplikasi. |
| `route(pattern, {methods, handler, middleware, metadata})` | Route yang baru ditanya bila aplikasi tidak punya route, halaman, atau berkas statis untuk request itu. |
| `provide<T>(create, {dispose})` | Layanan, dibuat sebelum layanan aplikasi. |
| `onRequest(hook)` | Dipanggil untuk setiap request sebelum middleware apa pun. |
| `onResponse(hook)` | Dipanggil tepat sebelum jawaban dikirim; header masih dapat diubah. |
| `onError(handler)` | Untuk kegagalan yang tidak ditangani aplikasi. |

Contoh lengkapnya ada di [Plugin](/docs/plugins).

## Konstanta

| Nama | Nilai |
|---|---|
| `defaultMaxBodyBytes` | 1 MiB |
| `hydrationSafeCsp` | Content-Security-Policy untuk halaman LAHG |
| `csrfField`, `csrfHeader` | `_csrf`, `X-Lahg-CSRF` |
| `lahgServerVersion` | Versi paket, dikirim sebagai `X-Lahg-Version` |

## Nama tingkat lanjut

Nama berikut diekspor untuk alat bantu dan server buatan sendiri. Aplikasi biasa tidak memerlukannya.

| Nama | Kegunaan |
|---|---|
| `RouteHost`, `AsyncRouteHost`, `PageHost` | Yang dibutuhkan `RouteTable` untuk me-render halaman |
| `PageRoute`, `HandlerRoute`, `RedirectRoute`, `RouteMatch`, `RouteResolution` | Jenis route dan hasil pencarian |
| `RpcRegistry`, `ServiceRegistry`, `ServerFunction`, `ServerFunctionRegistry` | Pendaftaran di balik `rpc`, `service`, dan `serverFunction` |
| `BuildAssets`, `BuildAsset` | Berkas statis dari `lahg build` |
| `normalizePattern`, `joinPattern`, `matchSegments`, `matchesPath`, `compareScore` | Mengolah pola route |
| `cleanUrlPath`, `contentTypeFor`, `isCompressible`, `isWebAsset`, `isExternalRedirect`, `applySecurityHeaders`, `randomToken` | Fungsi bantu |
| `clientRuntimeUrl`, `clientRuntimeTag`, `clientRuntimeMarker`, `rpcPrefix`, `rpcDispatcherUrl` | Alamat dan penanda milik runtime browser |

Library `package:lahg_server/host.dart` bersifat internal; perintah `lahg` memakainya untuk menjalankan aplikasi.
