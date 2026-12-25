import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_language_server/analysis.dart';
import 'package:test/test.dart';

void main() {
  late Directory root;
  late LahgProject project;

  String write(String path, String text) {
    final file = File('${root.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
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
        'components/card.jsx',
        'export function Card({ title }) { return <b>{title}</b>; }',
      );
      expect(
        check('''
import './style.css';
import { Card as C } from '../components/card.jsx';

const Theme = createContext('x');
const box = css`color: red;`;

function Page({ items, ...rest }, cycle) {
  const [open, setOpen] = useState(false);
  let total = 0;
  for (const item of items) { total += item.n; }
  for (let i = 0; i < 3; i++) { total += i; }
  try { helper(total); } catch (e) { total = e; }
  useEffect(() => { document.title = 'x'; }, []);
  return (
    <Theme.Provider value={rest}>
      <title>{`Total \${total}`}</title>
      <C title={box} />
      <button onClick={(e) => { setOpen(!open); rpc('a', { id: event.id }); }}>x</button>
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
      write('views/style.jsx', 'export function A() { return null; }');
      expect(
        check('''
import X from './gone.jsx';
import Y, { A, B } from './style.jsx';
import './gone.css';
import Z from 'package:nope/z.lah';
function P() {
  return <Card a={b}>{A}{X}{Y}{B}</Card>;
}
export default P;
'''),
        [
          '1:15 LAHG1014 module not found: ./gone.jsx',
          '2:8 LAHG1011 ./style.jsx has no default export',
          '2:16 LAHG1015 ./style.jsx has no export "B"',
          '3:8 LAHG1014 stylesheet not found: ./gone.css',
          '4:8 LAHG2003 unused import "Z"',
          startsWith('4:15 LAHG1014 cannot resolve "package:nope/z.lah"'),
          '6:11 LAHG1009 undefined name "Card"',
          '6:19 LAHG1009 undefined name "b"',
        ],
      );
    });

    test('a module that does not parse has that one problem', () {
      expect(check('function P() {\n  return <p>;\n}'), [
        startsWith('3:2 LAHG1002 missing closing tag'),
      ]);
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

    test('a skeleton names its modules', () {
      write('views/card.jsx', 'export default () => 1;');
      final page = write(
        'views/old.html',
        '<div module="card.jsx"></div><p module="gone.jsx"></p>',
      );
      expect(project.check(page).map((d) => d.message), [
        'module not found: gone.jsx',
      ]);
      expect(project.importsOf(page), hasLength(2));
    });
  });

  test('knows what a page is made of', () {
    final css = write('a.css', '');
    final c = write('c.jsx', "import './a.css';\nimport P from './p.lah';");
    final page = write('p.lah', "import { c } from './c.jsx';");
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
        'card.jsx',
        'const Card = () => 1;\nexport default Card;',
      );
      write(
        'all.jsx',
        "import Card from './card.jsx';\nexport const other = Card;",
      );
      final page = write(
        'p.lah',
        "import { Card as C } from './all.jsx';\nexport default C;",
      );
      final names = project.module(page)!.names!;
      final reference = names.referenceAt(
        names.references.single.span.start.offset,
      )!;
      final target = definitionOf(project, page, reference.declaration!);
      expect(target.path, card);
      expect(target.span!.start.toString(), '1:7');
    });
  });

  group('completion', () {
    List<String> at(String text) {
      final offset = text.indexOf('|');
      final source = text.replaceFirst('|', '');
      final path = write('views/p.lah', source);
      // As in an editor, names come from the last text that parsed.
      final names = project
          .module(
            write('views/q.lah', '''
import Card from './card.jsx';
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
          s.insert,
      ];
    }

    setUp(
      () => write(
        'views/card.jsx',
        'export default Card;\nfunction Card({ title, size, children }) { return 1; }',
      ),
    );

    test('tags and components', () {
      expect(at('<|'), containsAll(['Card', 'Page', 'div']));
      expect(at('<Ca|'), isNot(contains('total')));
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
      expect(at('<Card |'), ['title={}', 'size={}']);
    });

    test('names in scope', () {
      expect(
        at('const total = 1; |'),
        containsAll(['total', 'useState', 'const']),
      );
      expect(at('a.b|'), isEmpty);
    });

    test('files to import', () {
      write('components/a.jsx', '');
      write('components/a.dart', '');
      expect(at("import A from './|"), ['card.jsx', 'q.lah']);
      expect(at("import A from '../components/|"), ['a.jsx']);
      expect(at("import A from '|"), ['./', '../']);
    });
  });
}
