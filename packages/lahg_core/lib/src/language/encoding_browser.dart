import 'dart:js_interop';

@JS('encodeURIComponent')
external String _encode(String text);

@JS('decodeURIComponent')
external String _decode(String part);

/// Half of a character that takes two, which the browser refuses to encode.
final RegExp _half = RegExp(
  r'[\ud800-\udbff](?![\udc00-\udfff])|(?<![\ud800-\udbff])[\udc00-\udfff]',
);

/// [text] as one part of a path or a query.
String encodePart(String text) => _encode(text.replaceAll(_half, '\ufffd'));

/// What [encodePart] made [part] of.
String decodePart(String part) => _decode(part);
