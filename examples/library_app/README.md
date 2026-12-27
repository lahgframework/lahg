# library_app

Reading lists with accounts: every official package in one application, and a plugin of
its own.

```bash
cd examples/library_app
dart pub get
dart run lahg_cli:lahg dev      # or build, then start with APP_SECRET set
dart test
```

It uses SQLite in `data/`. `DATABASE_URL` names another database; for PostgreSQL also
add `lahg_database_postgres` and call `PostgresDatabase.register()` in
[bin/server.dart](bin/server.dart). In production `APP_SECRET` has to be set.

| Package | Used for |
| --- | --- |
| `lahg_db` | the database, opened and migrated by its plugin: [lib/plugins.dart](lib/plugins.dart), [lib/books.dart](lib/books.dart) |
| `lahg_session`, `lahg_auth` | signing in and out, and the guard in front of `/books` |
| `lahg_validation` | the rules in [lib/app.dart](lib/app.dart), for plain forms and server functions |
| `lahg_forms` | adding a book: [components/new-book.lah](components/new-book.lah) |
| `lahg_ui` | everything one sees |
| `lahg_cache` | the number of books on the home page |
| `lahg_testing` | [test/app_test.dart](test/app_test.dart) |

[lib/house_rules.dart](lib/house_rules.dart) is a compiler and build plugin: it refuses
`<button>` outside of `lahg_ui` and writes `robots.txt`.

`integration_test/test/ecosystem_test.dart` builds it for production and uses that build
in Chrome.
