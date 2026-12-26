import 'dart:async';

import 'package:lahg_cache/lahg_cache.dart';
import 'package:lahg_cache/store_check.dart';
import 'package:test/test.dart';

/// Fails when told to.
class _Flaky extends MemoryCacheStore {
  bool reading = false, writing = false;

  @override
  Future<CacheEntry?> read(String key) async =>
      reading ? throw StateError('connection lost') : super.read(key);

  @override
  Future<void> write(String key, CacheEntry entry) async =>
      writing ? throw StateError('connection lost') : super.write(key, entry);
}

void main() {
  var now = DateTime(2026);
  late Cache cache;

  setUp(() {
    now = DateTime(2026);
    cache = Cache(MemoryCacheStore(clock: () => now), clock: () => now);
  });

  test('the memory store keeps its promises', () async {
    await checkCacheStore(MemoryCacheStore());
  });

  test('a store that does not is found out', () async {
    await expectLater(
      checkCacheStore(MemoryCacheStore(maxEntries: 1)),
      throwsStateError,
    );
  });

  test('set, get, delete', () async {
    expect(await cache.get<int>('a'), isNull);
    await cache.set('a', {'n': 1});
    expect(await cache.get<Map<String, Object?>>('a'), {'n': 1});
    await cache.delete('a');
    expect(await cache.get<Object>('a'), isNull);
    await cache.set('price', 2.0);
    expect(await cache.get<double>('price'), 2.0);
  });

  test('later changes to a value do not reach the cache', () async {
    final list = [1];
    await cache.set('a', list);
    list.add(2);
    final read = (await cache.get<List<Object?>>('a'))!..add(3);
    expect(read, [1, 3]);
    expect(await cache.get<List<Object?>>('a'), [1]);
  });

  test('entries expire', () async {
    await cache.set('default', 1);
    await cache.set('short', 1, ttl: const Duration(seconds: 10));
    now = now.add(const Duration(seconds: 10));
    expect(await cache.get<int>('short'), isNull);
    expect(await cache.get<int>('default'), 1);
    now = now.add(const Duration(minutes: 5));
    expect(await cache.get<int>('default'), isNull);
    expect((cache.store as MemoryCacheStore).length, 0);
    expect(() => cache.set('a', 1, ttl: Duration.zero), throwsArgumentError);
  });

  test('without a time to live they stay', () async {
    final forever = Cache(cache.store, defaultTtl: null, clock: () => now);
    await forever.set('a', 1);
    now = now.add(const Duration(days: 9999));
    expect(await forever.get<int>('a'), 1);
  });

  test('invalidates by tag and by prefix', () async {
    await cache.set('user:1', 1, tags: {'users'});
    await cache.set('user:2', 2, tags: {'users', 'admins'});
    await cache.set('post:1', 3);
    await cache.invalidateTag('admins');
    expect(await cache.get<int>('user:2'), isNull);
    expect(await cache.get<int>('user:1'), 1);
    await cache.invalidatePrefix('post:');
    expect(await cache.get<int>('post:1'), isNull);
    await cache.clear();
    expect(await cache.get<int>('user:1'), isNull);
  });

  test('says what does not fit, without the value', () async {
    await cache.set('a', 'secret');
    await expectLater(
      cache.get<int>('a'),
      throwsA(
        isA<CacheException>().having(
          (e) => '$e',
          'text',
          allOf(contains('"a"'), contains('int'), isNot(contains('secret'))),
        ),
      ),
    );
    expect(() => cache.set('a', DateTime(2026)), throwsArgumentError);
    expect(() => cache.set('', 1), throwsArgumentError);
  });

  group('getOrLoad', () {
    var loads = 0;
    setUp(() => loads = 0);

    test('loads once', () async {
      Future<int> get() => cache.getOrLoad('a', () => ++loads);
      expect([await get(), await get()], [1, 1]);
      await cache.delete('a');
      expect(await get(), 2);
    });

    test('remembers null', () async {
      Future<String?> get() => cache.getOrLoad<String?>('a', () {
        loads++;
        return null;
      });
      expect([await get(), await get(), loads], [null, null, 1]);
    });

    test('converts', () async {
      Future<DateTime> get() => cache.getOrLoad(
        'a',
        () {
          loads++;
          return DateTime.utc(2026);
        },
        encode: (value) => value.toIso8601String(),
        decode: (json) => DateTime.parse(json! as String),
      );
      expect([await get(), await get()], List.filled(2, DateTime.utc(2026)));
      expect(loads, 1);
      expect(
        await cache.get('a', decode: (json) => DateTime.parse('$json')),
        DateTime.utc(2026),
      );
    });

    test('is shared by those who ask at the same time', () async {
      final gate = Completer<int>();
      final all = [
        for (var i = 0; i < 5; i++)
          cache.getOrLoad('a', () {
            loads++;
            return gate.future;
          }),
      ];
      gate.complete(7);
      expect(await Future.wait(all), List.filled(5, 7));
      expect(loads, 1);
    });

    test('remembers no failure', () async {
      final both = [
        for (var i = 0; i < 2; i++)
          cache.getOrLoad<int>('a', () async => throw const FormatException()),
      ];
      for (final each in both) {
        await expectLater(each, throwsFormatException);
      }
      expect(await cache.getOrLoad('a', () => 1), 1);
    });

    for (final (name, invalidate) in [
      ('its key was deleted', (Cache c) => c.delete('user:1')),
      ('its tag was invalidated', (Cache c) => c.invalidateTag('users')),
      ('its prefix was invalidated', (Cache c) => c.invalidatePrefix('user:')),
      ('everything was cleared', (Cache c) => c.clear()),
    ]) {
      test('does not remember what is from before $name', () async {
        final gate = Completer<String>();
        final early = cache.getOrLoad(
          'user:1',
          () => gate.future,
          tags: {'users'},
        );
        await pumpEventQueue();
        await invalidate(cache);
        // Somebody asking now must not get the old one either.
        expect(await cache.getOrLoad('user:1', () => 'new'), 'new');
        gate.complete('old');
        expect(await early, 'old');
        expect(await cache.get<String>('user:1'), 'new');
      });
    }

    test('works around a store that fails, and tells', () async {
      final store = _Flaky()..reading = true;
      final errors = <CacheException>[];
      final flaky = Cache(store, onError: errors.add);
      expect(await flaky.getOrLoad('a', () => 1), 1);
      store
        ..reading = false
        ..writing = true;
      await flaky.delete('a');
      expect(await flaky.getOrLoad('a', () => 2), 2);
      expect(errors.map((e) => e.message), [
        'reading "a" failed',
        'writing "a" failed',
      ]);
      expect(errors.first.cause, isStateError);
      store.reading = true;
      await expectLater(flaky.get<int>('a'), throwsA(isA<CacheException>()));
      await expectLater(flaky.set('a', 1), throwsA(isA<CacheException>()));
    });

    test('an entry of another shape is loaded again', () async {
      final errors = <CacheException>[];
      final own = Cache(cache.store, onError: errors.add, clock: () => now);
      await own.set('a', 'text');
      expect(await own.getOrLoad<int>('a', () => 5), 5);
      expect(await own.get<int>('a'), 5);
      expect(errors, hasLength(1));
    });
  });

  test('the memory store forgets what was not used for long', () async {
    final store = MemoryCacheStore(maxEntries: 2);
    await store.write('a', const CacheEntry('1', tags: {'t'}));
    await store.write('b', const CacheEntry('2'));
    await store.read('a');
    await store.write('c', const CacheEntry('3'));
    expect(await store.read('b'), isNull);
    expect((await store.read('a'))!.value, '1');

    final small = MemoryCacheStore(maxCharacters: 10);
    await small.write('a', const CacheEntry('12345'));
    await small.write('b', const CacheEntry('12345'));
    expect((small.length, small.characters), (1, 6));
    await small.write('b', const CacheEntry('123456789012'));
    expect((small.length, small.characters), (0, 0));
  });
}
