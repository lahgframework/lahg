/// Response security headers and the redirect rule: the defaults every
/// response carries, and the middleware that tunes them.
library;

import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'errors.dart';
import 'middleware.dart' show LahgMiddleware;

final Random _random = Random.secure();

/// [bytes] cryptographically random bytes as URL-safe text; the default of 32
/// cannot be guessed.
String randomToken([int bytes = 32]) => base64Url
    .encode(List<int>.generate(bytes, (_) => _random.nextInt(256)))
    .replaceAll('=', '');

/// Middleware allowing at most [max] requests per client within [window];
/// further ones answer `429 rate_limited`.
///
/// Clients are told apart by [key], their network address unless given. Behind
/// a reverse proxy that is the proxy's address for everybody: pass a [key]
/// reading the header your proxy sets. Counts are kept in this process.
LahgMiddleware rateLimit({
  required int max,
  Duration window = const Duration(minutes: 1),
  String Function(HttpRequest request)? key,
}) {
  final limiter = RateLimiter(max: max, window: window);
  return (request, next) {
    final client =
        key?.call(request) ??
        request.connectionInfo?.remoteAddress.address ??
        '';
    final wait = limiter.hit(client);
    if (wait != null) throw ApiException.rateLimited(retryAfter: wait);
    return next();
  };
}

/// Form field carrying the CSRF token.
const String csrfField = '_csrf';

/// Whether [path] is one of [patterns]: an exact path, or everything below
/// one (`/assets/*`).
bool matchesPath(String path, Iterable<String> patterns) => patterns.any(
  (pattern) => pattern.endsWith('/*')
      ? path.startsWith(pattern.substring(0, pattern.length - 1))
      : path == pattern,
);

/// Counts events per key within a time window.
class RateLimiter {
  RateLimiter({required this.max, required this.window});

  final int max;
  final Duration window;

  /// Oldest key first.
  final Map<String, ({int count, DateTime since})> _hits = {};

  /// Keys remembered at once, so invented ones cannot fill the memory.
  static const int _maxKeys = 10000;

  /// Counts one event for [key]; returns `null` while it is within [max], and
  /// otherwise how long to wait.
  Duration? hit(String key) {
    final now = DateTime.now();
    bool expired(DateTime since) => now.difference(since) >= window;

    if (_hits.length >= _maxKeys && !_hits.containsKey(key)) {
      _hits.removeWhere((_, hit) => expired(hit.since));
      while (_hits.length >= _maxKeys) {
        _hits.remove(_hits.keys.first);
      }
    }
    final previous = _hits[key];
    if (previous == null || expired(previous.since)) {
      _hits.remove(key);
      _hits[key] = (count: 1, since: now);
      return null;
    }
    if (previous.count >= max) return window - now.difference(previous.since);
    _hits[key] = (count: previous.count + 1, since: previous.since);
    return null;
  }

  /// Forgets [key], e.g. after a successful sign-in.
  void reset(String key) => _hits.remove(key);
}

/// Version of this package, mirrored in `pubspec.yaml` and the CHANGELOG and
/// sent as the `X-Lahg-Version` response header, so a deployed page can be
/// traced to the exact release that rendered it.
const String lahgServerVersion = '1.3.0';

/// A Content-Security-Policy lahg pages work under, hydration included.
///
/// * The client runtime is an external same-origin script and the hydration
///   payload is inert JSON, so scripts need no `'unsafe-inline'`.
/// * Styles do: collected CSS is an inline `<style>` and `style={...}`
///   becomes a `style` attribute. That is the trade-off of this policy —
///   injected markup could restyle a page, but not run code.
///
/// Pages with their own inline `<script>`, or assets from another origin,
/// need a wider policy; that is why none is sent by default.
const String hydrationSafeCsp =
    "default-src 'self'; script-src 'self'; style-src 'self' 'unsafe-inline'; "
    "img-src 'self' data:; object-src 'none'; base-uri 'self'; "
    "form-action 'self'; frame-ancestors 'self'";

/// Security headers attached to every response served by `Lahg.serve` and
/// `Lahg.respond`.
///
/// * `nosniff` — a response with a declared content type is never re-guessed
///   by the browser (stops `text/plain` sniffing into HTML/JS).
/// * `SAMEORIGIN` — the page cannot be embedded in a frame of another origin
///   (clickjacking).
/// * `strict-origin-when-cross-origin` — the full URL is only sent when
///   navigating to the same origin.
void applySecurityHeaders(HttpResponse response) {
  response.headers.set('X-Content-Type-Options', 'nosniff');
  response.headers.set('X-Frame-Options', 'SAMEORIGIN');
  response.headers.set('Referrer-Policy', 'strict-origin-when-cross-origin');
  // Which release produced this response — the traceability half of the
  // version constraint between the packages.
  response.headers.set('X-Lahg-Version', lahgServerVersion);
}

/// Middleware replacing the default security headers (see
/// [applySecurityHeaders]) — globally, or for one group or route.
///
/// ```dart
/// lahg.use(securityHeaders(contentSecurityPolicy: hydrationSafeCsp));
/// lahg.group('/embed', build, middleware: [securityHeaders(frameOptions: null)]);
/// ```
///
/// `null` leaves that header out. [headers] adds any other
/// (`Strict-Transport-Security`, `Permissions-Policy`, ...).
LahgMiddleware securityHeaders({
  String? contentSecurityPolicy,
  String? frameOptions = 'SAMEORIGIN',
  String? referrerPolicy = 'strict-origin-when-cross-origin',
  Map<String, String> headers = const {},
}) => (request, next) {
  void apply(String name, String? value) => value == null
      ? request.response.headers.removeAll(name)
      : request.response.headers.set(name, value);

  apply('X-Frame-Options', frameOptions);
  apply('Referrer-Policy', referrerPolicy);
  apply('Content-Security-Policy', contentSecurityPolicy);
  headers.forEach(apply);
  return next();
};

/// Statuses a redirect may use.
const Set<int> redirectStatuses = {301, 302, 303, 307, 308};

/// Whether [location] stays on this site whatever the browser makes of it: a
/// path, query or fragment without scheme or host.
///
/// `//evil.example` and `/\evil.example` are refused — browsers read both as
/// another host. Check a user-supplied "return to" address with this before
/// redirecting to it.
bool isLocalRedirect(String location) {
  if (location.isEmpty || !_isPlainLocation(location)) return false;
  if (location.contains('\\') || location.startsWith('//')) return false;
  final uri = Uri.tryParse(location);
  return uri != null && !uri.hasScheme && !uri.hasAuthority;
}

/// Whether [location] is an absolute `http(s)` URL with a host.
bool isExternalRedirect(String location) {
  if (!_isPlainLocation(location) || location.contains('\\')) return false;
  final uri = Uri.tryParse(location);
  return uri != null &&
      (uri.isScheme('http') || uri.isScheme('https')) &&
      uri.host.isNotEmpty;
}

/// No control characters (header injection) and no surrounding whitespace,
/// which browsers strip before they interpret a URL.
bool _isPlainLocation(String location) =>
    location.trim() == location &&
    !location.codeUnits.any((unit) => unit < 0x20 || unit == 0x7f);
