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
  data: (page, params, query) async => switch (page) {
    'views/task.lah' => {'task': (await _task(params['id']!)).toJson()},
    _ => const {},
  },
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

/// The task of `/tasks/:id`. Without one the page is `views/404.lah`.
Future<Task> _task(String id) async {
  final number = int.tryParse(id);
  final task = number == null
      ? null
      : await LahgContext.current!.read<TaskService>().find(number);
  return task ?? (throw NotFoundException());
}
