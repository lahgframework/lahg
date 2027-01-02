import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_language_server/analysis.dart';
import 'package:lahg_language_server/src/members.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late LahgProject project;

  var writes = 0;
  final begin = DateTime.now();

  /// A file is read again when its time or its size is another, and a test
  /// writes several within one tick of the clock: each gets a time of its own.
  String write(String path, String text) {
    final file = File('${root.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text)
      ..setLastModifiedSync(begin.add(Duration(seconds: ++writes)));
    return LahgRuntime.normalizePath(file.absolute.path);
  }

  /// `line:column code message` of every problem of [text].
  List<String> check(String text, {bool page = false}) => [
    for (final d in project.check(write('views/p.lah', text), page: page))
      '${d.line}:${d.column} ${d.code} ${d.message}',
  ];

  setUp(() {
    root = Directory.systemTemp.createTempSync('lahg_analysis');
    project = LahgProject(root);
  });
  tearDown(() => root.deleteSync(recursive: true));

  group('check', () {
    test('accepts a page that uses everything a page may use', () {
      write('views/style.css', 'p {}');
      write(
        'components/card.lah',
        'export function Card({ title }) { return <b>{title}</b>; }',
      );
      expect(
        check('''
import './style.css';
import { Card as C } from '../components/card.lah';

const Theme = createContext('x');
const box = css`color: red;`;

function Page({ items, ...rest }, cycle) {
  const [open, setOpen] = useState(false);
  let total = 0;
  for (const item of items) { total += item.n; }
  for (let i = 0; i < 3; i++) { total += i; }
  try { helper(total); } catch (e) { total = e; }
  useEffect(() => { helper(total); }, []);
  return (
    <Theme.Provider value={rest}>
      <title>{`Total \${total}`}</title>
      <C title={box} />
      <button onClick={() => setOpen(!open)} onDoubleClick={(e) => rpc('a', { id: open })}>x</button>
      {items.map((item, i) => <li key={i}>{item.name}</li>)}
    </Theme.Provider>
  );
}
function helper(x) { return x; }

export default Page;
''', page: true),
        isEmpty,
      );
    });

    test('names the place of each problem, in order', () {
      write('views/style.lah', 'export function A() { return null; }');
      expect(
        check('''
import X from './gone.lah';
import Y, { A, B } from './style.lah';
import './gone.css';
import Z from 'package:nope/z.lah';
function P() {
  return <Card a={b}>{A}{X}{Y}{B}</Card>;
}
export default P;
'''),
        [
          '1:15 LAHG1014 module not found: ./gone.lah',
          '2:8 LAHG1011 ./style.lah has no default export',
          '2:16 LAHG1015 ./style.lah has no export "B"',
          '3:8 LAHG1014 stylesheet not found: ./gone.css',
          '4:8 LAHG2003 unused import "Z"',
          startsWith('4:15 LAHG1014 cannot resolve "package:nope/z.lah"'),
          '6:11 LAHG1009 undefined name "Card"',
          '6:19 LAHG1009 undefined name "b"',
        ],
      );
    });

    group('a mistake that runs', () {
      /// [code] in the body of a component, without the place in the line.
      List<String> inBody(String code) => [
        for (final found in check('function P({ items, on }, cycle) {$code}'))
          found.substring(found.indexOf(' ') + 1),
      ];

      test('a name that is not there, where code runs later', () {
        expect(inBody('return <b onClick={() => items(nope)} />;'), [
          'LAHG1009 undefined name "nope"',
        ]);
        expect(inBody('useEffect(() => { document.title = on; });'), [
          'LAHG1009 undefined name "document"',
        ]);
        expect(inBody('total = 1; return total;'), [
          'LAHG1009 undefined name "total"',
        ]);
      });

      test('a name that is not there yet', () {
        const early = 'LAHG1009 "a" is used before it is declared';
        expect(inBody('const b = a; const a = 1; return b;'), [early]);
        expect(inBody('const a = a + 1; return a;'), [early]);
        expect(inBody('const b = a(); function a() { return b; }'), [early]);
        // By the time these run, it is.
        expect(inBody('const b = () => a; const a = 1; return b();'), isEmpty);
        expect(inBody('const b = <i>{a}</i>; const a = 1; return b;'), isEmpty);
        expect(
          check(
            'export default App;\nfunction App() { return n; }\nconst n = 1;',
          ),
          isEmpty,
        );
      });

      test('a const that changes', () {
        const again = 'LAHG2009 "a" is a const, and is assigned to again';
        expect(inBody('const a = 1; a = 2; return a;'), [again]);
        expect(inBody('const a = 1; a++; return a;'), [again]);
        expect(inBody('const [a] = items; a += 1; return a;'), [again]);
        expect(inBody('let a = 1; a = 2; return a;'), isEmpty);
        expect(inBody('const a = { b: 1 }; a.b = 2; return a;'), isEmpty);
        final found = project.check(
          write(
            'views/p.lah',
            'function P(p, cycle) { const n = cycle.state(0); return <b onClick={() => n++}>{n.value}</b>; }',
          ),
        );
        expect(
          found.firstWhere((d) => d.code == 'LAHG2009').suggestion,
          'change the state with n.value',
        );
      });

      test('a name that is declared twice', () {
        const twice =
            'LAHG2010 "a" is declared already, and this one replaces it';
        expect(inBody('const a = 1; const a = 2; return a;'), [twice]);
        expect(inBody('const a = 1; function a() {} return a;'), [twice]);
        expect(inBody('const a = 1; if (on) { const a = 2; } return a;'), []);
        expect(
          inBody('const [_, a] = on; const [_, b] = on; return a + b;'),
          [],
        );
      });

      test('a comma that is missing', () {
        const comma = 'LAHG2011 there is no comma before this';
        for (final code in [
          '[1 2]', '{ a: 1 b: 2 }', 'on(1 2)', '`\${[1 2]}`', //
        ]) {
          expect(inBody('const a = $code; return a;'), [comma], reason: code);
        }
        expect(check('function f(a b) { return a + b; }\nexport default f;'), [
          '1:14 $comma',
        ]);
        expect(
          inBody('const a = [1, 2,]; const { b, } = { b: a, }; return b;'),
          isEmpty,
        );
      });

      test('markup that is not returned', () {
        const lost = 'LAHG2012 this markup is not shown';
        expect(inBody('<b>a</b>;'), [lost]);
        expect(inBody('on && <b>a</b>;'), [lost]);
        expect(inBody('return items.map((x) => { <i>{x}</i> });'), [lost]);
        expect(inBody('on(<b>a</b>); return <b>a</b>;'), isEmpty);
      });

      test('a new list that nothing uses', () {
        String lost(String name) =>
            'LAHG2012 "$name" makes a new list, and nothing uses it';
        expect(inBody('const a = [2, 1]; a.sort(); return a;'), [lost('sort')]);
        expect(inBody('items.sort((a, b) => a - b); return items;'), [
          lost('sort'),
        ]);
        expect(
          inBody(
            'const l = cycle.state([]); return <b onClick={() => { l.value.reverse(); }}>{l.value.length}</b>;',
          ),
          [lost('reverse')],
        );
        expect(inBody('return items.sort();'), isEmpty);
        expect(inBody("on.sort('name'); on.reverse(); return 1;"), isEmpty);
      });

      test('what Math does not have', () {
        expect(inBody('return Math.max(1, Math.round(on)) ** 2;'), isEmpty);
        expect(inBody('return Math.random();'), [
          'LAHG1010 Math has no "random"',
        ]);
        expect(inBody('return Math.PI;'), ['LAHG1010 Math has no "PI"']);
        expect(
          inBody('const Math = { sin: () => 1 }; return Math.sin();'),
          isEmpty,
        );
      });

      test('the cases of a view', () {
        String shown(String call) =>
            "const q = cycle.query('a.b'); const a = cycle.action('a.c'); "
            'return <b>{$call}</b>;';
        const all = '{ busy: 1, error: (e) => e.message, success: (d) => d }';
        expect(inBody(shown('q.view($all)')), isEmpty);
        expect(inBody(shown('a.of(on).view($all)')), isEmpty);
        expect(inBody(shown('on.view({ up: 1 })')), isEmpty);
        expect(inBody(shown('q.view({ busy: 1, sucess: (d) => d })')), [
          'LAHG2013 view() has no case "sucess", and never shows this',
        ]);
        for (final target in ['q', 'a', 'a.of(on)']) {
          expect(inBody(shown('$target.view({ success: (d) => d })')), [
            'LAHG2013 this view() shows nothing after a failure',
          ], reason: target);
        }
      });

      test('a view that a component returns as it is', () {
        expect(
          check(
            "function P(p, cycle) { const q = cycle.query('a.b'); "
            'return q.view({ busy: <i>a</i>, error: <b>b</b> }); }\nexport default P;',
            page: true,
          ),
          [contains('LAHG2001 what a component returns depends on {q.status}')],
        );
      });

      test('a list of exports', () {
        expect(
          check(
            'export { a, b as c, D as default };\nconst a = 1;\nconst b = 2;\nfunction D() { return <b>{a}</b>; }',
          ),
          isEmpty,
        );
        expect(check('const a = 1;\nexport { a, nope, no as way };'), [
          '2:13 LAHG1015 there is no "nope" to export',
          '2:19 LAHG1015 there is no "no" to export',
        ]);
        expect(
          check('export default function App() { return <b>a</b>; }'),
          isEmpty,
        );
      });

      test('exports of another module', () {
        write(
          'views/card.lah',
          'export const size = 1;\nconst Card = () => size;\nexport default Card;',
        );
        write('views/part.lah', 'export const Part = () => 1;');
        expect(
          check(
            "export { default as Card, size, size as width } from './card.lah';\n"
            "export { Part as default } from './part.lah';",
          ),
          isEmpty,
        );
        expect(
          check(
            "export { sise } from './card.lah';\n"
            "export { a, default as Part } from './part.lah';\n"
            "export { b } from './none.lah';",
          ),
          [
            '1:10 LAHG1015 ./card.lah has no export "sise"',
            '2:10 LAHG1015 ./part.lah has no export "a"',
            contains('2:13 LAHG'),
            contains('3:19 LAHG'),
          ],
        );
        expect(
          check("export { route } from './card.lah';"),
          contains(contains('"route" has to be written in the module')),
        );
      });

      test('a method that is not there', () {
        String no(String name) => 'LAHG1010 there is no method "$name"';
        for (final (code, name) in [
          ("'a'.toUpprCase()", 'toUpprCase'),
          ('[2, 1].toSorted()', 'toSorted'),
          ('items.toSorted()', 'toSorted'),
          ('items.filter(on).toSorted((a, b) => a - b)', 'toSorted'),
          ('items.map((x) => x.tags.flatMap((t) => t))', 'flatMap'),
          ('(items ?? []).sort().toSorted()', 'toSorted'),
        ]) {
          expect(inBody('return $code;'), [no(name)], reason: code);
        }
        expect(
          inBody(
            'const l = cycle.state([]); return <b onClick={() => l.value.push(1)}>{l.value.length}</b>;',
          ),
          [no('push')],
        );
        expect(
          inBody(
            "const q = cycle.query('a.b'); return <b>{q.data.keys()}</b>;",
          ),
          [no('keys')],
        );
      });

      test('but not one that somebody may have written', () {
        for (final code in [
          "on.toSorted('name')",
          'on.close()',
          'on.toSorted?.()',
          'items[0].render()',
        ]) {
          expect(inBody('return $code;'), isEmpty, reason: code);
        }
        expect(
          inBody('const t = [{ show: () => 1 }]; return t[0].show();'),
          isEmpty,
        );
        expect(
          inBody('const t = { toSorted: () => 1 }; return t.toSorted();'),
          isEmpty,
        );
        expect(
          check(
            'function useT() { return { flatMap: () => 1 }; }\n'
            'function P() { const t = useT(); return t.flatMap(); }\nexport default P;',
          ),
          isEmpty,
        );
      });

      test('a member that cycle does not have, once', () {
        expect(
          check(
            'function P(p, cycle) { const a = cycle.stat(1); return <b>{a}</b>; }\nexport default P;',
          ),
          ['1:34 LAHG1010 a UICycle has no method "stat"'],
        );
        expect(check("export default () => <b>{'a'.trm()}</b>;"), hasLength(1));
      });
    });

    group('a name that is almost another one', () {
      const code = 'LAHG2005';

      test('of an attribute', () {
        expect(
          check(
            'const a = <p clasName="a"><a hreff="/">a</a><b onClik={a} /><i aria-lable="a" /></p>;',
          ),
          [
            '1:14 $code no browser knows the attribute "clasName"',
            '1:30 $code no browser knows the attribute "hreff"',
            '1:48 $code no browser knows the attribute "onClik"',
            '1:64 $code no browser knows the attribute "aria-lable"',
          ],
        );
        for (final tag in [
          '<div class="a" data-tilte="b" x-tilte="c" onPointerLeave={a} />',
          '<my-box tilte="a" />',
          '<svg viewBox="0 0 1 1"><path d="M0" strokeWidth="2" /></svg>',
          '<input size="3" list="a" autofocus enterKeyHint="go" />',
          '<td headers="a" /><p foo="bar" />',
        ]) {
          expect(check('const a = <>$tag</>;'), isEmpty, reason: tag);
        }
      });

      test('of a prop', () {
        write('views/card.lah', '''
export function Card({ title, size }) { return <b>{title}{size}</b>; }
export function Open({ title, ...rest }) { return <b {...rest}>{title}</b>; }
export function All(props) { return <b>{props.title}</b>; }
''');
        const import = "import { Card, Open, All } from './card.lah';\n";
        expect(
          check('${import}const a = <><Card titel="a" /><Open /><All /></>;'),
          ['2:19 $code <Card> takes no "titel"'],
        );
        expect(
          check(
            '${import}const a = <><Card title="a" sizes="b" key="c" other="d" /><Open titel="a" /><All titel="a" /></>;',
          ),
          ['2:29 $code <Card> takes no "sizes"'],
        );
      });
    });

    test('an attribute of another framework does nothing', () {
      const code = 'LAHG2005';
      expect(
        check('''
function P({ q }, cycle) {
  const t = cycle.state('');
  return (
    <form>
      <input name="q" defaultValue={q} />
      <input type="checkbox" defaultChecked />
      <input value={q} checked onInput={(e) => t.value = e.target.value} />
      <Field defaultValue={q} />
      <p>{t.value}</p>
    </form>
  );
}
function Field({ defaultValue }) { return <input value={defaultValue} />; }
'''),
        [
          '5:23 $code defaultValue does nothing: no browser knows it',
          '6:30 $code defaultChecked does nothing: no browser knows it',
        ],
      );
      final found = project.check(
        write('p.lah', 'const a = <p defaultValue="1" />;'),
      );
      expect(found.single.isError, isFalse);
      expect(found.single.suggestion, startsWith('write value={…}'));
    });

    group('something needed is missing', () {
      const code = 'LAHG2006';
      setUp(() {
        write('lib/check.lah', '''
export function required(c, p, v) { if (!v) throw c; }
export function named(c, children, rest) { if (!children) throw c; }
export function oneOf(c, p, v, all) { if (!all.includes(v)) throw c; }
''');
        write('lib/menu.lah', '''
import { named, required as needed } from './check.lah';
const Menu = ({ label, items, name, id = name, href, onSelect, children, ...rest }) => {
  needed('Menu', 'label', label);
  needed('Menu "' + label + '"', 'name or id', id);
  if (!href) needed('Menu', 'onSelect', onSelect);
  return <p>{items}</p>;
};
export function Tab({ onPick, children, ...rest }) { expected('Tab', 'onPick', onPick); expected('Tab', 'children or aria-label', children); return <b {...rest} />; }
export function Code({ children }) { needed('Code', 'the code', children); return <i>{children}</i>; }
export function Save({ children, ...rest }) { named('Save', children, rest); return <b {...rest}>{children}</b>; }
export function Box({ title, ...rest }) { named('Box', null, rest); return <b {...rest}>{title}</b>; }
export default Menu;
''');
      });
      const imports = "import M, { Box, Code, Save } from '../lib/menu.lah';\n";

      test('of a picture', () {
        expect(
          check(
            'const a = <p><img /><img src="a" alt="" /><img srcset="a" alt /></p>;',
          ),
          [
            '1:15 $code <img> needs "src" or "srcSet"',
            '1:15 $code <img> needs "alt"',
          ],
        );
      });

      test('of a component, as it says itself', () {
        expect(
          check(
            '${imports}const a = <p><M /><Code> </Code><Save /><Box title="a" />'
            '<M label="a" name="b" /><M label="a" id="b" /><Code>{1}</Code>'
            '<Save>x</Save><Save aria-label="x" /><Box aria-labelledby="x" /></p>;',
          ),
          [
            '2:15 $code <M> needs "label"',
            '2:15 $code <M> needs "name" or "id"',
            '2:20 $code <Code> needs something between its tags',
            '2:34 $code <Save> needs something between its tags or '
                '"aria-label" or "aria-labelledby" or "title"',
            '2:42 $code <Box> needs "aria-label" or "aria-labelledby"',
          ],
        );
      });

      test('of a component that can be shown without', () {
        expect(
          check(
            "import { Tab } from '../lib/menu.lah';\n"
            'const a = <p><Tab /><Tab onPick={1} aria-label="x" /></p>;',
          ),
          [
            '2:15 $code <Tab> needs "onPick"',
            '2:15 $code <Tab> needs something between its tags or "aria-label"',
          ],
        );
      });

      test('is not said of what may be there', () {
        expect(
          check(
            '${imports}function P({ M, ...rest }) {\n'
            '  return <p><M /><Code {...rest} /><Save {...rest} /><Box {...rest} /><img {...rest} /></p>;\n}',
          ),
          ['1:8 LAHG2003 unused import "M"'],
        );
      });
    });

    test('a module that does not parse has that one problem', () {
      expect(check('function P() {\n  return <p>;\n}'), [
        startsWith('3:2 LAHG1002 missing closing tag'),
      ]);
    });

    test('one that does not parse has a problem for each declaration', () {
      expect(
        check('''
import A from 'a.lah'

const text = `
  one
`;
const b = [1, 2;

function C() {
  return <p>{new Date()}</p>;
}

// Fine.
function D({ a }) {
  return <p>{a}</p>;
}

export const e = 'open;
export const e = 1;
export default function F() {
  return (
    <p>
      a
    </b>
  );
}
'''),
        [
          '6:16 LAHG1007 unexpected ";"',
          startsWith('9:14 LAHG1013 "new" is not supported'),
          '17:18 LAHG1004 unterminated string',
          '23:5 LAHG1001 unexpected closing tag, expected </p>',
        ],
      );
    });

    test('and one that is not indented only the first', () {
      expect(
        check(
          'function C() {\nconst a = [1;\nconst b = 2;\nreturn a;\n}\n'
          'const c = [1;\n',
        ),
        hasLength(1),
      );
      expect(
        check('const a = `\n  \${[1;}\nplain\nconst x\n`;\nconst b = 1;'),
        hasLength(1),
      );
    });

    test('a page needs a default export, a component module does not', () {
      expect(check('const a = 1;'), isEmpty);
      expect(check('const a = 1;', page: true), [contains('LAHG1011')]);
      expect(
        check(
          "export const routes = [{route: '/a', file: 'b.lah'}];",
          page: true,
        ),
        isEmpty,
      );
    });

    test('an invalid route declaration', () {
      expect(check('export const route = 1;\nexport default 1;'), [
        startsWith('1:22 '),
      ]);
    });

    test('names are resolved in their scope', () {
      expect(
        check(
          'function a() { const x = 1; return x; }\n'
          'function b(y) { return x + y; }\n'
          'export default a;',
        ),
        ['2:24 LAHG1009 undefined name "x"'],
      );
    });

    test('a script is reported, unless it holds data', () {
      expect(
        check('''
function P({ src, k }) {
  return (
    <main>
      <script src="/own.js" defer />
      <script>{'go()'}</script>
      <script src={src} />
      <script async src="https://a.example/x.js" />
      <script src="//b.example/y.js" />
      <script type="application/ld+json">{'{}'}</script>
      <script src={`https://c.example/js?key=\${k}`} />
      <script src={'https://d.example/js?key=' + k + '&v=1'} />
      <script src={`/own.js?v=\${k}`} />
      <script src={`\${k}//e.example/js`} />
    </main>
  );
}
export default P;
'''),
        [
          for (final line in [4, 5, 6])
            '$line:8 LAHG2004 an application has no JavaScript of its own',
          '7:8 LAHG2004 script of another site: https://a.example/x.js',
          '8:8 LAHG2004 script of another site: //b.example/y.js',
          '10:8 LAHG2004 script of another site: https://c.example/js?key=',
          '11:8 LAHG2004 script of another site: https://d.example/js?key=',
          for (final line in [12, 13])
            '$line:8 LAHG2004 an application has no JavaScript of its own',
        ],
      );
    });

    test('only the script of another site is no error', () {
      final path = write(
        'views/p.lah',
        'export default () => <p onclick="go()"><script src="/a.js" />'
            '<script src="https://a.example/x.js" /></p>;',
      );
      expect(project.check(path).map((d) => d.isError), [true, true, false]);
    });

    test('and so is an attribute that is one', () {
      expect(
        check('''
function P({ go }) {
  return (
    <main onClick={() => go}>
      <button onclick="go()">a</button>
      <button onClick="go()">b</button>
      <a href="JavaScript:go()">c</a>
      <a href="/javascript:" title="onclick">d</a>
      <Other onSave="text" />
    </main>
  );
}
function Other({ onSave }) { return <p>{onSave}</p>; }
export default P;
'''),
        [
          for (final (place, name) in [
            ('4:15', 'onclick'),
            ('5:15', 'onClick'),
            ('6:10', 'href'),
          ])
            '$place LAHG2004 an application has no JavaScript of its own, '
                'as in $name="…"',
        ],
      );
    });

    test('a component or a page that is no .lah file is an error', () {
      final jsx = write('a.jsx', 'export default () => 1;');
      final html = write('b.html', '<p>b</p>');
      for (final file in [jsx, html]) {
        final found = project.check(file, page: true).single;
        expect(found.code, LahgErrorCodes.foreignCode);
        expect(found.isError, isTrue);
        expect(found.file, file);
        expect(found.suggestion, contains('.lah'));
      }
      for (final path in [
        'A.JSX',
        'a.Html',
        'a.htm',
        'a.js',
        'a.mjs',
        'a.cjs',
      ]) {
        expect(foreignFile(path)?.isError, isTrue, reason: path);
      }
      expect(foreignFile('data/a.json'), isNull);
      expect(foreignFile('jsx/html.lah'), isNull);
      expect(foreignFile('styles/site.css'), isNull);
      expect(foreignFile('views/index.lah'), isNull);
    });

    test('and so is an import of one, where it is written', () {
      write('views/card.jsx', 'export default () => 1;');
      expect(
        check("""
import Card from './card.jsx';
import Gone from './gone.jsx';
export default () => <Card><Gone/></Card>;
"""),
        [
          '1:18 LAHG2004 components are .lah files, not .jsx',
          '2:18 LAHG1014 module not found: ./gone.jsx',
        ],
      );
    });
  });

  group('tries a page', () {
    const early =
        'what a component returns depends on {n > 2}, which is decided once, '
        'on the server: return one element, and put the condition into it';

    test('and tells what will do nothing in the browser', () {
      expect(
        check('''
function Page() {
  const [n, setN] = useState(0);
  useEffect(() => { setN(n + 1); }, [n]);
  if (n > 2) return <b>done</b>;
  return <button onClick={() => { for (const x of [1]) setN(x); }}>{n}</button>;
}
export default Page;
'''),
        [
          startsWith('3:3 LAHG2001 useEffect(…) changes the state on the'),
          '4:7 LAHG2001 $early',
          startsWith('5:27 LAHG2001 event handler onClick does something'),
        ],
      );
    });

    test('and tells what cycle does not take', () {
      List<String> finds(String line) => check(
        'function Page({ group, name }, cycle) {\n'
        "  const [t, setT] = useState('');\n"
        '  $line\n'
        '  return <p onClick={() => setT(1)}>{t}</p>;\n'
        '}\n'
        'export default Page;\n',
      );

      expect(finds("const a = cycle.action('t.add', { relod: ['t.list'] });"), [
        '3:13 LAHG1018 cycle.action(\'t.add\', …) has no option "relod": '
            'it takes data, reset, reload, open and expect',
      ]);
      expect(finds("const a = cycle.action('add a task');"), [
        startsWith('3:13 LAHG1018 cycle.action() takes the name'),
      ]);
      expect(finds("const a = cycle.query('t.list', [1]);"), [
        startsWith("3:13 LAHG1018 cycle.query('t.list', …) takes an object"),
      ]);
      expect(finds("const a = cycle.action('t.add'); a.run({});"), [
        contains(' LAHG1018 run() of cycle.action('),
      ]);
      for (final (call, says) in [
        ("push('/a')", 'cycle.navigator has no "push"'),
        ("to('/a/:id')", 'cycle.navigator.to() needs a value for ":id"'),
        ('setQuery([1])', 'cycle.navigator.setQuery() takes an object of'),
        ("to('https://a.test')", 'cycle.navigator.to() takes an address of'),
      ]) {
        expect(
          finds('return <b onClick={() => cycle.navigator.$call}>{t}</b>;'),
          [contains('LAHG1018 $says')],
        );
      }
      for (final fine in [
        "return <b onClick={() => cycle.navigator.to('/a/:id', { id: name })}>{t}</b>;",
        'return <b onClick={() => cycle.navigator.to(name)}>{t}</b>;',
        'return <b onClick={() => cycle.navigator.setQuery({ by: name, page: null })}>{t}</b>;',
        "const a = cycle.action('t.add', { data: setT, reload: 't.list' });",
        "const a = cycle.action('t.add', { reload: ['t.list'], reset: ['t'] });",
        "const a = cycle.action('t.add', { open: '/t/:id' });",
        "const a = cycle.action('t.add', { open: name });",
        // Known only with the data of the page.
        'const a = cycle.action(name);',
        'const a = cycle.action(`\${group}.add`);',
        "const a = cycle.action('t.add', { reload: [name], reset: name });",
        'const a = cycle.action(`\${group}.add`, { reload: `\${group}.list` });',
        'const a = cycle.query(`\${group}.list`, { page: name });',
      ]) {
        expect(finds(fine), isEmpty, reason: fine);
      }
    });

    test('and tells it of the component that has it, once', () {
      write('add.lah', '''
function Add({ to }, cycle) {
  const add = cycle.action('t.add', { on: to });
  return <b>{add.status}</b>;
}
export default Add;
''');
      final add = '${LahgRuntime.normalizePath(root.absolute.path)}/add.lah';
      final page = write('views/p.lah', '''
import Add from '../add.lah';
function Other(props, cycle) {
  const a = cycle.action('t.add', 1);
  return <b/>;
}
function Page() { return <p><Add to={1} /><Add to={2} /><Other /></p>; }
export default Page;
''');
      expect(project.check(page).map((d) => '${d.file} ${d.line} ${d.code}'), [
        '$page 3 LAHG1018',
        '$add 2 LAHG1018',
      ]);
    });

    test('and tells what is wrong with shared state', () {
      List<String> finds(String first, String second) => check(
        'function Other(props, cycle) {\n'
        '  const b = cycle.state($second);\n'
        '  return <i>{b.value}</i>;\n'
        '}\n'
        'function Page({ start }, cycle) {\n'
        '  const a = cycle.state($first);\n'
        '  return <p>{a.value}<Other /></p>;\n'
        '}\n'
        'export default Page;\n',
      );

      expect(finds("1, { share: 'a' }", "1, { share: 'a' }"), isEmpty);
      expect(finds("1, { shared: 'a' }", '1'), [
        contains('LAHG1018 cycle.state() has no option "shared"'),
      ]);
      expect(finds("1, { share: 'a' }", "2, { share: 'a' }"), [
        allOf(startsWith('2:'), contains('has another first value')),
      ]);
      expect(finds("1, { share: 'panelOpen' }", "1, { share: 'panelOpne' }"), [
        contains('did you mean "'),
      ]);
      expect(finds('1, { keep: true }', '1'), [
        contains('LAHG1018 cycle.state(): keep needs share'),
      ]);
      expect(finds("1, { share: 'a', keep: true }", '1'), isEmpty);
      // Known only with the data of the page.
      expect(finds('1, { share: start, keep: true }', '1'), isEmpty);
      expect(finds("start, { share: 'a' }", "1, { share: 'a' }"), isEmpty);
      expect(finds('1, { share: start }', "1, { share: 'a' }"), isEmpty);
      expect(finds('1, { share: `a-\${start}` }', '1'), isEmpty);
    });

    test('again, also after two changes at the same time', () {
      final time = DateTime(2026, 1, 2, 3, 4, 5);
      List<String> finds(String options) {
        final file = write(
          'views/p.lah',
          'function Page(props, cycle) {\n'
              '  const a = cycle.state(1, $options);\n'
              '  return <p>{a.value}</p>;\n'
              '}\n'
              'export default Page;\n',
        );
        File(file).setLastModifiedSync(time);
        return [for (final found in project.check(file)) found.message];
      }

      expect(finds("{ shared: 'a' }"), hasLength(1));
      expect(finds("{ share: 'a' }"), isEmpty);
    });

    test('and tells of a reset that names no state', () {
      expect(
        check('''
function Page(props, cycle) {
  const [title, setTitle] = useState('');
  const add = cycle.action('t.add', { reset: ['titel'] });
  return <button onClick={() => add.run({ title })}>{title}</button>;
}
export default Page;
'''),
        [contains('LAHG1018 cycle.action(\'t.add\', …): reset names "titel"')],
      );
    });

    test('although its data is missing', () {
      write('card.lah', '''
function Card({ of }) {
  const [n, setN] = useState(of.count);
  if (n > 2) return <b/>;
  return <i onClick={() => setN(3)}>{of.name.toUpperCase()} {n}</i>;
}
export default Card;
''');
      final card = '${LahgRuntime.normalizePath(root.absolute.path)}/card.lah';
      Matcher finds(String page) => isA<String>().having(
        (body) => project
            .check(
              write(
                'views/p.lah',
                "import Card from '../card.lah';\n"
                    "const fail = () => { throw 'no data'; };\n"
                    'function Fails() { return fail(); }\n'
                    'function Page({ data, all, user }) { return $body; }\n'
                    'export default Page;',
              ),
            )
            .map((d) => '${d.file} ${d.message}'),
        page,
        ['$card $early'],
      );
      expect('<p><Card of={data} /></p>', finds('used directly'));
      expect('<p>{all.map((x) => <Card of={x} />)}</p>', finds('in a list'));
      expect('<p>{user && <Card of={user} />}</p>', finds('when there is'));
      expect(
        '<p>{user ? <b>{user.name}</b> : <Card of={1} />}</p>',
        finds('or not'),
      );
      expect('<p><Fails /><Card of={1} /></p>', finds('next to a failure'));
      expect(project.check(card).map((d) => d.message), [early]);
    });

    test('that uses itself without an end', () {
      expect(
        check('''
function Tree({ node }) {
  return <ul>{node.left.map((n) => <Tree node={n} />)}{node.right.map((n) => <Tree node={n} />)}</ul>;
}
export default Tree;
'''),
        isEmpty,
      );
    });

    test('as it is in the editor', () {
      const before = 'export default () => <p>1</p>;';
      final card = write('card.lah', before);
      final page = write(
        'views/p.lah',
        "import Card from '../card.lah';\n"
            'export default () => <div><Card /></div>;',
      );
      expect(project.check(page), isEmpty);
      project.edit(
        card,
        'export default () => { const [n, setN] = useState(0); '
        'if (n > 2) return <b/>; return <i onClick={() => setN(1)}>{n}</i>; };',
      );
      expect(project.check(page).single.message, early);
      project.discard(card);
      expect(project.check(page), isEmpty);
    });

    test('only when it can be loaded', () {
      expect(
        check(
          "import X from './gone.lah';\n"
          'function Page() { const [n] = useState(0); '
          'if (n > 2) return <X/>; return <b/>; }\nexport default Page;',
        ).single,
        contains('module not found'),
      );
    });
  });

  test('knows what a page is made of', () {
    final css = write('a.css', '');
    final c = write('c.lah', "import './a.css';\nimport P from './p.lah';");
    final page = write('p.lah', "import { c } from './c.lah';");
    expect(project.closureOf(page), {page, c, css});
    expect(project.closureOf(css), {css});
  });

  test('follows files as they change, and edits before they are saved', () {
    final path = write('views/p.lah', 'nope;');
    expect(project.check(path), hasLength(1));
    project.edit(path, '1;');
    expect(project.check(path), isEmpty);
    project.discard(path);
    expect(project.check(path), hasLength(1));
    write('views/p.lah', '11;');
    expect(project.check(path), isEmpty);
    File(path).deleteSync();
    expect(project.check(path).single.message, 'file not found');
  });

  group('definition', () {
    test('goes through imports to where a name is declared', () {
      final card = write(
        'card.lah',
        'const Card = () => 1;\nexport default Card;',
      );
      write(
        'all.lah',
        "import Card from './card.lah';\nexport const other = Card;",
      );
      final page = write(
        'p.lah',
        "import { Card as C } from './all.lah';\nexport default C;",
      );
      final names = project.module(page)!.names!;
      final reference = names.referenceAt(
        names.references.single.span.start.offset,
      )!;
      final target = definitionOf(project, page, reference.declaration!);
      expect(target.path, card);
      expect(target.span!.start.toString(), '1:7');
    });

    test('from a list of exports, and to a default function', () {
      final card = write(
        'card.lah',
        'export default function Card() { return 1; }',
      );
      final page = write(
        'p.lah',
        "import Card from './card.lah';\nexport { Card, Card as C };",
      );
      final names = project.module(page)!.names!;
      expect(names.references.map((r) => r.span.start.toString()), [
        '2:16',
        '2:10',
      ]);
      for (final reference in names.references) {
        final target = definitionOf(project, page, reference.declaration!);
        expect(target.path, card);
        expect(target.span!.start.toString(), '1:25');
      }
      expect(project.module(card)!.names!.references, isEmpty);
    });
  });

  test('exports of another module lead to where they are made', () {
    final card = write(
      'card.lah',
      'const Card = () => 1;\nexport const size = 1;\nexport default Card;',
    );
    write(
      'all.lah',
      "export { default as Card, size as width } from './card.lah';\n"
          "export { default } from './card.lah';",
    );
    final page = write(
      'p.lah',
      "import Main, { Card, width } from './all.lah';\n"
          'export default () => <Main>{width}<Card /></Main>;',
    );
    final names = project.module(page)!.names!;
    String place(String name) {
      final found = definitionOf(
        project,
        page,
        names.module.declarations[name]!,
      );
      expect(found.path, card);
      return '${found.name} ${found.span!.start}';
    }

    expect(place('Card'), 'Card 1:7');
    expect(place('Main'), 'Card 1:7');
    expect(place('width'), 'size 2:14');
  });

  group('completion', () {
    test('in exports of another module', () {
      write(
        'views/parts.lah',
        'export const Head = 1;\nexport const Foot = 1;',
      );
      List<String> at(String text) {
        final offset = text.indexOf('|');
        final source = text.replaceFirst('|', '');
        return [
          for (final s in completionsAt(
            project,
            write('views/p.lah', source),
            source,
            offset,
          ))
            s.insert,
        ];
      }

      expect(at("export { | } from './parts.lah';"), ['Head', 'Foot']);
      expect(at("export { Head, F| } from './parts.lah';"), ['Foot']);
      expect(at("export { Head } from './|';"), contains('parts.lah'));
      // This module's own names.
      expect(at('const own = 1;\nexport { | };'), isNot(contains('Head')));
    });

    List<Suggestion> suggestions(String text) {
      final offset = text.indexOf('|');
      final source = text.replaceFirst('|', '');
      final path = write('views/p.lah', source);
      // As in an editor, names come from the last text that parsed.
      final names = project
          .module(
            write('views/q.lah', '''
import Card from './card.lah';
const total = 1;
function Page({ user }) {
  return <p>{user}{total}<Card/></p>;
}
export default Page;
'''),
          )!
          .names;
      return [
        for (final s in completionsAt(
          project,
          path,
          source,
          offset,
          names: names,
        ))
          s,
      ];
    }

    List<String> at(String text) => [
      for (final suggestion in suggestions(text)) suggestion.insert,
    ];

    /// What picking [label] at `|` of [text] writes.
    String? picked(String label, String text) {
      final found = suggestions(text).singleWhere((s) => s.label == label);
      return found.snippet ?? found.insert;
    }

    setUp(
      () => write(
        'views/card.lah',
        'export default Card;\nfunction Card({ title, size, children }) { return 1; }',
      ),
    );

    test('tags and components', () {
      expect(at('<|'), containsAll(['Card', 'Page', 'div']));
      expect(at('<Ca|'), isNot(contains('total')));
    });

    test('what Math has', () {
      expect(at('const a = Math.|'), [
        'abs',
        'ceil',
        'floor',
        'max',
        'min',
        'round',
      ]);
      expect(at('const a = Ma|'), contains('Math'));
      expect(at("const Math = 'a'; const b = Math.|"), contains('trim'));
    });

    test('attributes, only inside a tag', () {
      expect(
        at('<input |'),
        containsAll(['type=""', 'required', 'onChange={}']),
      );
      expect(at('<a onClick={() => { a > b; }} |'), contains('href=""'));
      expect(at('<a href="x>y" |'), contains('rel=""'));
      expect(at('<a> |'), isNot(contains('href=""')));
      expect(at('<a href={|'), isNot(contains('rel=""')));
    });

    test("a component's props", () {
      expect(at('<Card |'), ['title=""', 'size={}']);
    });

    group('what is needed', () {
      setUp(
        () => write('views/card.lah', '''
import { named, oneOf, required } from './check.lah';
const sizes = ['small', 'large'];
function Card({ size = 'small', onClose, items, open, title, name, id = name, children, ...rest }) {
  oneOf('Card', 'size', size, sizes);
  required('Card', 'title', title);
  required('Card', 'items', items);
  required('Card', 'name or id', id);
  return 1;
}
export default Card;
'''),
      );

      test('is written with the tag', () {
        expect(picked('img', '<i|'), r'img src="$1" alt="$2" />');
        expect(picked('a', 'return <p><|'), r'a href="$1">$0</a>');
        expect(
          picked('button', '<|'),
          r'button type="${1|button,submit,reset|}">$0</button>',
        );
        expect(picked('div', '<|'), 'div');
        expect(
          picked('Card', '<Ca|'),
          r'Card items={$1} open={$2} title="$3" name="$4" />',
        );
        expect(picked('Page', '<|'), 'Page');
      });

      test('can be the content, or a name for who does not see it', () {
        write('views/card.lah', '''
function Card({ children, ...rest }) { named('Card', children, rest); return 1; }
export default Card;
''');
        expect(picked('Card', '<|'), r'Card>$0</Card>');
        write('views/card.lah', '''
function Card({ open, ...rest }) { named('Card', null, rest); return 1; }
export default Card;
''');
        expect(picked('Card', '<|'), r'Card open={$1} aria-label="$2" />');
        expect(at('<Card |'), ['aria-label=""', 'open={}']);
      });

      test('is not written into a tag that is there', () {
        for (final there in ['<i| src="a" />', '<i|>', '<i|\n  alt="" />']) {
          expect(picked('img', there), 'img', reason: there);
        }
        expect(picked('img', '<p>\n  <i|\n</p>'), startsWith('img src='));
      });

      test('comes first, and what is there not again', () {
        final card = suggestions('<Card size="small" |  items={[]} />');
        expect(
          [for (final s in card) '${s.label} ${s.detail}'],
          [
            'title required', 'name required', 'onClose null', 'open null', //
            'id null',
          ],
        );
        expect([for (final s in card) s.isFirst].take(3), [true, true, false]);
        final img = at('<img src="a" |>');
        expect(img.first, 'alt=""');
        expect(img, isNot(contains('src=""')));
        // Another name for a value keeps the value.
        expect(picked('srcSet', '<img src|="a" />'), 'srcSet');
      });

      test('offers what a value may be', () {
        expect(picked('size', '<Card |'), r'size="${1|small,large|}"');
        expect(picked('loading', '<img |'), r'loading="${1|lazy,eager|}"');
        expect(picked('style', '<img |'), r'style={{ $1 }}');
        expect(picked('onClick', '<img |'), r'onClick={$1}');
      });
    });

    test('the tag to close', () {
      expect(at('<main><p>a</|'), ['p>']);
      expect(at('<main><p>a</p></ma|>'), ['main']);
      expect(at('<><p>a</p></|'), ['>']);
      expect(at('</|'), isEmpty);
    });

    test('nothing where no name belongs', () {
      for (final text in [
        '<a title="|', "cycle.query('|", '<p>Hello |', '// |', '<a href=|', //
      ]) {
        expect(at(text), isEmpty, reason: text);
      }
    });

    test('names in scope', () {
      expect(
        at('const total = 1; |'),
        containsAll(['total', 'useState', 'const']),
      );
      expect(at('a.b|'), isEmpty);
    });

    test('what cycle has', () {
      expect(at('const a = cycle.|'), containsAll(['state', 'navigator']));
      expect(at('<b onClick={() => cycle.na|'), contains('navigator'));
      expect(at('cycle.navigator.|'), ['to', 'replace', 'back', 'setQuery']);
      expect(at('bicycle.|'), isEmpty);
      expect(at('cycle.|'), containsAll(['element', 'on', 'after', 'every']));
      expect(at('cycle.window.|'), containsAll(['width', 'scrollTo', 'copy']));
      expect(
        at('const box = cycle.element(); const go = () => box.|'),
        containsAll(['focus', 'placeBy', 'find', 'isOpen']),
      );
      expect(at('<p |'), containsAll(['onPointerDown={}', 'onDrop={}']));
    });

    test('what a value has', () {
      expect(at('const n = cycle.state(1); n.|'), ['value', 'set', 'update']);
      expect(at('const n = cycle.state(1);\nn.value.|'), contains('toFixed'));
      expect(at("const n = cycle.state('');\nn?.value.|"), contains('trim'));
      expect(
        at("const q = cycle.query('a', { b: 1 });\nreturn <p>{q.|"),
        allOf(containsAll(['data', 'isBusy']), isNot(contains('run'))),
      );
      expect(at("const q = cycle.query('a')\nq.error.|"), contains('message'));
      expect(at('const q = cycle.query(a); q.data.|'), isEmpty);
      expect(
        at("const a = cycle.action('a'); a.|"),
        containsAll(['run', 'of']),
      );
      expect(at('const u = { name: "a", at: { x: 1 } }; u.|'), ['name', 'at']);
      expect(at('const u = { name: "a", at: { x: 1 } }; u.at.|'), ['x']);
      expect(at('const [u, setU] = useState({ name: 1 }); u.|'), ['name']);
      expect(at('const a = { b: 1 }; const c = a; c.|'), ['b']);
      expect(at('const a = a; a.|'), isEmpty);
      expect(at('const a = cycle.state(|'), isNot(contains('value')));
      expect(at('const l = [1];\nl\n  .|'), contains('map'));
      expect(at('f().|'), isEmpty);
      expect(at('unknown.|'), isEmpty);
    });

    group('values', () {
      test('of HTML', () {
        expect(at('<input type="|'), containsAll(['email', 'password']));
        expect(at('<button type="su|"'), ['button', 'submit', 'reset']);
        expect(at("<input type={shown ? 'text' : '|"), contains('password'));
        expect(at("<input type={f('|"), isEmpty);
        expect(at('<p aria-hidden="|'), ['true', 'false']);
        expect(at('<a rel="noopener |'), isNot(contains('noopener')));
        expect(at('<input name="|'), isEmpty);
      });

      test('of a component, as it says itself', () {
        write('views/card.lah', '''
const Card = ({ size, tone, title }) => {
  oneOf('Card', 'size', size, ['small', 'large']);
  return 1;
};
export default Card;
''');
        expect(at('<Card size="|'), ['small', 'large']);
        expect(at('<Card title="|'), isEmpty);
      });

      test('are ids of the file', () {
        expect(
          at('<main><input id="name" /><p id="hint" /><label htmlFor="|'),
          ['name', 'hint'],
        );
      });

      test('are classes of the stylesheets', () {
        write('styles/site.css', '''
/* .no */ @import url(x.css);
.card, .card-title:hover > a.link { margin: .5em; background: url(a.png) }
@media (width > 1.5em) { .wide { color: red } }
''');
        // Nothing is imported: all there are.
        expect(at('<p className="|'), ['card', 'card-title', 'link', 'wide']);
        write('build/old.css', '.old {}');
        expect(at('<p className="card li|'), ['card-title', 'link', 'wide']);
        expect(at("<p className={on ? '|"), contains('wide'));
        write('views/own.css', '.own {}');
        write(
          'views/card.lah',
          "import './own.css';\nexport default () => 1;\n",
        );
        expect(at('<p className="|'), ['own']);
      });

      test('are properties of a style', () {
        expect(at('<p style={{ |'), containsAll(['color: ', 'fontSize: ']));
        expect(at('<p style={{ color: 1, |'), isNot(contains('color: ')));
        expect(at('<p style={{ col|: 1 }} />'), contains('color'));
        expect(at('<p style={{ color: |'), contains('total'));
      });
    });

    test('what an event has', () {
      expect(
        at('<input onInput={(e) => e.|'),
        containsAll(['target', 'preventDefault', 'key']),
      );
      expect(
        at('<input onInput={(ev) => t.value = ev.target.|'),
        containsAll(['value', 'checked', 'focus']),
      );
      expect(at('const go = (e) => {\n  e.|'), contains('target'));
      // A component calls its handlers with anything.
      expect(at('<Menu onSelect={(id) => id.|'), isEmpty);
    });

    test('what a row has', () {
      const rows = "const l = cycle.state([{ id: 1, name: 'a' }]);\n";
      expect(at('${rows}return <p>{l.value.map((r) => r.|'), ['id', 'name']);
      expect(at('${rows}l.value.filter((r, i) => i.|'), contains('toFixed'));
      expect(at('${rows}const r = { a: 1 };\nl.value.map((r) => r.id);\nr.|'), [
        'a',
      ]);
    });

    test('of texts, lists and numbers is what the language has', () {
      final page = File('../../docs/language.md').readAsStringSync();
      for (final (members, kind) in [
        (plainMembers[0], 'on texts'),
        (plainMembers[1], 'on lists'),
        (plainMembers[2], 'on numbers'),
        (mathMembers, 'of `Math`'),
      ]) {
        final row = RegExp('\\| $kind \\| (.*) \\|').firstMatch(page)![1]!;
        expect(members.keys.toSet(), {
          for (final name in RegExp(r'`(\w+)`').allMatches(row)) name[1],
        }, reason: kind);
      }
    });

    group('a component that is not imported', () {
      /// What [text] becomes when [label] is picked at `|`.
      String picked(String label, String text, {String path = 'views/p.lah'}) {
        final offset = text.indexOf('|');
        final source = text.replaceFirst('|', '');
        final file = write(path, source);
        final found = completionsAt(
          project,
          file,
          source,
          offset,
          names: project.module(file)?.names,
        ).singleWhere((s) => s.label == label);
        final import = found.import!;
        final start = source.lastIndexOf('<', offset) + 1;
        return source
            .replaceRange(start, offset, found.snippet ?? found.insert)
            .replaceRange(import.offset, import.offset, import.text);
      }

      List<String> offered(String path) => [
        for (final s in completionsAt(
          project,
          write(path, 'const a = <'),
          'const a = <',
          11,
        ))
          if (s.import != null) '${s.label} ${s.detail}',
      ];

      setUp(() {
        write('pubspec.yaml', '''
name: app
dependencies:
  kit:
    path: ../kit
dev_dependencies:
  other: any
''');
        write('.dart_tool/package_config.json', '''
{"configVersion": 2, "packages": [
  {"name": "app", "rootUri": "../", "packageUri": "lib/"},
  {"name": "kit", "rootUri": "../.kit", "packageUri": "lib/"},
  {"name": "other", "rootUri": "../.other", "packageUri": "lib/"}
]}''');
        write('.kit/lib/forms/save.lah', '''
function Save({ label }) { required('Save', 'label', label); return 1; }
export default Save;
''');
        write(
          '.kit/lib/part.lah',
          '// @internal\nconst Part = () => 1;\nexport default Part;',
        );
        write('.other/lib/other.lah', 'export const Other = () => 1;');
        write('components/side-bar.lah', 'export default () => 1;');
        write('components/parts.lah', '''
export const width = 1;
export function Head() { return 1; }
const Foot = () => 1;
function Hidden() { return 1; }
export { Foot };
''');
        write('views/_row.lah', 'const Row = () => 1;\nexport default Row;');
        write('views/home.lah', 'const Home = () => 1;\nexport default Home;');
        write('build/old.lah', 'export const Old = () => 1;');
      });

      test('is offered, from the application and what it depends on', () {
        expect(
          offered('views/p.lah'),
          unorderedEquals([
            "Head import from '../components/parts.lah'",
            "Foot import from '../components/parts.lah'",
            "SideBar import from '../components/side-bar.lah'",
            "Row import from './_row.lah'",
            "Save import from 'package:kit/forms/save.lah'",
          ]),
        );
      });

      test('is not offered where it imports that file itself', () {
        write(
          'components/side-bar.lah',
          "import { Head } from './parts.lah';\nexport default () => <Head />;",
        );
        expect(
          offered('components/parts.lah').where((s) => s.startsWith('Side')),
          isEmpty,
        );
      });

      test('is imported, after the other imports', () {
        expect(
          picked(
            'Save',
            "import './a.css';\nimport B from './b.lah';\n\nconst a = <Sa|",
          ),
          "import './a.css';\nimport B from './b.lah';\n"
          "import Save from 'package:kit/forms/save.lah';\n\n"
          r'const a = <Save label="$1" />',
        );
        expect(
          picked('SideBar', 'const a = <|', path: 'components/x.lah'),
          "import SideBar from './side-bar.lah';\n\nconst a = <SideBar",
        );
        expect(
          picked('Head', "import './a.css'\r\nconst a = <|"),
          "import './a.css'\r\n"
          "import { Head } from '../components/parts.lah';\r\nconst a = <Head",
        );
      });

      test('joins the import of its module', () {
        const from = "from '../components/parts.lah';\nconst a = <";
        for (final (before, after) in [
          ('{ width }', '{ width, Head }'),
          ('{ width, }', '{ width, Head }'),
          ('{}', '{ Head }'),
          ('{\n  width,\n}', '{\n  width, Head\n}'),
          ('Parts', 'Parts, { Head }'),
        ]) {
          expect(
            picked('Head', 'import $before $from|'),
            'import $after ${from}Head',
            reason: before,
          );
        }
        write(
          'components/parts.lah',
          'export const Foot = () => 1;\nconst Parts = () => 1;\nexport default Parts;',
        );
        expect(
          picked('Parts', 'import { Foot } $from|'),
          'import Parts, { Foot } ${from}Parts',
        );
      });

      test('is not offered when it has another name already', () {
        final file = write(
          'views/p.lah',
          "import S from 'package:kit/forms/save.lah';\nconst a = <S />;",
        );
        final text = File(file).readAsStringSync();
        final labels = [
          for (final s in completionsAt(
            project,
            file,
            text,
            text.indexOf('<') + 1,
            names: project.module(file)!.names,
          ))
            s.label,
        ];
        expect(labels, contains('S'));
        expect(labels, isNot(contains('Save')));
      });

      test('is found by its path, and by its name', () {
        expect(at("import A from '|"), ['./', '../', 'package:kit/']);
        expect(at("import A from 'package:|"), ['kit/']);
        expect(at("import A from 'package:kit/|"), ['forms/', 'part.lah']);
        expect(at("import A from 'package:kit/forms/|"), ['save.lah']);
        expect(at("import A from 'package:kit/../|"), isEmpty);
        expect(at("import A from 'package:no/|"), isEmpty);
        expect(at("import { Foot, | } from '../components/parts.lah';"), [
          'width',
          'Head',
        ]);
        expect(at("import { He|, Foot } from '../components/parts.lah';"), [
          'width',
          'Head',
        ]);
        expect(at('import { |'), isEmpty);
        expect(at('import |'), isEmpty);
      });
    });

    test('files to import', () {
      write('components/a.lah', '');
      write('components/a.dart', '');
      expect(at("import A from './|"), ['card.lah', 'q.lah']);
      expect(at("import A from '../components/|"), ['a.lah']);
      expect(at("import A from '|"), ['./', '../']);
    });
  });
}
