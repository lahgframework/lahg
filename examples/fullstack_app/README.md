# fullstack_app

Notes with accounts: server-rendered pages, an island calling server functions,
a REST API, sessions and a database.

```bash
# from the repository root
(cd examples/fullstack_app && dart pub get)
dart run examples/fullstack_app/bin/main.dart
```

It uses SQLite in `examples/fullstack_app/data`; set `DATABASE_URL=postgres://...` for
PostgreSQL. Other variables: `PORT` (8080) and `APP_SECRET`, which production
must set.

| File | Contents |
| --- | --- |
| [lib/app.dart](lib/app.dart) | services, middleware, accounts, server functions, REST API |
| [lib/notes.dart](lib/notes.dart) | the model, its migration and repository |
| [views/index.lah](views/index.lah) | the page |
| [components/notes.lah](components/notes.lah) | the island |

`integration_test/test/fullstack_test.dart` drives it in Chrome on both databases.
