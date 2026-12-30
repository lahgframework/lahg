/// Addresses with places to fill in, as `cycle.navigator` takes them. The
/// server checks them when it renders, the browser fills them in.
library;

import 'encoding.dart';
import 'operators.dart';

/// `:id` as a whole segment of a path, or as the value of a query.
final RegExp _place = RegExp(r'([/=]):([A-Za-z_]\w*)(?=[/?#&]|$)');

final RegExp _separator = RegExp(r'[/\\]');

/// The names of the places in [address]: `id` in `/tasks/:id`.
Set<String> addressParameters(String address) => {
  for (final match in _place.allMatches(address)) match[2]!,
};

/// [address] with [values] in its places, encoded: a value adds no query and
/// no host, and does not lead out of the folder its place is in.
///
/// Throws a [FormatException] when a place has no value, a value no place, or
/// when a value is neither a text, a number nor a boolean.
String fillAddress(String address, Map<Object?, Object?> values) {
  final places = addressParameters(address);
  for (final name in values.keys) {
    if (!places.contains(name)) {
      throw FormatException('"$address" has no ":$name"');
    }
  }
  final query = address.indexOf('?');
  return address.replaceAllMapped(_place, (match) {
    final name = match[2]!;
    final value = values[name];
    final text = value is String || value is num || value is bool
        ? stringify(value)
        : '';
    if (text.isEmpty) {
      throw FormatException('":$name" of "$address" has no value');
    }
    // "This folder" and "the one above": to a browser on their own, and to a
    // server, which decodes a path before it looks for these, between "/" too.
    if ((query < 0 || match.start < query) &&
        text.split(_separator).any((part) => part == '.' || part == '..')) {
      throw FormatException('":$name" of "$address" cannot be "$text"');
    }
    return '${match[1]}${encodePart(text)}';
  });
}

/// Whether [address], as a page writes it, starts at the root of its own site.
bool isRootedAddress(String address) =>
    address.startsWith('/') &&
    !address.startsWith('//') &&
    !address.contains(RegExp(r'[\\\x00-\x20]'));
