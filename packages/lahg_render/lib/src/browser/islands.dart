/// The part of the client runtime that brings server-rendered islands to
/// life: state, hydration, bindings, blocks, `rpc()` calls.
library;

import 'dart:async';
import 'dart:collection';
import 'dart:convert';
import 'dart:js_interop';
import 'dart:math';

import 'package:lahg_core/language.dart'
    show attributeText, decodePart, encodePart, safeAttribute;
import 'package:lahg_dom/browser.dart';
import 'package:lahg_dom/lahg_dom.dart';
import 'package:web/web.dart';

import '../hydration.dart';
import '../island.dart';
import '../json_equality.dart';
import '../reactive.dart';
import '../reconcile.dart';
import '../service_stub.dart';
import 'island_loader.dart' show takeLateProps;
import 'kept_values.dart';
import 'page.dart';
import 'visitor.dart';

/// Prefix of the RPC doors on the server: `POST /_lahg/rpc/<action>`.
const String rpcPrefix = '/_lahg/rpc/';

const String _prefix = 'data-lahg-';

/// Binds every island of the page.
///
/// The islands in [wanted] are bound at once, whatever their
/// `data-lahg-hydrate` says.
void bindIslands([Set<Element> wanted = const {}]) {
  takeLateProps();
  _wanted = {for (final root in wanted) _outermost(root)};
  // For imperative calls through ServiceStub.
  setFetchImpl(_browserFetch);
  _bindIslands();
  if (_isListening) return;
  _isListening = true;
  window.addEventListener('pageshow', _onPageShow.toJS);
  onUserChange = () {
    if (_keptValues.names.isEmpty) return;
    claimKept();
    _keptValues.forgetUnsaved();
    _takeKept();
  };
}

bool _isListening = false;

/// The page is shown: for the first time, or again, when the visitor came
/// back to it and the browser had kept it as it was.
void _onPageShow(PageTransitionEvent event) {
  if (event.persisted) {
    _leaving = null;
    if (hasUserLeft()) _keptValues.forgetUnsaved();
    // Another page may have changed it since.
    _takeKept();
    _islandRoots.forEach(_showLeft);
    // What the queries answered may be long ago.
    _reloadQueries();
    return;
  }
  // Some browsers fill in what was typed before only after the scripts ran.
  _islandRoots.forEach((id, root) {
    final state = _islandStates[id];
    if (state == null || !_islandParts.containsKey(id)) return;
    _passOn(root, state, _changedFields(root));
  });
}

/// Gives the page what the browser keeps now.
void _takeKept() {
  for (final name in _keptValues.names) {
    if (_keptValues.current(name) case (:final value)?) {
      _sharedValues.put(name, value);
    }
  }
}

/// Makes the fields of island [root] that opened the other page show the state
/// again: it did not change, and they still have what was chosen to leave. The
/// page layer does so for fields that follow no state.
void _showLeft(String id, Element root) {
  final state = _islandStates[id];
  if (state == null) return;
  final fields = root.querySelectorAll(
    '[data-lahg-go],[data-lahg-run*=\'"go":\']',
  );
  for (var i = 0; i < fields.length; i++) {
    final field = fields.item(i)! as Element;
    if (!field.matches('input,select,textarea') ||
        field.closest('[data-lahg-island]') != root) {
      continue;
    }
    _show(field, _scopeOf(field, root, state));
  }
}

/// The islands as the page layer sees them.
const IslandLayer islandLayer = _Islands();

Set<Element> _wanted = const {};

class _Islands implements IslandLayer {
  const _Islands();

  @override
  void onEvent(Element target, String type, Event event) =>
      _islandEvent(target, type, event);

  @override
  void rebind() => _rebindAfterSwap();

  @override
  void forget(String id) => _islandRoots.remove(id);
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

  final response = await sendRequest(url, method, headers: headers, body: body);
  final text = (await response.text().toDart).toDart;
  return <String, Object>{'status': response.status, 'body': text};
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

/// Live state per island id. [ReactiveState] is-a `Map<String, Object?>`,
/// so every existing call site that passes it to `evaluateIsland` or
/// `applyIslandUpdates` keeps working unchanged — reads are tracked,
/// writes wake exactly the effects that read the key.
final Map<String, ReactiveState> _islandStates = <String, ReactiveState>{};

/// What a state began with, for `reset` of a `cycle.action()`.
final Expando<Map<String, Object?>> _firstValues = Expando();

ReactiveState _newState(Map<String, Object?> values) {
  final state = ReactiveState(_ctx, values);
  _firstValues[state] = state.toPlain();
  return state;
}

/// What islands share with `cycle.state(first, { share: 'name' })`. A value
/// stays as long as the page, also while no island on it shows it.
final SharedValues _sharedValues = SharedValues(onChange: _keptValues.save);

/// What actions on their way are going to change.
final ExpectedValues _expectedValues = ExpectedValues(_sharedValues);

/// Those that other pages of the site have as well: `{ keep: true }`.
final KeptValues _keptValues = KeptValues();

/// The names of what island [root] shares and the browser keeps.
Set<String> _keptNames(Element root) => {
  ...?root
      .getAttribute('${_prefix}keep')
      ?.split(' ')
      .where((name) => name.isNotEmpty),
};

/// Gives the page what was kept of island [root], as far as it is not there
/// already.
void _restoreKept(Element root, ReactiveState state) {
  final names = _keptNames(root);
  if (names.isEmpty) return;
  _sharedKeys(root).forEach((key, name) {
    if (!names.contains(name) || _keptValues.knows(name)) return;
    _keptValues.start(name, _firstValues[state]?[key]);
    if (_sharedValues.has(name)) return;
    if (_keptValues.read(name) case (:final value)?) {
      _sharedValues.put(name, value);
    }
  });
}

/// Whether the visitor came back to this page or loaded it again, so that the
/// browser may have filled in what was in the fields before.
final bool _isComingBack = () {
  try {
    final entries = window.performance.getEntriesByType('navigation').toDart;
    final entry = entries.firstOrNull as PerformanceNavigationTiming?;
    return entry != null &&
        const {'back_forward', 'reload'}.contains(entry.type);
  } catch (_) {
    return false;
  }
}();

/// The keys that island [root] shares, with the names they are shared by.
Map<String, String> _sharedKeys(Element root) {
  final source = root.getAttribute('${_prefix}share');
  if (source == null) return const {};
  try {
    return islandShares(source);
  } catch (error) {
    console.warn('lahg: $error'.toJS);
    return const {};
  }
}

/// What island [root] uses of the one around it, see [islandProps].
Map<String, String> _propsOf(Element root) => _named(root, 'props');

Map<String, String> _named(Element root, String attribute) {
  final source = root.getAttribute('$_prefix$attribute');
  if (source == null) return const {};
  try {
    return attribute == 'props'
        ? islandProps(source)
        : islandFirstValues(source);
  } catch (error) {
    console.warn('lahg: $error'.toJS);
    return const {};
  }
}

/// Whether island [root] is brought to life by the one around it.
bool _isInner(Element root) => root.hasAttribute('${_prefix}props');

/// Island [root] or, when it is brought to life by one around it, that one.
Element _outermost(Element root) {
  var at = root;
  while (_isInner(at)) {
    final around = at.parentElement?.closest('[data-lahg-island]');
    if (around == null) break;
    at = around;
  }
  return at;
}

/// Root element each live island was bound to — how a rebind after a swap
/// tells an island that stayed in the page from one the response brought.
final Map<String, Element> _islandRoots = <String, Element>{};

/// When island [root] is to be bound.
String _hydrateStrategy(Element root) {
  if (_wanted.contains(root)) return 'immediate';
  // What it shows can change at any time, through another island.
  if (root.hasAttribute('${_prefix}share')) return 'immediate';
  // The same goes for one inside that waits for this one, or it has to ask.
  if (root.querySelector(
        [
          for (final name in const ['share', 'window', 'query'])
            '[data-lahg-props][data-lahg-$name]',
        ].join(','),
      ) !=
      null) {
    return 'immediate';
  }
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

void _scheduleIslandBind(
  Element root,
  String id,
  ReactiveState state, {
  bool rendered = true,
}) {
  if (_isInner(root)) return; // see [_bindInner]
  final strategy = _hydrateStrategy(root);
  void bindNow() {
    // If a rebind/dispose happened, skip stale scheduled work.
    if (_islandStates[id] != state) return;
    _bindIslandNow(root, id, state, rendered: rendered);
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

  // Before any is bound: that binds those inside of it as well.
  _startFromMarkers(fresh);

  kept.forEach((id, island) {
    if (_isInner(island.root)) return;
    final status = island.root.getAttribute('${_prefix}hydrate-status');
    if (status == 'hydrated') {
      _bindIslandNow(island.root, id, island.state);
    } else {
      _scheduleIslandBind(island.root, id, island.state);
    }
  });
  _scheduleAll(fresh);
  // Kept islands already resolved theirs, or still have it in flight.
  _askQueries(fresh.values);
}

/// Binds every island on the page: state in, effects out.
///
/// Runs once at start-up; swaps go through [_rebindAfterSwap].
///
/// Two sources of state, in order of authority:
///
/// 1. **The hydration payload** (`#__lahg_hydration__`, schema v1) when it
///    parses: [planHydration] decides each island's effective state (the
///    payload wins any disagreement with the marker), every disagreement
///    is reported as data — a console line plus a
///    `data-lahg-hydration="mismatch"` marker on the island root — and
///    only a *rejected* payload falls through.
/// 2. **The `data-lahg-state` markers** alone: no payload, or one this
///    runtime refused. Markers are authoritative and no mismatch is
///    reported — there is no second opinion to compare against.
void _bindIslands() {
  disposeAllIslands();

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
    _startFromMarkers(rootsById);
  }
  // Only now that all have their state: one binds those inside of it as well.
  _scheduleAll(rootsById);

  // Resolve pending service queries via ServiceStub — their writes go
  // through ReactiveState and wake only the effects that read the key.
  _askQueries(rootsById.values);
}

/// Binds the islands [roots] that have a state, each when it wants to be.
void _scheduleAll(Map<String, Element> roots) => roots.forEach((id, root) {
  if (_islandStates[id] case final state? when _islandRoots[id] == root) {
    _scheduleIslandBind(root, id, state);
  }
});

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
      'lahg: hydration payload rejected [$code]: $detail — '
              'falling back to state markers'
          .toJS,
    );
    return null;
  }
}

/// Starts the islands of the page from [payload]: the plan decides every
/// island's effective state, each disagreement is reported, and only islands
/// the plan accepts get one.
///
/// Islands the plan refuses (a document island with no usable marker)
/// keep their markup untouched — reported, never guessed at.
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
    _islandStates[island.id] = _newState(island.state);
    _islandRoots[island.id] = root;
  }
}

/// The no-payload path: every island's `data-lahg-state` marker is the
/// whole truth, exactly as before hydration metadata existed.
void _startFromMarkers(Map<String, Element> rootsById) {
  rootsById.forEach((id, root) {
    try {
      _islandStates[id] = _newState(
        islandState(root.getAttribute('${_prefix}state') ?? '{}'),
      );
      _islandRoots[id] = root;
    } catch (error) {
      console.warn('lahg: $error'.toJS);
    }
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

class _EachHost implements ReconcileHost<Node> {
  _EachHost(this.container, this.start, this.end);
  final Node container;
  final Comment start;
  final Comment end;

  @override
  Node? previousSibling(Node node) {
    for (var n = node.previousSibling; n != null && n != start;) {
      if (_isRowEnd(n)) {
        var depth = 0;
        for (n = n.previousSibling; n != null; n = n.previousSibling) {
          if (_isRowEnd(n)) depth++;
          if (_isRowStart(n) && depth-- == 0) return n;
        }
        return null;
      }
      if (_isRow(n)) return n;
      n = n.previousSibling;
    }
    return null;
  }

  @override
  Node? nextSibling(Node node) {
    for (var n = _lastOfRow(node).nextSibling; n != null && n != end;) {
      if (_isRow(n)) return n;
      n = n.nextSibling;
    }
    return null;
  }

  @override
  void insertBefore(Node node, Node? reference) {
    for (final part in _nodesOfRow(node)) {
      container.insertBefore(part, reference ?? end);
    }
  }

  @override
  void remove(Node node) {
    for (final part in _nodesOfRow(node)) {
      part.parentNode?.removeChild(part);
    }
  }
}

// A row is an element, or what stands between the comments
// `<!--lahg:row:key-->` and `<!--/lahg:row-->`: several elements, a text, or
// a conditional. The first of its nodes stands for all of them.

const String _rowStart = 'lahg:row:';

bool _isRowStart(Node node) =>
    node.nodeType == Node.COMMENT_NODE &&
    (node.nodeValue ?? '').startsWith(_rowStart);

bool _isRowEnd(Node node) =>
    node.nodeType == Node.COMMENT_NODE && node.nodeValue == '/lahg:row';

bool _isRow(Node node) => node.nodeType == Node.ELEMENT_NODE
    ? !_isTemplate(node as Element)
    : _isRowStart(node);

/// The last node of the row that starts with [first]. A list inside a row of
/// this kind has its rows between comments of its own.
Node _lastOfRow(Node first) {
  if (!_isRowStart(first)) return first;
  var depth = 0;
  for (var node = first.nextSibling; node != null; node = node.nextSibling) {
    if (_isRowStart(node)) depth++;
    if (_isRowEnd(node) && depth-- == 0) return node;
  }
  return first;
}

List<Node> _nodesOfRow(Node first) {
  final last = _lastOfRow(first);
  final nodes = [first];
  for (Node? node = first; node != null && node != last;) {
    node = node.nextSibling;
    if (node != null) nodes.add(node);
  }
  return nodes;
}

Object? _evalEachKey(
  _Part part,
  String itemName,
  String? indexName,
  String? keyExpr,
  Object? item,
  int index,
) {
  if (keyExpr == null || keyExpr.isEmpty) return '$index';
  final outer = part.scope;
  try {
    final value = evaluateIsland(
      keyExpr,
      state: ScopedState({
        if (outer is ScopedState) ...outer.locals,
        itemName: item,
        ?indexName: index,
      }, part.state),
    );
    return value == null ? '$index' : '$value';
  } catch (_) {
    return '$index';
  }
}

/// What is bound inside one part of an island: the island itself, the branch
/// a conditional shows, or a row of a list. Parts nest like the blocks they
/// stand for, and ending one ends everything inside it.
class _Part {
  _Part(this.islandId, this.state, this.scope, [this._whole]);

  /// The part that is the island itself, or `null` when this one is it.
  final _Part? _whole;

  /// What waits until the state of the island is what the page has in common,
  /// `null` once it is.
  List<void Function()>? _untilJoined = [];

  /// Runs [action] once the island shares its state with the others.
  void whenJoined(void Function() action) {
    final whole = _whole ?? this;
    if (whole._untilJoined case final waiting?) {
      waiting.add(action);
    } else {
      action();
    }
  }

  void joined() {
    final waiting = _untilJoined;
    _untilJoined = null;
    waiting?.forEach((action) => action());
  }

  final String islandId;
  final ReactiveState state;

  /// What expressions here see: the state, under the items of the rows around.
  final Map<String, Object?> scope;

  final List<Effect> _effects = [];
  final Set<_Part> _inner = {};
  final List<void Function()> _ends = [];

  /// Runs [end] when this part ends.
  void onEnd(void Function() end) => _ends.add(end);

  /// A part inside this one; [locals] are visible there on top of [scope].
  _Part inside([Map<String, Object?>? locals]) {
    final outer = scope;
    final part = _Part(
      islandId,
      state,
      locals == null
          ? outer
          : ScopedState({
              if (outer is ScopedState) ...outer.locals,
              ...locals,
            }, state),
      _whole ?? this,
    );
    _inner.add(part);
    return part;
  }

  /// Runs [body] now, and again whenever state it read changes.
  void follow(String what, void Function() body) {
    final effect = Effect(state, body, label: '$islandId:$what');
    _effects.add(effect);
    effect.run();
  }

  void endInner(_Part? part) {
    if (part != null && _inner.remove(part)) part.end();
  }

  void end() {
    for (final part in _inner) {
      part.end();
    }
    _inner.clear();
    for (final end in _ends) {
      end();
    }
    _ends.clear();
    for (final effect in _effects) {
      effect.dispose();
    }
    _effects.clear();
  }
}

/// The islands that are bound.
final Map<String, _Part> _islandParts = <String, _Part>{};
final List<void Function()> _pendingCancels = <void Function()>[];
final Map<String, List<void Function()>> _islandCancels =
    <String, List<void Function()>>{};

/// Ends one island: its effects, its state and hydration still to come. Safe
/// to call for ids that are unknown or ended already.
void disposeIsland(String islandId) {
  final cancels = _islandCancels.remove(islandId) ?? const <void Function()>[];
  for (final cancel in cancels) {
    try {
      cancel();
    } catch (_) {}
    _pendingCancels.remove(cancel);
  }
  _islandParts.remove(islandId)?.end();
  final state = _islandStates.remove(islandId);
  if (state != null) _sharedValues.leave(state);
  // Marks the element, so a later swap elsewhere does not revive the island.
  _islandRoots.remove(islandId)?.setAttribute('${_prefix}disposed', '');
}

/// Ends all islands, and forgets what they shared.
void disposeAllIslands() {
  _disposeIslands();
  _sharedValues.clear();
  _keptValues.clear();
}

/// Ends every island before the page is bound again, so that those which were
/// swapped out let go of their elements.
void _disposeIslands() {
  for (final cancel in _pendingCancels) {
    try {
      cancel();
    } catch (_) {}
  }
  _pendingCancels.clear();
  _islandCancels.clear();
  for (final part in _islandParts.values) {
    part.end();
  }
  _islandParts.clear();
  _islandStates.values.forEach(_sharedValues.leave);
  _islandStates.clear();
  _islandRoots.clear();
}

/// Binds island [root] right away: one effect for each element with bindings
/// and each block, and one that keeps `data-lahg-state` in step.
///
/// An effect runs once now, when the page shows the same already, and then
/// only when state its expressions read changes. Without [rendered], the page
/// may show something else, see [_bindNodes].
void _bindIslandNow(
  Element root,
  String id,
  ReactiveState state, {
  bool rendered = true,
}) {
  root.setAttribute('${_prefix}hydrate-status', 'hydrated');
  // Binding writes the state into them.
  final changed = _changedFields(root);
  _islandParts.remove(id)?.end();
  final part = _islandParts[id] = _Part(id, state, state);
  _bindNodes(root.firstChild, null, part, rendered: rendered);
  if (_hasBindings(root)) {
    part.follow('root', () => _applyBindings(root, state));
  }
  listenTo(root);
  _bindReactions(root, part);
  // What a later swap or a fallback reads.
  final props = _propsOf(root);
  part.follow('state', () {
    try {
      final own = {
        for (final key in state.keys)
          if (!props.containsKey(key)) key: state[key],
      };
      root.setAttribute('${_prefix}state', jsonEncode(own));
    } catch (error) {
      console.warn('lahg: island state is not serialisable: $error'.toJS);
    }
  });
  // Only now: binding took it that the page shows the state it was sent with.
  _restoreKept(root, state);
  _sharedValues.join(state, _sharedKeys(root));
  _followWindow(root, part);
  _followQueries(root, part);
  _passOn(root, state, changed);
  // Otherwise it has to be in step with the island around it first.
  if (!_isInner(root)) part.joined();
}

/// Binds island [root], which lies in [part] of the island around it, as far as
/// that is up to the other one: when it uses something of that one, or came
/// with a copy of a template. The server's others are bound with the page.
///
/// What it uses is in the state of both. State is the same at any time, and
/// may change in either. An item of a list has a [part] of its own, which is
/// bound anew when the item is another one; the island stays and gets it.
void _bindInner(Element root, _Part part, {required bool rendered}) {
  final isCopy = !rendered && _adoptIsland(root);
  final props = _propsOf(root);
  if (props.isEmpty && !isCopy) return;
  final state = _stateOf(root);
  final id = root.getAttribute('${_prefix}island');
  if (state == null || id == null) return;

  final around = part.state;
  final locals = switch (part.scope) {
    final ScopedState scope => scope.locals,
    _ => const <String, Object?>{},
  };
  final first = _firstValues[state] ??= {};
  final shared = <String, String>{};
  props.forEach((key, source) {
    if (locals.containsKey(source)) {
      state[key] = first[key] = locals[source];
    } else {
      state[key] = around.peek(source);
      first[key] = _firstValues[around]?[source];
      shared[key] = source;
    }
  });
  if (isCopy) {
    _named(root, 'first').forEach((key, source) {
      try {
        // Read once, and not followed by what copies the template.
        final value = evaluateIsland(source, state: state.toPlain());
        state[key] = first[key] = value;
      } catch (error) {
        console.warn('lahg: first value of $key failed: $error'.toJS);
      }
    });
  }
  if (props.isEmpty) {
    _scheduleIslandBind(root, id, state, rendered: false);
  } else if (!_islandParts.containsKey(id)) {
    _bindIslandNow(root, id, state, rendered: !isCopy);
  }
  part.whenJoined(() {
    if (_islandStates[id] != state) return; // ended meanwhile
    _sharedValues.join(state, {
      for (final MapEntry(:key, value: source) in shared.entries)
        key: _sharedValues.nameOf(around, source),
    });
    if (props.isNotEmpty) _islandParts[id]?.joined();
  });
  if (_askedWith[state] == null) _askSoon(root);
}

// ---------------------------------------------------------------------------
// Fields that were filled in before the island knew of it
// ---------------------------------------------------------------------------

/// What a field had in it: its text, or whether it was checked.
typedef _Filled = ({Element field, String value, bool checked});

/// What the handler of a field was told last.
final Expando<String> _told = Expando();

/// The fields of island [root] that do not have in them what the server
/// rendered: the visitor was faster than the script, or came back to the page
/// and the browser filled in what was typed before.
List<_Filled> _changedFields(Element root) {
  const fields = 'input,textarea,select';
  final inside = root.querySelectorAll(fields);
  return [
    for (final field in [
      if (root.matches(fields)) root,
      for (var i = 0; i < inside.length; i++) inside.item(i)! as Element,
    ])
      if (_isChanged(field) && field.closest('[data-lahg-island]') == root)
        (field: field, value: _valueOf(field), checked: _isChecked(field)),
  ];
}

bool _isChanged(Element field) {
  switch (field.tagName.toLowerCase()) {
    case 'input':
      field as HTMLInputElement;
      switch (field.type) {
        case 'hidden' || 'submit' || 'button' || 'reset' || 'image' || 'file':
          return false;
        case 'checkbox' || 'radio':
          return field.checked != field.defaultChecked;
      }
      if (field.value == field.defaultValue) return false;
      // Browsers correct what does not fit the type.
      final same = field.cloneNode() as HTMLInputElement;
      return field.value != (same..value = field.defaultValue).value;
    case 'textarea':
      field as HTMLTextAreaElement;
      if (field.value == field.defaultValue) return false;
      final same = field.cloneNode() as HTMLTextAreaElement;
      return field.value != (same..value = field.defaultValue).value;
    case 'select':
      field as HTMLSelectElement;
      var rendered = -1;
      var first = -1;
      for (var i = 0; i < field.options.length; i++) {
        final option = field.options.item(i)! as HTMLOptionElement;
        if (option.defaultSelected) rendered = i;
        if (first < 0 && !option.matches(':disabled')) first = i;
      }
      // Several values have no event a handler could read them from.
      return !field.multiple &&
          field.selectedIndex >= 0 &&
          field.selectedIndex != (rendered < 0 ? first : rendered);
  }
  return false;
}

String _valueOf(Element field) => switch (field.tagName.toLowerCase()) {
  'input' => (field as HTMLInputElement).value,
  'textarea' => (field as HTMLTextAreaElement).value,
  'select' => (field as HTMLSelectElement).value,
  _ => '',
};

bool _isCheckable(Element field) =>
    field.matches('input[type=checkbox],input[type=radio]');

bool _isChecked(Element field) =>
    _isCheckable(field) && (field as HTMLInputElement).checked;

/// Tells the state what is in the fields [filled], through the `onInput` and
/// `onChange` they have.
///
/// Only what changes the state in the browser runs: nothing is sent to the
/// server because a page is shown. A field without such a handler keeps its
/// text, like one the visitor types into.
void _passOn(Element root, ReactiveState state, List<_Filled> filled) {
  for (final (:field, :value, :checked) in filled) {
    if (!field.isConnected || _told[field] == '$checked $value') continue;
    final scope = _scopeOf(field, root, state);
    if (_shownBy(field, scope) case final shown?
        when shown == (_isCheckable(field) ? '$checked' : value)) {
      continue;
    }
    // What was kept is newer than what the browser remembers of the field.
    if (_isComingBack && _isKeptIn(field, root)) {
      _show(field, scope);
      continue;
    }
    if (_isCheckable(field)) {
      (field as HTMLInputElement).checked = checked;
    } else {
      _setInputValue(field, value);
    }
    // Of a group of radio buttons the one that is on now has the say.
    if (!checked && field.matches('input[type=radio]')) continue;

    var isTold = false;
    for (final type in const ['input', 'change']) {
      final owner = handlerOf(field, type);
      if (owner == null || owner.closest('[data-lahg-island]') != root) {
        continue;
      }
      if (_callOf(owner, type) != null) continue;
      if (_stepsOf(owner, type) case final steps?) {
        if (!changesStateOnly(steps)) continue;
        _runSteps(owner, root, steps, scope, {
          'type': type,
          'target': _elementState(field),
        });
        isTold = true;
      } else if (_runUpdates(owner, type, scope, {
        'type': type,
        'target': _elementState(field),
      })) {
        isTold = true;
      }
    }
    if (!isTold) continue;
    _told[field] = '$checked $value';
    // The handler may have made something else of it.
    _show(field, scope);
  }
}

/// Puts into [field] what the state [scope] wants there.
void _show(Element field, Map<String, Object?> scope) {
  if (_shownBy(field, scope) case final shown?) {
    if (_isCheckable(field)) {
      (field as HTMLInputElement).checked = shown == 'true';
    } else {
      _setInputValue(field, shown);
    }
  }
}

/// Whether what somebody enters in [field] of island [root] goes to state that
/// the browser keeps.
bool _isKeptIn(Element field, Element root) {
  final names = _keptNames(root);
  if (names.isEmpty) return false;
  final shares = _sharedKeys(root);
  try {
    return [
      for (final type in const ['input', 'change'])
        if (handlerOf(field, type) case final owner?) ...[
          ...?islandEvents(owner.getAttribute('${_prefix}on') ?? '')[type],
          ...stateSetBy(_stepsOf(owner, type) ?? const []),
        ],
    ].any((key) => names.contains(shares[key]));
  } catch (_) {
    return false; // reported when the event comes
  }
}

/// What the state [scope] wants in [field], as a text or `'true'`/`'false'`,
/// or `null` when the field is not bound to it.
String? _shownBy(Element field, Map<String, Object?> scope) {
  try {
    if (_isCheckable(field)) {
      final source = islandAttributes(
        field.getAttribute('${_prefix}attrs') ?? '',
      )['checked'];
      if (source == null) return null;
      return '${attributeText('checked', evaluateIsland(source, state: scope)) != null}';
    }
    final source = field.getAttribute('${_prefix}value');
    if (source == null) return null;
    return islandInputValue(evaluateIsland(source, state: scope));
  } catch (_) {
    return null; // reported where it is bound
  }
}

/// Binds the siblings from [first] up to [end], and what is below them.
///
/// [rendered] says that they show the state as it is now, because the server
/// rendered them from it. A copy of a template shows an example instead, and
/// its blocks have to be brought up to date.
void _bindNodes(Node? first, Node? end, _Part part, {required bool rendered}) {
  for (var node = first; node != null && node != end; node = node.nextSibling) {
    if (node.nodeType == Node.ELEMENT_NODE) {
      _bindElement(node as Element, part, rendered: rendered);
      continue;
    }
    if (node.nodeType != Node.COMMENT_NODE) continue;
    final text = node.nodeValue ?? '';
    final kind = text.startsWith('lahg:block:')
        ? 'block'
        : text.startsWith('lahg:each:')
        ? 'each'
        : null;
    if (kind == null) continue;
    final start = node as Comment;
    final id = text.substring('lahg:$kind:'.length);
    final last = _endOfBlock(start, kind, id);
    if (last == null) continue;
    if (kind == 'block') {
      _bindConditional(start, last, id, part, rendered: rendered);
    } else {
      _bindList(start, last, id, part, rendered: rendered);
    }
    node = last;
  }
}

void _bindElement(Element element, _Part part, {required bool rendered}) {
  if (element.hasAttribute('${_prefix}island')) {
    // It has a state of its own.
    _bindInner(element, part, rendered: rendered);
    return;
  }
  if (_isTemplate(element)) return;
  if (part.scope case final ScopedState scope) _itemScopes[element] = scope;
  // First what is inside: a <select> takes a value only once it has the option.
  _bindNodes(element.firstChild, null, part, rendered: rendered);
  if (_hasBindings(element)) {
    part.follow('bind', () => _applyBindings(element, part.scope));
  }
  // A copy of a template may be the first to have such an event.
  listenTo(element);
  _bindReactions(element, part);
}

// ---------------------------------------------------------------------------
// The window, and what components do on their own
// ---------------------------------------------------------------------------

/// Keeps the state that has values of the window (`data-lahg-window`) in step
/// with it. Until now it had what the server took for them.
void _followWindow(Element root, _Part part) {
  final source = root.getAttribute('${_prefix}window');
  if (source == null) return;
  final Map<String, String> names;
  try {
    names = islandWindow(source);
  } catch (error) {
    console.warn('lahg: $error'.toJS);
    return;
  }
  void read() => names.forEach((key, name) {
    part.state[key] = readWindowValue(name);
  });
  read();
  part.onEnd(watchWindow(names.values.toSet(), read));
}

/// Starts what `cycle.on`, `cycle.after` and `cycle.every` were given and the
/// server wrote on [element]. It ends with [part].
void _bindReactions(Element element, _Part part) {
  try {
    if (element.getAttribute('${_prefix}listen') case final source?) {
      for (final listener in islandListeners(source)) {
        _bindListener(element, part, listener);
      }
    }
    if (element.getAttribute('${_prefix}timers') case final source?) {
      final timers = islandTimers(source);
      final runs = _timerRuns[element] ??= [
        for (final _ in timers) _TimerRun(),
      ];
      for (final (i, timer) in timers.indexed) {
        _bindTimer(element, part, timer, runs[i]);
      }
    }
  } catch (error) {
    console.warn('lahg: $error'.toJS);
  }
}

/// Whether [condition] holds in [part].
bool _holds(String condition, _Part part) {
  try {
    return isIslandTruthy(evaluateIsland(condition, state: part.scope));
  } catch (error) {
    console.warn('lahg: when failed: $error'.toJS);
    return false;
  }
}

void _bindListener(Element element, _Part part, IslandListener listener) {
  final (:event, :keys, :inside, :outside, when: condition, :steps) = listener;
  final reach = domEvents[event];
  if (reach == null) return;
  final combos = [for (final key in keys) KeyCombo.parse(key)];
  final handler = ((Event event) {
    if (combos.isNotEmpty && !isPressOf(event, combos)) return;
    if (inside.isNotEmpty || outside.isNotEmpty) {
      // Where it happened, also when that has left the page meanwhile.
      final path = event.composedPath().toDart;
      bool isIn(String name) =>
          path.contains(_elementCalled(name, element) as JSAny?);
      if (inside.isNotEmpty && !inside.any(isIn) || outside.any(isIn)) return;
    }
    _runSteps(
      element,
      element.closest('[data-lahg-island]')!,
      steps,
      part.scope,
      _eventOf(event, element),
      event,
    );
  }).toJS;
  final EventTarget source = reach == DomReach.window ? window : document;
  final capture = reach == DomReach.captured || reach == DomReach.own;
  void start() => source.addEventListener(
    event,
    handler,
    AddEventListenerOptions(
      capture: capture,
      passive: passiveEvents.contains(event),
    ),
  );
  void stop() => source.removeEventListener(event, handler, capture.toJS);

  part.onEnd(stop);
  if (condition == null) return start();
  var isOn = false;
  part.follow('on:$event', () {
    final wanted = _holds(condition, part);
    if (wanted == isOn) return;
    isOn = wanted;
    // It does not hear the event that made it wanted.
    wanted ? start() : stop();
  });
}

/// How far a timer is. This outlives a new binding of its element, as after a
/// swap elsewhere in the page: it goes on then, and does not start again.
class _TimerRun {
  /// What it runs for, `null` while it does not.
  String? cause;

  /// When it is over, as [currentTime] tells it.
  double due = 0;
  bool isDone = false;
}

final Expando<List<_TimerRun>> _timerRuns = Expando();

void _bindTimer(Element element, _Part part, IslandTimer timer, _TimerRun run) {
  final (:time, :isRepeated, when: condition, :steps) = timer;
  Timer? running;
  var pause = 0.0;

  void schedule() {
    final left = max(0, run.due - currentTime());
    running = Timer(Duration(microseconds: (left * 1000).round()), () {
      running = null;
      if (isRepeated) {
        final now = currentTime();
        run.due += pause;
        // The computer slept, or the browser held it back.
        if (run.due < now) run.due = now + pause;
        schedule();
      } else {
        run.isDone = true;
      }
      _runSteps(
        element,
        element.closest('[data-lahg-island]')!,
        steps,
        part.scope,
        const {'type': 'timer'},
      );
    });
  }

  part.onEnd(() => running?.cancel());
  part.follow('timer', () {
    String? cause;
    try {
      final value = condition == null
          ? true
          : evaluateIsland(condition, state: part.scope);
      final milliseconds = evaluateIsland(time, state: part.scope);
      if (isIslandTruthy(value)) {
        if (milliseconds is! num || !milliseconds.isFinite) {
          throw IslandException('"$milliseconds" is no time');
        }
        // What a browser can wait for.
        pause = milliseconds.toDouble().clamp(isRepeated ? 10 : 0, 0x7fffffff);
        cause = jsonEncode([value, milliseconds]);
      }
    } catch (error) {
      console.warn('lahg: timer failed: $error'.toJS);
    }
    if (cause != run.cause) {
      running?.cancel();
      running = null;
      run
        ..cause = cause
        ..isDone = false
        ..due = currentTime() + pause;
    }
    if (cause != null && !run.isDone && running == null) schedule();
  });
}

/// The element that a component calls [name] with `ref`, seen from [from]:
/// the nearest one, since every row of a list has its own.
Element? _elementCalled(String name, Element from) {
  final selector = '[${_prefix}ref="$name"]';
  for (Element? at = from; at != null; at = at.parentElement) {
    if (at.getAttribute('${_prefix}ref') == name) return at;
    if (at.querySelector(selector) case final found?) return found;
  }
  return document.querySelector(selector);
}

/// What the handler of [_element] does with the page.
class _Page implements IslandPage {
  _Page(this._element, this._root, this._event) : _target = _event?.target;

  final Element _element;
  final Element _root;
  final Event? _event;

  /// The event forgets it once it is over.
  final EventTarget? _target;

  Element? _find(IslandElement wanted) {
    // What the steps before have changed is on the page then.
    _ctx.flushNow();
    final (:at, :find) = wanted;
    final Element? found;
    switch (at) {
      case r'$current':
        found = _element;
      case r'$target':
        final target = _target;
        found = target != null && target.isA<Element>()
            ? target as Element
            : null;
      default:
        // The change may have taken away where it started.
        found = _elementCalled(at, _element.isConnected ? _element : _root);
        if (found == null) {
          console.warn(
            'lahg: no element of the page has the ref of cycle.element() that '
                    'a handler uses'
                .toJS,
          );
        }
    }
    return find == null ? found : found?.querySelector(find);
  }

  @override
  void onElement(IslandElement element, String method, List<Object?> args) {
    if (_find(element) case final found?) {
      runElementMethod(
        found,
        method,
        args,
        find: (argument) => switch (islandElement(argument)) {
          final other? => _find(other),
          null => null,
        },
      );
    }
  }

  @override
  Object? valueOf(IslandElement element, String name) =>
      readElementValue(_find(element), name);

  @override
  Object? onWindow(String method, List<Object?> args) {
    _ctx.flushNow();
    return runWindowMethod(method, args);
  }

  @override
  void preventDefault() => _event?.preventDefault();
}

/// Gives an island a state that came with a copy of a template, and says
/// whether [root] is one.
bool _adoptIsland(Element root) {
  final wanted = root.getAttribute('${_prefix}island');
  if (wanted == null || wanted.isEmpty || _islandRoots[wanted] == root) {
    return false;
  }
  var id = wanted;
  for (var n = 2; _islandRoots.containsKey(id); n++) {
    id = '$wanted~$n';
  }
  if (id != wanted) root.setAttribute('${_prefix}island', id);
  _startFromMarkers({id: root});
  return _islandRoots[id] == root;
}

/// The islands in [node], which leaves the page.
void _endIslandsIn(Node node) {
  if (node.nodeType != Node.ELEMENT_NODE) return;
  final element = node as Element;
  void end(Element root) {
    final id = root.getAttribute('${_prefix}island');
    if (id != null && _islandRoots[id] == root) disposeIsland(id);
  }

  end(element);
  final roots = element.querySelectorAll('[data-lahg-island]');
  for (var i = 0; i < roots.length; i++) {
    end(roots.item(i)! as Element);
  }
}

bool _isTemplate(Element element) =>
    element.tagName.toLowerCase() == 'template';

/// The comment that ends the block which [start] begins:
/// `<!--/lahg:block-->`, where the id may be repeated.
Comment? _endOfBlock(Comment start, String kind, String id) {
  final endOf = '/lahg:$kind';
  var nested = 0;
  for (var node = start.nextSibling; node != null; node = node.nextSibling) {
    if (node.nodeType != Node.COMMENT_NODE) continue;
    final text = node.nodeValue ?? '';
    if (text == '$endOf:$id') return node as Comment;
    if (text.startsWith('lahg:$kind:')) nested++;
    if (text != endOf && !text.startsWith('$endOf:')) continue;
    if (nested-- == 0) return node as Comment;
  }
  return null;
}

/// The templates of block [id], which stand between its comments.
List<HTMLTemplateElement> _templatesOf(Comment start, Comment end, String id) =>
    [
      for (
        var node = start.nextSibling;
        node != null && node != end;
        node = node.nextSibling
      )
        if (_isTemplateOf(node, id)) node as HTMLTemplateElement,
    ];

bool _isTemplateOf(Node node, String id) =>
    node.nodeType == Node.ELEMENT_NODE &&
    _isTemplate(node as Element) &&
    node.getAttribute('data-lahg-block-id') == id;

/// The branch that the conditional behind a start comment shows, `-1` for
/// none. It outlives a rebind, which keeps what the page shows.
final Expando<int> _shownBranches = Expando<int>();

/// Follows `test && <A />` and `test ? <A /> : <B />`.
void _bindConditional(
  Comment start,
  Comment end,
  String id,
  _Part part, {
  required bool rendered,
}) {
  final templates = _templatesOf(start, end, id);
  final test = templates.firstOrNull?.getAttribute('data-lahg-test') ?? '';
  final kind = templates.firstOrNull?.getAttribute('data-lahg-kind') ?? 'show';
  final branches = <int, HTMLTemplateElement>{
    for (final template in templates)
      ?int.tryParse(template.getAttribute('data-lahg-branch') ?? ''): template,
  };

  _Part? shown;
  void bindShown({required bool rendered, Node? first}) {
    shown = part.inside();
    _bindNodes(first ?? start.nextSibling, end, shown!, rendered: rendered);
  }

  if (test.isEmpty) return bindShown(rendered: rendered);

  part.follow('block:$id', () {
    final int wanted;
    try {
      wanted = _ifBranchFor(kind, evaluateIsland(test, state: part.scope));
    } catch (error) {
      console.warn('lahg: block $id test failed: $error'.toJS);
      if (shown == null) bindShown(rendered: rendered);
      return;
    }
    final now = _shownBranches[start] ?? (rendered ? wanted : null);
    _shownBranches[start] = wanted;
    if (now == wanted) {
      if (shown == null) bindShown(rendered: rendered);
      return;
    }

    part.endInner(shown);
    shown = null;
    for (var node = start.nextSibling; node != null && node != end;) {
      final next = node.nextSibling;
      if (!_isTemplateOf(node, id)) {
        _endIslandsIn(node);
        node.parentNode?.removeChild(node);
      }
      node = next;
    }
    final template = branches[wanted];
    if (template == null) return;
    final content = template.content.cloneNode(true);
    final first = content.firstChild;
    if (first == null) return;
    end.parentNode!.insertBefore(content, end);
    bindShown(rendered: false, first: first);
  });
}

int _ifBranchFor(String kind, Object? value) {
  final truthy = isIslandTruthy(value);
  if (kind == 'ternary') return truthy ? 0 : 1;
  return truthy ? 1 : -1; // show
}

/// What the expressions inside a list row see: its item and index, and those
/// of the rows around it, over the island's state.
final Expando<ScopedState> _itemScopes = Expando<ScopedState>();

/// The state handlers on [element] read: the row's scope inside a list of
/// island [root], else [state] itself. Writing goes to [state] either way.
Map<String, Object?> _scopeOf(
  Element element,
  Element root,
  ReactiveState state,
) {
  for (Element? at = element; at != null && at != root;) {
    if (_itemScopes[at] case final scope?) return scope;
    at = at.parentElement;
  }
  return state;
}

/// Follows `items.map((item, index) => <Row />)`.
void _bindList(
  Comment start,
  Comment end,
  String id,
  _Part part, {
  required bool rendered,
}) {
  final template = _templatesOf(start, end, id).firstOrNull;
  final source = template?.getAttribute('data-lahg-each') ?? '';
  final itemName = template?.getAttribute('data-lahg-item') ?? '';
  if (template == null || source.isEmpty || itemName.isEmpty) return;
  final indexName = template.getAttribute('data-lahg-index');
  final keyExpr = template.getAttribute('data-lahg-key');

  final rows = <Node, ({Object? item, int index, _Part part})>{};
  var isFirst = true;

  void bindRow(Node node, Object? item, int index, bool rendered) {
    final before = rows[node];
    if (before != null) {
      // Nothing a row can see has changed, except state it follows itself.
      if (before.index == index && identical(before.item, item)) return;
      part.endInner(before.part);
    }
    final row = part.inside({itemName: item, ?indexName: index});
    rows[node] = (item: item, index: index, part: row);
    _itemScopes[node] = row.scope as ScopedState;
    if (_isRowStart(node)) {
      _bindNodes(node.nextSibling, _lastOfRow(node), row, rendered: rendered);
    } else {
      _bindElement(node as Element, row, rendered: rendered);
    }
  }

  final host = _EachHost(start.parentNode!, start, end);

  void remove(Node node) {
    part.endInner(rows.remove(node)?.part);
    _nodesOfRow(node).forEach(_endIslandsIn);
    host.remove(node);
  }

  void refresh(List<Object?> items) {
    var current = _readEachItems(start, end);
    if (isFirst) {
      isFirst = false;
      final known = current.every((row) => _itemScopes[row.node] != null);
      if (!known && !rendered) {
        // The rows of an example.
        for (final row in current) {
          remove(row.node);
        }
        current = [];
      } else if (!known) {
        final keys = _uniqueEachKeys([for (final row in current) row.key]);
        for (final (i, row) in current.indexed) {
          if (keys[i] == row.key) continue;
          _setRowKey(row.node, '${keys[i]}');
          current[i] = (key: keys[i], node: row.node);
        }
        if (current.length == items.length) {
          for (final (i, row) in current.indexed) {
            bindRow(row.node, items[i], i, true);
          }
          return;
        }
      }
    }

    // Before they leave, while their nodes still stand together.
    final wanted = _uniqueEachKeys([
      for (final (i, item) in items.indexed)
        _evalEachKey(part, itemName, indexName, keyExpr, item, i),
    ]);
    final kept = wanted.toSet();
    for (final row in current) {
      if (!kept.contains(row.key)) remove(row.node);
    }

    reconcileList<Node>(
      host,
      [
        for (final row in current)
          if (kept.contains(row.key)) row,
      ],
      wanted,
      (key, _) {
        final content = _copyForRow(template);
        Node? row = content.firstChild;
        while (row != null && !_isRow(row)) {
          row = row.nextSibling;
        }
        row ??= content.appendChild(document.createElement('span'));
        _setRowKey(row, '$key');
        return row;
      },
    );
    for (final (i, row) in _readEachItems(start, end).indexed) {
      if (i < items.length) bindRow(row.node, items[i], i, false);
    }
  }

  part.follow('each:$id', () {
    final List<Object?> items;
    try {
      final value = _isName.hasMatch(source)
          ? part.scope[source]
          : evaluateIsland(source, state: part.scope);
      items = value is List ? List<Object?>.of(value) : const <Object?>[];
    } catch (error) {
      console.warn('lahg: each $id eval failed: $error'.toJS);
      return;
    }
    refresh(items);
  });
}

int _copies = 0;

/// What [template] holds, for one more row. The ids that `useId` gave its
/// example (`data-lahg-ids`) are other ones in every copy.
Node _copyForRow(HTMLTemplateElement template) {
  final content = template.content.cloneNode(true) as DocumentFragment;
  if (template.getAttribute('data-lahg-ids') case final ids?) {
    final copy = '-${++_copies}:';
    _renameIds(content, {
      for (final id in ids.split(' '))
        id: '${id.substring(0, id.length - 1)}$copy',
    });
  }
  return content;
}

void _renameIds(DocumentFragment content, Map<String, String> names) {
  final elements = content.querySelectorAll('*');
  for (var at = 0; at < elements.length; at++) {
    final element = elements.item(at)! as Element;
    final attributes = element.attributes;
    for (var i = 0; i < attributes.length; i++) {
      final attribute = attributes.item(i)!;
      final before = attribute.value;
      if (!before.contains(':r')) continue;
      var value = before;
      names.forEach((id, name) => value = value.replaceAll(id, name));
      if (value != before) attribute.value = value;
    }
    if (element.isA<HTMLTemplateElement>()) {
      _renameIds((element as HTMLTemplateElement).content, names);
    }
  }
}

final RegExp _isName = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$');

List<({Object? key, Node node})> _readEachItems(Comment start, Comment end) {
  final items = <({Object? key, Node node})>[];
  for (var node = start.nextSibling; node != null && node != end;) {
    if (_isRow(node)) {
      items.add((key: _rowKey(node) ?? '${items.length}', node: node));
      node = _lastOfRow(node);
    }
    node = node.nextSibling;
  }
  return items;
}

String? _rowKey(Node row) => _isRowStart(row)
    ? decodePart(row.nodeValue!.substring(_rowStart.length))
    : (row as Element).getAttribute('data-lahg-k');

void _setRowKey(Node row, String key) {
  if (_isRowStart(row)) {
    row.nodeValue = '$_rowStart${encodePart(key)}';
  } else {
    (row as Element).setAttribute('data-lahg-k', key);
  }
}

/// Islands whose queries are still to be asked, since they were not bound with
/// the page.
final Set<Element> _unasked = {};

/// Asks the queries of island [root] together with those of others that are
/// bound now.
void _askSoon(Element root) {
  if (!root.hasAttribute('${_prefix}query')) return;
  _unasked.add(root);
  scheduleMicrotask(() => _askQueries(const []));
}

/// Asks the queries of the islands [roots], and of all that wait for it.
void _askQueries(Iterable<Element> roots) {
  final late = [
    for (final root in _unasked)
      if (!root.hasAttribute('${_prefix}disposed')) root,
  ];
  _unasked.clear();
  // Those inside of another one ask when they have what is in the input.
  _resolveQueries([
    for (final root in roots)
      if (!_isInner(root)) root,
    ...late,
  ]);
}

/// Reads `data-lahg-query` from the island [roots] and resolves each query
/// on the server, updating island state with results.
void _resolveQueries(Iterable<Element> roots) {
  final requests = <String, Future<_Answer>>{};
  for (final node in roots) {
    final id = node.getAttribute('${_prefix}island');
    if (id == null || id.isEmpty) continue;
    final querySource = node.getAttribute('${_prefix}query');
    if (querySource == null || querySource.isEmpty) continue;

    try {
      final queries = islandQueries(querySource);
      for (final query in queries) {
        unawaited(_resolveQuery(node, query, requests));
      }
    } catch (error) {
      console.warn('lahg: query parse failed: $error'.toJS);
    }
  }
}

/// Asks the queries [names], such as `tasks.list`, again, in every island of
/// the page; without names, all of them.
void _reloadQueries([List<String>? names]) {
  if (names != null && names.isEmpty) return;
  final requests = <String, Future<_Answer>>{};
  final roots = document.querySelectorAll(
    '[data-lahg-island][data-lahg-query]',
  );
  for (var i = 0; i < roots.length; i++) {
    final root = roots.item(i)! as Element;
    if (root.hasAttribute('${_prefix}disposed')) continue;
    try {
      for (final query in islandQueries(
        root.getAttribute('${_prefix}query')!,
      )) {
        if (names == null || names.contains(_queryName(query))) {
          unawaited(_resolveQuery(root, query, requests));
        }
      }
    } catch (error) {
      console.warn('lahg: query parse failed: $error'.toJS);
    }
  }
}

typedef _Query = ({
  String service,
  String method,
  String args,
  String key,
  String slot,
});

/// The input each query of a state was asked with last, by its key.
final Expando<Map<String, String>> _askedWith = Expando();

/// Queries whose input has changed, by their state and key.
final Map<(ReactiveState, String), ({Element root, _Query query})> _changed =
    {};
Timer? _changedTimer;

/// How long nobody has to type before a query is asked again.
const Duration _typingPause = Duration(milliseconds: 250);

/// Whether the state changes now because somebody types.
bool _isTyping = false;

/// Asks the queries of island [root] again when state in their input changes.
void _followQueries(Element root, _Part part) {
  final source = root.getAttribute('${_prefix}query');
  if (source == null || source.isEmpty) return;
  final List<_Query> queries;
  try {
    queries = islandQueries(source);
  } catch (_) {
    return; // reported where they are asked
  }
  final state = part.state;
  for (final query in queries) {
    if (_isJson(query.args)) continue; // no state in it
    part.follow('query:${query.key}', () {
      final input = jsonEncode(evaluateIsland(query.args, state: state));
      final asked = _askedWith[state]?[query.key];
      if (asked == null || asked == input) return;
      _changed[(state, query.key)] = (root: root, query: query);
      _changedTimer?.cancel();
      _changedTimer = Timer(
        _isTyping ? _typingPause : Duration.zero,
        _askChanged,
      );
    });
  }
}

bool _isJson(String source) {
  try {
    jsonDecode(source);
    return true;
  } on FormatException {
    return false;
  }
}

/// Asks the queries whose input is another one than they were asked with.
/// Those of several islands with the same input share a request.
void _askChanged() {
  final changed = Map.of(_changed);
  _changed.clear();
  final requests = <String, Future<_Answer>>{};
  changed.forEach((of, query) {
    final (state, key) = of;
    if (!identical(
      _islandStates[query.root.getAttribute('${_prefix}island')],
      state,
    )) {
      return; // the island has ended
    }
    try {
      final input = evaluateIsland(query.query.args, state: state);
      if (_askedWith[state]?[key] == jsonEncode(input)) return;
    } catch (_) {
      // Becomes the error of the query.
    }
    unawaited(_resolveQuery(query.root, query.query, requests));
  });
}

/// The name of the server function [query] calls.
String _queryName(_Query query) =>
    query.service.isEmpty ? query.method : '${query.service}.${query.method}';

/// How often each query of a state was asked, by its key.
final Expando<Map<String, int>> _asked = Expando();

/// Resolves one pending query: calls the server, updates island state.
///
/// Queries with the same name and input share one request, as far as they
/// are asked together: [requests] has those that were sent. One that is on
/// its way for longer may not know yet what an action has just changed.
///
/// Asked again, it keeps the data it has until the answer is there, and also
/// when that is a failure. Of several answers the one to the last question
/// counts, whichever arrives last.
Future<void> _resolveQuery(
  Element root,
  _Query query,
  Map<String, Future<_Answer>> requests,
) async {
  final state = _stateOf(root);
  if (state == null) return;
  final asked = _asked[state] ??= {};
  final turn = asked[query.key] = (asked[query.key] ?? 0) + 1;
  void put(String status, Object? data, [Object? error]) {
    if (query.key.isEmpty || asked[query.key] != turn) return;
    state[query.key] = <String, Object?>{
      'status': status,
      'data': data,
      'error': error,
    };
  }

  final before = state[query.key];
  final data = before is Map ? before['data'] : null;
  // After a failure there is nothing to show meanwhile.
  if (before is Map && before['status'] == 'error') put('busy', data);

  final name = _queryName(query);
  final _Answer answer;
  try {
    final args = evaluateIsland(query.args, state: state);
    final input = jsonEncode(args);
    (_askedWith[state] ??= {})[query.key] = input;
    answer = await (requests['$name $input'] ??= _post(
      name,
      args,
      anyObject: true,
    ));
  } catch (error) {
    console.error('lahg: query $name failed: $error'.toJS);
    return put('error', data, const <String, Object?>{
      'code': 'invalid_query',
      'message': 'The request could not be made',
      'status': 0,
      'fields': <String, Object?>{},
    });
  }
  if (answer.failure case final failure?) {
    // What it has now: an action may have taken something back meanwhile.
    final now = state[query.key];
    return put('error', now is Map ? now['data'] : data, failure);
  }
  if (asked[query.key] != turn) return;
  put('success', _expectedValues.withChanges(state, query.key, answer.data));
}

/// Handles one event for the island [target] belongs to.
///
/// In precedence order: the steps of a handler that does several things; an
/// `rpc()` binding of this event, which posts to the server and applies the
/// state it sends back; otherwise the update expressions the server derived
/// from the handler, which run locally and re-bind immediately.
void _islandEvent(Element target, String type, Event event) {
  // Not news to the state that closed it.
  if (type == 'close' && _wasClosedByState(target)) return;

  final element = handlerOf(target, type);
  if (element == null) return;
  final root = element.closest('[data-lahg-island]');
  if (root == null) return;

  final state = _stateOf(root);
  if (state == null) return;
  if (_isInner(root)) _bindAround(root);
  final scope = _scopeOf(element, root, state);
  if (type == 'input' || type == 'change') {
    _told[target] = '${_isChecked(target)} ${_valueOf(target)}';
  }

  // Following a link or submitting a form is the browser's default action;
  // the island handled it, so it must not happen a second time.
  final followsDefault =
      type == 'submit' || type == 'click' && element.closest('a[href]') != null;

  // Layer 3: `rpc('action', args)` — the server answers with the island's
  // full new state.
  final steps = _stepsOf(element, type);
  final call = steps == null ? _callOf(element, type) : null;
  if (call != null) {
    if (followsDefault) event.preventDefault();
    _call(element, root, call, scope, _eventOf(event, element));
    return;
  }

  // What follows the state runs in a microtask, before this is over.
  _isTyping =
      type == 'input' &&
      target.matches('input,textarea') &&
      !_isCheckable(target);
  if (steps != null) {
    if (followsDefault) event.preventDefault();
    _runSteps(element, root, steps, scope, _eventOf(event, element), event);
  } else if (_navigate(element, type, scope, _eventOf(event, element)) ||
      _runUpdates(element, type, scope, _eventOf(event, element)) &&
          followsDefault) {
    event.preventDefault();
  }
  scheduleMicrotask(() => _isTyping = false);
}

/// Binds the island that brings [root] to life, if that still waits.
void _bindAround(Element root) {
  final outer = _outermost(root);
  final id = outer.getAttribute('${_prefix}island');
  if (id == null || _islandParts.containsKey(id)) return;
  if (_stateOf(outer) case final state?) _bindIslandNow(outer, id, state);
}

/// Calls the server as [call] says. Args are evaluated now, against the state
/// this event actually saw; the round trip rides the same serial queue as any
/// hypermedia swap, so the two can never interleave.
void _call(
  Element element,
  Element root,
  IslandCall call,
  Map<String, Object?> scope,
  Map<String, Object?> event,
) {
  final (:action, :args, :targets, :options) = call;
  final Object? input;
  try {
    input = evaluateIsland(args, state: scope, event: event);
  } catch (error) {
    console.warn('lahg: rpc args failed: $error'.toJS);
    return;
  }
  if (options == null) {
    enqueue(() => _callRpc(element, root, action, input, targets));
    return;
  }
  final String? key;
  try {
    key = switch (options.key) {
      null => null,
      final key => islandText(evaluateIsland(key, state: scope, event: event)),
    };
  } catch (error) {
    console.warn('lahg: key of an action failed: $error'.toJS);
    return;
  }
  _runAction(root, action, input, options, key, targets['data']);
}

/// Runs the [steps] of the handler [element], with [from] for the event that
/// [event] describes.
void _runSteps(
  Element element,
  Element root,
  List<Object?> steps,
  Map<String, Object?> scope,
  Map<String, Object?> event, [
  Event? from,
]) {
  try {
    runIslandSteps(
      steps,
      scope,
      event: event,
      call: (call, scope) => _call(element, root, call, scope, event),
      go: (page, scope) => _open(page, scope, event),
      page: _Page(element, root, from),
    );
  } catch (error) {
    console.warn('lahg: island handler failed: $error'.toJS);
  }
}

/// The steps [element] has for events of [type], or `null`.
List<Object?>? _stepsOf(Element element, String type) {
  final source = element.getAttribute('${_prefix}run');
  if (source == null) return null;
  try {
    return islandPrograms(source)[type];
  } catch (error) {
    console.warn('lahg: $error'.toJS);
    return null;
  }
}

/// [written] as an address of this site; an [IslandException] for others.
URL _ownAddress(String written) {
  final target = URL(written, document.baseURI);
  final here = window.location;
  // The origin of a `blob:` address is that of the page which made it.
  if (target.origin != here.origin || target.protocol != here.protocol) {
    throw IslandException('"$written" is not on this site');
  }
  return target;
}

/// The action whose success opened a page, while that is loaded. Running it
/// again would do the same thing twice. When the page does not come, as with
/// a download, it can run again after [until].
({ReactiveState state, String into, double until})? _leaving;

/// Opens the page [address] after a success with the answer [data], and says
/// whether this page is left for it.
bool _openAfter(String address, Object? data) {
  try {
    final target = _ownAddress(openedAddress(address, data));
    final here = window.location;
    final stays =
        target.hash.isNotEmpty &&
        target.pathname == here.pathname &&
        target.search == here.search;
    here.assign(target.href);
    return !stays;
  } catch (error) {
    console.error('lahg: open of cycle.action(): $error'.toJS);
    return false;
  }
}

/// Opens the page that the handler [element] has for events of [type], and
/// says whether it has one.
bool _navigate(
  Element element,
  String type,
  Map<String, Object?> scope,
  Map<String, Object?> event,
) {
  final source = element.getAttribute('${_prefix}go');
  if (source == null) return false;
  try {
    final navigation = islandNavigations(source)[type];
    if (navigation == null) return false;
    _open(navigation, scope, event);
  } catch (error) {
    console.error('lahg: cycle.navigator: $error'.toJS);
  }
  return true;
}

/// Does what [navigation] says with `cycle.navigator`.
///
/// The browser loads the page as if a link was followed, so nothing waits for calls
/// of the server that are on their way. Only addresses of this site are opened:
/// one may come from data, and must lead neither elsewhere nor run a script.
void _open(
  IslandNavigation navigation,
  Map<String, Object?> scope,
  Map<String, Object?> event,
) {
  try {
    final (:method, :address, :values) = navigation;
    if (method == 'back') {
      window.history.back();
      return;
    }
    if (method == 'setQuery') {
      final next = URL(window.location.href)..hash = '';
      navigationQuery(evaluateIsland(values!, state: scope, event: event))
          .forEach((name, value) {
            if (value == null) {
              next.searchParams.delete(name);
            } else {
              next.searchParams.set(name, value);
            }
          });
      window.location.assign(next.href);
      return;
    }
    final written = navigationAddress(
      evaluateIsland(address, state: scope, event: event),
      values == null
          ? null
          : evaluateIsland(values, state: scope, event: event),
    );
    final target = _ownAddress(written);
    final here = window.location;
    if (method == 'replace') {
      here.replace(target.href);
    } else {
      here.assign(target.href);
    }
  } catch (error) {
    console.error('lahg: cycle.navigator: $error'.toJS);
  }
}

/// Runs what the handler [element] has for events of [type] changes in the
/// state, and says whether it has one.
///
/// The writes wake the island's effects: only bindings that read a changed
/// key run again, and `data-lahg-state` is rewritten by its own effect.
bool _runUpdates(
  Element element,
  String type,
  Map<String, Object?> scope,
  Map<String, Object?> event,
) {
  final Map<String, List<String>> on;
  final Map<String, String> updates;
  try {
    on = islandEvents(element.getAttribute('${_prefix}on') ?? '');
    updates = islandUpdates(element.getAttribute('${_prefix}update') ?? '');
  } catch (error) {
    console.warn('lahg: $error'.toJS);
    return false;
  }
  final keys = on[type];
  if (keys == null || keys.isEmpty) return false;
  try {
    applyIslandUpdates(
      islandUpdatesOf(type, keys, updates),
      scope,
      event: event,
    );
  } catch (error) {
    console.warn('lahg: island update failed: $error'.toJS);
  }
  return true;
}

/// The `rpc()` binding of [element] for event [type], or `null` when it has
/// none (or carries malformed JSON — warned, never thrown at the page).
IslandCall? _callOf(Element element, String type) {
  final source = element.getAttribute('${_prefix}rpc');
  if (source == null || source.trim().isEmpty) return null;
  try {
    final binding = switch (jsonDecode(source)) {
      final Map<Object?, Object?> events => events[type],
      _ => throw IslandException('rpc is not an object: $source'),
    };
    return binding == null ? null : islandCall(binding);
  } catch (error) {
    console.warn('lahg: $error'.toJS);
    return null;
  }
}

/// What the state [into] of a `cycle.action()` says about the run [key], or
/// about the action itself.
Map<Object?, Object?> _actionState(
  ReactiveState state,
  String into,
  String? key,
) {
  final own = state[into];
  if (own is! Map) return const {};
  if (key == null) return own;
  final runs = own['of'];
  final run = runs is Map ? runs[key] : null;
  return run is Map ? run : const {};
}

/// Runs a `cycle.action()`: says that it is busy at once, even when other
/// calls are still to be answered, and how it went afterwards.
///
/// While it is busy, another run of the same action (and [key]) is ignored:
/// a second click must not add a thing twice. The answer goes to `data`, and
/// to the state [data] names; then the state in `reset` goes back to its first
/// value, unless it changed meanwhile, and the queries in `reload` are asked
/// again, or the page in `open` is opened, which asks its own. A failure does none of this and keeps the data there was.
void _runAction(
  Element root,
  String action,
  Object? args,
  IslandAction options,
  String? key,
  String? data,
) {
  final state = _stateOf(root);
  if (state == null) return;
  final into = options.into;
  final before = _actionState(state, into, key);
  if (before['status'] == 'busy') return;
  if (_leaving case final leaving?
      when identical(leaving.state, state) &&
          leaving.into == into &&
          currentTime() < leaving.until) {
    return;
  }

  void put(String status, Object? data, [Object? error]) {
    final own = state[into];
    final next = <String, Object?>{
      'status': status,
      'data': data,
      'error': error,
    };
    // New maps, since a change inside the old one wakes nothing.
    state[into] = <String, Object?>{
      if (own is Map)
        for (final entry in own.entries) '${entry.key}': entry.value,
      if (key == null)
        ...next
      else
        'of': <String, Object?>{
          if (own case {'of': final Map<Object?, Object?> runs})
            for (final entry in runs.entries) '${entry.key}': entry.value,
          key: next,
        },
    };
  }

  final sent = {for (final name in options.reset) name: state[name]};
  put('busy', before['data']);
  final expected = _expect(state, options.expect, args);
  enqueue(() async {
    final answer = await _post(action, args);
    // The island may have ended meanwhile, and others go on.
    _sharedValues.refresh(state);
    final failure = answer.failure;
    for (final end in expected) {
      end(failure == null);
    }
    if (failure != null) return put('error', before['data'], failure);
    put('success', answer.data);
    if (data != null) {
      state[data] = _expectedValues.withChanges(state, data, answer.data);
    }
    sent.forEach((name, value) {
      // What was typed or opened since belongs to the next run.
      if (jsonEquals(state[name], value)) {
        state[name] = _firstValues[state]?[name];
      }
    });
    if (options.open case final address?
        when _openAfter(address, answer.data)) {
      _leaving = (state: state, into: into, until: currentTime() + 5000);
      return;
    }
    _reloadQueries(options.reload);
  });
}

/// Shows what the changes [sources] make of [state], for a call with [input].
/// They see the rest of the state as it is now.
List<void Function(bool hasHappened)> _expect(
  ReactiveState state,
  Map<String, String> sources,
  Object? input,
) {
  if (sources.isEmpty) return const [];
  final scope = {...state, r'$input': input};
  return [
    for (final MapEntry(:key, value: source) in sources.entries)
      _expectedValues.add(
        state,
        key,
        (was) => evaluateIsland(source, state: {...scope, r'$was': was}),
      ),
  ];
}

/// The answer to a call of the server: what it returned, in `data` or, from
/// an action that answers with state, in `state`; or why there is none.
typedef _Answer = ({
  Object? data,
  Map<Object?, Object?>? state,
  Map<String, Object?>? failure,
});

/// Calls [action] with [args]. Never throws.
///
/// With [anyObject], an object that is neither the answer of a server function
/// nor that of an action is the data itself.
Future<_Answer> _post(
  String action,
  Object? args, {
  bool anyObject = false,
}) async {
  _Answer failed(int status, String body, String detail) {
    console.error('lahg: rpc $action failed: $detail'.toJS);
    return (data: null, state: null, failure: rpcFailure(status, body));
  }

  try {
    final response = await sendRequest(
      '$rpcPrefix$action',
      'POST',
      headers: const {'content-type': 'application/json'},
      body: jsonEncode(<String, Object?>{
        'args': args is Map ? args : <String, Object?>{},
      }),
    );
    final text = (await response.text().toDart).toDart;
    if (!response.ok) {
      return failed(response.status, text, '${response.status}');
    }
    return switch (jsonDecode(text)) {
      {'success': true, 'data': final data} => (
        data: data,
        state: null,
        failure: null,
      ),
      {'success': true} => (data: null, state: null, failure: null),
      {'state': final Map<Object?, Object?> state} => (
        data: state,
        state: state,
        failure: null,
      ),
      final Map<Object?, Object?> data when anyObject => (
        data: data,
        state: null,
        failure: null,
      ),
      _ => failed(response.status, text, 'no state in the answer'),
    };
  } catch (error) {
    return failed(0, '', '$error');
  }
}

/// One RPC round trip: POST the evaluated args, assign the returned state
/// over the island's live map and re-bind every binding of that island.
///
/// A failure — network, 4xx/5xx, a body without `state` — logs, marks the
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

  setBusy(element, true);
  put('busy', true);
  try {
    final answer = await _post(action, args);
    if (answer.failure case final failure?) {
      element.classList.add('lahg-error');
      put('error', failure);
      return;
    }
    // Only a server function has an answer that is not state.
    if (answer.state == null) put('data', answer.data);
    if (answer.data case final Map<Object?, Object?> next
        when !targets.containsKey('data')) {
      state.addAll(<String, Object?>{
        for (final entry in next.entries) '${entry.key}': entry.value,
      });
    }
    put('error', null);
    element.classList.remove('lahg-error');
  } finally {
    put('busy', false);
    setBusy(element, false);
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
    final state = _newState(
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
        islandAttributeValue(evaluateIsland(className, state: state)),
      );
    } catch (error) {
      console.warn('lahg: class binding failed: $error'.toJS);
    }
  }

  final attributes = element.getAttribute('${_prefix}attrs');
  if (attributes != null) {
    try {
      islandAttributes(attributes).forEach((name, source) {
        final value = attributeText(name, evaluateIsland(source, state: state));
        final set = value != null;
        if (name == 'open' && element.hasAttribute('${_prefix}modal')) {
          _showModal(element as HTMLDialogElement, set);
          return;
        }
        // Once touched, a box no longer follows its attribute.
        if (name == 'checked' && element.tagName == 'INPUT') {
          (element as HTMLInputElement).checked = set;
        }
        if (value == null) {
          element.removeAttribute(name);
        } else {
          element.setAttribute(name, safeAttribute(name, value));
        }
      });
    } catch (error) {
      console.warn('lahg: attribute binding failed: $error'.toJS);
    }
  }
}

/// Dialogs the state closed, with how many of their `close` events are still
/// to come. One that is opened and closed again at once has several: the
/// browser sends an event for every time, and sends them later.
final Map<Element, int> _closedByState = <Element, int>{};

/// Whether a `close` event of [dialog] is one the state caused. Each of them
/// counts once.
bool _wasClosedByState(Element dialog) {
  final pending = _closedByState.remove(dialog);
  if (pending == null) return false;
  if (pending > 1) _closedByState[dialog] = pending - 1;
  return true;
}

/// Opens or closes [dialog] as a modal one. The browser then keeps the rest
/// of the page out of reach, moves the focus in, closes on Escape and gives
/// the focus back to where it was.
void _showModal(HTMLDialogElement dialog, bool open) {
  if (open && !dialog.isConnected) {
    // Part of a block that is about to go into the page.
    scheduleMicrotask(() {
      if (dialog.isConnected) _showModal(dialog, true);
    });
    return;
  }
  if (open == dialog.matches(':modal')) return;
  if (open) {
    // The server rendered it open, for a page without scripts.
    dialog.removeAttribute('open');
    dialog.showModal();
  } else if (dialog.open) {
    _closedByState.update(dialog, (count) => count + 1, ifAbsent: () => 1);
    dialog.close();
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
/// reads (`$event.target.value`), built from the DOM event that [element]
/// handles.
Map<String, Object?> _eventOf(Event event, Element element) {
  final target = event.target;
  return _EventValues({
    'type': event.type,
    ...eventDetails(event),
    if (target != null && target.isA<Element>())
      'target': _elementState(target as Element),
  }, element);
}

/// The values of an event. Those of `currentTarget` are read only when they
/// are asked for: it may be a whole list.
class _EventValues extends MapBase<String, Object?> {
  _EventValues(this._values, this._current);

  final Map<String, Object?> _values;
  final Element _current;

  @override
  Object? operator [](Object? key) => key == 'currentTarget'
      ? _values['currentTarget'] ??= _elementState(_current)
      : _values[key];

  @override
  void operator []=(String key, Object? value) => _values[key] = value;

  @override
  Iterable<String> get keys => _values.keys;

  @override
  Object? remove(Object? key) => _values.remove(key);

  @override
  void clear() => _values.clear();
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
      map['validationMessage'] = input.validationMessage;
    case 'textarea':
      final area = element as HTMLTextAreaElement;
      map['value'] = area.value;
      map['validationMessage'] = area.validationMessage;
    case 'select':
      final select = element as HTMLSelectElement;
      map['value'] = select.value;
      map['validationMessage'] = select.validationMessage;
    default:
      map['value'] = element.getAttribute('value') ?? '';
      map['textContent'] = element.textContent ?? '';
  }
  return map;
}
