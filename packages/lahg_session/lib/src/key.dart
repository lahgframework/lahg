import 'package:lahg_server/lahg_server.dart';

/// A value in the session, with its name and type in one place.
///
/// ```dart
/// const cart = SessionKey<List<Object?>>('cart');
///
/// await context.session.write(cart, ['apple']);
/// context.session.read(cart); // ['apple']
/// ```
///
/// Sessions hold what JSON can express. Anything else needs [encode] and
/// [decode].
final class SessionKey<T extends Object> {
  const SessionKey(this.name, {this.encode, this.decode});

  final String name;
  final Object? Function(T value)? encode;
  final T Function(Object json)? decode;

  // Here rather than in the extension, where [T] may be inferred wider.

  T? _read(Object? json) {
    if (json == null) return null;
    if (decode case final decode?) {
      try {
        return decode(json);
      } on Object {
        return null;
      }
    }
    return json is T ? json : null;
  }

  Object? _write(T? value) =>
      value == null || encode == null ? value : encode!(value);
}

/// Reads and writes a session through [SessionKey]s instead of names.
extension TypedSession on Session {
  /// The value of [key]; `null` when there is none, or when it is not what
  /// [key] says — an earlier version of the application may have written it.
  T? read<T extends Object>(SessionKey<T> key) => key._read(this[key.name]);

  /// Stores [value] under [key]; `null` removes it. Await it before
  /// answering, like every change of a session.
  Future<void> write<T extends Object>(SessionKey<T> key, T? value) =>
      set(key.name, key._write(value));

  /// The value of [key], which is removed: for a message shown once, on the
  /// page after a redirect.
  Future<T?> take<T extends Object>(SessionKey<T> key) async {
    if (this[key.name] == null) return null;
    final value = read(key);
    await write(key, null);
    return value;
  }
}
