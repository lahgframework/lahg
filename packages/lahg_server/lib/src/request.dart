/// Reading a request body: one read, shared by every helper.
///
/// `HttpRequest` is a single-use stream — once a handler has read it, nothing
/// downstream can read it again. These helpers buffer the body once, cache it
/// on the request, and hand the same text to every later call:
///
/// ```dart
/// lahg.post('/api/todos', handler: (request, params) async {
///   final body = await request.json();       // 400 on malformed JSON
///   ...
/// });
///
/// lahg.post('/masuk', handler: (request, params) async {
///   final fields = await request.form();     // urlencoded fields
///   ...
/// });
/// ```
///
/// Every helper caps the body at the server's `maxBodyBytes`
/// ([defaultMaxBodyBytes] unless configured; override per call with
/// `maxBytes`); a larger body answers `413 Payload Too Large` instead of being
/// buffered without limit.
///
/// **Body ownership.** The body belongs to whoever reads it first, in one of
/// two modes: *buffered* (`bytes`, `text`, `form`, `json`, `body`), which any
/// number of callers may repeat, or *streamed* (`readStream`), which consumes
/// it once — buffering afterwards throws a [StateError].
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:lahg_compiler/lahg_compiler.dart' show LahgRuntime;

import 'errors.dart';

/// [urlPath] exactly as routing sees it: percent-decoded once, `\` read as
/// `/`, dot segments resolved (`/a/../b` → `/b`).
///
/// Anything that decides by path before routing (auth exemptions, say) must
/// compare this form — comparing the raw path would let an encoded `../`
/// mean one thing to the check and another to the router.
String cleanUrlPath(String urlPath) {
  var path = urlPath;
  try {
    path = Uri.decodeComponent(urlPath);
  } catch (_) {
    // Already decoded (or malformed): keep as-is.
  }
  path = path.replaceAll('\\', '/');
  if (path.isEmpty) return '/';
  if (!path.startsWith('/')) path = '/$path';
  return LahgRuntime.normalizePath(path);
}

/// Default cap on a buffered request body: 1 MiB.
///
/// Generous for forms and typical JSON payloads, small enough that a hostile
/// client cannot make the server buffer without bound. Raise it per call —
/// `request.text(maxBytes: 8 * 1024 * 1024)` — when a route genuinely needs
/// more.
const int defaultMaxBodyBytes = 1024 * 1024;

/// Marks a body handed out by `readStream`: nobody else may read it.
const Object _streamed = Object();

/// Body cache, effective-method slot and authenticated user, all keyed by
/// the request itself.
///
/// `Expando` attaches state to an object without touching its interface —
/// and all slots live as long as the request does, never longer.
final Expando<Object> _bodies = Expando<Object>('lahg.body');
final Expando<int> _bodyLimits = Expando<int>('lahg.maxBodyBytes');
final Expando<Duration> _bodyTimeouts = Expando<Duration>('lahg.bodyTimeout');
final Expando<String> _aliases = Expando<String>('lahg.alias');
final Expando<String> _effectiveMethods = Expando<String>(
  'lahg.effectiveMethod',
);
final Expando<Map<String, Object?>> _users = Expando<Map<String, Object?>>(
  'lahg.user',
);

/// Convenience reading of an [HttpRequest]: a cached body, typed parsing and
/// the method routing should honour.
extension LahgRequest on HttpRequest {
  /// The method routing matches against: [method] itself, or the value a
  /// form's `_method` field asked for when `methodOverride` is enabled.
  ///
  /// HTML forms can only send `GET` and `POST`, so a form that must delete
  /// posts `_method=delete`; with `methodOverride: true` the server reads it
  /// before routing and this returns `DELETE` — while `method` still honestly
  /// reports what arrived on the wire.
  String get effectiveMethod => _effectiveMethods[this] ?? method;

  /// Overrides [effectiveMethod] — what middleware or a proxy uses to rewrite
  /// a request before routing (`request.effectiveMethod = 'PUT'`).
  set effectiveMethod(String value) => _effectiveMethods[this] = value;

  /// Whether the lahg client runtime sent this request (its `X-Lahg: 1`
  /// header), as opposed to a plain browser navigation or an outside API
  /// client.
  ///
  /// Useful when one route serves both: the runtime wants a fragment to swap
  /// in, a plain request wants a redirect.
  bool get isRuntimeRequest => headers.value('X-Lahg') != null;

  /// The authenticated user attached by `requireAuth`/`optionalAuth`
  /// middleware, or `null` when no auth middleware ran.
  ///
  /// ```dart
  /// lahg.use(requireAuth(auth));
  /// lahg.get('/profile', handler: (request, params) async {
  ///   final user = request.user;  // {id, email, name}
  ///   return JsonResult(user);
  /// });
  /// ```
  Map<String, Object?>? get user => _users[this];

  /// Overrides [user] — set by auth middleware before routing.
  set user(Map<String, Object?>? value) {
    if (value == null) {
      _users[this] = null;
    } else {
      _users[this] = value;
    }
  }

  /// The request path as routing sees it (see [cleanUrlPath]).
  ///
  /// A file asked for by its hashed address of a production build goes by the
  /// path it has in the source, so a rule about that path covers both.
  ///
  /// Throws `400 invalid_path` for a path that is not valid percent-encoded
  /// UTF-8 or that contains control characters.
  String get normalizedPath {
    if (_aliases[this] case final original?) return original;
    final raw = uri.path;
    try {
      if (!Uri.decodeComponent(raw).codeUnits.any(_isControl)) {
        return cleanUrlPath(raw);
      }
    } on ArgumentError {
      // Malformed escape: refused below.
    } on FormatException {
      // Not UTF-8: refused below.
    }
    throw ApiException(
      code: 'invalid_path',
      message: 'request path is not valid',
    );
  }

  /// The query string as a map; the last value wins for a repeated key.
  ///
  /// Unlike `uri.queryParameters` a malformed query is the client's error:
  /// `400 invalid_query`, not a 500.
  Map<String, String> get query => _decodeQuery(() => uri.queryParameters);

  /// Every value of every query key, in order (`?tag=a&tag=b`).
  Map<String, List<String>> get queryAll =>
      _decodeQuery(() => uri.queryParametersAll);

  /// The path this request is really for, `null` when its URL says it.
  String? get aliasOf => _aliases[this];
  set aliasOf(String? path) => _aliases[this] = path;

  static T _decodeQuery<T>(T Function() read) {
    try {
      return read();
    } on FormatException {
      throw ApiException(
        code: 'invalid_query',
        message: 'query string is not valid',
      );
    }
  }

  /// Limit applied when a body helper is given no `maxBytes`: the server's
  /// `maxBodyBytes`, else [defaultMaxBodyBytes].
  int get maxBodyBytes => _bodyLimits[this] ?? defaultMaxBodyBytes;

  /// Changes [maxBodyBytes] for this request — what a route middleware does
  /// to allow larger uploads on one route.
  set maxBodyBytes(int value) {
    RangeError.checkNotNegative(value, 'maxBodyBytes');
    _bodyLimits[this] = value;
  }

  /// How long the body may pause before reading it fails with
  /// `408 request_timeout`; zero waits forever.
  Duration get bodyTimeout => _bodyTimeouts[this] ?? Duration.zero;

  /// Changes [bodyTimeout] for this request, before its body is read.
  set bodyTimeout(Duration value) => _bodyTimeouts[this] = value;

  /// The raw body, read once and shared with every other buffered helper.
  ///
  /// Throws [ApiException] `413 payload_too_large` when the body exceeds
  /// [maxBytes] — on a shared buffer the *first* read's limit decides how
  /// much was buffered, and every later call re-checks its own limit against
  /// what is there.
  Future<Uint8List> bytes({int? maxBytes}) async {
    final limit = maxBytes ?? maxBodyBytes;
    final body = await _bodyOf(limit);
    if (body.length > limit) throw _tooLarge(limit);
    return body;
  }

  /// The raw body as text (see [bytes]), decoded with the charset the client
  /// declared, UTF-8 by default.
  ///
  /// Throws `415 unsupported_charset` for a charset Dart cannot decode.
  Future<String> text({int? maxBytes}) async {
    final body = await bytes(maxBytes: maxBytes);
    final charset = headers.contentType?.charset;
    final encoding = charset == null ? utf8 : Encoding.getByName(charset);
    if (encoding == null) {
      throw ApiException(
        status: HttpStatus.unsupportedMediaType,
        code: 'unsupported_charset',
        message: 'charset is not supported',
      );
    }
    // Lenient on purpose: a stray byte becomes a replacement character.
    return encoding is Utf8Codec
        ? utf8.decode(body, allowMalformed: true)
        : encoding == ascii
        ? ascii.decode(body, allowInvalid: true)
        : encoding.decode(body);
  }

  /// The body as a stream, for uploads too large to buffer. It fails with
  /// `413 payload_too_large` as soon as more than [maxBytes] arrived.
  ///
  /// Takes ownership: afterwards the buffered helpers throw a [StateError].
  /// A body that was already buffered is replayed from memory instead.
  Stream<List<int>> readStream({int? maxBytes}) {
    final limit = maxBytes ?? maxBodyBytes;
    final cached = _bodies[this];
    if (cached is Future<Uint8List>) {
      return Stream.fromFuture(bytes(maxBytes: limit));
    }
    if (cached != null) throw _alreadyStreamed();
    if (contentLength > limit) throw _tooLarge(limit);
    _bodies[this] = _streamed;
    return _limited(this, limit);
  }

  /// The body decoded by its `Content-Type`:
  ///
  /// | Type | Value |
  /// | --- | --- |
  /// | `application/json`, `*/*+json` | the decoded JSON |
  /// | `application/x-www-form-urlencoded` | `Map<String, String>` |
  /// | `text/*` | `String` |
  /// | `application/octet-stream` or none | `Uint8List` |
  ///
  /// An empty body is `null` whatever its type; any other type answers
  /// `415 unsupported_media_type`.
  Future<Object?> body({int? maxBytes}) async {
    final type = headers.contentType;
    final mime = type?.mimeType ?? 'application/octet-stream';
    final Future<Object?> Function() decode;
    if (mime == 'application/json' || mime.endsWith('+json')) {
      decode = () => json(maxBytes: maxBytes);
    } else if (mime == 'application/x-www-form-urlencoded') {
      decode = () => form(maxBytes: maxBytes);
    } else if (type?.primaryType == 'text') {
      decode = () => text(maxBytes: maxBytes);
    } else if (mime == 'application/octet-stream') {
      decode = () => bytes(maxBytes: maxBytes);
    } else {
      if (contentLength == 0) return null;
      throw ApiException(
        status: HttpStatus.unsupportedMediaType,
        code: 'unsupported_media_type',
        message: 'request body type is not supported',
      );
    }
    if ((await bytes(maxBytes: maxBytes)).isEmpty) return null;
    return decode();
  }

  /// The body parsed as an `application/x-www-form-urlencoded` form — the
  /// shape HTML forms and the lahg runtime send.
  ///
  /// Throws `415 unsupported_media_type` for a body that is clearly not a
  /// form (JSON, multipart) so the mistake surfaces here rather than as an
  /// empty field map, and `400 invalid_form` for broken percent-escapes.
  Future<Map<String, String>> form({int? maxBytes}) async {
    final type = headers.contentType?.mimeType;
    if (type == 'application/json') {
      throw ApiException(
        status: HttpStatus.unsupportedMediaType,
        code: 'unsupported_media_type',
        message: 'body is JSON — call request.json() instead of form()',
      );
    }
    if (type == 'multipart/form-data') {
      throw ApiException(
        status: HttpStatus.unsupportedMediaType,
        code: 'unsupported_media_type',
        message: 'multipart/form-data is not supported',
      );
    }
    final body = await text(maxBytes: maxBytes);
    try {
      return Uri.splitQueryString(body);
    } on ArgumentError {
      throw _invalidForm();
    } on FormatException {
      throw _invalidForm();
    }
  }

  /// The body decoded as JSON: any parsed value, or `null` for an empty
  /// body.
  ///
  /// Throws `400 invalid_json` when the body is present but malformed, so a
  /// broken client payload never reaches a handler as a surprise.
  Future<Object?> json({int? maxBytes}) async {
    final body = (await text(maxBytes: maxBytes)).trim();
    if (body.isEmpty) return null;
    try {
      return jsonDecode(body);
    } on FormatException {
      throw ApiException(
        status: HttpStatus.badRequest,
        code: 'invalid_json',
        message: 'body is not valid JSON',
      );
    }
  }

  /// The shared buffer of this request, read on first use.
  ///
  /// A body whose *declared* length already exceeds [maxBytes] is rejected
  /// without touching the stream — nothing is consumed, so a later read with
  /// a larger limit can still succeed.
  Future<Uint8List> _bodyOf(int maxBytes) async {
    final cached = _bodies[this];
    if (cached is Future<Uint8List>) return cached;
    if (cached != null) throw _alreadyStreamed();
    if (contentLength > maxBytes) throw _tooLarge(maxBytes);
    final reading = _readBody(this, maxBytes);
    _bodies[this] = reading;
    return reading;
  }
}

/// How far past the limit a body may grow before reading is abandoned
/// outright — the safety valve against a client that never stops sending.
///
/// Within this slack the stream is drained to its end (so the response can
/// still go out), beyond it the connection is simply dropped: a body this far
/// over the limit is hostile, not mistaken.
const int _drainSlack = 8 * 1024 * 1024;

/// Reads [request] once, buffering at most [maxBytes]. The result — success
/// or failure — is what the cache holds, because a stream already spent
/// cannot be re-read.
Future<Uint8List> _readBody(HttpRequest request, int maxBytes) async {
  final builder = BytesBuilder(copy: false);
  await for (final chunk in _limited(request, maxBytes)) {
    builder.add(chunk);
  }
  return builder.takeBytes();
}

/// [request]'s chunks up to [maxBytes] in total, then a `413` error.
///
/// An over-long body is drained rather than abandoned: dart:io cannot send a
/// response while the request stream is left half-read, so stopping early
/// would cost the client its `413`.
Stream<List<int>> _limited(HttpRequest request, int maxBytes) async* {
  var total = 0;
  final patience = request.bodyTimeout;
  final body = patience == Duration.zero
      ? request
      : request.timeout(
          patience,
          onTimeout: (sink) => sink
            ..addError(
              ApiException(
                status: HttpStatus.requestTimeout,
                code: 'request_timeout',
                message: 'the request body did not arrive in time',
              ),
            )
            ..close(),
        );
  try {
    await for (final chunk in body) {
      total += chunk.length;
      if (total > maxBytes + _drainSlack) break; // hostile: stop reading
      if (total <= maxBytes) yield chunk;
    }
  } on HttpException {
    // The client left, or sent something that is no HTTP. That is its doing,
    // not an error of the application, and nobody is left to read an answer.
    throw ApiException(
      code: 'incomplete_body',
      message: 'the request body ended early',
    );
  }
  if (total > maxBytes) throw _tooLarge(maxBytes);
}

bool _isControl(int unit) => unit < 0x20 || unit == 0x7f;

ApiException _tooLarge(int maxBytes) => ApiException(
  status: HttpStatus.requestEntityTooLarge,
  code: 'payload_too_large',
  message: 'body exceeds $maxBytes bytes',
);

ApiException _invalidForm() =>
    ApiException(code: 'invalid_form', message: 'body is not a valid form');

StateError _alreadyStreamed() => StateError(
  'the request body was already taken by readStream(); it can be read once',
);
