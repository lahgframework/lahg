// The host seam used by `lahg dev` and `lahg start`.
import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/host.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

class _Host extends LahgHost {
  _Host(this.root);

  final String root;
  final started_ = <LahgServer>[];
  final rendered = <String>[];
  int created = 0;

  @override
  HostSettings settings() =>
      created++ == 0 ? HostSettings(port: 0, root: root) : const HostSettings();

  @override
  void started(LahgServer server) => started_.add(server);

  @override
  Future<bool> handle(HttpRequest request) async {
    if (request.uri.path == '/tool/fails') throw StateError('tool');
    if (request.uri.path == '/tool/socket') {
      final socket = await WebSocketTransformer.upgrade(request);
      socket.listen((message) => socket.add('echo $message'));
      return true;
    }
    return false;
  }

  @override
  void rendering(LahgContext? context, String file) => rendered.add(file);

  @override
  String document(HttpRequest request, String document) =>
      '$document<!-- ${request.uri.path} -->';

  @override
  RouteResult? failed(HttpRequest request, Object error, StackTrace trace) {
    final diagnostic = diagnosticOf(error)!;
    return HtmlResult('${diagnostic.line}:${diagnostic.column}', status: 500);
  }
}

void main() {
  late Directory root;
  late _Host host;
  late LahgServer server;
  final client = HttpClient();

  Future<(int, String)> get(String path, {String accept = '*/*'}) async {
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:${server.server!.port}$path'),
    );
    request.headers.set('accept', accept);
    final response = await request.close();
    return (response.statusCode, await utf8.decodeStream(response));
  }

  void write(String path, String text) => File('${root.path}/$path')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(text);

  setUp(() async {
    root = Directory.systemTemp.createTempSync('lahg_host');
    write(
      'views/index.lah',
      'function P() {\n  return <h1>hi</h1>;\n}\nexport default P;',
    );
    write(
      'views/bad.lah',
      'function P() {\n  return <h1>{nope}</h1>;\n}\nexport default P;',
    );
    host = _Host(root.path);
    // The app names a port and a root that would not work.
    server = host.run(
      () =>
          LahgServer(root: 'nowhere', port: 1, views: 'views')
            ..lahg.use((request, next) {
              request.response.headers.set('x-app', '1');
              return next();
            }),
    );
    await host.run(server.start);
  });

  tearDown(() async {
    await server.stop(force: true);
    root.deleteSync(recursive: true);
  });
  tearDownAll(() => client.close(force: true));

  test('decides the settings of the first server only', () {
    expect(host.started_, [server]);
    expect(server.port, 0);
    final second = host.run(() => LahgServer(root: 'other', port: 4321));
    expect(second.port, 4321);
    expect(second.lahg.root.path, 'other');
  });

  test('sees the page and has the last word on the document', () async {
    final (status, body) = await get('/');
    expect(status, 200);
    expect(body, contains('<h1>hi</h1>'));
    expect(body, endsWith('<!-- / -->'));
    expect(host.rendered, ['views/index.lah']);
  });

  test('answers failures with their source location', () async {
    expect(await get('/bad'), (500, '2:15<!-- /bad -->'));
    final (status, body) = await get('/bad', accept: 'application/json');
    expect(status, 500);
    expect(jsonDecode(body), contains('error'));
  });

  test('takes over a WebSocket, ahead of the app', () async {
    final socket = await WebSocket.connect(
      'ws://127.0.0.1:${server.server!.port}/tool/socket',
    );
    socket.add('a');
    expect(await socket.first, 'echo a');
    await socket.close();
  });

  test('a host that fails leaves the request to the app', () async {
    expect((await get('/tool/fails')).$1, 404);
  });

  test('without a host the app decides', () async {
    final plain = LahgServer(root: root.path, port: 0, views: 'views');
    await plain.start();
    addTearDown(plain.stop);
    final request = await client.getUrl(
      Uri.parse('http://127.0.0.1:${plain.server!.port}/bad'),
    );
    final response = await request.close();
    expect(response.statusCode, 500);
    expect(await utf8.decodeStream(response), 'Internal Server Error');
  });

  group('manifest', () {
    BundleManifest read(String text) {
      write('lahg.json', text);
      return BundleManifest.read(root);
    }

    test('round trips', () {
      const manifest = BundleManifest(
        name: 'shop',
        executable: 'bin/server',
        root: 'app',
        clientRuntime: 'lahg.js',
        port: 80,
      );
      final copy = read(jsonEncode(manifest.toJson()));
      expect(copy.toJson(), manifest.toJson());
    });

    test('refuses what it cannot run', () {
      for (final text in ['', '[]', '{"format": 99}', '{"format": 1}']) {
        expect(
          () => read(text),
          throwsA(
            isA<ConfigurationError>().having(
              (e) => e.message,
              'message',
              contains('lahg build'),
            ),
          ),
          reason: text,
        );
      }
      File('${root.path}/lahg.json').deleteSync();
      expect(
        () => BundleManifest.read(root),
        throwsA(isA<ConfigurationError>()),
      );
    });

    test('the environment wins, and error details stay private', () {
      final manifest = BundleManifest(
        name: 'x',
        executable: 'bin/x',
        root: 'app',
        host: '0.0.0.0',
        port: 80,
      );
      var settings = BundleHost(root, manifest, {}).settings();
      expect((settings.host, settings.port), ('0.0.0.0', 80));
      expect(settings.exposeErrors, isFalse);
      settings = BundleHost(root, manifest, {
        'LAHG_PORT': '81',
        'LAHG_HOST': '::1',
        'LAHG_EXPOSE_ERRORS': 'true',
      }).settings();
      expect((settings.host, settings.port), ('::1', 81));
      expect(settings.exposeErrors, isTrue);
      final host = BundleHost(root, manifest, {})..settings();
      expect(host.settings().port, isNull);
    });
  });
}
