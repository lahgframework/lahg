---
title: Session dan login
description: Mengingat pengunjung dengan session, memeriksa kata sandi, menjaga halaman, dan mengenali pemanggil API.
section: Server
---

`lahg_session` mengingat seorang pengunjung, dan `lahg_auth` mencari tahu siapa orangnya. Keduanya adalah plugin di atas bagian yang ada di `lahg_server`. Tambahkan paketnya seperti dijelaskan di [Struktur proyek](/docs/project-structure#menambah-paket).

## Aplikasi dengan akun

```dart
import 'dart:io';

import 'package:lahg_auth/lahg_auth.dart';
import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

PluginRegistry createPlugins() => PluginRegistry(environment: Platform.environment)
  ..register(
    DatabasePlugin(
      migrations: (dialect) => [
        Migration.run('0001_users', AuthSchema.create),
        DatabaseSessionStore.migration('0002_sessions'),
      ],
    ),
  )
  ..register(
    SessionPlugin(store: (app) => DatabaseSessionStore(app.read<Database>())),
  )
  ..register(
    AuthPlugin(providers: (app) => [PasswordProvider(app.read<AuthService>())]),
    config: {
      'protect': ['/account', '/account/*'],
    },
  );

LahgServer createApp() => LahgServer(
  root: '.',
  views: 'views',
  publicDir: 'public',
  plugins: createPlugins(),
  routes: (app) => app.provide<AuthService>(
    (app) => AuthService(
      app.read<Database>(),
      secret: Platform.environment['APP_SECRET']!,
    ),
  ),
);
```

Jalankan dengan `DATABASE_URL=sqlite:data/app.db` dan `APP_SECRET` berisi teks acak yang panjang. Aplikasi ini memiliki akun, session di basis data, dan halaman `/account` yang hanya terbuka bagi pengguna yang sudah masuk.

Buat akun dengan `context.read<AuthService>().register(email, password, name: name)`, dari formulir pendaftaran milik Anda.

## Halaman login

Halamannya milik Anda. Formulirnya mengirim `POST` ke `/login`:

```lah
function Login({ query, csrfToken }) {
  return (
    <main>
      <title>Masuk</title>
      <h1>Masuk</h1>
      <form method="post" action="/login">
        {query && query.problem && <p role="alert">Surel atau kata sandi salah.</p>}
        <input type="hidden" name="_csrf" value={csrfToken} />
        <input type="hidden" name="next" value={query && query.next} />
        <label htmlFor="email">Surel</label>
        <input id="email" name="email" type="email" autocomplete="username" />
        <label htmlFor="password">Kata sandi</label>
        <input id="password" name="password" type="password" autocomplete="current-password" />
        <button type="submit">Masuk</button>
      </form>
      <form method="post" action="/logout">
        <input type="hidden" name="_csrf" value={csrfToken} />
        <button type="submit">Keluar</button>
      </form>
    </main>
  );
}

export default Login;
```

Setelah berhasil, pengunjung kembali ke `next` bila alamat itu masih di situs yang sama, atau ke `home`. Bila gagal, ia kembali ke `loginPage` dengan `?problem=` berisi `invalid_credentials`, `validation_error`, `too_many_attempts`, `unknown_provider`, atau `busy`.

`LoginForm` dari [`lahg_ui`](/docs/ui) adalah formulir seperti ini yang sudah jadi. Pakailah formulir biasa untuk login, bukan `rpc`: kata sandinya tidak pernah masuk ke state halaman.

## Siapa pemanggilnya

`context.principal` adalah pemanggil yang sudah masuk, atau `null`. Hanya server yang mengisinya.

| Untuk menjaga | Pakai |
|---|---|
| Halaman | `protect` di `AuthPlugin`, atau `app.use(requireSignIn())` |
| Server function | `access:` |
| Route dan group | `authorize(Access....)` |
| Satu data | `context.ensure(...)` |

> Menjaga halaman tidak menjaga datanya. Server function yang dipakai halaman itu tetap memerlukan `access` sendiri.

Pengunjung yang membuka halaman tanpa masuk dialihkan ke `loginPage`, dengan alamat tujuannya di `next`. Request lain, misalnya formulir atau API, dijawab `401`.

`protect` membandingkan alamat halaman yang akan ditampilkan, bagaimanapun request menuliskannya. `/account/*` tidak mencakup `/account`.

## Nilai di session

```dart
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

const cart = SessionKey<List<Object?>>('cart');

void routes(Lahg app) {
  app.post('/cart', handler: (request, params) async {
    final session = request.context.session;
    final fields = await request.form();
    await session.write(cart, [...?session.read(cart), fields['product']]);
    return const RedirectResult('/cart', status: 303);
  });
}
```

Session baru dibuat, dan cookie-nya dikirim, saat nilai pertama disimpan. Tunggu perubahan dengan `await` sebelum menjawab. Nilainya harus dapat menjadi JSON. Tanpa `SessionKey`, pakai `session['cart']` dan `session.set('cart', value)`.

## Pengaturan session

| Pengaturan | Variabel | Bawaan |
|---|---|---|
| `lifetimeHours` | `SESSION_LIFETIME_HOURS` | 168, seminggu |
| `idleMinutes` | `SESSION_IDLE_MINUTES` | 1440, sehari |
| `secure` | `SESSION_SECURE` | `true` |

Sisanya ada di [API paket resmi](/docs/api-packages#sessionplugin). Di produksi, server menolak berjalan dengan `secure: false`.

> Safari tidak mengirim cookie `Secure` ke `http://localhost`. Untuk pengembangan dengan Safari, isi `SESSION_SECURE=false`.

Session bawaan disimpan di memori: hilang setiap kali server berhenti, dan tidak dikenal proses lain. Pakai `DatabaseSessionStore` di produksi.

## Provider lain

`CheckedBy` menjadikan sebuah fungsi sebagai cara masuk, misalnya dengan kode sekali pakai:

```dart
import 'package:lahg_auth/lahg_auth.dart';
import 'package:lahg_server/lahg_server.dart';

AuthProvider codeProvider(Map<String, String> codes) => CheckedBy(
  'code',
  credentials: Field.object({'phone': Field.string(), 'code': Field.string()}),
  account: 'phone',
  verify: (context, input) => codes[input['phone']] == input['code']
      ? Principal(input['phone']!)
      : null,
);
```

`verify` mengembalikan `Principal`, atau `null` bila datanya salah. Jangan mengungkapkan apakah sebuah akun ada. Bila ada beberapa provider, field `provider` di formulir memilihnya. Provider untuk OAuth atau OpenID Connect tidak tersedia.

## API key dan bearer token

`authenticate` mengisi `context.principal` tanpa session:

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app, Map<String, String> clients) {
  app.api(
    '/api',
    middleware: [
      authenticate([
        (context) {
          final client = clients[context.headers.value('x-api-key')];
          return client == null ? null : Principal(client, roles: ['client']);
        },
      ]),
      authorize(Access.role('client')),
    ],
    (api) => api.get('/stock', handler: (request, params) => const JsonResult([])),
  );
}
```

Untuk bearer token dari `AuthService`, pakai `authenticate([auth.authenticator])`.

## Keluar di semua perangkat

`context.read<Sessions>().endAllOf(userId)` mengakhiri semua session seseorang, misalnya setelah kata sandinya berubah. Dengan `SessionPlugin(loadPrincipal: ...)`, pengguna dimuat ulang pada setiap request, sehingga perubahan peran langsung berlaku.

## Tanpa plugin

`app.useSessions(SessionManager(...))` memasang session langsung, dan `Auth([...]).login(context, credentials)` menjalankan proses masuk. Lihat [`SessionManager`](/docs/api-server#sessionmanager) dan [`Auth`](/docs/api-packages#auth). Pakai plugin atau `useSessions`, jangan keduanya.
