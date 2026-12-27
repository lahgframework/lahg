---
title: API paket resmi
description: Referensi lahg_validation, lahg_forms, lahg_session, lahg_auth, lahg_cache, lahg_ui, dan lahg_testing, beserta ekspor alat bantunya.
section: Referensi API
---

Halaman ini mencatat API paket yang Anda tambahkan sesuai kebutuhan. Semuanya stable, kecuali yang ditandai lain. [Basis data](/docs/api-database) memiliki halaman sendiri.

| Paket | Untuk apa | Plugin | Panduan |
|---|---|---|---|
| `lahg_validation` | Memeriksa masukan | | [Validasi](/docs/validation) |
| `lahg_forms` | State, kesalahan, dan pengiriman formulir | | [Formulir](/docs/forms) |
| `lahg_session` | Session browser | `lahg.session` | [Session dan login](/docs/sessions-and-sign-in) |
| `lahg_auth` | Masuk, keluar, dan menjaga halaman | `lahg.auth` | [Session dan login](/docs/sessions-and-sign-in) |
| `lahg_cache` | Menyimpan hasil yang mahal | | [Cache](/docs/cache) |
| `lahg_ui` | Komponen | | [Komponen UI](/docs/ui) |
| `lahg_testing` | Pengujian | | [Pengujian](/docs/testing) |

## lahg_validation

```dart
import 'package:lahg_validation/lahg_validation.dart';
```

`lahg_server` dan `lahg_forms` memakai paket ini. Bila Anda mengimpor `lahg_server`, import di atas tidak diperlukan.

### Field

Kumpulan pembuat [`Validator`](#validator).

```dart
static Validator<String> string({int min = 0, int? max, bool trim = false, RegExp? pattern, Set<String>? oneOf})
static Validator<int> integer({int? min, int? max})
static Validator<double> number({num? min, num? max})
static Validator<bool> boolean()
static Validator<String> email({int max = 254})
static Validator<DateTime> date({DateTime? min, DateTime? max})
static Validator<List<T>> list<T>(Validator<T> item, {int min = 0, int? max})
static ObjectValidator object(Map<String, Validator<Object?>> fields, {bool ignoreUnknown = false})
static Validator<Map<String, T>> record<T>(Validator<T> value, {int max = 100})
static Validator<T> anyOf<T>(List<Validator<T>> choices)
static Validator<void> nothing()
```

| Method | Menerima |
|---|---|
| `string` | Teks. `trim` membuang spasi di ujung, `oneOf` membatasi pilihannya. |
| `integer`, `number` | Bilangan bulat; bilangan apa pun, sebagai `double`. |
| `boolean` | `true` atau `false`. |
| `email` | Alamat surel; spasi di ujungnya dibuang. |
| `date` | Tanggal yang benar-benar ada, seperti `2026-01-31`, sebagai tengah malam UTC. |
| `list` | Daftar yang setiap isinya lolos `item`. |
| `object` | Tepat field ini. Field lain ditolak, atau dibuang dengan `ignoreUnknown: true`. |
| `record` | Objek dengan kunci bebas. |
| `anyOf` | Hasil pilihan pertama yang cocok. |
| `nothing` | Tanpa masukan. |

### Validator

Memeriksa sebuah nilai dan mengubahnya menjadi `T`.

| Method | Arti |
|---|---|
| `parse(value, {bool fromText = false})` | Nilai yang sudah diperiksa, atau `ValidationException`. |
| `parseAsync(value, {bool fromText = false})` | Sama, termasuk aturan asinkron. |
| `validate(value, {bool fromText = false})` | `ValidationResult`, tanpa exception. |
| `validateAsync(value, {bool fromText = false})` | Sama, termasuk aturan asinkron. |
| `optional()` | Nilai yang tidak ada menjadi `null`. |
| `withDefault(T value)` | Nilai yang tidak ada menjadi `value`. |
| `rule(test)` | Aturan sendiri: mengembalikan pesan, atau `null` bila benar. |
| `ruleAsync(test)` | Aturan yang harus menunggu, misalnya query. Berjalan paling akhir, dan hanya bila yang lain sudah benar. |
| `withMessage(String message)` | Mengganti semua pesan sebelumnya. |
| `map<R>(convert)` | Mengubah nilai yang sudah benar. |
| `constraints` | Atribut HTML yang sepadan, seperti `required` dan `maxlength`. |

`fromText: true` menerima teks dari formulir dan query string, misalnya `'3'` untuk bilangan. `parse` dan `validate` melempar `StateError` bila ada aturan asinkron.

`ValidationResult` memiliki `isValid`, `value`, dan `errors`. `ValidationException` juga memiliki `errors`: pesan menurut path field, seperti `address.city` atau `tags[1]`. Paling banyak `Validation.maxErrors` (50) yang dikumpulkan.

### ObjectValidator

Hasil `Field.object`. Setiap method mengembalikan skema baru.

| Method | Arti |
|---|---|
| `extend(Map<String, Validator<Object?>> more)` | Menambah atau mengganti field. |
| `pick(Set<String> names)` | Hanya field ini. |
| `omit(Set<String> names)` | Semua kecuali field ini. |
| `partial()` | Semua field menjadi opsional. |
| `refine(field, test)` | Aturan tentang beberapa field; pesannya menjadi milik `field`. |

`pick`, `omit`, dan `partial` membuang aturan dari `refine`. Nama field yang tidak ada melempar `ArgumentError`.

```dart
import 'package:lahg_validation/lahg_validation.dart';

final signUp = Field.object({
  'email': Field.email(),
  'password': Field.string(min: 8),
  'again': Field.string(),
}).refine('again', (v) => v['again'] == v['password'] ? null : 'tidak sama');

void main() {
  final result = signUp.validate({'email': 'mira', 'password': 'rahasia123'});
  print(result.isValid); // false
  print(result.errors.keys); // (email, again)
}
```

## lahg_forms

```dart
import 'package:lahg_forms/lahg_forms.dart';
```

### FormDefinition

```dart
FormDefinition(ObjectValidator schema, {Map<String, Object?> initial = const {}, Set<String> secrets = const {}})
```

| Anggota | Arti |
|---|---|
| `schema` | Aturan setiap field. Objek di dalam objek melempar `ArgumentError`. |
| `initial` | Nilai awal. |
| `secrets` | Field yang selalu dikosongkan dalam jawaban server, misalnya kata sandi. |
| `props([values])` | Props untuk halaman: `state` untuk `useState`, dan `fields` berisi atribut HTML. |
| `start([values])` | `FormState` sebelum disentuh siapa pun. |
| `check(FormState state)` | Memeriksa dan mengubah isinya; hasilnya `Future<ValidationResult>`. |

### formFunction

Extension pada `Lahg` yang mendaftarkan server function untuk sebuah formulir.

```dart
void formFunction(String name, FormDefinition form, {
  required Access access,
  required FutureOr<FormResult> Function(LahgContext, Map<String, Object?>) onSubmit,
})
```

`onSubmit` hanya dipanggil dengan nilai yang sudah benar. Jawabannya:

```dart
FormResult.done({String? message, bool clear = false})
FormResult.invalid(Map<String, String> errors, {String? message})
```

`clear` mengosongkan formulir kembali ke nilai awal. `ValidationException` yang dilempar `onSubmit` diperlakukan seperti `FormResult.invalid`; error lain sampai ke `error` milik `rpc`.

### FormState

Keadaan formulir pada satu saat, sama dengan objek `form` di halaman: `values`, `initial`, `touched`, `dirty`, `errors`, `status`, dan `message`. `status` adalah `FormStatus.idle`, `invalid`, atau `submitted`.

`enter(name, value)`, `leave(name, [problem])`, `reset()`, `refuse(errors, {message})`, `accept({message, clear})`, dan `without(names)` masing-masing mengembalikan keadaan berikutnya. `toJson()` dan `FormState.fromJson(json, blank: ...)` mengubahnya dari dan ke JSON.

### Control

Komponen di `package:lahg_forms/control.lah` yang menghubungkan satu field ke formulir.

| Prop | Arti |
|---|---|
| `name` | Nama field. |
| `form`, `setForm` | State formulir dan setter-nya. |
| `type` | Tipe `<input>`; `checkbox` dan `radio` didukung. `radio` membutuhkan `value`. |
| `as` | Komponen yang ditampilkan sebagai ganti `<input>`. Komponen itu juga menerima `error`. |
| `id` | Bawaannya `name`, atau `name-value` untuk `radio`. |

Prop lain diteruskan ke field. Modul yang sama mengekspor `reset(form, setForm)`, `enter(form, setForm, name, value)`, dan `leave(form, setForm, name, problem)`.

## lahg_session

```dart
import 'package:lahg_session/lahg_session.dart';
```

### SessionPlugin

```dart
SessionPlugin({SessionStore Function(Lahg)? store, FutureOr<Principal?> Function(Lahg, String)? loadPrincipal})
```

Tanpa `store`, session disimpan di memori; di produksi hal itu dicatat sebagai peringatan. `loadPrincipal` memuat ulang pemanggil pada setiap request.

| Pengaturan | Variabel | Bawaan |
|---|---|---|
| `lifetimeHours` | `SESSION_LIFETIME_HOURS` | 168 |
| `idleMinutes` | `SESSION_IDLE_MINUTES` | 1440 |
| `secure` | `SESSION_SECURE` | `true` |
| `sameSite` | | `lax`; juga `strict`, `none` |
| `cookieName` | | `__Host-lahg`, atau `lahg_session` bila tidak `secure` |
| `trustedOrigins` | | `[]` |
| `csrfExempt` | | `[]` |

Pakai plugin ini atau `app.useSessions`, jangan keduanya.

### SessionKey

```dart
SessionKey<T>(String name, {Object? Function(T)? encode, T Function(Object)? decode})
```

Nama dengan tipe untuk nilai session. Extension pada `Session` menambahkan:

| Method | Arti |
|---|---|
| `read(key)` | Nilainya, atau `null` bila tidak ada atau bertipe lain. |
| `write(key, value)` | Menyimpan; `null` menghapus. |
| `take(key)` | Membaca sekaligus menghapus, untuk pesan yang tampil sekali. |

```dart
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

const notice = SessionKey<String>('notice');

void routes(Lahg app) {
  app.post('/save', handler: (request, params) async {
    await request.context.session.write(notice, 'Tersimpan');
    return const RedirectResult('/', status: 303);
  });
}
```

### Sessions

Layanan yang disediakan plugin. `context.read<Sessions>().endAllOf(principalId)` mengakhiri semua session seseorang.

## lahg_auth

```dart
import 'package:lahg_auth/lahg_auth.dart';
```

### AuthPlugin

```dart
AuthPlugin({required Iterable<AuthProvider> Function(Lahg) providers})
```

Menambahkan route untuk masuk dan keluar. Membutuhkan `lahg.session`.

| Pengaturan | Bawaan | Arti |
|---|---|---|
| `loginPage` | `/login` | Halaman login milik Anda |
| `home` | `/` | Tujuan setelah masuk atau keluar |
| `loginPath`, `logoutPath` | `/login`, `/logout` | Alamat yang menerima `POST` |
| `protect` | `[]` | Path untuk pengunjung yang sudah masuk, misalnya `/account/*` |

### Auth

Proses masuk tanpa plugin.

```dart
Auth(Iterable<AuthProvider> providers, {int maxAttempts = 10, Duration attemptWindow = const Duration(minutes: 15)})
Future<Principal> login(LahgContext context, Object? credentials, {String? provider, bool fromText = false})
Future<void> logout(LahgContext context)
```

`login` memeriksa masukan, menghitung percobaan, memanggil provider, lalu mencatat pemanggil di session. Kegagalan adalah `ApiException` dengan kode `invalid_credentials`, `validation_error`, `too_many_attempts`, atau `unknown_provider`. `Auth.later` menunda pembuatan provider sampai dibutuhkan.

### AuthProvider

Cara memeriksa identitas seseorang.

| Tipe | Arti |
|---|---|
| `PasswordProvider(AuthService service)` | Surel dan kata sandi dari [`AuthService`](/docs/api-server#authservice). |
| `CheckedBy(id, {credentials, account, verify})` | Sebuah fungsi sebagai provider. |
| `AuthProvider` | Kontraknya: `id`, `credentials`, `accountOf(credentials)`, `verify(context, credentials)`. |

`verify` mengembalikan `Principal`, atau `null` bila data yang diberikan salah.

### Fungsi bantu

```dart
LahgMiddleware requireSignIn({Access access = Access.authenticated, String loginPage = '/login'})
String safeNext(String? address, {String fallback = '/'})
String addressOf(LahgContext context)
```

| Fungsi | Arti |
|---|---|
| `requireSignIn` | Middleware untuk halaman: pengunjung tanpa session diarahkan ke halaman login, request lain mendapat `401`. |
| `safeNext` | `address` bila masih di situs yang sama, selain itu `fallback`. |
| `addressOf` | Alamat jaringan pemanggil. |

## lahg_cache

```dart
import 'package:lahg_cache/lahg_cache.dart';
```

### Cache

```dart
Cache(CacheStore store, {Duration? defaultTtl = const Duration(minutes: 5), void Function(CacheException)? onError, DateTime Function()? clock})
Future<T> getOrLoad<T>(String key, FutureOr<T> Function() load, {Duration? ttl, Set<String> tags = const {}, Object? Function(T)? encode, T Function(Object?)? decode})
```

| Method | Arti |
|---|---|
| `getOrLoad` | Isi cache, atau hasil `load` yang kemudian disimpan. |
| `get<T>(key, {decode})` | Isi cache, atau `null`. |
| `set(key, value, {ttl, tags})` | Menyimpan nilai. |
| `delete(key)` | Menghapus satu isi. |
| `invalidateTag(tag)` | Menghapus semua yang bertanda `tag`. |
| `invalidatePrefix(prefix)` | Menghapus semua kunci dengan awalan itu. |
| `clear()`, `close()` | Mengosongkan; melepas store. |

Nilainya harus dapat menjadi JSON; untuk tipe lain isi `encode` dan `decode`. `getOrLoad` tetap berjalan bila store gagal, dan melaporkannya ke `onError`. Method lain melempar `CacheException` dengan kode `LAHG_CACHE1001`.

### CacheStore

```dart
MemoryCacheStore({int maxEntries = 10000, int maxCharacters = 32 * 1024 * 1024, DateTime Function()? clock})
```

`MemoryCacheStore` menyimpan di dalam proses dan membuang yang paling lama tidak dipakai. Untuk store lain, implementasikan `CacheStore`: `read`, `write`, `delete`, `deletePrefix`, `deleteTagged`, `clear`, dan `close`. `checkCacheStore(store)` dari `package:lahg_cache/store_check.dart` memeriksa implementasi Anda.

## lahg_ui

Setiap komponen berada di berkasnya sendiri sebagai export default. Prop yang tidak disebut diteruskan ke elemen HTML-nya. Bagian ini mencatat prop; cara memakainya ada di [Komponen UI](/docs/ui).

### Primitive

Impor dari `package:lahg_ui/primitives/<nama>.lah`.

| Berkas | Prop |
|---|---|
| `button` | `variant`: `primary`, `secondary`, `outline`, `ghost`, `destructive`; `size`: `small`, `medium`, `large`; `busy`; `href` menjadikannya tautan |
| `input`, `textarea` | `error` menandainya tidak valid |
| `select` | `options`: teks atau `{value, label, disabled}`; `error` |
| `checkbox`, `radio` | Isinya menjadi label; `error` |
| `label` | `htmlFor`; `required` menampilkan bintang |
| `card` | `title`, `titleId`, `level` (2 sampai 4), `footer` |
| `badge` | `tone`: `neutral`, `success`, `warning`, `danger`, `info` |
| `spinner` | `label`, bawaannya `Loading`; teks kosong menyembunyikannya dari pembaca layar |
| `dialog` | `open`, `onClose`; membutuhkan `aria-label` atau `aria-labelledby` |

### Composite

Impor dari `package:lahg_ui/composites/<nama>.lah`. Teks bawaannya berbahasa Inggris, jadi isi sendiri untuk situs berbahasa Indonesia.

| Berkas | Prop, dengan teks bawaannya |
|---|---|
| `form-field` | `label`, `name`, `hint`, `error`, `multiline` |
| `dropdown-field` | `label`, `name`, `hint`, `error`, `options` |
| `password-field` | `label` (`Password`), `name`, `hint`, `error`, `shown`, `onToggle`, `showText` (`Show`), `showLabel` (`Show password`) |
| `search-field` | `label` (`Search`), `buttonLabel` (`Search`), `name` (`q`), `action`, `onSearch`, `busy` |
| `confirm-dialog` | `open`, `title`, `onConfirm`, `onCancel`, `confirmLabel` (`Confirm`), `cancelLabel` (`Cancel`), `destructive`, `busy` |
| `alert-dialog` | `open`, `title`, `onClose`, `closeLabel` (`OK`) |
| `code-block` | `title`, `language`, `copy` (`true`), `copyLabel` (`Copy`), `copiedLabel` (`Copied`), `failedLabel` (`Selected, but not copied`); isinya adalah kode |
| `pagination` | `page`, `pages`, `href` atau `onPage`, `label` (`Pages`), `previousLabel` (`Previous`), `nextLabel` (`Next`), `pageLabel` (`Page`) |
| `login-form` | `action` (`/login`), `csrfToken`, `next`, `problem`, `email`, `emailLabel` (`Email`), `passwordLabel` (`Password`), `submitLabel` (`Sign in`), `showText`, `showLabel` |

`choice`, `field-frame`, `message-dialog`, dan `utilities/` bersifat internal.

## lahg_testing

Tambahkan ke `dev_dependencies`. Panduannya ada di [Pengujian](/docs/testing).

```dart
import 'package:lahg_testing/lahg_testing.dart';
```

### Komponen

```dart
Rendered renderComponent(String source, {Map<String, Object?> props = const {}, Directory? root, String filename = 'component_under_test.lah', bool allowWarnings = false})
Rendered renderFile(String path, {Map<String, Object?> props = const {}, Directory? root, bool allowWarnings = false})
```

Keduanya me-render seperti server, dan menggagalkan pengujian bila compiler memberi peringatan, kecuali `allowWarnings: true`.

| Anggota `Rendered` | Arti |
|---|---|
| `role(String role, {String? name})` | Satu-satunya elemen dengan peran dan nama itu. |
| `field(String label)` | Field dengan label itu. |
| `find(String selector)`, `all(String selector)` | Menurut selector CSS: tepat satu, atau semuanya. |
| `text`, `html`, `css`, `body`, `document`, `warnings` | Hasil render. |

`role`, `field`, dan `find` gagal dengan menampilkan markup bila tidak ada tepat satu elemen yang cocok.

`expect(view, isAccessible)` mencari label dan nama yang hilang, rujukan yang rusak, serta kontrol yang tidak terjangkau keyboard. `accessibilityProblems`, `accessibleName`, `roleOf`, `parseDocument`, dan `textOf` adalah bagian-bagiannya.

### Server

```dart
Future<TestServer> startServer(LahgServer server)
Future<TestServer> serveFiles(Map<String, String> files, {void Function(Lahg)? routes, PluginRegistry? plugins, PageDataProvider? data, String? clientRuntime})
```

`TestServer` memiliki `client()`, `uri([path])`, `port`, dan `server`. Semuanya ditutup setelah pengujian selesai.

| Anggota `TestClient` | Arti |
|---|---|
| `get(path, {headers})` | Request `GET`. |
| `call(name, [input])` | Memanggil server function. |
| `submit(path, fields, {headers})` | Mengirim formulir. |
| `sendJson(method, path, body, {headers})` | Mengirim JSON. |
| `send(method, path, {headers, body, csrf})` | Request apa pun. |
| `cookies`, `csrfToken` | Disimpan antar-request, seperti pada satu pengunjung. |

`TestClient` tidak mengikuti pengalihan. `TestResponse` memiliki `status`, `body`, `bytes`, `headers`, `header(name)`, `json`, `data` (jawaban server function), dan `page` (sebagai `Rendered`).

### Browser

```dart
Future<Browser> openBrowser()
String? findBrowser()
Future<String> buildClientRuntime()
```

`openBrowser` menjalankan Chrome tanpa jendela, `findBrowser` mencarinya di mesin atau lewat `CHROME_EXECUTABLE`, dan `buildClientRuntime` mengompilasi runtime lalu mengembalikan path-nya.

| Anggota `Browser` | Arti |
|---|---|
| `open(url)` | Membuka halaman. |
| `click(selector)`, `type(selector, text)`, `press(key, {shift})` | Tindakan pengguna. |
| `text(selector)`, `hasFocus(selector)`, `eval(expression)`, `cookies()` | Membaca halaman. |
| `until(condition)` | Menunggu sampai ekspresi JavaScript itu benar. |
| `navigates(action)` | Menjalankan `action` dan menunggu halaman berikutnya. |
| `hydrationChanges()` | Perbedaan halaman dengan yang dikirim server. |
| `errors`, `messages` | Isi konsol browser. |

### Plugin dan berkas

| Fungsi | Arti |
|---|---|
| `startPlugins(plugins, {environment, isProduction, log})` | Menjalankan plugin dan melepasnya setelah pengujian. |
| `checkPluginLifecycle(create, {config, companions})` | Mulai, berhenti, mulai lagi, dan dua sekaligus. |
| `isPluginException(String code)` | Matcher untuk `PluginException`. |
| `projectWith(files)` | Folder sementara berisi berkas ini. |
| `writeFile(root, path, content)` | Menulis satu berkas ke dalamnya. |

## Alat bantu

Dua paket ini jarang diimpor langsung.

`package:lahg_cli/lahg_cli.dart` mengekspor `runLahg(arguments, context: ...)`, yang menjalankan perintah `lahg` dari program lain dan mengembalikan exit code, serta `CliContext`, `Logger`, `CliException`, `ExitCode`, dan `lahgCliVersion`. Cara memakai perintahnya ada di [CLI](/docs/cli).

`package:lahg_language_server` bertingkat advanced. `language_server.dart` mengekspor `LanguageServer` untuk editor, dan `analysis.dart` mengekspor analisis di baliknya, seperti `LahgProject`, `completionsAt`, dan `formatSource`.
