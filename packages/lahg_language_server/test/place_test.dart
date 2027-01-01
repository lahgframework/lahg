import 'package:lahg_language_server/src/place.dart';
import 'package:test/test.dart';

void main() {
  /// The place at `|`, in words.
  String at(String text) {
    final offset = text.indexOf('|');
    final source = text.replaceFirst('|', '');
    final place = Place.at(source, offset);
    return [
      place.kind.name,
      if (place.start != offset) '"${source.substring(place.start, offset)}"',
      if (place.tag != null) 'of <${place.tag}>',
      if (place.attribute != null) 'in ${place.attribute}',
      if (place.given.isNotEmpty) 'with ${place.given.join(',')}',
      if (place.isKey) 'key ${place.depth}',
      if (place.kind == PlaceKind.closingTag) 'closes ${place.open}',
    ].join(' ');
  }

  test('code', () {
    expect(at('const a = b|'), 'code "b"');
    expect(at('if (a < b|'), 'code "b"');
    expect(at('if (a <b && c> d|'), 'code "d"');
    expect(at('<p>{a|'), 'code "a"');
    expect(at('<p>{a}{/* < */}{|'), 'code');
    expect(at("<p>Don't {na|"), 'code "na"');
    expect(at('<a onClick={() => { a > b|'), 'code "b" of <a> in onClick');
    expect(at('<p title="a>b" />; c|'), 'code "c"');
    expect(at(r'`a ${b|'), 'code "b"');
  });

  test('keys of an object', () {
    expect(at('<p style={{ co|'), 'code "co" of <p> in style key 1');
    expect(at('<p style={{ a: 1, |'), 'code of <p> in style key 1');
    expect(at('<p style={{ a: |'), 'code of <p> in style');
  });

  test('text', () {
    expect(at('<p>Hello, w|'), 'text');
    expect(at('<p>{a} <b /> |'), 'text');
    expect(at('return <p><br>x|'), 'text');
    expect(at('<><i>a</i>|'), 'text');
    expect(at('<i>a</i>; |'), 'code');
  });

  test('tags', () {
    expect(at('<|'), 'tag');
    expect(at('return <Ca|'), 'tag "Ca"');
    expect(at('<p>a <Theme.Pro|'), 'tag "Theme.Pro"');
    expect(at('<p>{a && <|'), 'tag');
    expect(at('a <|'), 'code');
  });

  test('closing tags', () {
    expect(at('<p><b>a</|'), 'closingTag closes b');
    expect(at('<p><b>a</b></p|'), 'closingTag "p" closes p');
    expect(at('<p><br /><img><i /></|'), 'closingTag closes p');
    expect(at('<><p>{a.map((b) => <i>{b}</i>)}</p></|'), 'closingTag closes ');
    expect(at('<p title={<b>a</|'), 'closingTag closes b');
  });

  test('attributes', () {
    expect(at('<a |'), 'attribute of <a>');
    expect(
      at('<a b c="/>" d={e > f} {...g} on-|'),
      'attribute "on-" of <a> with b,c,d',
    );
    expect(at('<a b={<i c />} |'), 'attribute of <a> with b');
    expect(at('<a b={<i |'), 'attribute of <i>');
    expect(at('<a b=|'), 'nothing');
  });

  test('texts in quotes', () {
    expect(at('<a b c="d e|'), 'value "d e" of <a> in c with b');
    expect(at("<a c={d ? 'e|"), 'string "e" of <a> in c');
    expect(at("f('a|"), 'string "a"');
    expect(at(r"f('a\'b|"), r'''string "a\'b"''');
    expect(at(r'f(`a ${b} c|'), r'string "a ${b} c"');
    expect(at("a = 'b\nc|"), 'code "c"');
    expect(at('// it|'), 'nothing');
    expect(at('/* a */ b|'), 'code "b"');
  });

  test('what was left unfinished above does not matter', () {
    expect(at('const a = <p>{b(;\n\nfunction C() { d|'), 'code "d"');
    expect(at('<main><Menu \n  <p |'), 'attribute of <p>');
    expect(at('{a && <b }\n</|'), 'closingTag closes null');
  });

  test('the rest of a tag', () {
    ({Set<String> given, bool isTag}) rest(String text) =>
        restOfTag(text.replaceFirst('|', ''), text.indexOf('|'));

    expect(rest('<a| b="1" c>x</a>').given, {'b', 'c'});
    expect(rest('<a|\n  b={() => { c > d; }}\n/>').given, {'b'});
    for (final there in [
      '<a|>',
      '<a| />',
      '<a| b c>',
      '<a|\n b={1',
      '<a| {...b}',
    ]) {
      expect(rest(there).isTag, isTrue, reason: there);
    }
    for (final gone in [
      '<a|',
      '<a|\n</p>',
      '<a|)',
      '<a|}\nb => c',
      '<a|\n  some text\n</p>',
      '<a|;',
    ]) {
      expect(rest(gone).isTag, isFalse, reason: gone);
    }
  });
}
