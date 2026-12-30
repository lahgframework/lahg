# landing_page

The website of [LAHG](https://github.com/lahgframework/lahg): a landing page and a short
guide for developers, in Indonesian. It is a LAHG application itself.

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

The guide is short on purpose: what somebody needs to build an application, one way for each
task, in formal Indonesian. References, plugins and internals stay in `docs/`. A page has a
small example first, then its rules. When something the guide shows changes, change it here as
well as in `docs/`, in the same pull request. No check notices when one was forgotten.

From "Server function" on, the pages build one application out of `lahg create tugas`. Code
below a file name, as `` `lib/app.dart`: ``, replaces that file of the pages before.

`v1.5.1`, `lahg-sdk-1.5.1`, "LAHG 1.5.1" and "versi 1.5.1" have to name the current version;
`tools/check_release.dart` compares them. Write a version of the past without any of that, as in
"sejak 1.0.0".

## Publishing

The website is published to GitHub Pages as plain files, by `.github/workflows/website.yml`:

- with every release, from its tag, so that it describes the version people can install;
- by hand, with "Run workflow" on the page of that workflow, for a correction in between. It
  publishes the branch chosen there, with everything on it that is not released yet.

```console
dart run tool/export_site.dart --base=/lahg    # what the workflow does, into site/
```

`--base` is the folder the website is served from, and left out for a domain of its own. The tool
runs the production build and saves every page that links lead to. It fails when a link leads
nowhere, and when a page needs a server: `rpc()`, `data-lahg-post` and the like cannot work there.
Pages carry their Content-Security-Policy themselves, but GitHub Pages sends no `X-Frame-Options`,
so other websites can show these pages in a frame. Without scripts, the search leads to the list of
all pages.

## Everything else

| Path | What it is |
|---|---|
| `views/`, `components/`, `styles/` | pages, what they are made of, and how they look |
| `public/` | static files |
| `lib/app.dart` | props of the pages |
| `lib/plugins.dart` | marks pages as Indonesian (`<html lang="id">`) |
| `tool/` | turns `content/` into Dart, and the website into files |
