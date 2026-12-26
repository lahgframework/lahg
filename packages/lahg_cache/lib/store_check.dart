/// For authors of a [CacheStore].
library;

import 'src/store.dart';

/// Tries everything the interface of [CacheStore] promises on [store], which
/// is empty and may be cleared. Throws a [StateError] that names the first
/// promise that is not kept.
///
/// ```dart
/// test('keeps the contract', () => checkCacheStore(RedisCacheStore(...)));
/// ```
///
/// Takes about a second: it waits for an entry to expire.
Future<void> checkCacheStore(CacheStore store) async {
  Future<void> expect(String promise, String key, String? value) async {
    final found = (await store.read(key))?.value;
    if (found != value) {
      throw StateError('$promise: "$key" holds $found instead of $value');
    }
  }

  await expect('starts empty', 'a', null);
  await store.write('a', const CacheEntry('1', tags: {'x', 'y'}));
  await expect('returns what was written', 'a', '1');
  await store.write('a', const CacheEntry('"ä"', tags: {'y'}));
  await expect('replaces an entry', 'a', '"ä"');
  await store.deleteTagged('x');
  await expect('forgets the tags of a replaced entry', 'a', '"ä"');
  await store.write('ab', const CacheEntry('2', tags: {'y'}));
  await store.write('b', const CacheEntry('3'));
  await store.deleteTagged('y');
  await expect('deletes by tag', 'a', null);
  await expect('deletes every tagged entry', 'ab', null);
  await expect('keeps entries without the tag', 'b', '3');

  await store.write('p:1', const CacheEntry('1'));
  await store.write('p*2', const CacheEntry('2'));
  await store.deletePrefix('p*');
  await expect('takes a prefix literally', 'p:1', '1');
  await expect('deletes by prefix', 'p*2', null);

  await store.delete('b');
  await store.delete('b');
  await expect('deletes, also what is gone', 'b', null);

  final now = DateTime.now();
  await store.write(
    'old',
    CacheEntry('1', expiresAt: now.subtract(const Duration(seconds: 1))),
  );
  await expect('ignores expired entries', 'old', null);
  await store.write(
    'soon',
    CacheEntry('1', expiresAt: now.add(const Duration(seconds: 1))),
  );
  await expect('returns entries that did not expire', 'soon', '1');
  await Future<void>.delayed(const Duration(milliseconds: 1100));
  await expect('lets entries expire', 'soon', null);

  await store.clear();
  await expect('clears', 'p:1', null);
}
