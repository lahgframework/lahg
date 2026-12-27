---
title: Request dan result
description: Membaca body, query, dan cookie dari sebuah request, lalu menjawabnya dengan HTML, JSON, berkas, atau pengalihan.
section: Server
---

Handler menerima `HttpRequest` dari `dart:io` yang ditambah method pembantu, dan mengembalikan sebuah result. Daftar lengkapnya ada di [API server](/docs/api-server#request).

## Handler

```dart
import 'package:lahg_server/lahg_server.dart';

final newNote = Field.object({
  'title': Field.string(min: 1, max: 80, trim: true),
});

void routes(Lahg app) {
  app.api('/api', (api) {
    api.post('/notes', handler: (request, params) async {
      final input = await request.context.validBody(newNote);
      return JsonResult({'title': input['title']}, status: 201);
    });
  });
}
```

`validBody` membaca JSON atau formulir, memeriksanya, dan menjawab `422` bila ada yang salah. Aturan pemeriksaannya ada di [Validasi](/docs/validation).

## Membaca body

| Method | Hasil |
|---|---|
| `await request.json()` | Nilai JSON; `null` bila kosong |
| `await request.form()` | `Map<String, String>` dari formulir |
| `await request.text()` | Teks |
| `await request.bytes()` | Data biner |
| `await request.body()` | Salah satu di atas, menurut `Content-Type` |

Body dibaca satu kali lalu disimpan, jadi middleware dan handler boleh sama-sama membacanya. Masalah dijawab dengan status yang sesuai, misalnya `400 invalid_json` atau `415 unsupported_media_type`.

### Batas ukuran

Batas bawaan adalah 1 MiB; selebihnya dijawab `413 payload_too_large`. Ubah batasnya:

- untuk seluruh server dengan `LahgServer(maxBodyBytes: ...)`;
- untuk satu pemanggilan dengan `request.json(maxBytes: ...)`;
- untuk satu route dengan middleware yang mengisi `request.maxBodyBytes`.

Body yang terlalu besar untuk memori dibaca dengan `readStream`:

```dart
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.put('/uploads/current', handler: (request, params) async {
    final file = File('data/upload.bin').openWrite();
    await file.addStream(request.readStream(maxBytes: 200 * 1024 * 1024));
    await file.close();
    return const EmptyResult();
  });
}
```

Setelah `readStream`, method lain tidak dapat membaca body itu lagi.

> Body multipart tidak diurai. Formulir unggah berkas biasa karena itu tidak didukung.

## Query dan parameter

`request.query['page']` membaca query string; nilai terakhir menang bila kuncinya berulang, dan `request.queryAll` memberi semuanya. Semua nilainya teks. Dengan validator, nilai itu diperiksa dan diubah sekaligus:

```dart
import 'package:lahg_server/lahg_server.dart';

final paging = Field.object({
  'page': Field.integer(min: 1).withDefault(1),
}, ignoreUnknown: true);

void routes(Lahg app) {
  app.get('/api/orders/:id', handler: (request, params) {
    final context = request.context;
    final id = context.validParams(Field.object({'id': Field.integer()}))['id'];
    final page = context.validQuery(paging)['page'];
    return JsonResult({'id': id, 'page': page});
  });
}
```

`validQuery` menjawab `422`. `validParams` menjawab `404`, karena alamat seperti itu memang tidak ada.

## Menjawab

| Result | Untuk |
|---|---|
| `HtmlResult(html)` | HTML yang sudah jadi |
| `TextResult(text)` | Teks; `mime:` untuk jenis lain, misalnya CSV |
| `JsonResult(value)` | JSON |
| `BytesResult(bytes)` | Data biner |
| `StreamResult(stream)` | Data yang dibuat sedikit demi sedikit |
| `EmptyResult()` | `204` tanpa isi |
| `RedirectResult(location)` | Pengalihan |

Semuanya menerima `status:`, dan semuanya kecuali `RedirectResult` menerima `headers:`. Handler yang menulis sendiri ke `request.response` mengembalikan `null`; jawaban seperti itu tidak dikompresi.

### Setelah formulir

Jawab formulir dengan `303` ke sebuah halaman, agar memuat ulang halaman tidak mengirimnya dua kali:

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.post('/todos', handler: (request, params) async {
    final fields = await request.form();
    final title = (fields['title'] ?? '').trim();
    if (title.isEmpty) return const RedirectResult('/?problem=title', status: 303);
    app.log.add(LogLevel.info, 'tugas baru');
    return const RedirectResult('/', status: 303);
  });
}
```

### PUT dan DELETE dari formulir

Formulir HTML hanya mengirim `GET` dan `POST`. Dengan `LahgServer(methodOverride: true)`, field `_method` menentukan method yang dipakai routing:

```lah
function RemoveForm({ id }) {
  return (
    <form method="post" action={'/todos/' + id}>
      <input type="hidden" name="_method" value="delete" />
      <button type="submit">Hapus</button>
    </form>
  );
}

export default RemoveForm;
```

`request.effectiveMethod` kemudian bernilai `DELETE`, sedangkan `request.method` tetap `POST`.

## Konteks

`request.context` adalah satu objek yang dipakai bersama selama request berjalan: pemanggil (`principal`), session, layanan (`read<T>()`), dan map `state` untuk nilai Anda sendiri. Lihat [`LahgContext`](/docs/api-server#lahgcontext).

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.get('/greeting', handler: (request, params) {
    final context = request.context;
    context.setCookie('seen', '1', maxAge: const Duration(days: 30));
    context.onDone(() => app.log.add(LogLevel.debug, 'selesai ${context.id}'));
    return TextResult('Halo ${context.principal?.id ?? 'tamu'}');
  });
}
```

Cookie bersifat `HttpOnly`, `Secure`, dan `SameSite=Lax` kecuali Anda mengubahnya.

## Kesalahan

Lempar `ApiException` untuk menjawab dengan status dan kode tertentu, atau `NotFoundException` untuk menampilkan halaman 404. Kesalahan lain dijawab `500` tanpa detail; detailnya ada di log bersama `X-Request-Id`. Tabel lengkapnya ada di [Error](/docs/api-server#error).
