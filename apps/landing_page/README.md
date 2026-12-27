# landing_page

The website of [LAHG](https://github.com/lahgframework/lahg): a landing page and the API
documentation, in Indonesian. It is a LAHG application itself.

```console
lahg dev      # run it at http://localhost:8080
lahg test     # run the tests in test/
lahg build    # build for production, into build/
lahg start    # run what was built
```

It uses the packages of this repository, in `packages/`. Run `dart pub get` once after
cloning.

## Changing the text

| Path | What it is |
|---|---|
| `content/landing.json` | the text of the landing page, the 404 page and the interface |
| `content/docs/NN-name.md` | a page of the documentation, served at `/docs/name`; the number gives the order |

Then run

```console
dart run tool/build_content.dart
```

It writes `lib/content.g.dart`, which is compiled into the program, highlights code, puts it into
`components/code.lah` and refuses links between documentation pages that lead nowhere. A test fails when it was forgotten.

A documentation page begins with `title`, `description` and `section`; headings begin at `##`.

## Everything else

| Path | What it is |
|---|---|
| `views/`, `components/`, `styles/` | pages, what they are made of, and how they look |
| `public/` | static files; `site.js` scrolls the list of pages to the current one |
| `lib/app.dart` | props of the pages, and the server function of the demonstration |
| `lib/plugins.dart` | marks pages as Indonesian (`<html lang="id">`) |
| `tool/` | turns `content/` into Dart |
