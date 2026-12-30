/// Compiler-side hydration contract: the versioned, serializable metadata a
/// browser runtime consumes to attach behaviour to server-rendered markup.
///
/// The payload never contains executable code: island state is JSON data,
/// event bindings are *declarative* references (event name → state key →
/// expression source) that the runtime evaluates with its own expression
/// evaluator, and server functions are never serialized. When a handler
/// cannot be reduced to such a reference the compiler records a warning
/// (diagnostic `LAHG2001`) and omits the binding instead of inventing one.
///
/// ## Schema (version 1)
///
/// ```json
/// {
///   "version": 1,
///   "islands": [
///     {
///       "id": "island-1",
///       "component": "App#1/Counter#2",
///       "state": {"count": 0},
///       "events": {"click": ["count"]},
///       "updates": {"count": "count + 1"},
///       "rpcs": {},
///       "queries": []
///     }
///   ]
/// }
/// ```
///
/// * `version` — schema version; consumers must reject unknown versions.
/// * `islands` — those the page shows, not those in a `<template>`, in
///   creation order (deterministic for a given render).
/// * `state` — JSON-safe initial state (`Island.state` degrades unsupported
///   values to strings; [HydrationSerializer] reports those keys).
/// * `events` / `updates` / `rpcs` — derived bindings merged from every
///   element of the island in render order (first expression wins per
///   state key); explicit author-written `data-lahg-*` attributes live in
///   the DOM and are not duplicated here.
/// * `queries` — pending service queries (`PendingQuery.toJson`).
///
/// ## Safe embedding
///
/// [HydrationPayload.embeddableJson] escapes `<`, U+2028 and U+2029 so the
/// payload can be placed inside `<script type="application/json">` without
/// ever closing the script element or breaking JSON parsers.
library;

import 'dart:convert';

import '../jsx/interpreter.dart' show escapeHtml;
import '../render/render_context.dart';

/// One island's hydration record.
class HydrationIsland {
  const HydrationIsland({
    required this.id,
    required this.component,
    required this.state,
    required this.events,
    required this.updates,
    required this.rpcs,
    required this.queries,
  });

  /// Stable island identifier (`island-1`, ...), matching the
  /// `data-lahg-island` attribute in the markup.
  final String id;

  /// Component instance key (`App#1/Counter#2`), for diagnostics and
  /// runtime matching.
  final String component;

  /// JSON-safe initial state.
  final Map<String, Object?> state;

  /// Event name → state keys it updates.
  final Map<String, List<String>> events;

  /// State key → expression source the runtime re-evaluates.
  final Map<String, String> updates;

  /// Event name → `{service, method, args}` RPC descriptor.
  final Map<String, Map<String, String>> rpcs;

  /// Pending service queries, JSON-ready.
  final List<Map<String, Object?>> queries;

  /// Whether this island carries no bindings at all (a purely static
  /// state holder).
  bool get isStatic =>
      events.isEmpty && updates.isEmpty && rpcs.isEmpty && queries.isEmpty;

  Map<String, Object?> toJson() => <String, Object?>{
    'id': id,
    'component': component,
    'state': state,
    if (events.isNotEmpty) 'events': events,
    if (updates.isNotEmpty) 'updates': updates,
    if (rpcs.isNotEmpty) 'rpcs': rpcs,
    if (queries.isNotEmpty) 'queries': queries,
  };

  @override
  String toString() => 'HydrationIsland($id, ${state.length} state keys)';
}

/// The versioned hydration payload of one render.
class HydrationPayload {
  HydrationPayload._(this.islands, [this.lateProps = const {}]);

  /// Schema version of this payload. Bumped only for breaking changes;
  /// additive fields keep the same version.
  static const int schemaVersion = 1;

  /// The `<script type="application/json">` element id the runtime reads.
  static const String scriptId = '__lahg_hydration__';

  /// Islands in creation order. Unmodifiable — a payload is a snapshot.
  final List<HydrationIsland> islands;

  /// What the islands that were sent before all of them was rendered use of
  /// the one around them: island id → `data-lahg-props`.
  final Map<String, Map<String, String>> lateProps;

  /// Whether the page has nothing to hydrate (no islands).
  bool get isEmpty => islands.isEmpty;

  /// The payload as a JSON-ready map (`version` + `islands`).
  Map<String, Object?> toJson() => <String, Object?>{
    'version': schemaVersion,
    'islands': [for (final island in islands) island.toJson()],
  };

  /// Compact JSON of [toJson] — deterministic key and island order.
  String encode() => jsonEncode(toJson());

  /// JSON safe to embed inside `<script type="application/json">`.
  ///
  /// Every `<` is replaced by its JSON unicode escape, so a literal
  /// `</script` or `<!--` can never appear in the output; the JS line
  /// terminators U+2028/U+2029 are escaped the same way — valid JSON in
  /// every position.
  String embeddableJson() => encode()
      .replaceAll('<', '\\u003c')
      .replaceAll('\u2028', '\\u2028')
      .replaceAll('\u2029', '\\u2029');

  /// The complete `<script>` element carrying the payload (empty when
  /// [isEmpty] — a static page needs no hydration data).
  String scriptTag() => isEmpty
      ? ''
      : '<script type="application/json" id="$scriptId"'
            '${lateProps.isEmpty ? '' : ' data-lahg-late="${escapeHtml(jsonEncode(lateProps))}"'}>'
            '${embeddableJson()}</script>';

  @override
  String toString() =>
      'HydrationPayload(v$schemaVersion, ${islands.length} islands)';
}

/// Builds [HydrationPayload] objects from a finished render.
class HydrationSerializer {
  const HydrationSerializer._();

  /// Records a degraded-state warning for every island state key whose
  /// value could not be represented in JSON with its type intact.
  ///
  /// Returns the warning messages (empty when every value is JSON-safe);
  /// callers forward them to the render's warning list so they surface as
  /// diagnostics.
  static List<String> degradedStateWarnings(RenderContext rc) {
    final warnings = <String>[];
    for (final island in rc.islands.values) {
      for (final key in island.degradedStateKeys) {
        warnings.add(
          'island ${island.id} state "$key" is not JSON-serializable '
          'and was degraded to a string',
        );
      }
    }
    return warnings;
  }

  /// Serializes the islands of [rc] that the page shows, in creation order.
  ///
  /// Those in a template are left out: the browser would look for them in the
  /// document, where they are not.
  ///
  /// [rc.islands] is an insertion-ordered map, so the payload is
  /// deterministic for a given render tree.
  static HydrationPayload fromRenderContext(RenderContext rc) {
    final islands = <HydrationIsland>[];
    for (final island in rc.islands.values) {
      if (island.isExample) continue;
      islands.add(
        HydrationIsland(
          id: island.id,
          component: island.frame.key,
          state: Map<String, Object?>.unmodifiable(island.state),
          events: island.events,
          updates: island.updates,
          rpcs: island.rpcs,
          queries: [
            for (final query in island.pendingQueries)
              Map<String, Object?>.unmodifiable(query.toJson()),
          ],
        ),
      );
    }
    return HydrationPayload._(List<HydrationIsland>.unmodifiable(islands), {
      for (final island in rc.islands.values)
        if (island.isSentInParts && island.links.isNotEmpty)
          island.id: {
            for (final MapEntry(:key, :value) in island.links.entries)
              key: value.source,
          },
    });
  }

  /// An empty payload (schema version only) for static pages, so consumers
  /// can rely on the shape without special-casing `null`.
  static HydrationPayload empty() =>
      HydrationPayload._(const <HydrationIsland>[]);
}
