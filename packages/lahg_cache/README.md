# lahg_cache

Remembers what is expensive to work out: for a time, and until somebody says it
changed. Optional and independent of the rest of LAHG; nothing in the framework
uses it by itself. (Pages have their own `CachePolicy`, see `lahg_server`.)

```dart
import 'package:lahg_cache/lahg_cache.dart';

final cache = Cache(MemoryCacheStore(), defaultTtl: const Duration(minutes: 5));

final top = await cache.getOrLoad(
  'products:top',
  () => products.top(10),
  tags: {'products'},
);

await cache.invalidateTag('products');
```

| | |
|---|---|
| `getOrLoad(key, load, ttl:, tags:)` | the entry, or what `load` returns |
| `get<T>(key)`, `set(key, value)`, `delete(key)` | one entry |
| `invalidateTag(tag)`, `invalidatePrefix(prefix)`, `clear()` | several |
| `close()` | releases the store |

- Values are JSON: `null`, numbers, texts, lists, maps. For classes pass `encode`
  and `decode`. The cache never shares an object with you, so changing one later
  does not change the other.
- Callers that ask for a missing key at the same time share one `load`.
- What was being loaded while its key or tag was invalidated is not remembered.
  This holds within one instance of the application.
- `getOrLoad` survives a store that fails: it loads the value and tells `onError`
  (or prints). `get`, `set` and the others throw a `CacheException`. Messages name
  keys, never values.
- Put the user's id into the key of whatever belongs to one user.

## In an application

```dart
LahgServer(
  root: 'app',
  routes: (lahg) => lahg
    ..provide<Cache>(
      (app) => Cache(
        MemoryCacheStore(),
        onError: (error) => app.log.add(LogLevel.warning, '$error'),
      ),
      dispose: (cache) => cache.close(),
    )
    ..serverFunction(
      'products.top',
      access: Access.public,
      input: Field.nothing(),
      handler: (context, _) => context.read<Cache>().getOrLoad('products:top', ...),
    ),
);
```

## Stores

`MemoryCacheStore` keeps up to `maxEntries` entries and `maxCharacters`
characters in the process; those unused for the longest time go first. Every
instance of the application has its own.

Anything else implements the seven methods of `CacheStore`. This package contains
no adapter for an external store. To test one:

```dart
import 'package:lahg_cache/store_check.dart';

test('keeps the contract', () => checkCacheStore(MyStore()));
```

Run `dart run example/reports.dart`.
