/// `Cache-Control` for the answers of an application.
library;

import 'dart:io';

import 'context.dart';
import 'middleware.dart' show LahgMiddleware;

/// How long browsers, and caches shared between visitors, may reuse an
/// answer.
///
/// ```dart
/// lahg.get('/news', file: 'views/news.lah', middleware: [
///   cache(const CachePolicy.public(maxAge: Duration(minutes: 5))),
/// ]);
/// ```
class CachePolicy {
  /// For answers that are the same for everybody. [sharedMaxAge] overrides
  /// [maxAge] in shared caches, and for [staleWhileRevalidate] after that an
  /// old copy may be shown while a new one is fetched.
  const CachePolicy.public({
    required Duration this.maxAge,
    this.sharedMaxAge,
    this.staleWhileRevalidate,
    this.immutable = false,
  }) : _scope = 'public';

  /// For answers that belong to one visitor: only their browser keeps them.
  const CachePolicy.private({
    required Duration this.maxAge,
    this.staleWhileRevalidate,
    this.immutable = false,
  }) : _scope = 'private',
       sharedMaxAge = null;

  /// The browser keeps a copy but asks each time whether it is current.
  const CachePolicy.revalidate()
    : _scope = 'private, no-cache',
      maxAge = null,
      sharedMaxAge = null,
      staleWhileRevalidate = null,
      immutable = false;

  /// Nobody keeps a copy.
  const CachePolicy.noStore()
    : _scope = 'no-store',
      maxAge = null,
      sharedMaxAge = null,
      staleWhileRevalidate = null,
      immutable = false;

  final String _scope;
  final Duration? maxAge;
  final Duration? sharedMaxAge;
  final Duration? staleWhileRevalidate;

  /// Whether the content at this URL never changes.
  final bool immutable;

  bool get isPublic => _scope == 'public';

  /// The value of the `Cache-Control` header.
  String get header => [
    _scope,
    if (maxAge case final age?) 'max-age=${age.inSeconds}',
    if (sharedMaxAge case final age?) 's-maxage=${age.inSeconds}',
    if (staleWhileRevalidate case final age?)
      'stale-while-revalidate=${age.inSeconds}',
    if (immutable) 'immutable',
  ].join(', ');

  static final Expando<CachePolicy> _policies = Expando('lahg.cachePolicy');

  /// Sets the `Cache-Control` of the answer to [request] that is about to be
  /// sent, unless the application did.
  ///
  /// A public policy only holds for an answer that is nobody's in particular:
  /// with a session, a signed-in user, an `Authorization` header or a cookie
  /// being set, it becomes `private, no-cache`.
  static void apply(HttpRequest request) {
    final policy = _policies[request];
    final response = request.response;
    if (policy == null ||
        response.statusCode >= 400 ||
        response.headers.value(HttpHeaders.cacheControlHeader) != null) {
      return;
    }
    response.headers.set(
      HttpHeaders.cacheControlHeader,
      policy.isPublic && isPersonal(request)
          ? const CachePolicy.revalidate().header
          : policy.header,
    );
  }

  /// Whether a cache shared between visitors may keep the answer to [request],
  /// as far as is known before it is sent.
  static bool isShared(HttpRequest request) {
    final header = request.response.headers.value(
      HttpHeaders.cacheControlHeader,
    );
    if (header != null) {
      return header.contains('public') || header.contains('s-maxage');
    }
    return (_policies[request]?.isPublic ?? false) && !isPersonal(request);
  }

  /// Whether the answer to [request] may be meant for one visitor only.
  static bool isPersonal(HttpRequest request) {
    final context = request.context;
    return context.principal != null ||
        context.user != null ||
        (context.sessionOrNull?.exists ?? false) ||
        request.headers.value(HttpHeaders.authorizationHeader) != null ||
        request.response.cookies.isNotEmpty ||
        request.response.headers[HttpHeaders.setCookieHeader] != null;
  }
}

/// Middleware giving successful answers the `Cache-Control` of [policy],
/// unless the handler sets one. The innermost one counts.
///
/// See [CachePolicy.apply] for what happens to personal answers. A handler
/// that writes its response by hand has to send the header itself.
LahgMiddleware cache(CachePolicy policy) => (request, next) {
  CachePolicy._policies[request] = policy;
  return next();
};
