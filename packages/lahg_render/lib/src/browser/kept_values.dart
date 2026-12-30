/// Shared state that outlives the page: `{ share: 'name', keep: true }`.
library;

import 'dart:convert';
import 'dart:js_interop';

import 'package:web/web.dart';

import '../json_equality.dart';
import 'visitor.dart';

/// Values that the pages of a site have in common, each under a name, for as
/// long as the tab is open.
///
/// They are in `sessionStorage` as JSON. A value that is the first one again
/// is not stored: the next page may have another first value, such as the title
/// that was just saved.
///
/// Storage can be full or forbidden. Then a value lives as long as its page.
///
/// What somebody wrote who was signed in goes when they sign out.
class KeptValues {
  final Map<String, _Kept> _kept = {};

  /// The names that this page keeps.
  Iterable<String> get names => _kept.keys;

  bool knows(String name) => _kept.containsKey(name);

  /// Keeps [name] from now on; [first] is what it is without anything stored.
  ///
  /// When that is what is stored, the server has it by now. It would hide what
  /// the server says later, so it is not stored any longer.
  void start(String name, Object? first) {
    _kept[name] = _Kept(first);
    claimKept();
    final stored = read(name);
    try {
      final storage = window.sessionStorage;
      if (stored != null && jsonEquals(stored.value, first)) {
        final source = storage.getItem('$keptPrefix$name')!;
        storage.removeItem('$keptPrefix$name');
        storage.setItem('$savedPrefix$name', source);
      } else if (_read(savedPrefix, name) case (:final value)?
          when !jsonEquals(value, first)) {
        // This page is newer.
        storage.removeItem('$savedPrefix$name');
      }
    } catch (_) {
      // Then nothing is stored that could be in the way.
    }
  }

  /// What is stored for [name], or `null` when there is nothing that fits.
  ({Object? value})? read(String name) => _read(keptPrefix, name);

  ({Object? value})? _read(String prefix, String name) {
    final kept = _kept[name];
    if (kept == null) return null;
    try {
      final source = window.sessionStorage.getItem('$prefix$name');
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
    return read(name) ?? _read(savedPrefix, name) ?? (value: kept.first);
  }

  /// Stores [value], if [name] is kept.
  void save(String name, Object? value) {
    final kept = _kept[name];
    if (kept == null) return;
    final key = '$keptPrefix$name';
    try {
      final source = jsonEncode(value);
      window.sessionStorage.removeItem('$savedPrefix$name');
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

  /// Lets go of what only this page knows: it was somebody else's.
  void forgetUnsaved() {
    for (final kept in _kept.values) {
      kept.isUnsaved = false;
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
