/// The programs in `example/` do what they say.
library;

import 'dart:convert';

import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import '../example/auth.dart' as auth;
import '../example/rest_api.dart' as rest;
import '../example/server_functions.dart' as functions;
import 'http_support.dart';

const _json = {'content-type': 'application/json'};

void main() {
  test('server_functions.dart', () async {
    final server = await TestServer.start(functions.build(port: 0));
    expect((await server.get('/')).body, contains('data-lahg-rpc'));
    final reply = await server.send(
      'POST',
      '/_lahg/rpc/greet',
      headers: _json,
      body: '{"args":{"name":" Ada "}}',
    );
    expect(reply.json, {'success': true, 'data': 'Hello Ada!'});
  });

  test('rest_api.dart', () async {
    final server = await TestServer.start(rest.build(port: 0));
    expect((await server.get('/api/books?limit=1')).json, hasLength(1));
    final added = await server.send(
      'POST',
      '/api/books',
      headers: _json,
      body: '{"title": "Dune", "year": 1965}',
    );
    expect((added.status, added['location']), (201, '/api/books/2'));
    expect((await server.get('/api/books/2')).json, {
      'title': 'Dune',
      'year': 1965,
    });
    expect((await server.get('/api/books/3')).status, 404);
  });

  test('auth.dart', () async {
    final server = await TestServer.start(await auth.build(port: 0));
    expect((await server.get('/api/me')).status, 401);

    Future<Map<String, String>> signIn(String email, String password) async {
      final reply = await server.send(
        'POST',
        '/api/login',
        headers: _json,
        body: jsonEncode({'email': email, 'password': password}),
      );
      expect(reply.status, 200);
      return {
        'cookie': reply['set-cookie']!.split(';').first,
        csrfHeader: reply[csrfHeader]!,
      };
    }

    final ada = await signIn('ada@example.com', 'correct horse');
    final bob = await signIn('bob@example.com', 'battery staple');
    expect((await server.get('/api/me', ada)).json, {
      'email': 'ada@example.com',
      'name': 'Ada',
    });
    Future<Reply> count(Map<String, String> headers) => server.send(
      'POST',
      '/_lahg/rpc/admin.userCount',
      headers: {..._json, ...headers},
      body: '{}',
    );
    expect((await count(ada)).json, {'success': true, 'data': 2});
    expect((await count(bob)).status, 403);
    expect((await count({})).status, 401);

    expect(
      (await server.send('POST', '/api/logout', headers: ada)).status,
      204,
    );
    expect((await server.get('/api/me', ada)).status, 401);
  });
}
