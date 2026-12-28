# task_app

A task list on one page. Three components load and change its data with `cycle`, new in
v1.3.0, and know nothing of each other.

```bash
cd examples/task_app
dart pub get
dart run lahg_cli:lahg dev      # http://localhost:8080
dart test
```

The tasks are in `data/tasks.db`, a SQLite database. `DATABASE_URL` names another one. There
are no accounts: everybody who opens the page has the same list. For accounts, see
[library_app](../library_app).

| `cycle` | Used for |
| --- | --- |
| `cycle.state` | the text in the form, the filter, the task that is about to be removed |
| `cycle.query` | the list and the count, asked when the page opens |
| `cycle.action` | adding, finishing and removing |
| `isBusy`, `isSuccess`, `error` | what the buttons say, the message after adding, and errors at their place |
| `reset` | emptying the form and closing the dialog, only after a success |
| `reload` | asking the list and the count again, in whichever component they are |
| `finish.of(task.id)` | a status and an error for each row, so a failed one offers “Try again” |

## Seeing every state

| State | How to get there |
| --- | --- |
| busy | change anything. Under `lahg dev` every change takes one second longer, because SQLite answers too fast to see it. `TASK_DELAY` sets another time in milliseconds, `0` for none |
| busy, two at once | click Finish on two rows; the server gets them one after the other |
| success | add a task: a message appears, the form is empty, and the list and the count follow |
| error in a field | add nothing, or a task that is on the list already |
| error in a row | open the page in two tabs, remove a task in one, click Finish in the other |
| error in the dialog | stop the server and remove a task |

After an error nothing is reset or asked again, so what somebody typed is still there. Tests
and `lahg start` have no delay unless `TASK_DELAY` is set.

## Files

A click goes down this table, and the answer comes back up:

| File | Contents |
| --- | --- |
| [views/index.lah](views/index.lah) | the page |
| [components/](components) | [add_task.lah](components/add_task.lah), [task_count.lah](components/task_count.lah), [task_list.lah](components/task_list.lah) |
| [lib/task_functions.dart](lib/task_functions.dart) | server functions: who may call, and with which input |
| [lib/task_service.dart](lib/task_service.dart) | the rules, such as at most 20 open tasks |
| [lib/tasks.dart](lib/tasks.dart) | the table, its migration and repository |
| [lib/app.dart](lib/app.dart) | puts them together |
