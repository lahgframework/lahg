---
title: Session dan login
description: Akun pengguna, halaman login, dan pembatasan akses.
section: Aplikasi
---

Tambahkan [paket](/docs/getting-started#menambah-paket-lahg) `lahg_session` dan `lahg_auth`. Akun dan session disimpan di [basis data](/docs/database) aplikasi.

## Memasang login

`lib/app.dart`:

```dart
import 'dart:io';

import 'package:lahg_auth/lahg_auth.dart';
import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

import 'task_functions.dart';
import 'task_service.dart';
import 'tasks.dart';

final _account = Field.object({
  'email': Field.email(),
  'password': Field.string(min: 8, max: 200),
});

LahgServer createApp({
  int port = 8080,
  String database = 'sqlite:data/app.db',
}) => LahgServer(
  root: '.',
  port: port,
  views: 'views',
  publicDir: 'public',
  plugins: PluginRegistry(environment: Platform.environment)
    ..register(
      SessionPlugin(store: (app) => DatabaseSessionStore(app.read<Database>())),
    )
    ..register(
      AuthPlugin(
        providers: (app) => [PasswordProvider(app.read<AuthService>())],
      ),
      config: {
        'protect': ['/account', '/account/*'],
      },
    ),
  routes: (app) {
    app
      ..provide<Database>((_) async {
        final opened = Database.connect(database);
        await Migrator(opened, [
          Tasks.migration,
          Migration.run('0002_users', AuthSchema.create),
          DatabaseSessionStore.migration('0003_sessions'),
        ]).migrate();
        return opened;
      }, dispose: (database) => database.close())
      ..provide<TaskService>((app) => TaskService(Tasks(app.read<Database>())))
      ..provide<AuthService>(
        (app) => AuthService(
          app.read<Database>(),
          secret: Platform.environment['APP_SECRET']!,
        ),
      )
      ..post('/register', handler: (request, params) async {
        final context = request.context;
        final input = await context.validBody(_account);
        try {
          await context.read<AuthService>().register(
            input['email']! as String,
            input['password']! as String,
          );
        } on ApiException catch (error) {
          return RedirectResult('/register?problem=${error.code}', status: 303);
        }
        return const RedirectResult('/login', status: 303);
      });
    taskFunctions(app);
  },
);
```

Isi variabel lingkungan `APP_SECRET` dengan teks acak yang panjang sebelum menjalankan aplikasi dan pengujiannya. Di Linux dan macOS, gunakan `export APP_SECRET='…'`; di PowerShell, `$env:APP_SECRET = '…'`.

## Halaman login dan pendaftaran

`views/login.lah`:

```lah
function Login({ query, csrfToken }) {
  return (
    <main>
      <title>Masuk</title>
      <h1>Masuk</h1>
      <form method="post" action="/login">
        {query.problem && <p role="alert">Surel atau kata sandi salah.</p>}
        <input type="hidden" name="_csrf" value={csrfToken} />
        <input type="hidden" name="next" value={query.next} />
        <label htmlFor="email">Surel</label>
        <input id="email" name="email" type="email" autocomplete="username" />
        <label htmlFor="password">Kata sandi</label>
        <input id="password" name="password" type="password" autocomplete="current-password" />
        <button type="submit">Masuk</button>
      </form>
    </main>
  );
}

export default Login;
```

Alamat `POST /login` disediakan oleh `AuthPlugin`. Setelah berhasil, pengguna kembali ke halaman yang dituju atau ke `/`.

Halaman pendaftaran mengirim formulirnya ke `/register`, yang didaftarkan di `lib/app.dart`:

`views/register.lah`:

```lah
function Register({ query, csrfToken }) {
  return (
    <main>
      <title>Daftar</title>
      <h1>Daftar</h1>
      <form method="post" action="/register">
        {query.problem === 'email_taken' && <p role="alert">Surel ini sudah terdaftar.</p>}
        <input type="hidden" name="_csrf" value={csrfToken} />
        <label htmlFor="email">Surel</label>
        <input id="email" name="email" type="email" required autocomplete="username" />
        <label htmlFor="password">Kata sandi, minimal 8 karakter</label>
        <input id="password" name="password" type="password" required minlength="8" autocomplete="new-password" />
        <button type="submit">Daftar</button>
      </form>
    </main>
  );
}

export default Register;
```

Setelah session dipasang, setiap formulir dengan `method="post"` memerlukan kolom `_csrf`. Pemanggilan melalui `cycle.action` dan `cycle.query` mengirimkannya secara otomatis.

## Halaman akun

`views/account.lah`:

```lah
function Account({ csrfToken }) {
  return (
    <main>
      <title>Akun</title>
      <h1>Akun</h1>
      <form method="post" action="/logout">
        <input type="hidden" name="_csrf" value={csrfToken} />
        <button type="submit">Keluar</button>
      </form>
    </main>
  );
}

export default Account;
```

Pengguna yang belum masuk dialihkan ke `/login`, karena alamat ini tercantum di `protect`.

## Membatasi akses

| Yang dibatasi | Cara |
|---|---|
| Halaman | `protect` di `AuthPlugin` |
| Server function | `access: Access.authenticated` |
| Route dan API | `middleware: [authorize(Access.authenticated)]` |
| Satu data | [`context.ensure`](/docs/server-functions#akses) di dalam handler |

> Pembatasan halaman tidak membatasi datanya. Server function yang digunakan halaman tersebut tetap memerlukan aturan `access` sendiri.

`context.principal` berisi pengguna yang sudah masuk, atau `null`.

Cookie session hanya dikirim melalui HTTPS. Chrome dan Firefox mengecualikan `localhost`, sedangkan Safari tidak. Untuk pengembangan dengan Safari, isi `SESSION_SECURE=false`.
