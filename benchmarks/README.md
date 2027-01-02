# Benchmarks

Measures the compiler, the server, the browser runtime, `lahg build` and the pages
it makes, and compares a run with a stored one.

```bash
cd benchmarks
dart pub get
(cd ../packages/lahg_render && dart run bin/build.dart)   # for "hydration"
dart build cli --target bin/benchmark.dart --output build
build/bundle/bin/benchmark --baseline baselines/v2.5.0.json --json out.json
```

Compile it: a program started with `dart run` warms up for longer than most
suites last. Close other programs, and compare only runs of the same computer.

| Suite | What it measures |
|---|---|
| `compiler` | loading applications of 10, 100 and 500 modules: the first time, unchanged, after editing one page's component, after editing a shared one; peak memory |
| `ssr` | rendering one page, without HTTP |
| `memory` | what a renderer keeps after 2100 pages |
| `http` | requests per second and latency of the server as an application starts it |
| `production` | the same the way `lahg start` runs it, with 1, 32 and 128 clients, and clients that have the page already (`304`) |
| `streaming` | time to the first and last byte of a page that waits 40 ms for data |
| `hydration` | islands coming to life in Chrome; size of the browser runtime |
| `build` | `lahg build`: without the cache, unchanged, after edits; size of the output |
| `weight` | what a visitor of `examples/electronic_shop` downloads, as built by `lahg build`: the first page, and five pages with their styles; when Chrome shows the first page and the next one on a slow mobile connection |

Name suites to run only those: `benchmark ssr http`. `hydration` is skipped
without Chrome or the runtime, `build` and `weight` without a Dart SDK. Without
Chrome `weight` has only the sizes. It takes about a minute, `build` two, and the
others four minutes together.

## Comparing

`±` is the noise: the median distance of the samples from their median. A
difference counts when it is larger than the threshold (`--threshold`, 10 % by
default; 2 % for file sizes) and than three times the noise of both runs. Suites
that look slower run a second time, and only what is slower again is a
regression. The exit code is 1 then.

The speed of a computer drifts, so whole runs differ by more than the noise
within them: the same code was once 1.8 times slower half an hour later. To
compare two versions properly, run them alternately (old, new, new, old) and
take the better value of each. If the two runs of one version differ by more than
what you look for, alternate single suites eight times instead (`benchmark ssr`) and
compare the medians. A suite whose code did not change, such as `asset`, shows what
drift alone does. Unpack both versions with `git archive` into folders on the same
drive: from another one the same server answered up to 20 % fewer requests. The
baselines here were made like that.

`--json` writes all metrics with their noise and percentiles, the environment
and, with `--baseline`, the comparison. A baseline is such a file; store the one
of a release in `baselines/`. v0.6.0 had no mode for production, so its
`http.production.*` is the server it had.

CI runs the tests of this package, not the measurements: shared machines vary
too much for the numbers to mean anything.
