/// The production host: runs an application built by `lahg build`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart';

import 'build_assets.dart';
import 'host.dart';
import 'server.dart';

/// What `lahg build` recorded about its output, in `lahg.json`.
class BundleManifest {
  const BundleManifest({
    required this.name,
    required this.executable,
    required this.root,
    this.clientRuntime,
    this.assets,
    this.host,
    this.port,
    this.pluginsApplied = false,
  });

  /// Reads the manifest of the build output in [directory].
  ///
  /// Throws a [ConfigurationError] when there is none, or it is not one this
  /// version can run.
  factory BundleManifest.read(Directory directory) {
    final file = File('${directory.path}/$fileName');
    Never invalid(String why) => throw ConfigurationError(
      '${file.path} $why; run "lahg build" again',
      code: 'LAHG_BUNDLE',
    );
    final Object? json;
    try {
      json = jsonDecode(file.readAsStringSync());
    } on FileSystemException {
      invalid('is missing');
    } on FormatException {
      invalid('is not valid JSON');
    }
    if (json is! Map<String, Object?>) invalid('is not a build manifest');
    if (json['format'] != format) {
      invalid('has format ${json['format']}, expected $format');
    }
    if (json case {
      'name': final String name,
      'executable': final String executable,
      'root': final String root,
    }) {
      return BundleManifest(
        name: name,
        executable: executable,
        root: root,
        clientRuntime: json['clientRuntime'] as String?,
        assets: json['assets'] as String?,
        host: json['host'] as String?,
        port: json['port'] as int?,
        pluginsApplied: json['pluginsApplied'] == true,
      );
    }
    return invalid('is incomplete');
  }

  static const String fileName = 'lahg.json';

  /// Version of the layout described by the manifest.
  static const int format = 1;

  final String name;

  /// Path of the compiled server, relative to the build output.
  final String executable;

  /// Directory of the pages and assets, relative to the build output.
  final String root;

  /// Path of the client runtime, relative to the build output.
  final String? clientRuntime;

  /// Path of the list of static files (see [BuildAssets]), relative to the
  /// build output.
  final String? assets;

  /// Address and port configured at build time, if any.
  final String? host;
  final int? port;

  /// Whether compiler plugins changed the sources and stylesheets in here.
  final bool pluginsApplied;

  Map<String, Object?> toJson() => {
    'format': format,
    'name': name,
    'executable': executable,
    'root': root,
    'clientRuntime': ?clientRuntime,
    'assets': ?assets,
    'host': ?host,
    'port': ?port,
    if (pluginsApplied) 'pluginsApplied': true,
  };
}

/// Entry point of a built application: runs the app's [main] with its files
/// taken from the build output, and stops its server gracefully on `SIGINT`
/// and `SIGTERM`.
///
/// `LAHG_HOST` and `LAHG_PORT` win over what was configured at build time,
/// which wins over what the app passes to [LahgServer]. Failure details are
/// only sent to clients when `LAHG_EXPOSE_ERRORS` asks for it, whatever the
/// app says: a setting left over from development must not leak them.
Future<void> runBundle(Function main, List<String> arguments) async {
  final executable = File(Platform.resolvedExecutable);
  final output = executable.parent.parent;
  final BundleHost host;
  try {
    host = BundleHost(
      output,
      BundleManifest.read(output),
      Platform.environment,
    );
  } on ConfigurationError catch (error) {
    stderr.writeln('lahg: ${error.message}');
    exitCode = 3;
    return;
  }
  host.watchSignals();
  await host.run(() async => runMain(main, arguments));
}

/// Calls an app's [main], which may or may not take the arguments.
FutureOr<void> runMain(Function main, List<String> arguments) async {
  await (main is Function(List<String>) ? main(arguments) : main());
}

/// See [runBundle].
class BundleHost extends LahgHost {
  BundleHost(Directory output, this.manifest, Map<String, String> environment)
    : _path = output.path,
      _environment = environment,
      _config = ServerConfig.fromEnv(environment)..validate(),
      _optimize = CompilerConfig.fromEnv(environment).optimize,
      _assets = manifest.assets == null
          ? null
          : BuildAssets.read(File('${output.path}/${manifest.assets}'));

  final BundleManifest manifest;
  final String _path;
  final Map<String, String> _environment;
  final ServerConfig _config;
  final bool _optimize;
  final BuildAssets? _assets;
  final List<LahgServer> _servers = [];
  bool _created = false;

  @override
  HostSettings settings() {
    // One address cannot be bound twice: a second server keeps its own.
    final first = !_created;
    _created = true;
    final runtime = manifest.clientRuntime;
    return HostSettings(
      host: !first
          ? null
          : _environment.containsKey('LAHG_HOST')
          ? _config.host
          : manifest.host,
      port: !first
          ? null
          : _environment.containsKey('LAHG_PORT')
          ? _config.port
          : manifest.port,
      root: '$_path/${manifest.root}',
      clientRuntime: runtime == null ? null : '$_path/$runtime',
      exposeErrors: _config.exposeErrors,
      // A build is replaced as a whole, never edited.
      watchFiles: false,
      assets: _assets,
      optimize: _optimize,
      pluginsApplied: manifest.pluginsApplied,
      environment: {
        for (final MapEntry(:key, :value) in _environment.entries)
          // Handled above: only the first server gets them.
          if (key != 'LAHG_HOST' && key != 'LAHG_PORT') key: value,
      },
    );
  }

  @override
  void started(LahgServer server) {
    _servers.add(server);
    final http = server.server!;
    final message =
        'lahg: ${manifest.name} is running at '
        '${serverUrl(http.address, http.port)}';
    if (server.lahg.log.isJson) {
      server.lahg.log.add(LogLevel.info, message);
    } else {
      stdout.writeln(message);
    }
  }

  /// Stops the servers on `SIGINT`, `SIGTERM` or, under `lahg start`, when
  /// the tool goes away. A second signal does not wait for open requests.
  void watchSignals() {
    var signals = 0;
    Future<void> stop({bool force = false}) async {
      await Future.wait([
        for (final server in _servers) server.stop(force: force),
      ]);
      exit(exitCode);
    }

    void onSignal(ProcessSignal _) => stop(force: ++signals > 1);
    ProcessSignal.sigint.watch().listen(onSignal);
    // Windows has no SIGTERM to watch.
    if (!Platform.isWindows) ProcessSignal.sigterm.watch().listen(onSignal);
    if (_environment.containsKey(supervisedVariable)) {
      stdin.listen((_) {}, onDone: stop, onError: (_) => stop());
    }
  }

  /// Set by a parent that holds the server's standard input open for as long
  /// as it should run.
  static const String supervisedVariable = 'LAHG_SUPERVISED';
}

/// A URL a browser on this machine can open for a server bound to [address].
String serverUrl(InternetAddress address, int port) {
  final host =
      address.isLoopback ||
          address == InternetAddress.anyIPv4 ||
          address == InternetAddress.anyIPv6
      ? 'localhost'
      : address.type == InternetAddressType.IPv6
      ? '[${address.address}]'
      : address.address;
  return 'http://$host:$port';
}
