/// Keyed list reconciliation — the deterministic diff that gives island
/// lists stable identity across updates.
///
/// Pure Dart: the algorithm talks to the tree through [ReconcileHost], so
/// the same code drives the real DOM (via `bin/runtime.dart`'s glue) and
/// the tests (via an in-memory host).
///
/// ## Semantics
///
/// * **Keys** come from the block's key expression evaluated per item; a
///   `null` key falls back to the item's index. Keys are compared with
///   `==`, so a string `'1'` and a number `1` are different items.
/// * **Duplicate keys** in the source list: the first occurrence may reuse
///   the live node, later occurrences are always created fresh.
///   Duplicates are a source bug, not a crash.
/// * **Duplicate live nodes** for one key: the first occurrence survives
///   (when the key is still wanted), extras are removed.
/// * **Unkeyed lists** are keyed by index: items are reused positionally
///   and a removal shifts the tail (their index scope is refreshed by the
///   caller through [ReconcileResult.reused]).
/// * **Moves** preserve the live node — a reordered list never recreates
///   DOM it already has, so focus, selection and state inside an item
///   survive reordering.
/// * The pass is a single backwards walk: each node is checked against the
///   suffix that is already correct and moved only when it is out of
///   place, which makes append free and reorders O(n).
library;

/// What the reconciler needs from the platform: position queries and
/// three mutations. The DOM satisfies it directly.
abstract class ReconcileHost<N> {
  /// The node directly before [node] in its parent, or `null`.
  N? previousSibling(N node);

  /// The node directly after [node] in its parent, or `null`.
  N? nextSibling(N node);

  /// Inserts [node] so it immediately precedes [reference]; `null`
  /// appends. Inserting a node that is already in the tree *moves* it.
  void insertBefore(N node, N? reference);

  /// Detaches [node] from the tree.
  void remove(N node);
}

/// The outcome of one reconciliation pass.
class ReconcileResult<N> {
  const ReconcileResult({
    this.created = const [],
    this.removed = const [],
    this.reused = const [],
    this.moves = 0,
  });

  /// Nodes created from the template and inserted — the caller registers
  /// their bindings and scopes.
  final List<N> created;

  /// Nodes detached from the tree — the caller disposes their resources.
  final List<N> removed;

  /// Nodes that stayed in the tree — the caller refreshes their index
  /// scope (an item's position may have changed).
  final List<N> reused;

  /// How many nodes had to be moved to reach the target order.
  final int moves;
}

/// Reconciles the live [current] entries of one block against [newKeys],
/// using [host] for tree operations and [create] to build a node for a
/// key that has no live node yet.
///
/// [current] must be the block's live items *in tree order*. Host
/// mutations happen inside this call; the caller's bookkeeping (registering
/// bindings for [ReconcileResult.created], disposing the ones on
/// [ReconcileResult.removed]) happens after.
ReconcileResult<N> reconcileList<N>(
  ReconcileHost<N> host,
  List<({Object? key, N node})> current,
  List<Object?> newKeys,
  N Function(Object? key, int index) create,
) {
  // The first live node for each key — the one allowed to survive.
  final liveByKey = <Object?, N>{};
  for (final entry in current) {
    liveByKey.putIfAbsent(entry.key, () => entry.node);
  }

  // --- Match new keys to live nodes, creating what is missing ----------
  final seenKeys = <Object?>{};
  final target = <({N node, bool fresh})>[];
  final created = <N>[];
  final reused = <N>[];

  for (var index = 0; index < newKeys.length; index++) {
    final key = newKeys[index];
    N? match;
    // A repeated key in the source list always gets a fresh node.
    if (key != null && seenKeys.add(key)) match = liveByKey[key];
    if (match == null) {
      final node = create(key, index);
      created.add(node);
      target.add((node: node, fresh: true));
    } else {
      reused.add(match);
      target.add((node: match, fresh: false));
    }
  }

  // --- Removals: anything not wanted, plus duplicate live nodes -------
  final wanted = newKeys.toSet();
  final firstSeen = <Object?>{};
  final removed = <N>[];
  for (final entry in current) {
    final keep = wanted.contains(entry.key) && firstSeen.add(entry.key);
    if (!keep) {
      removed.add(entry.node);
      host.remove(entry.node);
    }
  }

  // --- Placement: backwards walk over the target order ----------------
  // A reused node is in place when it sits immediately before the
  // already-correct successor (or is last when there is none). Everything
  // else — every fresh node, every misplaced reused node — is inserted
  // at its target position; for a node already in the tree that moves it.
  var moves = 0;
  N? successor;
  for (var i = target.length - 1; i >= 0; i--) {
    final node = target[i].node;
    final inPlace =
        !target[i].fresh &&
        (successor == null
            ? host.nextSibling(node) == null
            : host.previousSibling(successor) == node);
    if (inPlace) {
      successor = node;
      continue;
    }
    host.insertBefore(node, successor);
    if (!target[i].fresh) moves++;
    successor = node;
  }

  return ReconcileResult<N>(
    created: created,
    removed: removed,
    reused: reused,
    moves: moves,
  );
}
