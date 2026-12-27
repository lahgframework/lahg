---
title: Cache
description: Menyimpan hasil yang mahal untuk sementara dengan lahg_cache, dan membuangnya saat datanya berubah.
section: Paket
---

`lahg_cache` mengingat hasil yang mahal dihitung, untuk waktu tertentu dan sampai Anda menyatakan datanya berubah. Paket ini dipakai di kode server. Untuk cache di browser dan proxy, lihat [`CachePolicy`](/docs/requests-and-results).

## Memakai cache

```dart
import 'package:lahg_cache/lahg_cache.dart';

final cache = Cache(MemoryCacheStore(), defaultTtl: const Duration(minutes: 5));

Future<Object?> topProducts(Future<List<Object?>> Function() load) =>
    cache.getOrLoad('products:top', load, tags: {'products'});

Future<void> productChanged() => cache.invalidateTag('products');
```

`getOrLoad` mengembalikan entri yang tersimpan, atau menjalankan `load` dan menyimpan hasilnya. Pemanggil yang meminta kunci yang sama pada saat bersamaan berbagi satu `load`.

| | |
|---|---|
| `getOrLoad(key, load, ttl:, tags:)` | Entri, atau hasil `load` |
| `get<T>(key)`, `set(key, value)`, `delete(key)` | Satu entri |
| `invalidateTag(tag)`, `invalidatePrefix(prefix)`, `clear()` | Beberapa entri |
| `close()` | Melepas tempat penyimpanannya |

## Di dalam aplikasi

```dart
import 'package:lahg_cache/lahg_cache.dart';
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.provide<Cache>(
    (app) => Cache(
      MemoryCacheStore(),
      onError: (error) => app.log.add(LogLevel.warning, '$error'),
    ),
    dispose: (cache) => cache.close(),
  );
  app.serverFunction(
    'products.top',
    access: Access.public,
    input: Field.nothing(),
    handler: (context, _) => context.read<Cache>().getOrLoad(
      'products:top',
      () async => ['Teh', 'Kopi'],
      ttl: const Duration(minutes: 10),
    ),
  );
}
```

## Yang perlu diketahui

- Nilainya berupa JSON: `null`, bilangan, teks, daftar, dan map. Untuk class, berikan `encode` dan `decode`.
- Cache tidak berbagi objek dengan Anda. Mengubah objek setelah disimpan tidak mengubah isi cache.
- Masukkan id pengguna ke dalam kunci untuk data milik satu orang.
- Yang sedang dimuat saat kunci atau tag-nya dibatalkan tidak disimpan. Ini berlaku di dalam satu proses.
- Bila tempat penyimpanannya gagal, `getOrLoad` tetap memuat nilainya dan memberi tahu `onError`. `get`, `set`, dan yang lain melempar `CacheException`.

## Tempat penyimpanan

`MemoryCacheStore` menyimpan entri di memori proses, sampai batas `maxEntries` dan `maxCharacters`. Entri yang paling lama tidak dipakai dibuang lebih dulu. Setiap proses memiliki cache sendiri, jadi yang dibatalkan di satu proses tetap ada di proses lain.

Paket ini tidak menyediakan adaptor untuk penyimpanan eksternal. Anda dapat menulisnya dengan mengimplementasikan [`CacheStore`](/docs/api-packages#cachestore), lalu mengujinya:

```dart
import 'package:lahg_cache/lahg_cache.dart';
import 'package:lahg_cache/store_check.dart';
import 'package:test/test.dart';

void main() {
  test('memenuhi kontrak', () => checkCacheStore(MemoryCacheStore()));
}
```
