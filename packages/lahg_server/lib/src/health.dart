/// Endpoints that tell a load balancer or an orchestrator how the server is.
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart' show LogLevel;

import 'lahg.dart';
import 'security.dart';

/// Whether something the application depends on works right now.
typedef HealthCheck = FutureOr<bool> Function(Lahg app);

/// Answers two questions, before the application sees the request:
///
/// * [livePath]: does the process answer at all? `200` while it does. If it
///   does not, restarting helps.
/// * [readyPath]: should it get requests? `200` when every one of [checks]
///   says so, `503` otherwise and while the server is stopping.
///
/// ```dart
/// LahgServer(root: 'app', health: HealthChecks(checks: {
///   'database': (app) async {
///     await app.read<Database>().query('SELECT 1');
///     return true;
///   },
/// }));
/// ```
///
/// The answers are `{"status": "ok"}` and `{"status": "unavailable"}`. Which
/// check failed, and why, is only in the server's log.
class HealthChecks {
  HealthChecks({
    this.livePath = '/health/live',
    this.readyPath = '/health/ready',
    this.checks = const {},
    this.timeout = const Duration(seconds: 5),
  }) {
    if (!livePath.startsWith('/') || !readyPath.startsWith('/')) {
      throw ArgumentError('health check paths start with "/"');
    }
  }

  final String livePath;
  final String readyPath;

  /// By the name they have in the log. One that throws, or takes longer than
  /// [timeout], failed.
  final Map<String, HealthCheck> checks;
  final Duration timeout;

  Future<bool>? _running;

  /// Answers [request] when it is for one of the paths; `false` otherwise.
  Future<bool> handle(
    HttpRequest request,
    Lahg app, {
    required bool stopping,
  }) async {
    final path = request.uri.path;
    if (path != livePath && path != readyPath) return false;
    if (request.method != 'GET' && request.method != 'HEAD') return false;
    final ok =
        path == livePath ||
        (!stopping &&
            // Probes that arrive together share one run.
            await (_running ??= _run(app).whenComplete(() => _running = null)));
    final response = request.response;
    applySecurityHeaders(response);
    response.statusCode = ok ? HttpStatus.ok : HttpStatus.serviceUnavailable;
    response.headers
      ..contentType = ContentType.json
      ..set(HttpHeaders.cacheControlHeader, 'no-store');
    final body = ok ? '{"status":"ok"}' : '{"status":"unavailable"}';
    response.headers.contentLength = body.length;
    if (request.method != 'HEAD') response.write(body);
    await response.close();
    return true;
  }

  Future<bool> _run(Lahg app) async {
    final results = await Future.wait([
      for (final MapEntry(key: name, value: check) in checks.entries)
        _check(name, check, app),
    ]);
    return results.every((ok) => ok);
  }

  Future<bool> _check(String name, HealthCheck check, Lahg app) async {
    Object? failure;
    try {
      final ok = await Future.sync(() => check(app)).timeout(timeout);
      if (ok) return true;
    } catch (error) {
      failure = error;
    }
    app.log.add(
      LogLevel.warning,
      'Lahg: health check "$name" failed${failure == null ? '' : ': $failure'}',
      error: failure,
    );
    return false;
  }
}
