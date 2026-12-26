/// Remembers what is expensive to work out.
///
/// ```dart
/// final cache = Cache(MemoryCacheStore());
///
/// final report = await cache.getOrLoad(
///   'report:$month',
///   () => reports.compute(month),
///   ttl: const Duration(minutes: 10),
///   tags: {'reports'},
/// );
///
/// await cache.invalidateTag('reports'); // after something changed
/// ```
///
/// A [Cache] is what applications use; a [CacheStore] is where entries live.
/// [MemoryCacheStore] keeps them in this process. A store shared by several
/// instances implements the same interface, and `checkCacheStore` from
/// `package:lahg_cache/store_check.dart` tells whether it does so correctly.
library;

export 'src/cache.dart';
export 'src/memory.dart';
export 'src/store.dart';
