import 'package:lahg_server/lahg_server.dart';

import 'tasks.dart';

/// The rules of the application. An [ApiException] reaches the page as the
/// `error` of the action that was refused.
class TaskService {
  TaskService(this._tasks);

  static const int maxOpen = 20;

  final Tasks _tasks;

  Future<List<Task>> list() => _tasks.list(orderBy: 'id');

  Future<Task?> find(int id) => _tasks.find(id);

  Future<({int open, int total})> count() async =>
      (open: await _tasks.count({'done': 0}), total: await _tasks.count());

  Future<Task> add(String title) async {
    if (await _tasks.count({'done': 0}) >= maxOpen) {
      throw ApiException(
        status: 409,
        code: 'too_many_tasks',
        message: 'Finish a task before you add another',
      );
    }
    if (await _tasks.count({'done': 0, 'title': title}) > 0) {
      throw ApiException(
        status: 409,
        code: 'task_exists',
        message: '“$title” is on the list already',
      );
    }
    return _tasks.insert({'title': title});
  }

  Future<Task> finish(int id) async {
    final task = await _tasks.update(id, {'done': 1});
    if (task != null) return task;
    // Somebody else removed it while this page still showed it.
    throw ApiException(
      status: 404,
      code: 'task_gone',
      message: 'This task is not there any more',
    );
  }

  /// Not an error for a task that is gone: that is what was asked for.
  Future<void> remove(int id) => _tasks.delete(id);
}
