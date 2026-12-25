/// The application's side of `lahg dev`.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/host.dart';
import 'package:lahg_server/lahg_server.dart';

import '../diagnostics/problem.dart';
import 'dev_channel.dart';
import 'protocol.dart';

/// Entry point of the program `lahg dev` generates around the app's [main].
///
/// Reaching it means the application compiled. It then waits to be told to
/// go: until the previous version has released the port, starting would fail.
Future<void> runDevelopment(Function main, List<String> arguments) async {
  final text = Platform.environment[DevSettings.variable];
  if (text == null) {
    stderr.writeln('This program is started by "lahg dev".');
    exitCode = 2;
    return;
  }
  final settings = DevSettings.decode(text);
  final link = _Link(settings.marker);
  final host = DevHost(settings, link.send);

  final go = Completer<void>();
  var stopping = false;
  Future<void> stop() async {
    if (stopping) return;
    stopping = true;
    await host.stop();
    exit(0);
  }

  stdin
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen(
        (line) {
          final message = jsonDecode(line) as Map<String, Object?>;
          switch (message['type']) {
            case 'go':
              if (!go.isCompleted) go.complete();
            case 'stop':
              stop();
            default:
              host.receive(message);
          }
        },
        // The tool is gone, and with it the reason to run.
        onDone: stop,
        onError: (_) => stop(),
      );
  // Ctrl+C reaches this process too; the tool decides what happens.
  ProcessSignal.sigint.watch().listen((_) {});

  link.send({'type': 'compiled'});
  await go.future;

  runZonedGuarded(
    () => host.run(() async {
      await runMain(main, arguments);
      link.send({'type': 'main', 'servers': host.servers.length});
    }),
    (error, stackTrace) {
      if (stopping) return;
      link.send({
        'type': 'failed',
        'message': '$error',
        'stack': '$stackTrace',
        'portInUse': _isPortInUse(error),
        'problem': ?host.problemOf(error)?.toJson(),
      });
      // Without a server there is nothing to keep alive.
      if (host.servers.isEmpty) exit(1);
    },
  );
}

bool _isPortInUse(Object error) =>
    error is SocketException &&
    const {48, 98, 10048}.contains(error.osError?.errorCode);

class _Link {
  _Link(this._marker);

  final String _marker;

  void send(Map<String, Object?> message) =>
      stdout.write('$_marker${jsonEncode(message)}\n');
}

/// Adds the development endpoints to the app's server.
class DevHost extends LahgHost {
  DevHost(this._settings, this._send)
    : _channel = DevChannel(
        client: _settings.client,
        hosts: {?_settings.host?.toLowerCase()},
      );

  final DevSettings _settings;
  final void Function(Map<String, Object?> message) _send;
  final DevChannel _channel;
  final Expando<Set<String>> _rendered = Expando('rendered pages');
  final List<LahgServer> servers = [];
  bool _created = false;

  /// Carries out a command of the tool.
  void receive(Map<String, Object?> message) {
    final pages = (message['pages'] as List?)?.cast<String>();
    switch (message['type']) {
      case 'problems':
        _channel.report([
          for (final problem in message['problems']! as List)
            Problem.fromJson(problem as Map<String, Object?>),
        ]);
      case 'reload':
        _channel.reload(pages);
      case 'css':
        _channel.restyle(pages);
    }
  }

  @override
  HostSettings settings() {
    final first = !_created;
    _created = true;
    return HostSettings(
      // One address cannot be bound twice: a second server keeps its own.
      host: first ? _settings.host : null,
      port: first ? _settings.port : null,
      root: _settings.root,
      clientRuntime: _settings.runtime,
      exposeErrors: true,
    );
  }

  @override
  void started(LahgServer server) {
    servers.add(server);
    final http = server.server!;
    _send({
      'type': 'started',
      'url': serverUrl(http.address, http.port),
      'port': http.port,
      'views': server.lahg.views,
      'public': server.lahg.publicDir,
    });
  }

  @override
  Future<bool> handle(HttpRequest request) => _channel.handle(request);

  @override
  void rendering(LahgContext? context, String file) {
    if (context != null) (_rendered[context] ??= {}).add(file);
  }

  @override
  String document(HttpRequest request, String document) =>
      _channel.inject(document, _rendered[request.context] ?? const {});

  @override
  RouteResult failed(HttpRequest request, Object error, StackTrace trace) =>
      _channel.errorPage([
        problemOf(error) ??
            Problem(kind: ProblemKind.runtime, message: '$error'),
      ]);

  /// [error] with its place in the application's modules, if it has one.
  Problem? problemOf(Object error) {
    final diagnostic = diagnosticOf(error);
    if (diagnostic == null) return null;
    final root = '${LahgRuntime.normalizePath(_settings.root)}/';
    return Problem.of(
      diagnostic,
      display: (path) =>
          path.startsWith(root) ? path.substring(root.length) : path,
    );
  }

  Future<void> stop() async {
    await _channel.close();
    await Future.wait([
      for (final server in servers)
        server.stop(timeout: const Duration(seconds: 3)),
    ]);
  }
}
