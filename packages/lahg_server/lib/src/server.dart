/// The HTTP transport around [Lahg]: binding, configuration and shutdown.
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart';

import 'host.dart';
import 'lahg.dart';
import 'request.dart' show defaultMaxBodyBytes;

/// One-liner HTTP server with automatic routing:
///
/// ```dart
/// await LahgServer(root: 'app', port: 1234).start();
/// ```
///
/// An explicit argument wins over the same setting in `config`, which wins
/// over the default.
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
    Duration? idleTimeout,
    Duration shutdownTimeout = const Duration(seconds: 10),
    FutureOr<void> Function()? onStop,
    bool log = false,
    ServerConfig? config,
  }) : this._(
         LahgHost.current,
         LahgHost.current?.settings() ?? const HostSettings(),
         root: root,
         port: port,
         entry: entry,
         serveStatic: serveStatic,
         exposeErrors: exposeErrors,
         views: views,
         publicDir: publicDir,
         data: data,
         clientRuntime: clientRuntime,
         routes: routes,
         methodOverride: methodOverride,
         maxBodyBytes: maxBodyBytes,
         assetCacheControl: assetCacheControl,
         idleTimeout: idleTimeout,
         shutdownTimeout: shutdownTimeout,
         onStop: onStop,
         log: log,
         config: config,
       );

  LahgServer._(
    this._host,
    HostSettings settings, {
    required Object root,
    required int? port,
    required String entry,
    required bool? serveStatic,
    required bool? exposeErrors,
    required String? views,
    required String? publicDir,
    required PageDataProvider? data,
    required String? clientRuntime,
    required void Function(Lahg routes)? routes,
    required bool methodOverride,
    required int maxBodyBytes,
    required String assetCacheControl,
    required this.idleTimeout,
    required this.shutdownTimeout,
    required this.onStop,
    required this.log,
    required ServerConfig? config,
  }) : port = settings.port ?? port ?? config?.port ?? 8080,
       host = settings.host ?? config?.host ?? '127.0.0.1',
       lahg = Lahg(
         root: settings.root ?? root,
         entry: entry,
         serveStatic: serveStatic ?? config?.serveStatic ?? true,
         exposeErrors:
             settings.exposeErrors ??
             exposeErrors ??
             config?.exposeErrors ??
             false,
         views: views,
         publicDir: publicDir,
         data: data,
         clientRuntime: settings.clientRuntime ?? clientRuntime,
         methodOverride: methodOverride,
         maxBodyBytes: maxBodyBytes,
         assetCacheControl: assetCacheControl,
       ) {
    config?.validate();
    routes?.call(lahg);
  }

  final Lahg lahg;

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
  final Duration? idleTimeout;

  /// How long [stop] waits for requests already being answered.
  final Duration shutdownTimeout;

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

  /// Creates the services registered with `lahg.provide`, binds the port and
  /// serves every page under the root automatically.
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
      // Without `views` the root may be any directory: leave its scan to the
      // first request rather than walking it here.
      if (lahg.views != null) {
        lahg.declaredRoutes;
        for (final conflict in lahg.pageConflicts) {
          stderr.writeln('Lahg warning: $conflict');
        }
      }
      await lahg.initialize();
      final server = await HttpServer.bind(address ?? host, port);
      if (idleTimeout != null) server.idleTimeout = idleTimeout!;
      _server = server;
      _cutOff = Completer<void>();
      server.listen(
        _handle,
        onError: (Object error) =>
            stderr.writeln('Lahg connection error: $error'),
      );
      lifecycle.transition(LifecycleState.running);
      if (log) {
        stdout.writeln(
          'lahg: serving http://${server.address.host}:${server.port}',
        );
      }
      _host?.started(this);
      return server;
    } catch (error, stackTrace) {
      await lahg.dispose();
      lifecycle.fail(cause: error, stackTrace: stackTrace);
      rethrow;
    }
  }

  void _handle(HttpRequest request) {
    final host = _host;
    // Neither ever throws.
    final work = host == null
        ? lahg.serve(request)
        : _serveHosted(host, request);
    _active.add(work);
    work.whenComplete(() => _active.remove(work));
  }

  Future<void> _serveHosted(LahgHost host, HttpRequest request) async {
    try {
      if (await host.handle(request)) return;
    } catch (error, stackTrace) {
      stderr.writeln('Lahg host error: $error\n$stackTrace');
    }
    await lahg.serve(request);
  }

  /// Closes the server started by [start]: stops accepting connections, waits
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
    if (log) stdout.writeln('lahg: stopping');
    try {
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
        stderr.writeln('Lahg: stopping with ${_active.length} active requests');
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
    if (log) stdout.writeln('lahg: stopped');
  }
}
