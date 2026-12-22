/// The middleware pipeline: functions wrapped around every request, able to
/// act before routing (logging, CORS, auth) and after it (timings, headers).
///
/// A middleware receives the request and a `next` it *may* call:
///
/// ```dart
/// lahg.use((request, next) async {
///   final clock = Stopwatch()..start();
///   await next();                       // continue to routing
///   clock.stop();
///   print('${request.method} ${clock.elapsedMilliseconds}ms');
/// });
/// ```
///
/// Not calling `next` short-circuits the request — the middleware answers it
/// itself (a CORS preflight does exactly that).
library;

import 'dart:async';
import 'dart:io';

/// One link of the request pipeline (see `Lahg.use`).
///
/// Call [next] to hand the request to the rest of the chain and eventually to
/// routing; skip it to answer the request here. Anything it throws propagates
/// to the server's error mapping (404/500) unless this middleware catches it.
typedef LahgMiddleware = FutureOr<void> Function(
  HttpRequest request,
  Future<void> Function() next,
);

/// Logs one line per finished request — `METHOD path status Nms` — through
/// [log], or to stdout when it is omitted.
///
/// ```dart
/// lahg.use(logRequests());                       // stdout
/// lahg.use(logRequests(log: myLogger.info));      // your logger
/// ```
///
/// Registered first, it times the whole pipeline including routing; registered
/// last, only what runs after it.
LahgMiddleware logRequests({void Function(String line)? log}) {
  final write = log ?? stdout.writeln;
  return (request, next) async {
    final clock = Stopwatch()..start();
    await next();
    clock.stop();
    write(
      '${request.method} ${request.uri.path} '
      '${request.response.statusCode} ${clock.elapsedMilliseconds}ms',
    );
  };
}

/// Answers cross-origin requests: sets `Access-Control-Allow-Origin` (and the
/// related headers) and replies to preflight `OPTIONS` requests itself, so
/// only real requests reach routing.
///
/// ```dart
/// lahg.use(cors());                                     // any origin
/// lahg.use(cors(origins: ['https://app.example.com'])); // one origin
/// ```
///
/// * [origins] — allowed origins; `'*'` (the default) echoes any origin back
///   and skips `Vary: Origin`,
/// * [methods], [requestHeaders] — what a preflight may ask for,
/// * [maxAge] — how long a browser may cache the preflight answer (seconds).
///
/// A request whose `Origin` is not in [origins] still passes through — it
/// simply gets no CORS headers, so the browser blocks it on read.
LahgMiddleware cors({
  Iterable<String> origins = const ['*'],
  Iterable<String> methods = const [
    'GET',
    'HEAD',
    'POST',
    'PUT',
    'PATCH',
    'DELETE',
  ],
  Iterable<String> requestHeaders = const ['Content-Type', 'Authorization'],
  int maxAge = 86400,
}) {
  final allowedOrigins = Set<String>.of(origins);
  final allowAll = allowedOrigins.contains('*');
  return (request, next) async {
    final response = request.response;
    // dart:io has no constant for `Origin` — it is always lowercased here.
    final origin = request.headers.value('origin');
    final allowed = allowAll
        ? '*'
        : (origin != null && allowedOrigins.contains(origin) ? origin : null);

    if (allowed != null) {
      response.headers.set(HttpHeaders.accessControlAllowOriginHeader, allowed);
      if (!allowAll) response.headers.set(HttpHeaders.varyHeader, 'Origin');
      response.headers.set(
        HttpHeaders.accessControlAllowMethodsHeader,
        methods.join(', '),
      );
      response.headers.set(
        HttpHeaders.accessControlAllowHeadersHeader,
        requestHeaders.join(', '),
      );
      response.headers.set(
        HttpHeaders.accessControlMaxAgeHeader,
        '$maxAge',
      );
    }

    // Preflight: a browser asking whether it may send the real request. It
    // carries `Access-Control-Request-Method` and never reaches routing.
    if (request.method == 'OPTIONS' &&
        request.headers.value(
              HttpHeaders.accessControlRequestMethodHeader,
            ) !=
            null) {
      response.statusCode = HttpStatus.noContent;
      return;
    }

    await next();
  };
}
