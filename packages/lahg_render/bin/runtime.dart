/// The lahg client runtime â€” hypermedia for lahg pages.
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
/// | `data-lahg-on` | triggering event (default: formâ†’submit, fieldâ†’change, else click); a JSON object instead marks an **island** event binding |
/// | `data-lahg-confirm` | `window.confirm` message shown before sending |
/// | `data-lahg-loading` | `false` disables the busy state for this element |
/// | `data-lahg-island` | island root; its id keys the live state |
/// | `data-lahg-state` | serialised initial state of the island |
/// | `data-lahg-update` | state key â†’ expression evaluated on update |
/// | `data-lahg-rpc` | event â†’ `{action, args}`: POST `/_lahg/rpc/<action>`, apply the returned state; `data`, `error` and `busy` name state keys for the outcome |
/// | `data-lahg-bind` | expression rendered as the element's text |
/// | `data-lahg-value` | expression rendered as the field's value |
/// | `data-lahg-class` | expression rendered as the element's class |
/// | `data-lahg-attrs` | attribute name â†’ expression |
///
/// An explicit `data-lahg-get/post/...` action always wins over an island
/// update on the same element: hypermedia pages keep behaving exactly as
/// before islands existed. An `rpc()` binding wins over a local update of
/// the same event â€” the server decides the state, the client never guesses.
/// The expression grammar itself lives in
/// `package:lahg_render/src/island.dart` (pure Dart, no DOM).
library;

import 'dart:convert';
import 'dart:js_interop';

import 'package:lahg_render/src/hydration.dart';
import 'package:lahg_render/src/island.dart';
import 'package:lahg_render/src/reactive.dart';
import 'package:lahg_render/src/reconcile.dart';
import 'package:lahg_render/src/service_stub.dart';
import 'package:web/web.dart';

/// URL `lahg_server` serves this runtime from.
const String runtimeUrl = '/_lahg/runtime.js';

/// Prefix of the RPC doors on the server: `POST /_lahg/rpc/<action>`.
const String rpcPrefix = '/_lahg/rpc/';

/// Header carried by every request issued from here, so the server can tell
/// a runtime request from a plain navigation.
const String runtimeHeader = 'X-Lahg';

/// `data-lahg-<method>` attributes, in resolution order.
const List<String> _actions = <String>[
  'data-lahg-get',
  'data-lahg-post',
  'data-lahg-put',
  'data-lahg-patch',
  'data-lahg-delete',
];

const String _prefix = 'data-lahg-';

/// Elements carrying any action attribute.
const String _selector =
    '[data-lahg-get],[data-lahg-post],[data-lahg-put],[data-lahg-patch],[data-lahg-delete]';

/// Input types a browser never submits (and `file`, whose contents a fetch
/// body cannot carry).
const Set<String> _unsubmitted = <String>{
  'submit',
  'button',
  'reset',
  'image',
  'file',
};

/// Elements that accept a `disabled` attribute while a request is in flight.
const Set<String> _disableable = <String>{
  'button',
  'input',
  'select',
  'textarea',
  'fieldset',
};

/// Serial queue â€” one request at a time, so two rapid clicks can never
/// interleave their swaps and leave the DOM showing the older response last.
Future<void> _pending = Future<void>.value();

void main() {
  // Initialize the ServiceStub fetch implementation for imperative calls.
  setFetchImpl(_browserFetch);

  document.addEventListener('click', _onClick.toJS);
  document.addEventListener('submit', _onSubmit.toJS);
  document.addEventListener('change', _onChange.toJS);
  document.addEventListener('input', _onInput.toJS);
  _bindIslands();
}

/// Browser fetch implementation for ServiceStub.
/// Returns {status, body} from the response.
Future<Map<String, Object>> _browserFetch(
  String url,
  Map<String, Object> init,
) async {
  final method = init['method'] as String? ?? 'GET';
  final headers = init['headers'] as Map<String, String>? ?? <String, String>{};
  final body = init['body'] as String?;

  final response = await _request(url, method, headers: headers, body: body);
  final text = (await response.text().toDart).toDart;
  return <String, Object>{'status': response.status, 'body': text};
}

/// Header (and `<meta name="lahg-csrf">`) carrying the CSRF token of the
/// visitor's session; absent for visitors without one.
const String _csrfHeader = 'X-Lahg-CSRF';

String? _csrfToken = document
    .querySelector('meta[name="lahg-csrf"]')
    ?.getAttribute('content');

/// Every request of the runtime goes through here: it sends the CSRF token
/// and takes over a new one the server hands out after signing in or out.
///
/// The token stays on this site: another origin neither gets it nor can
/// replace it.
Future<Response> _request(
  String url,
  String method, {
  Map<String, String> headers = const <String, String>{},
  String? body,
}) async {
  final local = URL(url, document.baseURI).origin == window.location.origin;

  Future<Response> send() async {
    final init = RequestInit(method: method);
    init.headers =
        <String, String>{
              runtimeHeader: '1',
              ...headers,
              if (local) _csrfHeader: ?_csrfToken,
            }.jsify()
            as JSObject;
    if (body != null) init.body = body.toJS;
    final response = await window.fetch(url.toJS, init).toDart;
    if (local) _csrfToken = response.headers.get(_csrfHeader) ?? _csrfToken;
    return response;
  }

  final response = await send();
  // A page left open for long: the token expired, and the refusal, which
  // came before anything ran, carries a new one.
  if (local &&
      response.status == 403 &&
      response.headers.has(_csrfHeader) &&
      rpcError((await response.clone().text().toDart).toDart)?['code'] ==
          'csrf_expired') {
    return send();
  }
  return response;
}

void _onClick(Event event) => _route(event, 'click');

void _onSubmit(Event event) => _route(event, 'submit');

void _onChange(Event event) => _route(event, 'change');

void _onInput(Event event) => _route(event, 'input');

/// Delegated entry point: an explicit hypermedia action answers first (it
/// always wins over an island binding on the same element), then the island
/// bindings of the nearest handler â€” an `rpc()` call there before a local
/// update of the same event.
void _route(Event event, String type) {
  final raw = event.target;
  if (raw == null) return;
  final node = raw as Node;
  if (node.nodeType != 1) return; // ELEMENT_NODE
  final target = node as Element;

  // Layer 1: hypermedia â€” `data-lahg-get/post/...` plus its trigger event.
  final actionElement = target.closest(_selector);
  if (actionElement != null) {
    final on = _hypermediaEvent(actionElement);
    if (on == type) {
      // Submitting a form or following a link is the browser's default
      // action; once we handle it ourselves it must not happen twice.
      if (type == 'submit' || type == 'click') event.preventDefault();

      final confirm = actionElement.getAttribute('${_prefix}confirm');
      if (confirm != null && !window.confirm(confirm)) return;

      _enqueue(() => _act(actionElement));
      return;
    }
  }

  // Layer 2: island state updates.
  _islandEvent(target, type, event);
}

/// The event an element reacts to when `data-lahg-on` is a plain string.
/// A JSON object is the island form of the same attribute and never acts
/// as a trigger name here.
String _hypermediaEvent(Element element) {
  final on = element.getAttribute('${_prefix}on');
  if (on != null && !on.trimLeft().startsWith('{')) return on;
  return _defaultEvent(element);
}

/// Event an element reacts to when `data-lahg-on` is absent.
String _defaultEvent(Element element) {
  switch (element.tagName.toLowerCase()) {
    case 'form':
      return 'submit';
    case 'select':
    case 'textarea':
      return 'change';
    case 'input':
      final type = (element.getAttribute('type') ?? 'text').toLowerCase();
      // Buttons fire on click; value fields fire when they lose focus.
      return _unsubmitted.contains(type) ? 'click' : 'change';
    default:
      return 'click';
  }
}

// ---------------------------------------------------------------------------
// Islands: stateful components the server rendered declaratively
// ---------------------------------------------------------------------------

/// Page-level reactive scheduler: one context serves every island.
/// Effects deduplicate, batch writes of one synchronous sequence into a
/// single flush, isolate errors, and refuse to loop forever.
final ReactiveContext _ctx = ReactiveContext(
  onError: (error, stack, label) {
    console.error('lahg: reactive error [${label ?? 'unknown'}]: $error'.toJS);
  },
);

/// Every live effect on the page â€” disposed together when islands rebind.
final List<Effect> _effects = <Effect>[];

/// Live state per island id. [ReactiveState] is-a `Map<String, Object?>`,
/// so every existing call site that passes it to `evaluateIsland` or
/// `applyIslandUpdates` keeps working unchanged â€” reads are tracked,
/// writes wake exactly the effects that read the key.
final Map<String, ReactiveState> _islandStates = <String, ReactiveState>{};

/// Root element each live island was bound to — how a rebind after a swap
/// tells an island that stayed in the page from one the response brought.
final Map<String, Element> _islandRoots = <String, Element>{};

/// Binds every island on the page: state in, effects out.
///
/// Runs once at start-up; swaps go through [_rebindAfterSwap].
///
/// Two sources of state, in order of authority:
///
/// 1. **The hydration payload** (`#__lahg_hydration__`, schema v1) when it
///    parses: [planHydration] decides each island's effective state (the
///    payload wins any disagreement with the marker), every disagreement
///    is reported as data â€” a console line plus a
///    `data-lahg-hydration="mismatch"` marker on the island root â€” and
///    only a *rejected* payload falls through.
/// 2. **The `data-lahg-state` markers** alone: no payload, or one this
///    runtime refused. Markers are authoritative and no mismatch is
///    reported â€” there is no second opinion to compare against.
String _hydrateStrategy(Element root) {
  final raw = root.getAttribute('${_prefix}hydrate')?.trim().toLowerCase();
  switch (raw) {
    case 'idle':
    case 'visibility':
    case 'interaction':
      return raw!;
    case 'immediate':
    case null:
    case '':
      return 'immediate';
    default:
      console.warn(
        'lahg: unknown data-lahg-hydrate="$raw", falling back to immediate'
            .toJS,
      );
      return 'immediate';
  }
}

void _addIslandCancel(String islandId, void Function() cancel) {
  _pendingCancels.add(cancel);
  (_islandCancels[islandId] ??= <void Function()>[]).add(cancel);
}

/// Binds blocks and effects of island [root] right away.
void _bindIslandNow(Element root, String id, ReactiveState state) {
  root.setAttribute('${_prefix}hydrate-status', 'hydrated');
  _bindIslandBlocks(root, id, state);
  _bindIslandEffects(root, id, state);
}

void _scheduleIslandBind(Element root, String id, ReactiveState state) {
  final strategy = _hydrateStrategy(root);
  void bindNow() {
    // If a rebind/dispose happened, skip stale scheduled work.
    if (_islandStates[id] != state) return;
    _bindIslandNow(root, id, state);
  }

  if (strategy == 'immediate') {
    bindNow();
    return;
  }

  root.setAttribute('${_prefix}hydrate-status', 'pending:$strategy');

  if (strategy == 'idle') {
    var done = false;
    void run() {
      if (done) return;
      done = true;
      bindNow();
    }

    // Use timer as portable fallback (requestIdleCallback not in package:web types).
    Future<void>.delayed(Duration.zero).then((_) => run());
    _addIslandCancel(id, () {
      done = true;
    });
    return;
  }

  if (strategy == 'visibility') {
    var done = false;
    late final IntersectionObserver observer;
    void run() {
      if (done) return;
      done = true;
      try {
        observer.disconnect();
      } catch (_) {}
      bindNow();
    }

    observer = IntersectionObserver(
      ((JSArray entries, IntersectionObserver obs) {
        for (final entry in entries.toDart) {
          final e = entry as IntersectionObserverEntry;
          if (e.isIntersecting) {
            run();
            return;
          }
        }
      }).toJS,
    );
    observer.observe(root);
    _addIslandCancel(id, () {
      if (done) return;
      done = true;
      try {
        observer.disconnect();
      } catch (_) {}
    });
    return;
  }

  // interaction
  var done = false;
  final listeners = <String>['pointerdown', 'focusin', 'keydown', 'click'];
  late final JSFunction jsHandler;
  void handler(Event _) {
    if (done) return;
    done = true;
    for (final type in listeners) {
      root.removeEventListener(type, jsHandler);
    }
    bindNow();
  }

  jsHandler = ((Event e) {
    handler(e);
  }).toJS;
  for (final type in listeners) {
    root.addEventListener(type, jsHandler);
  }
  _addIslandCancel(id, () {
    if (done) return;
    done = true;
    for (final type in listeners) {
      root.removeEventListener(type, jsHandler);
    }
  });
}

/// Rebinds the page after a swap replaced part of it.
///
/// The hydration payload describes the page as first loaded, so it has no say
/// here. Two kinds of island remain:
///
/// * one whose root element is still in the page keeps its live state and is
///   bound again at once (its content may have been swapped);
/// * one the response brought starts from its own `data-lahg-state` marker.
void _rebindAfterSwap() {
  _ctx.flushNow(); // queued writes reach the DOM before effects are replaced

  final kept = <String, ({Element root, ReactiveState state})>{};
  _islandRoots.forEach((id, root) {
    final state = _islandStates[id];
    if (root.isConnected && state != null)
      kept[id] = (root: root, state: state);
  });
  _disposeIslands();

  kept.forEach((id, island) {
    _islandRoots[id] = island.root;
    _islandStates[id] = island.state;
  });

  final fresh = <String, Element>{};
  final roots = document.querySelectorAll('[data-lahg-island]');
  for (var i = 0; i < roots.length; i++) {
    final node = roots.item(i);
    if (node is! Element) continue;
    if (node.hasAttribute('${_prefix}disposed')) continue;
    var id = node.getAttribute('${_prefix}island');
    if (id == null || id.isEmpty) continue;
    if (kept[id]?.root == node) continue;
    // Ids are unique per render, not across two: rename a newcomer whose id
    // is taken instead of letting two islands share one state.
    if (kept.containsKey(id) || fresh.containsKey(id)) {
      final base = id;
      var n = 2;
      while (kept.containsKey(id) || fresh.containsKey(id)) {
        id = '$base~${n++}';
      }
      node.setAttribute('${_prefix}island', id!);
    }
    fresh[id] = node;
  }

  kept.forEach((id, island) {
    final status = island.root.getAttribute('${_prefix}hydrate-status');
    if (status == 'hydrated') {
      _bindIslandNow(island.root, id, island.state);
    } else {
      _scheduleIslandBind(island.root, id, island.state);
    }
  });
  _bindFromMarkers(fresh);
  // Kept islands already resolved theirs, or still have it in flight.
  _resolveQueries(fresh.values);
}

void _bindIslands() {
  _disposeIslands();

  final rootsById = <String, Element>{};
  final roots = document.querySelectorAll('[data-lahg-island]');
  for (var i = 0; i < roots.length; i++) {
    final node = roots.item(i);
    if (node is! Element) continue;
    final id = node.getAttribute('${_prefix}island');
    if (id == null || id.isEmpty) continue;
    rootsById[id] = node;
    // Re-derived from this bind's plan below; a stale marker from an
    // earlier bind must not outlive the disagreement that caused it.
    node.removeAttribute('${_prefix}hydration');
  }

  final payload = _readHydrationPayload();
  if (payload != null) {
    _hydrateFromPayload(payload, rootsById);
  } else {
    _bindFromMarkers(rootsById);
  }

  // Resolve pending service queries via ServiceStub â€” their writes go
  // through ReactiveState and wake only the effects that read the key.
  _resolveQueries(rootsById.values);
}

/// The page's hydration payload, or `null` when there is none (a page
/// without hydration metadata) or it was rejected.
///
/// A rejection is data, never an exception: the page falls back to the
/// state markers and keeps working. [HydrationException] carries the
/// stable code the report is keyed by.
ClientPayload? _readHydrationPayload() {
  final script = document.getElementById('__lahg_hydration__');
  if (script == null) return null;
  final source = script.textContent;
  if (source == null || source.trim().isEmpty) return null;
  try {
    return ClientPayload.parse(source);
  } catch (error) {
    final code = error is HydrationException ? error.code : 'LAHG3001';
    final detail = error is HydrationException ? error.message : '$error';
    console.warn(
      'lahg: hydration payload rejected [$code]: $detail â€” '
              'falling back to state markers'
          .toJS,
    );
    return null;
  }
}

/// Hydrates the page from [payload]: the plan decides every island's
/// effective state, each disagreement is reported, and only islands the
/// plan accepts get effects.
///
/// Islands the plan refuses (a document island with no usable marker)
/// keep their markup untouched â€” reported, never guessed at.
void _hydrateFromPayload(
  ClientPayload payload,
  Map<String, Element> rootsById,
) {
  final plan = planHydration(
    payload: payload,
    document: _DomHydrationDocument(rootsById),
  );

  for (final mismatch in plan.mismatches) {
    console.warn(
      'lahg: hydration [${mismatch.code}] ${mismatch.islandId}: '
              '${mismatch.message}'
          .toJS,
    );
    // The marker is derived from the mismatch list, which covers both a
    // hydrated island's `markMismatch` and a refused island's report.
    rootsById[mismatch.islandId]?.setAttribute(
      '${_prefix}hydration',
      'mismatch',
    );
  }

  for (final island in plan.islands) {
    final root = rootsById[island.id];
    if (root == null) continue; // reported as missingIsland above
    // ReactiveState copies the plan's map, so later writes never mutate
    // the payload record.
    final state = ReactiveState(_ctx, island.state);
    _islandStates[island.id] = state;
    _islandRoots[island.id] = root;
    _scheduleIslandBind(root, island.id, state);
  }
}

/// The no-payload path: every island's `data-lahg-state` marker is the
/// whole truth, exactly as before hydration metadata existed.
void _bindFromMarkers(Map<String, Element> rootsById) {
  rootsById.forEach((id, root) {
    try {
      final state = ReactiveState(
        _ctx,
        islandState(root.getAttribute('${_prefix}state') ?? '{}'),
      );
      _islandStates[id] = state;
      _islandRoots[id] = root;
    } catch (error) {
      console.warn('lahg: $error'.toJS);
      return;
    }
    _scheduleIslandBind(root, id, _islandStates[id]!);
  });
}

/// The document as [planHydration] sees it: island roots by id, each
/// island's raw state marker.
class _DomHydrationDocument implements HydrationDocument {
  _DomHydrationDocument(this._roots);

  final Map<String, Element> _roots;

  @override
  Iterable<String> get islandIds => _roots.keys;

  @override
  String? stateJson(String id) => _roots[id]?.getAttribute('${_prefix}state');
}

List<Object?> _uniqueEachKeys(List<Object?> keys) {
  final seen = <Object?, int>{};
  final out = <Object?>[];
  for (final key in keys) {
    final n = (seen[key] ?? 0) + 1;
    seen[key] = n;
    out.add(n == 1 ? key : '$key@@$n');
  }
  return out;
}

void _bindEachBlock(
  Element root,
  String islandId,
  ReactiveState state,
  String blockId,
  HTMLTemplateElement template,
) {
  final key = '$islandId::$blockId';
  if (_boundBlocks.contains(key)) return;

  final markers = _findBlockMarkers(root, blockId, kind: 'each');
  if (markers == null) return;
  _boundBlocks.add(key);

  final source = template.getAttribute('data-lahg-each');
  final itemName = template.getAttribute('data-lahg-item');
  if (source == null ||
      source.isEmpty ||
      itemName == null ||
      itemName.isEmpty) {
    return;
  }
  final indexName = template.getAttribute('data-lahg-index');
  final keyExpr = template.getAttribute('data-lahg-key');

  var current = _readEachItems(markers.start, markers.end);
  final mounted = <Effect>[];
  _blockMountedEffects[key] = mounted;
  final itemEffects = <Element, List<Effect>>{};
  var hydrated = false;

  void bindItem(Element node, Object? item, int index) {
    final effects = <Effect>[];
    itemEffects[node] = effects;
    _bindEachItemNode(
      root: root,
      islandId: islandId,
      state: state,
      blockId: blockId,
      itemName: itemName,
      indexName: indexName,
      item: item,
      index: index,
      node: node,
      mountedEffects: effects,
    );
    mounted.addAll(effects);
  }

  void disposeItem(Element node) {
    final effects = itemEffects.remove(node);
    if (effects == null) return;
    final owned = _islandEffects[islandId];
    for (final e in effects) {
      e.dispose();
      _effects.remove(e);
      mounted.remove(e);
      owned?.remove(e);
    }
  }

  void refresh(List<Object?> items) {
    final baseKeys = <Object?>[
      for (var i = 0; i < items.length; i++)
        _evalEachKey(state, itemName, indexName, keyExpr, items[i], i),
    ];
    final newKeys = _uniqueEachKeys(baseKeys);

    if (!hydrated) {
      hydrated = true;
      current = _readEachItems(markers.start, markers.end);
      // Normalize duplicate DOM keys on hydration for stable reconciliation.
      final seen = <Object?, int>{};
      for (var i = 0; i < current.length; i++) {
        final k = current[i].key;
        final n = (seen[k] ?? 0) + 1;
        seen[k] = n;
        final unique = n == 1 ? k : '$k@@$n';
        if (unique != k) {
          current[i].node.setAttribute('data-lahg-k', '$unique');
          current[i] = (key: unique, node: current[i].node);
        }
      }
      for (var i = 0; i < current.length; i++) {
        final item = i < items.length ? items[i] : null;
        bindItem(current[i].node, item, i);
      }
      return;
    }

    try {
      final host = _EachHost(
        markers.start.parentElement ?? root,
        markers.end,
        blockId,
      );
      final oldCurrent = current
          .map((e) => (key: e.key, node: e.node))
          .toList();
      final result = reconcileList<Element>(host, oldCurrent, newKeys, (
        key,
        index,
      ) {
        final fragment = template.content.cloneNode(true);
        Element? el;
        final children = fragment.childNodes;
        for (var i = 0; i < children.length; i++) {
          final node = children.item(i);
          if (node is Element) {
            el = node;
            break;
          }
        }
        el ??= document.createElement('span');
        el.setAttribute('data-lahg-k', '$key');
        return el;
      });

      for (final node in result.removed) {
        disposeItem(node);
      }

      final newCurrent = <({Object? key, Element node})>[];
      Node? n = markers.start.nextSibling;
      while (n != null && n != markers.end) {
        if (n is Element && n.tagName.toLowerCase() != 'template') {
          final k = n.getAttribute('data-lahg-k');
          newCurrent.add((key: k ?? '', node: n));
        }
        n = n.nextSibling;
      }

      for (var i = 0; i < newCurrent.length; i++) {
        final node = newCurrent[i].node;
        final item = i < items.length ? items[i] : null;
        if (result.created.contains(node) || result.reused.contains(node)) {
          disposeItem(node);
          bindItem(node, item, i);
        }
      }

      current = newCurrent;
    } catch (e) {
      console.warn('lahg: each reconcile failed: $e'.toJS);
    }
  }

  // Fine-grained: rerun only when the source expression's dependencies change.
  final sourceEffect = Effect(state, () {
    List<Object?> items;
    try {
      final isIdent = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$').hasMatch(source);
      final value = isIdent
          ? state[source]
          : evaluateIsland(source, state: state);
      items = value is List ? List<Object?>.from(value) : const <Object?>[];
    } catch (error) {
      console.warn('lahg: each $blockId eval failed: $error'.toJS);
      return;
    }
    refresh(items);
  }, label: '$islandId:each:$blockId:source');
  sourceEffect.run();
  _trackEffect(islandId, sourceEffect);
}

List<({Object? key, Element node})> _readEachItems(Comment start, Comment end) {
  final items = <({Object? key, Element node})>[];
  Node? current = start.nextSibling;
  var index = 0;
  while (current != null && current != end) {
    if (current is Element && current.tagName.toLowerCase() != 'template') {
      final key = current.getAttribute('data-lahg-k') ?? '$index';
      items.add((key: key, node: current));
      index++;
    }
    current = current.nextSibling;
  }
  return items;
}

class _EachHost implements ReconcileHost<Element> {
  _EachHost(this.container, this.end, this.blockId);
  final Element container;
  final Comment end;
  final String blockId;

  bool _isTpl(Element? n) {
    if (n == null) return false;
    try {
      return n.tagName.toLowerCase() == 'template' &&
          n.getAttribute('data-lahg-block-id') == blockId;
    } catch (_) {
      return false;
    }
  }

  @override
  Element? previousSibling(Element node) {
    Element? n = node.previousElementSibling;
    while (_isTpl(n)) {
      n = n!.previousElementSibling;
    }
    return n;
  }

  @override
  Element? nextSibling(Element node) {
    Element? n = node.nextElementSibling;
    while (_isTpl(n)) {
      n = n!.nextElementSibling;
    }
    return n;
  }

  @override
  void insertBefore(Element node, Element? reference) {
    container.insertBefore(node, reference ?? end);
  }

  @override
  void remove(Element node) {
    node.remove();
  }
}

Object? _evalEachKey(
  ReactiveState state,
  String itemName,
  String? indexName,
  String? keyExpr,
  Object? item,
  int index,
) {
  if (keyExpr == null || keyExpr.isEmpty) return '$index';
  try {
    final scope = <String, Object?>{itemName: item};
    if (indexName != null) scope[indexName] = index;
    final scoped = ScopedState(scope, state);
    final v = evaluateIsland(keyExpr, state: scoped);
    return v == null ? '$index' : '$v';
  } catch (_) {
    return '$index';
  }
}

/// What the expressions inside a list row see: its item and index over the
/// island's state.
final Expando<ScopedState> _itemScopes = Expando<ScopedState>();

/// The state handlers on [element] read: the row's scope inside a list of
/// island [root], else [state] itself. Writing goes to [state] either way.
Map<String, Object?> _scopeOf(
  Element element,
  Element root,
  ReactiveState state,
) {
  final row = element.closest('[data-lahg-each-scope]');
  return row != null && root.contains(row) ? _itemScopes[row] ?? state : state;
}

void _bindEachItemNode({
  required Element root,
  required String islandId,
  required ReactiveState state,
  required String blockId,
  required String itemName,
  required String? indexName,
  required Object? item,
  required int index,
  required Element node,
  required List<Effect> mountedEffects,
}) {
  node.setAttribute('data-lahg-each-scope', blockId);
  final local = <String, Object?>{itemName: item};
  if (indexName != null) local[indexName] = index;
  final scoped = ScopedState(local, state);
  _itemScopes[node] = scoped;

  void bindOne(Element el) {
    if (!_ownsNode(el, islandId)) return;
    if (!_hasBindings(el)) return;
    final effect = Effect(
      state,
      () => _applyBindings(el, scoped),
      label: '$islandId:block:$blockId:item:$index',
    );
    effect.run();
    _trackEffect(islandId, effect);
    mountedEffects.add(effect);
  }

  bindOne(node);
  final bindings = node.querySelectorAll(
    '[${_prefix}bind],[${_prefix}value],[${_prefix}class],[${_prefix}attrs]',
  );
  for (var i = 0; i < bindings.length; i++) {
    final child = bindings.item(i);
    if (child is! Element) continue;
    bindOne(child);
  }

  // Nested conditional/each blocks inside an each item are not yet fully supported.
}

/// Disposes every live effect and clears island state â€” called before a
/// rebind so swapped-out islands release their subscriptions.
/// Disposes one island's effects, state, refreshers and pending hydration work.
/// Safe to call for unknown/already-disposed ids.
void disposeIsland(String islandId) {
  final cancels = _islandCancels.remove(islandId) ?? const <void Function()>[];
  for (final cancel in cancels) {
    try {
      cancel();
    } catch (_) {}
    _pendingCancels.remove(cancel);
  }

  final blockKeys = _blockMountedEffects.keys
      .where((k) => k.startsWith('$islandId::'))
      .toList();
  for (final key in blockKeys) {
    final mounted = _blockMountedEffects.remove(key) ?? const <Effect>[];
    final owned = _islandEffects[islandId];
    for (final effect in mounted) {
      try {
        effect.dispose();
      } catch (_) {}
      _effects.remove(effect);
      owned?.remove(effect);
    }
    _boundBlocks.remove(key);
  }

  final owned = _islandEffects.remove(islandId) ?? const <Effect>[];
  for (final effect in owned) {
    try {
      effect.dispose();
    } catch (_) {}
    _effects.remove(effect);
  }

  final remaining = _effects
      .where((e) => (e.label ?? '').startsWith('$islandId:'))
      .toList();
  for (final effect in remaining) {
    try {
      effect.dispose();
    } catch (_) {}
    _effects.remove(effect);
  }

  _islandStates.remove(islandId);
  // Marks the element, so a later swap elsewhere does not revive the island.
  _islandRoots.remove(islandId)?.setAttribute('${_prefix}disposed', '');
  _boundBlocks.removeWhere((k) => k.startsWith('$islandId::'));
}

/// Disposes all islands (effects, state, pending hydration work).
void disposeAllIslands() => _disposeIslands();

/// Disposes every live effect and clears island state - called before a
/// rebind so swapped-out islands release their subscriptions.
void _disposeIslands() {
  for (final cancel in _pendingCancels) {
    try {
      cancel();
    } catch (_) {}
  }
  _pendingCancels.clear();
  _islandCancels.clear();
  for (final effect in _effects) {
    effect.dispose();
  }
  _effects.clear();
  _islandEffects.clear();
  _islandStates.clear();
  _islandRoots.clear();
  _boundBlocks.clear();
  _blockMountedEffects.clear();
}

/// Creates one [Effect] per binding element inside island [root], plus a
/// keep-alive effect that writes `data-lahg-state` so the attribute stays
/// in step with the live map.
///
/// Each effect runs once immediately (the hydration run â€” the DOM already
/// matches, so this is a no-op write), then re-runs only when one of the
/// state keys its expression read changes.
void _bindIslandEffects(Element root, String id, ReactiveState state) {
  final bindings = root.querySelectorAll(
    '[${_prefix}bind],[${_prefix}value],[${_prefix}class],[${_prefix}attrs]',
  );
  for (var i = 0; i < bindings.length; i++) {
    final node = bindings.item(i);
    if (node is! Element) continue;
    // A nested island's bindings belong to the nested island's state.
    final owner = node.closest('[data-lahg-island]');
    final ownerId = owner?.getAttribute('${_prefix}island');
    if (owner != null && ownerId != id) continue;
    // Each-block item bindings are scoped to item/index, not island state.
    if (node.closest('[data-lahg-each-scope]') != null) continue;

    final effect = Effect(
      state,
      () => _applyBindings(node, state),
      label: '$id:bind#$i',
    );
    effect.run();
    _trackEffect(id, effect);
  }

  // The root element itself may carry bindings.
  if (_hasBindings(root)) {
    final effect = Effect(
      state,
      () => _applyBindings(root, state),
      label: '$id:root',
    );
    effect.run();
    _trackEffect(id, effect);
  }

  // Keep data-lahg-state in step with the live map so a later swap or
  // fallback read sees the current values.
  var stateAttrFirst = true;
  final stateAttr = Effect(state, () {
    try {
      root.setAttribute('${_prefix}state', jsonEncode(state));
    } catch (error) {
      console.warn('lahg: island state is not serialisable: $error'.toJS);
    }
    if (stateAttrFirst) {
      stateAttrFirst = false;
    }
  }, label: '$id:state-attr');
  stateAttr.run();
  _trackEffect(id, stateAttr);
}

final Set<String> _boundBlocks = <String>{};
final Map<String, List<Effect>> _blockMountedEffects = <String, List<Effect>>{};
final List<void Function()> _pendingCancels = <void Function()>[];
final Map<String, List<Effect>> _islandEffects = <String, List<Effect>>{};
final Map<String, List<void Function()>> _islandCancels =
    <String, List<void Function()>>{};

void _trackEffect(String islandId, Effect effect) {
  _effects.add(effect);
  (_islandEffects[islandId] ??= <Effect>[]).add(effect);
}

void _bindIslandBlocks(Element root, String id, ReactiveState state) {
  final ifTemplates = root.querySelectorAll(
    'template[data-lahg-block="if"][data-lahg-block-id]',
  );
  final byId = <String, List<Element>>{};
  for (var i = 0; i < ifTemplates.length; i++) {
    final node = ifTemplates.item(i);
    if (node is! Element) continue;
    final owner = node.closest('[data-lahg-island]');
    final ownerId = owner?.getAttribute('${_prefix}island');
    if (owner != null && ownerId != id) continue;
    final blockId = node.getAttribute('data-lahg-block-id');
    if (blockId == null || blockId.isEmpty) continue;
    (byId[blockId] ??= <Element>[]).add(node);
  }
  for (final entry in byId.entries) {
    _bindIfBlock(
      root,
      id,
      state,
      entry.key,
      entry.value,
      assumeMatchesCurrent: true,
    );
  }

  final eachTemplates = root.querySelectorAll(
    'template[data-lahg-block="each"][data-lahg-block-id]',
  );
  for (var i = 0; i < eachTemplates.length; i++) {
    final node = eachTemplates.item(i);
    if (node is! HTMLTemplateElement) continue;
    final owner = node.closest('[data-lahg-island]');
    final ownerId = owner?.getAttribute('${_prefix}island');
    if (owner != null && ownerId != id) continue;
    final blockId = node.getAttribute('data-lahg-block-id');
    if (blockId == null || blockId.isEmpty) continue;
    _bindEachBlock(root, id, state, blockId, node);
  }
}

void _bindIfBlock(
  Element root,
  String islandId,
  ReactiveState state,
  String blockId,
  List<Element> templates, {
  required bool assumeMatchesCurrent,
}) {
  final key = '$islandId::$blockId';
  if (_boundBlocks.contains(key)) return;

  final markers = _findBlockMarkers(root, blockId);
  if (markers == null) return;
  _boundBlocks.add(key);

  final first = templates.first;
  final testSource = first.getAttribute('data-lahg-test');
  final kind = first.getAttribute('data-lahg-kind') ?? 'show';
  if (testSource == null || testSource.isEmpty) return;

  final branches = <int, Element>{};
  for (final t in templates) {
    final raw = t.getAttribute('data-lahg-branch');
    final index = raw == null ? null : int.tryParse(raw);
    if (index != null) branches[index] = t;
  }

  var current = -999;
  final mountedEffects = <Effect>[];
  _blockMountedEffects[key] = mountedEffects;
  var firstRun = true;

  final effect = Effect(state, () {
    int desired;
    try {
      final value = evaluateIsland(testSource, state: state);
      desired = _ifBranchFor(kind, value);
    } catch (error) {
      console.warn('lahg: block $blockId test failed: $error'.toJS);
      return;
    }

    if (firstRun) {
      firstRun = false;
      if (assumeMatchesCurrent) {
        current = desired; // SSR DOM already matches.
        return;
      }
      // Dynamic mount: cloned DOM reflects SSR state, not current state.
      // Fall through to reconcile.
      current = -999;
    }
    if (desired == current) return;

    _unmountBlockRange(
      islandId: islandId,
      blockId: blockId,
      start: markers.start,
      end: markers.end,
      mountedEffects: mountedEffects,
    );
    if (desired != -1) {
      final template = branches[desired];
      if (template is HTMLTemplateElement) {
        _mountTemplate(
          root: root,
          islandId: islandId,
          state: state,
          blockId: blockId,
          template: template,
          before: markers.end,
          mountedEffects: mountedEffects,
        );
      }
    }
    current = desired;
  }, label: '$islandId:block:$blockId:test');

  effect.run();
  _trackEffect(islandId, effect);
}

int _ifBranchFor(String kind, Object? value) {
  final truthy = isIslandTruthy(value);
  if (kind == 'ternary') return truthy ? 0 : 1;
  return truthy ? 1 : -1; // show
}

typedef _BlockMarkers = ({Comment start, Comment end});

_BlockMarkers? _findBlockMarkers(
  Element root,
  String blockId, {
  String kind = 'block',
}) {
  final startNeedle = 'lahg:$kind:$blockId';
  final endNeedle = '/lahg:$kind:$blockId';
  Comment? start;
  Comment? end;

  final stack = <Node>[root];
  while (stack.isNotEmpty) {
    final node = stack.removeLast();
    if (node is Comment) {
      final data = node.nodeValue ?? '';
      if (data == startNeedle) {
        start = node;
      } else if (data == endNeedle) {
        end = node;
        break;
      }
    }
    final children = node.childNodes;
    for (var i = children.length - 1; i >= 0; i--) {
      final child = children.item(i);
      if (child != null) stack.add(child);
    }
  }
  if (start == null || end == null) return null;
  return (start: start, end: end);
}

void _unmountBlockRange({
  required String islandId,
  required String blockId,
  required Comment start,
  required Comment end,
  required List<Effect> mountedEffects,
}) {
  for (final effect in mountedEffects) {
    effect.dispose();
    _effects.remove(effect);
  }
  mountedEffects.clear();

  final toDelete = <Node>[];
  Node? current = start.nextSibling;
  while (current != null && current != end) {
    final next = current.nextSibling;
    if (_isBlockTemplate(current, blockId)) {
      // keep own template
    } else {
      toDelete.add(current);
    }
    current = next;
  }
  for (final node in toDelete) {
    // Before removing, drop bound-block keys for nested blocks inside.
    if (node is Element) {
      _forgetNestedBlocks(islandId, node);
    }
    node.parentNode?.removeChild(node);
  }
}

bool _isBlockTemplate(Node node, String blockId) {
  try {
    if (node is! Element) return false;
    if (node.tagName.toLowerCase() != 'template') return false;
    return node.getAttribute('data-lahg-block-id') == blockId;
  } catch (_) {
    return false;
  }
}

void _forgetNestedBlocks(String islandId, Element removed) {
  try {
    final bids = <String>{};
    final templates = removed.querySelectorAll('template[data-lahg-block-id]');
    for (var i = 0; i < templates.length; i++) {
      final node = templates.item(i);
      if (node is! Element) continue;
      final bid = node.getAttribute('data-lahg-block-id');
      if (bid != null) bids.add(bid);
    }
    if (removed.tagName.toLowerCase() == 'template') {
      final bid = removed.getAttribute('data-lahg-block-id');
      if (bid != null) bids.add(bid);
    }
    for (final bid in bids) {
      _disposeBlockById(islandId, bid);
    }
  } catch (_) {}
}

void _disposeBlockById(String islandId, String blockId) {
  final key = '$islandId::$blockId';
  _boundBlocks.remove(key);
  final mounted = _blockMountedEffects.remove(key);
  if (mounted != null) {
    for (final effect in mounted) {
      effect.dispose();
      _effects.remove(effect);
    }
    mounted.clear();
  }
  // Dispose the block's own test effect.
  final label = '$islandId:block:$blockId:test';
  final toRemove = <Effect>[];
  for (final effect in _effects) {
    if (effect.label == label) toRemove.add(effect);
  }
  for (final effect in toRemove) {
    effect.dispose();
    _effects.remove(effect);
  }
}

void _mountTemplate({
  required Element root,
  required String islandId,
  required ReactiveState state,
  required String blockId,
  required HTMLTemplateElement template,
  required Comment before,
  required List<Effect> mountedEffects,
}) {
  final fragment = template.content.cloneNode(true);
  final parent = before.parentNode;
  if (parent == null) return;

  final inserted = <Element>[];
  final children = fragment.childNodes;
  for (var i = 0; i < children.length; i++) {
    final node = children.item(i);
    if (node is Element) inserted.add(node);
  }

  parent.insertBefore(fragment, before);

  for (final node in inserted) {
    _bindMountedNode(root, islandId, state, blockId, node, mountedEffects);
  }
}

void _bindMountedNode(
  Element root,
  String islandId,
  ReactiveState state,
  String blockId,
  Element node,
  List<Effect> mountedEffects,
) {
  if (_hasBindings(node) && _ownsNode(node, islandId)) {
    final effect = Effect(
      state,
      () => _applyBindings(node, state),
      label: '$islandId:block:$blockId:mounted',
    );
    effect.run();
    _trackEffect(islandId, effect);
    mountedEffects.add(effect);
  }

  final bindings = node.querySelectorAll(
    '[${_prefix}bind],[${_prefix}value],[${_prefix}class],[${_prefix}attrs]',
  );
  for (var i = 0; i < bindings.length; i++) {
    final child = bindings.item(i);
    if (child is! Element) continue;
    if (!_ownsNode(child, islandId)) continue;
    final effect = Effect(
      state,
      () => _applyBindings(child, state),
      label: '$islandId:block:$blockId:mounted:$i',
    );
    effect.run();
    _trackEffect(islandId, effect);
    mountedEffects.add(effect);
  }

  final nestedTemplates = node.querySelectorAll(
    'template[data-lahg-block="if"][data-lahg-block-id]',
  );
  if (nestedTemplates.length > 0) {
    final byId = <String, List<Element>>{};
    for (var i = 0; i < nestedTemplates.length; i++) {
      final t = nestedTemplates.item(i);
      if (t is! Element) continue;
      if (!_ownsNode(t, islandId)) continue;
      final bid = t.getAttribute('data-lahg-block-id');
      if (bid == null || bid.isEmpty) continue;
      (byId[bid] ??= <Element>[]).add(t);
    }
    for (final entry in byId.entries) {
      _bindIfBlock(
        root,
        islandId,
        state,
        entry.key,
        entry.value,
        assumeMatchesCurrent: false,
      );
    }
  }
}

bool _ownsNode(Element node, String islandId) {
  final owner = node.closest('[data-lahg-island]');
  final ownerId = owner?.getAttribute('${_prefix}island');
  return owner == null || ownerId == islandId;
}

/// Reads `data-lahg-query` from the island [roots] and resolves each query
/// using the browser-side ServiceStub, updating island state with results.
void _resolveQueries(Iterable<Element> roots) {
  for (final node in roots) {
    final id = node.getAttribute('${_prefix}island');
    if (id == null || id.isEmpty) continue;
    final querySource = node.getAttribute('${_prefix}query');
    if (querySource == null || querySource.isEmpty) continue;

    try {
      final queries = islandQueries(querySource);
      for (final query in queries) {
        _resolveQuery(node, id, query);
      }
    } catch (error) {
      console.warn('lahg: query parse failed: $error'.toJS);
    }
  }
}

/// Resolves one pending query: calls ServiceStub, updates island state.
Future<void> _resolveQuery(
  Element root,
  String islandId,
  ({String service, String method, String args, String key, String slot}) query,
) async {
  final state = _stateOf(root);
  if (state == null) return;

  try {
    // Evaluate args against island state (same as data-lahg-rpc args).
    final args = evaluateIsland(query.args, state: state);

    // Call the service via ServiceStub.
    final stub = service(query.service);
    final result = await stub.invoke(
      query.method,
      args is Map ? args.map((k, v) => MapEntry('$k', v)) : <String, Object?>{},
    );

    // Update island state with the resolved query result (CycleQuery shape).
    if (query.key.isNotEmpty) {
      state[query.key] = <String, Object?>{
        'status': 'success',
        'data': result,
        'error': null,
      };
    }
  } catch (error) {
    console.error(
      'lahg: query ${query.service}.${query.method} failed: $error'.toJS,
    );
    if (query.key.isNotEmpty) {
      state[query.key] = <String, Object?>{
        'status': 'error',
        'data': null,
        'error': '$error',
      };
    }
  }
}

/// Nearest ancestor-or-self of [target] carrying an island event binding â€”
/// a `data-lahg-on` whose value is a JSON object, or a `data-lahg-rpc`
/// action. A plain-string `data-lahg-on` is the hypermedia trigger of the
/// same name and is skipped here.
Element? _islandElementOf(Element target) {
  Element? node = target;
  while (node != null) {
    final on = node.getAttribute('${_prefix}on');
    if (on != null && on.trimLeft().startsWith('{')) return node;
    final rpc = node.getAttribute('${_prefix}rpc');
    if (rpc != null && rpc.trimLeft().startsWith('{')) return node;
    node = node.parentElement;
  }
  return null;
}

/// Handles one event for the island [target] belongs to.
///
/// Two mechanisms, in precedence order: an `rpc()` binding of this event
/// posts to the server and applies the state it sends back; otherwise the
/// update expressions the server derived from the handler run locally and
/// re-bind immediately.
void _islandEvent(Element target, String type, Event event) {
  final element = _islandElementOf(target);
  if (element == null) return;
  final root = element.closest('[data-lahg-island]');
  if (root == null) return;

  final state = _stateOf(root);
  if (state == null) return;
  final scope = _scopeOf(element, root, state);

  // Following a link or submitting a form is the browser's default action;
  // the island handled it, so it must not happen a second time.
  final followsDefault = type == 'submit' || element.closest('a[href]') != null;

  // Layer 3: `rpc('action', args)` â€” the server answers with the island's
  // full new state. Args are evaluated now, against the state this event
  // actually saw; the round trip rides the same serial queue as any
  // hypermedia swap, so the two can never interleave.
  final rpc = _rpcOf(element, type);
  if (rpc != null) {
    if (followsDefault) event.preventDefault();
    Object? args;
    try {
      args = evaluateIsland(rpc.args, state: scope, event: _eventOf(event));
    } catch (error) {
      console.warn('lahg: rpc args failed: $error'.toJS);
      return;
    }
    final targets = islandRpcTargets(
      element.getAttribute('${_prefix}rpc') ?? '',
    )[type];
    _enqueue(
      () => _callRpc(element, root, rpc.action, args, targets ?? const {}),
    );
    return;
  }

  final Map<String, List<String>> on;
  final Map<String, String> updates;
  try {
    on = islandEvents(element.getAttribute('${_prefix}on') ?? '');
    updates = islandUpdates(element.getAttribute('${_prefix}update') ?? '');
  } catch (error) {
    console.warn('lahg: $error'.toJS);
    return;
  }
  final keys = on[type];
  if (keys == null || keys.isEmpty) return;

  if (followsDefault) event.preventDefault();

  final eventValue = _eventOf(event);
  try {
    applyIslandUpdates(
      {
        for (final key in keys)
          if (updates.containsKey(key)) key: updates[key]!,
      },
      scope,
      event: eventValue,
    );
  } catch (error) {
    console.warn('lahg: island update failed: $error'.toJS);
    return;
  }
  // The write above woke the island's effects: only bindings that read a
  // changed key re-run, and data-lahg-state is rewritten by its keep-alive
  // effect â€” no full rebind.
}

/// The `rpc()` binding of [element] for event [type], or `null` when it has
/// none (or carries malformed JSON â€” warned, never thrown at the page).
({String action, String args})? _rpcOf(Element element, String type) {
  try {
    return islandRpc(element.getAttribute('${_prefix}rpc') ?? '')[type];
  } catch (error) {
    console.warn('lahg: $error'.toJS);
    return null;
  }
}

/// One RPC round trip: POST the evaluated args, assign the returned state
/// over the island's live map and re-bind every binding of that island.
///
/// A failure â€” network, 4xx/5xx, a body without `state` â€” logs, marks the
/// element with `lahg-error` and leaves the state untouched: the server did
/// not speak, so the client must not guess what it would have said.
///
/// [targets] names state keys for the outcome (see [islandRpcTargets]). The
/// answer of a server function goes to `data`; without that key an object is
/// merged into the state like an action's.
Future<void> _callRpc(
  Element element,
  Element root,
  String action,
  Object? args,
  Map<String, String> targets,
) async {
  final state = _stateOf(root);
  if (state == null) return;
  void put(String target, Object? value) {
    final key = targets[target];
    if (key != null) state[key] = value;
  }

  void failed(int status, String body, String detail) {
    console.error('lahg: rpc $action failed: $detail'.toJS);
    element.classList.add('lahg-error');
    put('error', rpcFailure(status, body));
  }

  _busy(element, true);
  put('busy', true);
  try {
    final Response response;
    final String text;
    try {
      response = await _request(
        '$rpcPrefix$action',
        'POST',
        headers: const {'content-type': 'application/json'},
        body: jsonEncode(<String, Object?>{
          'args': args is Map ? args : <String, Object?>{},
        }),
      );
      text = (await response.text().toDart).toDart;
    } catch (error) {
      return failed(0, '', '$error');
    }
    if (!response.ok) {
      return failed(response.status, text, '${response.status}');
    }

    final decoded = jsonDecode(text);
    final Object? next;
    if (decoded is Map && decoded['success'] == true) {
      next = decoded['data'];
      put('data', next);
    } else if (decoded is Map && decoded['state'] is Map) {
      next = decoded['state'];
    } else {
      return failed(response.status, text, 'no state in the answer');
    }
    if (next is Map && !targets.containsKey('data')) {
      state.addAll(<String, Object?>{
        for (final entry in next.entries) '${entry.key}': entry.value,
      });
    }
    put('error', null);
    element.classList.remove('lahg-error');
  } catch (error) {
    failed(0, '', '$error');
  } finally {
    put('busy', false);
    _busy(element, false);
  }
}

/// The state of island [root]: the live reactive map kept across events,
/// falling back to the serialised attribute for a dynamically added island
/// (wrapped in a fresh [ReactiveState] so its writes wake effects too).
ReactiveState? _stateOf(Element root) {
  final id = root.getAttribute('${_prefix}island');
  if (id == null || id.isEmpty) return null;
  final stored = _islandStates[id];
  if (stored != null) return stored;
  try {
    final state = ReactiveState(
      _ctx,
      islandState(root.getAttribute('${_prefix}state') ?? '{}'),
    );
    _islandStates[id] = state;
    return state;
  } catch (error) {
    console.warn('lahg: $error'.toJS);
    return null;
  }
}

bool _hasBindings(Element element) =>
    element.hasAttribute('${_prefix}bind') ||
    element.hasAttribute('${_prefix}value') ||
    element.hasAttribute('${_prefix}class') ||
    element.hasAttribute('${_prefix}attrs');

/// Writes one element's bindings from the current state.
void _applyBindings(Element element, Map<String, Object?> state) {
  final bind = element.getAttribute('${_prefix}bind');
  if (bind != null) {
    try {
      element.textContent = islandText(evaluateIsland(bind, state: state));
    } catch (error) {
      console.warn('lahg: bind failed: $error'.toJS);
    }
  }

  final value = element.getAttribute('${_prefix}value');
  if (value != null) {
    try {
      _setInputValue(
        element,
        islandInputValue(evaluateIsland(value, state: state)),
      );
    } catch (error) {
      console.warn('lahg: value binding failed: $error'.toJS);
    }
  }

  final className = element.getAttribute('${_prefix}class');
  if (className != null) {
    try {
      element.setAttribute(
        'class',
        islandText(evaluateIsland(className, state: state)),
      );
    } catch (error) {
      console.warn('lahg: class binding failed: $error'.toJS);
    }
  }

  final attributes = element.getAttribute('${_prefix}attrs');
  if (attributes != null) {
    try {
      islandAttributes(attributes).forEach((name, source) {
        final value = evaluateIsland(source, state: state);
        if (islandDropsAttribute(value)) {
          element.removeAttribute(name);
        } else {
          element.setAttribute(name, islandAttributeValue(value));
        }
      });
    } catch (error) {
      console.warn('lahg: attribute binding failed: $error'.toJS);
    }
  }
}

/// Sets the value of a form control (or the `value` attribute of anything
/// else that carries one).
void _setInputValue(Element element, String value) {
  switch (element.tagName.toLowerCase()) {
    case 'input':
      (element as HTMLInputElement).value = value;
    case 'textarea':
      (element as HTMLTextAreaElement).value = value;
    case 'select':
      (element as HTMLSelectElement).value = value;
    default:
      element.setAttribute('value', value);
  }
}

/// `$event` for the expression engine: a plain map of what the handler
/// reads (`$event.target.value`), built from the DOM event.
Map<String, Object?> _eventOf(Event event) {
  final map = <String, Object?>{'type': event.type};
  final target = event.target;
  if (target is Element) {
    map['target'] = _elementState(target);
  }
  return map;
}

Map<String, Object?> _elementState(Element element) {
  final map = <String, Object?>{'tagName': element.tagName.toLowerCase()};
  final name = element.getAttribute('name');
  if (name != null) map['name'] = name;
  final href = element.getAttribute('href');
  if (href != null) map['href'] = href;

  switch (element.tagName.toLowerCase()) {
    case 'input':
      final input = element as HTMLInputElement;
      map['value'] = input.value;
      map['checked'] = input.checked;
      map['type'] = (input.getAttribute('type') ?? 'text').toLowerCase();
    case 'textarea':
      map['value'] = (element as HTMLTextAreaElement).value;
    case 'select':
      map['value'] = (element as HTMLSelectElement).value;
    default:
      map['value'] = element.getAttribute('value') ?? '';
      map['textContent'] = element.textContent ?? '';
  }
  return map;
}

/// The action of [element]: `data-lahg-post="/x"` â†’ `POST /x`.
({String method, String url})? _actionOf(Element element) {
  for (final attribute in _actions) {
    final url = element.getAttribute(attribute);
    if (url != null && url.isNotEmpty) {
      return (
        method: attribute.substring(_prefix.length).toUpperCase(),
        url: url,
      );
    }
  }
  return null;
}

/// Runs one interaction: serialise, request, swap.
Future<void> _act(Element element) async {
  final action = _actionOf(element);
  if (action == null) return;
  final method = action.method;
  var url = action.url;
  final body = _bodyOf(element);

  // A GET carries its payload in the query string â€” a body would be dropped.
  if (method == 'GET' && body != null && body.isNotEmpty) {
    url = url.contains('?') ? '$url&$body' : '$url?$body';
  }

  _busy(element, true);
  try {
    final response = await _request(
      url,
      method,
      body: body != null && body.isNotEmpty && method != 'GET' ? body : null,
    );
    final contentType = response.headers.get('content-type') ?? '';
    final text = (await response.text().toDart).toDart;
    if (!response.ok) {
      console.error('lahg: $method $url â†’ ${response.status}'.toJS);
      return;
    }
    if (contentType.contains('application/json')) {
      // A JSON answer carries state for an island (or an error envelope),
      // never markup â€” feeding it to the HTML parser would paint raw JSON
      // into the page. Handlers that want a swap must answer HTML.
      console.warn('lahg: $method $url answered JSON; nothing to swap'.toJS);
      return;
    }
    if (text.isEmpty) return; // 204 / empty body: nothing to swap
    _swap(element, text);
  } catch (error) {
    console.error('lahg: $method $url failed: $error'.toJS);
  } finally {
    _busy(element, false);
  }
}

/// Request body: the containing form (urlencoded), or the element itself.
String? _bodyOf(Element element) {
  final form = element.tagName.toLowerCase() == 'form'
      ? element as HTMLFormElement
      : _closestForm(element);
  if (form != null) return _serialize(form);

  final name = element.getAttribute('name');
  if (name == null || name.isEmpty) return null;
  final value = _valueOf(element);
  if (value == null) return null;
  return _pair(name, value);
}

HTMLFormElement? _closestForm(Element element) {
  final form = element.closest('form');
  return form == null ? null : form as HTMLFormElement;
}

/// A single named control outside a form â€” `checked` boxes submit their
/// value (or `on`), unchecked ones submit nothing, exactly like a browser.
String? _valueOf(Element element) {
  switch (element.tagName.toLowerCase()) {
    case 'input':
      final input = element as HTMLInputElement;
      final type = (input.getAttribute('type') ?? 'text').toLowerCase();
      if (_unsubmitted.contains(type)) return null;
      if (type == 'checkbox' || type == 'radio') {
        if (!input.checked) return null;
        return input.value.isEmpty ? 'on' : input.value;
      }
      return input.value;
    case 'select':
      return (element as HTMLSelectElement).value;
    case 'textarea':
      return (element as HTMLTextAreaElement).value;
    default:
      return null;
  }
}

/// Serialises a form the way a browser would: named, enabled, successful
/// controls only; unchecked boxes omitted; multi-selects expanded.
String _serialize(HTMLFormElement form) {
  final parts = <String>[];
  final controls = form.elements;
  for (var i = 0; i < controls.length; i++) {
    final control = controls.item(i);
    if (control == null) continue;

    final name = control.getAttribute('name');
    if (name == null || name.isEmpty) continue;
    if (control.hasAttribute('disabled')) continue;

    switch (control.tagName.toLowerCase()) {
      case 'input':
        final input = control as HTMLInputElement;
        final type = (input.getAttribute('type') ?? 'text').toLowerCase();
        if (_unsubmitted.contains(type)) continue;
        if (type == 'checkbox' || type == 'radio') {
          if (input.checked) {
            parts.add(_pair(name, input.value.isEmpty ? 'on' : input.value));
          }
          continue;
        }
        parts.add(_pair(name, input.value));
      case 'select':
        final select = control as HTMLSelectElement;
        if (select.multiple) {
          final options = select.options;
          for (var j = 0; j < options.length; j++) {
            final option = options.item(j);
            if (option == null) continue;
            final flagged = option as HTMLOptionElement;
            if (flagged.selected && !flagged.hasAttribute('disabled')) {
              parts.add(_pair(name, flagged.value));
            }
          }
        } else {
          parts.add(_pair(name, select.value));
        }
      case 'textarea':
        parts.add(_pair(name, (control as HTMLTextAreaElement).value));
      default:
        continue; // <button> and friends are never submitted
    }
  }
  return parts.join('&');
}

String _pair(String name, String value) =>
    '${Uri.encodeQueryComponent(name)}=${Uri.encodeQueryComponent(value)}';

/// Replaces [element]'s target node with the same node taken from the
/// response document â€” the whole point of the runtime: the page updates
/// without navigating, so scroll position and focus survive.
void _swap(Element element, String html) {
  final selector = element.getAttribute('${_prefix}target');
  if (selector == null || selector.isEmpty) {
    console.warn('lahg: data-lahg-target is required to swap'.toJS);
    return;
  }

  final parsed = DOMParser().parseFromString(html.toJS, 'text/html');
  final next = parsed.querySelector(selector);
  if (next == null) {
    console.warn('lahg: target "$selector" missing from response'.toJS);
    return;
  }
  final current = document.querySelector(selector);
  if (current == null) {
    console.warn('lahg: target "$selector" is missing'.toJS);
    return;
  }

  switch (element.getAttribute('${_prefix}swap') ?? 'outerHTML') {
    case 'innerHTML':
      current.innerHTML = next.innerHTML;
      // Swapping the inside of an island root: the new content was rendered
      // from the response's state, so that state replaces the live one.
      final state = next.getAttribute('${_prefix}state');
      if (state != null && current.hasAttribute('${_prefix}island')) {
        current.setAttribute('${_prefix}state', state);
        _islandRoots.remove(current.getAttribute('${_prefix}island'));
      }
    case 'beforeend':
      current.insertAdjacentHTML('beforeend', next.innerHTML);
    default:
      current.outerHTML = next.outerHTML;
  }

  // The response carries its own islands: parse their state and apply their
  // bindings so the swapped-in markup is live immediately.
  _rebindAfterSwap();
}

/// Busy state while a request is in flight: a `lahg-loading` class plus a
/// `disabled` attribute, so a double click cannot fire a second request.
void _busy(Element element, bool on) {
  final flag = element.getAttribute('${_prefix}loading');
  if (flag == 'false' || flag == '0') return;

  if (on) {
    var state = '1';
    if (_disableable.contains(element.tagName.toLowerCase()) &&
        !element.hasAttribute('disabled')) {
      element.setAttribute('disabled', '');
      state = 'disabled';
    }
    element.setAttribute('${_prefix}busy', state);
    element.classList.add('lahg-loading');
  } else {
    final state = element.getAttribute('${_prefix}busy');
    if (state == null) return;
    if (state == 'disabled') element.removeAttribute('disabled');
    element.removeAttribute('${_prefix}busy');
    element.classList.remove('lahg-loading');
  }
}

/// Appends [job] to the serial queue; failures are logged, never thrown â€”
/// a broken interaction must not stop the next one from running.
void _enqueue(Future<void> Function() job) {
  _pending = _pending.then((_) => job()).catchError((Object error) {
    console.error('lahg: $error'.toJS);
  });
}
