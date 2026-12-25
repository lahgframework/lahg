/// The server of an application that has none.
library;

import 'dart:io';

import 'package:lahg_server/host.dart';
import 'package:lahg_server/lahg_server.dart';

import '../diagnostics/problem.dart';
import 'dev_channel.dart';

/// Answers on the application's port while it cannot run, with what is wrong
/// with it. It is a [LahgServer] that never gets to its own routes.
class FallbackServer {
  FallbackServer._(this._host, this._server);

  static Future<FallbackServer> start({
    required String folder,
    required String client,
    required int port,
    required List<Problem> problems,
    String? host,
  }) async {
    final channel = DevChannel(client: client, hosts: {?host?.toLowerCase()})
      ..report(problems);
    final tool = _FallbackHost(channel, host, port);
    final server = tool.run(() => LahgServer(root: folder));
    await tool.run(server.start);
    return FallbackServer._(tool, server);
  }

  final _FallbackHost _host;
  final LahgServer _server;

  int get port => _server.server!.port;

  String get url => serverUrl(_server.server!.address, port);

  void report(List<Problem> problems) => _host.channel.report(problems);

  Future<void> close() async {
    await _host.channel.close();
    await _server.stop(timeout: const Duration(seconds: 1));
  }
}

class _FallbackHost extends LahgHost {
  _FallbackHost(this.channel, this._address, this._port);

  final DevChannel channel;
  final String? _address;
  final int _port;

  @override
  HostSettings settings() => HostSettings(host: _address, port: _port);

  @override
  Future<bool> handle(HttpRequest request) async {
    if (await channel.handle(request)) return true;
    final accept = request.headers.value(HttpHeaders.acceptHeader) ?? '*/*';
    final page = accept.contains('text/html');
    await (page
            ? channel.errorPage(channel.problems)
            : TextResult(
                channel.problems.map((p) => p.describe()).join('\n\n'),
                status: HttpStatus.internalServerError,
              ))
        .write(request);
    await request.response.close();
    return true;
  }

  @override
  String document(HttpRequest request, String document) =>
      channel.inject(document, const []);
}
