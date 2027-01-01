import 'dart:io';
import 'dart:math';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_language_server/analysis.dart';
import 'package:test/test.dart';

void main() {
  void formats(String name, String input, String output) => test(name, () {
    expect(formatSource(input), output);
    expect(formatSource(output), output, reason: 'formatting twice');
  });

  formats(
    'nesting',
    '''
const a = {
b: [
1,
],
      c: f(1, {
  d: 2,
}),
};''',
    '''
const a = {
  b: [
    1,
  ],
  c: f(1, {
    d: 2,
  }),
};
''',
  );

  formats(
    'expressions that go on',
    '''
const a = b
? 1
: 2;
const c =
d && e;
const p = 2 **
q;
export {
p,
c as d,
};
if (a)
f();
else
g();
if (a) {
h();
}
x(a, (i) =>
i + 1);
''',
    '''
const a = b
  ? 1
  : 2;
const c =
  d && e;
const p = 2 **
  q;
export {
  p,
  c as d,
};
if (a)
  f();
else
  g();
if (a) {
  h();
}
x(a, (i) =>
  i + 1);
''',
  );

  formats(
    'elements',
    '''
function P() {
return (
<div
id="a"
>
text // not a comment
http://x.test/*y
{/* note */}
{a.map((x) => (
<li key={x}>{x > 1 ? <b>1</b> : null}</li>
))}
{a
? <b/>
: <i>2</i>}
<A
b="1"
/>
<>
<p>it's {'{'} fine</p>
</>
</div>
);
}
''',
    '''
function P() {
  return (
    <div
      id="a"
    >
      text // not a comment
      http://x.test/*y
      {/* note */}
      {a.map((x) => (
        <li key={x}>{x > 1 ? <b>1</b> : null}</li>
      ))}
      {a
        ? <b/>
        : <i>2</i>}
      <A
        b="1"
      />
      <>
        <p>it's {'{'} fine</p>
      </>
    </div>
  );
}
''',
  );

  formats(
    'comments',
    '''
function a() {
    /*
     * kept
       aligned
     */
// before
b(); // after
// last
}''',
    '''
function a() {
  /*
   * kept
     aligned
   */
  // before
  b(); // after
  // last
}
''',
  );

  formats(
    'template literals are not touched',
    'function a() {\nreturn css`\n    a {  \n\n\n}\n  `;\n}\n',
    'function a() {\n  return css`\n    a {  \n\n\n}\n  `;\n}\n',
  );

  formats('blank lines', '\n\na;  \n\n\n\nb;\n\n', 'a;\n\nb;\n');

  test('keeps the line endings of the file', () {
    expect(formatSource('a({\r\nb: 1,\r\n});'), 'a({\r\n  b: 1,\r\n});\r\n');
  });

  test('indents as asked', () {
    expect(formatSource('a({\nb: 1,\n});', indent: 4), 'a({\n    b: 1,\n});\n');
  });

  test('an invalid module is refused', () {
    expect(() => formatSource('a('), throwsA(isA<ParseException>()));
  });

  // What is in `build` is not theirs: a test that runs at the same time may be
  // writing or deleting it.
  Iterable<File> pagesIn(Directory folder) sync* {
    for (final entry in folder.listSync()) {
      if (entry is File && entry.path.endsWith('.lah')) yield entry;
      if (entry is Directory && !RegExp(r'[\\/]build$').hasMatch(entry.path)) {
        yield* pagesIn(entry);
      }
    }
  }

  test('one mistake in an example app is one syntax error', () {
    final random = Random(7);
    for (final file in pagesIn(Directory('../../examples'))) {
      final source = file.readAsStringSync();
      expect(Parser(source).findErrors(), isEmpty, reason: file.path);
      for (var i = 0; i < 10; i++) {
        final at = random.nextInt(source.length);
        final added = random.nextBool()
            ? ''
            : r'(){}[]<>`"'[random.nextInt(10)];
        final broken = source.replaceRange(
          at,
          added.isEmpty ? at + 1 : at,
          added,
        );
        Object? first;
        try {
          Parser(broken).parseProgram();
        } on Exception catch (error) {
          first = error;
        }
        expect(Parser(broken).findErrors().map((error) => '$error'), [
          if (first != null) '$first',
        ], reason: '${file.path} with "$added" at $at');
      }
    }
  });

  test('the example apps are formatted, whatever is done to their layout', () {
    final files = pagesIn(Directory('../../examples')).toList();
    expect(files, isNotEmpty);
    for (final file in files) {
      final source = file.readAsStringSync().replaceAll('\r\n', '\n');
      expect(formatSource(source), source, reason: file.path);
      if (source.contains('`')) continue;
      final flat = source.split('\n').map((l) => l.trim()).join('\n');
      expect(formatSource(flat), source, reason: '${file.path} flattened');
    }
  });
}
