/// A value that must never leave the server: a key, a password hash, a
/// connection string.
///
/// ```dart
/// final apiKey = ServerOnly(Platform.environment['API_KEY']!);
/// client.authenticate(apiKey.value);
/// ```
///
/// Reading [value] is the only way to it. In a page, a log line or an error
/// message it shows as `[server-only]`, and encoding it as JSON — the answer
/// of an endpoint or a server function — fails.
///
/// It guards against accidents; what [value] is passed on to is up to you.
final class ServerOnly<T> {
  const ServerOnly(this.value);

  final T value;

  /// Always throws: called by `jsonEncode`.
  Never toJson() =>
      throw StateError('a server-only value cannot be sent to a client');

  @override
  String toString() => '[server-only]';
}
