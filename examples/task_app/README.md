# task_app

A task list, and a page for each task. Three components load and change the data of the list
with `cycle`, and know nothing of each other. The navigation is new in v1.4.0; what
`keep` does, in v1.5.0.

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
| `cycle.state` | the text in the form, which `keep` has there again after a look at another page, and the task that is about to be removed |
| `cycle.query` | the list and the count, asked when the page opens |
| `cycle.action` | adding, finishing and removing |
| `isBusy`, `isSuccess`, `error` | what the buttons say, the message after adding, and errors at their place |
| `reset` | emptying the form and closing the dialog, only after a success |
| `reload` | asking the list and the count again, in whichever component they are |
| `open` | going back to the list after a task was removed on its own page, only after a success |
| `cycle.navigator.setQuery` | the filter, in the address as `/?show=open`: it survives a reload, and is still there when somebody comes back from a task |
| `cycle.navigator.back` | the way back from a task to the list as it was |
| `finish.of(task.id)` | a status and an error for each row: it shows “Done” from the click on, and offers “Try again” when that failed |

[styles/site.css](styles/site.css) lets one page fade into the next with `@view-transition`.

## Seeing every state

| State | How to get there |
| --- | --- |
| busy | change anything. Under `lahg dev` every change takes one second longer, because SQLite answers too fast to see it. `TASK_DELAY` sets another time in milliseconds, `0` for none |
| busy, two at once | click Finish on two rows. Both say “Done” at once, in grey until the server has them; it gets them one after the other |
| success | add a task: a message appears, the form is empty, and the list and the count follow |
| error in a field | add nothing, or a task that is on the list already |
| error in a row | open the page in two tabs, remove a task in one, click Finish in the other: “Done” goes away again |
| error in the dialog | stop the server and remove a task |

A title in the list is a link and not `cycle.navigator.to`: that works without a script, and
opens in a new tab.

After an error nothing is reset or asked again, so what somebody typed is still there. Tests
and `lahg start` have no delay unless `TASK_DELAY` is set.

## Files

A click goes down this table, and the answer comes back up:

| File | Contents |
| --- | --- |
| [views/index.lah](views/index.lah), [views/task.lah](views/task.lah) | the list at `/`, and a task at `/tasks/:id`; [views/404.lah](views/404.lah) when there is none |
| [components/](components) | [add_task.lah](components/add_task.lah), [task_count.lah](components/task_count.lah), [task_list.lah](components/task_list.lah), [task_details.lah](components/task_details.lah), and [layout.lah](components/layout.lah) around both pages |
| [lib/task_functions.dart](lib/task_functions.dart) | server functions: who may call, and with which input |
| [lib/task_service.dart](lib/task_service.dart) | the rules, such as at most 20 open tasks |
| [lib/tasks.dart](lib/tasks.dart) | the table, its migration and repository |
| [lib/app.dart](lib/app.dart) | puts them together, and gives `/tasks/:id` its task |
