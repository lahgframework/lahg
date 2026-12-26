/// Extending the server.
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart';

import 'lahg.dart';
import 'middleware.dart';
import 'routing/route.dart';

/// Looks at a request, or at the answer that is about to be sent.
typedef RequestHook = void Function(HttpRequest request);

/// What a [ServerPlugin] can add to an application.
///
/// Everything added here goes away when the server stops, and is added again
/// when it starts once more.
abstract interface class ServerExtensions {
  /// Whether the application runs in production.
  bool get isProduction;

  /// Runs [middleware] around every request, before the application's own.
  /// Plugins that start first wrap the others.
  ///
  /// Everything the framework itself does for safety — security headers, body
  /// limits, time limits — has happened before, or happens anyway.
  void use(LahgMiddleware middleware);

  /// Adds a route, asked only for what the application has no route, page or
  /// static file for: an application replaces the page of a plugin by having
  /// one at the same address. Among the routes of plugins the more specific
  /// pattern wins. All middleware of the application runs around them.
  ///
  /// Throws when another plugin has a route for the same requests, and for
  /// addresses below `/_lahg`, which belong to the framework.
  void route(
    String pattern, {
    Set<String> methods,
    required RouteHandler handler,
    List<LahgMiddleware> middleware,
    Map<String, Object?> metadata,
  });

  /// Provides a service, like `Lahg.provide`. The application's services are
  /// created after those of plugins and can use them.
  void provide<T extends Object>(
    FutureOr<T> Function(Lahg app) create, {
    FutureOr<void> Function(T service)? dispose,
  });

  /// Calls [hook] for each request, before any middleware.
  ///
  /// It can only look, and leave something in `request.context.state`. To
  /// answer a request, or to wait for something, take [use].
  void onRequest(RequestHook hook);

  /// Calls [hook] right before the answer is sent: the status is decided, and
  /// headers can still be changed.
  ///
  /// Covers pages, route results, static files and error answers. Not
  /// covered is what a handler writes to `request.response` by itself. When
  /// producing an answer fails half way, the hook runs again for the error
  /// that is sent instead.
  void onResponse(RequestHook hook);

  /// Handles failures the application's own `onError` handlers left alone.
  void onError(LahgErrorHandler handler);
}

/// A plugin that takes part in answering requests.
///
/// ```dart
/// class ResponseTime extends LahgPlugin with ServerPlugin {
///   @override
///   PluginInfo get info => const PluginInfo(
///     id: 'acme.response-time',
///     version: '1.0.0',
///     description: 'Tells how long an answer took.',
///   );
///
///   @override
///   void install(ServerExtensions server) => server
///     ..onRequest((request) =>
///         request.context.state['clock'] = Stopwatch()..start())
///     ..onResponse((request) {
///       final clock = request.context.state['clock'];
///       if (clock is! Stopwatch) return;
///       request.response.headers
///           .set('X-Response-Time', '${clock.elapsedMilliseconds}ms');
///     });
/// }
/// ```
mixin ServerPlugin on LahgPlugin {
  @override
  Set<ExtensionPoint> get extensionPoints => {
    ...super.extensionPoints,
    ExtensionPoint.server,
  };

  /// Adds what the plugin has to offer. Runs each time the server starts,
  /// after [initialize] and before any service is created.
  void install(ServerExtensions server);

  /// Everything is ready and the server is about to accept connections.
  FutureOr<void> onStart(Lahg app) {}

  /// The last request was answered; services are still there.
  FutureOr<void> onStop(Lahg app) {}
}
