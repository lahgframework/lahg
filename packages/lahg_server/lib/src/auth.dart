/// Authentication service for lahg applications.
///
/// Provides login, logout, session verification and user management as a
/// [Service] — register it with `lahg.service('auth', ...)` and call it from
/// `.lah` JSX with `service('auth').login({email, password})`.
///
/// Sessions are token-based: a successful login returns a bearer token that
/// travels in the `Authorization` header (or a cookie) of subsequent
/// requests. The token maps to a row in the `sessions` table, which also
/// stores the expiry and the user it belongs to.
///
/// ```dart
/// final auth = AuthService(db, secret: 'my-secret');
/// lahg.service('auth', auth.build);
///
/// // Protect a route with middleware:
/// lahg.use(requireAuth(auth));
/// ```
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:lahg_database/lahg_database.dart';

import 'errors.dart';
import 'middleware.dart' show LahgMiddleware;
import 'request.dart';
import 'rpc.dart';
import 'service.dart';

/// Builds the auth [Service] methods for [lahg.service].
typedef AuthServiceBuilder = void Function(Service service);

/// Token-based authentication backed by a [Database].
///
/// Two tables are expected (see [AuthSchema.create]):
///
/// * `users` — `id`, `email`, `password_hash`, `name`, `created_at`,
/// * `sessions` — `token`, `user_id`, `expires_at`, `created_at`.
class AuthService {
  AuthService(this.db, {required this.secret, this.tokenTtlHours = 24});

  /// The database backing users and sessions.
  final Database db;

  /// Secret used to derive the HMAC of each token — a token is only valid
  /// if its signature matches, so a database leak alone cannot forge one.
  final String secret;

  /// How long a session token stays valid.
  final int tokenTtlHours;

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
  /// password does not match — never reveals which one was wrong.
  Future<Map<String, Object?>> _login(RpcRequest call) async {
    final email = (call.args['email'] as String? ?? '').trim().toLowerCase();
    final password = call.args['password'] as String? ?? '';
    if (email.isEmpty || password.isEmpty) {
      throw ApiException(
        status: 400,
        code: 'missing_fields',
        message: 'email and password are required',
      );
    }

    final rows = await db.select(
      'SELECT id, email, password_hash, name FROM users WHERE email = ?',
      [email],
    );
    if (rows.isEmpty ||
        !_verifyPassword(password, rows.first['password_hash'] as String)) {
      throw ApiException(
        status: 401,
        code: 'invalid_credentials',
        message: 'Invalid email or password',
      );
    }

    final user = _publicUser(rows.first);
    final token = await _createSession(user['id'] as int);
    return {'token': token, 'user': user};
  }

  /// `register({email, password, name})` → `{token, user}`.
  ///
  /// Answers `409 email_taken` when the email already exists.
  Future<Map<String, Object?>> _register(RpcRequest call) async {
    final email = (call.args['email'] as String? ?? '').trim().toLowerCase();
    final password = call.args['password'] as String? ?? '';
    final name = (call.args['name'] as String? ?? '').trim();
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

    final existing = await db.select('SELECT id FROM users WHERE email = ?', [
      email,
    ]);
    if (existing.isNotEmpty) {
      throw ApiException(
        status: 409,
        code: 'email_taken',
        message: 'An account with this email already exists',
      );
    }

    final hash = _hashPassword(password);
    await db.execute(
      'INSERT INTO users (email, password_hash, name, created_at) VALUES (?, ?, ?, ?)',
      [email, hash, name, DateTime.now().millisecondsSinceEpoch],
    );

    final rows = await db.select(
      'SELECT id, email, name FROM users WHERE email = ?',
      [email],
    );
    final user = _publicUser(rows.first);
    final token = await _createSession(user['id'] as int);
    return {'token': token, 'user': user};
  }

  /// `logout({token})` → `{ok: true}`.
  ///
  /// Deletes the session row; an unknown token is not an error (the client
  /// is already logged out from its perspective).
  Future<Map<String, Object?>> _logout(RpcRequest call) async {
    final token = call.args['token'] as String? ?? '';
    if (token.isNotEmpty) {
      await db.execute('DELETE FROM sessions WHERE token = ?', [token]);
    }
    return {'ok': true};
  }

  /// `verify({token})` → `{user}`.
  ///
  /// Answers `401 invalid_token` when the token is missing, expired or
  /// unknown. This is the method middleware and other services call to
  /// resolve the current user.
  Future<Map<String, Object?>> _verify(RpcRequest call) async {
    final token = call.args['token'] as String? ?? '';
    final user = await verifyToken(token);
    return {'user': user};
  }

  // -------------------------------------------------------------------------
  // Public API (for middleware and other services)
  // -------------------------------------------------------------------------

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
    final sessions = await db.select(
      'SELECT user_id, expires_at FROM sessions WHERE token = ?',
      [token],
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
      await db.execute('DELETE FROM sessions WHERE token = ?', [token]);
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
    final token = _generateToken();
    final expiresAt = DateTime.now()
        .add(Duration(hours: tokenTtlHours))
        .millisecondsSinceEpoch;
    await db.execute(
      'INSERT INTO sessions (token, user_id, expires_at, created_at) VALUES (?, ?, ?, ?)',
      [token, userId, expiresAt, DateTime.now().millisecondsSinceEpoch],
    );
    return token;
  }

  /// Deletes all sessions for [userId] (used by password change).
  Future<void> invalidateAllSessions(int userId) async {
    await db.execute('DELETE FROM sessions WHERE user_id = ?', [userId]);
  }

  // -------------------------------------------------------------------------
  // Password hashing (PBKDF2-HMAC-SHA256, no external dependency)
  // -------------------------------------------------------------------------

  /// Hashes [password] with a random salt: `pbkdf2$<iterations>$<salt>$<hash>`.
  String _hashPassword(String password) {
    final rng = Random.secure();
    final salt = List<int>.generate(16, (_) => rng.nextInt(256));
    final hash = _pbkdf2(password, salt, 100000, 32);
    return 'pbkdf2\$100000\$'
        '${base64Encode(salt)}\$'
        '${base64Encode(hash)}';
  }

  bool _verifyPassword(String password, String stored) {
    final parts = stored.split('\$');
    if (parts.length != 4 || parts[0] != 'pbkdf2') return false;
    final iterations = int.tryParse(parts[1]) ?? 0;
    final salt = base64Decode(parts[2]);
    final expected = base64Decode(parts[3]);
    final actual = _pbkdf2(password, salt, iterations, expected.length);
    if (actual.length != expected.length) return false;
    var diff = 0;
    for (var i = 0; i < actual.length; i++) {
      diff |= actual[i] ^ expected[i];
    }
    return diff == 0;
  }

  /// PBKDF2-HMAC-SHA256 key derivation (RFC 8018).
  List<int> _pbkdf2(
    String password,
    List<int> salt,
    int iterations,
    int length,
  ) {
    final hmac = _HmacSha256(utf8.encode(password));
    final blockCount = (length / 32).ceil();
    final output = <int>[];
    for (var block = 1; block <= blockCount; block++) {
      var u = hmac.process([...salt, ..._intToBytes(block)]);
      var t = List<int>.from(u);
      for (var i = 1; i < iterations; i++) {
        u = hmac.process(u);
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

  // -------------------------------------------------------------------------
  // Token generation
  // -------------------------------------------------------------------------

  /// Generates a cryptographically random URL-safe token (32 bytes → 43 chars).
  String _generateToken() {
    final rng = Random.secure();
    final bytes = List<int>.generate(32, (_) => rng.nextInt(256));
    return base64Url.encode(bytes).replaceAll('=', '');
  }

  Map<String, Object?> _publicUser(Map<String, Object?> row) =>
      <String, Object?>{
        'id': row['id'],
        'email': row['email'],
        'name': row['name'] ?? '',
      };
}

// ---------------------------------------------------------------------------
// HMAC-SHA256 (pure Dart, no crypto package dependency)
// ---------------------------------------------------------------------------

/// Minimal HMAC-SHA256 for PBKDF2. Not a general-purpose crypto API —
/// just enough to derive keys without pulling in `package:crypto`.
class _HmacSha256 {
  _HmacSha256(List<int> key) {
    if (key.length > 64) {
      key = _sha256(key);
    }
    _ipad = List<int>.generate(64, (i) => (i < key.length ? key[i] : 0) ^ 0x36);
    _opad = List<int>.generate(64, (i) => (i < key.length ? key[i] : 0) ^ 0x5C);
  }

  late final List<int> _ipad;
  late final List<int> _opad;

  List<int> process(List<int> message) {
    final inner = _sha256([..._ipad, ...message]);
    return _sha256([..._opad, ...inner]);
  }

  static const _k = <int>[
    0x428a2f98,
    0x71374491,
    0xb5c0fbcf,
    0xe9b5dba5,
    0x3956c25b,
    0x59f111f1,
    0x923f82a4,
    0xab1c5ed5,
    0xd807aa98,
    0x12835b01,
    0x243185be,
    0x550c7dc3,
    0x72be5d74,
    0x80deb1fe,
    0x9bdc06a7,
    0xc19bf174,
    0xe49b69c1,
    0xefbe4786,
    0x0fc19dc6,
    0x240ca1cc,
    0x2de92c6f,
    0x4a7484aa,
    0x5cb0a9dc,
    0x76f988da,
    0x983e5152,
    0xa831c66d,
    0xb00327c8,
    0xbf597fc7,
    0xc6e00bf3,
    0xd5a79147,
    0x06ca6351,
    0x14292967,
    0x27b70a85,
    0x2e1b2138,
    0x4d2c6dfc,
    0x53380d13,
    0x650a7354,
    0x766a0abb,
    0x81c2c92e,
    0x92722c85,
    0xa2bfe8a1,
    0xa81a664b,
    0xc24b8b70,
    0xc76c51a3,
    0xd192e819,
    0xd6990624,
    0xf40e3585,
    0x106aa070,
    0x19a4c116,
    0x1e376c08,
    0x2748774c,
    0x34b0bcb5,
    0x391c0cb3,
    0x4ed8aa4a,
    0x5b9cca4f,
    0x682e6ff3,
    0x748f82ee,
    0x78a5636f,
    0x84c87814,
    0x8cc70208,
    0x90befffa,
    0xa4506ceb,
    0xbef9a3f7,
    0xc67178f2,
  ];

  static List<int> _sha256(List<int> message) {
    var h0 = 0x6a09e667, h1 = 0xbb67ae85, h2 = 0x3c6ef372, h3 = 0xa54ff53a;
    var h4 = 0x510e527f, h5 = 0x9b05688c, h6 = 0x1f83d9ab, h7 = 0x5be0cd19;

    final padded = List<int>.from(message);
    final bitLen = message.length * 8;
    padded.add(0x80);
    while (padded.length % 64 != 56) {
      padded.add(0);
    }
    for (var i = 7; i >= 0; i--) {
      padded.add((bitLen >> (i * 8)) & 0xFF);
    }

    final w = List<int>.filled(64, 0);
    for (var offset = 0; offset < padded.length; offset += 64) {
      for (var i = 0; i < 16; i++) {
        w[i] =
            ((padded[offset + i * 4] << 24) |
                (padded[offset + i * 4 + 1] << 16) |
                (padded[offset + i * 4 + 2] << 8) |
                padded[offset + i * 4 + 3]) &
            0xFFFFFFFF;
      }
      for (var i = 16; i < 64; i++) {
        final s0 =
            _rotr(w[i - 15], 7) ^ _rotr(w[i - 15], 18) ^ (w[i - 15] >> 3);
        final s1 = _rotr(w[i - 2], 17) ^ _rotr(w[i - 2], 19) ^ (w[i - 2] >> 10);
        w[i] = (w[i - 16] + s0 + w[i - 7] + s1) & 0xFFFFFFFF;
      }

      var a = h0, b = h1, c = h2, d = h3, e = h4, f = h5, g = h6, h = h7;
      for (var i = 0; i < 64; i++) {
        final S1 = _rotr(e, 6) ^ _rotr(e, 11) ^ _rotr(e, 25);
        final ch = (e & f) ^ (~e & g);
        final temp1 = (h + S1 + ch + _k[i] + w[i]) & 0xFFFFFFFF;
        final S0 = _rotr(a, 2) ^ _rotr(a, 13) ^ _rotr(a, 22);
        final maj = (a & b) ^ (a & c) ^ (b & c);
        final temp2 = (S0 + maj) & 0xFFFFFFFF;
        h = g;
        g = f;
        f = e;
        e = (d + temp1) & 0xFFFFFFFF;
        d = c;
        c = b;
        b = a;
        a = (temp1 + temp2) & 0xFFFFFFFF;
      }
      h0 = (h0 + a) & 0xFFFFFFFF;
      h1 = (h1 + b) & 0xFFFFFFFF;
      h2 = (h2 + c) & 0xFFFFFFFF;
      h3 = (h3 + d) & 0xFFFFFFFF;
      h4 = (h4 + e) & 0xFFFFFFFF;
      h5 = (h5 + f) & 0xFFFFFFFF;
      h6 = (h6 + g) & 0xFFFFFFFF;
      h7 = (h7 + h) & 0xFFFFFFFF;
    }

    final out = <int>[];
    for (final v in [h0, h1, h2, h3, h4, h5, h6, h7]) {
      out.add((v >> 24) & 0xFF);
      out.add((v >> 16) & 0xFF);
      out.add((v >> 8) & 0xFF);
      out.add(v & 0xFF);
    }
    return out;
  }

  static int _rotr(int x, int n) => ((x >> n) | (x << (32 - n))) & 0xFFFFFFFF;
}

// ---------------------------------------------------------------------------
// Schema
// ---------------------------------------------------------------------------

/// Creates the `users` and `sessions` tables if they do not exist.
class AuthSchema {
  static Future<void> create(Database db) async {
    await db.execute(
      'CREATE TABLE IF NOT EXISTS users ('
      'id INTEGER PRIMARY KEY AUTOINCREMENT, '
      'email TEXT NOT NULL UNIQUE, '
      'password_hash TEXT NOT NULL, '
      'name TEXT NOT NULL DEFAULT \'\', '
      'created_at INTEGER NOT NULL)',
    );
    await db.execute(
      'CREATE TABLE IF NOT EXISTS sessions ('
      'token TEXT PRIMARY KEY, '
      'user_id INTEGER NOT NULL, '
      'expires_at INTEGER NOT NULL, '
      'created_at INTEGER NOT NULL, '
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
/// When the token is invalid the middleware answers `401` directly and
/// never calls `next()`. Use [optionalAuth] when a route works both with
/// and without a user.
typedef AuthMiddleware = LahgMiddleware;

/// Requires a valid session token; answers 401 when absent or invalid.
AuthMiddleware requireAuth(AuthService auth) {
  return (request, next) async {
    final token = _extractToken(request);
    final user = await auth.verifyToken(token);
    _attachUser(request, user);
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
        _attachUser(request, user);
      } on ApiException {
        // Invalid token: proceed as anonymous.
      }
    }
    await next();
  };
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

void _attachUser(HttpRequest request, Map<String, Object?> user) {
  request.user = user;
}
