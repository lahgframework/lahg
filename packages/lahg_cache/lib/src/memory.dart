import 'store.dart';

/// Keeps entries in this process, up to a limit; beyond it, those not used
/// for the longest time go first.
///
/// Each instance of an application has its own, and invalidating reaches only
/// that one. With several instances, keep times to live short or use a
/// shared store.
class MemoryCacheStore implements CacheStore {
  MemoryCacheStore({
    this.maxEntries = 10000,
    this.maxCharacters = 32 * 1024 * 1024,
    DateTime Function()? clock,
  }) : _now = clock ?? DateTime.now {
    RangeError.checkNotNegative(maxCharacters, 'maxCharacters');
    if (maxEntries < 1) throw RangeError.range(maxEntries, 1, null);
  }

  final int maxEntries;

  /// Limit for keys and values together. An entry that alone is larger is not
  /// kept.
  final int maxCharacters;

  final DateTime Function() _now;

  /// Least recently used first.
  final Map<String, CacheEntry> _entries = {};
  final Map<String, Set<String>> _keysByTag = {};
  int _characters = 0;

  /// Entries kept, including those that expired and were not asked for since.
  int get length => _entries.length;

  /// Characters of all keys and values.
  int get characters => _characters;

  @override
  Future<CacheEntry?> read(String key) async {
    final entry = _entries.remove(key);
    if (entry == null) return null;
    _entries[key] = entry; // now the most recently used
    if (!entry.isExpired(_now())) return entry;
    _remove(key);
    return null;
  }

  @override
  Future<void> write(String key, CacheEntry entry) async {
    _remove(key);
    final size = key.length + entry.value.length;
    if (size > maxCharacters) return;
    _entries[key] = entry;
    _characters += size;
    for (final tag in entry.tags) {
      (_keysByTag[tag] ??= {}).add(key);
    }
    while (_entries.length > maxEntries || _characters > maxCharacters) {
      _remove(_entries.keys.first);
    }
  }

  @override
  Future<void> delete(String key) async => _remove(key);

  @override
  Future<void> deleteTagged(String tag) async =>
      [...?_keysByTag[tag]].forEach(_remove);

  @override
  Future<void> deletePrefix(String prefix) async => [
    for (final key in _entries.keys)
      if (key.startsWith(prefix)) key,
  ].forEach(_remove);

  @override
  Future<void> clear() async {
    _entries.clear();
    _keysByTag.clear();
    _characters = 0;
  }

  @override
  Future<void> close() => clear();

  void _remove(String key) {
    final entry = _entries.remove(key);
    if (entry == null) return;
    _characters -= key.length + entry.value.length;
    for (final tag in entry.tags) {
      final keys = _keysByTag[tag]!..remove(key);
      if (keys.isEmpty) _keysByTag.remove(tag);
    }
  }
}
