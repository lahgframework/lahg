import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:lahg_render/lahg_render.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'component.dart';
import 'fixtures.dart';

/// Starts [server], which should have been given `port: 0`, and stops it
/// after the test.
Future<TestServer> startServer(LahgServer server) async {
  final http = await server.start();
  addTearDown(() => server.stop(force: true));
  return TestServer._(server, http.port);
}

/// Serves [files] (path → content), pages being below `views/` and static
/// files below `public/`, for one test.
///
/// Pages are interactive when [clientRuntime] is given: the result of
/// [buildClientRuntime].
Future<TestServer> serveFiles(
  Map<String, String> files, {
  void Function(Lahg app)? routes,
  PluginRegistry? plugins,
  PageDataProvider? data,
  String? clientRuntime,
}) => startServer(
  LahgServer(
    root: projectWith({'views/.keep': '', 'public/.keep': '', ...files}),
    port: 0,
    views: 'views',
    publicDir: 'public',
    routes: routes,
    plugins: plugins,
    data: data,
    clientRuntime: clientRuntime,
  ),
);

/// Compiles the script that makes pages interactive, unless that was done
/// since it last changed, and returns its path. Call it in `setUpAll`; the
/// first time takes some seconds.
Future<String> buildClientRuntime() async {
  final library = (await Isolate.resolvePackageUri(
    Uri.parse('package:lahg_render/lahg_render.dart'),
  ))!;
  final package = File.fromUri(library).parent.parent;
  final packages = File.fromUri((await Isolate.packageConfig)!);
  final folder = Directory('.dart_tool/lahg_testing')
    ..createSync(recursive: true);
  ClientRuntime into(File output) =>
      ClientRuntime(packageRoot: package, packages: packages, output: output);

  final script = File('${folder.path}/lahg.js').absolute;
  if (into(script).isStale) {
    // Test files run at the same time: none may see a half-written script.
    final own = folder.createTempSync('runtime_');
    try {
      final built = File('${own.path}/lahg.js').absolute;
      await into(built).build();
      built.renameSync(script.path);
    } finally {
      own.deleteSync(recursive: true);
    }
  }
  return script.path;
}

/// A running server.
class TestServer {
  TestServer._(this.server, this.port);

  final LahgServer server;
  final int port;

  /// The address of [path].
  Uri uri([String path = '/']) => Uri.parse('http://127.0.0.1:$port$path');

  /// A visitor of its own, without cookies.
  TestClient client() {
    final client = TestClient(uri(''));
    addTearDown(client.close);
    return client;
  }
}

/// Sends requests like one visitor's browser: it keeps cookies, and sends the
/// CSRF token of the last page along. It does not follow redirects.
class TestClient {
  TestClient(this.base);

  final Uri base;
  final HttpClient _http = HttpClient();

  /// By name.
  final Map<String, Cookie> cookies = {};

  /// Sent as `X-Lahg-CSRF`; taken from every answer that has one.
  String? csrfToken;

  Future<TestResponse> get(
    String path, {
    Map<String, String> headers = const {},
  }) => send('GET', path, headers: headers);

  /// Sends [fields] like an HTML form, the CSRF token as its hidden field.
  Future<TestResponse> submit(
    String path,
    Map<String, String> fields, {
    Map<String, String> headers = const {},
  }) => send(
    'POST',
    path,
    headers: {
      'content-type': 'application/x-www-form-urlencoded',
      'accept': 'text/html',
      ...headers,
    },
    body: Uri(queryParameters: {csrfField: ?csrfToken, ...fields}).query,
    csrf: false,
  );

  /// Calls the server function [name] like a page does.
  Future<TestResponse> call(
    String name, [
    Map<String, Object?> input = const {},
  ]) => sendJson('POST', '/_lahg/rpc/$name', {'args': input});

  Future<TestResponse> sendJson(
    String method,
    String path,
    Object? body, {
    Map<String, String> headers = const {},
  }) => send(
    method,
    path,
    headers: {'content-type': 'application/json', ...headers},
    body: jsonEncode(body),
  );

  /// Sends one request. [csrf] says whether the token goes along as a header,
  /// which it does for everything that changes something.
  Future<TestResponse> send(
    String method,
    String path, {
    Map<String, String> headers = const {},
    String? body,
    bool csrf = true,
  }) async {
    final request = await _http.openUrl(
      method,
      // Not resolve(), which would take "//a/b" for another host.
      Uri.parse('${base.origin}$path'),
    );
    request.followRedirects = false;
    if (cookies.isNotEmpty) {
      request.headers.set(
        HttpHeaders.cookieHeader,
        [for (final cookie in cookies.values) '${cookie.name}=${cookie.value}']
            .join('; '),
      );
    }
    if (csrf && csrfToken != null && method != 'GET' && method != 'HEAD') {
      request.headers.set(csrfHeader, csrfToken!);
    }
    headers.forEach(request.headers.set);
    if (body != null) request.add(utf8.encode(body));
    final response = await request.close();
    final bytes = await response.expand((chunk) => chunk).toList();
    for (final cookie in response.cookies) {
      if (cookie.maxAge == 0 || cookie.value.isEmpty) {
        cookies.remove(cookie.name);
      } else {
        cookies[cookie.name] = cookie;
      }
    }
    final answer = TestResponse._(response.statusCode, response.headers, bytes);
    csrfToken = answer.header(csrfHeader) ?? csrfToken;
    if (response.headers.contentType?.mimeType == 'text/html') {
      csrfToken =
          answer.page.document
              .querySelector('meta[name="lahg-csrf"]')
              ?.attributes['content'] ??
          csrfToken;
    }
    return answer;
  }

  void close() => _http.close(force: true);
}

/// What a [TestServer] answered, with the body read.
class TestResponse {
  TestResponse._(this.status, this.headers, this.bytes);

  final int status;
  final HttpHeaders headers;
  final List<int> bytes;

  late final String body = utf8.decode(bytes);

  /// The body as JSON.
  Object? get json => jsonDecode(body);

  /// What a server function returned; fails the test when it did not
  /// succeed.
  Object? get data => status == HttpStatus.ok && json is Map
      ? (json! as Map)['data']
      : fail('the call failed with $status: $body');

  /// The body as a page.
  late final Rendered page = Rendered(body);

  String? header(String name) => headers.value(name);

  @override
  String toString() => '$status $body';
}
