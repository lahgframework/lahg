# LAHG v1.0.1

Corrections. Nothing has to change in an application, but builds with `--strict` may now
fail for something that did nothing before.

## State behind hooks

These showed what the server had rendered and did not change in the browser, or their
buttons did nothing. They work now:

- constants made of state, `const total = price * count`, and `useMemo`,
- `useReducer`, also with constants and `if` in the reducer,
- `useContext`, also when its value is an object with a setter,
- hooks of your own that return an object, a list or a function, used any number of times,
- `setCount((count) => count + 1)`,
- `isBusy` and `isError` of `cycle.query`.

## No silence

What still cannot work in the browser is reported as LAHG2001, now with its place in the
source: by `lahg analyze`, `lahg build`, `lahg dev` and the editor. With `--strict` it fails
the build.

| Reported | Write instead |
|---|---|
| `useEffect` that changes the state | compute the value, or change it in the handler |
| `if (open) return <A />;` | `return <div>{open ? <A /> : <B />}</div>;` |
| `let label = 'a'; if (open) label = 'b';` | `const label = open ? 'b' : 'a';` |
| `setBusy(true); rpc('save', { note });` | `rpc('save', { note }, { busy: setBusy });` |

`analyze` and `build` try the pages without their data. What only shows up with data is
reported by `lahg dev` and by tests with `renderComponent`.

## Versions

- `lahg dev`, `build` and `doctor` stop when `pubspec.yaml` names a release of another minor
  version than the installed one. An SDK hid that before.
- `lahg --version` names the installed Dart SDK.

## Updating

Install the new SDK, write `ref: v1.0.1` in `pubspec.yaml` and run `lahg sdk use`.

## Known limitations

- There is no archive for macOS yet, and this version was not tested on macOS or in Safari.
  Install v1.0.1 from git there, or keep v1.0.0.
- Effects do not run in the browser. There is no timer and no access to `document`.
- `filter`, `sort` and other methods that take a function do not follow the state.
- Rendering a component with state on the server takes about a fifth longer than in v1.0.0:
  8 µs each on the computer where this was measured. Other pages are as fast as before.
- Those of [v1.0.0](release-notes-v1.0.0.md#known-limitations) remain otherwise.
