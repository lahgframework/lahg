// Milestone v0.3.0 acceptance suite — run with:
// dart run test/milestone_test.dart
//
// Three categories:
//
//   * Happy path  — the story the milestone promises, end to end
//   * Edge cases  — empty, tiny, duplicated, type-shifted inputs
//   * Regression  — bugs found while building this milestone, pinned down
//
// Unlike reactive_test.dart / reconcile_test.dart (unit granularity), this
// suite asserts the *integration* seams: the island expression engine
// running against tracked reactive state, and the reconciler preserving node
// identity.

import 'dart:io';

import 'package:lahg_render/lahg_render.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  stdout.writeln('== milestone v0.3.0 — reactive rendering');

  _section('Happy path');
  await _happyPath();

  _section('Edge cases');
  await _edgeCases();

  _section('Regression');
  await _regression();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ===========================================================================
// Happy path
// ===========================================================================

Future<void> _happyPath() async {
  // --- Reactive rendering ---------------------------------------------

  final ctx = ReactiveContext(onError: _capture());
  final state = ReactiveState(ctx, {'count': 0, 'open': true, 'on': 'A'});

  // The island expression engine reads through the tracked state, so an
  // evaluation *is* a dependency collection. This is the core seam of the
  // milestone: no separate dependency graph, the state map is the graph.
  var rendered = '';
  final binding = Effect(state, () {
    rendered = islandText(evaluateIsland('count', state: state));
  }, label: 'island-1:bind');
  binding.run();

  _expect('binding renders the initial state', rendered, '0');
  _expect('binding subscribes to what it read', binding.dependencies, {
    'count',
  });

  state['count'] = 41;
  await _flush(ctx);

  _expect('binding re-renders after a write', rendered, '41');

  // A setter-style update through the real island engine.
  final changed = applyIslandUpdates({'count': 'count + 1'}, state);
  _expect('applyIslandUpdates reports the keys it wrote', changed, {'count'});
  _expect('update expression evaluated against live state', state['count'], 42);

  // Conditional reads re-collect: `open ? on : off` stops caring about the
  // branch it did not take.
  var text = '';
  final conditional = Effect(state, () {
    text = islandText(evaluateIsland('open ? on : "B"', state: state));
  }, label: 'island-1:cond');
  conditional.run();
  _expect('conditional renders the taken branch', text, 'A');
  _expect(
    'conditional subscribes to the branch it read',
    conditional.dependencies.contains('on'),
    true,
  );
  _expect(
    'conditional never subscribed to the untaken literal',
    conditional.dependencies.contains('B'),
    false,
  );

  // Keyed reconciliation: a reorder keeps every node object alive.
  final host = _Tree();
  host.children.addAll([_node('k-1'), _node('k-2'), _node('k-3')]);
  final identity = List<_Node>.of(host.children);
  final result = _reconcile(host, [3, 1, 2]);
  _expect('reorder creates nothing', result.created, isEmpty);
  _expect('reorder removes nothing', result.removed, isEmpty);
  _expect(
    'reorder keeps every node object',
    identity.every((node) => result.reused.contains(node)),
    true,
  );
  _expect('reorder produces the target order', host.state, 'k-3,k-1,k-2');

  // Scope overlay: an each-item local shadows state and writes land below.
  final scoped = ScopedState({'item': 'local', 'index': 3}, state);
  _expect('local shadows state', scoped['item'], 'local');
  _expect('state falls through the overlay', scoped['count'], 42);
  scoped['count'] = 7;
  _expect('overlay writes land in island state', state['count'], 7);

  binding.dispose();
  conditional.dispose();
  ctx.dispose();
}

// ===========================================================================
// Edge cases
// ===========================================================================

Future<void> _edgeCases() async {
  // --- Reactive rendering ---------------------------------------------

  final ctx = ReactiveContext(onError: _capture());

  // A write that changes nothing wakes nothing.
  final idle = ReactiveState(ctx, {'a': 1});
  var runs = 0;
  final reader = Effect(idle, () {
    idle['a'];
    runs++;
  }, label: 'idle');
  reader.run();
  idle['a'] = 1;
  await _flush(ctx);
  _expect('same-value write schedules nothing', ctx.hasPending, false);
  _expect('same-value write runs nothing', runs, 1);

  // An unread key wakes nobody.
  idle['untouched'] = 5;
  await _flush(ctx);
  _expect('unread key wakes nobody', runs, 1);

  // remove() and clear() notify subscribers too.
  idle.remove('a');
  await _flush(ctx);
  _expect('remove notifies readers', runs, 2);
  idle['a'] = 1;
  await _flush(ctx);
  _expect('re-adding the key notifies readers', runs, 3);
  idle.clear();
  await _flush(ctx);
  _expect('clear notifies readers', runs, 4);

  // Reconcile edge cases: nothing in, nothing out; one replaced by one.
  final host = _Tree();
  final noop = _reconcile(host, const <Object?>[]);
  _expect(
    'empty reconcile is a no-op',
    noop.created.isEmpty && noop.removed.isEmpty && noop.moves == 0,
    true,
  );

  host.children.add(_node('k-1'));
  final swap = _reconcile(host, [2]);
  _expect('single replacement creates one', swap.created.length, 1);
  _expect('single replacement removes one', swap.removed.length, 1);
  _expect('single replacement order', host.state, 'k-2');

  // Unkeyed lists reuse positionally.
  final positional = _Tree()..children.addAll([_node('a'), _node('b')]);
  final grown = reconcileList<_Node>(
    positional,
    <({Object? key, _Node node})>[
      (key: 0, node: positional.children[0]),
      (key: 1, node: positional.children[1]),
    ],
    [0, 1, 2],
    (key, index) => _node('n$index'),
  );
  _expect('positional reuse keeps the existing nodes', grown.reused.length, 2);
  _expect(
    'positional reuse appends only the new tail',
    grown.created.length,
    1,
  );
  _expect('positional order', positional.state, 'a,b,n2');

  // Duplicate keys in the source list: first wins, the rest are fresh.
  final dupHost = _Tree()..children.addAll([_node('k-1'), _node('k-2')]);
  final dup = _reconcile(dupHost, [1, 1, 2]);
  _expect('duplicate source key creates one extra node', dup.created.length, 1);
  _expect(
    'duplicate source key keeps the first live node',
    dup.reused.contains(dupHost.children.first),
    true,
  );
  _expect('duplicate source key order', dupHost.state, 'k-1,k-1,k-2');

  reader.dispose();
  ctx.dispose();
}

// ===========================================================================
// Regression
// ===========================================================================

Future<void> _regression() async {
  // (1) A write *during* a flush must join the running drain. It used to
  // be dropped entirely, leaving the DOM permanently stale after a nested
  // setState.
  final ctx = ReactiveContext(onError: _capture());
  final state = ReactiveState(ctx, {'x': 0, 'y': 0});
  var seen = <String>[];
  final doubleWriter = Effect(state, () {
    state['x'];
    state['y'];
    seen = [state['x'].toString(), state['y'].toString()];
  }, label: 'double-writer');
  doubleWriter.run();

  final trigger = Effect(state, () {
    if (state['x'] == 1) state['y'] = 1;
  }, label: 'trigger');
  trigger.run();

  state['x'] = 1;
  await _flush(ctx);
  _expect('nested write during flush is not dropped', seen, ['1', '1']);
  _expect('queue drained after the cascade', ctx.hasPending, false);

  // (2) The failure path must not alias the dependency set: after a
  // failed run the effect still tracks its *own* dependencies, not a
  // cleared copy.
  final failCtx = ReactiveContext(onError: _capture());
  final failState = ReactiveState(failCtx, {'a': 1});
  var failRuns = 0;
  final flaky = Effect(failState, () {
    failState['a'];
    failRuns++;
    if (failRuns == 1) throw StateError('first run fails');
  }, label: 'flaky');
  flaky.run();
  _expect('failed run reported', flaky.failed, true);
  _expect(
    'failed run kept its dependency',
    flaky.dependencies.contains('a'),
    true,
  );
  failState['a'] = 2;
  await _flush(failCtx);
  _expect('effect recovers and re-runs after the failure', failRuns, 2);
  _expect('dependency intact after recovery', flaky.failed, false);
  _expect(
    'no duplicate subscription accumulated',
    failState.subscriberCount('a'),
    1,
  );
  flaky.dispose();

  // (3) A self-writing effect trips the loop guard instead of hanging the
  // page, and the scheduler still works afterwards.
  final loopCtx = ReactiveContext(
    maxFlushPasses: 5,
    onError: (error, stack, label) => _loopErrors.add(error),
  );
  _loopErrors.clear();
  final loopState = ReactiveState(loopCtx, {'n': 0});
  final runaway = Effect(loopState, () {
    loopState['n'] = (loopState['n'] as int) + 1;
  }, label: 'runaway');
  runaway.run();
  loopState['n'] = 42;
  await _flush(loopCtx);
  _expect(
    'runaway effect trips the guard',
    _loopErrors.whereType<ReactiveLoopException>().length,
    1,
  );
  _expect('the queue was dropped, not spinning', loopCtx.hasPending, false);
  runaway.dispose();
  var calmRuns = 0;
  final calm = Effect(loopState, () {
    loopState['n'];
    calmRuns++;
  }, label: 'calm');
  calm.run();
  final calmBase = calmRuns;
  loopState['n'] = 9999;
  await _flush(loopCtx);
  _expect('scheduler survives a loop trip', calmRuns, calmBase + 1);
  calm.dispose();
  loopCtx.dispose();

  // (4) Duplicate *live* nodes for one key: only the first survives when
  // the key is still wanted — the reconciler must not leak the extras.
  final dupHost = _Tree()
    ..children.addAll([_node('k-5'), _node('k-5'), _node('k-6')]);
  final dedup = _reconcile(dupHost, [5, 6]);
  _expect(
    'extra live node for a wanted key is removed',
    dedup.removed.length,
    1,
  );
  _expect('tree deduplicated', dupHost.state, 'k-5,k-6');

  // (5) int 1 and string '1' are different keys — a coerced comparison
  // would silently reuse the wrong node.
  final typedHost = _Tree()..children.addAll([_node('int-1'), _node('str-1')]);
  final typed = reconcileList<_Node>(
    typedHost,
    <({Object? key, _Node node})>[
      (key: 1, node: typedHost.children[0]),
      (key: '1', node: typedHost.children[1]),
    ],
    [1],
    (key, index) => _node('fresh'),
  );
  _expect('typed keys do not collide', typed.removed.map((n) => n.label), [
    'str-1',
  ]);
  _expect('int-keyed node survives', typedHost.state, 'int-1');

  ctx.dispose();
}

// ===========================================================================
// Fixtures
// ===========================================================================

/// A reconciler node: the label *is* the identity.
class _Node {
  _Node(this.label);
  final String label;
  @override
  String toString() => label;
}

_Node _node(String label) => _Node(label);

/// The in-memory tree the reconciler runs against.
class _Tree implements ReconcileHost<_Node> {
  final List<_Node> children = <_Node>[];

  String get state => children.join(',');

  @override
  _Node? previousSibling(_Node node) {
    final i = children.indexOf(node);
    return i <= 0 ? null : children[i - 1];
  }

  @override
  _Node? nextSibling(_Node node) {
    final i = children.indexOf(node);
    return i < 0 || i >= children.length - 1 ? null : children[i + 1];
  }

  @override
  void insertBefore(_Node node, _Node? reference) {
    children.remove(node);
    if (reference == null) {
      children.add(node);
    } else {
      children.insert(children.indexOf(reference), node);
    }
  }

  @override
  void remove(_Node node) => children.remove(node);
}

/// Reconciles [host] against [keys], reading live keys from `k-<key>`
/// labels (the convention every fixture here uses).
ReconcileResult<_Node> _reconcile(_Tree host, List<Object?> keys) {
  final current = <({Object? key, _Node node})>[
    for (final node in host.children)
      (key: int.tryParse(node.label.substring(2)), node: node),
  ];
  return reconcileList<_Node>(
    host,
    current,
    keys,
    (key, index) => _Node('k-$key'),
  );
}

// ===========================================================================
// Helpers
// ===========================================================================

final List<Object> _loopErrors = <Object>[];

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

/// Lets the scheduler's microtask flush run.
Future<void> _flush(ReactiveContext context) => context.tick();

ReactiveErrorHandler _capture() => (error, stack, label) {};

/// Sentinel: the actual value must be an empty iterable.
const Object isEmpty = #empty;

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  if (_match(actual, expected)) {
    stdout.writeln('PASS $name');
  } else {
    _failures++;
    stdout.writeln('FAIL $name');
    stdout.writeln('  expected: $expected');
    stdout.writeln('  actual:   $actual');
  }
}

bool _match(Object? actual, Object? expected) {
  if (identical(expected, isEmpty)) {
    return actual is Iterable && actual.isEmpty;
  }
  if (expected is Set && actual is Set) {
    if (expected.length != actual.length) return false;
    for (final value in expected) {
      if (!actual.contains(value)) return false;
    }
    return true;
  }
  if (expected is Iterable && actual is Iterable) {
    final a = actual.toList();
    final b = expected.toList();
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_match(a[i], b[i])) return false;
    }
    return true;
  }
  if (expected is Map && actual is Map) {
    if (expected.length != actual.length) return false;
    for (final key in expected.keys) {
      if (!actual.containsKey(key)) return false;
      if (!_match(expected[key], actual[key])) return false;
    }
    return true;
  }
  return actual == expected;
}
