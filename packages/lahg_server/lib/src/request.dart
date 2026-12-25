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
/// Every helper caps the body at [defaultMaxBodyBytes] (override per call
/// with `maxBytes`); a larger body answers `413 Payload Too Large` instead of
/// being buffered without limit.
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

/// One buffered body: the decoded text plus its exact size in bytes.
class _Body {
  _Body(this.text, this.bytes);

  final String text;
  final int bytes;
}

/// Body cache, effective-method slot and authenticated user, all keyed by
/// the request itself.
///
/// `Expando` attaches state to an object without touching its interface —
/// and all slots live as long as the request does, never longer.
final Expando<Object> _bodies = Expando<Object>('lahg.body');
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

  /// The raw body as text, read once and shared with every later call
  /// ([form], [json], another [text]).
  ///
  /// Throws [ApiException] `413 payload_too_large` when the body exceeds
  /// [maxBytes] — on a shared buffer the *first* read's limit decides how
  /// much was buffered, and every later call re-checks its own [maxBytes]
  /// against what is there.
  Future<String> text({int maxBytes = defaultMaxBodyBytes}) async {
    final body = await _bodyOf(this, maxBytes);
    if (body.bytes > maxBytes) throw _tooLarge(maxBytes);
    return body.text;
  }

  /// The body parsed as an `application/x-www-form-urlencoded` form — the
  /// shape HTML forms and the lahg runtime send.
  ///
  /// Throws `415 unsupported_media_type` for a body that is clearly not a
  /// form (JSON, multipart) so the mistake surfaces here rather than as an
  /// empty field map.
  Future<Map<String, String>> form({int maxBytes = defaultMaxBodyBytes}) async {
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
    return Uri.splitQueryString(await text(maxBytes: maxBytes));
  }

  /// The body decoded as JSON: any parsed value, or `null` for an empty
  /// body.
  ///
  /// Throws `400 invalid_json` when the body is present but malformed, so a
  /// broken client payload never reaches a handler as a surprise.
  Future<Object?> json({int maxBytes = defaultMaxBodyBytes}) async {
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
  Future<_Body> _bodyOf(HttpRequest request, int maxBytes) async {
    final cached = _bodies[request];
    if (cached is Future<_Body>) return cached;
    if (request.headers.contentLength > maxBytes) throw _tooLarge(maxBytes);
    final reading = _readBody(request, maxBytes);
    _bodies[request] = reading;
    return reading;
  }
}

/// How far past [maxBytes] a body may grow before reading is abandoned
/// outright — the safety valve against a client that never stops sending.
///
/// Within this slack the stream is drained to its end (so the response can
/// still go out), beyond it the connection is simply dropped: a body this far
/// over the limit is hostile, not mistaken.
const int _drainSlack = 8 * 1024 * 1024;

/// Reads [request] once, buffering at most [maxBytes], decoding UTF-8
/// leniently so a stray byte becomes a replacement character instead of a
/// 500.
///
/// An over-long body is drained rather than abandoned: dart:io cannot send a
/// response while the request stream is left half-read, so stopping early
/// would cost the client its `413`. The result — success or failure — is
/// what the cache holds, because a stream already spent cannot be re-read.
Future<_Body> _readBody(HttpRequest request, int maxBytes) async {
  final builder = BytesBuilder(copy: false);
  var total = 0;
  var overLimit = false;
  await for (final chunk in request) {
    total += chunk.length;
    if (total > maxBytes) {
      overLimit = true;
      if (total > maxBytes + _drainSlack) break; // hostile: stop reading
      continue; // drain, but never buffer, the rest
    }
    builder.add(chunk);
  }
  if (overLimit) throw _tooLarge(maxBytes);
  final bytes = builder.takeBytes();
  return _Body(utf8.decode(bytes, allowMalformed: true), bytes.length);
}

ApiException _tooLarge(int maxBytes) => ApiException(
  status: HttpStatus.requestEntityTooLarge,
  code: 'payload_too_large',
  message: 'body exceeds $maxBytes bytes',
);
