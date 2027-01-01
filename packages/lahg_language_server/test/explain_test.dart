import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_language_server/analysis.dart';
import 'package:lahg_language_server/src/explain.dart';
import 'package:test/test.dart';

const _menu = r'''
import { oneOf, required } from './check.lah';

const sides = ['start', 'end'];

// A button that opens a <menu>. `items` are { id, label }, and `onSelect` is
// told the `id` of the chosen one. Closes on Escape.
function Menu({ label, items, onSelect, id, side = 'start', onEnd = () => {}, ...rest }, cycle) {
  required('Menu', 'label', label);
  required('Menu', 'id or items', id || items);
  oneOf('Menu', 'side', side, sides);
  return <b>{label}</b>;
}
export default Menu;

/**
 * Two lines
 * of it.
 */
export const Foot = ({ note }) => <i>{note}</i>;

// About something else.

export function Head() { return <b />; }

// @internal Only for Menu.
export const width = 3;
''';

void main() {
  late Directory root;
  late LahgProject project;

  String write(String path, String text) {
    final file = File('${root.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(text);
    return LahgRuntime.normalizePath(file.absolute.path);
  }

  setUp(() {
    root = Directory.systemTemp.createTempSync('lahg_explain');
    project = LahgProject(root);
    write(
      'components/check.lah',
      'export function required() {}\nexport function oneOf() {}',
    );
    write('components/menu.lah', _menu);
  });
  tearDown(() => root.deleteSync(recursive: true));

  const imports =
      "import Menu, { Foot, Head, width } from '../components/menu.lah';\n";

  /// What is said at the `|` of [marked], with the word it is about.
  (String, String)? at(String marked) {
    final offset = marked.indexOf('|');
    final text = marked.replaceFirst('|', '');
    final file = write('views/p.lah', text);
    project.edit(file, text);
    final found = explanationAt(
      project,
      file,
      text,
      offset,
      names: project.module(file)?.names,
    );
    return found == null
        ? null
        : (text.substring(found.start, found.end), found.text);
  }

  test('a component is its parameters, its comment, and what it needs', () {
    const menu = '''
```lahg
function Menu({ label, items, onSelect, id, side = 'start', onEnd = () => {}, ...rest }, cycle)
```

A button that opens a \\<menu>. `items` are { id, label }, and `onSelect` is
told the `id` of the chosen one. Closes on Escape.

Needs `label`; `id` or `items`.

`side` is one of `'start'`, `'end'`.

*components/menu.lah*''';
    expect(at('${imports}const a = <Me|nu />;'), ('Menu', menu));
    expect(at('${imports}const a = <|Menu />;'), ('Menu', menu));
    expect(at('${imports}const a = <Menu></Menu|>;'), ('Menu', menu));
    expect(at('${imports}const a = Me|nu;'), ('Menu', menu));
    expect(at('import M|enu from "../components/menu.lah";'), ('Menu', menu));
  });

  test('a comment is that right above', () {
    expect(at('${imports}const a = <F|oot />;')?.$2, '''
```lahg
const Foot = ({ note })
```

Two lines
of it.

*components/menu.lah*''');
    expect(at('${imports}const a = <H|ead />;')?.$2, '''
```lahg
function Head()
```

*components/menu.lah*''');
    expect(at('${imports}const a = w|idth;')?.$2, '''
```lahg
const width = 3;
```

Only for Menu.

*components/menu.lah*''');
    expect(at('// One.\n//\n//     two\nconst a = 1;\nconst b = |a;')?.$2, '''
```lahg
const a = 1;
```

One.

    two''');
    expect(at('const a = 1; // one\nconst b = 2;\nconst c = |b;')?.$2, '''
```lahg
const b = 2;
```''');
  });

  test('a prop is what the component says about it', () {
    String? prop(String name) => at('${imports}const a = <Menu $name />;')?.$2;
    expect(prop('la|bel="a"'), '```lahg\nlabel\n```\n\n`Menu` needs it.');
    expect(
      prop('ite|ms={[]}'),
      '```lahg\nitems\n```\n\n`Menu` needs `id` or `items`.\n\n'
      '`items` are { id, label }, and `onSelect` is\n'
      'told the `id` of the chosen one.',
    );
    // That sentence is about the id of something else.
    expect(
      prop('i|d="a"'),
      '```lahg\nid\n```\n\n`Menu` needs `id` or `items`.',
    );
    expect(
      prop('si|de="end"'),
      "```lahg\nside = 'start'\n```\n\nIt is one of `'start'`, `'end'`.",
    );
    expect(prop('on|End={f}'), '```lahg\nonEnd = () => {}\n```');
    expect(prop('data|-x="a"'), isNull);
  });

  test('attributes of elements, where they are not plain HTML', () {
    expect(at('const a = <b k|ey={1} />;')?.$1, 'key');
    expect(at('const a = <b onEnter|View={f} />;')?.$2, contains('into view'));
    expect(at('const a = <b i|d="a" />;'), isNull);
  });

  test('what is after a dot', () {
    String page(String code) => 'function P({ a }, cycle) { $code }';
    expect(at(page('const s = cycle.st|ate(1);')), (
      'state',
      'a value that the page follows',
    ));
    expect(
      at(page('const s = cycle.state(1); const t = s.val|ue;'))?.$2,
      startsWith('what it holds'),
    );
    expect(at(page('a.na|me;')), isNull);
    expect(at(page('cy|cle.state(1);'))?.$2, contains('server functions'));
    expect(at(page('return |a;')), isNull);
  });

  test('what needs no import, unless the file has it', () {
    expect(at('const a = use|Id();')?.$2, 'An id that no other element has.');
    expect(at('const asset = 1;\nconst a = ass|et;')?.$2, contains('= 1;'));
    expect(at('const a = { use|Id: 1 };'), isNull);
    expect(builtinSummaries.keys.toSet(), builtinNames);
  });

  test('nothing in texts, comments and empty places', () {
    expect(at("${imports}const a = 'Me|nu';"), isNull);
    expect(at('$imports// Me|nu'), isNull);
    expect(at('${imports}const a = <b>Me|nu</b>;'), isNull);
    expect(at('|'), isNull);
    expect(at('const a = 1; |'), isNull);
    expect(at('${imports}const a = <Nobody|  />;'), isNull);
  });

  test('suggestions have the same', () {
    final text = '${imports}const a = <Menu  />;\nconst b = ;';
    final file = write('views/p.lah', text);
    final names = project
        .module(write('views/old.lah', '${imports}const a = <Menu />;'))!
        .names;
    String? of(String label, int offset) => completionsAt(
      project,
      file,
      text,
      offset,
      names: names,
    ).firstWhere((s) => s.label == label).explanation;

    expect(of('Menu', text.indexOf('<Menu') + 1), contains('opens a'));
    expect(of('side', text.indexOf('<Menu') + 6), contains("'end'"));
    expect(of('useId', text.length - 1), contains('An id'));
    expect(of('div', text.indexOf('<Menu') + 1), isNull);
  });

  test('a component that is not imported yet has one, too', () {
    final file = write('views/p.lah', 'const a = <');
    write('components/card.lah', '''
// A box.
export function Card() { return <b />; }''');
    final card = completionsAt(
      project,
      file,
      'const a = <',
      11,
    ).firstWhere((s) => s.label == 'Card');
    expect(card.explanation, contains('A box.'));
  });
}
