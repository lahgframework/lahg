/// Browser sessions: a random identifier in a cookie, everything else on the
/// server.
///
/// ```dart
/// lahg.useSessions(SessionManager(store: MemorySessionStore()));
///
/// lahg.serverFunction('login', access: Access.public, input: credentials,
///   handler: (context, input) async {
///     final user = await auth.login(input['email'], input['password']);
///     await context.session.signIn(Principal(user['id']!));
///     return {'name': user['name']};
///   });
/// ```
///
/// * The identifier has 256 random bits; stores only ever see its SHA-256, so
///   a leaked session table opens no session.
/// * Signing in or out replaces the identifier, so one planted before
///   (session fixation) is worthless.
/// * A session ends after [SessionManager.idleTimeout] without a request, and
///   in any case after [SessionManager.lifetime].
/// * State-changing requests are protected against CSRF, see
///   [CsrfProtection].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:crypto/crypto.dart';
import 'package:lahg_core/lahg_core.dart' show LogLevel;
import 'package:lahg_database/lahg_database.dart';

import 'access.dart';
import 'context.dart';
import 'errors.dart';
import 'log.dart';
import 'middleware.dart' show LahgMiddleware;
import 'security.dart';

// ---------------------------------------------------------------------------
// Cookies
// ---------------------------------------------------------------------------

/// Cookies with safe defaults.
extension LahgCookies on LahgContext {
  /// The value of the request cookie [name], or `null`.
  String? cookie(String name) {
    for (final header
        in headers[HttpHeaders.cookieHeader] ?? const <String>[]) {
      for (final pair in header.split(';')) {
        final equals = pair.indexOf('=');
        if (equals > 0 && pair.substring(0, equals).trim() == name) {
          return pair.substring(equals + 1).trim();
        }
      }
    }
    return null;
  }

  /// Sets a cookie on the response, replacing one of the same name set
  /// earlier in this request.
  ///
  /// Unless told otherwise it is invisible to scripts ([httpOnly]), sent over
  /// HTTPS only ([secure]; browsers make an exception for `localhost`), not
  /// sent along by other sites ([sameSite]) and gone when the browser closes
  /// ([maxAge]). The client can read and change its value: never put anything
  /// secret or trusted into it.
  void setCookie(
    String name,
    String value, {
    Duration? maxAge,
    String path = '/',
    String? domain,
    bool httpOnly = true,
    bool secure = true,
    SameSite sameSite = SameSite.lax,
  }) {
    if (sameSite == SameSite.none && !secure) {
      throw ArgumentError('SameSite=None needs a Secure cookie');
    }
    if (name.startsWith('__Host-') &&
        (!secure || domain != null || path != '/')) {
      throw ArgumentError('$name must be Secure, on "/" and without a domain');
    }
    final cookie = Cookie(name, value)
      ..path = path
      ..domain = domain
      ..httpOnly = httpOnly
      ..secure = secure
      ..sameSite = sameSite;
    if (maxAge != null) {
      cookie
        ..maxAge = maxAge.inSeconds
        ..expires = DateTime.now().add(maxAge).toUtc();
    }
    request.response.cookies
      ..removeWhere((other) => other.name == name)
      ..add(cookie);
  }

  /// Makes the browser forget a cookie; [path] and [domain] must be those it
  /// was set with.
  void deleteCookie(
    String name, {
    String path = '/',
    String? domain,
    bool secure = true,
  }) => setCookie(
    name,
    '',
    maxAge: Duration.zero,
    path: path,
    domain: domain,
    secure: secure,
  );
}

// ---------------------------------------------------------------------------
// Stores
// ---------------------------------------------------------------------------

/// What a store keeps for one session.
class SessionRecord {
  const SessionRecord({
    required this.createdAt,
    required this.lastSeenAt,
    required this.expiresAt,
    this.principal,
    this.values = const {},
  });

  final DateTime createdAt;
  final DateTime lastSeenAt;

  /// When the session ends unless it is used before.
  final DateTime expiresAt;

  /// Who is signed in, `null` for an anonymous session.
  final Principal? principal;

  /// Application values, JSON only.
  final Map<String, Object?> values;
}

/// Where sessions live. [key] is always the hash of an identifier.
///
/// Implement it to keep sessions elsewhere (Redis, ...). [update] must be
/// atomic: it is what keeps a request that is still running from reviving a
/// session that was signed out meanwhile.
abstract class SessionStore {
  Future<SessionRecord?> read(String key);

  Future<void> create(String key, SessionRecord record);

  /// Replaces the record by what [change] makes of the current one and
  /// returns it, or returns `null` when there is none any more.
  Future<SessionRecord?> update(
    String key,
    SessionRecord Function(SessionRecord current) change,
  );

  Future<void> delete(String key);

  /// Ends every session of a user: after a password change, or to lock an
  /// account.
  Future<void> deleteForPrincipal(String principalId);

  /// Removes sessions that ended before [now].
  Future<void> deleteExpired(DateTime now);
}

/// Keeps sessions in this process: for development and tests. A restart signs
/// everybody out, and several instances do not share it; use a
/// [DatabaseSessionStore] in production.
class MemorySessionStore implements SessionStore {
  final Map<String, SessionRecord> _records = {};

  /// Sessions currently kept.
  int get length => _records.length;

  @override
  Future<SessionRecord?> read(String key) async => _records[key];

  @override
  Future<void> create(String key, SessionRecord record) async =>
      _records[key] = record;

  @override
  Future<SessionRecord?> update(
    String key,
    SessionRecord Function(SessionRecord current) change,
  ) async {
    final current = _records[key];
    return current == null ? null : _records[key] = change(current);
  }

  @override
  Future<void> delete(String key) async => _records.remove(key);

  @override
  Future<void> deleteForPrincipal(String principalId) async =>
      _records.removeWhere((_, record) => record.principal?.id == principalId);

  @override
  Future<void> deleteExpired(DateTime now) async =>
      _records.removeWhere((_, record) => !record.expiresAt.isAfter(now));
}

/// Keeps sessions in the table `lahg_sessions` of a [Database] (see
/// [migration]), shared by every instance of the application.
class DatabaseSessionStore implements SessionStore {
  DatabaseSessionStore(this.database);

  final Database database;

  /// Creates the table; add it to the application's migrations.
  static Migration migration(String id) => Migration.sql(
    id,
    'CREATE TABLE lahg_sessions ('
    'id TEXT PRIMARY KEY, principal_id TEXT, content TEXT NOT NULL, '
    'created_at BIGINT NOT NULL, last_seen_at BIGINT NOT NULL, '
    'expires_at BIGINT NOT NULL);'
    'CREATE INDEX lahg_sessions_principal ON lahg_sessions (principal_id);'
    'CREATE INDEX lahg_sessions_expiry ON lahg_sessions (expires_at);',
  );

  static const String _columns =
      'principal_id, content, created_at, last_seen_at, expires_at';

  static List<Object?> _toRow(SessionRecord record) => [
    record.principal?.id,
    jsonEncode({
      'principal': record.principal?.toJson(),
      'values': record.values,
    }),
    record.createdAt.millisecondsSinceEpoch,
    record.lastSeenAt.millisecondsSinceEpoch,
    record.expiresAt.millisecondsSinceEpoch,
  ];

  static SessionRecord? _fromRows(List<Map<String, Object?>> rows) {
    if (rows.isEmpty) return null;
    final row = rows.single;
    final content = jsonDecode(row['content']! as String) as Map;
    final principal = content['principal'] as Map?;
    DateTime time(String column) =>
        DateTime.fromMillisecondsSinceEpoch(row[column]! as int);
    return SessionRecord(
      createdAt: time('created_at'),
      lastSeenAt: time('last_seen_at'),
      expiresAt: time('expires_at'),
      principal: principal == null
          ? null
          : Principal.fromJson(principal.cast<String, Object?>()),
      values: (content['values'] as Map).cast<String, Object?>(),
    );
  }

  @override
  Future<SessionRecord?> read(String key) async => _fromRows(
    await database.select('SELECT $_columns FROM lahg_sessions WHERE id = ?', [
      key,
    ]),
  );

  @override
  Future<void> create(String key, SessionRecord record) => database.execute(
    'INSERT INTO lahg_sessions ($_columns, id) VALUES (?, ?, ?, ?, ?, ?)',
    [..._toRow(record), key],
  );

  @override
  Future<SessionRecord?> update(
    String key,
    SessionRecord Function(SessionRecord current) change,
  ) => database.transaction((tx) async {
    // Changes nothing but locks the row, on every database alike.
    final found = await tx.execute(
      'UPDATE lahg_sessions SET id = id WHERE id = ?',
      [key],
    );
    if (found == 0) return null;
    final record = change((await read(key))!);
    await tx.execute(
      'UPDATE lahg_sessions SET principal_id = ?, content = ?, '
      'created_at = ?, last_seen_at = ?, expires_at = ? WHERE id = ?',
      [..._toRow(record), key],
    );
    return record;
  });

  @override
  Future<void> delete(String key) =>
      database.execute('DELETE FROM lahg_sessions WHERE id = ?', [key]);

  @override
  Future<void> deleteForPrincipal(String principalId) => database.execute(
    'DELETE FROM lahg_sessions WHERE principal_id = ?',
    [principalId],
  );

  @override
  Future<void> deleteExpired(DateTime now) => database.execute(
    'DELETE FROM lahg_sessions WHERE expires_at <= ?',
    [now.millisecondsSinceEpoch],
  );
}

// ---------------------------------------------------------------------------
// Session
// ---------------------------------------------------------------------------

/// The session of one request (`context.session`).
///
/// Reading is immediate; every change is stored at once and must be awaited
/// before the response is written, because it may set a cookie. A visitor
/// gets a session, and the cookie, with the first change.
class Session {
  Session._(this._manager, this._context);

  final SessionManager _manager;
  final LahgContext _context;

  /// The identifier in the cookie; a credential, so never exposed.
  String? _id;
  SessionRecord? _record;

  /// Whether there is a stored session, signed in or not.
  bool get exists => _record != null;

  /// The value stored under [name], or `null`.
  Object? operator [](String name) => _record?.values[name];

  /// All values.
  Map<String, Object?> get values =>
      Map.unmodifiable(_record?.values ?? const {});

  /// Stores [value], anything JSON can express, under [name]; `null` removes
  /// it. Other values changed by a parallel request are kept.
  Future<void> set(String name, Object? value) async {
    jsonEncode(value); // refused here rather than by some store
    Map<String, Object?> change(Map<String, Object?> values) => {
      for (final entry in values.entries)
        if (entry.key != name) entry.key: entry.value,
      name: ?value,
    };
    if (_record == null) {
      if (value != null) await _start(values: change(const {}));
      return;
    }
    await _update((record) => _with(record, values: change(record.values)));
  }

  /// Signs [principal] in under a new identifier. Values are kept, unless
  /// somebody else was signed in.
  Future<void> signIn(Principal principal) async {
    final previous = _record?.principal;
    final keep = previous == null || previous.id == principal.id;
    final values = keep ? this.values : const <String, Object?>{};
    await _drop();
    await _start(principal: principal, values: values);
    _context.principal = principal;
  }

  /// Ends the session on the server and removes the cookie.
  Future<void> signOut() async {
    await _drop();
    _manager._clearCookie(_context);
    _context.principal = null;
  }

  /// Continues under a new identifier: call it when a signed-in user gains
  /// privileges, e.g. after confirming the password.
  Future<void> rotate() async {
    final record = _record;
    if (record == null) return;
    // Read again: another request may have ended the session meanwhile.
    final current = await _manager.store.read(_manager._key(_id!));
    if (current == null) _lost();
    await _drop();
    await _start(
      principal: current.principal,
      values: current.values,
      createdAt: record.createdAt,
    );
  }

  /// The CSRF token of this session for forms and scripts, `null` while there
  /// is no session. Pages receive it as the prop `csrfToken`.
  String? get csrfToken {
    final id = _id;
    return id == null || _record == null ? null : _manager.csrf._issue(id);
  }

  Future<void> _start({
    Principal? principal,
    Map<String, Object?> values = const {},
    DateTime? createdAt,
  }) async {
    final now = _manager._now();
    final id = randomToken();
    final created = createdAt ?? now;
    final record = SessionRecord(
      createdAt: created,
      lastSeenAt: now,
      expiresAt: _manager._expiry(created, now),
      principal: principal,
      values: values,
    );
    await _manager.store.create(_manager._key(id), record);
    _id = id;
    _record = record;
    _manager
      .._setCookie(_context, id, record)
      .._sweep(now);
  }

  Future<void> _drop() async {
    final id = _id;
    _id = null;
    _record = null;
    if (id != null) await _manager.store.delete(_manager._key(id));
  }

  Future<void> _update(SessionRecord Function(SessionRecord) change) async {
    _record = await _manager.store.update(_manager._key(_id!), change);
    if (_record == null) _lost();
  }

  /// The session was ended by another request while this one was running.
  Never _lost() {
    _id = null;
    _record = null;
    _context.principal = null;
    throw ApiException.unauthenticated('The session has ended');
  }

  static SessionRecord _with(
    SessionRecord record, {
    Map<String, Object?>? values,
    DateTime? lastSeenAt,
    DateTime? expiresAt,
  }) => SessionRecord(
    createdAt: record.createdAt,
    lastSeenAt: lastSeenAt ?? record.lastSeenAt,
    expiresAt: expiresAt ?? record.expiresAt,
    principal: record.principal,
    values: values ?? record.values,
  );
}

/// Tells the client runtime one signed-in user from another, `null` for
/// nobody: what the browser keeps of a user goes when they sign out. Not
/// exported.
String? sessionUserTag(Session session) => switch (session._record?.principal) {
  null => null,
  final principal => SessionManager._userTag(principal),
};

// ---------------------------------------------------------------------------
// Manager
// ---------------------------------------------------------------------------

/// Settings of the browser sessions, installed with `lahg.useSessions`.
class SessionManager {
  SessionManager({
    required this.store,
    String? cookieName,
    this.secure = true,
    this.sameSite = SameSite.lax,
    this.lifetime = const Duration(days: 7),
    this.idleTimeout = const Duration(hours: 24),
    this.loadPrincipal,
    CsrfProtection? csrf,
    DateTime Function()? clock,
  }) : cookieName = cookieName ?? (secure ? '__Host-lahg' : 'lahg_session'),
       csrf = csrf ?? CsrfProtection(),
       _now = clock ?? DateTime.now {
    if (sameSite == SameSite.none && !secure) {
      throw ArgumentError('SameSite=None needs secure: true');
    }
    this.csrf._now = _now;
  }

  final SessionStore store;

  /// `__Host-lahg` when [secure]: browsers then refuse a cookie of that name
  /// planted by a sibling subdomain.
  final String cookieName;

  /// Whether the cookie travels over HTTPS only. Chromium and Firefox make an
  /// exception for `http://localhost`; Safari does not, and there nobody stays
  /// signed in on it. Turn it off, for development only, to use Safari.
  final bool secure;

  final SameSite sameSite;

  /// Longest life of a session, however active.
  final Duration lifetime;

  /// How long a session lives without a request.
  final Duration idleTimeout;

  /// Looks the signed-in user up again on every request, given the id: the
  /// way to apply changed roles at once. `null` from it ends the session.
  /// Without it the principal stays as it was at sign-in.
  final FutureOr<Principal?> Function(String principalId)? loadPrincipal;

  final CsrfProtection csrf;

  final DateTime Function() _now;
  DateTime? _sweptAt;

  String _key(String id) => sha256.convert(utf8.encode(id)).toString();

  DateTime _expiry(DateTime created, DateTime now) {
    final end = created.add(lifetime);
    final idle = now.add(idleTimeout);
    return idle.isBefore(end) ? idle : end;
  }

  void _setCookie(LahgContext context, String id, SessionRecord record) {
    context.setCookie(
      cookieName,
      id,
      maxAge: record.createdAt.add(lifetime).difference(_now()),
      secure: secure,
      sameSite: sameSite,
    );
    _markPrivate(context);
    // The page still holds the token of the previous identifier.
    context.request.response.headers.set(csrfHeader, csrf._issue(id));
    if (record.principal case final principal?) {
      _tellUser(context, _userTag(principal));
    }
  }

  void _clearCookie(LahgContext context) {
    context.deleteCookie(cookieName, secure: secure);
    _tellUser(context, '-');
  }

  /// The page that is open deletes what the browser keeps of somebody else.
  static void _tellUser(LahgContext context, String user) =>
      context.request.response.headers.set(_userHeader, user);

  /// Response header saying who is signed in now, `-` for nobody.
  static const String _userHeader = 'X-Lahg-User';

  /// Tells one user from another without showing the id.
  static String _userTag(Principal principal) => base64Url
      .encode(sha256.convert(utf8.encode('lahg:${principal.id}')).bytes)
      .substring(0, 16);

  /// Keeps shared caches from storing what belongs to one visitor.
  static void _markPrivate(LahgContext context) => context
      .request
      .response
      .headers
      .set(HttpHeaders.cacheControlHeader, 'private, no-cache');

  /// Removes ended sessions now and then, without holding up a request.
  void _sweep(DateTime now) {
    final last = _sweptAt;
    if (last != null && now.difference(last) < const Duration(minutes: 10)) {
      return;
    }
    _sweptAt = now;
    final log = ServerLog.current;
    unawaited(
      // In the root zone: a transaction of the caller must not adopt it.
      Zone.root.run(() => store.deleteExpired(now)).catchError((Object error) {
        log.add(
          LogLevel.error,
          'Lahg: removing ended sessions failed: $error',
          error: error,
        );
      }),
    );
  }

  /// Loads the session, checks CSRF and sets the principal, in this order.
  LahgMiddleware get middleware => (request, next) async {
    final context = request.context;
    final session = Session._(this, context);
    context.attachSession(session);
    if (csrf._applies(context)) {
      final id = context.cookie(cookieName);
      if (id != null && id.isNotEmpty) await _load(session, id);
      if (!_safeMethod(context)) await csrf._check(context, session._id);
    }
    final principal = session._record?.principal;
    if (principal != null) context.principal = principal;
    await next();
  };

  static bool _safeMethod(LahgContext context) =>
      _safe.contains(context.request.method) && _safe.contains(context.method);

  static const Set<String> _safe = {'GET', 'HEAD', 'OPTIONS'};

  Future<void> _load(Session session, String id) async {
    final now = _now();
    final key = _key(id);
    var record = await store.read(key);
    if (record == null) return;
    if (!record.expiresAt.isAfter(now)) return store.delete(key);

    final signedIn = record.principal;
    if (signedIn != null && loadPrincipal != null) {
      final current = await loadPrincipal!(signedIn.id);
      if (current == null) return store.delete(key);
      record = SessionRecord(
        createdAt: record.createdAt,
        lastSeenAt: record.lastSeenAt,
        expiresAt: record.expiresAt,
        principal: current,
        values: record.values,
      );
    }
    // Not on every request: one write per twentieth of the idle time is
    // plenty.
    if (now.difference(record.lastSeenAt) > idleTimeout * 0.05) {
      final touched = await store.update(
        key,
        (current) => Session._with(
          current,
          lastSeenAt: now,
          expiresAt: _expiry(current.createdAt, now),
        ),
      );
      if (touched == null) return;
    }
    session
      .._id = id
      .._record = record;
    _markPrivate(session._context);
  }
}

// ---------------------------------------------------------------------------
// CSRF
// ---------------------------------------------------------------------------

/// Request (and response) header carrying the CSRF token.
const String csrfHeader = 'X-Lahg-CSRF';

/// Protection against other sites making a visitor's browser send
/// state-changing requests with the visitor's cookie.
///
/// Every request that is not `GET`, `HEAD` or `OPTIONS` must
///
/// 1. come from this site: browsers say so in `Sec-Fetch-Site` and `Origin`.
///    Requests carrying neither do not come from a current browser;
/// 2. when it belongs to a session, prove knowledge of that session's token,
///    in the header [csrfHeader] or the form field [csrfField].
///
/// The lahg client runtime sends the token by itself, for RPC and
/// `data-lahg-*` actions alike. Plain forms include it:
///
/// ```jsx
/// <input type="hidden" name="_csrf" value={csrfToken} />
/// ```
///
/// Failures answer `403` with the code `csrf_origin`, `csrf_missing`,
/// `csrf_invalid` or `csrf_expired`. A token belongs to one session
/// identifier, so signing in or out invalidates it.
class CsrfProtection {
  CsrfProtection({
    Iterable<String> trustedOrigins = const [],
    Iterable<String> exempt = const [],
    this.tokenLifetime = const Duration(hours: 12),
  }) : trustedOrigins = Set.unmodifiable(trustedOrigins),
       exempt = List.unmodifiable(exempt);

  /// Other origins allowed to send such requests: `https://admin.example.com`.
  final Set<String> trustedOrigins;

  /// Paths without protection: an exact one, or everything below `/hooks/*`.
  /// Meant for endpoints that authenticate each request by other means, such
  /// as the signature of a webhook. The visitor's session is not loaded there,
  /// so such a path can never act with somebody's authority.
  final List<String> exempt;

  final Duration tokenLifetime;

  DateTime Function() _now = DateTime.now;

  bool _applies(LahgContext context) => !matchesPath(context.path, exempt);

  /// `<expiry>.<HMAC-SHA256 of it under the session identifier>`: 256 bits
  /// only this browser's cookie holds, so nothing has to be stored.
  ///
  /// It is masked with random bytes, different each time. The size of a
  /// compressed page tells whether something in it repeats, so a page that
  /// shows text of the request next to an unchanging token would give the
  /// token away to someone who can watch the traffic and vary that text.
  String _issue(String id) => _mask(
    _sign(
      id,
      _now().add(tokenLifetime).millisecondsSinceEpoch.toRadixString(36),
    ),
  );

  static final Random _random = Random.secure();

  static String _mask(String token) {
    final bytes = ascii.encode(token);
    final mask = [for (final _ in bytes) _random.nextInt(256)];
    return '~${base64Url.encode([...mask, for (final (i, byte) in bytes.indexed) byte ^ mask[i]])}';
  }

  /// The token inside [text]; [text] itself when it is not a masked one.
  static String _unmask(String text) {
    if (!text.startsWith('~') || text.length > 512) return text;
    final List<int> bytes;
    try {
      bytes = base64Url.decode(text.substring(1));
    } on FormatException {
      return text;
    }
    final half = bytes.length ~/ 2;
    return String.fromCharCodes([
      for (var i = 0; i < half; i++) bytes[i] ^ bytes[half + i],
    ]);
  }

  static String _sign(String id, String expiry) {
    final mac = Hmac(sha256, utf8.encode(id));
    final digest = mac.convert(utf8.encode('lahg-csrf:$expiry'));
    return '$expiry.${base64Url.encode(digest.bytes)}';
  }

  Future<void> _check(LahgContext context, String? sessionId) async {
    if (!_fromThisSite(context)) {
      throw _refused('csrf_origin', 'Request from another site refused');
    }
    if (sessionId == null) return;

    final sent = await _tokenOf(context);
    if (sent == null) {
      throw _refused('csrf_missing', 'The CSRF token is missing');
    }
    final token = _unmask(sent);
    final expiry = token.split('.').first;
    if (!_equal(token, _sign(sessionId, expiry))) {
      throw _refused('csrf_invalid', 'The CSRF token is not valid');
    }
    final until = int.tryParse(expiry, radix: 36) ?? 0;
    if (until <= _now().millisecondsSinceEpoch) {
      // Genuine but old, a page left open: hand out a new one, which only
      // this site can read, so the runtime can repeat the request.
      throw _refused(
        'csrf_expired',
        'The CSRF token has expired',
        headers: {csrfHeader: _issue(sessionId)},
      );
    }
  }

  bool _fromThisSite(LahgContext context) {
    final origin = context.headers.value('origin');
    if (origin != null && trustedOrigins.contains(origin)) return true;
    final site = context.headers.value('sec-fetch-site');
    if (site != null) return site == 'same-origin' || site == 'none';
    if (origin == null) return true;
    // The scheme is unknown behind a TLS-terminating proxy; the host, which
    // another site cannot choose, decides.
    final uri = Uri.tryParse(origin);
    return uri != null &&
        uri.hasAuthority &&
        uri.authority == context.headers.value(HttpHeaders.hostHeader);
  }

  static Future<String?> _tokenOf(LahgContext context) async {
    final header = context.headers.value(csrfHeader);
    if (header != null) return header;
    if (context.contentType?.mimeType != 'application/x-www-form-urlencoded') {
      return null;
    }
    return (await context.form())[csrfField];
  }

  static ApiException _refused(
    String code,
    String message, {
    Map<String, String> headers = const {},
  }) => ApiException(
    status: HttpStatus.forbidden,
    code: code,
    message: message,
    headers: headers,
  );

  /// Compares without revealing through timing where the texts differ.
  static bool _equal(String a, String b) {
    if (a.length != b.length) return false;
    var difference = 0;
    for (var i = 0; i < a.length; i++) {
      difference |= a.codeUnitAt(i) ^ b.codeUnitAt(i);
    }
    return difference == 0;
  }
}
