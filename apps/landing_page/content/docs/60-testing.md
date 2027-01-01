---
title: Pengujian
description: Pengujian komponen, server, dan halaman di browser dengan lahg_testing.
section: Pengujian dan rilis
---

Tambahkan [paket](/docs/getting-started#menambah-paket-lahg) `lahg_testing` ke `dev_dependencies`, kemudian jalankan pengujian dengan `lahg test`.

## Server dan halaman

`test/app_test.dart`:

```dart
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';
import 'package:tugas/app.dart';

void main() {
  test('menambah dan menampilkan tugas', () async {
    final server = await startServer(
      createApp(port: 0, database: 'sqlite::memory:'),
    );
    final client = server.client();
    final page = (await client.get('/')).page;
    expect(page.role('heading', name: 'Tugas'), isNotNull);
    expect((await client.call('tasks.add', {'title': 'Teh'})).status, 200);
    expect((await client.call('tasks.add', {'title': ''})).status, 422);
    expect('${(await client.call('tasks.list', {})).data}', contains('Teh'));
  });
}
```

`port: 0` memilih port yang tersedia, dan `sqlite::memory:` membuat basis data sementara. `server.client()` mewakili satu pengguna beserta cookie-nya. Server ditutup secara otomatis setelah pengujian selesai.

## Komponen

`test/add_task_test.dart`:

```dart
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

void main() {
  test('formulir memiliki tombol dan label', () {
    final view = renderFile('components/add_task.lah');
    expect(view.role('button', name: 'Tambah'), isNotNull);
    expect(view.field('Tugas baru'), isNotNull);
    expect(view, isAccessible);
  });
}
```

`renderFile` menghasilkan HTML yang dikirim server. Berikan props dengan `props: {...}`. Peringatan di dalam komponen menggagalkan pengujian.

`isAccessible` memeriksa label, nama tombol, teks `alt`, dan susunan lain yang diperlukan pembaca layar.

## Browser

Klik dan perubahan state diuji di Chrome tanpa jendela:

`test/browser_test.dart`:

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
  test('tombol menambah hitungan', () async {
    final server = await serveFiles(
      {'views/index.lah': page},
      clientRuntime: await buildClientRuntime(),
    );
    final browser = await openBrowser();
    await browser.open('${server.uri('/')}');
    await browser.click('#add');
    expect(await browser.text('#add'), '1');
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'memerlukan Chrome' : null);
}
```

Browser juga dapat diatur dan dipotret:

| Penulisan | Kegunaan |
|---|---|
| `browser.resize(390, 844)` | Mengatur ukuran jendela. |
| `browser.prefer(dark: true, reducedMotion: true)` | Mengatur preferensi tampilan pengguna. |
| `browser.screenshot()` | Memotret seluruh halaman. |
| `browser.difference(a, b)` | Menghitung perbedaan dua gambar. |

`serveFiles` menjalankan server untuk berkas yang diberikan. Variabel `CHROME_EXECUTABLE` menentukan lokasi Chrome jika tidak ditemukan secara otomatis.
