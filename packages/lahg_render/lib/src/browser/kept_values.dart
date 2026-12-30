/// Shared state that outlives the page: `{ share: 'name', keep: true }`.
library;

import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart';

/// Values that the pages of a site have in common, each under a name, for as
/// long as the tab is open.
///
/// They are in `sessionStorage` as JSON. A value that is the first one again
/// is not stored: the next page may have another first value, such as the title
/// that was just saved.
///
/// Storage can be full or forbidden. Then a value lives as long as its page.
class KeptValues {
  static const String _prefix = 'lahg:keep:';

  final Map<String, _Kept> _kept = {};

  /// The names that this page keeps.
  Iterable<String> get names => _kept.keys;

  bool knows(String name) => _kept.containsKey(name);

  /// Keeps [name] from now on; [first] is what it is without anything stored.
  void start(String name, Object? first) => _kept[name] = _Kept(first);

  /// What is stored for [name], or `null` when there is nothing that fits.
  ({Object? value})? read(String name) {
    final kept = _kept[name];
    if (kept == null) return null;
    try {
      final source = window.sessionStorage.getItem('$_prefix$name');
      if (source == null) return null;
      final value = jsonDecode(source);
      // An earlier version of the site may have stored something else.
      return _isLike(value, kept.first) ? (value: value) : null;
    } catch (_) {
      return null;
    }
  }

  /// What [name] is now for all pages, or `null` when only this one knows.
  ({Object? value})? current(String name) {
    final kept = _kept[name];
    if (kept == null || kept.isUnsaved) return null;
    return read(name) ?? (value: kept.first);
  }

  /// Stores [value], if [name] is kept.
  void save(String name, Object? value) {
    final kept = _kept[name];
    if (kept == null) return;
    final key = '$_prefix$name';
    try {
      final source = jsonEncode(value);
      if (source == jsonEncode(kept.first)) {
        window.sessionStorage.removeItem(key);
      } else {
        window.sessionStorage.setItem(key, source);
      }
      kept.isUnsaved = false;
    } catch (error) {
      if (!kept.isUnsaved) {
        console.warn('lahg: state "$name" could not be kept: $error'.toJS);
      }
      kept.isUnsaved = true;
      try {
        // Rather nothing than something old.
        window.sessionStorage.removeItem(key);
      } catch (_) {}
    }
  }

  /// Forgets what this page keeps. What is stored stays.
  void clear() => _kept.clear();

  static bool _isLike(Object? value, Object? first) =>
      switch (first) {
        null => true,
        num() => value is num,
        String() => value is String,
        bool() => value is bool,
        List() => value is List,
        Map() => value is Map,
        _ => false,
      } ||
      value == null;
}

class _Kept {
  _Kept(this.first);

  final Object? first;

  /// Whether storing the last value failed.
  bool isUnsaved = false;
}
