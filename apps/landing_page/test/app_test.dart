import 'dart:convert';
import 'dart:io';

import 'package:landing_page/app.dart';
import 'package:landing_page/content.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import '../tool/build_content.dart' as tool;

void main() {
  late LahgServer app;
  final client = HttpClient();

  Future<(int, String)> send(String method, String path, [Object? body]) async {
    final port = app.server!.port;
    final request = await client.open(method, '127.0.0.1', port, path);
    if (body != null) {
      request.headers.contentType = ContentType.json;
      request.write(jsonEncode(body));
    }
    final response = await request.close();
    return (response.statusCode, await utf8.decodeStream(response));
  }

  setUpAll(() async {
    app = createApp(port: 0);
    await app.start();
  });
  tearDownAll(() async {
    client.close();
    await app.stop(force: true);
  });

  test('lib/content.g.dart is up to date', () {
    expect(File(tool.output).readAsStringSync(), tool.buildContent());
  });

  test('serves the landing page', () async {
    final (status, body) = await send('GET', '/');
    expect(status, 200);
    expect(body, contains('LAHG'));
    expect(body, contains('<html lang="id">'));
  });

  test('serves every page of the documentation', () async {
    expect((await send('GET', '/docs')).$1, 200);
    for (final section in Content.load().navigation) {
      for (final page in section['pages']! as List<Object?>) {
        final href = (page! as Map<String, Object?>)['href']! as String;
        expect((await send('GET', href)).$1, 200, reason: href);
      }
    }
  });

  test('code has a button that copies it', () async {
    for (final path in ['/', '/docs/routing']) {
      final (_, body) = await send('GET', path);
      final blocks = '<figure class="lahg-code">'.allMatches(body).length;
      expect(blocks, greaterThan(0), reason: path);
      expect('<pre '.allMatches(body), hasLength(blocks), reason: path);
      expect(
        'data-lahg-copy="pre" data-lahg-copied="Tersalin"'.allMatches(body),
        hasLength(blocks),
        reason: path,
      );
      expect(body, contains('.lahg-code-source {'), reason: path);
    }
  });

  test('the list of pages scrolls to the current one', () async {
    final (_, body) = await send('GET', '/docs/routing');
    final list = RegExp(
      r'<nav class="docs-nav" data-lahg-scroll-to="\[aria-current\]"[\s\S]*?</nav>',
    ).firstMatch(body)?[0];
    expect(list, isNotNull);
    expect(' aria-current='.allMatches(list!), hasLength(1));
    expect(body, isNot(contains('site.js')));
  });

  test('links of the landing page lead somewhere', () async {
    final hrefs = <String>{};
    void collect(Object? value) {
      if (value is Map) {
        if (value['href'] case final String href) hrefs.add(href);
        value.values.forEach(collect);
      } else if (value is List) {
        value.forEach(collect);
      }
    }

    collect(Content.load().landing);
    expect(hrefs, isNotEmpty);
    for (final href in hrefs.where((href) => href.startsWith('/'))) {
      final address = Uri.parse(href);
      final (status, body) = await send('GET', address.path);
      expect(status, 200, reason: href);
      if (address.hasFragment) {
        expect(body, contains('id="${address.fragment}"'), reason: href);
      }
    }
  });

  test('the 404 page says what content/landing.json says', () async {
    final (status, body) = await send('GET', '/nothing');
    expect(status, 404);
    expect(body, contains('<html lang="id">'));
    final landing = Content.load().landing;
    final texts = landing['notFound']! as Map<String, Object?>;
    final footer = landing['footer']! as Map<String, Object?>;
    final docs = landing['docs']! as Map<String, Object?>;
    for (final text in [
      texts['title'],
      texts['text'],
      (texts['action']! as Map<String, Object?>)['label'],
      footer['note'],
      docs['skip'],
      for (final link in landing['nav']! as List<Object?>)
        (link! as Map<String, Object?>)['label'],
    ]) {
      expect(body, contains(text! as String), reason: 'views/404.lah');
    }
  });

  test('answers 404 for what does not exist', () async {
    expect((await send('GET', '/docs/nothing')).$1, 404);
    expect((await send('GET', '/nothing')).$1, 404);
  });

  test('greets, and refuses an empty name', () async {
    final (status, body) = await send('POST', '/_lahg/rpc/greet', {
      'args': {'name': 'Mira'},
    });
    expect(status, 200, reason: body);
    expect(body, contains('Halo Mira!'));
    expect(
      (await send('POST', '/_lahg/rpc/greet', {
        'args': {'name': ' '},
      })).$1,
      422,
    );
  });
}
