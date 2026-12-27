@Timeout(Duration(minutes: 3))
library;

import 'package:lahg_db/lahg_db.dart';
import 'package:lahg_library_app/app.dart';
import 'package:lahg_library_app/house_rules.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

const _html = {'accept': 'text/html'};

Future<TestServer> _start({String? clientRuntime}) => startServer(
  createApp(
    environment: {'DATABASE_URL': 'sqlite::memory:', 'APP_SECRET': 's' * 32},
    port: 0,
    clientRuntime: clientRuntime,
  ),
);

Future<TestClient> _reader(TestServer server, String name) async {
  final client = server.client();
  final made = await client.submit('/register', {
    'email': '$name@example.com',
    'password': 'correct horse',
  });
  expect(made.header('location'), '/books');
  return client;
}

Future<TestResponse> _add(TestClient client, String title) =>
    client.call('books.add', {
      'form': newBook
          .start()
          .enter('title', title)
          .enter('author', 'Somebody')
          .toJson(),
    });

void main() {
  test('every page is accessible', () async {
    final server = await _start();
    final visitor = server.client();
    for (final path in ['/', '/login?problem=x&next=/books', '/register']) {
      expect((await visitor.get(path)).page, isAccessible, reason: path);
    }
    final ada = await _reader(server, 'ada');
    await _add(ada, 'Emma');
    for (final path in ['/', '/books', '/books?q=nothing', '/books/new']) {
      expect((await ada.get(path)).page, isAccessible, reason: path);
    }
  });

  test('a list is for its owner only', () async {
    final server = await _start();
    final stranger = server.client();
    final sent = await stranger.get('/books', headers: _html);
    expect(sent.header('location'), '/login?next=%2Fbooks');
    expect((await _add(stranger, 'Emma')).status, 401);

    final ada = await _reader(server, 'ada');
    final bob = await _reader(server, 'bob');
    await _add(ada, 'Emma');
    expect((await ada.get('/books')).page.text, contains('Emma'));
    expect((await bob.get('/books')).page.text, contains('Nothing here.'));
    final stolen = await bob.call('books.remove', {
      'id': 1,
      'text': '',
      'page': 1,
    });
    expect(stolen.status, 404);
    expect((await ada.get('/books')).page.text, contains('Emma'));
  });

  test('searches texts, not patterns, page by page', () async {
    final server = await _start();
    final ada = await _reader(server, 'ada');
    for (final title in ['100% Wolf', '1000 Nights', 'A_B', 'AxB', 'C', 'D']) {
      await _add(ada, title);
    }
    Future<List<String>> found(String query) async => [
      for (final title in (await ada.get('/books$query')).page.all('li strong'))
        title.text,
    ];
    expect(await found('?q=0%25'), ['100% Wolf']);
    expect(await found('?q=a_b'), ['A_B']);
    expect(await found(''), hasLength(5));
    expect(await found('?page=2'), hasLength(1));
    expect(await found('?page=99'), hasLength(1));
    expect(await found('?page=x'), hasLength(5));
    final next = (await ada.get('/books?q=o%26e')).page;
    expect(next.field('Search your list').attributes['value'], 'o&e');
  });

  test('the total is counted again when it changed', () async {
    final server = await _start();
    final ada = await _reader(server, 'ada');
    Future<String> total() async =>
        (await ada.get('/')).page.find('.lahg-badge').text;
    expect(await total(), '0 books so far');
    // Behind the back of the application, so the cache knows nothing of it.
    final database = server.server.lahg.read<Database>();
    await database.execute(
      "INSERT INTO books (owner, title, author) VALUES (1, 'X', 'Y')",
    );
    expect(await total(), '0 books so far');
    await _add(ada, 'Emma');
    expect(await total(), '2 books so far');
  });

  test('refuses a wrong password, and an email that is taken', () async {
    final server = await _start();
    await _reader(server, 'ada');
    final other = server.client();
    final taken = await other.submit('/register', {
      'email': 'ada@example.com',
      'password': 'another one',
    });
    expect(taken.header('location'), '/register?problem=email_taken');
    final wrong = await other.submit('/login', {
      'email': 'ada@example.com',
      'password': 'nope nope',
    });
    expect(
      (await other.get(wrong.header('location')!)).page.role('alert').text,
      'Email or password is wrong.',
    );
  });

  test('does not run in production without a secret', () async {
    final server = createApp(
      environment: {
        'DATABASE_URL': 'sqlite::memory:',
        'LAHG_ENV': 'production',
      },
      port: 0,
    );
    await expectLater(server.start(), throwsA(isA<ConfigurationError>()));
    await server.stop();
  });

  test('house rules', () async {
    await checkPluginLifecycle(HouseRules.new);
  });

  test('in the browser', () async {
    final server = await _start(clientRuntime: await buildClientRuntime());
    final browser = await openBrowser();
    await browser.open('${server.uri('/books')}');
    expect(await browser.eval('location.pathname'), '/login');
    expect(await browser.hydrationChanges(), isEmpty);
    await browser.navigates(() => browser.click('main p a'));

    await browser.type('#email', 'ada@example.com');
    await browser.type('#password', 'correct horse');
    await browser.navigates(() => browser.press('Enter'));
    expect(await browser.eval('location.pathname'), '/books');
    expect(await browser.text('#empty'), 'Nothing here.');

    await browser.navigates(() => browser.click('.tools a'));
    for (final title in ['Emma', 'Ulysses']) {
      await browser.type('#title', title);
      await browser.type('#author', 'Somebody');
      await browser.click('#add');
      await browser.until(
        "document.querySelector('#message')?.innerText.includes('$title')",
      );
    }
    await browser.type('#title', 'Emma');
    await browser.type('#author', 'Somebody');
    await browser.click('#add');
    await browser.until("document.querySelector('#title-error')");
    expect(await browser.text('#title-error'), 'is on your list already');

    await browser.navigates(() => browser.click('main p a'));
    expect(await browser.hydrationChanges(), isEmpty);
    await browser.click('[aria-label="Remove Emma"]');
    await browser.until("document.querySelector('#remove').open");
    expect(
      await browser.text('#remove-text'),
      'Emma will be gone from your list.',
    );
    await browser.click('#remove .lahg-button-destructive');
    await browser.until("!document.querySelector('#remove').open");
    expect(await browser.text('.books strong'), 'Ulysses');
    // A row that moved up still removes itself.
    await browser.click('[aria-label="Remove Ulysses"]');
    await browser.until("document.querySelector('#remove').open");
    await browser.click('#remove .lahg-button-destructive');
    await browser.until("document.querySelector('#empty')");

    await browser.navigates(() => browser.click('#logout'));
    expect(await browser.cookies(), isEmpty);
    expect(browser.errors, isEmpty);
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
