/// Requests per second and latency over real connections. The server runs in
/// a process of its own.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:lahg_server/lahg_server.dart';

import 'fixtures.dart';
import 'measure.dart';

/// Serves the pages in [folder] until standard input closes; writes the port,
/// and the memory in use whenever a line arrives.
Future<void> serveFixture(
  String folder, {
  String? clientRuntime,
  bool production = false,
}) async {
  final server = LahgServer(
    root: folder,
    views: 'views',
    publicDir: 'public',
    port: 0,
    clientRuntime: clientRuntime,
    // What `lahg start` does: files do not change while it runs.
    watchFiles: !production,
    data: (page, params, query) => pageData(page),
  );
  final http = await server.start();
  stdout.writeln(http.port);
  await for (final _ in stdin.transform(utf8.decoder)) {
    stdout.writeln(ProcessInfo.currentRss);
  }
  await server.stop(force: true);
}

/// A server process running [serveFixture].
class FixtureServer {
  FixtureServer._(this._process, this._lines, this.port);

  static Future<FixtureServer> start(
    Directory folder, {
    String? clientRuntime,
    bool production = false,
  }) async {
    // The same program, compiled or not.
    final script = Platform.script.toFilePath();
    final process = await Process.start(Platform.resolvedExecutable, [
      if (Platform.resolvedExecutable.contains(RegExp(r'dart(vm)?(\.exe)?$')))
        script,
      '--serve',
      folder.path,
      if (production) '--production',
      ?clientRuntime,
    ]);
    unawaited(stderr.addStream(process.stderr));
    final lines = StreamIterator(
      process.stdout.transform(utf8.decoder).transform(const LineSplitter()),
    );
    await lines.moveNext();
    return FixtureServer._(process, lines, int.parse(lines.current));
  }

  final Process _process;
  final StreamIterator<String> _lines;
  final int port;

  /// Resident memory of the server, in bytes.
  Future<int> memory() async {
    _process.stdin.writeln();
    await _process.stdin.flush();
    await _lines.moveNext();
    return int.parse(_lines.current);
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

/// Sends requests for [url] over [connections] keep-alive connections for
/// [duration], in an isolate so that client and measuring do not mix.
Future<({List<double> latencies, int errors, int bytes, double seconds})> load(
  Uri url, {
  required int connections,
  required Duration duration,
  Map<String, String> headers = const {},
}) => Isolate.run(() async {
  final client = HttpClient()
    ..maxConnectionsPerHost = connections
    ..autoUncompress = false;
  final latencies = <double>[];
  var errors = 0;
  var bytes = 0;
  final clock = Stopwatch()..start();
  await Future.wait([
    for (var i = 0; i < connections; i++)
      Future(() async {
        while (clock.elapsed < duration) {
          final start = clock.elapsedMicroseconds;
          try {
            final request = await client.getUrl(url);
            headers.forEach(request.headers.set);
            final response = await request.close();
            await for (final chunk in response) {
              bytes += chunk.length;
            }
            if (response.statusCode >= 400) errors++;
          } on Object {
            errors++;
          }
          latencies.add((clock.elapsedMicroseconds - start) / 1000);
        }
      }),
  ]);
  client.close(force: true);
  return (
    latencies: latencies..sort(),
    errors: errors,
    bytes: bytes,
    seconds: clock.elapsedMicroseconds / 1e6,
  );
});

/// What the HTTP suite asks for.
const Map<String, String> httpTargets = {
  'static-page': '/static',
  'dynamic-page': '/dynamic',
  'asset': '/app.css',
};

/// Rate and latency of [url], from several short runs so that the spread
/// between them is known.
Future<Metric> _measure(
  String name,
  Uri url, {
  int connections = 32,
  Map<String, String> headers = const {},
}) async {
  final runs = [
    for (var i = 0; i < 5; i++)
      await load(
        url,
        connections: connections,
        duration: const Duration(milliseconds: 900),
        headers: {HttpHeaders.acceptEncodingHeader: 'identity', ...headers},
      ),
  ];
  final rate = summarize('', [
    for (final run in runs) run.latencies.length / run.seconds,
  ], '');
  final latencies = [for (final run in runs) ...run.latencies]..sort();
  return Metric(
    'http.$name',
    rate.value,
    'req/s',
    noise: rate.noise,
    higherIsBetter: true,
    details: {
      'connections': connections,
      'p50ms': quantile(latencies, 0.5),
      'p95ms': quantile(latencies, 0.95),
      'p99ms': quantile(latencies, 0.99),
      'errors': runs.fold(0, (sum, run) => sum + run.errors),
      'bytesPerResponse':
          runs.fold(0, (sum, run) => sum + run.bytes) ~/ latencies.length,
    },
  );
}

/// The `ETag` of [url], or `null` if the server does not send one.
Future<String?> _etagOf(Uri url) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(url);
    request.headers.set(HttpHeaders.acceptEncodingHeader, 'identity');
    final response = await request.close();
    await response.drain<void>();
    return response.headers.value(HttpHeaders.etagHeader);
  } finally {
    client.close();
  }
}

Future<void> _warmUp(Uri url) =>
    load(url, connections: 8, duration: const Duration(milliseconds: 700));

Future<List<Metric>> httpSuite() => inTemporaryFolder((folder) async {
  writePages(folder);
  final metrics = <Metric>[];
  final server = await FixtureServer.start(folder);
  try {
    for (final MapEntry(key: name, value: path) in httpTargets.entries) {
      final url = Uri.parse('http://127.0.0.1:${server.port}$path');
      await _warmUp(url);
      metrics
        ..add(await _measure(name, url))
        ..add(
          await _measure(
            '$name-gzip',
            url,
            headers: {HttpHeaders.acceptEncodingHeader: 'gzip'},
          ),
        );
    }
    metrics.add(
      Metric('http.server-memory', await server.memory() / (1 << 20), 'MiB'),
    );
  } finally {
    await server.stop();
  }
  return metrics;
});

/// The same server the way `lahg start` runs it, few and many clients at a
/// time, and clients that have the answer already.
Future<List<Metric>> productionSuite() => inTemporaryFolder((folder) async {
  writePages(folder);
  final metrics = <Metric>[];
  final server = await FixtureServer.start(folder, production: true);
  try {
    for (final name in httpTargets.keys) {
      final url = Uri.parse(
        'http://127.0.0.1:${server.port}${httpTargets[name]}',
      );
      await _warmUp(url);
      for (final connections
          in name == 'asset' ? const [32] : const [1, 32, 128]) {
        metrics.add(
          await _measure(
            'production.$name-c$connections',
            url,
            connections: connections,
          ),
        );
      }
      if (await _etagOf(url) case final etag?) {
        metrics.add(
          await _measure(
            'production.$name-unchanged',
            url,
            headers: {HttpHeaders.ifNoneMatchHeader: etag},
          ),
        );
      }
    }
    metrics.add(
      Metric(
        'http.production.server-memory',
        await server.memory() / (1 << 20),
        'MiB',
      ),
    );
  } finally {
    await server.stop();
  }
  return metrics;
});
