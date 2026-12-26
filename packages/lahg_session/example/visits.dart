import 'dart:io';

import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_session/lahg_session.dart';

const visits = SessionKey<int>('visits');

LahgServer build({int port = 8080, Directory? root}) => LahgServer(
  root: root ?? Directory.systemTemp.createTempSync('visits_'),
  port: port,
  plugins: PluginRegistry(environment: Platform.environment)
    ..register(SessionPlugin()),
  routes: (app) => app.get(
    '/',
    handler: (request, _) async {
      final session = request.context.session;
      final count = (session.read(visits) ?? 0) + 1;
      await session.write(visits, count);
      return TextResult('Visit number $count');
    },
  ),
);

Future<void> main() async {
  final server = await build().start();
  print('http://localhost:${server.port}');
}
