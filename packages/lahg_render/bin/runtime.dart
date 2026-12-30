/// The lahg client runtime — hypermedia for lahg pages.
///
/// Every line is Dart. `dart compile js` turns this file into `build/lahg.js`,
/// which `lahg_server` serves as [runtimeUrl] and injects into every page that
/// carries a `data-lahg-*` marker. Pages without a marker never load it, and
/// pages that load it but lose it still work: every interaction degrades to a
/// plain Post/Redirect/Get navigation.
///
/// The contract it implements (the server writes these attributes, this file
/// obeys them):
///
/// | attribute | meaning |
/// |---|---|
/// | `data-lahg-get/post/put/patch/delete` | request URL + method |
/// | `data-lahg-target` | CSS selector of the node to swap |
/// | `data-lahg-swap` | `outerHTML` (default), `innerHTML`, `beforeend` |
/// | `data-lahg-on` | triggering event (default: form→submit, field→change, else click); a JSON object instead marks an **island** event binding |
/// | `data-lahg-confirm` | `window.confirm` message shown before sending |
/// | `data-lahg-loading` | `false` disables the busy state for this element |
/// | `data-lahg-island` | island root; its id keys the live state |
/// | `data-lahg-state` | serialised initial state of the island |
/// | `data-lahg-update` | state key → expression evaluated on update; `"blur form"` updates `form` on `blur` only |
/// | `data-lahg-rpc` | event → `{action, args}`: POST `/_lahg/rpc/<action>`, apply the returned state; `data`, `error` and `busy` name state keys for the outcome |
/// | `data-lahg-go` | event → `{method, address, values}`: opens another page of the site; `method` is `to`, `replace`, `back` or `setQuery` |
/// | `data-lahg-run` | event → the steps of a handler that does several of these, or some under a condition |
/// | `data-lahg-events` | the events of its handlers that not every page listens to |
/// | `data-lahg-ref` | name under which steps, listeners and timers find the element |
/// | `data-lahg-window` | on an island: state key → what of the window it follows |
/// | `data-lahg-props` | on an island inside of another one: state key → what it stands for there, state or an item of a list; the two are kept in step |
/// | `data-lahg-first` | on an island in a template: state key → expression for its first value |
/// | `data-lahg-listen` | list of `{on, keys, inside, outside, when, steps}`: events of the whole page |
/// | `data-lahg-timers` | list of `{after or every, when, steps}` |
/// | `data-lahg-drag` | on a `draggable` element: the text that dragging it brings |
/// | `data-lahg-bind` | expression rendered as the element's text |
/// | `data-lahg-value` | expression rendered as the field's value |
/// | `data-lahg-class` | expression rendered as the element's class |
/// | `data-lahg-attrs` | attribute name → expression |
/// | `data-lahg-modal` | on a `<dialog>` with a bound `open`: modal |
/// | `data-lahg-scroll-to` | scrolls the element to the first item in it with this CSS selector, once |
/// | `data-lahg-copy` | a click copies the text of the nearest element with this CSS selector |
/// | `data-lahg-copied/uncopied` | what the `role="status"` next to it says afterwards |
///
/// An explicit `data-lahg-get/post/...` action always wins over an island
/// update on the same element: hypermedia pages keep behaving exactly as
/// before islands existed. An `rpc()` binding wins over a local update of
/// the same event — the server decides the state, the client never guesses.
/// The expression grammar itself lives in
/// `package:lahg_render/src/island.dart` (pure Dart, no DOM).
library;

import 'package:lahg_render/src/browser/islands.dart';
import 'package:lahg_render/src/browser/page.dart';

export 'package:lahg_render/src/browser/islands.dart'
    show disposeAllIslands, disposeIsland;

/// URL `lahg_server` serves this runtime from.
const String runtimeUrl = '/_lahg/runtime.js';

/// Starts the runtime with everything in one script, as `lahg dev` and
/// `dart run build.dart` use it. `lahg build` compiles
/// `bin/runtime_split.dart` instead.
void main() {
  startPage(islandLayer);
  bindIslands();
}
