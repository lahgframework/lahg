/// The projects `lahg create` can write.
library;

/// The page at `/` of a project whose developer names none.
const String defaultEntry = 'home';

/// A project template: files by path, given the package name.
class ProjectTemplate {
  const ProjectTemplate(
    this.name,
    this.description,
    this._files, {
    this.packages = const [],
    this.hasPages = true,
  });

  final String name;
  final String description;
  final Map<String, String> _files;

  /// lahg packages the application uses besides `lahg_server`.
  final List<String> packages;
  final bool hasPages;

  /// The files of a project called [project]; [dependencies] gives the YAML
  /// lines that name where a lahg package comes from. The page at `/` is
  /// `views/`[entry]`.lah`.
  Map<String, String> files(
    String project,
    String Function(String package) dependencies, {
    String entry = defaultEntry,
  }) =>
      {
        'pubspec.yaml': _pubspec(project, dependencies),
        '.gitignore': _gitignore,
        'README.md': _readme(project),
        'bin/server.dart': _server,
        ..._files,
      }.map((path, text) {
        String fill(String text) =>
            text.replaceAll('{{name}}', project).replaceAll('{{entry}}', entry);
        return MapEntry(fill(path), fill(text));
      });

  /// Whether the template has a page called [name] besides the one at `/`.
  bool hasPage(String name) => _files.containsKey('views/$name.lah');

  String _pubspec(String project, String Function(String package) dependency) {
    final uses = ['lahg_server', ...packages]..sort();
    return '''
name: $project
description: A lahg application.
version: 0.1.0
publish_to: none

environment:
  sdk: ^3.14.0

dependencies:
${uses.map(dependency).join()}
dev_dependencies:
${dependency('lahg_cli')}  test: ^1.25.0

# Read by the lahg command. LAHG_HOST and LAHG_PORT win over what is written
# here, and the options --host and --port over both.
lahg:
  entry: bin/server.dart
${hasPages ? '  views: views\n  public: public\n' : ''}  port: 8080
''';
  }

  String _readme(String project) =>
      '''
# $project

$description

```console
lahg dev      # run it, and keep it up to date while you edit
lahg test     # run the tests in test/
lahg build    # build for production, into build/
lahg start    # run what was built
```

Without the `lahg` command installed, `dart run lahg_cli:lahg dev` does the
same.

| Path | What it is |
|---|---|
${_layout.map((e) => '| `${e.$1}` | ${e.$2} |').join('\n')}

`LAHG_ENV` is `development` under `lahg dev`, `test` under `lahg test` and
`production` under `lahg start`; read it from `Platform.environment` where the
application should behave differently.
''';

  List<(String, String)> get _layout => [
    ('bin/server.dart', 'starts the server'),
    ('lib/app.dart', 'builds the application: routes, data, services'),
    if (_files.keys.any(
      (path) => path.startsWith('lib/') && path != 'lib/app.dart',
    ))
      ('lib/', 'the rest of the Dart code'),
    if (hasPages) ...[
      (
        'views/',
        'pages; `views/about.lah` is served at `/about`, and the one that '
            '`lib/app.dart` names as `entry` at `/`',
      ),
      if (_files.keys.any((path) => path.startsWith('components/')))
        ('components/', 'what pages are made of'),
      ('public/', 'static files; `public/favicon.svg` is `/favicon.svg`'),
    ],
    if (packages.contains('lahg_database'))
      ('data/', 'the database; created when the application starts'),
    ('test/', 'tests'),
  ];
}

const List<ProjectTemplate> projectTemplates = [
  ProjectTemplate('minimal', 'One page and nothing else.', {
    'lib/app.dart': '''
import 'package:lahg_server/lahg_server.dart';

/// The page at `/`: a file in `views/`, with any name you like.
const String entry = '{{entry}}.lah';

/// Builds the application. Every page in `views/` is a route.
LahgServer createApp({int port = 8080}) => LahgServer(
  root: '.',
  port: port,
  views: 'views',
  entry: entry,
  publicDir: 'public',
);
''',
    'views/{{entry}}.lah': '''
import '../styles/site.css';

function Home() {
  return (
    <main>
      <title>{{name}}</title>
      <link rel="icon" href="/favicon.svg" type="image/svg+xml" />
      <h1>{{name}}</h1>
      <p>Edit <code>views/{{entry}}.lah</code> and save.</p>
    </main>
  );
}

export default Home;
''',
    'styles/site.css': _css,
    'public/favicon.svg': _favicon,
    'test/app_test.dart': _pageTest,
  }),
  ProjectTemplate(
    'ssr',
    'Pages rendered on the server from data, with shared components.',
    {
      'lib/app.dart': '''
import 'package:lahg_server/lahg_server.dart';

import 'posts.dart';

/// The page at `/`: a file in `views/`, with any name you like.
const String entry = '{{entry}}.lah';

/// Builds the application. Pages are in `views/`; what they show comes from
/// [_dataFor].
LahgServer createApp({int port = 8080}) => LahgServer(
  root: '.',
  port: port,
  views: 'views',
  entry: entry,
  publicDir: 'public',
  data: _dataFor,
);

/// Props of the page at [page], a path like `views/post.lah`. May also be a
/// Future, for data that has to be fetched.
Map<String, Object?> _dataFor(
  String page,
  Map<String, String> params,
  Map<String, String> query,
) => switch (page) {
  'views/\$entry' => {
    'posts': [for (final post in posts) post.toJson()],
  },
  'views/post.lah' => {
    'post': (findPost(params['slug']) ?? (throw NotFoundException())).toJson(),
  },
  _ => const {},
};
''',
      'lib/posts.dart': '''
class Post {
  const Post(this.slug, this.title, this.text);

  final String slug;
  final String title;
  final String text;

  Map<String, Object?> toJson() => {'slug': slug, 'title': title, 'text': text};
}

const List<Post> posts = [
  Post('hello', 'Hello', 'This page was rendered on the server.'),
  Post('routes', 'Routes', 'views/post.lah names its own: /posts/:slug.'),
];

Post? findPost(String? slug) =>
    posts.where((post) => post.slug == slug).firstOrNull;
''',
      'views/{{entry}}.lah': '''
import Layout from '../components/layout.lah';

function Home({ posts }) {
  return (
    <Layout title="{{name}}">
      <h1>Posts</h1>
      <ul>
        {posts.map((post) => (
          <li key={post.slug}>
            <a href={`/posts/\${post.slug}`}>{post.title}</a>
          </li>
        ))}
      </ul>
    </Layout>
  );
}

export default Home;
''',
      'views/post.lah': '''
import Layout from '../components/layout.lah';

export const route = '/posts/:slug';

function PostPage({ post }) {
  return (
    <Layout title={post.title}>
      <h1>{post.title}</h1>
      <p>{post.text}</p>
      <p><a href="/">All posts</a></p>
    </Layout>
  );
}

export default PostPage;
''',
      'views/404.lah': '''
import Layout from '../components/layout.lah';

function NotFound() {
  return (
    <Layout title="Not found">
      <h1>Not found</h1>
      <p><a href="/">All posts</a></p>
    </Layout>
  );
}

export default NotFound;
''',
      'components/layout.lah': '''
import '../styles/site.css';

function Layout({ title, children }) {
  return (
    <main>
      <title>{title}</title>
      <link rel="icon" href="/favicon.svg" type="image/svg+xml" />
      {children}
    </main>
  );
}

export default Layout;
''',
      'styles/site.css': _css,
      'public/favicon.svg': _favicon,
      'test/app_test.dart': '''
import 'dart:convert';
import 'dart:io';

import 'package:{{name}}/app.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

void main() {
  late LahgServer app;
  final client = HttpClient();

  Future<(int, String)> get(String path) async {
    final port = app.server!.port;
    final request = await client.get('127.0.0.1', port, path);
    final response = await request.close();
    return (response.statusCode, await utf8.decodeStream(response));
  }

  setUp(() async {
    app = createApp(port: 0);
    await app.start();
  });
  tearDown(() => app.stop(force: true));
  tearDownAll(client.close);

  test('lists the posts', () async {
    final (status, body) = await get('/');
    expect(status, 200);
    expect(body, contains('<a href="/posts/hello">Hello</a>'));
  });

  test('shows a post', () async {
    final (status, body) = await get('/posts/hello');
    expect(status, 200);
    expect(body, contains('<title>Hello</title>'));
  });

  test('answers 404 for a post there is not', () async {
    final (status, body) = await get('/posts/nope');
    expect(status, 404);
    expect(body, contains('Not found'));
  });
}
''',
    },
  ),
  ProjectTemplate(
    'fullstack',
    'An interactive page, server functions and a SQLite database.',
    {
      'lib/app.dart': '''
import 'dart:async';

import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';

import 'tasks.dart';

/// The page at `/`: a file in `views/`, with any name you like.
const String entry = '{{entry}}.lah';

/// Builds the application; `start()` on the result opens the database, brings
/// its schema up to date and listens.
LahgServer createApp({
  int port = 8080,
  FutureOr<Database> Function()? openDatabase,
}) {
  late final Lahg lahg;
  return LahgServer(
    root: '.',
    port: port,
    views: 'views',
    entry: entry,
    publicDir: 'public',
    data: (page, params, query) async => {
      if (page == 'views/\$entry') 'tasks': await _tasks(lahg.read<Tasks>()),
    },
    routes: (app) {
      lahg = app
        ..use(securityHeaders(contentSecurityPolicy: hydrationSafeCsp))
        ..provide<Database>((_) async {
          final database =
              await (openDatabase?.call() ??
                  SqliteDatabase.open('data/app.db', foreignKeys: true));
          await Migrator(database, [Tasks.migration]).migrate();
          return database;
        }, dispose: (database) => database.close())
        ..provide<Tasks>((app) => Tasks(app.read<Database>()));
      _serverFunctions(app);
    },
  );
}

/// What `components/task_list.lah` calls with `cycle.action`. Each answers
/// with the new list.
///
/// Everybody may call these. With accounts, use another rule than
/// [Access.public]; the server checks it before the handler runs.
void _serverFunctions(Lahg app) => app
  ..serverFunction(
    'tasks.add',
    access: Access.public,
    input: Field.object({'title': Field.string(min: 1, max: 80, trim: true)}),
    handler: (context, input) async {
      final tasks = context.read<Tasks>();
      await tasks.insert({'title': input['title']});
      return _tasks(tasks);
    },
  )
  ..serverFunction(
    'tasks.remove',
    access: Access.public,
    input: Field.object({'id': Field.integer()}),
    handler: (context, input) async {
      final tasks = context.read<Tasks>();
      await tasks.delete(input['id']! as int);
      return _tasks(tasks);
    },
  );

Future<List<Object?>> _tasks(Tasks tasks) async => [
  for (final task in await tasks.list()) task.toJson(),
];
''',
      'lib/tasks.dart': '''
import 'package:lahg_database/lahg_database.dart';

class Task {
  const Task(this.id, this.title);

  final int id;
  final String title;

  Map<String, Object?> toJson() => {'id': id, 'title': title};
}

/// The tasks table.
class Tasks extends Repository<Task> {
  Tasks(super.database) : super(table: 'tasks');

  static final Migration migration = Migration.sql('0001_tasks', \'\'\'
    CREATE TABLE tasks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL
    );
  \'\'\');

  @override
  Task fromRow(Map<String, Object?> row) =>
      Task(row['id']! as int, row['title']! as String);
}
''',
      'views/{{entry}}.lah': '''
import '../styles/site.css';
import TaskList from '../components/task_list.lah';

function Home({ tasks }) {
  return (
    <main>
      <title>{{name}}</title>
      <link rel="icon" href="/favicon.svg" type="image/svg+xml" />
      <h1>Tasks</h1>
      <TaskList initial={tasks} />
    </main>
  );
}

export default Home;
''',
      'components/task_list.lah': '''
// The server renders this component; because it has state, the browser keeps
// it alive. The functions behind the actions are in lib/app.dart.
function TaskList({ initial }, cycle) {
  const tasks = cycle.state(initial);
  const title = cycle.state('');
  const add = cycle.action('tasks.add', { data: tasks, reset: ['title'] });
  const remove = cycle.action('tasks.remove', { data: tasks });

  return (
    <section>
      <form onSubmit={() => add.run({ title: title.value })}>
        <input
          id="title"
          aria-label="New task"
          placeholder="New task"
          value={title.value}
          onInput={(e) => title.value = e.target.value}
        />
        <button id="add" type="submit" disabled={add.isBusy}>Add</button>
      </form>
      <p id="problem" role="alert">
        {add.isError ? add.error.message : remove.isError ? remove.error.message : ''}
      </p>
      <ul id="tasks">
        {tasks.value.map((task) => (
          <li key={task.id}>
            <span>{task.title}</span>
            <button
              type="button"
              aria-label="Remove"
              onClick={() => remove.run({ id: task.id })}
            >
              ×
            </button>
          </li>
        ))}
      </ul>
    </section>
  );
}

export default TaskList;
''',
      'styles/site.css': _css,
      'public/favicon.svg': _favicon,
      'test/app_test.dart': '''
import 'dart:convert';
import 'dart:io';

import 'package:{{name}}/app.dart';
import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

void main() {
  late LahgServer app;
  final client = HttpClient();

  Future<(int, String)> send(String method, String path, [Object? body]) async {
    final port = app.server!.port;
    final request = await client.open(method, '127.0.0.1', port, path);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    return (response.statusCode, await utf8.decodeStream(response));
  }

  setUp(() async {
    app = createApp(port: 0, openDatabase: SqliteDatabase.memory);
    await app.start();
  });
  tearDown(() => app.stop(force: true));
  tearDownAll(client.close);

  test('adds and removes tasks', () async {
    final (added, answer) = await send('POST', '/_lahg/rpc/tasks.add', {
      'args': {'title': 'Write a test'},
    });
    expect(added, 200, reason: answer);
    expect((await send('GET', '/')).\$2, contains('Write a test'));

    await send('POST', '/_lahg/rpc/tasks.remove', {
      'args': {'id': 1},
    });
    expect((await send('GET', '/')).\$2, isNot(contains('Write a test')));
  });

  test('refuses a task without a title', () async {
    final (status, _) = await send('POST', '/_lahg/rpc/tasks.add', {
      'args': {'title': ' '},
    });
    expect(status, 422);
  });
}
''',
    },
    packages: ['lahg_database'],
  ),
  ProjectTemplate('api', 'A JSON API without pages.', {
    'lib/app.dart': '''
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

import 'items.dart';

/// Builds the application.
LahgServer createApp({int port = 8080}) => LahgServer(
  root: '.',
  port: port,
  serveStatic: false,
  routes: (lahg) {
    lahg
      ..provide<Items>((_) => Items())
      ..get('/health', handler: (_, _) => const JsonResult({'status': 'ok'}))
      ..api(
        '/api',
        (api) => api
          ..get('/items', handler: _list)
          ..post('/items', handler: _add)
          ..get('/items/:id', handler: _find)
          ..delete('/items/:id', handler: _remove),
      );
  },
);

final Validator<Map<String, Object?>> _newItem = Field.object({
  'name': Field.string(min: 1, max: 80, trim: true),
});

final Validator<Map<String, Object?>> _id = Field.object({
  'id': Field.integer(min: 1),
});

RouteResult _list(HttpRequest request, Map<String, String> params) =>
    JsonResult([
      for (final item in request.context.read<Items>().all) item.toJson(),
    ]);

Future<RouteResult> _add(
  HttpRequest request,
  Map<String, String> params,
) async {
  final input = await request.context.validBody(_newItem);
  final item = request.context.read<Items>().add(input['name']! as String);
  return JsonResult(item.toJson(), status: HttpStatus.created);
}

RouteResult _find(HttpRequest request, Map<String, String> params) {
  final id = request.context.validParams(_id)['id']! as int;
  final item = request.context.read<Items>().find(id);
  return JsonResult((item ?? (throw ApiException.notFound())).toJson());
}

RouteResult _remove(HttpRequest request, Map<String, String> params) {
  final id = request.context.validParams(_id)['id']! as int;
  if (!request.context.read<Items>().remove(id)) throw ApiException.notFound();
  return const EmptyResult();
}
''',
    'lib/items.dart': '''
class Item {
  const Item(this.id, this.name);

  final int id;
  final String name;

  Map<String, Object?> toJson() => {'id': id, 'name': name};
}

/// Items, in memory: they are gone when the server stops.
class Items {
  final Map<int, Item> _items = {};
  int _last = 0;

  Iterable<Item> get all => _items.values;

  Item? find(int id) => _items[id];

  Item add(String name) => _items[++_last] = Item(_last, name);

  bool remove(int id) => _items.remove(id) != null;
}
''',
    'test/app_test.dart': '''
import 'dart:convert';
import 'dart:io';

import 'package:{{name}}/app.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

void main() {
  late LahgServer app;
  final client = HttpClient();

  Future<(int, Object?)> send(
    String method,
    String path, [
    Object? body,
  ]) async {
    final port = app.server!.port;
    final request = await client.open(method, '127.0.0.1', port, path);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    final text = await utf8.decodeStream(response);
    return (response.statusCode, text.isEmpty ? null : jsonDecode(text));
  }

  setUp(() async {
    app = createApp(port: 0);
    await app.start();
  });
  tearDown(() => app.stop(force: true));
  tearDownAll(client.close);

  test('keeps items', () async {
    final (created, item) = await send('POST', '/api/items', {'name': 'Pen'});
    expect(created, 201);
    expect(item, {'id': 1, 'name': 'Pen'});
    expect((await send('GET', '/api/items')).\$2, [item]);
    expect((await send('GET', '/api/items/1')).\$2, item);
    expect((await send('DELETE', '/api/items/1')).\$1, 204);
    expect((await send('GET', '/api/items/1')).\$1, 404);
  });

  test('refuses an item without a name', () async {
    expect((await send('POST', '/api/items', {'name': ''})).\$1, 422);
  });
}
''',
  }, hasPages: false),
];

const _server = '''
import 'package:{{name}}/app.dart';

Future<void> main() async {
  await createApp().start();
}
''';

const _gitignore = '''
.dart_tool/
/build/

# Where the packages are on this computer
pubspec_overrides.yaml

# Runtime data and secrets
/data/
.env
''';

const _css = '''
body {
  margin: 0;
  color: #1c1e21;
  font: 1rem/1.5 system-ui, sans-serif;
}

main {
  max-width: 40rem;
  margin: 0 auto;
  padding: 3rem 1rem;
}
''';

const _favicon = '''
<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 32 32">
  <rect width="32" height="32" rx="6" fill="#1c1e21"/>
  <path d="M11 7v18h11" fill="none" stroke="#fff" stroke-width="4"/>
</svg>
''';

const _pageTest = '''
import 'dart:convert';
import 'dart:io';

import 'package:{{name}}/app.dart';
import 'package:test/test.dart';

void main() {
  test('serves the page', () async {
    final app = createApp(port: 0);
    final server = await app.start();
    addTearDown(() => app.stop(force: true));
    final client = HttpClient();
    addTearDown(client.close);

    final request = await client.get('127.0.0.1', server.port, '/');
    final response = await request.close();
    expect(response.statusCode, 200);
    final body = await utf8.decodeStream(response);
    expect(body, contains('<title>{{name}}</title>'));
  });
}
''';
