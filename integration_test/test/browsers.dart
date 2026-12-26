/// Uses an application in any browser, without a protocol to control it: the
/// browser only has to open an address.
///
/// A proxy in front of the application adds one page, which shows the
/// application in a frame, does there what a visitor would do, and reports
/// what happened. Both come from the same address, so the page may look
/// inside the frame.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

/// A browser on this computer.
class InstalledBrowser {
  const InstalledBrowser(this.name, this.executable, this._arguments);

  final String name;
  final String executable;

  /// Whether it takes `Secure` cookies from `http://localhost`, as Chromium and
  /// Firefox do. WebKit wants HTTPS there as well.
  bool get trustsLocalhost => name != 'webkit' && name != 'safari';
  final List<String> Function(String profile, String url) _arguments;

  /// Opens [url]; the answer closes the browser.
  Future<Future<void> Function()> open(String url) async {
    if (name == 'safari') return _openSafari(url);
    final profile = Directory.systemTemp.createTempSync('lahg_browser_');
    final process = await Process.start(
      executable,
      _arguments(profile.path, url),
      environment: {'MOZ_CRASHREPORTER_DISABLE': '1', 'MOZ_AUTOMATION': '1'},
    );
    unawaited(process.stdout.drain<void>());
    unawaited(process.stderr.drain<void>());
    return () async {
      process.kill();
      await process.exitCode;
      // Its helpers end, and release the profile, a moment later.
      for (var i = 0; i < 25; i++) {
        try {
          return profile.deleteSync(recursive: true);
        } on FileSystemException {
          await Future<void>.delayed(const Duration(milliseconds: 200));
        }
      }
    };
  }

  /// Safari opens an address for a program only through its driver.
  Future<Future<void> Function()> _openSafari(String url) async {
    final socket = await ServerSocket.bind(InternetAddress.loopbackIPv4, 0);
    final port = socket.port;
    await socket.close();
    final driver = await Process.start(executable, ['--port', '$port']);
    unawaited(driver.stdout.drain<void>());
    unawaited(driver.stderr.drain<void>());
    final client = HttpClient();
    Future<Map<String, Object?>> send(
      String method,
      String path, [
      Object body = const <String, Object>{},
    ]) async {
      final request = await client.open(method, 'localhost', port, path);
      final bytes = utf8.encode(jsonEncode(body));
      request
        ..headers.contentType = ContentType.json
        ..contentLength = bytes.length
        ..add(bytes);
      final text = await utf8.decodeStream(await request.close());
      final value = (jsonDecode(text) as Map)['value'];
      if (value is Map && value['error'] != null) {
        throw StateError('safaridriver: ${value['message']}');
      }
      return value is Map<String, Object?> ? value : const {};
    }

    Map<String, Object?>? session;
    for (var i = 0; session == null; i++) {
      try {
        session = await send('POST', '/session', {
          'capabilities': {
            'alwaysMatch': {'browserName': 'Safari'},
          },
        });
      } on SocketException {
        if (i == 50) rethrow; // The driver is still starting.
        await Future<void>.delayed(const Duration(milliseconds: 100));
      }
    }
    final path = '/session/${session['sessionId']}';
    await send('POST', '$path/url', {'url': url});
    return () async {
      try {
        await send('DELETE', path);
      } finally {
        client.close(force: true);
        driver.kill();
        await driver.exitCode;
      }
    };
  }
}

/// The browsers found, or named by `CHROME_EXECUTABLE`, `FIREFOX_EXECUTABLE`
/// and `WEBKIT_EXECUTABLE`, the WebKit that Playwright installs.
List<InstalledBrowser> installedBrowsers() {
  String? find(String variable, List<String> usual) {
    final named = Platform.environment[variable];
    if (named != null && named.isNotEmpty) return named;
    return usual.where((path) => File(path).existsSync()).firstOrNull;
  }

  final programs = Platform.environment['ProgramFiles'] ?? '';
  final chrome = find('CHROME_EXECUTABLE', [
    '$programs/Google/Chrome/Application/chrome.exe',
    '/Applications/Google Chrome.app/Contents/MacOS/Google Chrome',
    for (final name in ['google-chrome', 'chromium', 'chromium-browser'])
      '/usr/bin/$name',
  ]);
  final firefox = find('FIREFOX_EXECUTABLE', [
    '$programs/Mozilla Firefox/firefox.exe',
    '/Applications/Firefox.app/Contents/MacOS/firefox',
    '/usr/bin/firefox',
  ]);
  final webkit = find('WEBKIT_EXECUTABLE', const []);
  final safari = find('SAFARI_EXECUTABLE', ['/usr/bin/safaridriver']);
  return [
    if (chrome != null)
      InstalledBrowser(
        'chrome',
        chrome,
        (profile, url) => [
          '--headless=new',
          '--user-data-dir=$profile',
          '--no-first-run',
          '--disable-gpu',
          if (Platform.environment['CI'] != null) '--no-sandbox',
          url,
        ],
      ),
    if (firefox != null)
      InstalledBrowser(
        'firefox',
        firefox,
        (profile, url) => [
          '-headless',
          '--no-remote',
          '--profile',
          profile,
          url,
        ],
      ),
    if (webkit != null)
      InstalledBrowser(
        'webkit',
        webkit,
        (profile, url) => ['--headless', '--user-data-dir=$profile', url],
      ),
    if (safari != null) InstalledBrowser('safari', safari, (_, _) => const []),
  ];
}

/// What a visit came to: the steps done and what went wrong, if anything.
typedef Visit = ({List<String> steps, String? problem, String userAgent});

/// Does the JavaScript [steps] at the application [url] in [browser].
Future<Visit> visit(
  InstalledBrowser browser,
  String url,
  String steps, {
  Duration timeout = const Duration(seconds: 60),
}) async {
  final target = Uri.parse(url);
  final done = <String>[];
  final result = Completer<Visit>();
  final client = HttpClient()..autoUncompress = false;
  final proxy = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  proxy.autoCompress = false;
  // The server's own defaults must not cover up what the application sends.
  proxy.defaultResponseHeaders.clear();

  // A deployed application is behind HTTPS. Where the browser insists on it,
  // cookies go through under a name and with attributes that plain HTTP allows.
  final plain = !browser.trustsLocalhost;
  String toBrowser(String cookie) => cookie
      .replaceFirst(RegExp('^__Host-'), 'https-')
      .replaceAll(RegExp(r';\s*Secure', caseSensitive: false), '');
  String toServer(String cookies) =>
      cookies.replaceAll(RegExp(r'(?<=^|;\s*)https-'), '__Host-');

  Future<void> forward(HttpRequest request) async {
    final onward = await client.openUrl(
      request.method,
      target.replace(path: request.uri.path, query: request.uri.query),
    );
    onward.followRedirects = false;
    request.headers.forEach((name, values) {
      if (name == 'host') return;
      onward.headers.set(name, [
        for (final value in values)
          plain && name == 'cookie' ? toServer(value) : value,
      ]);
    });
    onward
      ..headers.set('host', request.headers.value('host')!)
      ..contentLength = request.contentLength;
    await onward.addStream(request);
    final answer = await onward.close();
    final response = request.response..statusCode = answer.statusCode;
    answer.headers.forEach((name, values) {
      if (name == 'transfer-encoding' || name == 'connection') return;
      for (final value in values) {
        response.headers.add(
          name,
          plain && name == 'set-cookie' ? toBrowser(value) : value,
        );
      }
    });
    response.contentLength = answer.contentLength;
    await response.addStream(answer);
    await response.close();
  }

  Future<void> answer(HttpRequest request) async {
    switch (request.uri.path) {
      case '/__visit':
        request.response
          ..headers.contentType = ContentType.html
          ..write(_page(steps));
        await request.response.close();
      case '/__step':
        final report = jsonDecode(await utf8.decodeStream(request)) as Map;
        await request.response.close();
        if (report['step'] case final String step) done.add(step);
        if (report['end'] == true && !result.isCompleted) {
          result.complete((
            steps: done,
            problem: report['problem'] as String?,
            userAgent: request.headers.value('user-agent') ?? '',
          ));
        }
      default:
        await forward(request);
    }
  }

  proxy.listen(
    (request) => answer(request).catchError((Object _) async {
      // The browser left the page before it had everything.
      request.response.statusCode = HttpStatus.badGateway;
      await request.response.close().catchError((Object _) {});
    }),
  );
  final close = await browser.open('http://localhost:${proxy.port}/__visit');
  try {
    return await result.future.timeout(
      timeout,
      onTimeout: () =>
          (steps: done, problem: 'no answer within $timeout', userAgent: ''),
    );
  } finally {
    await close();
    await proxy.close(force: true);
    client.close(force: true);
  }
}

String _page(String steps) =>
    '''
<!DOCTYPE html><title>visit</title>
<iframe id="app" style="width: 1000px; height: 700px; border: 0"></iframe>
<script type="module">
const frame = document.querySelector('#app');
const report = (body) => fetch('/__step', {method: 'POST', body: JSON.stringify(body)});
const pause = (ms) => new Promise((done) => setTimeout(done, ms));
const errors = [];
const page = () => frame.contentDocument;
const find = (selector) => page().querySelector(selector);
const text = (selector) => find(selector)?.textContent.trim();
const path = () => frame.contentWindow.location.pathname;

async function until(what, condition) {
  for (const end = Date.now() + 10000; Date.now() < end; await pause(20)) {
    try { if (await condition()) return; } catch (_) {} // between two pages
  }
  throw Error('never happened: ' + what + ' at ' + path() + '\\n'
      + page().body.outerHTML.slice(0, 3000));
}
function equal(actual, expected, what) {
  const [a, b] = [actual, expected].map((v) => JSON.stringify(v));
  if (a !== b) throw Error(what + ': expected ' + b + ', but was ' + a);
}
// Runs `action`, which leads to another page, and waits for that one.
async function navigates(action) {
  const old = frame.contentWindow.document;
  await action();
  await until('another page', () => page() !== old
      && page().readyState === 'complete' && page().URL !== 'about:blank');
  frame.contentWindow.addEventListener('error', (e) => errors.push(e.message));
  // Interactive: no part that hydrates at once is still waiting.
  await until('hydration', () => ![...page().querySelectorAll('[data-lahg-island]')]
      .some((e) => !e.dataset.lahgHydrateStatus));
}
const open = (url) => navigates(() => { frame.contentWindow.location.href = url; });
function click(selector) {
  const element = find(selector);
  if (!element) throw Error('there is no ' + selector + ' at ' + path());
  element.click();
}
// Enters text like a person: focus, input events, and leaving the field.
function type(selector, value) {
  const field = find(selector);
  if (!field) throw Error('there is no ' + selector + ' at ' + path());
  field.focus();
  field.value = value;
  field.dispatchEvent(new InputEvent('input', {bubbles: true}));
  field.dispatchEvent(new Event('change', {bubbles: true}));
}
// Leaves a field. An inactive window, as in a headless run, sends no `blur`.
function leave(selector) {
  const field = find(selector);
  let sent = false;
  field.addEventListener('blur', () => { sent = true; }, {once: true});
  field.blur();
  if (!sent) field.dispatchEvent(new FocusEvent('blur'));
}
async function step(name, action) {
  try {
    await action();
  } catch (error) {
    throw Error(name + ': ' + (error?.message ?? error));
  }
  await report({step: name});
}
let problem = null;
try {
$steps
  if (errors.length) problem = 'script errors: ' + errors.join('; ');
} catch (error) {
  problem = String(error?.message ?? error);
}
await report({end: true, problem});
</script>
''';
