/// Fine-grained reactive core for the lahg client runtime.
///
/// Three primitives, no DOM:
///
/// * [ReactiveState] — a tracked map of island state. Reads performed while
///   an [Effect] runs are recorded; writes notify exactly the effects that
///   read the key.
/// * [Effect] — a unit of work (a binding, a block) that re-runs when one
///   of the keys it read changes. Dependencies are re-collected on every
///   run, so conditional reads drop their obsolete subscriptions.
/// * [ReactiveContext] — the page-level scheduler: a microtask queue that
///   deduplicates effects, batches every write of one synchronous sequence
///   into a single flush, isolates errors, and refuses to loop forever.
///
/// ## Scheduling semantics
///
/// 1. A write to a tracked key enqueues the effects that read it. Effects
///    are a *set*: N writes to the same key before the flush run the effect
///    once.
/// 2. The queue drains in a microtask, so every `setState` of one
///    synchronous execution sequence (an event handler, a batch of RPC
///    writes) is batched into one flush — no DOM write happens
///    synchronously with the write itself.
/// 3. Effects that write state during a flush enqueue further passes within
///    the *same* drain; after [ReactiveContext.maxFlushPasses] passes the
///    remaining queue is dropped and a [ReactiveLoopException] is reported.
///    A broken page can never spin the event loop.
/// 4. One effect throwing is reported through the context's error handler
///    and never prevents the rest of the batch from running; scheduler
///    state is restored in `finally`.
/// 5. A disposed effect is skipped wherever it appears and its
///    subscriptions are removed immediately: disposed work never runs, and
///    a state write can never resurrect it.
///
/// State values are compared with `==` before notifying. Primitives behave
/// as expected; lists and maps compare by identity, so a reactive value is
/// *replaced*, not mutated in place (which matches how the server
/// serialises state anyway).
library;

import 'dart:async';
import 'dart:collection';

/// Reports a reactive failure. The scheduler never lets an error escape
/// into the flush loop — it lands here instead.
typedef ReactiveErrorHandler = void Function(
  Object error,
  StackTrace stack,
  String? label,
);

/// A reactive failure caused by effects dirtying each other without ever
/// settling. The queue is dropped when this is raised.
class ReactiveLoopException implements Exception {
  ReactiveLoopException(this.message, this.pendingLabels);

  final String message;
  final List<String> pendingLabels;

  @override
  String toString() => 'ReactiveLoopException: $message';
}

// ---------------------------------------------------------------------------
// Scheduler
// ---------------------------------------------------------------------------

/// The page-level reactive scheduler: dirty queue, microtask flush, loop
/// guard, error isolation.
///
/// One context serves every island on the page — batching spans islands,
/// while *subscriptions* stay per-state, so an island's write only ever
/// reaches its own effects.
class ReactiveContext {
  ReactiveContext({ReactiveErrorHandler? onError, this.maxFlushPasses = 100})
    : _onError = onError ?? _defaultOnError;

  /// How many cascading passes one flush may run before the queue is
  /// dropped as a loop.
  final int maxFlushPasses;
  final ReactiveErrorHandler _onError;

  /// Effects waiting to run.
  final Set<Effect> _pending = <Effect>{};

  bool _scheduled = false;
  bool _flushing = false;
  bool _disposed = false;

  /// The effect whose body is currently running (its reads are collected).
  Effect? _collector;
  Set<String>? _reads;

  /// Total effect runs — observability for tests and diagnostics.
  int runs = 0;

  /// Whether work is queued but not yet flushed.
  bool get hasPending => _pending.isNotEmpty;

  /// Number of queued effects.
  int get pendingCount => _pending.length;

  /// Enqueues [effect] — at most once per flush cycle. Writes that happen
  /// *during* a flush join the running drain instead of scheduling another
  /// microtask.
  void schedule(Effect effect) {
    if (_disposed || effect.disposed) return;
    _pending.add(effect);
    if (_scheduled || _flushing) return;
    _scheduled = true;
    scheduleMicrotask(_flush);
  }

  /// What is to run now, the oldest first: a condition is older than what it
  /// shows, and ends that before it would read state that is gone.
  List<Effect> _takePending() {
    final batch = List<Effect>.of(_pending)
      ..sort((a, b) => a._number.compareTo(b._number));
    _pending.clear();
    return batch;
  }

  void _flush() {
    _scheduled = false;
    if (_disposed) return;
    _flushing = true;
    try {
      var pass = 0;
      while (_pending.isNotEmpty && !_disposed) {
        if (++pass > maxFlushPasses) {
          final labels = <String>[
            for (final effect in _pending) effect.label ?? '<effect>',
          ];
          _onError(
            ReactiveLoopException(
              'reactive updates did not settle after $maxFlushPasses passes',
              labels,
            ),
            StackTrace.current,
            'scheduler',
          );
          _pending.clear();
          break;
        }
        final batch = _takePending();
        for (final effect in batch) {
          if (effect.disposed || _disposed) continue;
          effect.run();
        }
      }
    } finally {
      _flushing = false;
    }
  }

  /// Drains the queue synchronously. The runtime relies on the microtask
  /// flush; tests (and only tests) use this to observe effects without
  /// awaiting.
  void flushNow() {
    if (_flushing) return;
    _flushing = true;
    try {
      var pass = 0;
      while (_pending.isNotEmpty) {
        if (++pass > maxFlushPasses) {
          final labels = <String>[
            for (final effect in _pending) effect.label ?? '<effect>',
          ];
          _onError(
            ReactiveLoopException(
              'reactive updates did not settle after $maxFlushPasses passes',
              labels,
            ),
            StackTrace.current,
            'scheduler',
          );
          _pending.clear();
          break;
        }
        final batch = _takePending();
        for (final effect in batch) {
          if (effect.disposed) continue;
          effect.run();
        }
      }
    } finally {
      _flushing = false;
    }
  }

  /// Lets a scheduled microtask flush run — `await context.tick()`.
  Future<void> tick() => Future<void>.delayed(Duration.zero);

  /// Records a read while an effect body runs.
  void _collect(String key) {
    final reads = _reads;
    if (reads != null) reads.add(key);
  }

  /// Reports [error] through the context's handler.
  void report(Object error, StackTrace stack, String? label) =>
      _onError(error, stack, label);

  /// Drops the queue and rejects future scheduling.
  void dispose() {
    _disposed = true;
    _pending.clear();
    _collector = null;
    _reads = null;
  }

  static void _defaultOnError(Object error, StackTrace stack, String? label) {
    // ignore: avoid_print
    print('lahg reactive error${label == null ? '' : ' [$label]'}: $error');
  }
}

// ---------------------------------------------------------------------------
// State
// ---------------------------------------------------------------------------

/// Island state with read tracking and targeted write notification.
///
/// Reads ([operator []], [containsKey]) subscribe the running effect to the
/// key; writes ([operator []=], [write]) wake exactly the subscribed
/// effects. Iterating the map does *not* subscribe — only explicit reads of
/// individual keys do.
class ReactiveState extends MapBase<String, Object?> {
  ReactiveState(this.context, [Map<String, Object?>? initial])
    : _data = <String, Object?>{...?initial};

  /// The scheduler this state writes through.
  final ReactiveContext context;

  final Map<String, Object?> _data;
  final Map<String, Set<Effect>> _subs = <String, Set<Effect>>{};

  @override
  Object? operator [](Object? key) {
    if (key is String) context._collect(key);
    return _data[key];
  }

  /// The value of [key], which the running effect does not follow then.
  Object? peek(String key) => _data[key];

  @override
  bool containsKey(Object? key) {
    if (key is String) context._collect(key);
    return _data.containsKey(key);
  }

  @override
  void operator []=(Object? key, Object? value) {
    if (key is! String) return;
    write(key, value);
  }

  /// Writes [value] under [key] and wakes the effects that read it.
  ///
  /// A write that does not change the value (`==`) wakes nothing — the DOM
  /// is already correct. Adding a key that did not exist counts as a change
  /// even when the value is `null`.
  ///
  /// What others share under [key] changes for them as well; see
  /// [SharedValues].
  void write(String key, Object? value) {
    if (!_store(key, value)) return;
    if (_shared case (:final values, :final names)?) {
      if (names[key] case final name?) values._changed(name, value);
    }
  }

  /// What this state shares: the values, and their names by its own keys.
  ({SharedValues values, Map<String, String> names})? _shared;

  /// Writes [value] here only, and says whether that changed something.
  bool _store(String key, Object? value) {
    final had = _data.containsKey(key);
    final changed = had ? _data[key] != value : true;
    if (!changed) return false;
    _data[key] = value;
    for (final effect in _subs[key] ?? const <Effect>{}) {
      context.schedule(effect);
    }
    return true;
  }

  /// A plain, untracked snapshot — what gets JSON-encoded into
  /// `data-lahg-state` and the hydration payload.
  Map<String, Object?> toPlain() => Map<String, Object?>.of(_data);

  @override
  Object? remove(Object? key) {
    if (key is! String) return _data.remove(key);
    final had = _data.containsKey(key);
    final value = _data.remove(key);
    if (had) {
      final subs = _subs[key];
      if (subs != null) {
        for (final effect in subs) {
          context.schedule(effect);
        }
      }
    }
    return value;
  }

  @override
  void clear() {
    final keys = _data.keys.toList();
    _data.clear();
    for (final key in keys) {
      final subs = _subs[key];
      if (subs != null) {
        for (final effect in subs) {
          context.schedule(effect);
        }
      }
    }
  }

  @override
  Iterable<String> get keys => _data.keys;

  void _subscribe(String key, Effect effect) {
    (_subs[key] ??= <Effect>{}).add(effect);
  }

  void _unsubscribe(String key, Effect effect) {
    _subs[key]?.remove(effect);
  }

  /// Number of live subscriptions for [key] — test observability.
  int subscriberCount(String key) => _subs[key]?.length ?? 0;

  /// Every key with at least one subscriber — test observability.
  Set<String> get subscribedKeys => <String>{
    for (final entry in _subs.entries)
      if (entry.value.isNotEmpty) entry.key,
  };
}

// ---------------------------------------------------------------------------
// Values that several states share
// ---------------------------------------------------------------------------

/// Values that several states have in common, each under a name: what
/// `cycle.state(first, { share: 'name' })` declares.
///
/// Every state keeps the value under a key of its own, so what reads it does
/// not have to know. A write to one of them is a write to all.
class SharedValues {
  /// [onChange] is told what a state writes.
  SharedValues({this.onChange});

  final void Function(String name, Object? value)? onChange;

  final Map<String, Object?> _values = {};
  final Map<String, Set<({ReactiveState state, String key})>> _members = {};

  /// How many names [nameOf] has made up.
  int _own = 0;

  /// The name under which [state] shares its [key]: the one it has, or a new
  /// one that no other state knows.
  String nameOf(ReactiveState state, String key) {
    final name = state._shared?.names[key] ?? '#${++_own}';
    join(state, {key: name});
    return name;
  }

  /// How many keys of states follow the value [name].
  int memberCount(String name) => _members[name]?.length ?? 0;

  /// Whether there is a value [name].
  bool has(String name) => _values.containsKey(name);

  /// Gives all states the [value] for [name], without telling [onChange].
  void put(String name, Object? value) {
    _values[name] = value;
    for (final member in _members[name] ?? const {}) {
      member.state._store(member.key, value);
    }
  }

  /// Lets [state] share its [keys], from a key to the name it is shared by.
  ///
  /// The first state brings the value along. Those that come later take the
  /// one there is, also when no other state follows it any more. What [state]
  /// shares already it goes on to share.
  void join(ReactiveState state, Map<String, String> keys) {
    if (keys.isEmpty) return;
    final before = state._shared;
    state._shared = (
      values: this,
      names: before == null ? keys : {...before.names, ...keys},
    );
    keys.forEach((key, name) {
      (_members[name] ??= {}).add((state: state, key: key));
      if (!_values.containsKey(name)) _values[name] = state._data[key];
    });
    refresh(state);
  }

  /// Ends that [state] follows the others. What is still written to it, such
  /// as the answer to a call that was on its way, reaches them.
  void leave(ReactiveState state) {
    final shared = state._shared;
    if (shared == null || !identical(shared.values, this)) return;
    shared.names.forEach((key, name) {
      final members = _members[name];
      members?.remove((state: state, key: key));
      // Nobody else can ask for it.
      if (name.startsWith('#') && (members?.isEmpty ?? true)) {
        _members.remove(name);
        _values.remove(name);
      }
    });
  }

  /// Gives [state] the values as they are now, also after it has left.
  void refresh(ReactiveState state) {
    final shared = state._shared;
    if (shared == null || !identical(shared.values, this)) return;
    shared.names.forEach((key, name) {
      if (_values.containsKey(name)) state._store(key, _values[name]);
    });
  }

  /// Forgets all values and who shares them.
  void clear() {
    for (final members in _members.values) {
      for (final member in members) {
        member.state._shared = null;
      }
    }
    _members.clear();
    _values.clear();
  }

  void _changed(String name, Object? value) {
    if (!has(name)) return; // cleared since
    put(name, value);
    onChange?.call(name, value);
  }
}

// ---------------------------------------------------------------------------
// Values that are shown before the server has answered
// ---------------------------------------------------------------------------

/// What a change that is expected makes of a value.
typedef ExpectedChange = Object? Function(Object? before);

/// Shows what values are going to be, on top of what they are.
///
/// Of a value with changes on their way it remembers what it is without them:
/// a change that does not happen is taken back, and the others stay.
class ExpectedValues {
  ExpectedValues(this._shared);

  final SharedValues _shared;
  final Map<String, _Expected> _all = {};

  /// Shows [change] for what [state] has under [key]: for the `data` of a query
  /// when that is written behind it, as in `tasks.data`. Returns the end of the
  /// wait, to be called with whether the change has happened.
  void Function(bool hasHappened) add(
    ReactiveState state,
    String key,
    ExpectedChange change,
  ) {
    final name = _shared.nameOf(state, key.split('.').first);
    final now = _read(state, key);
    var expected = _all[name];
    if (expected == null || !identical(expected.shown, now)) {
      // Whatever else has changed it has made the changes before its own.
      expected = _all[name] = _Expected(now);
    }
    expected.changes.add(change);
    _show(expected, state, key);
    return (hasHappened) {
      if (!expected!.changes.remove(change)) return;
      if (hasHappened) expected.value = _changed(change, expected.value);
      _shared.refresh(state);
      if (identical(_all[name], expected) &&
          identical(expected.shown, _read(state, key))) {
        _show(expected, state, key);
        if (expected.changes.isEmpty) _all.remove(name);
      }
    };
  }

  /// What to show for [value], which the server gave for [key] of [state].
  Object? withChanges(ReactiveState state, String key, Object? value) {
    final expected = _all.isEmpty ? null : _all[_shared.nameOf(state, key)];
    if (expected == null) return value;
    expected.value = value;
    return expected.show();
  }

  static Object? _read(ReactiveState state, String key) =>
      switch (key.split('.')) {
        [final query, _] => switch (state.peek(query)) {
          {'data': final data} => data,
          _ => null,
        },
        _ => state.peek(key),
      };

  static void _show(_Expected expected, ReactiveState state, String key) {
    final value = expected.show();
    if (key.split('.') case [final query, _]) {
      final now = state.peek(query);
      state[query] = {
        if (now is Map)
          for (final MapEntry(:key, :value) in now.entries) '$key': value,
        'data': value,
      };
    } else {
      state[key] = value;
    }
  }

  static Object? _changed(ExpectedChange change, Object? value) {
    try {
      return change(value);
    } catch (_) {
      return value; // nothing there yet that could change
    }
  }
}

class _Expected {
  _Expected(this.value) : shown = value;

  /// The value without the [changes] on their way.
  Object? value;
  Object? shown;
  final List<ExpectedChange> changes = [];

  Object? show() => shown = changes.fold(
    value,
    (value, change) => ExpectedValues._changed(change, value),
  );
}

// ---------------------------------------------------------------------------
// Effects
// ---------------------------------------------------------------------------

/// One unit of reactive work: reads state while running, re-runs when a
/// read key changes, drops dependencies it no longer reads.
///
/// Effects are owned by whatever creates them (an island instance, a block)
/// and must be [dispose]d with it. Disposal is idempotent.
class Effect {
  Effect(this.state, this._body, {this.label});

  /// The state this effect reads (and the scheduler it schedules through).
  final ReactiveState state;

  final void Function() _body;

  /// Free-form name for diagnostics (`island-1:bind#3`).
  final String? label;

  final Set<String> _deps = <String>{};

  static int _count = 0;
  final int _number = _count++;

  bool _disposed = false;
  bool _running = false;
  bool _failed = false;

  /// Whether [dispose] has run.
  bool get disposed => _disposed;

  /// Whether the body is currently executing.
  bool get running => _running;

  /// How many times the body has run (first hydration run included).
  int runs = 0;

  /// Whether the most recent run threw (cleared by the next success).
  /// Useful for diagnostics: a binding whose last evaluation failed.
  bool get failed => _failed;

  /// The keys this effect is currently subscribed to.
  Set<String> get dependencies => Set<String>.unmodifiable(_deps);

  /// Runs the body with read collection active, then reconciles
  /// subscriptions: keys read last time but not this time are dropped
  /// (conditional dependencies), new keys are added.
  void run() {
    if (_disposed) return;
    final context = state.context;
    final previousEffect = context._collector;
    final previousReads = context._reads;
    final seen = <String>{};
    context._collector = this;
    context._reads = seen;
    _running = true;
    context.runs++;
    var failed = false;
    try {
      _body();
    } catch (error, stack) {
      failed = true;
      _failed = true;
      context.report(error, stack, label);
    } finally {
      _running = false;
      context._collector = previousEffect;
      context._reads = previousReads;
    }
    if (_disposed) return;

    if (failed) {
      // Keep the last known-good dependencies so the effect can still be
      // woken by them; a first-run failure subscribes to every key, because
      // the failing read itself may be the key that appears later (a state
      // key an RPC response is about to add).
      final fallback = _deps.isNotEmpty
          ? Set<String>.of(_deps)
          : state.keys.toSet();
      for (final key in fallback) {
        if (!_deps.contains(key)) state._subscribe(key, this);
      }
      _deps
        ..clear()
        ..addAll(fallback);
      return;
    }

    _failed = false;
    for (final key in _deps) {
      if (!seen.contains(key)) state._unsubscribe(key, this);
    }
    for (final key in seen) {
      if (!_deps.contains(key)) state._subscribe(key, this);
    }
    _deps
      ..clear()
      ..addAll(seen);
  }

  /// Schedules this effect on the next flush.
  void schedule() => state.context.schedule(this);

  /// Unsubscribes everything and guarantees the effect never runs again.
  /// Idempotent.
  void dispose() {
    if (_disposed) return;
    _disposed = true;
    for (final key in _deps) {
      state._unsubscribe(key, this);
    }
    _deps.clear();
    state.context._pending.remove(this);
  }
}

// ---------------------------------------------------------------------------
// Scope overlay
// ---------------------------------------------------------------------------

/// Block-local names layered over island state for one evaluated
/// expression: an each-item's `item`/`index` shadow state keys, everything
/// else falls through to [base] — where reads are tracked and writes land.
///
/// The evaluator only ever touches top-level keys through `containsKey` and
/// `[]`, so the overlay is transparent to `evaluateIsland`.
class ScopedState extends MapBase<String, Object?> {
  ScopedState(this.locals, this.base);

  /// Block-local bindings (`item`, `index`), constant for one node's life.
  final Map<String, Object?> locals;

  /// The island state underneath.
  final ReactiveState base;

  @override
  Object? operator [](Object? key) {
    if (key is String && locals.containsKey(key)) return locals[key];
    return base[key];
  }

  @override
  bool containsKey(Object? key) {
    if (key is String && locals.containsKey(key)) return true;
    return base.containsKey(key);
  }

  @override
  void operator []=(Object? key, Object? value) {
    // Locals are read-only; updates always target island state.
    base[key] = value;
  }

  @override
  Object? remove(Object? key) => base.remove(key);

  @override
  void clear() => base.clear();

  @override
  Iterable<String> get keys => <String>{...locals.keys, ...base.keys};
}
