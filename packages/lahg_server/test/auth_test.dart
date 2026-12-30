// Auth service and inter-service RPC tests.
//
// Run with: dart run test/auth_test.dart
import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';

int _passed = 0;
int _failed = 0;

void main() async {
  await _authServiceTests();
  await _interServiceTests();
  await _middlewareTests();
  await _hardeningTests();

  print('\n$_passed passed, $_failed failed');
  if (_failed > 0) {
    throw Exception('$_failed test(s) failed');
  }
}

Future<void> _authServiceTests() async {
  _section('AuthService');

  final db = SqliteDatabase.open(':memory:');
  await AuthSchema.create(db);
  final auth = AuthService(db, secret: 'test-secret');

  // --- register ---
  final reg = await _catch(() async {
    final result = await _callAuthMethod(auth, 'register', {
      'email': 'alice@example.com',
      'password': 'secret123',
      'name': 'Alice',
    });
    _expect('register returns a token', result.containsKey('token'), true);
    _expect(
      'register returns user',
      (result['user'] as Map)['email'],
      'alice@example.com',
    );
  });
  if (reg != null) _fail('register', reg);

  // --- login ---
  final login = await _catch(() async {
    final result = await _callAuthMethod(auth, 'login', {
      'email': 'alice@example.com',
      'password': 'secret123',
    });
    _expect('login returns a token', result.containsKey('token'), true);
    _expect(
      'login returns user name',
      (result['user'] as Map)['name'],
      'Alice',
    );
  });
  if (login != null) _fail('login', login);

  // --- bad password ---
  final badPw = await _catch(() async {
    await _callAuthMethod(auth, 'login', {
      'email': 'alice@example.com',
      'password': 'wrong',
    });
    _fail('login with bad password', 'should have thrown');
  });
  _expect('login with bad password throws', badPw != null, true);
  if (badPw is ApiException) {
    _expect('bad password is 401', badPw.status, 401);
  }

  // --- verify ---
  final verify = await _catch(() async {
    final loginResult = await _callAuthMethod(auth, 'login', {
      'email': 'alice@example.com',
      'password': 'secret123',
    });
    final token = loginResult['token'] as String;
    final result = await _callAuthMethod(auth, 'verify', {'token': token});
    _expect(
      'verify returns user',
      (result['user'] as Map)['email'],
      'alice@example.com',
    );
  });
  if (verify != null) _fail('verify', verify);

  // --- verify invalid token ---
  final badToken = await _catch(() async {
    await _callAuthMethod(auth, 'verify', {'token': 'nope'});
    _fail('verify with bad token', 'should have thrown');
  });
  _expect('verify with bad token throws', badToken != null, true);

  // --- logout ---
  final logout = await _catch(() async {
    final loginResult = await _callAuthMethod(auth, 'login', {
      'email': 'alice@example.com',
      'password': 'secret123',
    });
    final token = loginResult['token'] as String;
    await _callAuthMethod(auth, 'logout', {'token': token});
    await _callAuthMethod(auth, 'verify', {'token': token});
    _fail('verify after logout', 'should have thrown');
  });
  _expect('logout invalidates the token', logout != null, true);

  // --- duplicate email ---
  final dup = await _catch(() async {
    await _callAuthMethod(auth, 'register', {
      'email': 'alice@example.com',
      'password': 'secret123',
      'name': 'A',
    });
    _fail('duplicate register', 'should have thrown');
  });
  _expect('duplicate register throws', dup != null, true);
  if (dup is ApiException) {
    _expect('duplicate is 409', dup.status, 409);
  }

  // --- weak password ---
  final weak = await _catch(() async {
    await _callAuthMethod(auth, 'register', {
      'email': 'bob@example.com',
      'password': 'short',
      'name': 'Bob',
    });
    _fail('weak password', 'should have thrown');
  });
  _expect('weak password throws', weak != null, true);
  if (weak is ApiException) {
    _expect('weak password is 400', weak.status, 400);
  }

  // --- tokenFromHeader ---
  _expect(
    'tokenFromHeader parses Bearer',
    AuthService.tokenFromHeader('Bearer abc123'),
    'abc123',
  );
  _expect(
    'tokenFromHeader without Bearer',
    AuthService.tokenFromHeader('abc123'),
    'abc123',
  );
  _expect('tokenFromHeader null', AuthService.tokenFromHeader(null), '');
}

Future<void> _interServiceTests() async {
  _section('Inter-service RPC');

  final db = SqliteDatabase.open(':memory:');
  await AuthSchema.create(db);
  final auth = AuthService(db, secret: 's');
  final rpc = RpcRegistry();
  final services = ServiceRegistry(rpc: rpc);
  services.build('auth', auth.build);

  // A service that calls auth internally.
  services.register(
    Service('app')..method('whoami', (call) async {
      final token = call.args['token'] as String? ?? '';
      final result = await call.callService('auth', 'verify', {'token': token});
      return {'email': (result['user'] as Map)['email']};
    }),
  );

  // Register + login to get a valid token.
  await _callAuthMethod(auth, 'register', {
    'email': 'x@y.z',
    'password': 'password1',
    'name': 'X',
  });
  final loginResult = await _callAuthMethod(auth, 'login', {
    'email': 'x@y.z',
    'password': 'password1',
  });
  final token = loginResult['token'] as String;

  // --- callService works ---
  final inter = await _catch(() async {
    final handler = rpc.handlers['app.whoami']!;
    final result = await handler(
      RpcRequest(
        name: 'app.whoami',
        args: {'token': token},
        request: _dummyRequest(),
        services: services,
      ),
    );
    _expect('inter-service call returns result', result['email'], 'x@y.z');
  });
  if (inter != null) _fail('inter-service call', inter);

  // --- null registry throws ---
  final nullReg = await _catch(() async {
    final handler = rpc.handlers['app.whoami']!;
    await handler(
      RpcRequest(
        name: 'app.whoami',
        args: {'token': token},
        request: _dummyRequest(),
        services: null,
      ),
    );
    _fail('null registry', 'should have thrown');
  });
  _expect('null registry throws', nullReg != null, true);

  // --- unknown service ---
  final unknownSvc = await _catch(() async {
    final call = RpcRequest(
      name: 'app.x',
      args: {},
      request: _dummyRequest(),
      services: services,
    );
    await call.callService('nosuch', 'method', {});
    _fail('unknown service', 'should have thrown');
  });
  _expect('unknown service throws', unknownSvc != null, true);
  if (unknownSvc is ApiException) {
    _expect('unknown service is 404', unknownSvc.status, 404);
  }

  // --- unknown method ---
  final unknownMeth = await _catch(() async {
    final call = RpcRequest(
      name: 'app.x',
      args: {},
      request: _dummyRequest(),
      services: services,
    );
    await call.callService('app', 'nope', {});
    _fail('unknown method', 'should have thrown');
  });
  _expect('unknown method throws', unknownMeth != null, true);
  if (unknownMeth is ApiException) {
    _expect('unknown method is 404', unknownMeth.status, 404);
  }
}

Future<void> _middlewareTests() async {
  _section('Auth middleware (over HTTP)');

  final db = SqliteDatabase.open(':memory:');
  await AuthSchema.create(db);
  final auth = AuthService(db, secret: 's');

  // Create a temp directory for Lahg root.
  final tmp = Directory.systemTemp.createTempSync('lahg_auth_test');
  try {
    File('${tmp.path}/index.lah')
        .writeAsStringSync('export default () => <p>hi</p>;');

    // Server 1: auth RPC + optionalAuth (for register/login and optional tests)
    final lahg = Lahg(root: tmp.path, exposeErrors: true);
    lahg.service('auth', auth.build);
    lahg.use(optionalAuth(auth));
    lahg.get(
      '/open',
      handler: (request, params) async {
        return JsonResult({'ok': true});
      },
    );
    lahg.get(
      '/maybe',
      handler: (request, params) async {
        return JsonResult({'email': request.user?['email']});
      },
    );

    // Server 2: requireAuth + protected route (for testing enforcement)
    final guarded = Lahg(root: tmp.path, exposeErrors: true);
    guarded.use(requireAuth(auth));
    guarded.get(
      '/secret',
      handler: (request, params) async {
        return JsonResult({'email': request.user?['email']});
      },
    );

    // Start both servers on ephemeral ports.
    final srv1 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv1.listen(lahg.serve);
    final srv2 = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    srv2.listen(guarded.serve);

    final base1 = 'http://127.0.0.1:${srv1.port}';
    final base2 = 'http://127.0.0.1:${srv2.port}';

    try {
      // Register a user.
      final regRaw = await _post('$base1/_lahg/rpc/auth.register', {
        'args': {'email': 'mw@x.y', 'password': 'password1', 'name': 'MW'},
      });
      final regRes = regRaw['state'] as Map<String, dynamic>;
      _expect('register over HTTP works', regRes['user'] != null, true);

      // Login.
      final loginRaw = await _post('$base1/_lahg/rpc/auth.login', {
        'args': {'email': 'mw@x.y', 'password': 'password1'},
      });
      final loginRes = loginRaw['state'] as Map<String, dynamic>;
      final token = loginRes['token'] as String;
      _expect('login over HTTP returns token', token.isNotEmpty, true);

      // --- requireAuth (srv2): no token → 401 ---
      final noTok = await _get('$base2/secret');
      _expect('no token → 401', noTok.statusCode, 401);

      // --- requireAuth (srv2): bad token → 401 ---
      final badTok = await _get(
        '$base2/secret',
        headers: {'authorization': 'Bearer bogus'},
      );
      _expect('bad token → 401', badTok.statusCode, 401);

      // --- requireAuth (srv2): valid token → 200 ---
      final good = await _get(
        '$base2/secret',
        headers: {'authorization': 'Bearer $token'},
      );
      _expect('valid token → 200', good.statusCode, 200);
      _expect(
        'user email is attached',
        (jsonDecode(good.body) as Map)['email'],
        'mw@x.y',
      );

      // --- the `token` cookie ---
      for (final (cookie, status) in [
        ('a=b; token=$token; c=d', 200),
        ('token=${token}x', 401),
        ('token=%zz', 401),
        ('xtoken=$token', 401),
        ('token', 401),
      ]) {
        final answer = await _get('$base2/secret', headers: {'cookie': cookie});
        _expect(
          'cookie "${cookie.replaceAll(token, '…')}"',
          answer.statusCode,
          status,
        );
      }
      final stale = await _get(
        '$base1/maybe',
        headers: {'authorization': 'Bearer bogus'},
      );
      _expect(
        'optional: a wrong token is nobody',
        '${stale.statusCode} ${stale.body}',
        '200 {"email":null}',
      );

      // --- optionalAuth (srv1): no token → 200 anonymous ---
      final anon = await _get('$base1/maybe');
      _expect('optional: no token → 200', anon.statusCode, 200);
      _expect(
        'optional: user is null',
        (jsonDecode(anon.body) as Map)['email'],
        null,
      );

      final withTok = await _get(
        '$base1/maybe',
        headers: {'authorization': 'Bearer $token'},
      );
      _expect('optional: with token → 200', withTok.statusCode, 200);
      _expect(
        'optional: user is attached',
        (jsonDecode(withTok.body) as Map)['email'],
        'mw@x.y',
      );
    } finally {
      await srv1.close(force: true);
      await srv2.close(force: true);
    }
  } finally {
    tmp.deleteSync(recursive: true);
  }
}

Future<void> _hardeningTests() async {
  _section('Auth hardening');

  final db = SqliteDatabase.open(':memory:');
  await AuthSchema.create(db);
  final auth = AuthService(db, secret: 'a', maxLoginAttempts: 3);
  const alice = {'email': 'a@b.c', 'password': 'password1'};

  // Hashing must leave the event loop free: a timer keeps ticking.
  var ticks = 0;
  final timer = Timer.periodic(const Duration(milliseconds: 5), (_) => ticks++);
  final token =
      (await _callAuthMethod(auth, 'register', alice))['token'] as String;
  timer.cancel();
  _expect('hashing does not block the event loop', ticks >= 3, true);

  final stored = db.selectSync('SELECT token FROM sessions').single['token'];
  _expect('the raw token is not stored', stored == token, false);
  _expect(
    'a stored value is not a usable token',
    await _status(() => auth.verifyToken('$stored')),
    401,
  );
  _expect(
    'a token is bound to the secret',
    await _status(() => AuthService(db, secret: 'b').verifyToken(token)),
    401,
  );
  _expect(
    'the token itself verifies',
    (await auth.verifyToken(token))['email'],
    'a@b.c',
  );

  _expect(
    'a session that is over is refused',
    await _status(() async {
      final old = await _callAuthMethod(auth, 'login', alice);
      await db.execute('UPDATE sessions SET expires_at = 1 WHERE user_id = 1');
      return auth.verifyToken(old['token'] as String);
    }),
    401,
  );
  await _callAuthMethod(auth, 'login', alice);
  await auth.invalidateAllSessions(1);
  _expect(
    'no session of a user is left after ending all',
    db.selectSync('SELECT 1 FROM sessions WHERE user_id = 1').length,
    0,
  );
  final gone = (await _callAuthMethod(auth, 'login', alice))['token'] as String;
  await db.execute('DELETE FROM users WHERE id = 1');
  _expect(
    'the session of a deleted user is refused',
    await _status(() => auth.verifyToken(gone)),
    401,
  );
  await _callAuthMethod(auth, 'register', alice);

  _expect(
    'a non-string argument is a 400',
    await _status(() => _callAuthMethod(auth, 'login', {'email': 5})),
    400,
  );
  final twins = await Future.wait([
    for (var i = 0; i < 2; i++)
      _status(
        () => _callAuthMethod(auth, 'register', {
          'email': 'twin@b.c',
          'password': 'password1',
        }),
      ),
  ]);
  twins.sort();
  _expect('parallel registration: one wins, one 409', '$twins', '[200, 409]');

  // An unknown email must cost a full hash as well.
  final clock = Stopwatch()..start();
  final wrong = {'email': 'a@b.c', 'password': 'wrong-one'};
  await _status(() => _callAuthMethod(auth, 'login', wrong));
  final known = clock.elapsedMilliseconds;
  clock.reset();
  await _status(
    () => _callAuthMethod(auth, 'login', {...wrong, 'email': 'no@b.c'}),
  );
  final unknown = clock.elapsedMilliseconds;
  _expect('unknown emails take comparable time', unknown > known ~/ 4, true);

  await _callAuthMethod(auth, 'login', alice); // success clears the count
  final guesses = await Future.wait([
    for (var i = 0; i < 4; i++)
      _status(() => _callAuthMethod(auth, 'login', wrong)),
  ]);
  _expect('the 4th attempt is a 429', '$guesses', '[401, 401, 401, 429]');

  // Globally registered requireAuth.
  final tmp = Directory.systemTemp.createTempSync('lahg_auth_test');
  File('${tmp.path}/login.lah')
      .writeAsStringSync('export default () => <p>login</p>;');
  File('${tmp.path}/secret.lah')
      .writeAsStringSync('export default () => <p>secret</p>;');
  final lahg = Lahg(root: tmp.path)
    ..use(requireAuth(auth, public: ['/login', '/open/*']))
    ..service('auth', auth.build)
    ..rpc('private', (call) => {'ok': true});
  final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
  server.listen(lahg.serve);
  final base = 'http://127.0.0.1:${server.port}';
  try {
    final named = await _post('$base/_lahg/rpc/auth.login', {'args': alice});
    _expect('login passes global requireAuth', named['state'] != null, true);
    final dispatched = await _post('$base/_lahg/rpc', {
      'name': 'auth.login',
      'args': alice,
    });
    _expect('...through the dispatcher too', dispatched['state'] != null, true);
    for (final (url, body) in [
      ('$base/_lahg/rpc/private', {'args': <String, Object?>{}}),
      ('$base/_lahg/rpc', {'name': 'private'}),
    ]) {
      final refused = await _post(url, body);
      _expect(
        'other actions stay protected ($body)',
        (refused['error'] as Map?)?['code'],
        'missing_token',
      );
    }
    _expect('public page', (await _get('$base/login')).statusCode, 200);
    _expect('private page', (await _get('$base/secret')).statusCode, 401);
    _expect(
      'an encoded ../ cannot leave a public prefix',
      (await _get('$base/open/..%2fsecret')).statusCode,
      401,
    );
  } finally {
    await server.close(force: true);
    tmp.deleteSync(recursive: true);
    await db.close();
  }
}

/// Status [body] fails with, or 200.
Future<int> _status(Future<Object?> Function() body) async {
  final error = await _catch(body);
  if (error == null) return 200;
  return error is ApiException ? error.status : 500;
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

void _section(String name) => print('\n== $name');

void _expect(String name, Object? actual, Object? expected) {
  final ok = actual == expected;
  if (ok) {
    _passed++;
    print('PASS $name');
  } else {
    _failed++;
    print('FAIL $name — expected $expected, got $actual');
  }
}

void _fail(String name, Object? detail) {
  _failed++;
  print('FAIL $name — $detail');
}

Future<Object?> _catch(Future<void> Function() fn) async {
  try {
    await fn();
    return null;
  } catch (e) {
    return e;
  }
}

Future<Map<String, Object?>> _callAuthMethod(
  AuthService auth,
  String method,
  Map<String, Object?> args,
) async {
  final service = Service('auth');
  auth.build(service);
  final handler = service.methods[method]!;
  return handler(
    RpcRequest(name: 'auth.$method', args: args, request: _dummyRequest()),
  );
}

/// A minimal HttpRequest stand-in for tests that never read the request.
/// RpcRequest stores it but auth methods only access `call.args`.
HttpRequest _dummyRequest() => _DummyHttpRequest();

class _DummyHttpRequest implements HttpRequest {
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

Future<Map<String, dynamic>> _post(
  String url,
  Map<String, Object?> body,
) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse(url);
    final req = await client.postUrl(uri);
    req.headers.contentType = ContentType(
      'application',
      'json',
      charset: 'utf-8',
    );
    req.write(jsonEncode(body));
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    return jsonDecode(text) as Map<String, dynamic>;
  } finally {
    client.close(force: true);
  }
}

Future<({int statusCode, String body})> _get(
  String url, {
  Map<String, String> headers = const {},
}) async {
  final client = HttpClient();
  try {
    final uri = Uri.parse(url);
    final req = await client.getUrl(uri);
    headers.forEach((k, v) => req.headers.set(k, v));
    final res = await req.close();
    final text = await res.transform(utf8.decoder).join();
    return (statusCode: res.statusCode, body: text);
  } finally {
    client.close(force: true);
  }
}
