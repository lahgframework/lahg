/// lahg_render — the browser render runtime: the half of the lahg framework
/// that runs **in the browser** and turns the HTML, CSS and `data-lahg-*`
/// instructions `lahg_compiler` emits into a visual, interactive page
/// (islands, bindings, hypermedia swap, RPC).
///
/// `src/island.dart` holds the pure island engine (attribute contract and
/// expression evaluation, no DOM); `bin/runtime.dart` is the DOM glue,
/// compiled by `src/build.dart` to `build/lahg.js` — the artifact
/// `lahg_server` serves as `/_lahg/runtime.js`.
library;

export 'src/build.dart';
export 'src/hydration.dart';
export 'src/island.dart';
export 'src/reactive.dart';
export 'src/reconcile.dart';
export 'src/service_stub.dart';
