/// The seam between an application and the tool that runs it.
library;

import 'dart:async';
import 'dart:io';

import 'build_assets.dart';
import 'context.dart';
import 'routing/route.dart';
import 'server.dart';

/// Settings a [LahgHost] imposes on a server; `null` keeps the app's own.
class HostSettings {
  const HostSettings({
    this.host,
    this.port,
    this.root,
    this.clientRuntime,
    this.exposeErrors,
    this.watchFiles,
    this.assets,
    this.optimize,
    this.pluginsApplied = false,
    this.environment = const {},
  });

  /// Address to bind.
  final String? host;

  /// TCP port to bind.
  final int? port;

  /// Directory holding the pages, modules and assets.
  final String? root;

  /// Path of the compiled client runtime.
  final String? clientRuntime;

  /// Whether error responses repeat the failure message.
  final bool? exposeErrors;

  /// Whether requests see changes to the app's files.
  final bool? watchFiles;

  /// The static files of a production build.
  final BuildAssets? assets;

  /// Whether modules are simplified before they run.
  final bool? optimize;

  /// Whether compiler plugins changed the sources and stylesheets already,
  /// when the application was built.
  final bool pluginsApplied;

  /// `LAHG_*` variables that win over what the app configures (see
  /// `ServerConfig.fromEnv`).
  final Map<String, String> environment;
}

/// Runs an application and takes part in its server.
///
/// A host is bound to a zone: every [LahgServer] created inside [run] reports
/// to it. That lets a command line flag decide the port of an app that names
/// its own, and lets development tooling answer its endpoints, without a line
/// of tooling in the app. Without a host — the normal case — nothing here is
/// ever called.
abstract class LahgHost {
  const LahgHost();

  /// The host of the current zone, or `null`.
  static LahgHost? get current => Zone.current[LahgHost] as LahgHost?;

  /// Runs [body] — an app's `main` — under this host.
  R run<R>(R Function() body) => runZoned(body, zoneValues: {LahgHost: this});

  /// Settings for the server that is being created. Called once for each.
  HostSettings settings() => const HostSettings();

  /// [server] accepts connections.
  void started(LahgServer server) {}

  /// Offered every request before the app sees it, its middleware included.
  ///
  /// Returns `true` when it was answered here (or taken over, as a WebSocket
  /// is).
  FutureOr<bool> handle(HttpRequest request) => false;

  /// A page [file], relative to the app root, is about to be rendered for the
  /// request of [context].
  void rendering(LahgContext? context, String file) {}

  /// Last word on an HTML [document] answering [request].
  String document(HttpRequest request, String document) => document;

  /// Answers an unexpected failure that would become the app's `500` page.
  /// `null` leaves it to the app.
  FutureOr<RouteResult?> failed(
    HttpRequest request,
    Object error,
    StackTrace stackTrace,
  ) => null;
}
