// Tests for keyed list reconciliation — run with:
// dart run test/reconcile_test.dart
//
// The algorithm runs against an in-memory tree, which is exactly the point
// of the ReconcileHost seam: the same code drives the real DOM in the
// browser and this harness on the VM. Every check verifies the *tree*
// (order, identity, membership), not just the counters.

import 'dart:io';

import 'package:lahg_render/lahg_render.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  stdout.writeln('== keyed reconciliation');

  _section('Matching');
  _matching();

  _section('Insertions and removals');
  _insertRemove();

  _section('Moves and identity preservation');
  _moves();

  _section('Duplicate keys');
  _duplicates();

  _section('Unkeyed (index-keyed) lists');
  _unkeyed();

  _section('Edge cases');
  _edge();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ---------------------------------------------------------------------------
// In-memory host
// ---------------------------------------------------------------------------

/// A node is just its label; the tree lives in [TreeHost].
class Node {
  Node(this.label);
  final String label;
  @override
  String toString() => label;
}

/// A flat list per parent is enough: the reconciler only ever works
/// inside one block container.
class TreeHost implements ReconcileHost<Node> {
  final List<Node> children = <Node>[];

  @override
  Node? previousSibling(Node node) {
    final i = children.indexOf(node);
    return i <= 0 ? null : children[i - 1];
  }

  @override
  Node? nextSibling(Node node) {
    final i = children.indexOf(node);
    return i < 0 || i >= children.length - 1 ? null : children[i + 1];
  }

  @override
  void insertBefore(Node node, Node? reference) {
    children.remove(node); // insert-before of a present node *moves* it
    if (reference == null) {
      children.add(node);
    } else {
      children.insert(children.indexOf(reference), node);
    }
  }

  @override
  void remove(Node node) => children.remove(node);

  String get state => children.join(',');
}

/// Drives one reconciliation against [TreeHost], creating nodes labelled
/// with their key (like the live ones) and returning the result.
ReconcileResult<Node> run(
  TreeHost host,
  List<Object?> newKeys, {
  bool keyed = true,
}) {
  final current = <({Object? key, Node node})>[
    for (final node in host.children)
      (key: keyed ? _keyOf(node.label) : null, node: node),
  ];
  return reconcileList<Node>(
    host,
    current,
    newKeys,
    (key, index) => Node('k-${key ?? 'i$index'}'),
  );
}

/// Live nodes are labelled with their key at creation: `k-<key>`.
Object? _keyOf(String label) {
  if (!label.startsWith('k-')) return null;
  final raw = label.substring(2);
  return int.tryParse(raw) ?? raw;
}

Node keyed(Object key) => Node('k-$key');

// ---------------------------------------------------------------------------
// Sections
// ---------------------------------------------------------------------------

void _matching() {
  final host = TreeHost()..children.addAll([keyed(1), keyed(2), keyed(3)]);
  final result = run(host, [1, 2, 3]);

  _expect('identical list creates nothing', result.created, isEmpty);
  _expect('identical list removes nothing', result.removed, isEmpty);
  _expect('identical list moves nothing', result.moves, 0);
  _expect('all nodes reused', result.reused.length, 3);
  _expect('tree untouched', host.state, 'k-1,k-2,k-3');

  // A subset: only the missing nodes go away.
  final sub = run(host, [1, 3]);
  _expect('dropped key is removed', sub.removed.map((n) => n.label), ['k-2']);
  _expect('tree after subset', host.state, 'k-1,k-3');

  // A superset: appended nodes are fresh, existing ones untouched.
  final sup = run(host, [1, 3, 4]);
  _expect('new key is created', sup.created.length, 1);
  _expect('existing nodes not recreated', sup.reused.length, 2);
  _expect('append needs no move', sup.moves, 0);
  _expect('tree after superset', host.state, 'k-1,k-3,k-4');
}

void _insertRemove() {
  // Insert in the middle: everything after it shifts once.
  final host = TreeHost()..children.addAll([keyed(1), keyed(3)]);
  final result = run(host, [1, 2, 3]);
  _expect('middle insert creates one', result.created.length, 1);
  _expect('middle insert keeps both live', result.removed, isEmpty);
  _expect('tree after middle insert', host.state, 'k-1,k-2,k-3');

  // Remove from the middle.
  final rm = run(host, [1, 3]);
  _expect('middle remove detaches exactly one', rm.removed.length, 1);
  _expect('tree after middle remove', host.state, 'k-1,k-3');

  // Clear the whole list.
  final clear = run(host, <Object?>[]);
  _expect('clear removes everything', clear.removed.length, 2);
  _expect('clear leaves the container empty', host.state, '');
  _expect('clear creates nothing', clear.created, isEmpty);

  // Refill from empty.
  final refill = run(host, [7, 8]);
  _expect('refill creates all', refill.created.length, 2);
  _expect('tree refilled', host.state, 'k-7,k-8');
}

void _moves() {
  // Reversal: the classic case — every node stays alive.
  final host = TreeHost()
    ..children.addAll([keyed(1), keyed(2), keyed(3), keyed(4)]);
  final identity = List<Node>.of(host.children);
  final result = run(host, [4, 3, 2, 1]);

  _expect('reversal creates nothing', result.created, isEmpty);
  _expect('reversal removes nothing', result.removed, isEmpty);
  _expect(
    'reversal preserves every node object',
    result.reused.toSet().containsAll(identity) &&
        identity.toSet().containsAll(result.reused),
    true,
  );
  _expect('tree reversed', host.state, 'k-4,k-3,k-2,k-1');
  _expect('reversal reports moves', result.moves > 0, true);

  // Swap two neighbours: exactly one move.
  final swapHost = TreeHost()..children.addAll([keyed(1), keyed(2)]);
  final swap = run(swapHost, [2, 1]);
  _expect('swap preserves identity', swap.created + swap.removed, isEmpty);
  _expect('swap of two needs one move', swap.moves, 1);
  _expect('tree swapped', swapHost.state, 'k-2,k-1');

  // Move the head to the tail — the tail position is already correct for
  // nothing, so the moved node is inserted once.
  final rotHost = TreeHost()..children.addAll([keyed(1), keyed(2), keyed(3)]);
  final rot = run(rotHost, [2, 3, 1]);
  _expect('rotation preserves identity', rot.created + rot.removed, isEmpty);
  _expect('tree rotated', rotHost.state, 'k-2,k-3,k-1');

  // Insert at the front: existing nodes keep identity, one move each at
  // most — and the tree order is correct, which is what matters.
  final frontHost = TreeHost()..children.addAll([keyed(2), keyed(3)]);
  final front = run(frontHost, [1, 2, 3]);
  _expect('front insert creates one', front.created.length, 1);
  _expect('front insert preserves the tail', front.removed, isEmpty);
  _expect('tree front-inserted', frontHost.state, 'k-1,k-2,k-3');
}

void _duplicates() {
  // Duplicate keys in the source list: first reuses, rest are fresh.
  final host = TreeHost()..children.addAll([keyed(1), keyed(2)]);
  final result = run(host, [1, 1, 2]);

  _expect('duplicate key creates a second node', result.created.length, 1);
  _expect(
    'first occurrence reused',
    result.reused.contains(host.children[0]),
    true,
  );
  _expect('tree with duplicate', host.state, 'k-1,k-1,k-2');

  // Duplicate *live* nodes for one key: only the first survives when the
  // key is still wanted.
  final dupHost = TreeHost()
    ..children.addAll([keyed(5), Node('k-5'), keyed(6)]);
  final dup = run(dupHost, [5, 6]);
  _expect('extra live node for a wanted key is removed', dup.removed.length, 1);
  _expect('tree deduplicated', dupHost.state, 'k-5,k-6');

  // Duplicate live nodes where the key is dropped: both go.
  final goneHost = TreeHost()..children.addAll([keyed(9), Node('k-9')]);
  final gone = run(goneHost, <Object?>[1]);
  _expect('dropped key removes every live occurrence', gone.removed.length, 2);
  _expect('tree after dropping duplicates', goneHost.state, 'k-1');
}

void _unkeyed() {
  // Positional reuse: no key function, items match by position.
  final host = TreeHost()..children.addAll([Node('a'), Node('b'), Node('c')]);
  final current = <({Object? key, Node node})>[
    for (var i = 0; i < host.children.length; i++)
      (key: i, node: host.children[i]),
  ];
  final result = reconcileList<Node>(host, current, [0, 1, 2, 3], (k, i) {
    final node = Node('n$i');
    return node;
  });

  _expect('positional match reuses all three', result.reused.length, 3);
  _expect('only the tail is created', result.created.length, 1);
  _expect('positional list appends without moves', result.moves, 0);
  _expect('tree', host.state, 'a,b,c,n3');
}

void _edge() {
  // Empty -> empty: a no-op.
  final host = TreeHost();
  final noop = run(host, <Object?>[]);
  _expect(
    'empty to empty does nothing',
    noop.created.isEmpty && noop.removed.isEmpty && noop.moves == 0,
    true,
  );

  // Single element replaced entirely.
  final one = TreeHost()..children.add(keyed(1));
  final replace = run(one, [2]);
  _expect('single replace creates one', replace.created.length, 1);
  _expect('single replace removes one', replace.removed.length, 1);
  _expect('tree replaced', one.state, 'k-2');

  // Keys of different types never collide (== comparison). Built by hand:
  // labels are only a convenience for the other tests, and `1` and `'1'`
  // would render identically.
  final typedHost = TreeHost()..children.addAll([Node('int-1'), Node('str-1')]);
  final typedCurrent = <({Object? key, Node node})>[
    (key: 1, node: typedHost.children[0]),
    (key: '1', node: typedHost.children[1]),
  ];
  final keepInt = reconcileList<Node>(typedHost, typedCurrent, [
    1,
  ], (k, i) => Node('fresh'));
  _expect(
    'int 1 and string "1" are different keys',
    keepInt.removed.map((n) => n.label),
    ['str-1'],
  );
  _expect('the int-keyed node survives', typedHost.state, 'int-1');

  final typedHost2 = TreeHost()
    ..children.addAll([Node('int-1'), Node('str-1')]);
  final typedCurrent2 = <({Object? key, Node node})>[
    (key: 1, node: typedHost2.children[0]),
    (key: '1', node: typedHost2.children[1]),
  ];
  final keepStr = reconcileList<Node>(typedHost2, typedCurrent2, [
    '1',
  ], (k, i) => Node('fresh'));
  _expect(
    'the string-keyed node survives instead',
    keepStr.removed.map((n) => n.label),
    ['int-1'],
  );
  _expect('string key kept', typedHost2.state, 'str-1');
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

/// Sentinel: the actual value must be an empty iterable.
const Object isEmpty = #empty;

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  final pass = _match(actual, expected);
  if (pass) {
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
  if (expected is Iterable && actual is Iterable) {
    final a = actual.toList();
    final b = expected.toList();
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (!_match(a[i], b[i])) return false;
    }
    return true;
  }
  return actual == expected;
}
