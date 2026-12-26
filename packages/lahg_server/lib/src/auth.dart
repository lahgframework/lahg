/// Authentication service for lahg applications.
///
/// Provides login, logout, session verification and user management as a
/// [Service] — register it with `lahg.service('auth', ...)` and call it from
/// `.lah` JSX with `service('auth').login({email, password})`.
///
/// Sessions are token-based: a successful login returns a bearer token that
/// travels in the `Authorization` header (or a cookie) of subsequent
/// requests. The `sessions` table stores only an HMAC of the token, next to
/// the expiry and the user it belongs to.
///
/// ```dart
/// final auth = AuthService(db, secret: 'my-secret');
/// lahg.service('auth', auth.build);
///
/// // Protect everything except signing in and the login page:
/// lahg.use(requireAuth(auth, public: ['/login']));
/// ```
///
/// Pages in a browser are better served by `lahg.useSessions`, whose cookie
/// scripts cannot read: check the password with [AuthService.login] and call
/// `context.session.signIn`. The bearer token is for other API clients; accept
/// it next to sessions with `authenticate([auth.authenticator])`.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:lahg_database/lahg_database.dart';

import 'access.dart';
import 'context.dart';
import 'errors.dart';
import 'lahg.dart' show clientRuntimeUrl;
import 'middleware.dart' show LahgMiddleware;
import 'request.dart';
import 'rpc.dart';
import 'security.dart' show RateLimiter, matchesPath, randomToken;
import 'service.dart';

/// Builds the auth [Service] methods for [lahg.service].
typedef AuthServiceBuilder = void Function(Service service);

/// Token-based authentication backed by a [Database].
///
/// Two tables are expected (see [AuthSchema.create]):
///
/// * `users` — `id`, `email`, `password_hash`, `name`, `created_at`,
/// * `sessions` — `token` (its HMAC, never the token itself), `user_id`, `expires_at`, `created_at`.
class AuthService {
  AuthService(
    this.db, {
    required this.secret,
    this.tokenTtlHours = 24,
    this.maxLoginAttempts = 10,
    this.loginWindow = const Duration(minutes: 15),
    this.rolesOf,
  }) {
    if (secret.isEmpty) {
      throw ArgumentError.value(secret, 'secret', 'must not be empty');
    }
  }

  /// The database backing users and sessions.
  final Database db;

  /// Key of the HMAC under which tokens are stored, so a leaked database
  /// holds no usable session. Changing it signs every user out.
  final String secret;

  /// How long a session token stays valid.
  final int tokenTtlHours;

  /// Failed logins allowed per email and client address within
  /// [loginWindow]; further ones answer `429 too_many_attempts`.
  final int maxLoginAttempts;

  /// How long failed logins count against [maxLoginAttempts].
  final Duration loginWindow;

  /// Roles of a user (`{id, email, name}`) for [principalOf]; none by default.
  final FutureOr<Iterable<String>> Function(Map<String, Object?> user)? rolesOf;

  /// RPC actions that work without a session — [requireAuth] lets them
  /// through, otherwise nobody could ever sign in.
  final Set<String> _publicActions = <String>{};

  // -------------------------------------------------------------------------
  // Service registration
  // -------------------------------------------------------------------------

  /// Registers every auth method as a [Service] named `auth`:
  ///
  /// ```dart
  /// lahg.service('auth', auth.build);
  /// ```
  ///
  /// Exposed methods:
  ///
  /// * `login({email, password})` → `{token, user}`,
  /// * `logout({token})` → `{ok: true}`,
  /// * `verify({token})` → `{user}` (throws 401 when invalid),
  /// * `register({email, password, name})` → `{token, user}`.
  AuthServiceBuilder get build => (service) {
    _publicActions
      ..add('${service.name}.login')
      ..add('${service.name}.register');
    service
      ..method('login', _login)
      ..method('logout', _logout)
      ..method('verify', _verify)
      ..method('register', _register);
  };

  // -------------------------------------------------------------------------
  // Methods
  // -------------------------------------------------------------------------

  /// `login({email, password})` → `{token, user}`.
  ///
  /// Answers `401 invalid_credentials` when the email is unknown or the
  /// password does not match — never reveals which one was wrong, neither in
  /// the answer nor in how long it takes.
  Future<Map<String, Object?>> _login(RpcRequest call) async {
    final user = await login(
      _textArg(call, 'email'),
      _textArg(call, 'password'),
      address: call.request.connectionInfo?.remoteAddress.address ?? '',
    );
    return {'token': await _createSession(user['id'] as int), 'user': user};
  }

  /// Checks a password and returns the user (`{id, email, name}`), without
  /// creating a token.
  ///
  /// Throws `401 invalid_credentials`, or `429 too_many_attempts` once
  /// [maxLoginAttempts] from the same [address] failed.
  Future<Map<String, Object?>> login(
    String email,
    String password, {
    String address = '',
  }) async {
    email = email.trim().toLowerCase();
    if (email.isEmpty || password.isEmpty) {
      throw ApiException(
        status: 400,
        code: 'missing_fields',
        message: 'email and password are required',
      );
    }

    // Counted before the check, so parallel guesses cannot outrun the limit.
    final attemptKey = '$address $email';
    if (_attempts.hit(attemptKey) != null) {
      throw ApiException(
        status: HttpStatus.tooManyRequests,
        code: 'too_many_attempts',
        message: 'Too many login attempts, try again later',
      );
    }

    final rows = await db.select(
      'SELECT id, email, password_hash, name FROM users WHERE email = ?',
      [email],
    );
    final matches = await _verifyPassword(
      password,
      rows.isEmpty ? _decoyHash : rows.first['password_hash'] as String,
    );
    if (rows.isEmpty || !matches) {
      throw ApiException(
        status: 401,
        code: 'invalid_credentials',
        message: 'Invalid email or password',
      );
    }
    _attempts.reset(attemptKey);
    return _publicUser(rows.first);
  }

  /// `register({email, password, name})` → `{token, user}`.
  ///
  /// Answers `409 email_taken` when the email already exists.
  Future<Map<String, Object?>> _register(RpcRequest call) async {
    final user = await register(
      _textArg(call, 'email'),
      _textArg(call, 'password'),
      name: _textArg(call, 'name'),
    );
    return {'token': await _createSession(user['id'] as int), 'user': user};
  }

  /// Creates an account and returns the user, without creating a token.
  ///
  /// Throws `409 email_taken` when the email already exists.
  Future<Map<String, Object?>> register(
    String email,
    String password, {
    String name = '',
  }) async {
    email = email.trim().toLowerCase();
    name = name.trim();
    if (email.isEmpty || password.isEmpty) {
      throw ApiException(
        status: 400,
        code: 'missing_fields',
        message: 'email and password are required',
      );
    }
    if (password.length < 8) {
      throw ApiException(
        status: 400,
        code: 'weak_password',
        message: 'password must be at least 8 characters',
      );
    }

    if (await _emailTaken(email)) throw _emailTakenError();

    final hash = await _hashPassword(password);
    try {
      await db.execute(
        'INSERT INTO users (email, password_hash, name, created_at) VALUES (?, ?, ?, ?)',
        [email, hash, name, DateTime.now().millisecondsSinceEpoch],
      );
    } catch (_) {
      // Hashing takes a while: the same email may have registered meanwhile
      // and the UNIQUE constraint refused this one.
      if (await _emailTaken(email)) throw _emailTakenError();
      rethrow;
    }

    final rows = await db.select(
      'SELECT id, email, name FROM users WHERE email = ?',
      [email],
    );
    return _publicUser(rows.first);
  }

  Future<bool> _emailTaken(String email) async => (await db.select(
    'SELECT id FROM users WHERE email = ?',
    [email],
  )).isNotEmpty;

  static ApiException _emailTakenError() => ApiException(
    status: 409,
    code: 'email_taken',
    message: 'An account with this email already exists',
  );

  /// The text argument [name] of [call]: `''` when absent, `400` when it is
  /// anything but a string.
  static String _textArg(RpcRequest call, String name) {
    final value = call.args[name];
    if (value == null) return '';
    if (value is String) return value;
    throw ApiException(
      status: 400,
      code: 'invalid_field',
      message: '"$name" must be a string',
    );
  }

  /// Recent login attempts per address and email.
  late final RateLimiter _attempts = RateLimiter(
    max: maxLoginAttempts,
    window: loginWindow,
  );

  /// `logout({token})` → `{ok: true}`.
  ///
  /// Deletes the session row; an unknown token is not an error (the client
  /// is already logged out from its perspective).
  Future<Map<String, Object?>> _logout(RpcRequest call) async {
    final token = _textArg(call, 'token');
    if (token.isNotEmpty) {
      await db.execute('DELETE FROM sessions WHERE token = ?', [
        _storedToken(token),
      ]);
    }
    return {'ok': true};
  }

  /// `verify({token})` → `{user}`.
  ///
  /// Answers `401 invalid_token` when the token is missing, expired or
  /// unknown. This is the method middleware and other services call to
  /// resolve the current user.
  Future<Map<String, Object?>> _verify(RpcRequest call) async {
    final token = _textArg(call, 'token');
    final user = await verifyToken(token);
    return {'user': user};
  }

  // -------------------------------------------------------------------------
  // Public API (for middleware and other services)
  // -------------------------------------------------------------------------

  /// The principal of [user], with the roles [rolesOf] gives.
  Future<Principal> principalOf(Map<String, Object?> user) async => Principal(
    user['id']!,
    roles: await rolesOf?.call(user) ?? const [],
    claims: {'email': user['email'], 'name': user['name']},
  );

  /// The principal with the id [principalId], `null` when the account is gone:
  /// `SessionManager(loadPrincipal: auth.principalById)`.
  Future<Principal?> principalById(String principalId) async {
    final id = int.tryParse(principalId);
    if (id == null) return null;
    final rows = await db.select(
      'SELECT id, email, name FROM users WHERE id = ?',
      [id],
    );
    return rows.isEmpty ? null : principalOf(_publicUser(rows.first));
  }

  /// Accepts this service's token in the `Authorization` header, for
  /// `authenticate`. Cookies are ignored: they would need CSRF protection,
  /// which sessions have.
  Future<Principal?> authenticator(LahgContext context) async {
    final header = context.headers.value(HttpHeaders.authorizationHeader);
    if (header == null || !header.toLowerCase().startsWith('bearer ')) {
      return null;
    }
    final user = await verifyToken(tokenFromHeader(header));
    context.request.user = user;
    return principalOf(user);
  }

  /// Resolves [token] to its user, or throws [ApiException] 401.
  ///
  /// Use this from middleware or from another service's method:
  ///
  /// ```dart
  /// final user = await auth.verifyToken(token);
  /// ```
  Future<Map<String, Object?>> verifyToken(String token) async {
    if (token.isEmpty) {
      throw ApiException(
        status: 401,
        code: 'missing_token',
        message: 'Authentication required',
      );
    }
    final stored = _storedToken(token);
    final sessions = await db.select(
      'SELECT user_id, expires_at FROM sessions WHERE token = ?',
      [stored],
    );
    if (sessions.isEmpty) {
      throw ApiException(
        status: 401,
        code: 'invalid_token',
        message: 'Invalid or expired token',
      );
    }
    final session = sessions.first;
    final expiresAt = session['expires_at'] as int;
    if (expiresAt < DateTime.now().millisecondsSinceEpoch) {
      await db.execute('DELETE FROM sessions WHERE token = ?', [stored]);
      throw ApiException(
        status: 401,
        code: 'expired_token',
        message: 'Session expired',
      );
    }
    final users = await db.select(
      'SELECT id, email, name FROM users WHERE id = ?',
      [session['user_id']],
    );
    if (users.isEmpty) {
      throw ApiException(
        status: 401,
        code: 'invalid_token',
        message: 'Invalid or expired token',
      );
    }
    return _publicUser(users.first);
  }

  /// Extracts the bearer token from an `Authorization` header value.
  /// Returns `''` when absent or malformed.
  static String tokenFromHeader(String? header) {
    if (header == null) return '';
    final value = header.trim();
    if (value.toLowerCase().startsWith('bearer ')) {
      return value.substring(7).trim();
    }
    return value;
  }

  // -------------------------------------------------------------------------
  // Session management
  // -------------------------------------------------------------------------

  /// Creates a new session for [userId] and returns the token.
  Future<String> _createSession(int userId) async {
    final token = randomToken();
    final expiresAt = DateTime.now()
        .add(Duration(hours: tokenTtlHours))
        .millisecondsSinceEpoch;
    await db.execute(
      'INSERT INTO sessions (token, user_id, expires_at, created_at) VALUES (?, ?, ?, ?)',
      [
        _storedToken(token),
        userId,
        expiresAt,
        DateTime.now().millisecondsSinceEpoch,
      ],
    );
    return token;
  }

  /// Deletes all sessions for [userId] (used by password change).
  Future<void> invalidateAllSessions(int userId) async {
    await db.execute('DELETE FROM sessions WHERE user_id = ?', [userId]);
  }

  /// What the `sessions` table holds for [token]: its HMAC under [secret].
  String _storedToken(String token) => base64Url.encode(
    Hmac(sha256, utf8.encode(secret)).convert(utf8.encode(token)).bytes,
  );

  Map<String, Object?> _publicUser(Map<String, Object?> row) =>
      <String, Object?>{
        'id': row['id'],
        'email': row['email'],
        'name': row['name'] ?? '',
      };
}

// ---------------------------------------------------------------------------
// Password hashing (PBKDF2-HMAC-SHA256)
// ---------------------------------------------------------------------------

const int _iterations = 100000;

/// Stands in for the stored hash of an unknown email, so a login costs the
/// same whether or not the account exists. It matches no password that
/// matters: the login is refused regardless of the outcome.
final String _decoyHash =
    'pbkdf2\$$_iterations\$'
    '${base64Encode(List<int>.filled(16, 0))}\$'
    '${base64Encode(List<int>.filled(32, 0))}';

/// Hashes [password] with a random salt: `pbkdf2$<iterations>$<salt>$<hash>`.
Future<String> _hashPassword(String password) async {
  final rng = Random.secure();
  final salt = List<int>.generate(16, (_) => rng.nextInt(256));
  final hash = await _derive(password, salt, _iterations, 32);
  return 'pbkdf2\$$_iterations\$'
      '${base64Encode(salt)}\$'
      '${base64Encode(hash)}';
}

Future<bool> _verifyPassword(String password, String stored) async {
  final parts = stored.split('\$');
  if (parts.length != 4 || parts[0] != 'pbkdf2') return false;
  final iterations = int.tryParse(parts[1]) ?? 0;
  final salt = base64Decode(parts[2]);
  final expected = base64Decode(parts[3]);
  final actual = await _derive(password, salt, iterations, expected.length);
  if (actual.length != expected.length) return false;
  var diff = 0;
  for (var i = 0; i < actual.length; i++) {
    diff |= actual[i] ^ expected[i];
  }
  return diff == 0;
}

/// Derivations allowed to run at once, and to wait for a turn. Each one
/// occupies a CPU core for a noticeable time; without the caps a burst of
/// logins would take every core and queue without end.
const int _maxDerivations = 2;
const int _maxWaiting = 32;

int _derivations = 0;
final Queue<Completer<void>> _waiting = Queue<Completer<void>>();

/// Runs [_pbkdf2] in its own isolate, so requests keep being answered while
/// a password is hashed. Answers `503 busy` when too many are waiting.
Future<List<int>> _derive(
  String password,
  List<int> salt,
  int iterations,
  int length,
) async {
  if (_derivations >= _maxDerivations) {
    if (_waiting.length >= _maxWaiting) {
      throw ApiException(
        status: HttpStatus.serviceUnavailable,
        code: 'busy',
        message: 'Too many sign-ins in progress, try again shortly',
      );
    }
    final turn = Completer<void>();
    _waiting.add(turn);
    await turn.future; // the finishing derivation hands over its slot
  } else {
    _derivations++;
  }
  try {
    return await Isolate.run(() => _pbkdf2(password, salt, iterations, length));
  } finally {
    if (_waiting.isEmpty) {
      _derivations--;
    } else {
      _waiting.removeFirst().complete();
    }
  }
}

/// PBKDF2-HMAC-SHA256 key derivation (RFC 8018).
List<int> _pbkdf2(String password, List<int> salt, int iterations, int length) {
  final hmac = Hmac(sha256, utf8.encode(password));
  final blockCount = (length / 32).ceil();
  final output = <int>[];
  for (var block = 1; block <= blockCount; block++) {
    var u = hmac.convert([...salt, ..._intToBytes(block)]).bytes;
    final t = List<int>.from(u);
    for (var i = 1; i < iterations; i++) {
      u = hmac.convert(u).bytes;
      for (var j = 0; j < t.length; j++) {
        t[j] ^= u[j];
      }
    }
    output.addAll(t);
  }
  return output.sublist(0, length);
}

List<int> _intToBytes(int value) => [
  (value >> 24) & 0xFF,
  (value >> 16) & 0xFF,
  (value >> 8) & 0xFF,
  value & 0xFF,
];

// ---------------------------------------------------------------------------
// Schema
// ---------------------------------------------------------------------------

/// Creates the `users` and `sessions` tables if they do not exist.
class AuthSchema {
  static Future<void> create(Database db) async {
    final id = switch (db.dialect) {
      SqlDialect.sqlite => 'INTEGER PRIMARY KEY AUTOINCREMENT',
      SqlDialect.postgres => 'BIGINT GENERATED ALWAYS AS IDENTITY PRIMARY KEY',
    };
    await db.execute(
      'CREATE TABLE IF NOT EXISTS users ('
      'id $id, '
      'email TEXT NOT NULL UNIQUE, '
      'password_hash TEXT NOT NULL, '
      'name TEXT NOT NULL DEFAULT \'\', '
      'created_at BIGINT NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS sessions ('
      'token TEXT PRIMARY KEY, '
      'user_id BIGINT NOT NULL, '
      'expires_at BIGINT NOT NULL, '
      'created_at BIGINT NOT NULL, '
      'FOREIGN KEY (user_id) REFERENCES users(id))',
    );
    await db.execute(
      'CREATE INDEX IF NOT EXISTS idx_sessions_user ON sessions(user_id)',
    );
  }
}

// ---------------------------------------------------------------------------
// Middleware
// ---------------------------------------------------------------------------

/// Resolves the current user from the `Authorization` header (or `token`
/// cookie) and stores it on the request's `user` field.
///
/// ```dart
/// lahg.use(requireAuth(auth));
///
/// lahg.get('/profile', handler: (request, params) async {
///   final user = request.user;  // set by requireAuth
///   return JsonResult(user);
/// });
/// ```
///
/// The cookie is for applications that set one of that name themselves. A
/// browser sends it with requests other sites cause, too, and nothing here
/// tells those apart: for people in browsers use sessions (`useSessions`),
/// which check it.
///
/// When the token is invalid the middleware answers `401` directly and
/// never calls `next()`. Use [optionalAuth] when a route works both with
/// and without a user.
typedef AuthMiddleware = LahgMiddleware;

/// Requires a valid session token; answers 401 when absent or invalid.
///
/// Three things stay reachable without one, with the user still attached
/// when a valid token is sent: the auth service's own `login` and `register`,
/// the lahg client runtime, and every path in [public] — an exact path
/// (`'/login'`) or everything below one (`'/assets/*'`).
AuthMiddleware requireAuth(
  AuthService auth, {
  Iterable<String> public = const [],
}) {
  final open = List<String>.of(public);
  final optional = optionalAuth(auth);
  return (request, next) async {
    if (await _isPublic(auth, request, open)) return optional(request, next);
    final token = _extractToken(request);
    final user = await auth.verifyToken(token);
    await _attachUser(auth, request, user);
    await next();
  };
}

/// Attaches the user when the token is valid, but lets anonymous requests
/// through untouched.
AuthMiddleware optionalAuth(AuthService auth) {
  return (request, next) async {
    final token = _extractToken(request);
    if (token.isNotEmpty) {
      try {
        final user = await auth.verifyToken(token);
        await _attachUser(auth, request, user);
      } on ApiException {
        // Invalid token: proceed as anonymous.
      }
    }
    await next();
  };
}

/// Whether [request] may pass [requireAuth] without a session. Compares the
/// path routing will use, so an encoded `../` cannot leave a public prefix.
Future<bool> _isPublic(
  AuthService auth,
  HttpRequest request,
  List<String> public,
) async {
  final path = cleanUrlPath(request.uri.path);
  if (path == clientRuntimeUrl) return true;
  if (matchesPath(path, public)) return true;
  if (path.startsWith(rpcPrefix)) {
    return auth._publicActions.contains(path.substring(rpcPrefix.length));
  }
  if (path == rpcDispatcherUrl && request.method == 'POST') {
    try {
      final body = await request.json(); // cached: the dispatcher reuses it
      return auth._publicActions.contains(RpcRegistry.actionOf(body));
    } on ApiException {
      return false;
    }
  }
  return false;
}

String _extractToken(HttpRequest request) {
  try {
    final header = request.headers.value('authorization');
    final cookie = request.headers.value('cookie');
    final fromHeader = AuthService.tokenFromHeader(header);
    if (fromHeader.isNotEmpty) return fromHeader;
    if (cookie != null) {
      for (final part in cookie.split(';')) {
        final kv = part.trim().split('=');
        if (kv.length == 2 && kv[0].trim() == 'token') {
          return Uri.decodeComponent(kv[1].trim());
        }
      }
    }
  } catch (_) {
    // Request shape not recognised — treat as anonymous.
  }
  return '';
}

Future<void> _attachUser(
  AuthService auth,
  HttpRequest request,
  Map<String, Object?> user,
) async {
  request.user = user;
  request.context.principal ??= await auth.principalOf(user);
}
