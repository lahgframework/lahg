/// Applications of a known size, generated so that every run measures the same
/// sources.
library;

import 'dart:io';

/// Writes [source] to [path] below [root].
void _write(Directory root, String path, String source) {
  File('${root.path}/$path')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(source);
}

/// A module graph of [modules] components plus one page per ten of them.
///
/// Component `i` imports `i ~/ 2` — a binary tree, so editing a leaf concerns
/// few modules and editing the root all of them.
void writeModuleGraph(Directory root, int modules) {
  for (var i = 0; i < modules; i++) {
    final parent = i == 0 ? null : (i - 1) ~/ 2;
    _write(root, 'components/part$i.lah', '''
${parent == null ? '' : "import { Part$parent } from './part$parent.lah';"}
import './part$i.css';

const label$i = 'Part ' + '$i';
const sizes$i = [1 + 1, 2 * 4, 8 + 8];

function describe$i(value) {
  if (value > 10) {
    return 'large';
  } else {
    return 'small';
  }
}

function Part$i({ title, items, children }) {
  const rows = items || [];
  return (
    <section className="part part-$i">
      <header><h2>{title}</h2><p>{label$i}</p></header>
      <ul>{rows.map((row, index) => <li key={index}>{index + 1}. {row}</li>)}</ul>
      <p className="note">This paragraph is the same on every page.</p>
      <footer data-kind={describe$i(rows.length)}>{children}</footer>
      ${parent == null ? '' : '<Part$parent title={label$i} />'}
    </section>
  );
}
''');
    _write(root, 'components/part$i.css', '''
/* Styles of part $i */
.part-$i {
  color: #223344;
  padding: 0px 8px;
}

.part-$i .note {
  margin: 0 0 0 0;
}
''');
  }
  for (var page = 0; page * 10 < modules; page++) {
    final part = modules - 1 - page;
    _write(root, 'views/page$page.lah', '''
import { Part$part } from '../components/part$part.lah';

function Page$page() {
  return (
    <main>
      <title>Page $page</title>
      <Part$part title="Page $page" items={['one', 'two', 'three']}>end</Part$part>
    </main>
  );
}

export default Page$page;
''');
  }
}

/// The pages rendered and served by the benchmarks.
void writePages(Directory root) {
  _write(root, 'views/static.lah', '''
import './site.css';

function Static() {
  return (
    <main className="page">
      <title>Static</title>
      ${[for (var i = 0; i < 40; i++) '''
      <article className="card">
        <h2>Article $i</h2>
        <p>Text that never changes &mdash; the same words for every visitor.</p>
        <ul><li>First</li><li>Second</li><li>Third</li></ul>
        <a href="/article/$i">Read more</a>
      </article>'''].join('\n')}
    </main>
  );
}

export default Static;
''');
  _write(root, 'views/site.css', '''
${[for (var i = 0; i < 60; i++) '''
/* Rule $i */
.rule-$i > .child:hover {
  margin: 0px auto;
  background-color: #ffffff;
}
'''].join('\n')}
''');
  _write(root, 'views/dynamic.lah', '''
import './site.css';

function Row({ row }) {
  return (
    <tr className={row.id % 2 === 0 ? 'even' : 'odd'}>
      <td>{row.id}</td><td>{row.name}</td>
      <td><a href={`/users/\${row.id}`}>{row.email}</a></td>
      <td><button type="button" className="action">Edit</button></td>
    </tr>
  );
}

function Dynamic({ rows }) {
  return (
    <main className="page">
      <title>Dynamic</title>
      <table><thead><tr><th>Id</th><th>Name</th><th>Email</th><th></th></tr></thead>
      <tbody>{rows.map((row) => <Row key={row.id} row={row} />)}</tbody></table>
    </main>
  );
}

export default Dynamic;
''');
  _write(root, 'views/large.lah', '''
import Dynamic from './dynamic.lah';

function Large({ rows }) {
  return <Dynamic rows={rows} />;
}

export default Large;
''');
  _write(root, 'views/nested.lah', '''
function Node({ depth }) {
  if (depth === 0) {
    return <span className="leaf">leaf</span>;
  }
  return <div className="node"><p>Level {depth}</p><Node depth={depth - 1} /></div>;
}

function Nested() {
  return <main><title>Nested</title><Node depth={60} /></main>;
}

export default Nested;
''');
  _write(
    root,
    'views/islands.lah',
    '''
import { useState } from 'react';

function Counter({ start }) {
  const [count, setCount] = useState(start);
  const [name, setName] = useState('x');
  return (
    <section className="counter">
      <h3>Counter</h3>
      <p>This text is static.</p>
      <button type="button" className={count > 5 ? 'high' : 'low'} onClick={() => setCount(count + 1)}>Add</button>
      <output>{count}</output>
      <input value={name} onInput={(e) => setName(e.target.value)} />
      <p>Hello {name}, twice {count * 2}</p>
      <div>{count > 7 && <b className="shown">More than seven</b>}</div>
    </section>
  );
}

function Islands() {
  const starts = [${[for (var i = 0; i < 50; i++) i % 7].join(', ')}];
  return <main><title>Islands</title>{starts.map((start, i) => <Counter key={i} start={start} />)}</main>;
}

export default Islands;
'''
        .replaceFirst("import { useState } from 'react';\n\n", ''),
  );
  _write(
    root,
    'public/app.css',
    File('${root.path}/views/site.css').readAsStringSync(),
  );
  _write(
    root,
    'public/logo.svg',
    '<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 8 8">'
        '<path d="M0 0h8v8z"/></svg>',
  );
}

/// Rows for the `dynamic` and `large` pages.
List<Map<String, Object?>> rows(int count) => [
  for (var i = 0; i < count; i++)
    {'id': i, 'name': 'User $i & Co.', 'email': 'user$i@example.com'},
];

/// What the pages of [writePages] receive.
Map<String, Object?> pageData(String page) => {
  'rows': page.contains('large') ? _large : _small,
};

final List<Map<String, Object?>> _small = rows(100);
final List<Map<String, Object?>> _large = rows(2000);

/// Runs [body] in a temporary folder.
Future<T> inTemporaryFolder<T>(
  Future<T> Function(Directory folder) body,
) async {
  final folder = Directory.systemTemp.createTempSync('lahg_bench_');
  try {
    return await body(folder);
  } finally {
    folder.deleteSync(recursive: true);
  }
}
