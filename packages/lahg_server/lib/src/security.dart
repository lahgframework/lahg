/// Response security headers and the redirect rule: the defaults every
/// response carries, and the middleware that tunes them.
library;

import 'dart:io';

import 'middleware.dart' show LahgMiddleware;

/// Version of this package, mirrored in `pubspec.yaml` and the CHANGELOG and
/// sent as the `X-Lahg-Version` response header, so a deployed page can be
/// traced to the exact release that rendered it.
const String lahgServerVersion = '0.4.0';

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
