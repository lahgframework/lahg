import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';

import 'task_functions.dart';
import 'task_service.dart';
import 'tasks.dart';

/// Builds the application. [database] says where the tasks are kept, and
/// [delay] how long every change takes on top.
LahgServer createApp({
  required String database,
  Object root = '.',
  int port = 8080,
  String? clientRuntime,
  Duration delay = Duration.zero,
}) => LahgServer(
  root: root,
  port: port,
  views: 'views',
  publicDir: 'public',
  clientRuntime: clientRuntime,
  routes: (app) {
    app
      ..use(securityHeaders(contentSecurityPolicy: hydrationSafeCsp))
      ..provide<Database>((_) async {
        final opened = Database.connect(database);
        await Migrator(opened, [Tasks.migration]).migrate();
        return opened;
      }, dispose: (database) => database.close())
      ..provide<TaskService>((app) => TaskService(Tasks(app.read<Database>())));
    taskFunctions(app, delay: delay);
  },
);
