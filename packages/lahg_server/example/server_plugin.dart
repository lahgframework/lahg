import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

/// Counts requests, tells how long each took, and shows both on a page.
///
///     dart run example/server_plugin.dart
class Metrics extends LahgPlugin with ServerPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'example.metrics',
    version: '1.0.0',
    description: 'Counts requests.',
  );

  @override
  PluginConfigSchema get configSchema => const PluginConfigSchema({
    'path': PluginSetting.string(defaultValue: '/metrics'),
  });

  @override
  void install(ServerExtensions server) => server
    ..provide<Counters>((app) => Counters())
    ..onRequest(
      (request) => request.context.state['clock'] = Stopwatch()..start(),
    )
    ..onResponse((request) {
      final context = request.context;
      final status = request.response.statusCode;
      context.read<Counters>().add(status);
      if (context.state['clock'] case final Stopwatch clock) {
        request.response.headers.set(
          'Server-Timing',
          'total;dur=${clock.elapsedMicroseconds / 1000}',
        );
      }
    })
    ..route(
      config.string('path'),
      handler: (request, _) =>
          JsonResult(request.context.read<Counters>().byStatus),
    );

  @override
  void onStop(Lahg app) => print('answered ${app.read<Counters>().total}');
}

class Counters {
  final Map<String, int> byStatus = {};

  int get total => byStatus.values.fold(0, (sum, count) => sum + count);

  void add(int status) =>
      byStatus.update('$status', (count) => count + 1, ifAbsent: () => 1);
}

LahgServer build({int port = 8080}) => LahgServer(
  root: Directory.systemTemp.createTempSync('metrics_'),
  port: port,
  plugins: PluginRegistry()..register(Metrics()),
  routes: (app) =>
      app.get('/', handler: (request, _) => TextResult('Look at /metrics')),
);

Future<void> main() async {
  final http = await build().start();
  print('http://localhost:${http.port}');
}
