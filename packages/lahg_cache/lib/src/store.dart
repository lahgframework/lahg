import 'package:lahg_core/lahg_core.dart';

/// What a store keeps under one key.
final class CacheEntry {
  const CacheEntry(this.value, {this.expiresAt, this.tags = const {}});

  /// JSON.
  final String value;

  /// When it stops being valid; `null` for never.
  final DateTime? expiresAt;

  /// Names under which it can be invalidated together with others.
  final Set<String> tags;

  bool isExpired(DateTime now) => expiresAt != null && !expiresAt!.isAfter(now);
}

/// Where a cache keeps its entries.
///
/// Implement it for a store of your own, such as Redis or Memcached. Any
/// method may throw; the cache turns that into a [CacheException].
abstract interface class CacheStore {
  /// The entry under [key]; `null` when there is none, or it has expired.
  Future<CacheEntry?> read(String key);

  /// Puts [entry] under [key], in place of what was there.
  Future<void> write(String key, CacheEntry entry);

  Future<void> delete(String key);

  /// Deletes every entry with the tag [tag].
  Future<void> deleteTagged(String tag);

  /// Deletes every entry whose key starts with [prefix].
  Future<void> deletePrefix(String prefix);

  Future<void> clear();

  /// Releases connections and memory.
  Future<void> close();
}

/// The store failed, or an entry is not what was asked for.
///
/// The message names the key and what was tried, never the value.
class CacheException extends FrameworkException {
  const CacheException(super.message, {super.cause, super.stackTrace})
    : super(code: 'LAHG_CACHE1001');
}
