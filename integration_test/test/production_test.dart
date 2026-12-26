/// What `lahg build` makes, used by a real browser: hashed files, the split
/// runtime, hydration, a streamed page, and how the server hands them out.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'command.dart';

/// Pages added to the `ssr` template.
const Map<String, String> _files = {
  'components/counter.lah': '''
function Counter({ start, id }) {
  const [n, setN] = useState(start);
  return (
    <section id={id}>
      <button type="button" onClick={() => setN(n + 1)}>Add</button>
      <output>{n}</output>
      {n > 2 && <b>More than {1 + 1}</b>}
    </section>
  );
}

export default Counter;
''',
  'components/notice.lah': '''
function Notice() {
  const [open, setOpen] = useState(false);
  return (
    <aside id="lazy" data-lahg-hydrate="interaction">
      <button type="button" onClick={() => setOpen(!open)}>Toggle</button>
      {open ? <p>Open</p> : <p>Closed</p>}
    </aside>
  );
}

export default Notice;
''',
  'views/plain.lah': '''
import Layout from '../components/layout.lah';

function Plain() {
  return (
    <Layout title="Plain">
      <button id="load" type="button" data-lahg-get="/posts/hello" data-lahg-target="main">Load</button>
    </Layout>
  );
}

export default Plain;
''',
  'views/counter.lah': '''
import Layout from '../components/layout.lah';
import Counter from '../components/counter.lah';

const debug = false;

function Page() {
  return (
    <Layout title="Counter">
      {debug && <p>never sent</p>}
      <Counter id="one" start={1} />
      <Counter id="two" start={3} />
    </Layout>
  );
}

export default Page;
''',
  'views/lazy.lah': '''
import Layout from '../components/layout.lah';
import Notice from '../components/notice.lah';

function Lazy() {
  return <Layout title="Lazy"><Notice /></Layout>;
}

export default Lazy;
''',
  'views/story.lah': '''
import Layout from '../components/layout.lah';
import Counter from '../components/counter.lah';

function Story({ comments }) {
  return (
    <Layout title="Story">
      <h1>Story</h1>
      <Await value={comments} error={<p>Unavailable</p>}>
        {(list) => <div id="comments">{list.map((text) => <p key={text}>{text}</p>)}<Counter id="late" start={list.length} /></div>}
      </Await>
    </Layout>
  );
}

export default Story;
''',
  'components/unused.lah': 'export default 1;\n',
  'public/site.txt': 'text that is long enough to compress',
};

void main() {
  final chromePath = findBrowser();
  late Directory folder;
  late Directory project;
  late Command server;
  late String url;
  late Browser chrome;
  late Map<String, Object?> report;

  setUpAll(() async {
    if (chromePath == null) return;
    folder = Directory.systemTemp.createTempSync('lahg_production_');
    Future<void> run(Directory directory, List<String> arguments) async {
      final command = Command(directory, arguments);
      expect(
        await command.exitCode,
        ExitCode.success,
        reason: command.output.join('\n'),
      );
    }

    await run(folder, ['create', 'site', '--template', 'ssr']);
    project = Directory('${folder.path}/site');
    _files.forEach((path, text) {
      File('${project.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    });
    final app = File('${project.path}/lib/app.dart');
    final code = app.readAsStringSync();
    app.writeAsStringSync(
      code.replaceFirst("  'views/index.lah' => {", '''
  'views/story.lah' => {
    'comments': Deferred(
      Future.delayed(
        const Duration(milliseconds: 1200),
        () => const ['First', 'Second'],
      ),
    ),
  },
  'views/index.lah' => {'''),
    );
    await run(project, ['build', '--report', 'report.json']);
    report = jsonDecode(
      File('${project.path}/report.json').readAsStringSync(),
    ) as Map<String, Object?>;
    server = Command(
      project,
      ['start', '--port', '0'],
      environment: const {
        'LAHG_HEALTH_CHECKS': 'true',
        'LAHG_LOG_FORMAT': 'json',
      },
    );
    url = addressIn(await server.says('http://'));
    chrome = await Browser.launch(chromePath);
  });

  tearDownAll(() async {
    if (chromePath == null) return;
    await chrome.close();
    await server.interrupt();
    await deleteFolder(folder);
  });

  /// Scripts of the framework the page has loaded.
  Future<List<String>> scripts() async =>
      ((await chrome.eval(
                'performance.getEntriesByType("resource")'
                '.map((e) => e.name).filter((n) => n.includes("/_lahg/"))',
              ))!
              as List)
          .cast<String>();

  Future<HttpClientResponse> request(
    String path, [
    Map<String, String> headers = const {},
  ]) async {
    final client = HttpClient()..autoUncompress = false;
    addTearDown(() => client.close(force: true));
    final request = await client.getUrl(Uri.parse('$url$path'));
    request.headers.removeAll(HttpHeaders.acceptEncodingHeader);
    headers.forEach(request.headers.set);
    return request.close();
  }

  final skip = chromePath == null ? 'needs Chrome' : false;

  test('a page without islands loads no island code', () async {
    await chrome.open('$url/plain');
    expect(await scripts(), [matches(r'/_lahg/runtime\.[0-9a-f]+\.js$')]);
    await chrome.click('#load');
    await chrome.until("document.body.innerText.includes('rendered on')");
    expect(await scripts(), hasLength(1));
    expect(chrome.errors, isEmpty);
  }, skip: skip);

  test('islands of an optimized page come to life', () async {
    await chrome.open('$url/counter');
    expect(
      await chrome.eval('document.body.innerText'),
      isNot(contains('never')),
    );
    // What the server rendered is what the browser keeps.
    expect(await chrome.text('#two b'), 'More than 2');
    expect(await chrome.eval("document.querySelector('#one b')"), isNull);
    await chrome.until(
      "document.querySelectorAll('[data-lahg-hydrate-status=hydrated]').length === 2",
    );
    await chrome.click('#one button');
    await chrome.click('#one button');
    await chrome.until("document.querySelector('#one b')");
    expect(await chrome.text('#one output'), '3');
    expect(await chrome.text('#two output'), '3');
    expect(await scripts(), hasLength(2));
    expect(chrome.errors, isEmpty);
  }, skip: skip);

  test('an island that waits is fetched on its first event', () async {
    await chrome.open('$url/lazy');
    expect(await scripts(), hasLength(1));
    // The click that wakes it is not lost.
    await chrome.click('#lazy button');
    await chrome.until(
      "document.querySelector('#lazy').innerText.includes('Open')",
    );
    expect(await scripts(), hasLength(2));
    await chrome.click('#lazy button');
    await chrome.until(
      "document.querySelector('#lazy').innerText.includes('Closed')",
    );
    expect(chrome.errors, isEmpty);
  }, skip: skip);

  test('a streamed page shows its beginning first', () async {
    final started = Stopwatch()..start();
    await chrome.eval('location.href = ${jsonEncode('$url/story')}');
    await chrome.until(
      "document.querySelector('h1')?.innerText === 'Story' && "
      "!document.querySelector('#comments')",
    );
    expect(started.elapsedMilliseconds, lessThan(1200));
    await chrome.until(
      "document.querySelector('#late [data-lahg-hydrate-status=hydrated], "
      "#late[data-lahg-hydrate-status=hydrated]')",
    );
    expect(await chrome.text('#comments p'), 'First');
    await chrome.click('#late button');
    await chrome.until(
      "document.querySelector('#late output').innerText === '3'",
    );
    expect(chrome.errors, isEmpty);
  }, skip: skip);

  test('files are cached for good, pages asked about again', () async {
    await chrome.open('$url/counter');
    await chrome.open('$url/lazy');
    // The runtime came from the browser's cache.
    expect(
      await chrome.eval(
        'performance.getEntriesByType("resource")'
        '.find((e) => e.name.includes("/_lahg/runtime")).transferSize',
      ),
      0,
    );

    final page = await request('/counter', {'accept-encoding': 'gzip'});
    final html = utf8.decode(
      gzip.decode((await page.toList()).expand((e) => e).toList()),
    );
    expect(page.headers.value('content-encoding'), 'gzip');
    expect(page.headers.value('vary'), contains('Accept-Encoding'));
    final etag = page.headers.value('etag')!;
    final again = await request('/counter', {
      'accept-encoding': 'gzip',
      'if-none-match': etag,
    });
    expect(again.statusCode, 304);
    expect(await again.isEmpty, isTrue);

    // Every address in the page leads somewhere, for a year.
    final addresses = [
      for (final match in RegExp(
        r'(?:src|href)="(/[^"]+\.[0-9a-f]{8,}\.\w+)"',
      ).allMatches(html))
        match[1]!,
    ];
    expect(addresses, hasLength(greaterThanOrEqualTo(3)));
    for (final address in addresses) {
      final file = await request(address);
      await file.drain<void>();
      expect(file.statusCode, 200, reason: address);
      expect(
        file.headers.value('cache-control'),
        allOf(contains('max-age=31536000'), contains('immutable')),
        reason: address,
      );
      final known = await request(address, {
        'if-none-match': file.headers.value('etag')!,
      });
      await known.drain<void>();
      expect(known.statusCode, 304, reason: address);
    }
  }, skip: skip);

  test('the report describes the output', () {
    expect(report['removedModules'], ['components/unused.lah']);
    final build = Directory('${project.path}/build');
    final total = build
        .listSync(recursive: true)
        .whereType<File>()
        .fold(0, (sum, file) => sum + file.lengthSync());
    expect(report['bytes'], total);
    final app = File('${build.path}/app/components/counter.lah');
    expect(app.existsSync(), isTrue);
    expect(
      File('${build.path}/app/components/unused.lah').existsSync(),
      isFalse,
    );
  }, skip: skip);

  test('stopping lets a running page finish', () async {
    for (final path in ['/health/live', '/health/ready']) {
      final health = await request(path);
      expect(health.statusCode, 200, reason: path);
      await health.drain<void>();
    }
    final story = await request('/story');
    final stopping = server.interrupt();
    final html = await utf8.decodeStream(story);
    expect(html, contains('<p>Second</p>'));
    expect(html.trimRight(), endsWith('</html>'));
    expect(await stopping, ExitCode.success);
    await expectLater(request('/'), throwsA(isA<SocketException>()));

    // One line per request, as JSON, among what the command says itself.
    final requests = [
      for (final line in server.output)
        if (line.startsWith('{')) jsonDecode(line) as Map<String, Object?>,
    ].where((entry) => entry['path'] == '/story').toList();
    expect(requests.last['status'], 200);
    expect(requests.last['level'], 'info');
  }, skip: skip);
}
