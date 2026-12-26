import 'dart:async';
import 'dart:convert';

import 'store.dart';

/// Remembers values, anything JSON can express, under keys.
///
/// Keys are up to you, but build them from checked parts: whoever chooses the
/// whole key chooses which entry is read. Whatever belongs to one user needs
/// that user's id in its key.
class Cache {
  Cache(
    this.store, {
    this.defaultTtl = const Duration(minutes: 5),
    this.onError,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now {
    _checkTtl(defaultTtl);
  }

  final CacheStore store;

  /// How long entries stay valid unless told otherwise; `null` for ever.
  final Duration? defaultTtl;

  /// Receives failures of the store that [getOrLoad] works around. Without
  /// it they are printed.
  final void Function(CacheException error)? onError;

  final DateTime Function() _now;

  final Map<String, _Load> _loads = {};

  /// The value under [key], or `null`.
  ///
  /// [decode] turns the JSON value into a [T]; without it the value must be
  /// one already. Lists and maps come back as `List<dynamic>` and
  /// `Map<String, dynamic>`.
  ///
  /// Throws a [CacheException] when the store fails or the value does not fit.
  Future<T?> get<T extends Object>(
    String key, {
    T Function(Object json)? decode,
  }) async {
    final entry = await _guard('reading "$key"', () => store.read(key));
    if (entry == null) return null;
    return _decode<T?>(
      key,
      entry,
      decode == null ? null : (json) => json == null ? null : decode(json),
    );
  }

  /// Puts [value] under [key] for [ttl], [defaultTtl] if not given.
  ///
  /// Throws an [ArgumentError] when JSON cannot express [value], and a
  /// [CacheException] when the store fails.
  Future<void> set(
    String key,
    Object? value, {
    Duration? ttl,
    Set<String> tags = const {},
  }) {
    final entry = _entry(key, value, ttl, tags);
    _forget((other, _) => other == key);
    return _guard('writing "$key"', () => store.write(key, entry));
  }

  /// The value under [key]; when there is none, what [load] returns, which is
  /// remembered.
  ///
  /// * Callers asking for the same key at the same time share one [load].
  /// * When [load] throws, nothing is remembered and every one of them gets
  ///   the error.
  /// * A value loaded while its key or tag was invalidated is returned, but
  ///   not remembered: it may be from before the change.
  /// * A cache that fails is no reason to fail: the value is loaded, and
  ///   [onError] is told.
  ///
  /// `null` is a value like any other. A [T] that is not JSON itself needs
  /// [encode] and [decode].
  Future<T> getOrLoad<T>(
    String key,
    FutureOr<T> Function() load, {
    Duration? ttl,
    Set<String> tags = const {},
    Object? Function(T value)? encode,
    T Function(Object? json)? decode,
  }) async {
    _checkTtl(ttl);
    final running = _loads[key];
    if (running != null) return await running.result as T;
    final current = _loads[key] = _Load(tags);
    // Also when nobody else waits for it.
    current.result.ignore();
    try {
      final value = await _load(key, current, load, ttl, tags, encode, decode);
      current.done.complete(value);
      return value;
    } catch (error, stackTrace) {
      current.done.completeError(error, stackTrace);
      rethrow;
    } finally {
      if (identical(_loads[key], current)) _loads.remove(key);
    }
  }

  Future<T> _load<T>(
    String key,
    _Load current,
    FutureOr<T> Function() load,
    Duration? ttl,
    Set<String> tags,
    Object? Function(T value)? encode,
    T Function(Object? json)? decode,
  ) async {
    try {
      final entry = await _guard('reading "$key"', () => store.read(key));
      if (entry != null) return _decode<T>(key, entry, decode);
    } on CacheException catch (error) {
      _report(error);
    }
    final value = await load();
    if (current.isStale) return value;
    // Not a failure of the cache: it would never work.
    final entry = _entry(
      key,
      encode == null ? value : encode(value),
      ttl,
      tags,
    );
    try {
      await _guard('writing "$key"', () => store.write(key, entry));
      // Invalidated while it was written, so possibly before it was there.
      if (current.isStale) {
        await _guard('deleting "$key"', () => store.delete(key));
      }
    } on CacheException catch (error) {
      _report(error);
    }
    return value;
  }

  Future<void> delete(String key) {
    _forget((other, _) => other == key);
    return _guard('deleting "$key"', () => store.delete(key));
  }

  /// Deletes every entry with the tag [tag].
  Future<void> invalidateTag(String tag) {
    _forget((_, load) => load.tags.contains(tag));
    return _guard('invalidating the tag "$tag"', () => store.deleteTagged(tag));
  }

  /// Deletes every entry whose key starts with [prefix].
  Future<void> invalidatePrefix(String prefix) {
    _forget((key, _) => key.startsWith(prefix));
    return _guard('invalidating "$prefix…"', () => store.deletePrefix(prefix));
  }

  Future<void> clear() {
    _forget((_, _) => true);
    return _guard('clearing', store.clear);
  }

  /// Closes the store.
  Future<void> close() => _guard('closing', store.close);

  void _forget(bool Function(String key, _Load load) test) =>
      _loads.removeWhere((key, load) {
        if (!test(key, load)) return false;
        return load.isStale = true;
      });

  CacheEntry _entry(
    String key,
    Object? value,
    Duration? ttl,
    Set<String> tags,
  ) {
    if (key.isEmpty) throw ArgumentError.value(key, 'key', 'must not be empty');
    _checkTtl(ttl);
    final String json;
    try {
      json = jsonEncode(value);
    } on JsonUnsupportedObjectError catch (error) {
      // Neither the value nor the error's text, which repeats it.
      throw ArgumentError(
        'the value for "$key" holds a ${error.unsupportedObject.runtimeType}, '
        'which JSON cannot express',
      );
    }
    final lifetime = ttl ?? defaultTtl;
    return CacheEntry(
      json,
      expiresAt: lifetime == null ? null : _now().add(lifetime),
      tags: Set.unmodifiable(tags),
    );
  }

  static T _decode<T>(
    String key,
    CacheEntry entry,
    T Function(Object? json)? decode,
  ) {
    try {
      final json = jsonDecode(entry.value);
      if (decode != null) return decode(json);
      if (json is T) return json;
      // JSON has one kind of number only.
      if (json is int && 1.0 is T) return json.toDouble() as T;
      throw CacheException(
        'the entry "$key" is a ${json.runtimeType}, not a $T: '
        'pass decode to convert it',
      );
    } on CacheException {
      rethrow;
    } catch (error, stackTrace) {
      throw CacheException(
        'the entry "$key" cannot be read as a $T',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  static Future<R> _guard<R>(String what, Future<R> Function() work) async {
    try {
      return await work();
    } on CacheException {
      rethrow;
    } catch (error, stackTrace) {
      throw CacheException(
        '$what failed',
        cause: error,
        stackTrace: stackTrace,
      );
    }
  }

  void _report(CacheException error) {
    if (onError case final onError?) {
      onError(error);
    } else {
      print('lahg_cache: $error');
    }
  }

  static void _checkTtl(Duration? ttl) {
    if (ttl != null && ttl <= Duration.zero) {
      throw ArgumentError.value(ttl, 'ttl', 'must be positive');
    }
  }
}

/// A value on its way.
class _Load {
  _Load(this.tags);

  final Set<String> tags;
  final Completer<Object?> done = Completer();
  bool isStale = false;

  Future<Object?> get result => done.future;
}
