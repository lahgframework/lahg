import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_language_server/analysis.dart';
import 'package:lahg_language_server/src/dart_code.dart';
import 'package:test/test.dart';

const _functions = r'''
import 'package:lahg_server/lahg_server.dart';

// app.serverFunction('not.this', …)
/* .rpc('nor.that') /* not.here */ .rpc('nor.there') */
void functions(Lahg app) {
  final id = Field.object({'id': Field.integer()});
  app
    // Every task, the <newest> first.
    ..serverFunction(
      'tasks.list',
      access: Access.public,
      input: Field.nothing(),
      handler: (context, _) async => 'it\'s ${context.read<A>()['b}']} .rpc(',
    )
    ..serverFunction<Map<String, Object?>>(
      "tasks.add",
      input: Field.object({
        'title': Field.string(oneOf: {'a': 1}),
        'tags': Field.list(Field.object({'inner': Field.string()})),
      }),
      handler: add,
    )
    ..serverFunction('tasks.finish', input: id, handler: finish)
    ..rpc('stats', (call) => null);
  app.service('todos', (s) {
    s.method('refresh', (call) async => {});
    s..method('clear', f)..method('all', f);
  });
  app.get('/health', handler: h);
  app.any('/search/', handler: h);
  app.post('/login', handler: h);
  app.redirect('/old', to: '/');
  app.group('/admin', (admin) {
    admin.get('/users', handler: h);
    admin.group('/logs', (logs) => logs..get('/', handler: h)..post('/clear', handler: h));
  });
  params.get('name');
  print(r'$raw');
}
''';

void main() {
  DartNames read(String text) => DartNames.of('a.dart', text);
  List<String> namesOf(DartNames names) => [
    for (final f in names.functions) f.name,
  ];

  group('Dart code', () {
    test('says what functions there are, and what they take', () {
      final names = read(_functions);
      expect(
        {for (final f in names.functions) f.name: f.takes},
        {
          'tasks.list': isEmpty,
          'tasks.add': ['title', 'tags'],
          'tasks.finish': ['id'],
          'stats': null,
          'todos.refresh': null,
          'todos.clear': null,
          'todos.all': null,
        },
      );
      final list = names.functions.first;
      expect(list.comment, 'Every task, the <newest> first.');
      expect(_functions.substring(list.offset), startsWith("'tasks.list'"));
      expect(names.hasOtherFunctions, isFalse);
      expect(names.openServices, isEmpty);
    });

    test('says what addresses there are', () {
      final names = read(_functions);
      expect(names.pages, {
        '/health', '/search', '/old', '/admin/users', '/admin/logs', //
      });
      expect(names.targets, {'/search', '/login', '/admin/logs/clear'});
      expect(names.openGroups, isEmpty);
    });

    test('a name that is worked out is not known', () {
      for (final name in [r"'$group.list'", 'name', "'a' + b", "'a' 'b'"]) {
        final names = read('app.serverFunction($name, input: x);');
        expect(namesOf(names), isEmpty, reason: name);
        expect(names.hasOtherFunctions, isTrue, reason: name);
      }
      expect(
        read('void serverFunction(String name) {}').hasOtherFunctions,
        isFalse,
      );
    });

    test('a service or a group that is built elsewhere is open', () {
      expect(read("app.service('auth', auth.build);").openServices, {'auth'});
      expect(read("app.service('a', (s) { more(s); });").openServices, {'a'});
      expect(
        read("app.service('a', (s) { s.method(name, f); });").openServices,
        {'a'},
      );
      final names = read('''
void items(RouteGroup api) => api..get('/items', handler: h);
void main() => app.group('/api', items);
''');
      expect(names.openGroups, {'/api'});
      expect(names.pages, isEmpty);
    });

    test('that is not finished does no harm', () {
      for (var i = 0; i <= _functions.length; i++) {
        read(_functions.substring(0, i));
      }
    });
  });

  group('an application', () {
    late Directory root;
    late LahgProject project;

    String write(String path, String text) {
      final file = File('${root.path}/$path')
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(text);
      return LahgRuntime.normalizePath(file.absolute.path);
    }

    const page = 'function P() { return <b />; }\nexport default P;';
    setUp(() {
      root = Directory.systemTemp.createTempSync('lahg_application');
      project = LahgProject(root);
      write('lib/functions.dart', _functions);
      write('test/a_test.dart', "app.rpc('only.tests', f);");
      write('views/index.lah', page);
      write('views/about.lah', page);
      write('views/books/index.lah', page);
      write('views/books/_row.lah', page);
      write('views/404.lah', page);
      write('views/task.lah', "export const route = '/tasks/:id';\n$page");
    });
    tearDown(() => root.deleteSync(recursive: true));

    test('has the pages in views, and those of its code', () {
      expect(project.application.pages, [
        '/', '/about', '/admin/logs', '/admin/users', '/books', '/health', //
        '/old', '/search', '/tasks/:id',
      ]);
    });

    List<String> check(String code) => [
      for (final d in project.check(
        write(
          'views/p.lah',
          'function P({}, cycle) {\n$code\n}\nexport default P;',
        ),
      ))
        '${d.line}:${d.column} ${d.code} ${d.message} ${d.suggestion}',
    ];

    test('is warned of a function that is misspelled', () {
      String wrong(String at, String name, String meant) =>
          '$at LAHG2007 there is no server function "$name" '
          'did you mean "$meant"?';
      expect(
        check(
          '''
const a = cycle.query('tasks.lst');
const b = cycle.action('tasks.ad', { reload: ['tasks.list', 'task.list'] });
const c = cycle.action('tasks.add', { reload: 'taks.list' });
return <b onClick={() => rpc('stat', {})} onFocus={() => service('todos').refrsh({})}>{a.data}{b.isBusy}{c.isBusy}</b>;''',
        ),
        [
          wrong('2:23', 'tasks.lst', 'tasks.list'),
          wrong('3:24', 'tasks.ad', 'tasks.add'),
          wrong('3:61', 'task.list', 'tasks.list'),
          wrong('4:47', 'taks.list', 'tasks.list'),
          wrong('5:30', 'stat', 'stats'),
          wrong('5:58', 'todos.refrsh', 'todos.refresh'),
        ],
      );
    });

    test('and of an address', () {
      String wrong(String at, String name, String meant) =>
          '$at LAHG2008 there is no page "$name" did you mean "$meant"?';
      expect(
        check('''
const add = cycle.action('tasks.add', { open: '/task/:id' });
return <form action="/logn" onSubmit={() => cycle.navigator.to('/taks/:id', { id: 1 })}>
<a href="/abot?x=1">{add.isBusy}</a></form>;'''),
        [
          wrong('2:47', '/task/:id', '/tasks/:id'),
          wrong('3:21', '/logn', '/login'),
          wrong('3:64', '/taks/:id', '/tasks/:id'),
          wrong('4:9', '/abot?x=1', '/about'),
        ],
      );
    });

    test('but not of what is there, or may be', () {
      const fine = '''
const a = cycle.query('tasks.list');
const b = cycle.query('weather.today');
return <form action="/login"><a href="/tasks/5">{a.data}{b.data}</a><a href="/About/#x">a</a>
<a href="/">a</a><a href="//abou.t">a</a><a href="/abou.txt">a</a><a href="/else/where">a</a>
<a href="/books/">a</a><a href="abot">a</a><link rel="icon" href="/abot" /></form>;''';
      expect(check(fine), isEmpty);
      const wrong =
          "const a = cycle.query('tasks.lst'); return <b>{a.data}</b>;";
      expect(check(wrong), hasLength(1));
      // A name that is worked out could be this one.
      write('lib/more.dart', 'app.rpc(name, f);');
      expect(check(wrong), isEmpty);
    });

    List<Suggestion> at(String marked) {
      final offset = marked.indexOf('|');
      final text = marked.replaceFirst('|', '');
      return completionsAt(project, write('views/p.lah', text), text, offset);
    }

    List<String> labels(String marked) => [for (final s in at(marked)) s.label];

    test('is what texts are completed with', () {
      const functions = [
        'tasks.list', 'tasks.add', 'tasks.finish', 'stats', //
        'todos.refresh', 'todos.clear', 'todos.all',
      ];
      expect(labels("const a = cycle.query('|')"), functions);
      expect(labels("const a = cycle.action('tasks.|')"), functions);
      expect(labels("<b onClick={() => rpc('|')} />"), functions);
      expect(
        labels("cycle.action('a', { reload: ['tasks.list', '|'] })"),
        functions.skip(1),
      );
      expect(labels("service('|')"), ['tasks', 'todos']);
      expect(labels("service('todos').|"), ['refresh', 'clear', 'all']);
      expect(labels("other('|')"), isEmpty);

      final pages = project.application.pages;
      expect(labels("cycle.navigator.to('|')"), pages);
      expect(labels("cycle.action('a', { open: '|' })"), pages);
      final links = pages.where((page) => !page.contains(':'));
      expect(labels('const a = <a href="|" />'), links);
      expect(labels('const a = <Button href="/|" />'), links);
      expect(labels('const a = <link href="|" />'), isEmpty);
      expect(labels('const a = <form action="|" />').take(3), [
        '/admin/logs/clear',
        '/login',
        '/search',
      ]);
    });

    test('with what they are', () {
      final add = at("const a = cycle.query('tasks.a|')")[1];
      expect(add.detail, 'takes title, tags');
      expect(
        add.explanation,
        'The server function `tasks.add`, which takes `title`, `tags`.\n\n'
        '*lib/functions.dart*',
      );
      expect(add.start, "const a = cycle.query('".length);
      final about = at('const a = <a href="/ab|" />')[1];
      expect((about.label, about.detail), ('/about', 'views/about.lah'));
    });

    test('is explained', () {
      String? said(String marked) {
        final text = marked.replaceFirst('|', '');
        final found = explanationAt(
          project,
          write('views/p.lah', text),
          text,
          marked.indexOf('|'),
        );
        return found == null
            ? null
            : '${text.substring(found.start, found.end)}: ${found.text}';
      }

      expect(
        said("const a = cycle.query('tasks.l|ist');"),
        'tasks.list: The server function `tasks.list`, which takes nothing.'
        '\n\nEvery task, the \\<newest> first.\n\n*lib/functions.dart*',
      );
      expect(
        said("const a = cycle.navigator.to('/ta|sks/:id');"),
        '/tasks/:id: The page *views/task.lah*',
      );
      expect(said("const a = cycle.query('no|ne');"), isNull);
      expect(said("const a = 'tasks.l|ist';"), isNull);
    });
  });
}
