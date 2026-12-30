/// Sessions, cookies, CSRF and authentication.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:test/test.dart';

import 'http_support.dart';

/// A browser as far as these tests need one: it keeps cookies and the CSRF
/// token, and says where a request comes from.
class Browser {
  Browser(this.server);

  final TestServer server;
  final Map<String, String> cookies = {};
  String? csrf;
  late Reply last;

  Future<Reply> send(
    String method,
    String path, {
    Object? body,
    bool withToken = true,
    Map<String, String> headers = const {},
  }) async {
    last = await server.send(
      method,
      path,
      headers: {
        if (cookies.isNotEmpty)
          'cookie': cookies.entries
              .map((e) => '${e.key}=${e.value}')
              .join('; '),
        'sec-fetch-site': 'same-origin',
        if (body is Map) 'content-type': 'application/json',
        if (withToken && csrf != null) csrfHeader: csrf!,
        ...headers,
      },
      body: body is Map ? jsonEncode(body) : body,
    );
    for (final header in last.headers['set-cookie'] ?? const <String>[]) {
      final cookie = Cookie.fromSetCookieValue(header);
      if (cookie.maxAge == 0) {
        cookies.remove(cookie.name);
      } else {
        cookies[cookie.name] = cookie.value;
      }
    }
    csrf = last[csrfHeader] ?? csrf;
    return last;
  }

  Future<Reply> get(String path) => send('GET', path);
  Future<Reply> post(String path, [Object? body]) =>
      send('POST', path, body: body);
}

String? _code(Reply reply) =>
    ((reply.json! as Map)['error'] as Map?)?['code'] as String?;

void main() {
  /// Runs [tests] with every store.
  void withStores(void Function(Future<SessionStore> Function() open) tests) {
    group('memory store', () => tests(() async => MemorySessionStore()));
    group(
      'database store',
      () => tests(() async {
        final db = SqliteDatabase.memory();
        addTearDown(db.close);
        await Migrator(db, [DatabaseSessionStore.migration('1')]).migrate();
        return DatabaseSessionStore(db);
      }),
    );
  }

  withStores((open) {
    late SessionStore store;
    late DateTime now;
    late SessionManager sessions;

    setUp(() async {
      store = await open();
      now = DateTime.now();
      sessions = SessionManager(
        store: store,
        lifetime: const Duration(days: 7),
        idleTimeout: const Duration(hours: 24),
        clock: () => now,
        csrf: CsrfProtection(
          trustedOrigins: ['https://admin.example.com'],
          exempt: ['/hooks/*'],
          tokenLifetime: const Duration(hours: 1),
        ),
      );
    });

    Future<TestServer> start({
      void Function(Lahg lahg)? more,
      SessionManager? manager,
    }) => serve(
      files: {
        'views/form.lah': 'function P({ csrfToken }) { return <form><input type="hidden" name="_csrf" value={csrfToken} /></form>; }\nexport default P;',
        'views/live.lah': 'function P() { return <button data-lahg-post="/x">x</button>; }\nexport default P;',
      },
      clientRuntime: 'unused.js',
      routes: (lahg) {
        lahg
          ..useSessions(manager ?? sessions)
          ..get(
            '/who',
            handler: (request, _) {
              final context = request.context;
              return JsonResult({
                'id': context.principal?.id,
                'cart': context.session['cart'],
                'color': context.session['color'],
              });
            },
          )
          ..post(
            '/login/:id',
            handler: (request, params) async {
              await request.context.session.signIn(
                Principal(
                  params['id']!,
                  roles: ['user'],
                  claims: {'name': 'Ada'},
                ),
              );
              return const JsonResult({'ok': true});
            },
          )
          ..post(
            '/logout',
            handler: (request, _) async {
              await request.context.session.signOut();
              return const JsonResult({'ok': true});
            },
          )
          ..post(
            '/rotate',
            handler: (request, _) async {
              await request.context.session.rotate();
              return const JsonResult({'ok': true});
            },
          )
          ..post(
            '/set/:key/:value',
            handler: (request, params) async {
              await request.context.session.set(
                params['key']!,
                params['value'] == 'null' ? null : params['value'],
              );
              return const JsonResult({'ok': true});
            },
          )
          ..post(
            '/hooks/x',
            handler: (request, _) =>
                JsonResult({'id': request.context.principal?.id}),
          )
          ..api(
            '/private',
            (api) => api.post('/x', handler: (r, _) => const JsonResult(1)),
            middleware: [authorize(Access.authenticated)],
          );
        more?.call(lahg);
      },
    );

    Future<Map<String, Object?>> who(Browser browser) async =>
        (await browser.get('/who')).json! as Map<String, Object?>;

    test('a visitor gets no cookie until something is stored', () async {
      final browser = Browser(await start());
      await browser.get('/who');
      expect(browser.cookies, isEmpty);
      expect(browser.last['cache-control'], isNull);
      await browser.post('/set/cart/3');
      expect(browser.cookies.keys, ['__Host-lahg']);
      expect(await who(browser), {'id': null, 'cart': '3', 'color': null});
      expect(browser.last['cache-control'], 'private, no-cache');
      await browser.post('/set/cart/null');
      expect((await who(browser))['cart'], isNull);
    });

    test('the cookie is locked down', () async {
      final browser = Browser(await start());
      final header = (await browser.post('/login/7'))['set-cookie']!;
      final cookie = Cookie.fromSetCookieValue(header);
      expect(cookie.value, matches(RegExp(r'^[\w-]{43}$')));
      expect(
        (
          cookie.httpOnly,
          cookie.secure,
          cookie.sameSite,
          cookie.path,
          cookie.domain,
        ),
        (true, true, SameSite.lax, '/', null),
      );
      expect(cookie.maxAge, closeTo(7 * 24 * 3600, 5));
      expect(cookie.expires, isNotNull);
    });

    test('signing in changes the identifier and keeps the values', () async {
      final browser = Browser(await start());
      await browser.post('/set/cart/3');
      final before = Map.of(browser.cookies);
      await browser.post('/login/7');
      expect(browser.cookies, isNot(before));
      expect(await who(browser), {'id': '7', 'cart': '3', 'color': null});
      // The old identifier, which an attacker may have planted, is dead.
      final attacker = Browser(browser.server)..cookies.addAll(before);
      expect(await who(attacker), {'id': null, 'cart': null, 'color': null});
      // Somebody else signing in does not inherit the values.
      await browser.post('/login/8');
      expect(await who(browser), {'id': '8', 'cart': null, 'color': null});
    });

    test('signing out ends the session on the server', () async {
      final browser = Browser(await start());
      await browser.post('/login/7');
      final stolen = Browser(browser.server)..cookies.addAll(browser.cookies);
      expect((await who(stolen))['id'], '7');
      await browser.post('/logout');
      expect(browser.cookies, isEmpty);
      expect((await who(stolen))['id'], isNull);
    });

    test('a page says which user it is for, without the id', () async {
      final browser = Browser(await start());
      Future<String?> user() async =>
          RegExp('<meta name="lahg-user" content="([^"]*)">')
              .firstMatch((await browser.get('/live')).body)
              ?.group(1);

      await browser.post('/set/cart/3');
      expect(browser.last['x-lahg-user'], isNull);
      expect(await user(), isNull, reason: 'a session, but nobody signed in');

      await browser.post('/login/7');
      final ada = browser.last['x-lahg-user'];
      expect(ada, matches(RegExp(r'^[\w-]{16}$')));
      expect(await user(), ada);
      await browser.post('/rotate');
      expect(await user(), ada);

      await browser.post('/login/8');
      final other = browser.last['x-lahg-user'];
      expect(other, isNot(ada));
      expect(await user(), other);
      await browser.post('/logout');
      expect(browser.last['x-lahg-user'], '-');
      expect(await user(), isNull);
      await browser.post('/login/7');
      expect(await user(), ada);
    });

    test('rotating keeps everything but the identifier', () async {
      final browser = Browser(await start());
      await browser.post('/login/7');
      await browser.post('/set/cart/3');
      final before = Map.of(browser.cookies);
      expect((await browser.post('/rotate')).status, 200);
      expect(browser.cookies, isNot(before));
      expect(await who(browser), {'id': '7', 'cart': '3', 'color': null});
      expect(
        (await who(Browser(browser.server)..cookies.addAll(before)))['id'],
        isNull,
      );
    });

    test('sessions end when idle, and in any case at the end', () async {
      final browser = Browser(await start());
      await browser.post('/login/7');
      for (var day = 0; day < 6; day++) {
        now = now.add(const Duration(hours: 23));
        expect((await who(browser))['id'], '7', reason: 'day $day');
      }
      now = now.add(const Duration(hours: 25));
      expect((await who(browser))['id'], isNull);

      await browser.post('/login/7');
      final signedInAt = now;
      while (now.difference(signedInAt) < const Duration(days: 7)) {
        expect((await who(browser))['id'], '7');
        now = now.add(const Duration(hours: 20));
      }
      expect((await who(browser))['id'], isNull);
    });

    test('invented and malformed identifiers are nobody', () async {
      final server = await start();
      for (final value in ['x', '', 'a' * 5000, "' OR 1=1 --", '%00']) {
        final browser = Browser(server)..cookies['__Host-lahg'] = value;
        expect((await who(browser))['id'], isNull, reason: value);
      }
    });

    test('a running request cannot undo a sign-out', () async {
      final inside = Completer<void>();
      final leave = Completer<void>();
      final browser = Browser(
        await start(
          more: (lahg) => lahg.post(
            '/slow',
            handler: (request, _) async {
              inside.complete();
              await leave.future;
              await request.context.session.set('cart', 'late');
              return const JsonResult(1);
            },
          ),
        ),
      );
      await browser.post('/login/7');
      final other = Browser(browser.server)
        ..cookies.addAll(browser.cookies)
        ..csrf = browser.csrf;
      final slow = other.send(
        'POST',
        '/slow',
        headers: {'accept': 'application/json'},
      );
      await inside.future;
      await browser.post('/logout');
      leave.complete();
      expect((await slow).status, 401);
      expect((await who(other))['id'], isNull);
    });

    test('parallel changes of different values all survive', () async {
      final browser = Browser(await start());
      await browser.post('/login/7');
      await Future.wait([
        for (final path in ['/set/cart/3', '/set/color/red'])
          (Browser(browser.server)
                ..cookies.addAll(browser.cookies)
                ..csrf = browser.csrf)
              .post(path),
      ]);
      expect(await who(browser), {'id': '7', 'cart': '3', 'color': 'red'});
    });

    test('every session of a user can be ended at once', () async {
      final server = await start();
      final phone = Browser(server);
      final laptop = Browser(server);
      final other = Browser(server);
      await phone.post('/login/7');
      await laptop.post('/login/7');
      await other.post('/login/8');
      await store.deleteForPrincipal('7');
      expect((await who(phone))['id'], isNull);
      expect((await who(laptop))['id'], isNull);
      expect((await who(other))['id'], '8');
    });

    test('loadPrincipal applies changes at once', () async {
      var roles = {'admin'};
      var active = true;
      final browser = Browser(
        await start(
          manager: SessionManager(
            store: store,
            loadPrincipal: (id) => active ? Principal(id, roles: roles) : null,
          ),
          more: (lahg) => lahg.get(
            '/admin',
            handler: (_, _) => const JsonResult(1),
            middleware: [authorize(Access.role('admin'))],
          ),
        ),
      );
      await browser.post('/login/7');
      expect((await browser.get('/admin')).status, 200);
      roles = {};
      expect((await browser.get('/admin')).status, 403);
      active = false;
      expect((await browser.get('/admin')).status, 401);
      active = true;
      expect(
        (await browser.get('/admin')).status,
        401,
        reason: 'the session is gone',
      );
    });

    test('ended sessions are removed from the store', () async {
      await store.create(
        'old',
        SessionRecord(createdAt: now, lastSeenAt: now, expiresAt: now),
      );
      final browser = Browser(await start());
      await browser.post('/set/cart/1');
      await Future<void>.delayed(const Duration(milliseconds: 50));
      expect(await store.read('old'), isNull);
    });

    group('CSRF', () {
      late Browser browser;
      setUp(() async {
        browser = Browser(await start());
        await browser.post('/login/7');
      });

      Future<(int, String?)> attempt({
        String path = '/private/x',
        bool withToken = true,
        Map<String, String> headers = const {},
        Object? body = const <String, Object?>{},
      }) async {
        final reply = await browser.send(
          'POST',
          path,
          body: body,
          withToken: withToken,
          headers: {'accept': 'application/json', ...headers},
        );
        return (reply.status, reply.status == 200 ? null : _code(reply));
      }

      test('a valid token passes', () async {
        expect(await attempt(), (200, null));
      });

      test('a missing token is refused', () async {
        expect(await attempt(withToken: false), (403, 'csrf_missing'));
      });

      test('wrong, altered and foreign tokens are refused', () async {
        final good = browser.csrf!;
        // Inside the mask: `<expiry>.<mac>`.
        final masked = base64Url.decode(good.substring(1));
        final half = masked.length ~/ 2;
        final [expiry, mac] = String.fromCharCodes([
          for (var i = 0; i < half; i++) masked[i] ^ masked[half + i],
        ]).split('.');
        final stranger = Browser(browser.server);
        await stranger.post('/login/7');
        for (final token in [
          'x',
          '.',
          '',
          '$expiry.',
          '.$mac',
          '${expiry}0.$mac',
          'zzzzzzzzz.$mac',
          '$good$good',
          '~',
          '~!',
          good.substring(1),
          good.substring(0, good.length - 4),
          '~${base64Url.encode([...masked]..[half + 3] ^= 1)}',
          stranger.csrf!,
        ]) {
          expect(await attempt(headers: {csrfHeader: token}), (
            403,
            'csrf_invalid',
          ), reason: token);
        }
      });

      test('a token looks different each time and stays valid', () async {
        final first = browser.csrf!;
        await browser.get('/form');
        final page = (await browser.get('/form')).body;
        final again = (await browser.get('/form')).body;
        String tokenIn(String html) =>
            RegExp('name="_csrf" value="([^"]+)"').firstMatch(html)![1]!;
        expect({first, tokenIn(page), tokenIn(again)}, hasLength(3));
        for (final token in [first, tokenIn(page), tokenIn(again)]) {
          expect(await attempt(headers: {csrfHeader: token}), (200, null));
        }
      });

      test('an expired token is refused and replaced', () async {
        now = now.add(const Duration(hours: 2));
        expect(await attempt(), (403, 'csrf_expired'));
        // The answer carried a new one.
        expect(await attempt(), (200, null));
      });

      test('signing in or out invalidates the token', () async {
        final old = browser.csrf!;
        await browser.post('/login/7');
        expect(await attempt(headers: {csrfHeader: old}), (
          403,
          'csrf_invalid',
        ));
        expect(await attempt(), (200, null));
      });

      test('requests from elsewhere are refused even with a token', () async {
        for (final headers in [
          {'sec-fetch-site': 'cross-site'},
          {'sec-fetch-site': 'same-site'},
          {'sec-fetch-site': 'cross-site', 'origin': 'https://evil.example'},
        ]) {
          expect(await attempt(headers: headers), (
            403,
            'csrf_origin',
          ), reason: '$headers');
        }
        expect(
          await attempt(
            headers: {
              'sec-fetch-site': 'cross-site',
              'origin': 'https://admin.example.com',
            },
          ),
          (200, null),
        );
      });

      test('older browsers are judged by Origin', () async {
        Future<int> from(String origin) async => (await browser.server.send(
          'POST',
          '/login/7',
          headers: {'origin': origin},
        )).status;
        final port = browser.server.port;
        expect(await from('http://127.0.0.1:$port'), 200);
        for (final origin in [
          'null',
          'http://evil.example',
          'http://127.0.0.1:1',
          'http://127.0.0.1:$port.evil.example',
          'https://admin.example.com.evil',
        ]) {
          expect(await from(origin), 403, reason: origin);
        }
      });

      test('another site cannot sign a visitor in', () async {
        final reply = await browser.server.send(
          'POST',
          '/login/7',
          headers: {
            'sec-fetch-site': 'cross-site',
            'accept': 'application/json',
          },
        );
        expect((reply.status, _code(reply)), (403, 'csrf_origin'));
      });

      test('forms carry the token in a field', () async {
        final page = (await browser.get('/form')).body;
        final token = RegExp('name="_csrf" value="([^"]+)"')
            .firstMatch(page)!
            .group(1)!;
        const form = {'content-type': 'application/x-www-form-urlencoded'};
        expect(
          await attempt(
            withToken: false,
            headers: form,
            body: '_csrf=${Uri.encodeQueryComponent(token)}',
          ),
          (200, null),
        );
        expect(await attempt(withToken: false, headers: form, body: 'a=1'), (
          403,
          'csrf_missing',
        ));
      });

      test('server functions are protected too', () async {
        var ran = 0;
        final own = Browser(
          await start(
            more: (lahg) => lahg
              ..serverFunction(
                'hit',
                access: Access.authenticated,
                input: Field.nothing(),
                handler: (_, _) => ++ran,
              ),
          ),
        );
        await own.post('/login/7');
        final refused = await own.send(
          'POST',
          '/_lahg/rpc/hit',
          body: {},
          withToken: false,
        );
        expect((refused.status, _code(refused), ran), (403, 'csrf_missing', 0));
        expect(
          (await own.post('/_lahg/rpc/hit', <String, Object?>{})).status,
          200,
        );
      });

      test(
        'exempt paths work without a token and without the visitor',
        () async {
          final reply = await browser.send(
            'POST',
            '/hooks/x',
            withToken: false,
            headers: {'sec-fetch-site': 'cross-site'},
          );
          expect(reply.status, 200);
          expect(reply.json, {'id': null});
          // Not by a path that merely looks like one.
          for (final path in [
            '/hooks',
            '/hooks/../private/x',
            '/hooks/%2e%2e/private/x',
          ]) {
            final reply = await browser.server.raw(path, method: 'POST');
            expect(reply, isNot(startsWith('HTTP/1.1 200')), reason: path);
          }
        },
      );
    });
  });

  test('stores never see the identifier', () async {
    final db = SqliteDatabase.memory();
    addTearDown(db.close);
    await Migrator(db, [DatabaseSessionStore.migration('1')]).migrate();
    final browser = Browser(
      await serve(
        routes: (lahg) => lahg
          ..useSessions(SessionManager(store: DatabaseSessionStore(db)))
          ..post(
            '/login',
            handler: (r, _) async {
              await r.context.session.signIn(Principal(1));
              return const JsonResult(1);
            },
          ),
      ),
    );
    await browser.post('/login');
    final rows = await db.select('SELECT * FROM lahg_sessions');
    expect('$rows', isNot(contains(browser.cookies.values.single)));
  });

  test('cookies refuse unsafe combinations', () async {
    expect(
      () => SessionManager(
        store: MemorySessionStore(),
        secure: false,
        sameSite: SameSite.none,
      ),
      throwsArgumentError,
    );
    final server = await serve(
      routes: (lahg) => lahg.get(
        '/c',
        handler: (request, _) {
          final context = request.context;
          expect(
            () => context.setCookie(
              'a',
              'b',
              secure: false,
              sameSite: SameSite.none,
            ),
            throwsArgumentError,
          );
          expect(
            () => context.setCookie('__Host-a', 'b', path: '/x'),
            throwsArgumentError,
          );
          expect(
            () => context.setCookie('a', 'b\r\nSet-Cookie: c=d'),
            throwsFormatException,
          );
          context
            ..setCookie('a', '1')
            ..setCookie(
              'a',
              '2',
              domain: 'example.com',
              path: '/x',
              sameSite: SameSite.strict,
            )
            ..deleteCookie('gone');
          return JsonResult([
            context.cookie('one'),
            context.cookie('two'),
            context.cookie('no'),
          ]);
        },
      ),
    );
    final reply = await server.get('/c', {'cookie': 'one=1; two=a=b; bad'});
    expect(reply.json, ['1', 'a=b', null]);
    final cookies = [
      for (final c in reply.headers['set-cookie']!)
        Cookie.fromSetCookieValue(c),
    ];
    expect(
      [for (final c in cookies) (c.name, c.value, c.maxAge)],
      [('a', '2', null), ('gone', '', 0)],
    );
    expect(
      (cookies.first.domain, cookies.first.path, cookies.first.sameSite),
      ('example.com', '/x', SameSite.strict),
    );
  });

  test('pages without useSessions are untouched, and say so', () async {
    final server = await serve(
      files: {'views/x.lah': page('hi')},
      routes: (lahg) => lahg.get(
        '/s',
        handler: (r, _) => JsonResult(r.context.session.exists),
      ),
    );
    expect((await server.get('/x')).body, isNot(contains('csrf')));
    expect((await server.get('/s')).status, 500);
  });

  group('AuthService', () {
    late SqliteDatabase db;
    late AuthService auth;
    setUp(() async {
      db = SqliteDatabase.memory();
      addTearDown(db.close);
      await AuthSchema.create(db);
      auth = AuthService(
        db,
        secret: 'k',
        rolesOf: (user) => user['email'] == 'root@x.io' ? {'admin'} : {},
      );
    });

    test('hashes made by other PBKDF2 implementations are accepted', () async {
      // python: hashlib.pbkdf2_hmac('sha256', b'correct horse', bytes(range(16)), 100000)
      await db.execute(
        'INSERT INTO users (email, password_hash, name, created_at) VALUES (?, ?, ?, ?)',
        [
          'ada@x.io',
          r'pbkdf2$100000$AAECAwQFBgcICQoLDA0ODw==$V/LC8HOXSNUWQZsGKohGZjI8WD6krhZVBKgfe1PGKgk=',
          'Ada',
          1,
        ],
      );
      expect((await auth.login('Ada@x.io ', 'correct horse'))['name'], 'Ada');
      await expectLater(
        auth.login('ada@x.io', 'wrong horse'),
        throwsA(
          isA<ApiException>().having(
            (e) => e.code,
            'code',
            'invalid_credentials',
          ),
        ),
      );
    });

    test('works as an authenticator next to sessions', () async {
      final server = await serve(
        routes: (lahg) => lahg
          ..service('auth', auth.build)
          ..useSessions(SessionManager(store: MemorySessionStore()))
          ..use(authenticate([auth.authenticator]))
          ..api(
            '/api',
            (api) => api.post(
              '/x',
              handler: (r, _) => JsonResult(r.context.principal!.id),
            ),
            middleware: [authorize(Access.role('admin'))],
          ),
      );
      Future<String> token(String email) async {
        final reply = await server.send(
          'POST',
          '/_lahg/rpc/auth.register',
          headers: {'content-type': 'application/json'},
          body: jsonEncode({
            'args': {'email': email, 'password': 'long enough'},
          }),
        );
        return ((reply.json! as Map)['state'] as Map)['token'] as String;
      }

      Future<int> status(Map<String, String> headers) async =>
          (await server.send('POST', '/api/x', headers: headers)).status;
      final root = await token('root@x.io');
      expect(await status({}), 401);
      expect(await status({'authorization': 'Bearer $root'}), 200);
      expect(
        await status({'authorization': 'Bearer ${await token('eve@x.io')}'}),
        403,
      );
      expect(await status({'authorization': 'Bearer nonsense'}), 401);
      expect(
        await status({'cookie': 'token=$root'}),
        401,
        reason: 'a cookie would need CSRF protection',
      );
    });

    test('principalById follows the account', () async {
      final user = await auth.register('root@x.io', 'long enough');
      expect((await auth.principalById('${user['id']}'))!.roles, {'admin'});
      expect(await auth.principalById('999'), isNull);
      expect(await auth.principalById('1 OR 1=1'), isNull);
    });
  });
}
