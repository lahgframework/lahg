/// Hydration: turning the server's payload plus what the document actually
/// contains into an explicit plan — which islands to initialize, with
/// which state, and what to report when the two disagree.
///
/// Pure Dart: the document is reached through [HydrationDocument], so the
/// real DOM (in `bin/runtime.dart`) and an in-memory map (in tests) are
/// interchangeable. Nothing here touches markup, evaluates a binding, or
/// mutates state — it only *decides*, which keeps every recovery rule
/// testable on the VM.
///
/// ## Contract
///
/// * The payload is the server's word: it is schema-validated on parse
///   ([ClientPayload.parse]) and its state wins whenever the document
///   disagrees ([HydrationMismatchKind.stateMismatch]). The document is
///   never discarded — only the island's own marker is corrected, so user
///   input and unrelated DOM survive a mismatch.
/// * A document island the payload does not describe (a hypermedia swap,
///   a partially rendered page) hydrates from its own `data-lahg-state`
///   with [IslandHydration.record] `null`: its attributes stay the source
///   of truth, exactly as the runtime already treats them.
/// * Nothing throws for a *disagreement*: mismatches are data
///   ([HydrationPlan.mismatches]) the runtime marks
///   (`data-lahg-hydration="mismatch"`) and reports. Only a payload that
///   cannot be parsed at all raises [HydrationException] — there is then
///   no state to hydrate *from*.
library;

import 'dart:convert';

import 'island.dart';

// ---------------------------------------------------------------------------
// Errors
// ---------------------------------------------------------------------------

/// Stable error codes for hydration failures. The `3xxx` band is the
/// browser runtime's (the compiler owns `1xxx`/`2xxx`).
class HydrationErrorCodes {
  const HydrationErrorCodes._();

  /// The payload is not JSON, or not the object shape schema v1 describes.
  static const String invalidPayload = 'LAHG3001';

  /// The payload declares a schema version this runtime does not know.
  static const String unsupportedVersion = 'LAHG3002';

  /// A payload island has no root in the document.
  static const String missingIsland = 'LAHG3003';

  /// A document island root is absent from the payload.
  static const String orphanIsland = 'LAHG3004';

  /// `data-lahg-state` is not a JSON object.
  static const String stateUnparseable = 'LAHG3005';

  /// Payload state and document state describe different values.
  static const String stateMismatch = 'LAHG3006';

  /// An island root carries no `data-lahg-state` at all.
  static const String stateMissing = 'LAHG3007';

  /// A binding expression reads an identifier the state does not have.
  static const String unresolvableBinding = 'LAHG3008';
}

/// A payload that cannot be parsed: there is nothing to hydrate from, so
/// the runtime reports this instead of guessing.
class HydrationException implements Exception {
  HydrationException(this.code, this.message);

  /// One of [HydrationErrorCodes].
  final String code;
  final String message;

  @override
  String toString() => 'HydrationException($code): $message';
}

// ---------------------------------------------------------------------------
// Payload (schema v1)
// ---------------------------------------------------------------------------

/// One island's record in the hydration payload.
class IslandRecord {
  const IslandRecord({
    required this.id,
    required this.component,
    required this.state,
    required this.events,
    required this.updates,
    required this.rpcs,
    required this.queries,
  });

  /// Stable island id, matching `data-lahg-island` in the markup.
  final String id;

  /// Component instance key (`App#1/Counter#2`), for diagnostics.
  final String component;

  /// JSON-safe initial state.
  final Map<String, Object?> state;

  /// Event name → state keys it updates.
  final Map<String, List<String>> events;

  /// State key → expression source re-evaluated on update.
  final Map<String, String> updates;

  /// Event name → `{action, args}` RPC descriptor (`args` is a source).
  final Map<String, Map<String, String>> rpcs;

  /// Pending service queries, JSON-ready.
  final List<Map<String, Object?>> queries;

  @override
  String toString() => 'IslandRecord($id, ${state.length} state keys)';
}

/// The parsed `__lahg_hydration__` payload: schema-validated, immutable,
/// and the browser-side twin of the compiler's `HydrationPayload`.
class ClientPayload {
  ClientPayload._(this.islands);

  /// Schema version this runtime understands. Additive fields keep it;
  /// breaking changes bump it.
  static const int schemaVersion = 1;

  /// The `<script type="application/json">` element id the runtime reads.
  static const String scriptId = '__lahg_hydration__';

  /// Islands in creation order.
  final List<IslandRecord> islands;

  /// Whether the page has nothing to hydrate.
  bool get isEmpty => islands.isEmpty;

  /// The record for [id], or `null`.
  IslandRecord? operator [](String id) {
    for (final island in islands) {
      if (island.id == id) return island;
    }
    return null;
  }

  /// Parses and validates [source] against schema v1.
  ///
  /// Throws [HydrationException] for anything that is not a well-formed
  /// payload — invalid JSON, a missing or wrong-typed field, a duplicate
  /// island id, or an unknown [schemaVersion]. The checks are
  /// deliberately strict: a payload that half-loads would hydrate islands
  /// with partial state, which is worse than not hydrating.
  static ClientPayload parse(String source) {
    final Object? root;
    try {
      root = jsonDecode(source);
    } on FormatException catch (error) {
      throw HydrationException(
        HydrationErrorCodes.invalidPayload,
        'payload is not valid JSON: ${error.message}',
      );
    }
    if (root is! Map<String, Object?>) {
      throw HydrationException(
        HydrationErrorCodes.invalidPayload,
        'payload root must be an object, got ${_typeName(root)}',
      );
    }

    final version = root['version'];
    if (version is! int) {
      throw HydrationException(
        HydrationErrorCodes.invalidPayload,
        'payload needs an integer "version", got ${_typeName(version)}',
      );
    }
    if (version != schemaVersion) {
      throw HydrationException(
        HydrationErrorCodes.unsupportedVersion,
        'payload schema v$version, this runtime speaks v$schemaVersion',
      );
    }

    final rawIslands = root['islands'];
    if (rawIslands is! List<Object?>) {
      throw HydrationException(
        HydrationErrorCodes.invalidPayload,
        'payload needs an "islands" array, got ${_typeName(rawIslands)}',
      );
    }

    final islands = <IslandRecord>[];
    final seen = <String>{};
    for (var i = 0; i < rawIslands.length; i++) {
      final raw = rawIslands[i];
      if (raw is! Map<String, Object?>) {
        throw HydrationException(
          HydrationErrorCodes.invalidPayload,
          'islands[$i] must be an object, got ${_typeName(raw)}',
        );
      }
      final id = raw['id'];
      if (id is! String || id.isEmpty) {
        throw HydrationException(
          HydrationErrorCodes.invalidPayload,
          'islands[$i] needs a non-empty string "id"',
        );
      }
      if (!seen.add(id)) {
        throw HydrationException(
          HydrationErrorCodes.invalidPayload,
          'duplicate island id "$id"',
        );
      }
      final component = raw['component'];
      if (component is! String) {
        throw HydrationException(
          HydrationErrorCodes.invalidPayload,
          'island "$id" needs a string "component"',
        );
      }
      final state = raw['state'];
      if (state is! Map<String, Object?>) {
        throw HydrationException(
          HydrationErrorCodes.invalidPayload,
          'island "$id" needs an object "state", got ${_typeName(state)}',
        );
      }

      islands.add(
        IslandRecord(
          id: id,
          component: component,
          state: Map<String, Object?>.unmodifiable(state),
          events: _stringListMap(raw['events'], id, 'events'),
          updates: _stringMap(raw['updates'], id, 'updates'),
          rpcs: _rpcMap(raw['rpcs'], id),
          queries: _queryList(raw['queries'], id),
        ),
      );
    }
    return ClientPayload._(List<IslandRecord>.unmodifiable(islands));
  }

  @override
  String toString() => 'ClientPayload(v$schemaVersion, ${islands.length})';
}

// ---------------------------------------------------------------------------
// Document
// ---------------------------------------------------------------------------

/// What hydration needs to know about the document: which island roots
/// exist, and the raw state marker each one carries.
///
/// `bin/runtime.dart` implements this over the real DOM; tests use
/// [MapHydrationDocument].
abstract class HydrationDocument {
  /// Island roots (`data-lahg-island`) in document order.
  Iterable<String> get islandIds;

  /// The raw `data-lahg-state` of island [id]. `null` means the root
  /// exists but carries no state marker — a *missing* root is reported by
  /// [islandIds] instead, so the two failures stay distinguishable.
  String? stateJson(String id);
}

/// A [HydrationDocument] over an in-memory map: keys are island ids in
/// document order, values are raw `data-lahg-state` JSON (`null` = no
/// attribute).
class MapHydrationDocument implements HydrationDocument {
  MapHydrationDocument([Map<String, String?>? states])
    : _states = <String, String?>{...?states};

  final Map<String, String?> _states;

  /// Adds or replaces an island root — test and glue convenience.
  void putIsland(String id, [String? stateJson]) => _states[id] = stateJson;

  @override
  Iterable<String> get islandIds => _states.keys;

  @override
  String? stateJson(String id) => _states[id];
}

// ---------------------------------------------------------------------------
// Analysis
// ---------------------------------------------------------------------------

/// What kind of disagreement the analysis found.
enum HydrationMismatchKind {
  /// A payload island has no root in the document.
  missingIsland,

  /// A document island root is absent from the payload.
  orphanIsland,

  /// The island root carries no `data-lahg-state`.
  stateMissing,

  /// `data-lahg-state` is not a JSON object.
  stateUnparseable,

  /// Payload state and document state describe different values.
  stateMismatch,

  /// A binding expression reads an identifier the state does not have.
  unresolvableBinding,
}

/// One disagreement, with a stable code and enough context to debug it.
class HydrationMismatch {
  const HydrationMismatch({
    required this.kind,
    required this.code,
    required this.islandId,
    required this.message,
  });

  final HydrationMismatchKind kind;

  /// One of [HydrationErrorCodes].
  final String code;

  /// The island it concerns (empty for page-level findings).
  final String islandId;

  /// Human-readable detail, safe to log.
  final String message;

  @override
  String toString() => 'HydrationMismatch($code, $islandId): $message';
}

/// What the runtime must do for one island.
class IslandHydration {
  const IslandHydration({
    required this.id,
    required this.state,
    this.record,
    this.markMismatch = false,
  });

  /// Island id — the root to initialize.
  final String id;

  /// The effective initial state: payload state when the payload knows
  /// the island, the island's own marker otherwise. Never null — an
  /// island with nothing to state hydrates with an empty map.
  final Map<String, Object?> state;

  /// The payload's bindings for this island; `null` for a document-only
  /// island, whose attributes remain the source of truth.
  final IslandRecord? record;

  /// Whether the root must be marked `data-lahg-hydration="mismatch"`.
  final bool markMismatch;

  @override
  String toString() =>
      'IslandHydration($id, ${state.length} keys${markMismatch ? ', MISMATCH' : ''})';
}

/// The outcome of analysis: initialize [islands], report [mismatches].
class HydrationPlan {
  const HydrationPlan({required this.islands, required this.mismatches});

  /// Islands to initialize, in document order.
  final List<IslandHydration> islands;

  /// Every disagreement found — empty when document and payload agree.
  final List<HydrationMismatch> mismatches;

  /// Whether the page hydrated without a single disagreement.
  bool get clean => mismatches.isEmpty;

  @override
  String toString() =>
      'HydrationPlan(${islands.length} islands, ${mismatches.length} mismatches)';
}

/// Reconciles [payload] against [document] and decides what to hydrate.
///
/// Recovery rules — the whole point of the analysis:
///
/// * **Island in both, states agree** → hydrate with the payload state,
///   no marking. The common case costs one deep comparison.
/// * **Island in both, states disagree** (or the marker is missing or
///   unparseable) → hydrate with the *payload* state and mark the root.
///   The payload is the versioned, validated contract; the marker is an
///   unvalidated string. Nothing else in the document is touched, so
///   unrelated DOM and user input survive.
/// * **Island only in the payload** → nothing to initialize; report
///   [HydrationMismatchKind.missingIsland]. The page continues: every
///   other island still hydrates.
/// * **Island only in the document** (a hypermedia swap, a stale payload)
///   → hydrate from its own marker with no record, and report
///   [HydrationMismatchKind.orphanIsland]. Attributes stay authoritative
///   for it, which is exactly how the runtime already treats swapped-in
///   markup.
/// * **A binding that cannot resolve** → report
///   [HydrationMismatchKind.unresolvableBinding] and mark the island, but
///   still initialize it: one suspicious expression must not disable the
///   island's other bindings (and the reactive engine isolates the
///   failure if it does fire).
///
/// The pass never throws: a disagreement is data, not an exception.
HydrationPlan planHydration({
  required ClientPayload payload,
  required HydrationDocument document,
}) {
  final mismatches = <HydrationMismatch>[];
  final islands = <IslandHydration>[];
  final payloadIds = <String>{for (final island in payload.islands) island.id};

  for (final record in payload.islands) {
    final id = record.id;
    if (!document.islandIds.contains(id)) {
      mismatches.add(
        HydrationMismatch(
          kind: HydrationMismatchKind.missingIsland,
          code: HydrationErrorCodes.missingIsland,
          islandId: id,
          message: 'payload island "$id" has no root in the document',
        ),
      );
      continue;
    }

    var state = record.state;
    var mark = false;

    final marker = document.stateJson(id);
    if (marker == null) {
      mark = true;
      mismatches.add(
        HydrationMismatch(
          kind: HydrationMismatchKind.stateMissing,
          code: HydrationErrorCodes.stateMissing,
          islandId: id,
          message:
              'island "$id" carries no data-lahg-state; using payload state',
        ),
      );
    } else {
      final parsed = _jsonObject(marker);
      if (parsed == null) {
        mark = true;
        mismatches.add(
          HydrationMismatch(
            kind: HydrationMismatchKind.stateUnparseable,
            code: HydrationErrorCodes.stateUnparseable,
            islandId: id,
            message: 'island "$id" data-lahg-state is not a JSON object',
          ),
        );
      } else if (!_deepEquals(parsed, record.state)) {
        mark = true;
        state = record.state;
        mismatches.add(
          HydrationMismatch(
            kind: HydrationMismatchKind.stateMismatch,
            code: HydrationErrorCodes.stateMismatch,
            islandId: id,
            message: 'island "$id" document state disagrees with payload state',
          ),
        );
      }
    }

    for (final problem in _unresolvableBindings(record)) {
      mark = true;
      mismatches.add(problem);
    }

    islands.add(
      IslandHydration(id: id, state: state, record: record, markMismatch: mark),
    );
  }

  for (final id in document.islandIds) {
    if (payloadIds.contains(id)) continue;
    final marker = document.stateJson(id);
    final parsed = marker == null ? null : _jsonObject(marker);
    if (parsed == null) {
      // Nothing trustworthy to initialize from: leave the markup alone.
      mismatches.add(
        HydrationMismatch(
          kind: marker == null
              ? HydrationMismatchKind.stateMissing
              : HydrationMismatchKind.stateUnparseable,
          code: marker == null
              ? HydrationErrorCodes.stateMissing
              : HydrationErrorCodes.stateUnparseable,
          islandId: id,
          message:
              'document island "$id" is not in the payload and has no '
              'usable state',
        ),
      );
      continue;
    }
    mismatches.add(
      HydrationMismatch(
        kind: HydrationMismatchKind.orphanIsland,
        code: HydrationErrorCodes.orphanIsland,
        islandId: id,
        message:
            'document island "$id" is not in the payload; hydrating '
            'from its own state marker',
      ),
    );
    islands.add(
      IslandHydration(
        id: id,
        state: Map<String, Object?>.unmodifiable(parsed),
        record: null,
        markMismatch: true,
      ),
    );
  }

  return HydrationPlan(islands: islands, mismatches: mismatches);
}

// ---------------------------------------------------------------------------
// Binding validation
// ---------------------------------------------------------------------------

// Imported lazily to keep this file's header honest about dependencies.
// (island.dart is a sibling library with no DOM knowledge.)

/// Reports every binding expression of [record] that reads an identifier
/// the record's own state does not define.
///
/// Parsing happens without evaluation — [islandExpressionIdentifiers]
/// walks the syntax tree — so validation can never run a setter, call a
/// method or mutate state. `$event` is always available at run time and
/// is therefore never reported.
List<HydrationMismatch> _unresolvableBindings(IslandRecord record) {
  final problems = <HydrationMismatch>[];
  final known = record.state.keys.toSet();

  void check(String where, String source) {
    final identifiers = islandExpressionIdentifiers(source);
    for (final name in identifiers) {
      if (known.contains(name)) continue;
      problems.add(
        HydrationMismatch(
          kind: HydrationMismatchKind.unresolvableBinding,
          code: HydrationErrorCodes.unresolvableBinding,
          islandId: record.id,
          message:
              'island "${record.id}" $where reads "$name", which is '
              'not in its state',
        ),
      );
    }
  }

  record.updates.forEach(check);
  for (final binding in record.rpcs.values) {
    final args = binding['args'];
    if (args != null && args.isNotEmpty) check('rpc args', args);
  }
  return problems;
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// [source] decoded as a JSON object, or `null` when it is not valid JSON
/// or not an object — the two failure modes hydration reports as
/// `stateUnparseable`.
Map<String, Object?>? _jsonObject(String source) {
  try {
    final value = jsonDecode(source);
    return value is Map<String, Object?> ? value : null;
  } on FormatException {
    return null;
  }
}

/// Structural equality for JSON-decoded state: maps and lists compare
/// contents, everything else with `==` (where `1 == 1.0` holds, matching
/// JSON's single number type).
bool _deepEquals(Object? a, Object? b) {
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key)) return false;
      if (!_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  if (a is List && b is List) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_deepEquals(a[i], b[i])) return false;
    }
    return true;
  }
  return a == b;
}

String _typeName(Object? value) => switch (value) {
  null => 'null',
  _ when value is Map => 'object',
  _ when value is List => 'array',
  final other => other.runtimeType.toString(),
};

Map<String, List<String>> _stringListMap(
  Object? value,
  String id,
  String field,
) {
  if (value == null) return const <String, List<String>>{};
  if (value is! Map<String, Object?>) {
    throw HydrationException(
      HydrationErrorCodes.invalidPayload,
      'island "$id" "$field" must be an object',
    );
  }
  final out = <String, List<String>>{};
  for (final entry in value.entries) {
    final keys = entry.value;
    if (keys is! List<Object?> || keys.any((key) => key is! String)) {
      throw HydrationException(
        HydrationErrorCodes.invalidPayload,
        'island "$id" "$field.${entry.key}" must be an array of strings',
      );
    }
    out[entry.key] = List<String>.unmodifiable(keys.cast<String>());
  }
  return Map<String, List<String>>.unmodifiable(out);
}

Map<String, String> _stringMap(Object? value, String id, String field) {
  if (value == null) return const <String, String>{};
  if (value is! Map<String, Object?>) {
    throw HydrationException(
      HydrationErrorCodes.invalidPayload,
      'island "$id" "$field" must be an object',
    );
  }
  final out = <String, String>{};
  for (final entry in value.entries) {
    final expression = entry.value;
    if (expression is! String) {
      throw HydrationException(
        HydrationErrorCodes.invalidPayload,
        'island "$id" "$field.${entry.key}" must be a string expression',
      );
    }
    out[entry.key] = expression;
  }
  return Map<String, String>.unmodifiable(out);
}

Map<String, Map<String, String>> _rpcMap(Object? value, String id) {
  if (value == null) return const <String, Map<String, String>>{};
  if (value is! Map<String, Object?>) {
    throw HydrationException(
      HydrationErrorCodes.invalidPayload,
      'island "$id" "rpcs" must be an object',
    );
  }
  final out = <String, Map<String, String>>{};
  for (final entry in value.entries) {
    final binding = entry.value;
    if (binding is! Map<String, Object?>) {
      throw HydrationException(
        HydrationErrorCodes.invalidPayload,
        'island "$id" "rpcs.${entry.key}" must be an object',
      );
    }
    if (binding['action'] is! String) {
      throw HydrationException(
        HydrationErrorCodes.invalidPayload,
        'island "$id" "rpcs.${entry.key}" needs a string "action"',
      );
    }
    for (final field in binding.entries) {
      if (field.value is! String) {
        throw HydrationException(
          HydrationErrorCodes.invalidPayload,
          'island "$id" "rpcs.${entry.key}.${field.key}" must be a string',
        );
      }
    }
    out[entry.key] = Map<String, String>.unmodifiable(<String, String>{
      for (final field in binding.entries) field.key: field.value as String,
    });
  }
  return Map<String, Map<String, String>>.unmodifiable(out);
}

List<Map<String, Object?>> _queryList(Object? value, String id) {
  if (value == null) return const <Map<String, Object?>>[];
  if (value is! List<Object?>) {
    throw HydrationException(
      HydrationErrorCodes.invalidPayload,
      'island "$id" "queries" must be an array',
    );
  }
  final out = <Map<String, Object?>>[];
  for (final item in value) {
    if (item is! Map<String, Object?>) {
      throw HydrationException(
        HydrationErrorCodes.invalidPayload,
        'island "$id" query entries must be objects',
      );
    }
    out.add(Map<String, Object?>.unmodifiable(item));
  }
  return List<Map<String, Object?>>.unmodifiable(out);
}
