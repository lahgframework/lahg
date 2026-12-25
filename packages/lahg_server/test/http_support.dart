/// Shared by the `http_*_test.dart` suites: temporary apps, an ephemeral
/// server per test and a raw client that sends requests exactly as written.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

/// A temporary app holding [files] (`relative path → content`).
Directory appWith(Map<String, String> files) {
  final root = Directory.systemTemp.createTempSync('lahg_http_');
  addTearDown(() => root.deleteSync(recursive: true));
  files.forEach((path, content) => write(root, path, content));
  return root;
}

File write(Directory root, String path, String content) =>
    File('${root.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);

String page(String text, [String extra = '']) =>
    'function Page({ params, query }) { return <p>$text</p>; }\n'
    'export default Page;\n$extra';

class Reply {
  Reply(this.status, this.headers, this.bytes);

  final int status;
  final HttpHeaders headers;
  final List<int> bytes;

  String get body => utf8.decode(bytes);
  Object? get json => jsonDecode(body);
  String? operator [](String name) => headers.value(name);
  String? get mime => headers.contentType?.mimeType;
}

/// A running server plus a client for it; both end with the test.
class TestServer {
  TestServer._(LahgServer this._server, this.port);

  /// A client for something else that listens on [port].
  TestServer.forClient(this.port) : _server = null;

  static Future<TestServer> start(LahgServer server) async {
    final http = await server.start();
    addTearDown(() => server.stop(force: true));
    return TestServer._(server, http.port);
  }

  final LahgServer? _server;
  LahgServer get server => _server!;
  final int port;

  Uri uri(String path) => Uri.parse('http://127.0.0.1:$port$path');

  Future<Reply> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    Object? body,
  }) async {
    final client = HttpClient();
    try {
      final request = await client.openUrl(method, uri(path));
      request.followRedirects = false;
      headers.forEach(request.headers.set);
      if (body is String) request.add(utf8.encode(body));
      if (body is List<int>) request.add(body);
      final response = await request.close();
      final bytes = await response.expand((chunk) => chunk).toList();
      return Reply(response.statusCode, response.headers, bytes);
    } finally {
      client.close(force: true);
    }
  }

  Future<Reply> get(String path, [Map<String, String> headers = const {}]) =>
      send('GET', path, headers: headers);

  /// Sends [target] untouched — `HttpClient` would resolve `../` itself — and
  /// returns the raw response.
  Future<String> raw(String target, {String method = 'GET'}) async {
    final socket = await Socket.connect('127.0.0.1', port);
    socket.write(
      '$method $target HTTP/1.1\r\nHost: x\r\nConnection: close\r\n\r\n',
    );
    try {
      return await latin1.decoder.bind(socket).join();
    } finally {
      socket.destroy();
    }
  }
}

/// Starts a server on an ephemeral port for [files].
Future<TestServer> serve({
  Map<String, String> files = const {},
  Directory? root,
  String? publicDir = 'public',
  void Function(Lahg lahg)? routes,
  bool exposeErrors = false,
  String? clientRuntime,
  PageDataProvider? data,
  int maxBodyBytes = defaultMaxBodyBytes,
}) => TestServer.start(
  LahgServer(
    root: root ?? appWith({'views/.keep': '', ...files}),
    port: 0,
    views: 'views',
    publicDir: publicDir,
    routes: routes,
    exposeErrors: exposeErrors,
    clientRuntime: clientRuntime,
    data: data,
    maxBodyBytes: maxBodyBytes,
  ),
);
