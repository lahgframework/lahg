// Milestone v0.3.0 acceptance suite — run with:
// dart run test/milestone_test.dart
//
// Four categories, each covering both halves of the milestone — reactive
// rendering and hydration:
//
//   * Happy path  — the story the milestone promises, end to end
//   * Negative    — everything malformed must fail loudly and specifically
//   * Edge cases  — empty, tiny, duplicated, type-shifted inputs
//   * Regression  — bugs found while building this milestone, pinned down
//
// Unlike reactive_test.dart / reconcile_test.dart (unit granularity), this
// suite asserts the *integration* seams: the island expression engine
// running against tracked reactive state, the reconciler preserving node
// identity, and the hydration plan deciding what the runtime may touch.

import 'dart:convert';
import 'dart:io';

import 'package:lahg_render/lahg_render.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  stdout.writeln('== milestone v0.3.0 — reactive rendering & hydration');

  _section('Happy path');
  await _happyPath();

  _section('Negative');
  await _negative();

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

  // --- Hydration -------------------------------------------------------

  final payload = ClientPayload.parse(
    _payload(<Map<String, Object?>>[
      <String, Object?>{
        'id': 'island-1',
        'component': 'App#1/Counter#2',
        'state': <String, Object?>{'count': 0, 'label': 'hi'},
        'events': <String, Object?>{
          'click': <Object?>['count'],
        },
        'updates': <String, Object?>{'count': 'count + 1'},
      },
      <String, Object?>{
        'id': 'island-2',
        'component': 'App#1/Form#3',
        'state': <String, Object?>{'text': ''},
      },
    ]),
  );
  _expect(
    'payload parses both islands in order',
    payload.islands.map((island) => island.id),
    ['island-1', 'island-2'],
  );
  _expect(
    'record lookup by id',
    payload['island-2']?.component,
    'App#1/Form#3',
  );
  _expect(
    'events survived the round trip',
    payload['island-1']?.events['click'],
    ['count'],
  );

  final document = MapHydrationDocument(<String, String?>{
    'island-1': '{"count":0,"label":"hi"}',
    'island-2': '{"text":""}',
  });
  final plan = planHydration(payload: payload, document: document);

  _expect('agreeing page hydrates clean', plan.clean, true);
  _expect('every payload island gets a plan entry', plan.islands.length, 2);
  _expect(
    'no island needs a mismatch marker',
    plan.islands.any((island) => island.markMismatch),
    false,
  );
  _expect('payload state is the effective state', plan.islands.first.state, {
    'count': 0,
    'label': 'hi',
  });
  _expect(
    'payload bindings travel with the plan',
    plan.islands.first.record?.updates['count'],
    'count + 1',
  );
  _expect(
    'islands hydrate in document order',
    plan.islands.map((island) => island.id),
    ['island-1', 'island-2'],
  );

  // A hypermedia-swapped island: in the document, not in the payload.
  final swapped = planHydration(
    payload: ClientPayload.parse(_payload(const <Map<String, Object?>>[])),
    document: MapHydrationDocument(<String, String?>{
      'island-9': '{"done":true}',
    }),
  );
  _expect(
    'swapped island hydrates from its own marker',
    swapped.islands.single.state,
    {'done': true},
  );
  _expect(
    'swapped island has no payload record',
    swapped.islands.single.record,
    null,
  );
  _expect('but the disagreement is still reported', swapped.clean, false);
  _expect(
    'reported as an orphan',
    swapped.mismatches.single.kind,
    HydrationMismatchKind.orphanIsland,
  );
  _expect(
    'orphan carries a stable code',
    swapped.mismatches.single.code,
    HydrationErrorCodes.orphanIsland,
  );

  // Identifier inspection parses without evaluating: `count + 1` yields
  // `count`, `$event` never counts as state, property names never count.
  _expect(
    'identifier walk finds state reads',
    islandExpressionIdentifiers('count + 1'),
    {'count'},
  );
  _expect(
    'member names are not identifiers',
    islandExpressionIdentifiers('user.name.length'),
    {'user'},
  );
  _expect(
    'index expressions are walked (the property name is not)',
    islandExpressionIdentifiers('items[i].title'),
    {'items', 'i'},
  );
  _expect(
    r'$event is excluded from state requirements',
    islandExpressionIdentifiers(r'$event.target.value'),
    <String>{},
  );

  binding.dispose();
  conditional.dispose();
  ctx.dispose();
}

// ===========================================================================
// Negative
// ===========================================================================

Future<void> _negative() async {
  // --- Malformed payloads must fail with the right code -----------------

  _throws(
    'not JSON at all',
    () => ClientPayload.parse('{nope'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'JSON but not an object',
    () => ClientPayload.parse('[1,2]'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'null root',
    () => ClientPayload.parse('null'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'missing version',
    () => ClientPayload.parse('{"islands":[]}'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'version is a string',
    () => ClientPayload.parse('{"version":"1","islands":[]}'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'unknown schema version',
    () => ClientPayload.parse('{"version":2,"islands":[]}'),
    HydrationErrorCodes.unsupportedVersion,
  );
  _throws(
    'islands is not an array',
    () => ClientPayload.parse('{"version":1,"islands":{}}'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'island is not an object',
    () => ClientPayload.parse('{"version":1,"islands":["island-1"]}'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'island without id',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"component":"C","state":{}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'island with empty id',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"","component":"C","state":{}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'duplicate island ids',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"i","component":"A","state":{}},'
      '{"id":"i","component":"B","state":{}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'missing component',
    () =>
        ClientPayload.parse('{"version":1,"islands":[{"id":"i","state":{}}]}'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'state is not an object',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"i","component":"C","state":5}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'updates value is not a string',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"i","component":"C","state":{},'
      '"updates":{"a":5}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'rpc without an action',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"i","component":"C","state":{},'
      '"rpcs":{"click":{"args":"{}"}}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'queries is not an array',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"i","component":"C","state":{},'
      '"queries":{}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'query entry is not an object',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"i","component":"C","state":{},'
      '"queries":["x"]}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );

  // --- Disagreements are data, not exceptions --------------------------

  // A payload island whose root is gone: report it, skip it, keep the rest.
  final payload = ClientPayload.parse(
    _payload(<Map<String, Object?>>[
      _record('island-1', state: <String, Object?>{'count': 0}),
      _record('island-2', state: <String, Object?>{'text': 'x'}),
    ]),
  );
  final missing = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-2': '{"text":"x"}',
    }),
  );
  _expect('missing root does not throw', missing.clean, false);
  _expect(
    'missing root is reported by kind',
    missing.mismatches.single.kind,
    HydrationMismatchKind.missingIsland,
  );
  _expect(
    'missing root has the stable code',
    missing.mismatches.single.code,
    HydrationErrorCodes.missingIsland,
  );
  _expect('the surviving island still hydrates', missing.islands.length, 1);
  _expect(
    'the surviving island is the present one',
    missing.islands.single.id,
    'island-2',
  );

  // Unparseable document state: payload state wins, island marked.
  final corrupt = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{count:0',
      'island-2': '{"text":"x"}',
    }),
  );
  _expect(
    'corrupt marker reports stateUnparseable',
    corrupt.mismatches.map((m) => m.kind),
    [HydrationMismatchKind.stateUnparseable],
  );
  _expect(
    'corrupt marker falls back to payload state',
    corrupt.islands.first.state,
    {'count': 0},
  );
  _expect(
    'corrupt marker island is marked for diagnosis',
    corrupt.islands.first.markMismatch,
    true,
  );
  _expect(
    'the healthy island is not marked',
    corrupt.islands.last.markMismatch,
    false,
  );

  // Valid JSON that is not an object.
  final wrongShape = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '[1,2,3]',
      'island-2': '{"text":"x"}',
    }),
  );
  _expect(
    'array state marker is rejected',
    wrongShape.mismatches.single.kind,
    HydrationMismatchKind.stateUnparseable,
  );

  // Genuine state disagreement: payload is the contract.
  final disagree = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":99}',
      'island-2': '{"text":"x"}',
    }),
  );
  _expect('disagreement is reported', disagree.clean, false);
  _expect(
    'disagreement kind',
    disagree.mismatches.single.kind,
    HydrationMismatchKind.stateMismatch,
  );
  _expect(
    'disagreement code',
    disagree.mismatches.single.code,
    HydrationErrorCodes.stateMismatch,
  );
  _expect('payload state wins the disagreement', disagree.islands.first.state, {
    'count': 0,
  });
  _expect(
    'the disagreeing island is marked',
    disagree.islands.first.markMismatch,
    true,
  );

  // A root with no state marker at all.
  final unmarked = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': null,
      'island-2': '{"text":"x"}',
    }),
  );
  _expect(
    'missing marker reports stateMissing',
    unmarked.mismatches.single.kind,
    HydrationMismatchKind.stateMissing,
  );
  _expect(
    'missing marker falls back to payload state',
    unmarked.islands.first.state,
    {'count': 0},
  );

  // A binding that reads a key the state does not define.
  final badBinding = ClientPayload.parse(
    _payload(<Map<String, Object?>>[
      <String, Object?>{
        'id': 'island-1',
        'component': 'C',
        'state': <String, Object?>{'count': 0},
        'updates': <String, Object?>{'count': 'count + ghost'},
      },
    ]),
  );
  final unresolvable = planHydration(
    payload: badBinding,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":0}',
    }),
  );
  _expect(
    'unresolvable identifier is reported',
    unresolvable.mismatches.single.kind,
    HydrationMismatchKind.unresolvableBinding,
  );
  _expect(
    'unresolvable identifier names the key',
    unresolvable.mismatches.single.message.contains('ghost'),
    true,
  );
  _expect(
    'the island still hydrates (one bad binding, not a dead island)',
    unresolvable.islands.single.state,
    {'count': 0},
  );
  _expect(
    '...and is marked so it can be inspected',
    unresolvable.islands.single.markMismatch,
    true,
  );

  // Validation must never *run* the expression: a setter that would
  // mutate state is only parsed.
  final sideEffect = ClientPayload.parse(
    _payload(<Map<String, Object?>>[
      <String, Object?>{
        'id': 'island-1',
        'component': 'C',
        'state': <String, Object?>{'count': 0, 'log': <Object?>[]},
        'updates': <String, Object?>{'count': 'log.push(1)'},
      },
    ]),
  );
  final before = sideEffect['island-1']!.state['log'];
  planHydration(
    payload: sideEffect,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":0,"log":[]}',
    }),
  );
  _expect(
    'binding validation never evaluates the expression',
    sideEffect['island-1']!.state['log'],
    before,
  );

  // Syntax outside the subset fails loudly, at parse time.
  Object? syntaxError;
  try {
    islandExpressionIdentifiers('count +');
  } catch (error) {
    syntaxError = error;
  }
  _expect(
    'invalid binding syntax throws IslandException',
    syntaxError is IslandException,
    true,
  );
  if (syntaxError is IslandException) {
    _expect(
      'invalid binding names the offending source',
      syntaxError.message.isNotEmpty,
      true,
    );
  }

  // An orphan with no usable state: leave the markup alone entirely.
  final deadOrphan = planHydration(
    payload: ClientPayload.parse(_payload(const <Map<String, Object?>>[])),
    document: MapHydrationDocument(<String, String?>{'island-7': 'oops'}),
  );
  _expect('unusable orphan is not hydrated', deadOrphan.islands, isEmpty);
  _expect('unusable orphan is still reported', deadOrphan.clean, false);
}

// ===========================================================================
// Edge cases
// ===========================================================================

Future<void> _edgeCases() async {
  // --- Hydration -------------------------------------------------------

  // A static page: no islands anywhere.
  final staticPage = planHydration(
    payload: ClientPayload.parse(_payload(const <Map<String, Object?>>[])),
    document: MapHydrationDocument(),
  );
  _expect('static page is clean', staticPage.clean, true);
  _expect('static page has nothing to hydrate', staticPage.islands, isEmpty);

  // An island whose state is exactly empty on both sides.
  final emptyState = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _record('island-1', state: <String, Object?>{}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{'island-1': '{}'}),
  );
  _expect('empty state agrees', emptyState.clean, true);
  _expect('empty state still hydrates', emptyState.islands.single.state, {});

  // null values are real values: `{"a":null}` agrees with itself.
  final nulls = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _record('island-1', state: <String, Object?>{'a': null, 'b': 1}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"a":null,"b":1}',
    }),
  );
  _expect('null state values compare equal', nulls.clean, true);

  // Deep structures compare by content, not identity.
  final deep = <String, Object?>{
    'list': <Object?>[
      1,
      <String, Object?>{'x': 'y'},
      null,
    ],
    'map': <String, Object?>{
      'k': <Object?>[true, false],
    },
  };
  final deepPlan = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[_record('island-1', state: deep)]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': jsonEncode(deep),
    }),
  );
  _expect('nested structures compare structurally', deepPlan.clean, true);

  // JSON has one number type: 1 and 1.0 are the same value.
  final numbers = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _record('island-1', state: <String, Object?>{'n': 1}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{'island-1': '{"n":1.0}'}),
  );
  _expect('int and double spell the same JSON number', numbers.clean, true);

  // An extra key on either side is a real disagreement.
  final extraKey = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _record('island-1', state: <String, Object?>{'a': 1}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"a":1,"b":2}',
    }),
  );
  _expect('an extra document key is a mismatch', extraKey.clean, false);

  // A payload island with a state-only marker on the document side, and a
  // document island with a payload entry: both directions covered in one
  // plan without cross-talk.
  final both = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _record('island-1', state: <String, Object?>{'a': 1}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"a":1}',
      'island-2': '{"b":2}',
    }),
  );
  _expect(
    'both directions reported once each',
    both.mismatches.map((m) => m.kind),
    [HydrationMismatchKind.orphanIsland],
  );
  _expect('both directions hydrate what they can', both.islands.length, 2);
  _expect(
    'the payload island is unmarked',
    both.islands.first.markMismatch,
    false,
  );
  _expect('the orphan is marked', both.islands.last.markMismatch, true);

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

  // (6) A state disagreement must never let the document's marker override
  // the payload — the payload is the versioned contract.
  final payload = ClientPayload.parse(
    _payload(<Map<String, Object?>>[
      _record('island-1', state: <String, Object?>{'count': 0}),
    ]),
  );
  final plan = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":12345}',
    }),
  );
  _expect('payload state beats a tampered marker', plan.islands.single.state, {
    'count': 0,
  });
  _expect(
    'the tampering is visible, not silent',
    plan.mismatches.single.kind,
    HydrationMismatchKind.stateMismatch,
  );

  // (7) No disagreement may throw: every kind flows through as data.
  final everything = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _record('island-gone', state: <String, Object?>{'a': 1}),
        _record(
          'island-bad',
          state: <String, Object?>{'a': 1},
          updates: <String, Object?>{'a': 'a + missing'},
        ),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-bad': 'not json',
      'island-orphan': '{"z":1}',
      'island-dead': null,
    }),
  );
  _expect('mixed failures still produce a plan', everything.islands.length, 2);
  _expect('mixed failures are all reported', everything.clean, false);
  _expect(
    'every mismatch carries a stable code',
    everything.mismatches.every((m) => m.code.startsWith('LAHG3')),
    true,
  );

  ctx.dispose();
}

// ===========================================================================
// Fixtures
// ===========================================================================

/// The `__lahg_hydration__` JSON the compiler emits for [islands].
String _payload(List<Map<String, Object?>> islands) =>
    jsonEncode(<String, Object?>{'version': 1, 'islands': islands});

Map<String, Object?> _record(
  String id, {
  Map<String, Object?> state = const <String, Object?>{},
  Map<String, Object?>? updates,
}) => <String, Object?>{
  'id': id,
  'component': 'C',
  'state': state,
  if (updates != null) 'updates': updates,
};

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

/// Asserts [body] throws a [HydrationException] carrying [code].
void _throws(String name, void Function() body, String code) {
  _checks++;
  try {
    body();
    _failures++;
    stdout.writeln('FAIL $name');
    stdout.writeln('  expected: HydrationException($code)');
    stdout.writeln('  actual:   no exception');
  } on HydrationException catch (error) {
    if (error.code == code) {
      stdout.writeln('PASS $name');
    } else {
      _failures++;
      stdout.writeln('FAIL $name');
      stdout.writeln('  expected: $code');
      stdout.writeln('  actual:   ${error.code} (${error.message})');
    }
  } catch (error) {
    _failures++;
    stdout.writeln('FAIL $name');
    stdout.writeln('  expected: HydrationException($code)');
    stdout.writeln('  actual:   ${error.runtimeType}: $error');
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
