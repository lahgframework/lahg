---
title: Server function
description: Fungsi Dart yang dipanggil browser menurut namanya, dengan aturan akses dan pemeriksaan masukan yang wajib.
section: Server
---

Server function adalah kode Dart yang dipanggil komponen lewat `rpc()`. Setiap fungsi menyatakan siapa yang boleh memanggilnya dan masukan apa yang diterimanya. LAHG memeriksa keduanya sebelum kode Anda berjalan.

## Mendaftarkan

```dart
import 'package:lahg_server/lahg_server.dart';

class Notes {
  final Map<String, List<String>> _byUser = {};

  List<String> add(String user, String title) =>
      (_byUser[user] ??= [])..add(title);
}

void routes(Lahg app) {
  app.provide<Notes>((app) => Notes());
  app.serverFunction(
    'notes.add',
    access: Access.authenticated,
    input: Field.object({'title': Field.string(min: 1, max: 80, trim: true)}),
    handler: (context, input) => context.read<Notes>().add(
      context.principal!.id, // tidak pernah dari input
      input['title']! as String,
    ),
  );
}
```

| Argumen | Arti |
|---|---|
| Nama | Huruf, angka, `.`, `_`, dan `-`. Titik berguna untuk mengelompokkan: `notes.add`. |
| `access` | [Siapa yang boleh memanggil](#akses). |
| `input` | [Validator](/docs/validation) untuk argumennya; `Field.nothing()` bila tidak ada. |
| `handler` | Menerima [`LahgContext`](/docs/api-server#lahgcontext) dan nilai yang sudah diperiksa. |

Handler mengembalikan nilai JSON apa pun, atau `Future` yang menghasilkannya. Cara membagi kode di baliknya ada di [Service](/docs/services).

## Memanggil dari komponen

```lah
function NewNote() {
  const [title, setTitle] = useState('');
  const [notes, setNotes] = useState([]);
  const [problem, setProblem] = useState(null);
  const [busy, setBusy] = useState(false);
  return (
    <form onSubmit={() => rpc('notes.add', { title: title }, { data: setNotes, error: setProblem, busy: setBusy })}>
      <label htmlFor="title">Judul</label>
      <input id="title" value={title} onInput={(e) => setTitle(e.target.value)} />
      <button type="submit" disabled={busy}>Simpan</button>
      {problem && <p role="alert">{problem.fields ? problem.fields.title : problem.message}</p>}
      <ul>{notes.map((note) => <li>{note}</li>)}</ul>
    </form>
  );
}

export default NewNote;
```

Argumen ketiga menamai setter state:

| Nama | Menerima |
|---|---|
| `data` | Jawaban fungsi |
| `error` | `{code, message, status, fields}`, atau `null` setelah berhasil. `fields` berisi pesan per field. |
| `busy` | `true` selama pemanggilan berjalan |

Tanpa `data`, jawaban berupa objek digabungkan ke state island: jawaban `{'title': ''}` mengisi state `title`.

`service('notes').add(args, {...})` adalah cara lain menulis `rpc('notes.add', args, {...})`.

[`cycle.action`](/docs/hooks#cycle-action) mencatat ketiganya sendiri, tanpa `useState` untuk masing-masing, dan mengabaikan klik kedua selama pemanggilan berjalan.

Satu handler memanggil `rpc` satu kali, dan tidak memanggil setter lain. Lihat [Handler](/docs/state-and-islands#handler).

## Akses

```dart
import 'package:lahg_server/lahg_server.dart';

final everyone = Access.public;
final members = Access.authenticated;
final editors = Access.anyRole({'editor', 'admin'});
final adults = Access.where(
  (context, principal) => (principal.claims['age'] as int? ?? 0) >= 18,
);
```

Pemanggil anonim mendapat `401 authentication_required`, pemanggil tanpa hak `403 permission_denied`. Siapa pemanggilnya ditentukan oleh [session](/docs/sessions-and-sign-in), atau oleh `authenticate(...)`.

Aturan ini memeriksa pemanggil, bukan datanya. Untuk satu data tertentu, periksa pemiliknya di handler:

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app, Map<int, String> owners) {
  app.serverFunction(
    'notes.remove',
    access: Access.authenticated,
    input: Field.object({'id': Field.integer()}),
    handler: (context, input) {
      final owner = owners[input['id']];
      context.ensure(owner == context.principal!.id, hide: true);
      return owners.remove(input['id']) != null;
    },
  );
}
```

Dengan `hide: true` jawabannya `404`, sehingga pemanggil tidak mengetahui bahwa data itu ada.

## Urutan pemeriksaan

| Langkah | Bila gagal |
|---|---|
| `Content-Type` harus `application/json` | `415` |
| Nama terdaftar | `404 unknown_action` |
| `access` | `401` atau `403` |
| `input` | `422 validation_error` |
| `handler` | Sesuai error yang dilempar |

Halaman hanya memuat nama fungsinya. Yang dapat dipanggil hanya nama yang terdaftar.

## Kesalahan

Lempar [`ApiException`](/docs/api-server#apiexception) untuk memberi tahu pemanggil apa yang terjadi. `message`-nya sampai ke browser. Error lain menjadi `500 internal_error` tanpa detail.

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.serverFunction(
    'coupon.use',
    access: Access.public,
    input: Field.object({'code': Field.string(min: 1, max: 20)}),
    handler: (context, input) {
      if (input['code'] != 'HEMAT') {
        throw ApiException(
          status: 409,
          code: 'coupon_unknown',
          message: 'Kode ini tidak berlaku',
        );
      }
      return {'discount': 10};
    },
  );
}
```

## Lewat HTTP

Klien lain memanggil fungsi yang sama dengan `POST`:

```console
curl -X POST http://127.0.0.1:8080/_lahg/rpc/greet \
  -H 'Content-Type: application/json' \
  -d '{"args": {"name": "Mira"}}'
```

```json
{"success": true, "data": "Halo Mira!"}
```

```json
{"success": false, "error": {"code": "validation_error", "message": "Some values are not valid", "details": {"fields": {"name": "is required"}}}}
```

Bila session terpasang, pemanggilan juga melewati [perlindungan CSRF](/docs/security#csrf). Alamat di bawah `/_lahg/` bersifat internal dan dapat berubah di versi minor. Untuk klien di luar halaman LAHG, buat API dengan [`app.api`](/docs/routing#group).

## Pengujian

```dart
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

void main() {
  test('menyapa menurut nama', () async {
    final server = await serveFiles(
      const {},
      routes: (app) => app.serverFunction(
        'greet',
        access: Access.public,
        input: Field.object({'name': Field.string(min: 1)}),
        handler: (context, input) => 'Halo ${input['name']}!',
      ),
    );
    final client = server.client();
    expect((await client.call('greet', {'name': 'Mira'})).data, 'Halo Mira!');
    expect((await client.call('greet', {'name': ''})).status, 422);
  });
}
```
