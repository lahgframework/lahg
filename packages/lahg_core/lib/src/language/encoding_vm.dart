/// [text] as one part of a path or a query.
String encodePart(String text) => Uri.encodeComponent(text);

/// What [encodePart] made [part] of.
String decodePart(String part) => Uri.decodeComponent(part);
