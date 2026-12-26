# LAHG v1.0.0

The first stable version. It adds what was missing to hand LAHG to somebody: an SDK. The
compiler, the browser runtime and the server are those of [v0.9.0](release-notes-v0.9.0.md),
which was their release candidate. The [migration guide](migration-v1.0.md) is short.

## SDK

One archive per platform, for Linux (x64), Windows (x64) and macOS (Apple silicon), with
the `lahg` command, all packages and the documentation. It needs the Dart SDK, 3.14 or
newer, and no access to the repository.

- `sdk.json` lists version, platform, packages and the SHA-256 of every file;
  `lahg sdk verify` compares. Next to each archive is its own checksum.
- The same source gives the same archive. On macOS that is so for every file but the
  program: Dart writes the random name of a temporary folder into it.
- Projects made with it can be shared: what they commit names the release, not a folder.
  `lahg sdk use` connects a cloned one.
- Each archive is tested by using it: unpack, create, develop, build, run, in a browser.

## Versions

`lahg dev`, `build` and `doctor` say so when packages of different versions are mixed,
instead of failing with errors of the Dart compiler.

## Stability

From here on only a major version breaks what is [stable](api.md#stability).

## License

LAHG is under the [MIT license](../LICENSE). The SDK contains it, and in
`THIRD_PARTY_LICENSES` those of the software its program is compiled from.

## Known limitations

- The programs of the SDK are not signed or notarized.
- There is no archive for Linux on ARM or macOS on Intel; install from git there.
- `dart pub get` still loads the packages LAHG depends on from pub.dev.
- `useEffect` and `useMemo` run on the server only.
- Those of [v0.9.0](release-notes-v0.9.0.md#known-limitations) remain, except for the
  license. Among them: `filter` in a page does not follow the state in the browser, and the
  packages are not on pub.dev.
