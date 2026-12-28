import 'package:lahg_server/lahg_server.dart';

import 'task_service.dart';

/// What components may call: who may, and which input is valid.
///
/// Every change waits for [delay] first. A local database answers in a few
/// milliseconds, too fast to see what a page does while an action is busy.
void taskFunctions(Lahg app, {Duration delay = Duration.zero}) {
  final id = Field.object({'id': Field.integer()});
  app
    ..serverFunction(
      'tasks.list',
      access: Access.public,
      input: Field.nothing(),
      handler: (context, _) async => [
        for (final task in await context.read<TaskService>().list())
          task.toJson(),
      ],
    )
    ..serverFunction(
      'tasks.count',
      access: Access.public,
      input: Field.nothing(),
      handler: (context, _) async {
        final count = await context.read<TaskService>().count();
        return {'open': count.open, 'total': count.total};
      },
    )
    ..serverFunction(
      'tasks.add',
      access: Access.public,
      input: Field.object({'title': Field.string(min: 1, max: 80, trim: true)}),
      handler: (context, input) async {
        await Future<void>.delayed(delay);
        final title = input['title']! as String;
        return (await context.read<TaskService>().add(title)).toJson();
      },
    )
    ..serverFunction(
      'tasks.finish',
      access: Access.public,
      input: id,
      handler: (context, input) async {
        await Future<void>.delayed(delay);
        final id = input['id']! as int;
        return (await context.read<TaskService>().finish(id)).toJson();
      },
    )
    ..serverFunction(
      'tasks.remove',
      access: Access.public,
      input: id,
      handler: (context, input) async {
        await Future<void>.delayed(delay);
        await context.read<TaskService>().remove(input['id']! as int);
        return null;
      },
    );
}
