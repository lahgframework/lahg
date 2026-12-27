---
title: Validasi
description: Memeriksa dan mengubah masukan dari JSON, formulir, dan query string dengan Field.
section: Paket
---

`Field` menyatakan masukan yang Anda terima. Server function, body, dan query memakainya untuk memeriksa nilai sebelum kode Anda melihatnya. Paketnya, `lahg_validation`, sudah diekspor oleh `lahg_server`.

## Memeriksa nilai

```dart
import 'package:lahg_server/lahg_server.dart';

final signUp = Field.object({
  'email': Field.email(),
  'password': Field.string(min: 8),
  'again': Field.string(),
}).refine(
  'again',
  (values) => values['again'] == values['password'] ? null : 'tidak sama',
);

void check(Object? input) {
  final result = signUp.validate(input);
  if (result.isValid) {
    print(result.value['email']);
  } else {
    print(result.errors); // {'email': 'must be an email address'}
  }
}
```

`parse` mengembalikan nilainya langsung, atau melempar `ValidationException`. Pesan kesalahan tidak pernah memuat nilai yang ditolak.

## Field

| | Menerima | Opsi |
|---|---|---|
| `Field.string` | Teks | `min`, `max`, `pattern`, `oneOf`, `trim` |
| `Field.integer`, `Field.number` | Bilangan | `min`, `max` |
| `Field.boolean` | `true`, `false` | |
| `Field.email` | Alamat surel, tanpa spasi di tepi | `max` |
| `Field.date` | `2026-01-31`, tanggal yang ada | `min`, `max` |
| `Field.list(item)` | Daftar | `min`, `max` |
| `Field.object({...})` | Tepat field ini | `ignoreUnknown` |
| `Field.record(value)` | Map dengan kunci bebas | `max` |
| `Field.anyOf([...])` | Yang pertama cocok | |
| `Field.nothing()` | Tidak ada masukan | |

Semua field wajib. `optional()` menjadikan nilai yang tidak ada `null`, dan `withDefault(x)` menjadikannya `x`. `map(convert)` mengubah nilai yang sudah sah.

Field yang tidak dikenal adalah kesalahan, jadi klien tidak dapat menyelipkan `isAdmin: true`. `ignoreUnknown: true` membuangnya tanpa kesalahan.

Masalah disebut menurut letaknya: `address.city`, `lines[2].count`.

## Masukan dari formulir dan query

Di sana semua nilai adalah teks. `validQuery` dan `validBody` untuk formulir menerima `'3'` sebagai bilangan dan `'on'` sebagai `true`:

```dart
import 'package:lahg_server/lahg_server.dart';

final search = Field.object({
  'q': Field.string(max: 80).withDefault(''),
  'page': Field.integer(min: 1).withDefault(1),
});

void routes(Lahg app) {
  app.get(
    '/api/search',
    handler: (request, params) {
      final query = request.context.validQuery(search);
      return JsonResult({'page': query['page']});
    },
  );
}
```

Bila Anda memanggil validator sendiri, mintalah hal yang sama: `search.parse(values, fromText: true)`.

## Pesan dalam bahasa sendiri

Pesan bawaan berbahasa Inggris. `withMessage` mengganti semua pesan sebuah field:

```dart
import 'package:lahg_server/lahg_server.dart';

final contact = Field.object({
  'email': Field.email().withMessage('Tulis alamat surel yang lengkap'),
  'text': Field.string(min: 1, max: 1000).withMessage('Tulis 1 sampai 1000 karakter'),
});
```

## Aturan sendiri

```dart
import 'package:lahg_server/lahg_server.dart';

Validator<String> slugField(Future<bool> Function(String) exists) =>
    Field.string(max: 40)
        .rule((text) => text.startsWith('-') ? 'tidak boleh diawali "-"' : null)
        .ruleAsync((text) async => await exists(text) ? 'sudah dipakai' : null);
```

Sebuah aturan mengembalikan apa yang salah, atau `null`. Aturan async berjalan setelah semua yang lain sah, sehingga formulir yang jelas salah tidak menjalankan query.

Validator dengan aturan async dipanggil dengan `validateAsync` atau `parseAsync`; `validate` dan `parse` melempar `StateError`. Server function dan `validBody` menunggunya sendiri.

## Memakai ulang skema

```dart
import 'package:lahg_server/lahg_server.dart';

final account = Field.object({
  'email': Field.email(),
  'password': Field.string(min: 8),
});
final profile = account.pick({'email'}).extend({'name': Field.string(max: 80)});
final change = profile.partial(); // setiap field boleh tidak ada
```

`extend` mempertahankan aturan dari `refine`. `pick`, `omit`, dan `partial` membuangnya, karena field-nya mungkin sudah tidak ada.

## Di server

| Tempat | Cara |
|---|---|
| Server function | `input:` |
| Body JSON atau formulir | `await context.validBody(schema)` |
| Query string | `context.validQuery(schema)` |

Masukan yang salah dijawab `422 validation_error` dengan pesan per field. Handler tidak dijalankan.

## Atribut HTML

`constraints` memberikan atribut HTML yang berarti sama, misalnya `required`, `maxlength`, dan `type`. Atribut itu membantu pengunjung. Yang menentukan tetap pemeriksaan di server.

Semua anggota ada di [API lahg_validation](/docs/api-packages#lahg-validation).
