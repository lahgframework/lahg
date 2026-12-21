# lahg_client

The **client runtime** for [lahg](../../) — the browser half of the framework,
written **100% in Dart** (`package:web` + `dart:js_interop`) and compiled to JS
by the Dart SDK. There is no hand-written JavaScript in the framework: sources
are Dart, `build/lahg.js` is a build artifact, exactly like Sass → CSS.

```bash
dart run build.dart            # build build/lahg.js (skips when fresh)
dart run build.dart --force    # always rebuild
dart analyze .
dart run test/test.dart
```

## What it does

`lahg_server` serves the compiled artifact at `/_lahg/runtime.js` and injects

```html
<script defer src="/_lahg/runtime.js"></script>
```

into any rendered document containing a `data-lahg-` marker. Pages without
markers — the majority — never load it.

Once loaded, the runtime turns declarative attributes into fetch-and-swap
interactions:

| Attribute | Meaning |
| --- | --- |
| `data-lahg-get="url"` | GET `url` and swap the response in |
| `data-lahg-post="url"` | POST (form body serialized as `x-www-form-urlencoded`) |
| `data-lahg-put="url"` / `data-lahg-patch="url"` / `data-lahg-delete="url"` | other methods, same machinery |
| `data-lahg-target="#sel"` | element receiving the swap (default: the element itself) |
| `data-lahg-swap="outerHTML"` | `outerHTML` (default), `innerHTML` or `beforeend` |
| `data-lahg-on="click"` | trigger event (default: `click`, `submit` for forms) |
| `data-lahg-confirm="Yakin?"` | `window.confirm` before sending |
| `data-lahg-loading="cls"` | class added to the target while in flight |

The pipeline:

1. click/submit/change is delegated from `document`,
2. the nearest ancestor carrying a `data-lahg-*` method decides the URL,
   method, target and swap mode,
3. the request goes out with the `X-Lahg: 1` header; a `303` from the server
   is followed **inside the runtime**,
4. the final document is parsed with `DOMParser` and only the target node is
   replaced — routing and rendering on the server stay untouched,
5. swaps are serialized (one at a time), so concurrent clicks cannot
   interleave.

**Progressive enhancement**: everything above is optional. Without JavaScript
the same markup posts normally and the server answers with a full-page
redirect (Post/Redirect/Get) — one set of handlers, both modes.

## Building

```bash
dart compile js -O4 -o build/lahg.js bin/runtime.dart
```

...which is exactly what `ClientRuntime` runs for you:

```dart
import 'package:lahg_client/lahg_client.dart';

final runtime = ClientRuntime();
final result = await runtime.ensureBuilt();   // no-op when fresh
print('${result.bytes} raw / ${result.gzipBytes} gzip');

// Wire it into the server:
await LahgServer(root: 'app', clientRuntime: runtime.artifact.path).start();
```

* **Staleness** is mtime-based: the artifact is rebuilt when any `bin/`,
  `lib/` or pubspec file is newer than `build/lahg.js`.
* `build/lahg.js` is **git-ignored** — sources are the truth, the artifact is
  reproducible on any machine with the Dart SDK.
* The size gate (enforced in tests) is **150 KB gzipped**; the current build
  is comfortably below it (~27 KB gzip).
