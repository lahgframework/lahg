/// What counts as downloaded in a visit.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_benchmarks/lahg_benchmarks.dart';
import 'package:test/test.dart';

void main() {
  test('styles are found, whatever they are loaded for', () {
    expect(
      stylesheetsOf(
        '<link rel="icon" href="/a.svg"><link rel="stylesheet" href="/a.css">'
        '<link rel="prefetch" href="/b.css" as="style">'
        '<link rel="preload" as="script" href="/c.js">',
      ),
      ['/a.css', '/b.css'],
    );
  });

  test('a visit loads each page, and a style once', () async {
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    addTearDown(() => server.close(force: true));
    final asked = <String>[];
    server.listen((request) {
      final path = request.uri.path;
      asked.add('$path ${request.headers.value('sec-fetch-site')}');
      final body = switch (path) {
        '/' => '<link rel="stylesheet" href="/a.css">'.padRight(1024),
        '/b' => '<link rel="stylesheet" href="/a.css">'.padRight(2048),
        _ => ''.padRight(512),
      };
      // The size counts as it travels.
      final packed = gzip.encode(utf8.encode(body));
      request.response
        ..headers.set('content-encoding', 'gzip')
        ..add([...packed])
        ..close();
    });
    final [first, visit] = await visitWeight(
      Uri.parse('http://127.0.0.1:${server.port}'),
      pages: ['/', '/b'],
    );
    expect(asked, ['/ none', '/a.css null', '/b same-origin']);
    expect(first.value, lessThan(0.2));
    expect(visit.details['files'], 1);
    expect(visit.details['pages'], 2);
    expect(
      visit.value,
      closeTo(visit.details['documents']! + visit.details['styles']!, 1e-9),
    );
  });
}
