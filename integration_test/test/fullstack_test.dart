/// The example application `examples/fullstack_app` in a real browser: rendering
/// on the server, hydration, server functions, validation, database, session
/// and CSRF — and nothing of the server in what the browser receives.
///
/// Runs on SQLite, and on PostgreSQL when LAHG_TEST_POSTGRES_URL is set.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_database_postgres/lahg_database_postgres.dart';
import 'package:lahg_fullstack_app/app.dart';
import 'package:lahg_render/lahg_render.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import '../../packages/lahg_database_postgres/test/support.dart';

const _root = '../examples/fullstack_app';
const _secret = 'app-secret-that-must-stay-on-the-server';

void main() {
  final chromePath = findBrowser();
  final postgresUrl = Platform.environment['LAHG_TEST_POSTGRES_URL'];
  final runtime = ClientRuntime(
    packageRoot: Directory('../packages/lahg_render'),
  );

  setUpAll(() async => runtime.ensureBuilt());

  /// The app on a fresh database, stopped with the test.
  Future<(LahgServer, String, Database)> start(
    Future<Database> Function() open,
  ) async {
    late Database database;
    final server = createApp(
      root: _root,
      port: 0,
      secret: const ServerOnly(_secret),
      clientRuntime: runtime.artifact.path,
      openDatabase: () async => database = await open(),
    );
    final http = await server.start();
    addTearDown(server.stop);
    return (server, 'http://localhost:${http.port}', database);
  }

  Future<Database> sqlite() async => SqliteDatabase.memory(foreignKeys: true);

  Future<Database> postgres() async {
    final (config, drop) = await isolatedSchema(postgresUrl!);
    addTearDown(drop);
    return PostgresDatabase.open(config);
  }

  void endToEnd(String name, Future<Database> Function() open, Object? skip) {
    test(
      '$name: from sign-up to sign-out',
      () async {
        final (server, url, database) = await start(open);
        final chrome = await Browser.launch(chromePath!);
        addTearDown(chrome.close);
        Future<List<Object?>> stored() async => [
          for (final row in await database.select(
            'SELECT title FROM notes ORDER BY id',
          ))
            row['title'],
        ];

        // Rendered by the server for a stranger: no notes, no runtime state.
        await chrome.open('$url/');
        expect(await chrome.text('h1'), 'Notes');
        expect(await chrome.eval("document.querySelector('#notes')"), isNull);

        // A refused form comes back with its reason.
        await chrome.type('[name=email]', 'ada@example.com');
        await chrome.type('[name=password]', 'correct horse');
        await chrome.navigates(() => chrome.click('#login'));
        expect(await chrome.text('[role=alert]'), contains('wrong'));

        await chrome.type('[name=email]', 'ada@example.com');
        await chrome.type('[name=password]', 'correct horse');
        await chrome.navigates(() => chrome.click('#register'));
        expect(await chrome.text('#user'), 'ada');

        // The session cookie exists, but not for scripts.
        final [cookie] = await chrome.cookies();
        expect(cookie['name'], '__Host-lahg');
        expect(
          (cookie['httpOnly'], cookie['secure'], cookie['sameSite']),
          (true, true, 'Lax'),
        );
        expect(await chrome.eval('document.cookie'), '');

        // Hydrated: a server function runs, the database changes, the page
        // follows without being replaced.
        await chrome.eval('window.__same = true');
        Future<void> add(String title) async {
          await chrome.type('#title', title);
          await chrome.click('#add');
        }

        await add('  Buy <b>milk</b>  ');
        await chrome.until(
          "document.querySelectorAll('#notes li').length === 1",
        );
        expect(await chrome.text('#notes li span'), 'Buy <b>milk</b>');
        expect(await stored(), ['Buy <b>milk</b>']);
        expect(await chrome.eval("document.querySelector('#title').value"), '');

        // Validation on the server, shown at the form; nothing is stored.
        await chrome.click('#add');
        await chrome.until(
          "document.querySelector('#problem').innerText.includes('must not be empty')",
        );
        await add('Buy <b>milk</b>');
        await chrome.until(
          "document.querySelector('#problem').innerText.includes('already have')",
        );
        expect(await stored(), hasLength(1));

        await add('Call Bob');
        await chrome.until(
          "document.querySelectorAll('#notes li').length === 2",
        );
        expect(await chrome.text('#problem'), '');
        await chrome.click('#notes li:last-child button');
        await chrome.until(
          "document.querySelectorAll('#notes li').length === 1",
        );
        expect(await stored(), ['Call Bob']);
        expect(await chrome.eval('window.__same'), isTrue);

        // The next page load renders the stored state.
        await chrome.open('$url/');
        expect(await chrome.text('#notes li span'), 'Call Bob');

        // The JSON API shares the session; without the token it refuses.
        expect(
          await chrome.eval(
            "fetch('/api/notes').then(r => r.json()).then(n => n[0].title)",
          ),
          'Call Bob',
        );
        const post =
            "fetch('/api/notes', {method: 'POST', body: '{\"title\": \"x\"}', headers: {'content-type': 'application/json'";
        expect(
          await chrome.eval(
            "$post}}).then(r => r.json()).then(e => e.error.code)",
          ),
          'csrf_missing',
        );
        expect(
          await chrome.eval(
            "$post, 'X-Lahg-CSRF': document.querySelector('meta[name=lahg-csrf]').content}}).then(r => r.status)",
          ),
          201,
        );

        // A failing database: a message for the visitor, no details.
        await database.execute('DROP TABLE notes');
        await add('Lost');
        await chrome.until(
          "document.querySelector('#problem').innerText.includes('could not be completed')",
        );
        expect(
          await chrome.eval('document.documentElement.outerHTML'),
          isNot(contains('no such table')),
        );

        await chrome.navigates(() => chrome.click('#logout'));
        expect(await chrome.cookies(), isEmpty);
        expect(await database.select('SELECT id FROM lahg_sessions'), isEmpty);
        expect(chrome.errors, isEmpty);

        await server.stop();
        await expectLater(
          database.select('SELECT 1'),
          throwsA(anything),
          reason: 'closed with the server',
        );
      },
      skip: skip,
      timeout: const Timeout(Duration(minutes: 2)),
    );
  }

  final noChrome = chromePath == null
      ? 'no Chrome found (set CHROME_EXECUTABLE)'
      : null;
  endToEnd('SQLite', sqlite, noChrome);
  endToEnd(
    'PostgreSQL',
    postgres,
    noChrome ??
        (postgresUrl == null ? 'set LAHG_TEST_POSTGRES_URL to run' : null),
  );

  /// A visitor without a browser: keeps the cookie and the token.
  Future<(int, String)> Function(String method, String path, [Object? body])
  visitor(String url) {
    String? cookie, csrf;
    return (method, path, [body]) async {
      final client = HttpClient();
      try {
        final request = await client.openUrl(method, Uri.parse('$url$path'));
        request.followRedirects = false;
        if (cookie != null) request.headers.set('cookie', cookie!);
        if (csrf != null) request.headers.set(csrfHeader, csrf!);
        if (body is String) {
          request.headers.set(
            'content-type',
            'application/x-www-form-urlencoded',
          );
          request.write(body);
        } else if (body != null) {
          request.headers.set('content-type', 'application/json');
          request.write(jsonEncode(body));
        }
        final response = await request.close();
        csrf = response.headers.value(csrfHeader) ?? csrf;
        final set = response.cookies.firstOrNull;
        if (set != null) cookie = '${set.name}=${set.value}';
        return (response.statusCode, await utf8.decodeStream(response));
      } finally {
        client.close();
      }
    };
  }

  test('nobody reaches the notes of another user', () async {
    final (_, url, database) = await start(sqlite);
    final ada = visitor(url);
    final eve = visitor(url);
    await ada(
      'POST',
      '/register',
      'email=ada@example.com&password=correct+horse',
    );
    await eve(
      'POST',
      '/register',
      'email=eve@example.com&password=correct+horse',
    );
    expect((await ada('POST', '/api/notes', {'title': 'private'})).$1, 201);
    final id = (await database.select('SELECT id FROM notes')).single['id'];

    expect(await eve('GET', '/api/notes'), (200, '[]'));
    expect((await eve('DELETE', '/api/notes/$id')).$1, 404);
    expect(
      (await eve('POST', '/_lahg/rpc/notes.remove', {
        'args': {'id': id},
      })).$1,
      404,
    );
    // Claiming to be somebody else is not even valid input.
    expect(
      (await eve('POST', '/_lahg/rpc/notes.add', {
        'args': {'title': 'x', 'owner': 1},
      })).$1,
      422,
    );
    expect((await visitor(url)('GET', '/api/notes')).$1, 401);
    expect(await database.select('SELECT id FROM notes'), hasLength(1));
    expect((await ada('DELETE', '/api/notes/$id')).$1, 204);
  });

  test('nothing of the server reaches the browser', () async {
    final (_, url, _) = await start(sqlite);
    final ada = visitor(url);
    await ada(
      'POST',
      '/register',
      'email=ada@example.com&password=correct+horse',
    );
    await ada('POST', '/_lahg/rpc/notes.add', {
      'args': {'title': 'Milk'},
    });
    final page = (await ada('GET', '/')).$2;
    final script = (await ada('GET', clientRuntimeUrl)).$2;
    expect(page, contains('notes.add'), reason: 'the name is all it needs');

    final source = [
      for (final file in ['app.dart', 'notes.dart'])
        File('$_root/lib/$file').readAsStringSync(),
    ].join();
    for (final needle in [
      _secret,
      'pbkdf2',
      'password_hash',
      'correct horse',
      'INSERT INTO',
      'SELECT ',
      'CREATE TABLE',
      'note_counts',
      'lahg_sessions',
      'DATABASE_URL',
      'SqliteDatabase',
      'PostgresDatabase',
      'AuthService',
      'You can keep 100 notes at most',
      '_serverFunctions',
      'package:lahg_server',
      'dart:io',
    ]) {
      expect(page, isNot(contains(needle)), reason: 'page: $needle');
      expect(script, isNot(contains(needle)), reason: 'runtime: $needle');
    }
    // The strings looked for do exist on the server side.
    expect(
      source,
      allOf(
        contains('note_counts'),
        contains('You can keep 100 notes at most'),
        contains('_serverFunctions'),
      ),
    );

    for (final path in [
      '/lib/app.dart',
      '/bin/main.dart',
      '/pubspec.yaml',
      '/data/app.db',
      '/components/notes.lah',
      '/_lahg/runtime.js.map',
      '/_lahg/runtime.js.deps',
    ]) {
      expect((await ada('GET', path)).$1, 404, reason: path);
    }
    // A page file is only ever rendered.
    final direct = (await ada('GET', '/views/index.lah')).$2;
    expect(direct, isNot(contains('import Notes')));
    // What the runtime was compiled from.
    final inputs = File('${runtime.artifact.path}.deps').readAsStringSync();
    expect(inputs, contains('lahg_render'));
    expect(ClientRuntime.serverSources(inputs), isEmpty);
  });
}
