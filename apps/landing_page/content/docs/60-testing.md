---
title: Pengujian
description: Menguji komponen, halaman, server function, dan plugin dengan lahg_testing dan package:test.
section: Paket
---

Pengujian aplikasi LAHG adalah pengujian Dart biasa. `lahg_testing` menambahkan cara me-render komponen, menjalankan server, dan mengendalikan browser. Tambahkan paket itu ke `dev_dependencies` dan jalankan pengujian dengan `lahg test`.

| Yang diuji | Pakai |
|---|---|
| Markup dan aksesibilitas komponen | `renderComponent`, `renderFile`, `isAccessible` |
| Halaman, route, login, server function | `startServer`, `serveFiles`, `server.client()` |
| Klik, tombol papan ketik, fokus, hydration | `openBrowser` |
| Plugin | `checkPluginLifecycle`, `startPlugins` |
| Penyimpanan untuk `lahg_cache` | `checkCacheStore` |

## Menguji komponen

```dart
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const page = '''
function Page({ busy }) {
  return (
    <main>
      <h1>Pesanan</h1>
      <button type="button" disabled={busy}>Simpan</button>
    </main>
  );
}

export default Page;
''';

void main() {
  test('tombol mati selama menyimpan', () {
    final view = renderComponent(page, props: {'busy': true});
    expect(view.role('button', name: 'Simpan').attributes, contains('disabled'));
    expect(view, isAccessible);
  });
}
```

Ini adalah markup yang dikirim server, sebelum skrip apa pun berjalan. `renderFile('views/index.lah')` me-render halaman yang ada di proyek. Peringatan compiler menggagalkan pengujian, kecuali dengan `allowWarnings: true`.

| | |
|---|---|
| `view.role(role, name:)`, `view.field(label)`, `view.find(selector)` | Satu elemen yang cocok; selain itu gagal dan menampilkan markupnya |
| `view.all(selector)` | Semua elemen yang cocok |
| `view.text`, `view.html`, `view.css` | Isi, markup, dan gaya |

`isAccessible` menemukan label, nama, dan teks `alt` yang tidak ada, rujukan `aria-*` yang putus, id ganda, dan kontrol yang tidak terjangkau papan ketik. Yang dilihatnya hanya markup, jadi lulus tidak membuktikan bahwa halaman dapat diakses semua orang.

## Menguji server

```dart
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

void main() {
  test('menggandakan bilangan', () async {
    final server = await serveFiles(
      const {
        'views/index.lah':
            'function Page() { return <main><h1>Halo</h1></main>; }\n'
            'export default Page;',
      },
      routes: (app) => app.serverFunction(
        'double',
        access: Access.public,
        input: Field.object({'n': Field.integer(max: 100)}),
        handler: (context, input) => (input['n']! as int) * 2,
      ),
    );
    final client = server.client();
    expect((await client.get('/')).page.role('heading', name: 'Halo'), isNotNull);
    expect((await client.call('double', {'n': 4})).data, 8);
    expect((await client.call('double', {'n': 400})).status, 422);
  });
}
```

`server.client()` adalah satu pengunjung: ia menyimpan cookie dan mengirim token CSRF. `client.submit('/login', {...})` mengirim formulir. Server, klien, dan folder sementara ditutup sendiri setelah pengujian.

Untuk aplikasi Anda sendiri, pakai `startServer`:

```dart
import 'package:lahg_testing/lahg_testing.dart';
import 'package:shop/app.dart';
import 'package:test/test.dart';

void main() {
  test('halaman depan terbuka', () async {
    final server = await startServer(createApp(port: 0));
    expect((await server.client().get('/')).status, 200);
  });
}
```

Basis data untuk satu pengujian adalah `sqlite::memory:`.

## Menguji di browser

Untuk klik, fokus, dan hydration ada Chrome tanpa jendela. Program itu dicari di komputer Anda, atau di alamat dalam `CHROME_EXECUTABLE`.

```dart
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const page = '''
function Page(props, cycle) {
  const count = cycle.state(0);
  return <main><button id="add" type="button" onClick={() => count.value++}>{count.value}</button></main>;
}

export default Page;
''';

void main() {
  test('menghitung', () async {
    final server = await serveFiles(
      {'views/index.lah': page},
      clientRuntime: await buildClientRuntime(),
    );
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');
    expect(await browser.hydrationChanges(), isEmpty);
    await browser.click('#add');
    expect(await browser.text('#add'), '1');
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'memerlukan Chrome' : null);
}
```

`hydrationChanges()` membandingkan halaman dengan yang dikirim server dan menyebutkan setiap perbedaan. `buildClientRuntime()` memerlukan beberapa detik pada pemanggilan pertama; panggil di `setUpAll` bila ada beberapa pengujian.

> Dialog memberi tahu halaman bahwa ia ditutup sesaat setelah hilang. Tunggu akibatnya di halaman sebelum pengujian berlanjut.

## Menguji plugin

```dart
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

void main() {
  test('dapat mulai, berhenti, dan mulai lagi', () async {
    await checkPluginLifecycle(SessionPlugin.new);
  });

  test('menolak pengaturan yang salah', () {
    expect(
      () => PluginRegistry().register(
        SessionPlugin(),
        config: {'idleMinutes': -1},
      ),
      throwsA(isPluginException(PluginException.configuration)),
    );
  });
}
```

`serveFiles({...}, plugins: ...)` menyajikan halaman dengan plugin untuk satu pengujian. Semua fungsinya ada di [API lahg_testing](/docs/api-packages#lahg-testing).
