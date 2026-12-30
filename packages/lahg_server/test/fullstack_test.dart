/// Server functions, validation, the REST helpers, the error model, the
/// request context and application services.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

const _json = {'content-type': 'application/json'};

extension on TestServer {
  Future<Reply> call(
    String function, [
    Object? args = const <String, Object?>{},
    Map<String, String> headers = const {},
  ]) => send(
    'POST',
    '/_lahg/rpc/$function',
    headers: {..._json, ...headers},
    body: jsonEncode({'args': args}),
  );
}

extension on Reply {
  Map<String, Object?> get error =>
      (this.json as Map)['error'] as Map<String, Object?>;
  String get code => error['code']! as String;
  Object? get fields => (error['details']! as Map)['fields'];
}

/// Test authentication: `X-Test-User: 7:admin,editor`.
LahgMiddleware get _testUser => authenticate([
  (context) {
    final parts = context.headers.value('x-test-user')?.split(':');
    return parts == null
        ? null
        : Principal(
            parts[0],
            roles: parts.length > 1 ? parts[1].split(',') : [],
          );
  },
]);

Map<String, String> _as(String user) => {'x-test-user': user};

void main() {
  group('server functions', () {
    late List<Object?> ran;
    late TestServer server;

    setUp(() async {
      ran = [];
      server = await serve(
        maxBodyBytes: 4096,
        routes: (lahg) => lahg
          ..use(_testUser)
          ..serverFunction(
            'math.add',
            access: Access.public,
            input: Field.object({'a': Field.integer(), 'b': Field.integer()}),
            handler: (context, input) {
              ran.add(input);
              return (input['a']! as int) + (input['b']! as int);
            },
          )
          ..serverFunction(
            'later',
            access: Access.public,
            input: Field.nothing(),
            handler: (context, _) async {
              await Future<void>.delayed(Duration.zero);
              return [
                'async',
                null,
                {'x': 1.5},
              ];
            },
          )
          ..serverFunction(
            'me',
            access: Access.authenticated,
            input: Field.nothing(),
            handler: (context, _) => context.principal!.id,
          )
          ..serverFunction(
            'admin.wipe',
            access: Access.role('admin'),
            input: Field.object({'confirm': Field.boolean()}),
            handler: (context, _) => ran.add('wiped'),
          )
          ..serverFunction(
            'even',
            access: Access.where(
              (_, principal) => int.parse(principal.id).isEven,
            ),
            input: Field.nothing(),
            handler: (_, _) => true,
          )
          ..serverFunction(
            'boom',
            access: Access.public,
            input: Field.nothing(),
            handler: (_, _) => throw StateError('secret detail at line 7'),
          )
          ..serverFunction(
            'secret',
            access: Access.public,
            input: Field.nothing(),
            handler: (_, _) => {'key': const ServerOnly('sk-live-123')},
          )
          ..rpc('old', (call) => {'n': 1}),
      );
    });

    test('answer any JSON value in a stable envelope', () async {
      final reply = await server.call('math.add', {'a': 2, 'b': 3});
      expect(reply.status, 200);
      expect(reply.json, {'success': true, 'data': 5});
      expect(reply['cache-control'], 'no-store');
      expect((await server.call('later')).json, {
        'success': true,
        'data': [
          'async',
          null,
          {'x': 1.5},
        ],
      });
    });

    test('are reachable through the dispatcher by either key', () async {
      for (final key in ['name', 'function']) {
        final reply = await server.send(
          'POST',
          '/_lahg/rpc',
          headers: _json,
          body: jsonEncode({
            key: 'math.add',
            'args': {'a': 1, 'b': 1},
          }),
        );
        expect(reply.json, {'success': true, 'data': 2}, reason: key);
      }
      final both = await server.send(
        'POST',
        '/_lahg/rpc',
        headers: _json,
        body: jsonEncode({'name': 'math.add', 'function': 'admin.wipe'}),
      );
      expect((both.status, both.code), (400, 'missing_action'));
    });

    test('leave actions as they were', () async {
      expect((await server.call('old')).json, {
        'state': {'n': 1},
      });
    });

    test('unknown names are refused, inherited ones included', () async {
      for (final name in [
        'nope',
        'toString',
        'hashCode',
        'math',
        'math.add.x',
      ]) {
        final reply = await server.call(name);
        expect(
          (reply.status, reply.code),
          (404, 'unknown_action'),
          reason: name,
        );
        expect((reply.json! as Map)['success'], isFalse);
      }
    });

    test('validate before running', () async {
      final reply = await server.call('math.add', {'a': '2', 'c': 1});
      expect((reply.status, reply.code), (422, 'validation_error'));
      expect(reply.fields, {
        'a': 'must be a whole number',
        'b': 'is required',
        'c': 'is not expected',
      });
      expect(ran, isEmpty);
    });

    test('refuse malformed requests', () async {
      Future<(int, String)> post(
        String body, [
        String type = 'application/json',
      ]) async {
        final reply = await server.send(
          'POST',
          '/_lahg/rpc/math.add',
          headers: {'content-type': type},
          body: body,
        );
        return (reply.status, reply.code);
      }

      expect(await post('{"args":'), (400, 'invalid_json'));
      expect(await post('[]'), (400, 'invalid_args'));
      expect(await post('{"args": 3}'), (400, 'invalid_args'));
      expect(await post('{}', 'text/plain'), (415, 'unsupported_media_type'));
      expect(await post('{"args":{"a":"${'x' * 5000}"}}'), (
        413,
        'payload_too_large',
      ));
      final get = await server.get('/_lahg/rpc/math.add');
      expect(
        (get.status, get.code, get['allow']),
        (405, 'method_not_allowed', 'POST'),
      );
      expect(ran, isEmpty);
    });

    test('check access before anything else', () async {
      final anonymous = await server.call('admin.wipe', {'bad': true});
      expect(
        (anonymous.status, anonymous.code),
        (401, 'authentication_required'),
      );
      final user = await server.call('admin.wipe', {
        'bad': true,
      }, _as('7:user'));
      expect((user.status, user.code), (403, 'permission_denied'));
      expect(ran, isEmpty);
      final admin = await server.call('admin.wipe', {
        'confirm': true,
      }, _as('1:admin'));
      expect(admin.status, 200);
      expect((await server.call('me', {}, _as('7'))).json, {
        'success': true,
        'data': '7',
      });
      expect((await server.call('even', {}, _as('8'))).status, 200);
      expect((await server.call('even', {}, _as('7'))).status, 403);
    });

    test('a client cannot name its own principal or roles', () async {
      for (final forged in [
        {
          'principal': {
            'id': '1',
            'roles': ['admin'],
          },
          'confirm': true,
        },
        {
          'user': {'id': 1},
          'roles': ['admin'],
          'confirm': true,
        },
      ]) {
        final reply = await server.send(
          'POST',
          '/_lahg/rpc/admin.wipe?role=admin',
          headers: _json,
          body: jsonEncode({'args': forged, 'principal': forged['principal']}),
        );
        expect(reply.status, 401);
      }
      expect(ran, isEmpty);
    });

    test('never reveal internal errors or server-only values', () async {
      for (final name in ['boom', 'secret']) {
        final reply = await server.call(name);
        expect(reply.status, 500);
        expect(reply.json, {
          'success': false,
          'error': {
            'code': 'internal_error',
            'message': 'Internal Server Error',
          },
        });
      }
    });

    test('names are unique across functions, actions and services', () {
      final lahg = Lahg(root: appWith({}))..rpc('a', (call) => {});
      void add(String name) => lahg.serverFunction(
        name,
        access: Access.public,
        input: Field.nothing(),
        handler: (_, _) => null,
      );
      expect(() => add('a'), throwsA(isA<LahgException>()));
      add('b');
      expect(() => add('b'), throwsA(isA<LahgException>()));
      expect(() => lahg.rpc('b', (call) => {}), throwsA(isA<LahgException>()));
      expect(() => add('../x'), throwsA(isA<LahgException>()));
      expect(lahg.rpcRegistry.names, ['a', 'b']);
    });
  });

  test('requireAuth cannot be passed by naming two actions', () async {
    final db = SqliteDatabase.memory();
    addTearDown(db.close);
    await AuthSchema.create(db);
    final auth = AuthService(db, secret: 'x');
    var ran = false;
    final server = await serve(
      routes: (lahg) => lahg
        ..service('auth', auth.build)
        ..use(requireAuth(auth))
        ..rpc('private', (call) {
          ran = true;
          return {};
        }),
    );
    for (final body in [
      {'name': 'auth.login', 'function': 'private'},
      {'name': 'private', 'function': 'auth.login'},
      {'function': 'private'},
    ]) {
      final reply = await server.send(
        'POST',
        '/_lahg/rpc',
        headers: _json,
        body: jsonEncode(body),
      );
      expect(reply.status, 401, reason: '$body');
    }
    expect(ran, isFalse);
    // The public action itself is still reachable, by either key.
    final login = await server.send(
      'POST',
      '/_lahg/rpc',
      headers: _json,
      body: jsonEncode({'function': 'auth.login'}),
    );
    expect(login.code, 'missing_fields');
  });

  group('validation', () {
    Object? parse(
      Validator<Object?> field,
      Object? value, {
      bool text = false,
    }) {
      try {
        return field.parse(value, fromText: text);
      } on ValidationException catch (error) {
        return error.errors;
      }
    }

    Map<String, String> bad(String message, [String path = '']) => {
      path: message,
    };

    test('text', () {
      final name = Field.string(min: 2, max: 4, trim: true);
      expect(parse(name, ' abc '), 'abc');
      expect(parse(name, null), bad('is required'));
      expect(parse(name, 3), bad('must be text'));
      expect(parse(name, ' a '), bad('must have at least 2 characters'));
      expect(parse(name, 'abcde'), bad('must have at most 4 characters'));
      expect(parse(name, 'a\u0000b'), bad('contains an invalid character'));
      expect(
        parse(Field.string(pattern: RegExp(r'^\d+$')), 'x'),
        bad('has an invalid format'),
      );
      expect(
        parse(Field.string(oneOf: {'a', 'b'}), 'c'),
        bad('must be one of a, b'),
      );
    });

    test('numbers and booleans', () {
      expect(parse(Field.integer(min: 1, max: 9), 5), 5);
      expect(parse(Field.integer(min: 1), 0), bad('must be at least 1'));
      expect(parse(Field.integer(max: 9), 10), bad('must be at most 9'));
      for (final value in ['5', 5.5, true, double.infinity]) {
        expect(parse(Field.integer(), value), bad('must be a whole number'));
      }
      expect(parse(Field.number(), 2), 2.0);
      expect(
        parse(Field.number(), jsonDecode('1e999')),
        bad('must be a number'),
      );
      expect(parse(Field.boolean(), 'true'), bad('must be true or false'));
    });

    test('text input is converted, strictly', () {
      expect(parse(Field.integer(), '-12', text: true), -12);
      for (final value in ['0x1F', ' 5', '5.0', '', '99999999999999999999']) {
        expect(
          parse(Field.integer(), value, text: true),
          bad('must be a whole number'),
          reason: value,
        );
      }
      expect(parse(Field.number(), '1.5', text: true), 1.5);
      expect(parse(Field.number(), 'NaN', text: true), bad('must be a number'));
      expect(parse(Field.boolean(), 'on', text: true), true);
      expect(
        parse(Field.boolean(), 'yes', text: true),
        bad('must be true or false'),
      );
    });

    test('nested values report their path', () {
      final order = Field.object({
        'address': Field.object({'city': Field.string(min: 1)}),
        'tags': Field.list(Field.string(), max: 2),
      });
      expect(
        parse(order, {
          'address': {'city': '', 'zip': 1},
          'tags': ['a', 2],
        }),
        {
          'address.city': 'must not be empty',
          'address.zip': 'is not expected',
          'tags[1]': 'must be text',
        },
      );
      expect(
        parse(order, {
          'address': 'x',
          'tags': [1, 2, 3],
        }),
        {'address': 'must be an object', 'tags': 'must have at most 2 items'},
      );
      expect(parse(order, []), bad('must be an object'));
    });

    test('optional keys stay out, defaults come in', () {
      final patch = Field.object({
        'title': Field.string().optional(),
        'done': Field.boolean().optional(),
        'size': Field.integer().withDefault(3),
      });
      expect(parse(patch, {'title': null}), {'title': null, 'size': 3});
      expect(parse(patch, {'done': 1}), {'done': 'must be true or false'});
      expect(
        parse(Field.object({'a': Field.string()}, ignoreUnknown: true), {
          'a': 'x',
          'b': 1,
        }),
        {'a': 'x'},
      );
    });

    test('own rules and conversions run on valid values only', () {
      final range =
          Field.object({'from': Field.integer(), 'to': Field.integer()})
              .rule(
                (v) => (v['from']! as int) > (v['to']! as int)
                    ? 'is reversed'
                    : null,
              )
              .map((v) => (v['from']! as int, v['to']! as int));
      expect(parse(range, {'from': 1, 'to': 2}), (1, 2));
      expect(parse(range, {'from': 3, 'to': 2}), bad('is reversed'));
      expect(parse(range, {'from': 'x', 'to': 2}), {
        'from': 'must be a whole number',
      });
      expect(
        parse(Field.string().optional().map((s) => s?.length), null),
        isNull,
      );
      expect(parse(Field.nothing(), {'x': 1}), {'x': 'is not expected'});
    });

    test('a list full of errors does not blow up the answer', () {
      final errors = parse(
        Field.list(Field.integer()),
        List.filled(10000, 'x'),
      );
      expect((errors! as Map), hasLength(Validation.maxErrors));
    });
  });

  group('REST', () {
    final id = Field.object({'id': Field.integer(min: 1)});
    final note = Field.object({
      'title': Field.string(min: 1),
      'stars': Field.integer().withDefault(0),
    });

    Future<TestServer> start({bool exposeErrors = false}) => serve(
      exposeErrors: exposeErrors,
      files: {
        'views/404.lah': 'export default () => <h1>lost</h1>;',
        'views/500.lah': 'export default () => <h1>broken</h1>;',
      },
      routes: (lahg) => lahg
        ..use(_testUser)
        ..api('/api', (api) {
          api
            ..get(
              '/notes',
              handler: (request, params) => JsonResult(
                request.context.validQuery(
                  Field.object({'page': Field.integer(min: 1).withDefault(1)}),
                ),
              ),
            )
            ..get(
              '/notes/:id',
              handler: (request, params) {
                final context = request.context;
                final note = context.validParams(id)['id'];
                context.ensure(note != 3, hide: true);
                context.ensure(
                  note == int.tryParse(context.principal?.id ?? ''),
                );
                return JsonResult({'id': note});
              },
            )
            ..get(
              '/boom',
              handler: (_, _) => throw StateError('secret detail'),
            );
          for (final add in [api.post, api.put, api.patch, api.delete]) {
            add(
              '/notes',
              handler: (request, params) async => JsonResult(
                await request.context.validBody(note),
                status: 201,
              ),
            );
          }
        })
        ..get('/boom', handler: (_, _) => throw StateError('secret detail')),
    );

    test('every method takes validated JSON', () async {
      final server = await start();
      for (final method in ['POST', 'PUT', 'PATCH', 'DELETE']) {
        final reply = await server.send(
          method,
          '/api/notes',
          headers: _json,
          body: '{"title":"a"}',
        );
        expect(reply.status, 201, reason: method);
        expect(reply.json, {'title': 'a', 'stars': 0}, reason: method);
      }
    });

    test('a form body is accepted and converted', () async {
      final server = await start();
      final reply = await server.send(
        'POST',
        '/api/notes',
        headers: {'content-type': 'application/x-www-form-urlencoded'},
        body: 'title=a&stars=4&_csrf=x',
      );
      expect(reply.json, {'title': 'a', 'stars': 4});
    });

    test('failures have the right status and are always JSON', () async {
      final server = await start();
      Future<(int, String)> fails(
        String method,
        String path, {
        Object? body,
        String? user,
        Map<String, String>? headers,
      }) async {
        final reply = await server.send(
          method,
          path,
          headers: headers ?? {..._json, if (user != null) ..._as(user)},
          body: body,
        );
        expect(reply.mime, 'application/json', reason: '$method $path');
        expect(reply.body, isNot(contains('secret detail')));
        return (reply.status, reply.code);
      }

      expect(await fails('POST', '/api/notes', body: '{'), (
        400,
        'invalid_json',
      ));
      expect(await fails('GET', '/api/notes/7'), (
        401,
        'authentication_required',
      ));
      expect(await fails('GET', '/api/notes/7', user: '8'), (
        403,
        'permission_denied',
      ));
      expect(await fails('GET', '/api/notes/3', user: '8'), (404, 'not_found'));
      expect(await fails('GET', '/api/notes/x'), (404, 'not_found'));
      expect(await fails('GET', '/api/nothing'), (404, 'not_found'));
      expect(await fails('PUT', '/api/notes/7'), (405, 'method_not_allowed'));
      expect(
        await fails(
          'POST',
          '/api/notes',
          headers: {'content-type': 'text/csv'},
          body: 'x',
        ),
        (415, 'unsupported_media_type'),
      );
      expect(await fails('POST', '/api/notes', body: '{}'), (
        422,
        'validation_error',
      ));
      expect(await fails('GET', '/api/notes?page=0'), (
        422,
        'validation_error',
      ));
      expect(await fails('GET', '/api/boom'), (500, 'internal_error'));
      expect((await server.get('/api/notes/7', _as('7'))).json, {'id': 7});
    });

    test('the site around it keeps its pages', () async {
      final server = await start();
      expect((await server.get('/nothing')).body, contains('lost'));
      expect((await server.get('/apix')).body, contains('lost'));
      expect((await server.get('/boom')).body, contains('broken'));
      // Unless the client asks for JSON.
      final json = await server.get('/boom', {'accept': 'application/json'});
      expect(json.code, 'internal_error');
    });

    test('exposeErrors adds the detail for development', () async {
      final server = await start(exposeErrors: true);
      final reply = await server.get('/api/boom');
      expect(reply.error['debug'], contains('secret detail'));
      expect(reply.error['message'], 'Internal Server Error');
    });

    test('rateLimit answers 429 with Retry-After', () async {
      final server = await serve(
        routes: (lahg) => lahg.api(
          '/api',
          (api) => api.get('/x', handler: (_, _) => const TextResult('ok')),
          middleware: [
            rateLimit(max: 2, key: (r) => r.headers.value('k') ?? ''),
          ],
        ),
      );
      expect((await server.get('/api/x')).status, 200);
      expect((await server.get('/api/x')).status, 200);
      final limited = await server.get('/api/x');
      expect((limited.status, limited.code), (429, 'rate_limited'));
      expect(int.parse(limited['retry-after']!), inInclusiveRange(1, 60));
      expect((await server.get('/api/x', {'k': 'other'})).status, 200);
    });
  });

  test('database failures become generic answers', () async {
    final db = SqliteDatabase.memory(foreignKeys: true);
    addTearDown(db.close);
    await db.executeScript(
      'CREATE TABLE users (email TEXT UNIQUE); '
      "INSERT INTO users VALUES ('ada@example.com')",
    );
    final server = await serve(
      routes: (lahg) => lahg.api(
        '/api',
        (api) => api
          ..post(
            '/twice',
            handler: (_, _) async {
              await db.execute('INSERT INTO users VALUES (?)', [
                'ada@example.com',
              ]);
              return null;
            },
          )
          ..post(
            '/broken',
            handler: (_, _) async {
              await db.select('SELECT * FROM missing_table');
              return null;
            },
          )
          ..post(
            '/down',
            handler: (_, _) => throw const DatabaseException(
              'host db-1',
              kind: DatabaseErrorKind.connection,
            ),
          ),
      ),
    );
    for (final (path, status, code) in [
      ('/api/twice', 409, 'conflict'),
      ('/api/broken', 500, 'database_error'),
      ('/api/down', 503, 'database_error'),
    ]) {
      final reply = await server.send('POST', path);
      expect((reply.status, reply.code), (status, code), reason: path);
      expect(
        reply.body,
        isNot(
          anyOf(
            contains('users'),
            contains('missing'),
            contains('db-1'),
            contains('ada'),
          ),
        ),
      );
    }
  });

  group('context', () {
    test(
      'is reachable from the data provider, and separate per request',
      () async {
        final server = await serve(
          files: {
            'views/me.lah': 'function P({ who }) { return <p>[{who}]</p>; }\nexport default P;',
          },
          data: (page, params, query) async {
            await Future<void>.delayed(const Duration(milliseconds: 5));
            return {'who': LahgContext.current!.principal?.id ?? 'nobody'};
          },
          routes: (lahg) => lahg.use(_testUser),
        );
        final replies = await Future.wait([
          for (var i = 0; i < 8; i++) server.get('/me', _as('$i')),
          server.get('/me'),
        ]);
        for (var i = 0; i < 8; i++) {
          expect(replies[i].body, contains('[$i]'));
        }
        expect(replies.last.body, contains('[nobody]'));
        expect(LahgContext.current, isNull);
      },
    );

    test('has an id clients see, which they cannot choose', () async {
      final server = await serve(
        routes: (lahg) =>
            lahg.get('/x', handler: (r, _) => TextResult(r.context.id)),
      );
      final a = await server.get('/x', {'x-request-id': 'forged'});
      final b = await server.get('/x');
      expect(a['x-request-id'], a.body);
      expect({a.body, b.body, 'forged'}, hasLength(3));
    });

    test('cleans up in reverse, after failures too', () async {
      final log = <String>[];
      final cleaned = Completer<void>();
      final server = await serve(
        routes: (lahg) => lahg.get(
          '/x',
          handler: (request, _) {
            request.context
              ..onDone(cleaned.complete)
              ..onDone(() => log.add('first'))
              ..onDone(() => throw StateError('cleanup'))
              ..onDone(() async => log.add('last'));
            throw StateError('handler');
          },
        ),
      );
      expect((await server.get('/x')).status, 500);
      // The answer is out before the cleanups run.
      await cleaned.future.timeout(const Duration(seconds: 10));
      expect(log, ['last', 'first']);
    });

    test('is cancelled when the server gives up on it', () async {
      final entered = Completer<LahgContext>();
      final cancelled = Completer<void>();
      final server = await serve(
        routes: (lahg) => lahg.get(
          '/slow',
          handler: (request, _) async {
            final context = request.context;
            entered.complete(context);
            await context.cancelled;
            cancelled.complete();
            return null;
          },
        ),
      );
      unawaited(server.get('/slow').then<void>((_) {}, onError: (_) {}));
      final context = await entered.future;
      expect(context.isCancelled, isFalse);
      await server.server.stop(timeout: const Duration(milliseconds: 50));
      await cancelled.future.timeout(const Duration(seconds: 2));
    });
  });

  group('services', () {
    LahgServer server(void Function(Lahg lahg) routes) =>
        LahgServer(root: appWith({}), port: 0, routes: routes);

    test('start in order, stop in reverse after the last request', () async {
      final log = <String>[];
      final inside = Completer<void>();
      final app = server(
        (lahg) => lahg
          ..provide<StringBuffer>((_) async {
            log.add('+buffer');
            return StringBuffer('data');
          }, dispose: (_) => log.add('-buffer'))
          ..provide<List<String>>((app) {
            log.add('+list');
            return [app.read<StringBuffer>().toString()];
          }, dispose: (_) => log.add('-list'))
          ..get(
            '/x',
            handler: (request, _) async {
              inside.complete();
              await Future<void>.delayed(const Duration(milliseconds: 50));
              log.add('request');
              return TextResult(request.context.read<List<String>>().single);
            },
          ),
      );
      final running = await TestServer.start(app);
      expect(log, ['+buffer', '+list']);
      final reply = running.get('/x');
      await inside.future;
      await app.stop();
      expect((await reply).body, 'data');
      expect(log.skip(2), ['request', '-list', '-buffer']);
      expect(
        () => app.lahg.read<StringBuffer>(),
        throwsA(isA<LahgException>()),
      );
      // And again: a restarted server gets new ones.
      await app.start();
      expect(log.last, '+list');
    });

    test('one that fails stops the start and closes the others', () async {
      final log = <String>[];
      final app = server(
        (lahg) => lahg
          ..provide<StringBuffer>(
            (_) => StringBuffer(),
            dispose: (_) => log.add('closed'),
          )
          ..provide<List<int>>((_) => throw StateError('no database')),
      );
      await expectLater(app.start(), throwsStateError);
      expect(log, ['closed']);
      expect(app.isRunning, isFalse);
    });

    test('a port that is taken closes them as well', () async {
      final taken = await ServerSocket.bind('127.0.0.1', 0);
      addTearDown(taken.close);
      final log = <String>[];
      final app = LahgServer(
        root: appWith({}),
        port: taken.port,
        routes: (lahg) => lahg.provide<StringBuffer>(
          (_) => StringBuffer(),
          dispose: (_) => log.add('closed'),
        ),
      );
      await expectLater(app.start(), throwsA(isA<SocketException>()));
      expect(log, ['closed']);
    });

    test('missing and duplicate ones are named', () {
      final lahg = Lahg(root: appWith({}))
        ..provide<StringBuffer>((_) => StringBuffer());
      Matcher says(String text) => throwsA(
        isA<LahgException>().having(
          (e) => e.message,
          'message',
          contains(text),
        ),
      );
      expect(
        () => lahg.provide<StringBuffer>((_) => StringBuffer()),
        says('already provided'),
      );
      expect(() => lahg.read<StringBuffer>(), says('not created yet'));
      expect(
        () => lahg.read<List<int>>(),
        says('no service of type List<int>'),
      );
    });
  });
}
