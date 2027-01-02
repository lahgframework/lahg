/// What a visitor downloads and waits for: pages of a real application, built
/// by `lahg build`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'chrome.dart';
import 'measure.dart';

/// The pages of `examples/electronic_shop` a visitor looks at, in order.
const List<String> visitedPages = [
  '/',
  '/shop',
  '/product/nimbus-anc',
  '/about',
  '/cart',
];

/// A slow mobile connection: every answer starts 150 ms after its request, and
/// 1.6 Mbit arrive per second.
const Map<String, Object> slowNetwork = {
  'offline': false,
  'latency': 150,
  'downloadThroughput': 200000,
  'uploadThroughput': 93750,
};

/// `null` without a Dart SDK or the example. [cli] is
/// `packages/lahg_cli/bin/lahg.dart`; the shop is the one of the same version.
Future<List<Metric>?> weightSuite(String cli) async {
  final shop = Directory(
    File(cli).parent.uri
        .resolve('../../../examples/electronic_shop')
        .toFilePath(),
  );
  if (!shop.existsSync()) return null;
  // Beside the shop's own build, which stays as it is.
  const folder = '.dart_tool/lahg/page-weight';
  final output = Directory('${shop.path}/$folder');
  final dart = Platform.isWindows ? 'dart.bat' : 'dart';
  for (final arguments in [
    if (!File('${shop.path}/.dart_tool/package_config.json').existsSync())
      ['pub', 'get'],
    ['run', cli, 'build', '--out-dir', folder],
  ]) {
    final ProcessResult result;
    try {
      result = await Process.run(
        dart,
        arguments,
        workingDirectory: shop.path,
        runInShell: Platform.isWindows,
      );
    } on ProcessException {
      return null;
    }
    if (result.exitCode != 0) {
      throw StateError(
        'dart ${arguments.join(' ')} failed:\n${result.stdout}${result.stderr}',
      );
    }
  }
  try {
    final app = await _BuiltApp.start(output);
    try {
      return [...await visitWeight(app.url), ...?await _firstPaint(app.url)];
    } finally {
      await app.stop();
    }
  } finally {
    output.deleteSync(recursive: true);
  }
}

/// The compressed size of the pages and styles a browser loads from [site]
/// when somebody follows links from one of the [pages] to the next. Files it
/// may keep are loaded once.
Future<List<Metric>> visitWeight(
  Uri site, {
  List<String> pages = visitedPages,
}) async {
  final client = HttpClient()..autoUncompress = false;
  Future<List<int>> load(Uri url, Map<String, String> headers) async {
    final request = await client.getUrl(url);
    request.headers.set('accept-encoding', 'gzip');
    headers.forEach(request.headers.set);
    final response = await request.close();
    final body = await response.expand((chunk) => chunk).toList();
    if (response.statusCode != 200) {
      throw StateError('$url answered ${response.statusCode}');
    }
    return body;
  }

  final kept = <String>{};
  final sizes = <String, int>{};
  var files = 0;
  try {
    for (final page in pages) {
      final body = await load(site.resolve(page), {
        'accept': 'text/html',
        'sec-fetch-mode': 'navigate',
        'sec-fetch-dest': 'document',
        'sec-fetch-site': sizes.isEmpty ? 'none' : 'same-origin',
      });
      sizes[page] = body.length;
      for (final url in stylesheetsOf(utf8.decode(_plain(body)))) {
        if (!kept.add(url)) continue;
        files += (await load(site.resolve(url), const {})).length;
      }
    }
  } finally {
    client.close(force: true);
  }
  final documents = sizes.values.fold(0, (sum, size) => sum + size);
  return [
    Metric('weight.first-page', sizes.values.first / 1024, 'KiB'),
    Metric(
      'weight.visit',
      (documents + files) / 1024,
      'KiB',
      details: {
        'pages': pages.length,
        'documents': documents / 1024,
        'styles': files / 1024,
        'files': kept.length,
      },
    ),
  ];
}

List<int> _plain(List<int> body) =>
    body.length > 2 && body[0] == 0x1f && body[1] == 0x8b
    ? gzip.decode(body)
    : body;

/// The addresses of the stylesheets [html] loads, now or for the next page.
List<String> stylesheetsOf(String html) => [
  for (final tag in RegExp(r'<link\b[^>]*>').allMatches(html))
    if (RegExp('rel="stylesheet"|as="style"').hasMatch(tag[0]!))
      ?RegExp('href="([^"]*)"').firstMatch(tag[0]!)?[1],
];

/// When Chrome shows the first page, with nothing in its cache, and the next
/// one, on a [slowNetwork]. `null` without a Chrome.
Future<List<Metric>?> _firstPaint(Uri site) async {
  final executable = findChrome();
  if (executable == null) return null;
  final chrome = await Chrome.launch(executable);
  try {
    await chrome.send('Page.enable');
    await chrome.send('Network.enable');
    await chrome.send('Network.emulateNetworkConditions', slowNetwork);

    Future<double> painted(String path) async {
      // What is fetched for the next page is part of the visit.
      await chrome.until(
        "location.pathname === '$path' && document.readyState === 'complete' && "
        "performance.getEntriesByName('first-contentful-paint').length > 0 && "
        "[...document.querySelectorAll('link[rel=prefetch]')].every("
        '(link) => performance.getEntriesByName(link.href).length > 0)',
      );
      return ((await chrome.eval(
                "performance.getEntriesByName('first-contentful-paint')[0].startTime",
              ))!
              as num)
          .toDouble();
    }

    final first = <double>[];
    final next = <double>[];
    for (var i = 0; i < 13; i++) {
      await chrome.send('Page.navigate', {'url': 'about:blank'});
      await chrome.send('Network.clearBrowserCache');
      await chrome.send('Page.navigate', {
        'url': '${site.resolve(visitedPages[0])}',
      });
      final start = await painted(visitedPages[0]);
      // As a link does: the browser says where the visitor came from.
      await chrome.eval("void (location.href = '${visitedPages[1]}')");
      final second = await painted(visitedPages[1]);
      // The first round warms both programs up.
      if (i == 0) continue;
      first.add(start);
      next.add(second);
    }
    return [
      summarize('weight.first-paint', first, 'ms'),
      summarize('weight.next-paint', next, 'ms'),
    ];
  } finally {
    await chrome.close();
  }
}

/// A server made by `lahg build`, started as `lahg start` does.
class _BuiltApp {
  _BuiltApp._(this._process, this.url);

  final Process _process;
  final Uri url;

  static Future<_BuiltApp> start(Directory output) async {
    final process = await Process.start(
      '${output.path}/bin/server${Platform.isWindows ? '.exe' : ''}',
      const [],
      environment: {
        'LAHG_ENV': 'production',
        'LAHG_SUPERVISED': '1',
        'LAHG_HOST': '127.0.0.1',
        'LAHG_PORT': '0',
      },
    );
    unawaited(stderr.addStream(process.stderr));
    final started = Completer<Uri>();
    process.stdout
        .transform(utf8.decoder)
        .transform(const LineSplitter())
        .listen((line) {
          final url = RegExp(r'running at (\S+)').firstMatch(line)?[1];
          if (url != null && !started.isCompleted) {
            started.complete(Uri.parse(url));
          }
        });
    try {
      return _BuiltApp._(
        process,
        await started.future.timeout(const Duration(seconds: 30)),
      );
    } on TimeoutException {
      process.kill();
      rethrow;
    }
  }

  Future<void> stop() async {
    await _process.stdin.close();
    await _process.exitCode.timeout(
      const Duration(seconds: 10),
      onTimeout: () {
        _process.kill();
        return _process.exitCode;
      },
    );
  }
}
