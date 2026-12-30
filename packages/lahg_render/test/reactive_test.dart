// Tests for the reactive core — run with: dart run test/reactive_test.dart
//
// State tracking, effects, conditional dependencies, batching, the loop
// guard, error isolation, disposal and the scope overlay. Everything here
// is DOM-free: the DOM glue sits on top of these primitives.

import 'dart:io';

import 'package:lahg_render/lahg_render.dart';

int _failures = 0;
int _checks = 0;

Future<void> main() async {
  stdout.writeln('== reactive core');

  _section('ReactiveState');
  await _state();

  _section('Effects and dependency tracking');
  await _effects();

  _section('Conditional dependencies');
  await _conditional();

  _section('Batching and the scheduler');
  await _batching();

  _section('Loop guard');
  await _loops();

  _section('Error isolation');
  await _errors();

  _section('Disposal');
  await _disposal();

  _section('Shared values');
  await _shared();

  _section('Expected values');
  await _expected();

  _section('Scope overlay');
  await _scoped();

  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) {
    exitCode = 1;
  }
}

// ---------------------------------------------------------------------------
// Shared values
// ---------------------------------------------------------------------------

Future<void> _expected() async {
  final ctx = ReactiveContext(onError: _capture());
  final shared = SharedValues();
  final expected = ExpectedValues(shared);
  final state = ReactiveState(ctx, {
    'n': [1],
    'list': {'status': 'success', 'data': 'a', 'error': null},
    'none': {'status': 'busy', 'data': null, 'error': null},
  });
  ExpectedChange add(int n) =>
      (list) => [...list! as List<Object?>, n];

  final two = expected.add(state, 'n', add(2));
  final three = expected.add(state, 'n', add(3));
  final four = expected.add(state, 'n', add(4));
  _expect('changes are shown at once', state['n'], [1, 2, 3, 4]);
  two(true);
  _expect('one that has happened stays', state['n'], [1, 2, 3, 4]);
  three(false);
  _expect('one that has not is taken back', state['n'], [1, 2, 4]);
  three(true);
  _expect('it ends once', state['n'], [1, 2, 4]);
  _expect(
    'news of the server do not have the last one yet',
    expected.withChanges(state, 'n', [7]),
    [7, 4],
  );
  state['n'] = expected.withChanges(state, 'n', [8]);
  four(false);
  _expect('nor when that is taken back', state['n'], [8]);
  _expect('nothing is left', expected.withChanges(state, 'n', [9]), [9]);

  final five = expected.add(state, 'n', add(5));
  state['n'] = [0];
  final six = expected.add(state, 'n', add(6));
  five(false);
  _expect('what somebody else wrote stays', state['n'], [0, 6]);
  six(false);
  _expect('and is what the next one goes back to', state['n'], [0]);

  final b = expected.add(state, 'list.data', (text) => '${text}b');
  _expect('the data of a query', state['list'], {
    'status': 'success',
    'data': 'ab',
    'error': null,
  });
  b(false);
  _expect('and back', (state['list']! as Map)['data'], 'a');
  final early = expected.add(state, 'none.data', add(1));
  _expect('data that is not there', (state['none']! as Map)['data'], null);
  _expect(
    'gets the change when it comes',
    expected.withChanges(state, 'none', [0]),
    [0, 1],
  );
  early(true);

  // A row that shows a value of the component around, and goes with it.
  final row = ReactiveState(ctx, {'list\$': null});
  shared.join(row, {'list\$': shared.nameOf(state, 'n')});
  final all = expected.add(state, 'n', add(1));
  final none = expected.add(row, 'list\$', (_) => <Object?>[]);
  _expect('from another component', state['n'], <Object?>[]);
  shared.leave(row);
  all(true);
  none(false);
  _expect('after that has ended', state['n'], [0, 1]);
}

Future<void> _shared() async {
  final ctx = ReactiveContext(onError: _capture());
  final shared = SharedValues();
  final a = ReactiveState(ctx, {'open': false, 'n': 1});
  final b = ReactiveState(ctx, {'isOpen': false, 'n': 1});
  shared
    ..join(a, {'open': 'panel'})
    ..join(b, {'isOpen': 'panel'});

  final seen = <Object?>[];
  Effect(b, () => seen.add(b['isOpen'])).run();
  a['open'] = true;
  a['n'] = 2;
  await Future<void>.delayed(Duration.zero);
  _expect('the other state has it, under its own key', b['isOpen'], true);
  _expect('and what reads it ran once', seen, [false, true]);
  _expect('what is not shared stays', b['n'], 1);
  b['isOpen'] = 'half';
  _expect('it goes both ways', a['open'], 'half');
  a['open'] = double.nan;
  _expect('a value unlike itself ends', '${b['isOpen']}', 'NaN');
  a['open'] = 'half';

  final late = ReactiveState(ctx, {'x': false, 'y': false});
  shared.join(late, {'x': 'panel', 'y': 'panel'});
  _expect('one that comes later takes the value', late.toPlain(), {
    'x': 'half',
    'y': 'half',
  });
  late['x'] = 1;
  _expect('two keys of a state share one name', late['y'], 1);

  shared.leave(b);
  a['open'] = 2;
  _expect('one that left does not follow', b['isOpen'], 1);
  b['isOpen'] = 3;
  _expect('but what it is told still reaches the others', a['open'], 3);
  a['open'] = 4;
  shared.refresh(b);
  _expect('and it can ask', b['isOpen'], 4);

  shared
    ..leave(a)
    ..leave(late);
  _expect('nobody is left', shared.memberCount('panel'), 0);
  final next = ReactiveState(ctx, {'open': false});
  shared.join(next, {'open': 'panel'});
  _expect('the value is', next['open'], 4);

  final outer = ReactiveState(ctx, {'n': 1, 'open': 0});
  final inner = ReactiveState(ctx, {'text': ''});
  shared.join(outer, {'open': 'panel'});
  _expect('a name it has', shared.nameOf(outer, 'open'), 'panel');
  final own = shared.nameOf(outer, 'n');
  _expect('or one of its own, always the same', shared.nameOf(outer, 'n'), own);
  shared
    ..join(inner, {'text': 'text'})
    ..join(inner, {r'n$': own, r'open$': 'panel'});
  _expect('what it has', inner.toPlain(), {'text': '', r'n$': 1, r'open$': 4});
  inner[r'n$'] = 2;
  outer['open'] = 6;
  _expect('goes both ways', [outer['n'], inner[r'open$']], [2, 6]);
  shared.leave(inner);
  inner['text'] = 'late';
  inner[r'n$'] = 3;
  final reader = ReactiveState(ctx, {'text': ''});
  shared.join(reader, {'text': 'text'});
  _expect('also later', [outer['n'], reader['text']], [3, 'late']);
  shared.leave(outer);
  _expect('without any state its own name is gone', shared.has(own), false);
  _expect('those of the page are not', shared.has('panel'), true);
  outer['n'] = 7;
  _expect(
    'and comes back with the state',
    [
      shared.nameOf(outer, 'n'),
      (shared..join(inner, {r'n$': own})).memberCount(own),
      inner[r'n$'],
    ],
    [own, 2, 7],
  );

  shared.clear();
  next['open'] = 5;
  final fresh = ReactiveState(ctx, {'open': false});
  shared.join(fresh, {'open': 'panel'});
  _expect('until it is forgotten', fresh['open'], false);
}

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

Future<void> _state() async {
  final ctx = ReactiveContext(onError: _capture());
  final state = ReactiveState(ctx, {'count': 0, 'name': 'x'});

  _expect('initial value', state['count'], 0);
  _expect('initial containsKey', state.containsKey('name'), true);
  _expect('missing key is null', state['nope'], null);
  _expect('toPlain snapshot', state.toPlain(), {'count': 0, 'name': 'x'});

  state['count'] = 1;
  _expect('write updates the value', state['count'], 1);
  _expect('write without subscribers leaves no residue', ctx.hasPending, false);

  state['count'] = 1;
  _expect('same-value write is a no-op for pending', ctx.hasPending, false);

  state['fresh'] = null;
  _expect('adding a key works', state.containsKey('fresh'), true);

  state.remove('fresh');
  _expect('remove drops the key', state.containsKey('fresh'), false);

  state.clear();
  _expect('clear empties the state', state.isEmpty, true);

  // Writes through the Map interface notify the same way.
  final ctx2 = ReactiveContext(onError: _capture());
  final state2 = ReactiveState(ctx2, {'a': 1});
  var ran = 0;
  final effect = Effect(state2, () {
    state2['a'];
    ran++;
  }, label: 'reader');
  effect.run();
  state2.addAll({'a': 2, 'b': 3});
  await ctx2.tick();
  _expect('addAll notifies readers', ran, 2);
  _expect('snapshot is untracked', state2.toPlain(), {'a': 2, 'b': 3});

  ctx.dispose();
  ctx2.dispose();
}

// ---------------------------------------------------------------------------
// Effects
// ---------------------------------------------------------------------------

Future<void> _effects() async {
  final ctx = ReactiveContext(onError: _capture());
  final state = ReactiveState(ctx, {'a': 1, 'b': 1});

  var aRuns = 0;
  var bRuns = 0;
  final readsA = Effect(state, () {
    state['a'];
    aRuns++;
  }, label: 'a');
  final readsB = Effect(state, () {
    state['b'];
    bRuns++;
  }, label: 'b');

  readsA.run();
  readsB.run();
  _expect('hydration run counts', aRuns, 1);
  _expect('hydration run counts (b)', bRuns, 1);
  _expect('dependencies recorded', readsA.dependencies, {'a'});

  state['a'] = 2;
  await ctx.tick();
  _expect('dependent effect re-ran', aRuns, 2);
  _expect('unrelated effect did not run', bRuns, 1);

  state['b'] = 2;
  await ctx.tick();
  _expect('sibling effect re-ran', bRuns, 2);
  _expect('sibling write did not re-run the first', aRuns, 2);

  // Reading the same key twice subscribes once.
  state['a'] = 3;
  state['a'] = 4;
  await ctx.tick();
  _expect('deduplicated: two writes, one run', aRuns, 3);
  _expect('one subscription per key', state.subscriberCount('a'), 1);

  // A write to an unread key notifies nobody.
  state['c'] = 9;
  await ctx.tick();
  _expect('unread key wakes nothing', aRuns + bRuns, 5);
  _expect('subscribed keys', state.subscribedKeys, {'a', 'b'});

  readsA.dispose();
  readsB.dispose();
  ctx.dispose();
}

// ---------------------------------------------------------------------------
// Conditional dependencies
// ---------------------------------------------------------------------------

Future<void> _conditional() async {
  final ctx = ReactiveContext(onError: _capture());
  final state = ReactiveState(ctx, {'open': true, 'on': 'A', 'off': 'B'});

  var runs = 0;
  var shown = '';
  final effect = Effect(state, () {
    shown = (state['open'] == true ? state['on'] : state['off']) as String;
    runs++;
  }, label: 'conditional');
  effect.run();

  _expect('initial read', shown, 'A');
  _expect('subscribed to the branch it read', effect.dependencies, {
    'open',
    'on',
  });

  state['off'] = 'B2';
  await ctx.tick();
  _expect('unread branch write is ignored', runs, 1);
  _expect('obsolete dependency dropped', state.subscriberCount('off'), 0);

  state['open'] = false;
  await ctx.tick();
  _expect('branch switch re-ran', runs, 2);
  _expect('now reads the other branch', shown, 'B2');
  _expect('subscribes to the new branch', effect.dependencies, {'open', 'off'});

  state['on'] = 'A2';
  await ctx.tick();
  _expect('old branch is truly detached', runs, 2);

  state['off'] = 'B3';
  await ctx.tick();
  _expect('new branch still triggers', runs, 3);
  _expect('value follows', shown, 'B3');

  effect.dispose();
  ctx.dispose();
}

// ---------------------------------------------------------------------------
// Batching
// ---------------------------------------------------------------------------

Future<void> _batching() async {
  {
    // A condition subscribes after what it shows, but ends that first.
    final ctx = ReactiveContext(onError: _capture());
    final state = ReactiveState(ctx, {
      'user': {'name': 'a'},
    });
    final seen = <Object?>[];
    Effect? inner;
    final outer = Effect(state, () {
      final user = state['user'];
      if (user == null) {
        inner?.dispose();
      } else {
        inner ??= Effect(state, () => seen.add(state['user']))..run();
      }
    })..run();
    state['user'] = null;
    await ctx.tick();
    _expect('nothing inside sees the value go', seen, [
      {'name': 'a'},
    ]);
    outer.dispose();
  }
  final ctx = ReactiveContext(onError: _capture());
  final state = ReactiveState(ctx, {'x': 0, 'y': 0});

  var runs = 0;
  final effect = Effect(state, () {
    state['x'];
    state['y'];
    runs++;
  }, label: 'batched');
  effect.run();

  state['x'] = 1;
  state['y'] = 1;
  state['x'] = 2;
  _expect('nothing runs synchronously with the writes', runs, 1);
  _expect('work is queued', ctx.hasPending, true);
  _expect('queue deduplicates', ctx.pendingCount, 1);

  await ctx.tick();
  _expect('one flush, one run for the whole sequence', runs, 2);
  _expect('queue drained', ctx.hasPending, false);

  // flushNow drains synchronously (tests and only tests).
  state['x'] = 3;
  ctx.flushNow();
  _expect('flushNow runs effects immediately', runs, 3);

  // Effects writing state during a flush cascade within the same drain.
  var cascade = 0;
  final writer = Effect(state, () {
    if (state['x'] == 3) state['y'] = 99;
    cascade++;
  }, label: 'writer');
  final reader = Effect(state, () {
    state['y'];
    cascade++;
  }, label: 'reader');
  writer.run();
  reader.run();
  final before = cascade;
  state['x'] = 4;
  await ctx.tick();
  _expect('nested write cascades inside one flush', cascade > before, true);

  writer.dispose();
  reader.dispose();
  effect.dispose();
  ctx.dispose();
}

// ---------------------------------------------------------------------------
// Loop guard
// ---------------------------------------------------------------------------

Future<void> _loops() async {
  final errors = <Object>[];
  final ctx = ReactiveContext(
    maxFlushPasses: 5,
    onError: (error, stack, label) => errors.add(error),
  );
  final state = ReactiveState(ctx, {'n': 0});

  final spinner = Effect(state, () {
    state['n'] = (state['n'] as int) + 1;
  }, label: 'spinner');
  spinner.run(); // hydration run: 0 -> 1 (no subscribers yet)

  state['n'] = 99;
  await ctx.tick();

  _expect('a self-writing effect is stopped', errors.length, 1);
  if (errors.isNotEmpty) {
    _expect(
      'the failure is a loop exception',
      errors.first is ReactiveLoopException,
      true,
    );
    _expect(
      'the offending effect is named',
      (errors.first as ReactiveLoopException).pendingLabels.contains('spinner'),
      true,
    );
  }
  _expect('the queue is dropped, not stuck', ctx.hasPending, false);

  // The scheduler still works after a loop trip — with the runaway effect
  // disposed, so it cannot immediately trip the guard again.
  spinner.dispose();
  var after = 0;
  final calm = Effect(state, () {
    state['n'];
    after++;
  }, label: 'calm');
  calm.run(); // hydration run
  final base = after;
  state['n'] = 9999;
  await ctx.tick();
  _expect('scheduler recovers after a loop trip', after, base + 1);

  calm.dispose();
  ctx.dispose();
}

// ---------------------------------------------------------------------------
// Error isolation
// ---------------------------------------------------------------------------

Future<void> _errors() async {
  final seen = <(Object, String?)>[];
  final ctx = ReactiveContext(
    onError: (error, stack, label) => seen.add((error, label)),
  );
  final state = ReactiveState(ctx, {'a': 1, 'b': 1});

  var healthy = 0;
  final broken = Effect(state, () {
    state['a'];
    throw StateError('boom');
  }, label: 'broken');
  final fine = Effect(state, () {
    state['b'];
    healthy++;
  }, label: 'fine');

  broken.run();
  fine.run();
  _expect(
    'first-run failure is reported with its label',
    seen.single.$2,
    'broken',
  );
  _expect('the failure did not stop the batch', healthy, 1);

  // A failed first run subscribes to every key, so a later state change
  // (an RPC response adding the missing key, say) retries it.
  _expect(
    'first-run failure subscribes broadly for recovery',
    broken.dependencies.contains('a') && broken.dependencies.contains('b'),
    true,
  );

  state['a'] = 2;
  state['b'] = 2;
  await ctx.tick();
  _expect('failing effect retries on write', broken.failed, true);
  _expect('healthy effect still runs', healthy, 2);
  _expect('one failure reported per run', seen.length, 2);

  // The failing effect never prevents the healthy one in the same batch.
  state['a'] = 3;
  state['b'] = 3;
  await ctx.tick();
  _expect('both ran in the same flush', healthy, 3);
  _expect('error count matches failures', seen.length, 3);

  broken.dispose();
  fine.dispose();
  ctx.dispose();
}

// ---------------------------------------------------------------------------
// Disposal
// ---------------------------------------------------------------------------

Future<void> _disposal() async {
  final ctx = ReactiveContext(onError: _capture());
  final state = ReactiveState(ctx, {'a': 1});

  var runs = 0;
  final effect = Effect(state, () {
    state['a'];
    runs++;
  }, label: 'doomed');
  effect.run();

  effect.dispose();
  _expect('dispose unsubscribes', state.subscriberCount('a'), 0);
  _expect('dependencies cleared', effect.dependencies.isEmpty, true);

  state['a'] = 2;
  await ctx.tick();
  _expect('no run after disposal', runs, 1);

  // A queued effect that gets disposed before the flush never runs.
  final late = Effect(state, () {
    state['a'];
    runs++;
  }, label: 'late');
  late.run();
  state['a'] = 3;
  late.dispose();
  await ctx.tick();
  _expect('queued-but-disposed effect is skipped', runs, 2);

  effect.dispose();
  late.dispose();
  _expect('disposal is idempotent', effect.disposed, true);

  // Scheduling a disposed effect is a no-op.
  late.schedule();
  _expect('disposed effect cannot be scheduled', ctx.hasPending, false);

  ctx.dispose();
  state['a'] = 4;
  _expect('context dispose stops scheduling', ctx.hasPending, false);
}

// ---------------------------------------------------------------------------
// Scope overlay
// ---------------------------------------------------------------------------

Future<void> _scoped() async {
  final ctx = ReactiveContext(onError: _capture());
  final state = ReactiveState(ctx, {'count': 1, 'item': 'state-item'});

  final scoped = ScopedState({'item': 'local-item', 'i': 7}, state);

  _expect('locals shadow state', scoped['item'], 'local-item');
  _expect('state keys fall through', scoped['count'], 1);
  _expect(
    'containsKey sees both',
    scoped.containsKey('i') && scoped.containsKey('count'),
    true,
  );
  _expect('keys union', scoped.keys.toSet(), {'item', 'i', 'count'});

  scoped['count'] = 5;
  _expect('writes land in the base state', state['count'], 5);

  scoped['item'] = 'changed';
  _expect('locals are read-only; writes go to state', state['item'], 'changed');

  // An effect reading through the overlay subscribes to the base key.
  var runs = 0;
  final effect = Effect(state, () {
    scoped['count'];
    runs++;
  }, label: 'overlay-reader');
  effect.run();
  state['count'] = 6;
  await ctx.tick();
  _expect('overlay read tracks the base state', runs, 2);

  // Local reads are not subscriptions: the local never changes beneath us.
  _expect('locals create no subscriptions', state.subscribedKeys, {'count'});

  effect.dispose();
  ctx.dispose();
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

void _section(String name) {
  stdout.writeln('');
  stdout.writeln('== $name');
}

ReactiveErrorHandler _capture() => (error, stack, label) {};

void _expect(String name, Object? actual, Object? expected) {
  _checks++;
  final pass = _deepEquals(actual, expected);
  if (pass) {
    stdout.writeln('PASS $name');
  } else {
    _failures++;
    stdout.writeln('FAIL $name');
    stdout.writeln('  expected: $expected');
    stdout.writeln('  actual:   $actual');
  }
}

bool _deepEquals(Object? a, Object? b) {
  if (a is Set && b is Set) {
    if (a.length != b.length) return false;
    for (final value in a) {
      if (!b.contains(value)) return false;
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
  if (a is Map && b is Map) {
    if (a.length != b.length) return false;
    for (final key in a.keys) {
      if (!b.containsKey(key)) return false;
      if (!_deepEquals(a[key], b[key])) return false;
    }
    return true;
  }
  return a == b;
}
