// Integration test: boots the real app server (dart run examples/todo_app/main.dart) and
// verifies the served todo application end-to-end.
//
// Run with: dart run test/integration.dart   (from packages/lahg_server)

import 'dart:async';
import 'dart:convert';
import 'dart:io';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  stdout.writeln('== Integration (examples/todo_app/main.dart over HTTP)');

  // Repo root: packages/lahg_server -> packages -> repo root
  final packageDir = Directory.current.path;
  final repoRoot = Directory(
    '$packageDir${Platform.pathSeparator}..${Platform.pathSeparator}..',
  ).absolute.path;

  // Refuse to test against a stale server from a previous run.
  final portFree = await _isPortFree(1234);
  _expect('port 1234 is free before the test', portFree, true);
  if (!portFree) {
    exitCode = 1;
    return;
  }

  // The app reads its pages and writes its database relative to the working
  // directory. Running it in a temporary copy gives a fresh database, and never
  // touches the one in examples/todo_app/data.
  final site = await _temporarySite(repoRoot);
  final webRoot = '${site.path}/examples/todo_app';

  final server = await Process.start('dart', [
    'run',
    '$repoRoot/examples/todo_app/main.dart',
  ], workingDirectory: site.path);
  server.stdout.transform(utf8.decoder).listen(stdout.write);
  server.stderr.transform(utf8.decoder).listen(stderr.write);

  try {
    final reachable = await _waitForServer(1234, server);
    _expect('server starts and listens on 127.0.0.1:1234', reachable, true);
    if (!reachable) {
      exitCode = 1;
      return;
    }

    final client = HttpClient();

    // Home: / (views/beranda.lah) ------------------------------------------
    final page = await _get(client, '/');
    _expect('GET / responds 200', page.status, HttpStatus.ok);
    _expect(
      'GET / responds with Content-Type text/html',
      page.contentType?.startsWith('text/html') ?? false,
      true,
      detail: 'content-type=${page.contentType}',
    );
    _expect(
      'GET / keeps the HTML skeleton intact',
      page.body.startsWith('<!DOCTYPE html>') &&
          page.body.trim().endsWith('</html>'),
      true,
      detail: page.body,
    );
    _expect(
      'GET / serves the todo heading',
      page.body.contains('Daftar Tugas'),
      true,
      detail: page.body,
    );
    _expect(
      'GET / assembles navbar, form and list from components',
      page.body.contains('✓ Tugas') &&
          page.body.contains('Tugas baru...') &&
          page.body.contains('Implementasi halaman daftar tugas'),
      true,
      detail: page.body,
    );
    _expect(
      'GET / computes the stats from the shared data module',
      page.body.contains('3 aktif') && page.body.contains('2 selesai'),
      true,
      detail: page.body,
    );

    // RPC: the stats island on / calls a Dart action and applies its state -
    _expect(
      'GET / ships the stats island with its rpc binding',
      page.body.contains('data-lahg-island') &&
          page.body.contains('data-lahg-rpc') &&
          page.body.contains('todos.refresh'),
      true,
      detail: page.body,
    );
    final rpcOk = await _postJson(
      client,
      '/_lahg/rpc/todos.refresh',
      '{"args":{}}',
    );
    _expect(
      'POST /_lahg/rpc/todos.refresh answers the island state as JSON',
      (rpcOk.status, rpcOk.type, rpcOk.body),
      (200, 'application/json', '{"state":{"nAktif":3,"nSelesai":2}}'),
      detail: rpcOk.body,
    );
    final rpcMiss = await _postJson(
      client,
      '/_lahg/rpc/tidak.ada',
      '{"args":{}}',
    );
    _expect(
      'an unregistered action answers 404 unknown_action',
      (rpcMiss.status, rpcMiss.body.contains('unknown_action')),
      (404, true),
      detail: rpcMiss.body,
    );
    _expect(
      'GET / lists only unfinished todos',
      page.body.contains('Uji integration test lewat HTTP') &&
          !page.body.contains('Rancang struktur views/components/partials'),
      true,
      detail: page.body,
    );
    _expect(
      'GET / hoists the page <title> and the favicon <link> into <head>',
      page.body.contains('<title>Daftar Tugas — Todo Lahg</title>') &&
          page.body.contains('rel="icon"') &&
          page.body.indexOf('<title>') < page.body.indexOf('</head>') &&
          page.body.indexOf('rel="icon"') < page.body.indexOf('</head>'),
      true,
      detail: page.body,
    );

    // Completed page: /selesai (views/selesai.lah) ---------------------------
    final selesai = await _get(client, '/selesai');
    _expect('GET /selesai responds 200', selesai.status, HttpStatus.ok);
    _expect(
      'GET /selesai lists only completed todos',
      selesai.body.contains('Rancang struktur views/components/partials') &&
          !selesai.body.contains('Uji integration test lewat HTTP'),
      true,
      detail: selesai.body,
    );
    _expect(
      'GET /selesai strikes completed titles through',
      selesai.body.contains('text-decoration: line-through'),
      true,
      detail: selesai.body,
    );
    _expect(
      'GET /selesai marks the nav item active',
      selesai.body.contains('Tugas Selesai') &&
          selesai.body.contains('2 tugas sudah ditandai selesai'),
      true,
      detail: selesai.body,
    );

    // Code-first route -------------------------------------------------------
    final beranda = await _getRaw(client, '/beranda');
    _expect(
      'GET /beranda answers 302 (code-first redirect)',
      beranda.status,
      HttpStatus.found,
    );
    _expect('GET /beranda points at /', beranda.location, '/');

    // Static asset -----------------------------------------------------------
    final icon = await _get(client, '/favicon.svg');
    _expect(
      'GET /favicon.svg responds 200 (static asset)',
      icon.status,
      HttpStatus.ok,
    );
    _expect(
      'GET /favicon.svg is served as image/svg+xml',
      icon.contentType?.startsWith('image/svg+xml') ?? false,
      true,
      detail: 'content-type=${icon.contentType}',
    );

    // Form action: POST /tambah -> 303 -> / (Post/Redirect/Get) ------------
    final submit = await _postForm(client, '/tambah', {'judul': 'Beli beras'});
    _expect(
      'POST /tambah answers 303 (Post/Redirect/Get)',
      submit.status,
      HttpStatus.seeOther,
    );
    _expect('POST /tambah redirects back to /', submit.location, '/');

    final home2 = await _get(client, '/');
    _expect(
      'GET / after the submit lists the stored todo',
      home2.body.contains('Beli beras'),
      true,
      detail: home2.body,
    );
    _expect(
      'stats recompute from the database (4 aktif)',
      home2.body.contains('4 aktif'),
      true,
      detail: home2.body,
    );

    // Blank submissions are ignored by the handler.
    final blank = await _postForm(client, '/tambah', {'judul': '   '});
    _expect(
      'POST with a blank judul still redirects',
      blank.status,
      HttpStatus.seeOther,
    );
    final home3 = await _get(client, '/');
    _expect(
      'a blank judul is not stored',
      home3.body.contains('4 aktif') && !home3.body.contains('5 aktif'),
      true,
      detail: home3.body,
    );

    // The database lives inside data/ — a private directory. The file
    // physically sits under the web root, yet `data/` paths are never served,
    // so the 404 proves the protection rather than an absent file.
    _expect(
      'the database physically exists under the web root (data/todos.db)',
      File('$webRoot/data/todos.db').existsSync(),
      true,
    );
    final dbLeak = await _get(client, '/data/todos.db');
    _expect(
      'GET /data/todos.db answers 404 (data/ is private, never served)',
      dbLeak.status,
      HttpStatus.notFound,
    );

    // Client runtime: selective injection + the compiled asset --------------
    const scriptTag = '<script defer src="/_lahg/runtime.js"></script>';
    _expect(
      'GET / injects the client runtime script',
      page.body.contains(scriptTag),
      true,
      detail: page.body,
    );
    _expect(
      'the script tag sits in <head> (defer keeps it out of rendering)',
      page.body.indexOf(scriptTag) >= 0 &&
          page.body.indexOf(scriptTag) < page.body.indexOf('</head>'),
      true,
      detail: page.body,
    );
    _expect(
      'the script tag appears exactly once',
      page.body.split(scriptTag).length - 1,
      1,
      detail: page.body,
    );
    _expect(
      'GET /selesai loads the runtime too (it has data-lahg- markers)',
      selesai.body.contains(scriptTag),
      true,
      detail: selesai.body,
    );

    final runtime = await _get(client, '/_lahg/runtime.js');
    _expect(
      'GET /_lahg/runtime.js responds 200',
      runtime.status,
      HttpStatus.ok,
    );
    _expect(
      'the runtime is served as JavaScript',
      runtime.contentType?.startsWith('text/javascript') ?? false,
      true,
      detail: 'content-type=${runtime.contentType}',
    );
    _expect(
      'the runtime body is the compiled artifact',
      runtime.body.length > 10000,
      true,
      detail: 'length=${runtime.body.length}',
    );

    // Mutations: runtime path (real DELETE) and no-JS path (POST + _method) --
    final hapus = await _send(client, 'DELETE', '/todos/6');
    _expect(
      'DELETE /todos/:id answers 303 (Post/Redirect/Get)',
      hapus.status,
      HttpStatus.seeOther,
    );
    _expect(
      'without a Referer the redirect falls back to /',
      hapus.location,
      '/',
    );
    final afterHapus = await _get(client, '/');
    _expect(
      'the deleted todo is gone from the list',
      afterHapus.body.contains('Beli beras'),
      false,
      detail: afterHapus.body,
    );
    _expect(
      'stats recompute after the delete (3 aktif)',
      afterHapus.body.contains('3 aktif'),
      true,
      detail: afterHapus.body,
    );

    final spoofed = await _send(
      client,
      'POST',
      '/todos/1',
      fields: {'_method': 'delete'},
      referer: 'http://127.0.0.1:1234/selesai',
    );
    _expect(
      'POST with _method=delete answers 303 (form without JavaScript)',
      spoofed.status,
      HttpStatus.seeOther,
    );
    _expect(
      'the redirect returns to the page the form came from',
      spoofed.location,
      '/selesai',
    );
    final selesai2 = await _get(client, '/selesai');
    _expect(
      'the completed todo was deleted from /selesai',
      selesai2.body.contains('Rancang struktur views/components/partials'),
      false,
      detail: selesai2.body,
    );
    _expect(
      'the completed count drops to 1',
      selesai2.body.contains('1 tugas sudah ditandai selesai'),
      true,
      detail: selesai2.body,
    );

    final toggle = await _send(client, 'POST', '/todos/3/toggle');
    _expect(
      'POST /todos/:id/toggle answers 303',
      toggle.status,
      HttpStatus.seeOther,
    );
    final afterToggle = await _get(client, '/');
    _expect(
      'the toggled todo leaves the active list',
      afterToggle.body.contains('Implementasi halaman daftar tugas'),
      false,
      detail: afterToggle.body,
    );
    final selesai3 = await _get(client, '/selesai');
    _expect(
      '...and lands in the completed list',
      selesai3.body.contains('Implementasi halaman daftar tugas'),
      true,
      detail: selesai3.body,
    );

    final unknown = await _send(client, 'DELETE', '/todos/99999');
    _expect(
      'deleting an unknown id still redirects instead of failing',
      unknown.status,
      HttpStatus.seeOther,
    );

    // Negative ---------------------------------------------------------------
    // An explicit-extension URL resolves to the rendered page, never raw source.
    final pageSource = await _get(client, '/beranda.lah');
    _expect(
      'GET /beranda.lah never leaks the .lah source',
      !pageSource.body.contains('export default') &&
          !pageSource.body.contains("from '../components/navbar.lah'") &&
          pageSource.body.startsWith('<!DOCTYPE html>'),
      true,
      detail: pageSource.body,
    );

    final componentSource = await _get(client, '/components/navbar.lah');
    _expect(
      'GET /components/navbar.lah responds 404 (component source never served)',
      componentSource.status,
      HttpStatus.notFound,
    );

    final missing = await _get(client, '/missing');
    _expect('GET /missing responds 404', missing.status, HttpStatus.notFound);

    client.close(force: true);
  } finally {
    // `dart run` spawns a child (dartvm.exe on Windows) that owns the socket;
    // kill the whole tree so the port is really released.
    if (Platform.isWindows) {
      await Process.run('taskkill', ['/PID', '${server.pid}', '/T', '/F']);
    } else {
      server.kill(ProcessSignal.sigterm);
    }
    await server.exitCode;
    await _delete(site);
  }

  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

/// True when nothing is listening on [port].
Future<bool> _isPortFree(int port) async {
  try {
    final probe = await ServerSocket.bind(InternetAddress.loopbackIPv4, port);
    await probe.close();
    return true;
  } on SocketException {
    return false;
  }
}

// ---------------------------------------------------------------------------

class _Response {
  _Response(this.status, this.contentType, this.body);

  final int status;
  final String? contentType;
  final String body;
}

class _RawResponse {
  _RawResponse(this.status, this.location);

  final int status;
  final String? location;
}

Future<_Response> _get(HttpClient client, String path) async {
  final request = await client.getUrl(
    Uri(scheme: 'http', host: '127.0.0.1', port: 1234, path: path),
  );
  final response = await request.close();
  final body = await utf8.decoder.bind(response).join();
  return _Response(
    response.statusCode,
    response.headers.contentType?.toString(),
    body,
  );
}

/// Like [_get], but without following redirects — returns status + Location.
Future<_RawResponse> _getRaw(HttpClient client, String path) async {
  final request = await client.getUrl(
    Uri(scheme: 'http', host: '127.0.0.1', port: 1234, path: path),
  );
  request.followRedirects = false;
  final response = await request.close();
  await utf8.decoder.bind(response).drain<void>();
  return _RawResponse(
    response.statusCode,
    response.headers.value(HttpHeaders.locationHeader),
  );
}

/// POSTs an `application/x-www-form-urlencoded` body without following
/// redirects — returns status + Location (for PRG assertions).
Future<_RawResponse> _postForm(
  HttpClient client,
  String path,
  Map<String, String> fields,
) => _send(client, 'POST', path, fields: fields);

/// Sends a JSON [body] to [path] as `POST`, without following redirects —
/// returns status + content-type + body (RPC and other JSON endpoints).
Future<({int status, String? type, String body})> _postJson(
  HttpClient client,
  String path,
  String body,
) async {
  final request = await client.openUrl(
    'POST',
    Uri(scheme: 'http', host: '127.0.0.1', port: 1234, path: path),
  );
  request.followRedirects = false;
  request.headers.contentType = ContentType.json;
  request.write(body);
  final response = await request.close();
  final text = await utf8.decoder.bind(response).join();
  return (
    status: response.statusCode,
    type: response.headers.contentType?.mimeType,
    body: text,
  );
}

/// Sends [method] to [path] with an optional urlencoded body and `Referer`,
/// without following redirects — returns status + Location.
Future<_RawResponse> _send(
  HttpClient client,
  String method,
  String path, {
  Map<String, String>? fields,
  String? referer,
}) async {
  final request = await client.openUrl(
    method,
    Uri(scheme: 'http', host: '127.0.0.1', port: 1234, path: path),
  );
  request.followRedirects = false;
  if (referer != null) {
    request.headers.set(HttpHeaders.refererHeader, referer);
  }
  if (fields != null) {
    request.headers.contentType = ContentType(
      'application',
      'x-www-form-urlencoded',
    );
    request.write(Uri(queryParameters: fields).query);
  }
  final response = await request.close();
  await utf8.decoder.bind(response).drain<void>();
  return _RawResponse(
    response.statusCode,
    response.headers.value(HttpHeaders.locationHeader),
  );
}

/// A temporary directory laid out like the repository, with the app's pages and
/// the built client runtime, but without its database.
Future<Directory> _temporarySite(String repoRoot) async {
  final runtime = '$repoRoot/packages/lahg_render';
  final build = await Process.run('dart', [
    'run',
    'bin/build.dart',
  ], workingDirectory: runtime);
  if (build.exitCode != 0) stderr.write('${build.stdout}${build.stderr}');

  final site = Directory.systemTemp.createTempSync('lahg_todo_app_');
  for (final folder in ['components', 'partials', 'public', 'views']) {
    _copy(
      '$repoRoot/examples/todo_app/$folder',
      '${site.path}/examples/todo_app',
    );
  }
  // What the app needs to find the runtime; the artifact last, so that it is
  // not older than its source.
  _copy('$runtime/pubspec.yaml', '${site.path}/packages/lahg_render');
  _copy('$runtime/bin/runtime.dart', '${site.path}/packages/lahg_render/bin');
  _copy('$runtime/build/lahg.js', '${site.path}/packages/lahg_render/build');
  return site;
}

/// Copies the file or directory [from] into the directory [into].
void _copy(String from, String into) {
  final target = '$into/${from.split('/').last}';
  if (FileSystemEntity.isDirectorySync(from)) {
    for (final entry in Directory(from).listSync()) {
      _copy(entry.path.replaceAll(r'\', '/'), target);
    }
  } else if (File(from).existsSync()) {
    Directory(into).createSync(recursive: true);
    File(from).copySync(target);
  }
}

/// Deletes [directory]. Windows may hold on to the files of a process for a
/// moment after it ended.
Future<void> _delete(Directory directory) async {
  for (var attempt = 1; ; attempt++) {
    try {
      return directory.deleteSync(recursive: true);
    } on FileSystemException {
      if (attempt == 50) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}

/// Polls until [server] accepts a connection on [port].
Future<bool> _waitForServer(int port, Process server) async {
  // Generous, because a busy machine compiles the app first; a server that
  // exits instead of listening ends the wait at once.
  var exited = false;
  unawaited(server.exitCode.then((_) => exited = true));
  final watch = Stopwatch()..start();
  while (!exited && watch.elapsed < const Duration(seconds: 60)) {
    try {
      final socket = await Socket.connect(
        InternetAddress.loopbackIPv4,
        port,
        timeout: const Duration(milliseconds: 200),
      );
      socket.destroy();
      return true;
    } on SocketException {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
  return false;
}

void _expect(String name, Object? actual, Object? expected, {String? detail}) {
  _checks++;
  final passed = actual == expected;
  if (!passed) {
    _failures++;
  }
  stdout.writeln(
    '${passed ? 'PASS' : 'FAIL'} $name'
    '${passed ? '' : '\n     actual:   $actual\n     expected: $expected${detail == null ? '' : '\n     $detail'}'}',
  );
  if (!passed) {
    stdout.writeln('$_checks checks so far, $_failures failed');
  }
}
