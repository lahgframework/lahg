import 'dart:io';

import 'package:lahg_task_app/app.dart';

Future<void> main() async {
  final environment = Platform.environment;
  // Under `lahg dev` changes are slow on purpose, to see them being busy.
  final delay =
      int.tryParse(environment['TASK_DELAY'] ?? '') ??
      (environment['LAHG_ENV'] == 'development' ? 1000 : 0);
  await createApp(
    database: environment['DATABASE_URL'] ?? 'sqlite:data/tasks.db',
    delay: Duration(milliseconds: delay),
  ).start();
}
