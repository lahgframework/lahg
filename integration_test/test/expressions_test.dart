/// An expression has one value: the one the server renders is the one the
/// browser computes when state changes. Both are compared with JavaScript.
library;

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_render/lahg_render.dart';
import 'package:test/test.dart';

/// Expressions and what JavaScript makes of them. `u` is `undefined`.
const _javascript = <String, Object?>{
  '1 + 2 * 3 - 4 / 2': 5,
  '7 / 2': 3.5,
  '-5 % 3': -2,
  '0.1 + 0.2': 0.30000000000000004,
  '1 + true': 2,
  '"3" * "4"': 12,
  '" 12 " - 2': 10,
  '"" - 1': -1,
  '"0x1f" - 0': 31,
  '"a" * 1': _nan,
  'u + 1': _nan,
  'u - 1': _nan,
  '-u': _nan,
  '-true': -1,
  '+"4"': 4,
  '"a" + 1 + 2': 'a12',
  '1 + 2 + "a"': '3a',
  '1 + [2]': '12',
  '"" + 1e21': '1e+21',
  '"" + 123456789012345680000': '123456789012345680000',
  '9007199254740991 + 2': 9007199254740992,
  '1 < 2': true,
  '"10" < "9"': true,
  '"10" < 9': false,
  'u > 0': false,
  'u < 0': false,
  'u >= 0': false,
  '"a" >= 0': false,
  '"a" < 0': false,
  'true > 0': true,
  '1 === 1.0': true,
  '"1" === 1': false,
  'u === null || u === undefined': true,
  '0 || "a"': 'a',
  '0 ?? "a"': 0,
  'u ?? "a"': 'a',
  '"" && "a"': '',
  '!""': true,
  '![]': false,
  'typeof 1': 'number',
  'typeof "a"': 'string',
  'typeof true': 'boolean',
  'typeof u': 'undefined',
  'typeof [1]': 'object',
  'u?.a': null,
  'u?.["a"]': null,
  '({a: {b: 2}})?.a?.b': 2,
  '({a: {b: 2}}).a.b': 2,
  '1 ? 2 ? 3 : 4 : 5': 3,
  r'`a${1 + 1}b${[1, 2]}`': 'a2b1,2',
  r'`${`x${1}`}y`': 'x1y',
  'u?.trim()': null,
  'u?.trim().length': null,
  'u?.filter(n => n).map(n => n).length': null,
  'u?.a.b.trim().split("")': null,
  '[1, 2, 3].filter(n => n > 1)': [2, 3],
  '[1, 2, 3].map((n, i) => n * i)': [0, 2, 6],
  '[1, 2].map(n => ({a: n}))[1].a': 2,
  '[1, 2, 3].find(n => n > 1)': 2,
  '[1, 2, 3].find(n => n > 3)': null,
  '[1, 2, 3].findIndex(n => n > 1)': 1,
  '[1, 2, 3].findIndex(n => n > 3)': -1,
  '[1, 2].some(n => n > 1)': true,
  '[].some(n => true)': false,
  '[1, 2].every(n => n > 1)': false,
  '[].every(n => false)': true,
  '[[1, 2], [3]].map((a, i) => a.map((b, j) => a.length + b + i + j)).join()':
      '3,5,5',
  '[1, 2].filter(n => [2, 3].some(m => m === n)).length ? "a" : "b"': 'a',
  '"abc".length': 3,
  '"abc"[1]': 'b',
  '"abc".includes("b")': true,
  '"abc".startsWith("b", 1)': true,
  '"abc".endsWith("b", 2)': true,
  '"abcb".indexOf("b", 2)': 3,
  '"abcb".lastIndexOf("b")': 3,
  '"abc".slice(-2)': 'bc',
  '"abc".slice(1, -1)': 'b',
  '"abc".slice(2, 1)': '',
  '"abc".substring(2, 1)': 'b',
  '"a-b".split("-")': ['a', 'b'],
  '"abc".split("")': ['a', 'b', 'c'],
  '"abc".split()': ['abc'],
  '"a-b-c".replace("-", "+")': 'a+b-c',
  '"a-b-c".replaceAll("-", "+")': 'a+b+c',
  '"ab".repeat(2)': 'abab',
  '"7".padStart(3, "0")': '007',
  '"7".padEnd(3)': '7  ',
  '"a".padStart(6, "xyz")': 'xyzxya',
  '"abc".charAt(1)': 'b',
  '"abc".charAt(9)': '',
  '"abc".charCodeAt(0)': 97,
  '"abc".at(-1)': 'c',
  '"abc".concat("d", 1)': 'abcd1',
  '(3.14159).toFixed(2)': '3.14',
  '(2).toFixed(2)': '2.00',
  '(1234.5).toPrecision(3)': '1.23e+3',
  '(5).toString()': '5',
  '(255).toString(16)': 'ff',
  '(-5).toString(2)': '-101',
  '(2.5).toString(10)': '2.5',
  '[1, 2, 3].length': 3,
  '[1, 2, 3].includes(2)': true,
  '[1, 2, 3].indexOf(9)': -1,
  '[1, 2, 3].slice(-1)': [3],
  '[1, u, [2, 3]].join("-")': '1--2,3',
  '[1].concat([2], 3)': [1, 2, 3],
  '[1, 2, 3].toSpliced(1, 1, 8, 9)': [1, 8, 9, 3],
  '[1, 2, 3].toSpliced(-1, 1)': [1, 2],
  '[1, 2].at(-1)': 2,
  '[1, 2][5]': null,
  '[...[1, 2], 3]': [1, 2, 3],
  '"" + [1, u, 2]': '1,,2',
  '[1, 2]["1"]': 2,
  '[1, 2][-1]': null,
  '[1, 2]["-1"]': null,
  '[1, 2]["01"]': null,
  '[1, 2][0.5]': null,
  '[1, 2][1 / 0]': null,
  '[1, 2][0 / 0]': null,
  '"ab"[1 / 0]': null,
  '"ab"[0.5]': null,
  '({[`a${1}`]: 2}).a1': 2,
  '({...{a: 1}, b: 2}).a': 1,
  r'`\`$\{\\${1}`': r'`${\1',
  '"\\"\\\\\\n\\t"': '"\\\n\t',
  '-(-1)': 1,
  '2 - (3 - 4)': 3,
  '(1 + 2) * 3': 9,
  '!(1 && 0)': true,
  '(u ?? 0) || 2': 2,
  '2 ** 10': 1024,
  '2 ** 3 ** 2': 512,
  '(2 ** 3) ** 2': 64,
  '[1].concat(...[[2], [3]])': [1, 2, 3],
  '-((u ?? 3) ** 2)': -9,
  '(-(u ?? 3)) ** 2': 9,
  '2 ** -(u ?? 1)': 0.5,
  '((u ?? 2) ** 3) ** 2': 64,
  '(-2) ** 2': 4,
  '-(2 ** 2)': -4,
  '2 * 3 ** 2': 18,
  '2 ** -1': 0.5,
  '9 ** 0.5': 3,
  '"2" ** 3': 8,
  '2 ** u': _nan,
  '1 ** (1 / 0)': _nan,
  '2 ** 1024': double.infinity,
  '(-8) ** (1 / 3)': _nan,
  'Math.round(2.5)': 3,
  'Math.round(-2.5)': -2,
  'Math.round(-2.6)': -3,
  'Math.round(0.49999999999999994)': 0,
  'Math.round(7)': 7,
  'Math.round("3.7")': 4,
  'Math.round(u)': _nan,
  'Math.round(1 / 0)': double.infinity,
  'Math.floor(-1.5)': -2,
  'Math.ceil(1.2)': 2,
  'Math.abs(-3)': 3,
  'Math.min(3, 1, 2)': 1,
  'Math.max(...[3, 1, 2], 9)': 9,
  'Math.max(...[{n: 1}, {n: 4}].map(x => x.n))': 4,
  'Math.max()': double.negativeInfinity,
  'Math.min(1, u)': _nan,
  'Math.round(12.345 * 100) / 100': 12.35,
  '[3, 1, 2].sort()': [1, 2, 3],
  '["b", "a", "C"].sort()': ['C', 'a', 'b'],
  '["b", u, "a"].sort()': ['a', 'b', null],
  '[3, 1, 2].sort((a, b) => b - a)': [3, 2, 1],
  '[{n: 2}, {n: 1}].sort((a, b) => a.n - b.n).map(x => x.n)': [1, 2],
  '[{a: 1, b: 1}, {a: 0, b: 2}, {a: 1, b: 3}].sort((x, y) => x.a - y.a).map(x => x.b)':
      [2, 1, 3],
  '[2, 1].filter(n => n).sort((a, b) => a - b)[0]': 1,
  '[].sort()': [],
  '[[1, 2], [3], 4].flat()': [1, 2, 3, 4],
  '[[1, [2]], [3]].flat().length': 3,
  '[[1, [2, [3]]]].flat(2).length': 3,
  '[1, 2].map(n => [n, n * 2]).flat()': [1, 2, 2, 4],
};

/// Where the language differs from JavaScript on purpose.
const _own = <String, Object?>{
  '"" + u': 'null',
  '1 == "1"': false,
  '[1, 2] === [1, 2]': true,
  '({a: 1}) === ({a: 1})': true,
  '[1] + [2]': [1, 2],
  // Numbers by their value, and not by how they are written.
  '[10, 9, 1].sort()': [1, 9, 10],
};

const String _nan = 'not a number';

Object? _onServer(String expression) {
  Object? value;
  final result = LahgCompiler().compile(
    '(() => { report($expression); return <p/>; })()',
    globals: {
      'u': null,
      'report': (List<Object?> args) {
        value = args.single;
        return null;
      },
    },
  );
  if (!result.success) fail('$expression: ${result.diagnostics}');
  return value;
}

Object? _inBrowser(String expression) =>
    evaluateIsland(expression, state: {'u': null});

/// What the browser makes of the source the server prints into the page.
Object? _sentToTheBrowser(String expression) {
  final page = LahgCompiler().compileDocument('''
function Page() {
  const [u] = useState(null);
  const [v, setV] = useState(null);
  return <button onClick={() => setV($expression)}>{v}</button>;
}
export default Page;
''');
  if (!page.success) fail('$expression: ${page.diagnostics}');
  final attribute = RegExp('data-lahg-update="([^"]*)"').firstMatch(page.html);
  if (attribute == null) fail('$expression was not sent: ${page.warnings}');
  final updates = islandUpdates(_unescape(attribute[1]!));
  return evaluateIsland(updates['v']!, state: {'u': null, 'v': null});
}

String _unescape(String text) => text
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&amp;', '&');

Matcher _is(Object? expected) =>
    identical(expected, _nan) ? isNaN : equals(expected);

void main() {
  for (final (name, table) in [
    ('like JavaScript', _javascript),
    ('unlike JavaScript', _own),
  ]) {
    group(name, () {
      for (final MapEntry(key: expression, value: expected) in table.entries) {
        test(expression, () {
          expect(_onServer(expression), _is(expected), reason: 'server');
          expect(_inBrowser(expression), _is(expected), reason: 'browser');
          expect(
            _sentToTheBrowser(expression),
            _is(expected),
            reason: 'browser, from the page',
          );
        });
      }
    });
  }

  test('a method that does not exist is an error on both sides', () {
    final result = LahgCompiler().compile('<p>{"a".shout()}</p>');
    expect(result.errors.single.code, LahgErrorCodes.notAFunction);
    expect(result.errors.single.message, contains('no method "shout"'));
    expect(() => _inBrowser('"a".shout()'), throwsA(isA<IslandException>()));
  });

  test('a list that is sorted stays as it was', () {
    const expression = '((a) => [a.sort(), a.reverse(), a])([2, 3, 1])';
    expect(_onServer(expression), [
      [1, 2, 3],
      [1, 3, 2],
      [2, 3, 1],
    ]);
    final state = {
      'a': [2, 3, 1],
    };
    expect(evaluateIsland('a.sort((x, y) => x - y)', state: state), [1, 2, 3]);
    expect(state['a'], [2, 3, 1]);
  });

  test('sorting and Math follow the state', () {
    final page = LahgCompiler().compileDocument('''
function Page() {
  const [items, setItems] = useState([3, 1, 2]);
  return <p onClick={() => setItems([...items, 0])}>
    {items.sort((a, b) => a - b).join()} {Math.max(...items) ** 2}
  </p>;
}
export default Page;
''');
    expect(page.warnings, isEmpty);
    expect(page.html, allOf(contains('1,2,3'), contains('9')));
    expect(_unescape(page.html), contains('Math.max(...items) ** 2'));
  });

  test('Math has nothing else', () {
    final result = LahgCompiler().compile('<p>{Math.random()}</p>');
    expect(result.errors.single.code, LahgErrorCodes.notAFunction);
  });
}
