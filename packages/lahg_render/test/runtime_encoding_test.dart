// The browser's functions for parts of addresses do what those of Dart do.
@TestOn('browser')
library;

import 'package:lahg_core/language.dart';
import 'package:test/test.dart';

void main() {
  const texts = [
    '', 'plain-_.~', "a b+c&d=e/f?g#h%i!*'()", 'Grüße ✓ 😀', '\u0000\n"<>', //
  ];

  test('a part of an address is encoded, and read again', () {
    for (final text in texts) {
      expect(encodePart(text), Uri.encodeComponent(text), reason: text);
      expect(decodePart(encodePart(text)), text);
    }
  });

  test('half a character does not stop it', () {
    for (final text in ['a\ud83d', '\ude00b', '\ude00\ud83d', 'x\ud83dy']) {
      expect(encodePart(text), Uri.encodeComponent(text));
    }
    expect(fillAddress('/tasks/:id', {'id': 'ü/1'}), '/tasks/%C3%BC%2F1');
  });
}
