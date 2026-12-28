# Services

How to divide the server side of an application, and how to use any Dart package in it. The
example is the task page of [Components](components.md#a-page-that-talks-to-the-server);
[examples/task_app](../examples/task_app) is a complete application of this kind.

- [Who does what](#who-does-what)
- [The repository](#the-repository)
- [The service](#the-service)
- [Server functions](#server-functions)
- [Putting it together](#putting-it-together)
- [Other packages: Redis](#other-packages-redis)
- [Work that takes long](#work-that-takes-long)
- [Testing](#testing)

## Who does what

| | written in | knows |
|---|---|---|
| page and components | `.lah` | names of server functions, and what is idle, busy, done or failed |
| server functions | Dart | who may call, and what input is valid |
| service | Dart | the rules of the application |
| repository | Dart | SQL |

A click goes down the table and the answer comes back up. Only the first row is sent to the
browser.

The rows are advice. LAHG does not look for classes of these kinds, and a server function
without rules of its own can use the repository directly.

## The repository

`lib/tasks.dart`:

```dart
import 'package:lahg_database/lahg_database.dart';

class Task {
  const Task(this.id, this.title, {required this.done});

  final int id;
  final String title;
  final bool done;

  Map<String, Object?> toJson() => {'id': id, 'title': title, 'done': done};
}

/// The tasks table: SQL and nothing else.
class Tasks extends Repository<Task> {
  Tasks(super.database) : super(table: 'tasks');

  static final Migration migration = Migration.sql('0001_tasks', '''
    CREATE TABLE tasks (
      id INTEGER PRIMARY KEY AUTOINCREMENT,
      title TEXT NOT NULL,
      done INTEGER NOT NULL DEFAULT 0
    );
  ''');

  @override
  Task fromRow(Map<String, Object?> row) =>
      Task(row['id']! as int, row['title']! as String, done: row['done'] == 1);
}
```

`Repository` has `find`, `list`, `count`, `insert`, `update` and `delete`. Add methods with
your own SQL where these do not suffice.

## The service

`lib/task_service.dart`:

```dart
import 'package:lahg_server/lahg_server.dart';

import 'tasks.dart';

/// What the application does with tasks.
class TaskService {
  TaskService(this._tasks);

  final Tasks _tasks;

  Future<List<Task>> list() => _tasks.list(orderBy: 'id');

  Future<Task> add(String title) async {
    if (await _tasks.count({'done': 0}) >= 20) {
      throw ApiException(
        status: 409,
        code: 'too_many_tasks',
        message: 'Finish a task before you add another',
      );
    }
    return _tasks.insert({'title': title});
  }

  Future<void> finish(int id) async {
    await _tasks.update(id, {'done': 1});
  }

  Future<void> remove(int id) async {
    await _tasks.delete(id);
  }
}
```

A service is a class like any other. What it needs comes through the constructor. An
`ApiException` reaches the page as the `error` of the action, with its message; any other
error arrives there without details, and is logged.

## Server functions

`lib/task_functions.dart`:

```dart
import 'package:lahg_server/lahg_server.dart';

import 'task_service.dart';

void taskFunctions(Lahg app) {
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
      'tasks.add',
      access: Access.public,
      input: Field.object({'title': Field.string(min: 1, max: 80, trim: true)}),
      handler: (context, input) async {
        final title = input['title']! as String;
        return (await context.read<TaskService>().add(title)).toJson();
      },
    )
    ..serverFunction(
      'tasks.finish',
      access: Access.public,
      input: id,
      handler: (context, input) =>
          context.read<TaskService>().finish(input['id']! as int),
    )
    ..serverFunction(
      'tasks.remove',
      access: Access.public,
      input: id,
      handler: (context, input) =>
          context.read<TaskService>().remove(input['id']! as int),
    );
}
```

`access` and `input` are checked before the handler runs. `Access.public` lets everybody
call. With accounts use another rule, and ask in the service whether the task belongs to the
caller; see the [README of lahg_server](../packages/lahg_server/README.md).

The name before the dot is a convention. `cycle.query('tasks.list')`,
`cycle.action('tasks.add')` and `reload: ['tasks.list']` mean these names, and the server
[warns](language.md#names-and-options-that-are-wrong) about one it does not have.

## Putting it together

`lib/app.dart`:

```dart
import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';

import 'task_functions.dart';
import 'task_service.dart';
import 'tasks.dart';

LahgServer createApp({int port = 8080, String database = 'data/app.db'}) =>
    LahgServer(
      root: '.',
      port: port,
      views: 'views',
      publicDir: 'public',
      routes: (app) {
        app
          ..provide<Database>((_) async {
            final opened = await SqliteDatabase.open(database);
            await Migrator(opened, [Tasks.migration]).migrate();
            return opened;
          }, dispose: (database) => database.close())
          ..provide<Tasks>((app) => Tasks(app.read<Database>()))
          ..provide<TaskService>((app) => TaskService(app.read<Tasks>()));
        taskFunctions(app);
      },
    );
```

`provide` creates one object for the whole server, in this order, before the first request.
`dispose` runs when the server stops, in reverse. Handlers get the object with
`context.read<TaskService>()`.

One object serves all requests at the same time. Do not keep in its fields what belongs to
one visitor.

## Other packages: Redis

A client of something outside is a service, too. This one uses the
package `redis` from pub.dev.

`lib/visits.dart`:

```dart
import 'package:redis/redis.dart';

/// Counts visits in Redis, so that all processes share one count.
class Visits {
  Visits._(this._connection, this._redis);

  final RedisConnection _connection;
  final Command _redis;

  static Future<Visits> open(String host, int port) async {
    final connection = RedisConnection();
    return Visits._(connection, await connection.connect(host, port));
  }

  Future<int> add(String page) async =>
      await _redis.send_object(['INCR', 'visits:$page']) as int;

  Future<void> close() => _connection.close();
}
```

```dart
app.provide<Visits>(
  (_) => Visits.open('127.0.0.1', 6379),
  dispose: (visits) => visits.close(),
);
```

`provide` waits for the connection. If it fails, the server does not start. This client does
not connect again by itself after the connection is lost; add that before you rely on it. The rest of the
application knows `Visits` and not Redis, so a test can provide another one.

For values that are expensive to compute there is `lahg_cache`; its `CacheStore` can be
implemented with Redis.

## Work that takes long

A `Future` does not make a computation run next to others: while it computes, the server
answers nobody. `Isolate.run` does.

`lib/reports.dart`:

```dart
import 'dart:isolate';

/// Work that keeps a processor busy runs in an isolate of its own, so the
/// server goes on answering.
class Reports {
  Future<Map<String, int>> words(List<String> titles) =>
      Isolate.run(() => _count(titles));
}

Map<String, int> _count(List<String> titles) {
  final counts = <String, int>{};
  for (final title in titles) {
    for (final word in title.toLowerCase().split(' ')) {
      counts[word] = (counts[word] ?? 0) + 1;
    }
  }
  return counts;
}
```

What goes in and out is copied. Give it plain data, as here, and no database, connection or
request. Starting an isolate takes time as well, so use it for work that would noticeably hold
up other requests, not for each query.

The action that waits for it is busy meanwhile, and further actions of the page wait for
their turn.

## Testing

A service needs no server.

`test/task_service_test.dart`:

```dart
import 'package:lahg_database/lahg_database.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:tasks_app/task_service.dart';
import 'package:tasks_app/tasks.dart';
import 'package:test/test.dart';

void main() {
  test('at most twenty tasks are open', () async {
    final database = await SqliteDatabase.memory();
    addTearDown(database.close);
    await Migrator(database, [Tasks.migration]).migrate();
    final service = TaskService(Tasks(database));
    for (var i = 1; i <= 20; i++) {
      await service.add('Task $i');
    }
    await expectLater(service.add('One more'), throwsA(isA<ApiException>()));
    await service.finish(1);
    expect((await service.add('One more')).title, 'One more');
  });
}
```

[Testing](testing.md) shows how to call server functions and test pages.
