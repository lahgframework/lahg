/// The HTTP transport around [Lahg]: binding, configuration and shutdown.
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart';

import 'context.dart';
import 'health.dart';
import 'host.dart';
import 'lahg.dart';
import 'log.dart';
import 'request.dart' show defaultMaxBodyBytes;
import 'security.dart' show applySecurityHeaders;

/// One-liner HTTP server with automatic routing:
///
/// ```dart
/// await LahgServer(root: 'app', port: 1234).start();
/// ```
///
/// An explicit argument wins over the same setting in `config`, which wins
/// over the default. In an application built by `lahg build` the `LAHG_*`
/// variables of [ServerConfig.fromEnv] win over all of them.
///
/// Compression, validators, the log and the limits are only in `config`:
///
/// ```dart
/// LahgServer(root: 'app', config: const ServerConfig(
///   logFormat: LogFormat.json,
///   healthChecks: true,
///   responseTimeout: Duration(seconds: 30),
/// ));
/// ```
class LahgServer {
  LahgServer({
    required Object root,
    int? port,
    String entry = 'index.html',
    bool? serveStatic,
    bool? exposeErrors,
    String? views,
    String? publicDir,
    PageDataProvider? data,
    String? clientRuntime,
    void Function(Lahg routes)? routes,
    bool methodOverride = false,
    int maxBodyBytes = defaultMaxBodyBytes,
    String assetCacheControl = 'no-cache',
    bool watchFiles = true,
    Duration? idleTimeout,
    Duration? shutdownTimeout,
    FutureOr<void> Function()? onStop,
    HealthChecks? health,
    bool log = false,
    ServerConfig? config,
    PluginRegistry? plugins,
  }) : this._(
         LahgHost.current,
         LahgHost.current?.settings() ?? const HostSettings(),
         (config ?? const ServerConfig()).copyWith(
           port: port,
           serveStatic: serveStatic,
           exposeErrors: exposeErrors,
           idleTimeout: idleTimeout,
           shutdownTimeout: shutdownTimeout,
         ),
         root: root,
         entry: entry,
         views: views,
         publicDir: publicDir,
         data: data,
         clientRuntime: clientRuntime,
         routes: routes,
         methodOverride: methodOverride,
         maxBodyBytes: maxBodyBytes,
         assetCacheControl: assetCacheControl,
         watchFiles: watchFiles,
         onStop: onStop,
         health: health,
         log: log,
         plugins: plugins,
       );

  LahgServer._(
    LahgHost? host,
    HostSettings settings,
    ServerConfig config, {
    required Object root,
    required String entry,
    required String? views,
    required String? publicDir,
    required PageDataProvider? data,
    required String? clientRuntime,
    required void Function(Lahg routes)? routes,
    required bool methodOverride,
    required int maxBodyBytes,
    required String assetCacheControl,
    required bool watchFiles,
    required FutureOr<void> Function()? onStop,
    required HealthChecks? health,
    required bool log,
    required PluginRegistry? plugins,
  }) : this._configured(
         host,
         settings,
         ServerConfig.fromEnv(settings.environment, config)..validate(),
         root: root,
         entry: entry,
         views: views,
         publicDir: publicDir,
         data: data,
         clientRuntime: clientRuntime,
         routes: routes,
         methodOverride: methodOverride,
         maxBodyBytes: maxBodyBytes,
         assetCacheControl: assetCacheControl,
         watchFiles: watchFiles,
         onStop: onStop,
         health: health,
         log: log,
         plugins: plugins,
       );

  LahgServer._configured(
    this._host,
    HostSettings settings,
    this.config, {
    required Object root,
    required String entry,
    required String? views,
    required String? publicDir,
    required PageDataProvider? data,
    required String? clientRuntime,
    required void Function(Lahg routes)? routes,
    required bool methodOverride,
    required int maxBodyBytes,
    required String assetCacheControl,
    required bool watchFiles,
    required this.onStop,
    required HealthChecks? health,
    required this.log,
    required PluginRegistry? plugins,
  }) : port = settings.port ?? config.port,
       host = settings.host ?? config.host,
       health = health ?? (config.healthChecks ? HealthChecks() : null),
       lahg = Lahg(
         root: settings.root ?? root,
         entry: entry,
         serveStatic: config.serveStatic,
         exposeErrors: settings.exposeErrors ?? config.exposeErrors,
         views: views,
         publicDir: publicDir,
         data: data,
         clientRuntime: settings.clientRuntime ?? clientRuntime,
         methodOverride: methodOverride,
         maxBodyBytes: maxBodyBytes,
         assetCacheControl: assetCacheControl,
         watchFiles: settings.watchFiles ?? watchFiles,
         bodyTimeout: config.bodyTimeout,
         assets: settings.assets,
         optimize: settings.optimize ?? true,
         plugins: plugins,
         pluginsApplied: settings.pluginsApplied,
         compression: config.compression,
         etags: config.etags,
         log: ServerLog(format: config.logFormat, level: config.logLevel),
       ) {
    routes?.call(lahg);
  }

  final Lahg lahg;

  /// The settings in effect, wherever each came from.
  final ServerConfig config;

  /// The tool running this app, if any.
  final LahgHost? _host;

  /// TCP port to bind: the `port` argument, else `config.port`, else 8080.
  final int port;

  /// Address to bind when [start] is given none: `config.host`, else
  /// loopback.
  final String host;

  /// Explicit application lifecycle: `created → initialized → starting →
  /// running → stopping → stopped`. [start] and [stop] drive it; invalid
  /// moves throw [LifecycleError] from `package:lahg_core`.
  final ApplicationLifecycle lifecycle = ApplicationLifecycle();

  /// How long an idle keep-alive connection may stay open, or `null` for the
  /// `HttpServer` default (2 minutes).
  Duration? get idleTimeout =>
      config.idleTimeout == Duration.zero ? null : config.idleTimeout;

  /// How long [stop] waits for requests already being answered.
  Duration get shutdownTimeout => config.shutdownTimeout;

  /// The health endpoints, `null` when there are none.
  final HealthChecks? health;

  /// Runs at the end of [stop], once no request is active any more: the place
  /// to close what the app opened (a database, a log file).
  final FutureOr<void> Function()? onStop;

  /// When true, [start] and [stop] report what they are doing on stdout.
  final bool log;

  HttpServer? _server;
  Future<HttpServer>? _starting;
  Future<void>? _stopping;

  /// Requests being answered right now; [stop] waits for them.
  final Set<Future<void>> _active = <Future<void>>{};

  /// Number of requests being answered right now.
  int get activeRequests => _active.length;

  /// Completed by a forced [stop] to end the wait of a graceful one.
  Completer<void> _cutOff = Completer<void>();

  /// The server started by [start], or `null` while stopped.
  HttpServer? get server => _server;

  /// Whether [start] has been called and [stop] has not.
  bool get isRunning => _server != null;

  /// Starts the plugins, creates the services registered with
  /// `lahg.provide`, binds the port and serves every page under the root automatically.
  ///
  /// Drives [lifecycle]: first call moves `created → initialized →
  /// starting → running`; a call while already running returns the live
  /// server without rebinding; a bind failure moves to `failed` and is
  /// rethrown.
  ///
  /// With `views` configured, an invalid or conflicting declared route fails
  /// the start instead of the first request.
  Future<HttpServer> start({InternetAddress? address}) async {
    if (_server != null) return _server!; // already running: idempotent

    switch (lifecycle.state) {
      case LifecycleState.created:
        lifecycle.transition(LifecycleState.initialized);
      case LifecycleState.stopped:
        lifecycle.transition(LifecycleState.initialized);
      case LifecycleState.initialized:
        break; // ready to start
      case LifecycleState.failed:
        lifecycle.reset();
        lifecycle.transition(LifecycleState.initialized);
      case LifecycleState.starting:
      case LifecycleState.running:
      case LifecycleState.stopping:
        // A concurrent start is in flight or the state machine disagrees
        // with _server; surface it instead of double-binding.
        throw ServerError(
          'cannot start: lifecycle is ${lifecycle.state.name}',
          code: 'LAHG_CORE1201',
        );
    }

    lifecycle.transition(LifecycleState.starting);
    final starting = _starting = _bind(address);
    try {
      return await starting;
    } finally {
      _starting = null;
    }
  }

  Future<HttpServer> _bind(InternetAddress? address) async {
    try {
      await lahg.initializePlugins();
      // Without `views` the root may be any directory: leave its scan to the
      // first request rather than walking it here.
      if (lahg.views != null) {
        lahg.declaredRoutes;
        for (final conflict in lahg.pageConflicts) {
          lahg.log.add(LogLevel.warning, 'Lahg warning: $conflict');
        }
      }
      await lahg.initialize();
      final server = await HttpServer.bind(address ?? host, port);
      if (idleTimeout != null) server.idleTimeout = idleTimeout!;
      _server = server;
      _cutOff = Completer<void>();
      server.listen(
        _handle,
        onError: (Object error) => lahg.log.add(
          LogLevel.warning,
          'Lahg connection error: $error',
          error: error,
        ),
      );
      lifecycle.transition(LifecycleState.running);
      _report('lahg: serving http://${server.address.host}:${server.port}');
      _host?.started(this);
      return server;
    } catch (error, stackTrace) {
      await lahg.dispose();
      lifecycle.fail(cause: error, stackTrace: stackTrace);
      rethrow;
    }
  }

  /// What [log] asks for.
  void _report(String message) {
    if (!log) return;
    if (lahg.log.isJson) {
      lahg.log.add(LogLevel.info, message);
    } else {
      stdout.writeln(message);
    }
  }

  void _handle(HttpRequest request) {
    // Never throws.
    final work = _answer(request);
    _active.add(work);
    work.whenComplete(() => _active.remove(work));
  }

  Future<void> _answer(HttpRequest request) async {
    try {
      if (health case final health?
          when await health.handle(request, lahg, stopping: _draining)) {
        return;
      }
      if (await _host?.handle(request) ?? false) return;
    } catch (error, stackTrace) {
      lahg.log.add(
        LogLevel.error,
        'Lahg host error: $error',
        error: error,
        stackTrace: stackTrace,
      );
    }
    final limit = config.maxConcurrentRequests;
    if (limit > 0 && _serving >= limit) return _refuse(request);
    _isFull = false;

    final patience = config.responseTimeout;
    Timer? deadline;
    if (patience > Duration.zero) {
      request.response.deadline = patience;
      deadline = Timer(patience, request.context.cancel);
    }
    _serving++;
    try {
      await lahg.serve(request);
    } finally {
      _serving--;
      deadline?.cancel();
    }
  }

  /// Requests the app is working on.
  int _serving = 0;

  /// Whether the last request was refused for being one too many.
  bool _isFull = false;

  /// Answers a request there is no room for, without a line to wait in.
  Future<void> _refuse(HttpRequest request) async {
    if (!_isFull) {
      _isFull = true;
      lahg.log.add(
        LogLevel.warning,
        'Lahg: refusing requests, $_serving are being answered',
      );
    }
    final response = request.response;
    applySecurityHeaders(response);
    const body = 'Service Unavailable';
    response.statusCode = HttpStatus.serviceUnavailable;
    response.headers
      ..contentType = ContentType('text', 'plain', charset: 'utf-8')
      ..set(HttpHeaders.retryAfterHeader, '1')
      ..set(HttpHeaders.cacheControlHeader, 'no-store')
      ..contentLength = body.length;
    try {
      if (request.method != 'HEAD') response.write(body);
      await response.close();
    } catch (_) {
      // It left, which is as good.
    }
  }

  /// Whether [stop] was called; `/health/ready` then says so.
  bool _draining = false;

  /// Closes the server started by [start]: stops accepting connections (after
  /// `config.drainDelay`, when there is one), waits
  /// for active requests to finish, then runs [onStop] and disposes the
  /// services registered with `lahg.provide`.
  ///
  /// Requests still running after [timeout] ([shutdownTimeout] unless given)
  /// are cut off; [force] does that at once. Dart cannot interrupt a handler,
  /// so one that was cut off runs on — its response just goes nowhere — unless
  /// it watches `context.isCancelled`.
  ///
  /// Safe to call when already stopped, during [start] (it stops the server
  /// that comes up) and twice: every call completes when the server is down,
  /// and a later `force: true` ends the wait of an earlier graceful one.
  Future<void> stop({bool force = false, Duration? timeout}) async {
    final starting = _starting;
    if (starting != null) {
      try {
        await starting;
      } catch (_) {
        return; // never came up; start() reports why
      }
    }
    if (force && !_cutOff.isCompleted) _cutOff.complete();
    if (_stopping != null) return _stopping;

    final server = _server;
    if (server == null) return;
    final stopping = _stopping = _shutDown(server, timeout ?? shutdownTimeout);
    try {
      await stopping;
    } finally {
      _stopping = null;
    }
  }

  Future<void> _shutDown(HttpServer server, Duration timeout) async {
    if (lifecycle.state == LifecycleState.running) {
      lifecycle.transition(LifecycleState.stopping);
    }
    _server = null;
    _draining = true;
    _report('lahg: stopping');
    try {
      if (config.drainDelay > Duration.zero) {
        await Future.any([
          Future<void>.delayed(config.drainDelay),
          _cutOff.future,
        ]);
      }
      // Releases the port and drops idle connections; it does not wait for
      // the active ones, so that is done here.
      await server.close();
      if (_active.isNotEmpty) {
        final expired = Completer<void>();
        final timer = Timer(timeout, expired.complete);
        await Future.any([
          Future.wait(_active.toList()),
          expired.future,
          _cutOff.future,
        ]);
        timer.cancel();
      }
      if (_active.isNotEmpty) {
        lahg.log.add(
          LogLevel.warning,
          'Lahg: stopping with ${_active.length} active requests',
        );
        lahg.cancelRequests();
      }
      await server.close(force: true);
      try {
        await onStop?.call();
      } finally {
        await lahg.dispose();
      }
      if (lifecycle.state == LifecycleState.stopping) {
        lifecycle.transition(LifecycleState.stopped);
      }
    } catch (error, stackTrace) {
      lifecycle.fail(cause: error, stackTrace: stackTrace);
      rethrow;
    }
    _draining = false;
    _report('lahg: stopped');
  }
}
