# LAHG v1.7.0

What somebody wrote while signed in does not outlive the sign-out any more, interactive pages
are rendered faster, and the browser loads a little less. There is nothing to change in an
application.

## New

- **Signing out deletes what the browser keeps.** State with `keep: true` that a signed-in
  user wrote goes when the next page is for nobody or for somebody else: after signing out,
  when another user signs in, and when the session has ended. When a server function of the
  open page signs the user out, it goes at once. What was written before signing in stays, so
  a form that asks to sign in first keeps its draft.
  [State that is kept](language.md#state-that-is-kept) has the rules.
- **`LAHG_REQUIRE_BROWSER=1`** makes tests that need Chrome fail where there is none, instead
  of being skipped. Set it in CI. See [testing](testing.md).

## Faster and smaller

Compared with v1.6.0, on one computer with Windows and Chrome:

- A page with 50 interactive components is rendered in about 15 % less time on the server.
  Other pages did not change clearly.
- The script of the browser has 77.1 KB instead of 80.7 KB, compressed. In v1.5.1 it had
  69.4 KB.
- How soon the components are ready did not change clearly.

## Updating

Install the new SDK, write `ref: v1.7.0` for all lahg packages in `pubspec.yaml` and run
`lahg sdk use`. The command and the packages have to be of the same minor version.

Three things can differ:

- Kept state is empty after signing out. An application that emptied it by other means does
  not have to any more.
- An interactive page for a signed-in user has `<meta name="lahg-user">`, and an answer that
  signs somebody in or out the header `X-Lahg-User`. Both have a tag made of the hash of the
  user's id. A test that compares whole pages sees it.
- A page from a shared cache, which has no such tag, counts as one for nobody: what the user
  kept is deleted there. LAHG marks pages for a session as private; this only concerns a
  cache that was told to keep the page of visitors without one.

## Known limitations

- What is kept is deleted by the next page that has the script of the browser. Until then it
  is in the tab, so keep no passwords or card numbers.

What [v1.6.0](release-notes-v1.6.0.md#known-limitations) says of handlers, `cycle.window` and
popovers remains true.

This version was not tested on macOS or in Safari before its release. The
[release page](https://github.com/lahgframework/lahg/releases/tag/v1.7.0) says whether there
is an archive for macOS; without one, install from git there.
