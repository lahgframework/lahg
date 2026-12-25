/// The middleware pipeline: functions wrapped around a request, able to act
/// before it is answered (logging, CORS, auth) and after it (timings,
/// headers).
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
/// The contract:
///
/// * **Order** — global (`Lahg.use`), then group (outer to inner), then route
///   middleware, each in registration order; they unwind in reverse.
/// * **Short-circuit** — not calling `next` ends the request here: the
///   middleware answers it itself (a CORS preflight does exactly that).
/// * **Once** — calling `next` a second time throws a [StateError].
/// * **Errors** — whatever is thrown further in surfaces from `await next()`;
///   what no middleware catches reaches `Lahg.onError`, then the default
///   mapping to a status.
/// * **State** — per-request values belong in `request.context.state`.
library;

import 'dart:async';
import 'dart:io';

import 'errors.dart';
import 'log.dart';

/// One link of the request pipeline (see `Lahg.use`).
///
/// Call [next] to hand the request to the rest of the chain and eventually to
/// routing; skip it to answer the request here. Anything it throws propagates
/// to the server's error mapping (404/500) unless this middleware catches it.
typedef LahgMiddleware = FutureOr<void> Function(
  HttpRequest request,
  Future<void> Function() next,
);

/// Runs [request] through [chain] and finally [endpoint], enforcing the
/// contract described in the library documentation.
Future<void> runMiddleware(
  List<LahgMiddleware> chain,
  HttpRequest request,
  Future<void> Function() endpoint,
) {
  Future<void> run(int index) async {
    if (index == chain.length) return endpoint();

    _Downstream? downstream;
    await chain[index](request, () {
      if (downstream != null) {
        throw StateError('middleware called next() more than once');
      }
      return downstream = _Downstream(run(index + 1));
    });
    // next() was called and its future dropped: the response is still being
    // produced and nobody would notice a failure, so wait for it here. A
    // middleware that does watch it decides for itself (a timeout, say).
    final dropped = downstream;
    if (dropped != null && !dropped.observed) await dropped;
  }

  return run(0);
}

/// The future `next()` returns; remembers whether anyone looked at it.
class _Downstream implements Future<void> {
  _Downstream(this._future) {
    // Never an unhandled error: runMiddleware awaits it if nobody else does.
    _future.ignore();
  }

  final Future<void> _future;
  bool observed = false;

  Future<void> get _observe {
    observed = true;
    return _future;
  }

  @override
  Future<R> then<R>(
    FutureOr<R> Function(void value) onValue, {
    Function? onError,
  }) => _observe.then(onValue, onError: onError);

  @override
  Future<void> catchError(
    Function onError, {
    bool Function(Object error)? test,
  }) => _observe.catchError(onError, test: test);

  @override
  Future<void> whenComplete(FutureOr<void> Function() action) =>
      _observe.whenComplete(action);

  @override
  Future<void> timeout(
    Duration timeLimit, {
    FutureOr<void> Function()? onTimeout,
  }) => _observe.timeout(timeLimit, onTimeout: onTimeout);

  @override
  Stream<void> asStream() => _observe.asStream();
}

/// Logs one line per finished request — `METHOD path status Nms` — through
/// [log], or to stdout when it is omitted. A failed request logs the status
/// it is mapped to by default, plus the error's code or type.
///
/// Only the path is written: query strings, headers and bodies may carry
/// credentials. A server that logs JSON writes an entry for every request by
/// itself; without a [log] of its own this then adds nothing.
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
    if (log == null && ServerLog.current.isJson) return next();
    final clock = Stopwatch()..start();
    void line(int status, [String suffix = '']) => write(
      '${request.method} ${request.uri.path} '
      '$status ${clock.elapsedMilliseconds}ms$suffix',
    );
    try {
      await next();
    } catch (error) {
      final what = error is ApiException ? error.code : '${error.runtimeType}';
      line(statusOf(error), ' ($what)');
      rethrow;
    }
    line(request.response.statusCode);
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
/// * [origins] — allowed origins; `'*'` (the default) lets any site read
///   responses, which is only right for public data without cookies,
/// * [methods], [requestHeaders] — what a preflight may ask for,
/// * [exposedHeaders] — response headers scripts may read,
/// * [credentials] — allow cookies and `Authorization`; needs explicit
///   [origins] and throws an [ArgumentError] together with `'*'`,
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
  Iterable<String> exposedHeaders = const [],
  bool credentials = false,
  int maxAge = 86400,
}) {
  final allowedOrigins = Set<String>.of(origins);
  final allowAll = allowedOrigins.contains('*');
  if (credentials && allowAll) {
    throw ArgumentError.value(
      origins,
      'origins',
      'credentials need explicit origins: "*" would let every site act as '
          'the signed-in user',
    );
  }
  return (request, next) async {
    final headers = request.response.headers;
    // dart:io has no constant for `Origin` — it is always lowercased here.
    final origin = request.headers.value('origin');
    final allowed = allowAll
        ? '*'
        : (origin != null && allowedOrigins.contains(origin) ? origin : null);
    final preflight =
        request.method == 'OPTIONS' &&
        request.headers.value(HttpHeaders.accessControlRequestMethodHeader) !=
            null;

    // The answer depends on Origin even when it is refused: without this a
    // shared cache could hand one site's answer to another.
    if (!allowAll) headers.add(HttpHeaders.varyHeader, 'Origin');
    if (allowed != null) {
      headers.set(HttpHeaders.accessControlAllowOriginHeader, allowed);
      if (credentials) {
        headers.set(HttpHeaders.accessControlAllowCredentialsHeader, 'true');
      }
      if (preflight) {
        headers.set(
          HttpHeaders.accessControlAllowMethodsHeader,
          methods.join(', '),
        );
        headers.set(
          HttpHeaders.accessControlAllowHeadersHeader,
          requestHeaders.join(', '),
        );
        headers.set(HttpHeaders.accessControlMaxAgeHeader, '$maxAge');
      } else if (exposedHeaders.isNotEmpty) {
        headers.set(
          HttpHeaders.accessControlExposeHeadersHeader,
          exposedHeaders.join(', '),
        );
      }
    }

    // Preflight: a browser asking whether it may send the real request. It
    // carries `Access-Control-Request-Method` and never reaches routing.
    if (preflight) {
      request.response.statusCode = HttpStatus.noContent;
      return;
    }

    await next();
  };
}
