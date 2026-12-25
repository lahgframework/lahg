// Tests for the hydration engine — run with: dart run test/hydration_test.dart
//
// Four sections, mirroring the milestone's acceptance categories:
//
//   * Happy path  — payload parses, plan agrees with the document
//   * Negative    — malformed payloads and disagreeing documents
//   * Edge cases  — empty, tiny, deeply-equal, key-order-only inputs
//   * Regressions — guarantees that must never silently weaken
//
// Everything runs on the VM against MapHydrationDocument: the engine is
// DOM-free by design, so the same code that decides what the browser may
// touch is testable without one.

import 'dart:convert';
import 'dart:io';

import 'package:lahg_render/lahg_render.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  stdout.writeln('== hydration engine');

  _section('Happy path');
  await _happy();

  _section('Negative');
  _negative();

  _section('Edge cases');
  _edge();

  _section('Regressions');
  _regressions();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ===========================================================================
// Happy path
// ===========================================================================

Future<void> _happy() async {
  // --- Payload parsing -------------------------------------------------

  final payload = ClientPayload.parse(
    _payload(<Map<String, Object?>>[
      _island('island-1', state: <String, Object?>{'count': 0}),
      _island(
        'island-2',
        state: <String, Object?>{
          'todos': <Object?>['a', 'b'],
        },
        updates: <String, String>{'todos': 'todos'},
      ),
    ]),
  );

  _expect('schema version read', ClientPayload.schemaVersion, 1);
  _expect('both islands parsed', payload.islands.length, 2);
  _expect(
    'islands keep payload order',
    payload.islands.map((island) => island.id),
    ['island-1', 'island-2'],
  );
  _expect('island lookup by id', payload['island-2']?.state['todos'], [
    'a',
    'b',
  ]);
  _expect('missing id looks up null', payload['island-9'], null);
  _expect('script id constant', ClientPayload.scriptId, '__lahg_hydration__');
  _expect('state round-trips through parse', payload['island-1']?.state, {
    'count': 0,
  });

  // --- Plan against an agreeing document -------------------------------

  final document = MapHydrationDocument(<String, String?>{
    'island-1': '{"count":0}',
    'island-2': '{"todos":["a","b"]}',
  });
  final plan = planHydration(payload: payload, document: document);

  _expect('agreeing page hydrates clean', plan.clean, true);
  _expect('no mismatches reported', plan.mismatches, isEmpty);
  _expect('both islands planned', plan.islands.length, 2);
  _expect(
    'plan order follows the document',
    plan.islands.map((island) => island.id),
    ['island-1', 'island-2'],
  );
  _expect('payload state is the effective state', plan.islands.first.state, {
    'count': 0,
  });
  _expect(
    'payload bindings travel with the plan',
    plan.islands.last.record?.updates['todos'],
    'todos',
  );
  _expect(
    'nothing needs a mismatch marker',
    plan.islands.any((island) => island.markMismatch),
    false,
  );

  // --- Mismatch recovery: payload wins, DOM is marked ------------------

  final disagreeing = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":99}',
      'island-2': '{"todos":["a","b"]}',
    }),
  );
  _expect('disagreement is reported, not thrown', disagreeing.clean, false);
  _expect('one mismatch found', disagreeing.mismatches.length, 1);
  _expect(
    'kind is stateMismatch',
    disagreeing.mismatches.single.kind,
    HydrationMismatchKind.stateMismatch,
  );
  _expect(
    'code is stable',
    disagreeing.mismatches.single.code,
    HydrationErrorCodes.stateMismatch,
  );
  _expect('payload state wins', disagreeing.islands.first.state, {'count': 0});
  _expect(
    'disagreeing island is marked',
    disagreeing.islands.first.markMismatch,
    true,
  );
  _expect(
    'agreeing island is not marked',
    disagreeing.islands.last.markMismatch,
    false,
  );
  _expect(
    'mismatch names its island',
    disagreeing.mismatches.single.islandId,
    'island-1',
  );

  // --- A document island the payload does not know ---------------------

  final withOrphan = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":0}',
      'island-2': '{"todos":["a","b"]}',
      'island-7': '{"swapped":true}',
    }),
  );
  _expect(
    'orphan island hydrates from its own marker',
    withOrphan.islands.last.state,
    {'swapped': true},
  );
  _expect(
    'orphan carries no payload record',
    withOrphan.islands.last.record,
    null,
  );
  _expect('orphan is marked', withOrphan.islands.last.markMismatch, true);
  _expect(
    'orphan is reported',
    withOrphan.mismatches.single.kind,
    HydrationMismatchKind.orphanIsland,
  );
  _expect(
    'orphan keeps the islands that do match',
    withOrphan.islands.length,
    3,
  );

  // --- A payload island with no root -----------------------------------

  final withMissing = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":0}',
    }),
  );
  _expect(
    'missing root is reported',
    withMissing.mismatches.single.kind,
    HydrationMismatchKind.missingIsland,
  );
  _expect(
    'missing root does not block the others',
    withMissing.islands.single.id,
    'island-1',
  );

  // --- Identifier inspection (parse, never evaluate) -------------------

  _expect(
    'identifier walk finds state reads',
    islandExpressionIdentifiers('count + 1'),
    {'count'},
  );
  _expect(
    'member property names are not identifiers',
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
  _expect(
    'template substitutions are walked',
    islandExpressionIdentifiers(r'`${count} of ${total}`'),
    {'count', 'total'},
  );

  // --- End to end: plan state -> reactive binding ----------------------

  final ctx = ReactiveContext(onError: (error, stack, label) {});
  final state = ReactiveState(ctx, plan.islands.first.state);
  var rendered = '';
  final binding = Effect(state, () {
    rendered = islandText(evaluateIsland('count', state: state));
  }, label: 'island-1:bind');
  binding.run();
  _expect('hydrated state drives the first render', rendered, '0');
  state['count'] = 7;
  await await0(ctx);
  _expect('a write re-renders only through the scheduler', rendered, '7');
  binding.dispose();
  ctx.dispose();
}

// ===========================================================================
// Negative
// ===========================================================================

void _negative() {
  // --- Payloads that must not parse ------------------------------------

  _throws(
    'garbage is rejected',
    () => ClientPayload.parse('{nope'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'a JSON array is not a payload',
    () => ClientPayload.parse('[]'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'a JSON string is not a payload',
    () => ClientPayload.parse('"hi"'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'missing version',
    () => ClientPayload.parse('{"islands":[]}'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'string version',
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
    'island entry is not an object',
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
      '{"version":1,"islands":[{"id":"a","component":"C","state":{}},'
      '{"id":"a","component":"C","state":{}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'island without component',
    () =>
        ClientPayload.parse('{"version":1,"islands":[{"id":"a","state":{}}]}'),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'state is not an object',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"a","component":"C","state":5}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'events is not an object',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"a","component":"C","state":{},'
      '"events":[]}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'event key list is not strings',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"a","component":"C","state":{},'
      '"events":{"click":[1]}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'update expression is not a string',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"a","component":"C","state":{},'
      '"updates":{"count":5}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'rpc binding without an action',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"a","component":"C","state":{},'
      '"rpcs":{"click":{"args":"{}"}}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'rpc binding is not an object',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"a","component":"C","state":{},'
      '"rpcs":{"click":"go"}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'queries is not an array',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"a","component":"C","state":{},'
      '"queries":{}}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );
  _throws(
    'query entry is not an object',
    () => ClientPayload.parse(
      '{"version":1,"islands":[{"id":"a","component":"C","state":{},'
      '"queries":["x"]}]}',
    ),
    HydrationErrorCodes.invalidPayload,
  );

  // --- Expressions outside the subset ----------------------------------

  _expectThrowsIsland(
    'empty expression is rejected',
    () => islandExpressionIdentifiers(''),
  );
  _expectThrowsIsland(
    'syntax error is rejected',
    () => islandExpressionIdentifiers('count +'),
  );

  // --- Documents that disagree -----------------------------------------

  final payload = ClientPayload.parse(
    _payload(<Map<String, Object?>>[
      _island(
        'island-1',
        state: <String, Object?>{'count': 0},
        updates: <String, String>{'count': 'count + ghost'},
      ),
      _island('island-2', state: <String, Object?>{'ok': true}),
    ]),
  );

  // Unresolvable identifier in a binding: reported, not thrown.
  final badBinding = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":0}',
      'island-2': '{"ok":true}',
    }),
  );
  _expect(
    'unresolvable identifier is a mismatch, not a crash',
    badBinding.clean,
    false,
  );
  _expect(
    'kind is unresolvableBinding',
    badBinding.mismatches.single.kind,
    HydrationMismatchKind.unresolvableBinding,
  );
  _expect(
    'the island still hydrates with usable state',
    badBinding.islands.first.state,
    {'count': 0},
  );
  _expect(
    '...and is marked for diagnosis',
    badBinding.islands.first.markMismatch,
    true,
  );
  _expect(
    'the healthy island is untouched by it',
    badBinding.islands.last.markMismatch,
    false,
  );

  // Garbage in the state marker: payload state wins, island is marked.
  final corrupt = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'count': 0}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{'island-1': '{count:0'}),
  );
  _expect('unparseable marker is reported', corrupt.clean, false);
  _expect(
    'kind is stateUnparseable',
    corrupt.mismatches.single.kind,
    HydrationMismatchKind.stateUnparseable,
  );
  _expect(
    'payload state still hydrates the island',
    corrupt.islands.single.state,
    {'count': 0},
  );
  _expect('the island is marked', corrupt.islands.single.markMismatch, true);

  // Valid JSON that is not an object.
  final notAnObject = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'count': 0}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{'island-1': '[1,2,3]'}),
  );
  _expect(
    'array marker is rejected like garbage',
    notAnObject.mismatches.single.kind,
    HydrationMismatchKind.stateUnparseable,
  );

  // A root with no state marker at all.
  final unmarked = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'count': 0}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{'island-1': null}),
  );
  _expect(
    'missing marker is reported',
    unmarked.mismatches.single.kind,
    HydrationMismatchKind.stateMissing,
  );
  _expect('payload state fills the gap', unmarked.islands.single.state, {
    'count': 0,
  });

  // An orphan with nothing usable: never hydrated, never silent.
  final deadOrphan = planHydration(
    payload: ClientPayload.parse(_payload(const <Map<String, Object?>>[])),
    document: MapHydrationDocument(<String, String?>{'island-7': 'oops'}),
  );
  _expect('unusable orphan is not hydrated', deadOrphan.islands, isEmpty);
  _expect('unusable orphan is still reported', deadOrphan.clean, false);
  _expect(
    'unusable orphan kind',
    deadOrphan.mismatches.single.kind,
    HydrationMismatchKind.stateUnparseable,
  );

  // An orphan with no marker at all: same story, different code.
  final bareOrphan = planHydration(
    payload: ClientPayload.parse(_payload(const <Map<String, Object?>>[])),
    document: MapHydrationDocument(<String, String?>{'island-7': null}),
  );
  _expect('bare orphan is not hydrated', bareOrphan.islands, isEmpty);
  _expect(
    'bare orphan kind',
    bareOrphan.mismatches.single.kind,
    HydrationMismatchKind.stateMissing,
  );
}

// ===========================================================================
// Edge cases
// ===========================================================================

void _edge() {
  // A static page: nothing anywhere.
  final staticPage = planHydration(
    payload: ClientPayload.parse(_payload(const <Map<String, Object?>>[])),
    document: MapHydrationDocument(),
  );
  _expect('static page is clean', staticPage.clean, true);
  _expect('static page has nothing to hydrate', staticPage.islands, isEmpty);

  // An island whose state is empty on both sides still hydrates.
  final emptyState = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{'island-1': '{}'}),
  );
  _expect('empty state agrees', emptyState.clean, true);
  _expect('empty state island is planned', emptyState.islands.length, 1);
  _expect('empty state really is empty', emptyState.islands.single.state, {});

  // null values are values: {a: null} agrees with itself.
  final nulls = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'a': null, 'b': 1}),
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
      _payload(<Map<String, Object?>>[_island('island-1', state: deep)]),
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
        _island('island-1', state: <String, Object?>{'n': 1}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{'island-1': '{"n":1.0}'}),
  );
  _expect('int and double spell the same JSON number', numbers.clean, true);

  // Key order is not content: {"a":1,"b":2} equals {"b":2,"a":1}.
  final reordered = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'a': 1, 'b': 2}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"b":2,"a":1}',
    }),
  );
  _expect('key order does not matter', reordered.clean, true);

  // An extra key on either side is a real disagreement.
  final extraDocumentKey = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'a': 1}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"a":1,"b":2}',
    }),
  );
  _expect('extra document key is a mismatch', extraDocumentKey.clean, false);

  final extraPayloadKey = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'a': 1, 'b': 2}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{'island-1': '{"a":1}'}),
  );
  _expect('extra payload key is a mismatch', extraPayloadKey.clean, false);

  // One plan, both directions: a matching island, an orphan, and a
  // missing root at the same time.
  final mixed = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'a': 1}),
        _island('island-2', state: <String, Object?>{'b': 2}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"a":1}',
      'island-3': '{"c":3}',
    }),
  );
  _expect('mixed plan hydrates what it can', mixed.islands.length, 2);
  _expect(
    'mixed plan reports both directions',
    mixed.mismatches.map((m) => m.kind).toSet(),
    <HydrationMismatchKind>{
      HydrationMismatchKind.missingIsland,
      HydrationMismatchKind.orphanIsland,
    },
  );

  // An island with no bindings at all still hydrates (state holder).
  final staticIsland = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'flag': true}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"flag":true}',
    }),
  );
  _expect('state-only island hydrates', staticIsland.clean, true);
  _expect(
    'state-only island has a record',
    staticIsland.islands.single.record != null,
    true,
  );

  // Identifiers over the whole grammar stay parse-only.
  _expect(
    'conditional reads both branches',
    islandExpressionIdentifiers('open ? on : off'),
    {'open', 'on', 'off'},
  );
  _expect(
    'object literals walk their values',
    islandExpressionIdentifiers('{a: count, ...rest}'),
    {'count', 'rest'},
  );
  _expect(
    'array literals walk their elements',
    islandExpressionIdentifiers('[first, second]'),
    {'first', 'second'},
  );
}

// ===========================================================================
// Regressions
// ===========================================================================

void _regressions() {
  // (1) Planned state is a snapshot: mutating it later (a bug in the
  // runtime, a stray effect) must not rewrite the payload's record or
  // leak into the next island's plan.
  final payload = ClientPayload.parse(
    _payload(<Map<String, Object?>>[
      _island('island-1', state: <String, Object?>{'count': 0}),
    ]),
  );
  final plan = planHydration(
    payload: payload,
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":0}',
    }),
  );
  var mutationRefused = false;
  try {
    plan.islands.single.state['count'] = 999;
  } catch (_) {
    mutationRefused = true;
  }
  _expect('planned state is immutable', mutationRefused, true);
  _expect(
    'the payload record is unchanged',
    payload['island-1']?.state['count'],
    0,
  );

  // (2) The document marker must never be able to override the payload:
  // a tampered DOM hydrates to server intent, visibly.
  final tampered = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'count': 0}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"count":12345}',
    }),
  );
  _expect('payload beats a tampered marker', tampered.islands.single.state, {
    'count': 0,
  });
  _expect('tampering is reported, not silent', tampered.clean, false);

  // (3) A corrupt marker never discards the island: it hydrates from the
  // payload instead of being dropped along with the bad string.
  final recovered = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-1', state: <String, Object?>{'count': 0}),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': 'not json at all',
    }),
  );
  _expect(
    'corrupt marker does not discard the island',
    recovered.islands.length,
    1,
  );
  _expect(
    'island recovers with payload state',
    recovered.islands.single.state,
    {'count': 0},
  );

  // (4) The compiler omits empty binding maps; the parser must accept
  // exactly that shape (the common real payload).
  final minimal = ClientPayload.parse(
    '{"version":1,"islands":[{"id":"island-1","component":"C",'
    '"state":{}}]}',
  );
  _expect(
    'minimal payload without optional fields parses',
    minimal.islands.single.id,
    'island-1',
  );
  _expect(
    'absent bindings default to empty',
    minimal.islands.single.updates.isEmpty &&
        minimal.islands.single.events.isEmpty &&
        minimal.islands.single.rpcs.isEmpty &&
        minimal.islands.single.queries.isEmpty,
    true,
  );

  // (5) Every mismatch carries a stable, namespaced code.
  final everything = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island('island-gone', state: <String, Object?>{'a': 1}),
        _island(
          'island-bad',
          state: <String, Object?>{'a': 1},
          updates: <String, String>{'a': 'a + missing'},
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
    'every mismatch carries a runtime-band code',
    everything.mismatches.every((m) => m.code.startsWith('LAHG3')),
    true,
  );
  _expect(
    'every mismatch names an island',
    everything.mismatches.every((m) => m.islandId.isNotEmpty),
    true,
  );
  _expect(
    'every mismatch has a message',
    everything.mismatches.every((m) => m.message.isNotEmpty),
    true,
  );

  // (6) $event in an update expression is not an unresolvable identifier:
  // it is supplied per run and must not flag the island.
  final withEvent = planHydration(
    payload: ClientPayload.parse(
      _payload(<Map<String, Object?>>[
        _island(
          'island-1',
          state: <String, Object?>{'text': ''},
          updates: <String, String>{'text': r'$event.target.value'},
        ),
      ]),
    ),
    document: MapHydrationDocument(<String, String?>{
      'island-1': '{"text":""}',
    }),
  );
  _expect(r'$event never flags a binding', withEvent.clean, true);
}

// ===========================================================================
// Fixtures and helpers
// ===========================================================================

/// The `__lahg_hydration__` JSON the compiler emits for [islands].
String _payload(List<Map<String, Object?>> islands) =>
    jsonEncode(<String, Object?>{'version': 1, 'islands': islands});

Map<String, Object?> _island(
  String id, {
  Map<String, Object?> state = const <String, Object?>{},
  Map<String, String>? updates,
}) => <String, Object?>{
  'id': id,
  'component': 'App#1/Widget#2',
  'state': state,
  if (updates != null && updates.isNotEmpty) 'updates': updates,
};

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

/// Lets the scheduler's microtask flush run.
Future<void> await0(ReactiveContext context) => context.tick();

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

/// Asserts [body] throws an [IslandException] (expression subset).
void _expectThrowsIsland(String name, void Function() body) {
  _checks++;
  try {
    body();
    _failures++;
    stdout.writeln('FAIL $name');
    stdout.writeln('  expected: IslandException');
    stdout.writeln('  actual:   no exception');
  } on IslandException {
    stdout.writeln('PASS $name');
  } catch (error) {
    _failures++;
    stdout.writeln('FAIL $name');
    stdout.writeln('  expected: IslandException');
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
