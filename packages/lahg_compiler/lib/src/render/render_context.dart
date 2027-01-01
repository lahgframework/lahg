/// Per-render state for one `renderModule` / `renderJsx` call.
///
/// A [RenderContext] lives exactly as long as one render: it carries the
/// globals injected for that render, the CSS registry the render writes to,
/// the `createContext` provider stack, the hook state of every component
/// instance and the islands (stateful components) the render produced.
///
/// Keeping this out of [LahgRuntime] is what makes concurrent or repeated
/// renders independent of each other: two requests never share hook state,
/// ids or provider values.
library;

import 'dart:convert';

import 'package:lahg_dom/lahg_dom.dart';

import '../css/css_rules.dart';
import '../jsx/ast.dart' show CallExpression, Expression;
import '../jsx/interpreter.dart'
    show Evaluator, FunctionClosure, LahgException, Scope;
import '../jsx/origin.dart' show BindingResolver, FixedOrigin, Origin;
import '../shared/source_location.dart' show SourceSpan;

/// A context object created by `createContext(defaultValue)` inside JSX.
///
/// Identity is what matters: the same `Context` handed to
/// `<X.Provider value={...}>` and `useContext(X)` refers to the same tree.
class Context {
  Context(this.defaultValue);

  /// Process-wide identity, unique for the lifetime of the process.
  static int _sequence = 0;

  final int id = _sequence++;
  final Object? defaultValue;
}

/// One `useState` slot of one component instance.
class StateCell {
  StateCell({required this.slot, required this.initial}) : value = initial;

  /// Hook slot the state was declared in (`h0`, `h1`, ...). Replaced by the
  /// destructured binding name (`count`) when the declaration names it.
  final String slot;

  /// Name the island payload uses: the destructured variable name when known,
  /// otherwise [slot].
  String? name;

  final Object? initial;
  Object? value;

  /// With `useReducer`, what turns the state and an action into the next
  /// state.
  FunctionClosure? reducer;

  /// Whether this holds the outcome of `cycle.query()`.
  bool isQuery = false;

  /// Whether this was made by `cycle.state()`, which gives an object: what
  /// this holds is its `value`.
  bool isCycle = false;

  /// The name under which components share this, or `null`.
  String? share;

  /// Whether the browser keeps this for the other pages of the site.
  bool isKept = false;

  /// With `cycle.action()`, what it calls; this holds how that went.
  ActionBinding? action;

  /// Whether this holds a `status`, with `data` and `error`.
  bool get hasStatus => isQuery || action != null;

  /// The key used in `data-lahg-state` and every derived binding.
  String get key => name ?? slot;
}

/// State that the components of a page share: what `share` of `cycle.state()`
/// names.
class SharedState {
  SharedState(this.value);

  /// The first value, from the component that was rendered first.
  final Object? value;

  /// Where in the source it is declared.
  final Set<SourceSpan?> places = {};

  /// Whether [value] stands in the source as it is, and does not depend on the
  /// data of the page.
  bool isWritten = false;

  /// Whether the browser keeps it for the other pages of the site.
  bool isKept = false;
}

/// A state cell created by `UICycle.state()` — exposes `.value` and `.set()`.
///
/// Unlike the `[value, setter]` tuple returned by `useState`, a [CycleState]
/// is a single object: read with `.value`, write with `.set(newValue)`.
/// The cell knows its key so the island payload serialises it correctly.
class CycleState {
  CycleState(this.key, this.value, {this.invoke});

  /// Island state key (`count`, `items`, ...).
  final String key;

  /// Current value. Setting it directly updates the cell.
  Object? value;

  /// Invokes a JSX callback — supplied by `UICycle` (which gets it from the
  /// interpreter) so `count.update((prev) => prev + 1)` works with a
  /// `FunctionClosure`, not just a Dart function.
  final Object? Function(Object? fn, List<Object?> args)? invoke;

  /// Updates the value — what event handlers call to mutate state.
  void set(Object? newValue) {
    value = newValue;
  }

  /// Functional update: `state.update((prev) => prev + 1)`.
  void update(Object? fn) {
    value = applyUpdate(fn, value);
  }

  /// Invokes [fn] with [prev] through the invoker (or as a plain Dart
  /// function when no invoker is wired).
  Object? applyUpdate(Object? fn, Object? prev) {
    final inv = invoke;
    if (inv != null) return inv(fn, [prev]);
    if (fn is Object? Function(Object?)) return fn(prev);
    return prev;
  }
}

/// `cycle` was used in a way that is wrong whatever data a page has, so
/// `lahg analyze` can tell without any.
class CycleUseException extends LahgException {
  CycleUseException(super.message, {super.span, super.file});
}

/// What a `cycle.action()` calls, and what happens with the answer.
class ActionBinding {
  ActionBinding(
    this.name, {
    this.data,
    this.reload = const [],
    this.reset = const [],
    this.open,
    this.expect = const {},
  });

  /// The server function, such as `tasks.add`.
  final String name;

  /// State that receives the answer as well, or `null`.
  final StateCell? data;

  /// Queries that are asked again after a success, such as `tasks.list`.
  final List<String> reload;

  /// The names of the state that goes back to its first value after a
  /// success, as the code around the action calls it.
  final List<String> reset;

  /// The page that is opened after a success, such as `/tasks/:id`, or `null`.
  /// The answer has the values for its places.
  final String? open;

  /// For the names of state and queries, functions that give what the value
  /// will be after a success, from what it is and the input of the call.
  final Map<String, FunctionClosure> expect;

  /// [expect] as the browser runs it, for each island that runs the action.
  final Map<Island, Map<String, String>> expected = Map.identity();

  /// Finds the state a name in [reset] or [expect] stands for. That can be declared after
  /// the action, so it is asked for when an event handler is written.
  StateCell? Function(String name)? cellNamed;
}

/// The result of `UICycle.action()`. During a render nothing was run yet, so
/// this one is always idle; the browser runs it and keeps its state.
class CycleAction {
  const CycleAction(this.name);

  final String name;

  String get status => 'idle';
}

/// `cycle.navigator`: opens other pages from an event handler.
///
/// The browser does that, so during a render there is nothing to call. The
/// methods are the same functions for every component, which is how a handler
/// that got one as a prop, or under another name, is understood.
class CycleNavigator {
  const CycleNavigator();

  static const Map<String, Object? Function(List<Object?> args)> _methods = {
    'to': _to,
    'replace': _replace,
    'back': _back,
    'setQuery': _setQuery,
  };

  /// The method [name], such as `to`.
  static Object? Function(List<Object?> args) method(String name) =>
      _methods[name] ??
      (throw CycleUseException(
        'cycle.navigator has no "$name": it has to, replace, back '
        'and setQuery',
      ));

  /// The name of the method that [value] is, or `null`.
  static String? nameOf(Object? value) {
    if (value is! Function) return null;
    for (final MapEntry(:key, value: method) in _methods.entries) {
      if (method == value) return key;
    }
    return null;
  }

  static Object? _to(List<Object?> args) => _early('to');
  static Object? _replace(List<Object?> args) => _early('replace');
  static Object? _back(List<Object?> args) => _early('back');
  static Object? _setQuery(List<Object?> args) => _early('setQuery');

  static Never _early(String name) => throw CycleUseException(
    'cycle.navigator.$name() is for event handlers, such as onClick={() => '
    'cycle.navigator.$name(${switch (name) {
      'back' => '',
      'setQuery' => "{ filter: 'done' }",
      _ => "'/tasks'",
    }})}',
  );
}

/// An element of the page, as `cycle.element()` gives it: the one that has it
/// as its `ref`.
///
/// During a render there is no element yet. What can be done with one, and
/// read of it, is known in handlers only; see [elementMethods] and
/// [elementValues].
class CycleElement {
  const CycleElement(this.id);

  /// What `data-lahg-ref` of the element says, unique in a render.
  final String id;

  /// The method [name], such as `focus`.
  ///
  /// Throws a [CycleUseException] for a value and for what does not exist.
  static Object? Function(List<Object?> args) method(String name) {
    if (name == findMethod || elementMethods.containsKey(name)) {
      return (_) => throw CycleUseException(
        '$name() of an element is for event handlers, such as onClick={() => '
        'menu.$name(${name == findMethod ? "'[role=menuitem]'" : elementMethods[name]!.example})}',
      );
    }
    throw CycleUseException(
      elementValues.containsKey(name)
          ? '"$name" of an element is only known in the browser: read it in '
                'an event handler'
          : 'an element has no "$name": it has $findMethod, '
                '${elementMethods.keys.join(', ')} and the values '
                '${elementValues.keys.join(', ')}',
    );
  }
}

/// `cycle.window`: what the window of the browser is like, which is followed
/// like state, and what a handler can do with it. See [windowValues] and
/// [windowMethods].
class CycleWindow {
  CycleWindow(this._frame);

  final InstanceFrame _frame;

  /// The values the component uses, each a piece of its state.
  final Map<String, StateCell> cells = {};

  /// The state that has the value [name], such as `width`.
  StateCell cell(String name) => cells[name] ??= () {
    if (_frame.isDone) {
      throw CycleUseException(
        'cycle.window.$name is read where it cannot be followed any more: '
        'take it out in the body of the component, as in '
        'const { $name } = cycle.window',
      );
    }
    final cell = StateCell(
      slot: 'window_$name',
      initial: windowValues[name]!.first,
    );
    _frame.cells.add(cell);
    return cell;
  }();

  /// The value or method [name].
  Object? member(String name) {
    if (windowValues.containsKey(name)) return cell(name).value;
    final method = windowMethods[name];
    if (method == null) {
      throw CycleUseException(
        'cycle.window has no "$name": it has '
        '${[...windowValues.keys, ...windowMethods.keys].join(', ')}',
      );
    }
    return (List<Object?> _) => throw CycleUseException(
      'cycle.window.$name() is for event handlers, such as onClick={() => '
      '${name == windowQuestion ? '{ if (cycle.window.$name(${method.example})) … }' : 'cycle.window.$name(${method.example})'}}',
    );
  }
}

/// Something that a component does on its own while it is on the page:
/// `cycle.on`, `cycle.after` or `cycle.every`.
class CycleReaction {
  CycleReaction(
    this.method, {
    this.event = '',
    this.keys = const [],
    this.inside = const [],
    this.outside = const [],
  });

  /// `on`, `after` or `every`.
  final String method;

  /// With `on`, what is heard, and only with one of [keys], [inside] one of
  /// these elements or [outside] all of these.
  final String event;
  final List<String> keys;
  final List<String> inside;
  final List<String> outside;

  /// The call in the source, and the scope it is in.
  late final CallExpression call;
  late final Scope scope;
}

/// The lifecycle object every component function receives as `cycle`.
///
/// Replaces React-style hooks with an explicit, order-independent API:
///
/// ```jsx
/// function Counter() {
///   const count = cycle.state(0);
///
///   cycle.effect(() => {
///     document.title = `Count: ${count.value}`;
///   }, [count.value]);
///
///   return <button onClick={() => count.set(count.value + 1)}>
///     {count.value}
///   </button>;
/// }
/// ```
///
/// Key differences from hooks:
///
/// * **Order-independent** — `cycle.state()` may be called inside conditionals;
///   each call creates a new cell (unlike `useState`, which requires a fixed
///   order). For islands that need stable keys across renders, call state
///   declarations at the top level of the component.
/// * **Explicit setters** — `state.set(v)` and `state.update(fn)` instead of
///   the `[value, setter]` destructuring dance.
/// * **Cleanup built in** — `cycle.cleanup(fn)` registers teardown that runs
///   before the next effect or when the component unmounts.
/// * **Async queries** — `cycle.query(fn, deps)` returns `{status, data, error}`
///   with busy/success/error lifecycle managed for you.
class UICycle {
  UICycle(this._frame, this._rc, {this.invoke});

  final InstanceFrame _frame;
  final RenderContext _rc;

  /// Invokes a JSX callback (a `FunctionClosure` or a Dart function) with
  /// [args]. Supplied by the interpreter, which owns `callTarget`; without
  /// it a `FunctionClosure` callback cannot be run from here (to avoid a
  /// circular import with the interpreter).
  final Object? Function(Object? fn, List<Object?> args)? invoke;

  Object? _call(Object? fn, List<Object?> args) {
    if (fn == null) return null;
    final inv = invoke;
    if (inv != null) return inv(fn, args);
    if (fn is Object? Function()) return fn();
    return null;
  }

  // -------------------------------------------------------------------------
  // State
  // -------------------------------------------------------------------------

  /// Declares a new state cell with [initial] value.
  ///
  /// The cell's key is derived from the assignment:
  /// `const count = cycle.state(0)` → key `"count"`.
  /// When the key cannot be determined (e.g. inside an expression), a
  /// deterministic slot key (`h0`, `h1`, ...) is used instead.
  ///
  /// With the name [share], all components of the page that use it have the
  /// same value, which starts as what the first of them says. With [keep], the
  /// other pages of the site have it as well.
  CycleState state(
    Object? initial, {
    String? key,
    String? share,
    bool keep = false,
  }) {
    final slot = _frame.nextSlot();
    if (share != null) {
      if (_rc.shared[share] case final known?) {
        initial = known.value;
      } else if (!_rc.isTemplate) {
        _rc.shared[share] = SharedState(initial);
      }
    }
    final cell = StateCell(slot: slot, initial: initial)
      ..isCycle = true
      ..share = share
      ..isKept = keep && share != null;
    if (key != null) cell.name = key;
    _frame.cells.add(cell);
    _frame.lastCell = cell;

    final state = CycleState(key ?? slot, initial, invoke: invoke);
    // Keep the StateCell in sync so island serialisation sees updates.
    cell.value = initial;

    // Wrap set/update to write through to the StateCell.
    return _SyncedCycleState(state, cell);
  }

  /// [state] with the [options] an application wrote.
  CycleState stateWith(Object? initial, Object? options) {
    if (options == null) return state(initial);
    if (options is! Map) {
      throw CycleUseException(
        'cycle.state() takes an object as its options, such as '
        "{ share: 'panel' }",
      );
    }
    for (final key in options.keys) {
      if (!const {'keep', 'key', 'share'}.contains(key)) {
        throw CycleUseException(
          'cycle.state() has no option "$key": it takes share and keep',
        );
      }
    }
    final share = options['share'];
    final isMissing = _isIncomplete(share, _actionName);
    if (!isMissing &&
        options.containsKey('share') &&
        (share is! String || !_actionName.hasMatch(share))) {
      throw CycleUseException(
        'cycle.state(): share takes a name of letters, digits, ".", "_" and '
        "\"-\", such as { share: 'panel' }",
      );
    }
    final keep = options['keep'];
    if (keep is! bool && options.containsKey('keep') && !_rc.isExample) {
      throw CycleUseException(
        'cycle.state(): keep is true or false, such as '
        "{ share: 'draft', keep: true }",
      );
    }
    if (keep == true && !options.containsKey('share')) {
      throw CycleUseException(
        'cycle.state(): keep needs share, the name the value is kept under, '
        "such as { share: 'draft', keep: true }",
      );
    }
    return state(
      initial,
      key: options['key'] as String?,
      share: isMissing ? null : share as String?,
      keep: keep == true,
    );
  }

  // -------------------------------------------------------------------------
  // Effects
  // -------------------------------------------------------------------------

  /// Registers [fn] to run after the component renders.
  ///
  /// When [deps] is provided, the effect only re-runs when a dependency
  /// changes (compared by `==`). Without [deps], it runs on every render.
  ///
  /// Return a function from [fn] to register cleanup:
  /// ```jsx
  /// cycle.effect(() => {
  ///   const id = setInterval(tick, 1000);
  ///   return () => clearInterval(id);  // cleanup
  /// }, []);
  /// ```
  void effect(Object? fn, [List<Object?>? deps]) {
    final slot = _frame.nextSlot();
    final existing = _frame.slots[slot];

    if (existing != null && existing.deps != null && deps != null) {
      if (_depsEqual(existing.deps!, deps)) return; // deps unchanged
    }

    // Run cleanup from previous effect before registering new one.
    final prevCleanup = existing?.cleanup;
    if (prevCleanup != null) {
      try {
        _call(prevCleanup, const <Object?>[]);
      } catch (_) {
        // Cleanup errors are non-fatal.
      }
    }

    _frame.slots[slot] = HookSlot(deps, null);
    if (fn != null) _rc.addEffect(fn, _frameScope);
  }

  /// Registers [fn] to run before the next effect or when the component
  /// unmounts. Unlike [effect], cleanup functions run exactly once.
  void cleanup(Object? fn) {
    if (fn == null) return;
    final slot = _frame.nextSlot();
    final existing = _frame.slots[slot];
    if (existing != null) {
      // Chain: new cleanup runs before old one.
      final oldCleanup = existing.cleanup;
      _frame.slots[slot] = HookSlot(
        existing.deps,
        existing.value,
        cleanup: oldCleanup == null
            ? fn
            : () {
                _call(fn, const <Object?>[]);
                _call(oldCleanup, const <Object?>[]);
              },
      );
    } else {
      _frame.slots[slot] = HookSlot(null, null, cleanup: fn);
    }
  }

  // -------------------------------------------------------------------------
  // Memoization
  // -------------------------------------------------------------------------

  /// Computes [fn] and caches the result until a dependency in [deps] changes.
  ///
  /// ```jsx
  /// const fullName = cycle.memo(
  ///   () => `${first} ${last}`,
  ///   [first, last]
  /// );
  /// ```
  Object? memo(Object? fn, [List<Object?>? deps]) {
    final slot = _frame.nextSlot();
    final existing = _frame.slots[slot];

    if (existing != null && existing.deps != null && deps != null) {
      if (_depsEqual(existing.deps!, deps)) return existing.value;
    }

    final value = _call(fn, const <Object?>[]);
    _frame.slots[slot] = HookSlot(deps, value, cleanup: existing?.cleanup);
    return value;
  }

  // -------------------------------------------------------------------------
  // Refs
  // -------------------------------------------------------------------------

  /// A mutable container that persists across renders without triggering
  /// re-renders when changed.
  ///
  /// ```jsx
  /// const inputRef = cycle.ref(null);
  /// // later: inputRef.current.focus();
  /// ```
  CycleRef ref(Object? initial) {
    final slot = _frame.nextSlot();
    final existing = _frame.slots[slot];
    if (existing != null && existing.value is CycleRef) {
      return existing.value as CycleRef;
    }
    final r = CycleRef(initial);
    _frame.slots[slot] = HookSlot(null, r, cleanup: existing?.cleanup);
    return r;
  }

  // -------------------------------------------------------------------------
  // Async queries (busy / success / error)
  // -------------------------------------------------------------------------

  /// Runs [query] asynchronously and returns a [CycleQuery] with
  /// `status`, `data` and `error` — the busy/success/error lifecycle from
  /// the architecture diagram, managed for you.
  ///
  /// ```jsx
  /// function TodoList() {
  ///   const todos = cycle.query(
  ///     () => fetch('/api/todos').then(r => r.json()),
  ///     []  // run once on mount
  ///   );
  ///
  ///   return <div>{todos.isBusy ? <Spinner/>
  ///     : todos.isError ? <p>{todos.error}</p>
  ///     : <ul>{todos.data.map(t => <li>{t.title}</li>)}</ul>}</div>;
  /// }
  /// ```
  ///
  /// On the server, [query] runs synchronously if it returns a non-Future
  /// value; Future results render as `status: 'busy'` and resolve on the
  /// client (the island runtime picks up the resolved value).
  ///
  /// In place of a function it takes the name of a server function, and in
  /// place of its [deps] the input: `cycle.query('tasks.list', { page: 1 })`.
  CycleQuery query(Object? fn, [Object? deps]) {
    if (fn is String) return _queryByName(fn, deps);
    if (deps is! List<Object?>?) deps = null;
    final slot = _frame.nextSlot();
    final existing = _frame.slots[slot];

    if (existing != null && existing.deps != null && deps != null) {
      if (_depsEqual(existing.deps!, deps) && existing.value is CycleQuery) {
        return existing.value as CycleQuery;
      }
    }

    CycleQuery result;
    try {
      final value = _call(fn, const <Object?>[]);
      if (value is Future) {
        // Server render: mark busy, resolve on client.
        result = CycleQuery.busy();
        // Attach continuation for client-side resolution.
        value
            .then((resolved) {
              result._resolve(resolved);
            })
            .catchError((error) {
              result._reject(error);
            });
      } else {
        result = CycleQuery.success(value);
      }
    } on LahgException catch (error) {
      result = CycleQuery.failure(error.message);
    } catch (error) {
      // Goes into the page as state: what a Dart function threw may tell
      // about the server.
      result = CycleQuery.failure('the query failed');
      _rc.warn('a query failed: $error');
    }

    // Create a StateCell so the query result is part of island state and
    // the browser can update it via data-lahg-query resolution.
    final cell = StateCell(slot: slot, initial: _queryToState(result));
    cell
      ..name = 'query_$slot'
      ..isQuery = true;
    _frame.cells.add(cell);
    _frame.lastCell = cell;

    // Link the most recent pending service query (recorded by
    // CycleServiceStub.call inside the fn) to this cell's state key so the
    // browser runtime updates the variable the component actually reads.
    if (result.isBusy && _frame.pendingQueries.isNotEmpty) {
      final pending = _frame.pendingQueries.last;
      if (pending.slot == 'pending') {
        pending.stateKey = cell.name!;
      }
    }

    _frame.slots[slot] = HookSlot(deps, result, cleanup: existing?.cleanup);
    return result;
  }

  CycleQuery _queryByName(String name, Object? input) {
    if (_isIncomplete(name, _actionName)) name = 'example';
    if (!_actionName.hasMatch(name)) {
      throw CycleUseException(
        'cycle.query() takes a function or the name of a server function '
        "first, such as cycle.query('tasks.list')",
      );
    }
    if (input is! Map?) {
      throw CycleUseException(
        "cycle.query('$name', …) takes an object as its input, "
        'such as { page: 1 }',
      );
    }
    final String source;
    try {
      source = jsonEncode(input ?? const <String, Object?>{});
    } on JsonUnsupportedObjectError {
      throw CycleUseException(
        "the input of cycle.query('$name', …) cannot be sent: it takes texts, "
        'numbers, booleans, lists and objects',
      );
    }
    final slot = _frame.nextSlot();
    final result = CycleQuery.busy();
    final cell = StateCell(slot: slot, initial: _queryToState(result))
      ..name = 'query_$slot'
      ..isQuery = true;
    _frame.cells.add(cell);
    _frame.lastCell = cell;
    final dot = name.lastIndexOf('.');
    final isSplit = dot > 0 && dot < name.length - 1;
    _frame.pendingQueries.add(
      PendingQuery(
        service: isSplit ? name.substring(0, dot) : '',
        method: isSplit ? name.substring(dot + 1) : name,
        argsSource: source,
        islandId: '', // filled in when the island opens
        stateKey: cell.name!,
        slot: slot,
      ),
    );
    return result;
  }

  /// Serializes a [CycleQuery] into island state so the browser can read
  /// and update it.
  static Map<String, Object?> _queryToState(CycleQuery query) =>
      <String, Object?>{
        'status': query.status,
        'data': _jsonSafe(query.data),
        'error': query.failure,
      };

  // -------------------------------------------------------------------------
  // Actions (idle / busy / success / error)
  // -------------------------------------------------------------------------

  /// Declares a call of the server function [name] that an event starts, with
  /// `status`, `data` and `error` like [query].
  ///
  /// ```jsx
  /// const add = cycle.action('tasks.add');
  ///
  /// <button disabled={add.isBusy} onClick={() => add.run({ title: 'Tea' })}>
  /// ```
  ///
  /// [options] say what happens after a success, in this order: `data` is
  /// state that receives the answer too, as a setter of `useState` or what
  /// `cycle.state()` returned; `reset` names state that goes back to its first
  /// value; `reload` names queries that are asked again, wherever on the page
  /// they are; and `open` is the address of a page to go on with, whose places,
  /// as in `/tasks/:id`, are filled in from the answer.
  CycleAction action(Object? name, [Object? options]) {
    if (_isIncomplete(name, _actionName)) name = 'example';
    if (name is! String || !_actionName.hasMatch(name)) {
      throw CycleUseException(
        'cycle.action() takes the name of a server function first, '
        "such as cycle.action('tasks.add')",
      );
    }
    final cell = StateCell(
      slot: _frame.nextSlot(),
      initial: const <String, Object?>{
        'status': 'idle',
        'data': null,
        'error': null,
      },
    )..action = _actionBinding(name, options);
    _frame.cells.add(cell);
    _frame.lastCell = cell;
    return CycleAction(name);
  }

  /// As the server wants it for a function.
  static final RegExp _actionName = RegExp(r'^[A-Za-z0-9][A-Za-z0-9._-]*$');

  static final RegExp _stateName = RegExp(r'^[A-Za-z_$][A-Za-z0-9_$]*$');

  /// Whether a page that is tried without its data lacks (the start of)
  /// [name], as in `cycle.action(`${group}.add`)`.
  bool _isIncomplete(Object? name, RegExp allowed) =>
      _rc.isExample &&
      (name == null ||
          name is String &&
              !allowed.hasMatch(name) &&
              allowed.hasMatch('x$name'));

  ActionBinding _actionBinding(String name, Object? options) {
    if (options == null) return ActionBinding(name);
    if (options is! Map) {
      throw CycleUseException(
        "cycle.action('$name', …) takes an object as its options, "
        'such as { data: setTasks }',
      );
    }
    for (final key in options.keys) {
      if (!const {'data', 'expect', 'open', 'reload', 'reset'}.contains(key)) {
        throw CycleUseException(
          "cycle.action('$name', …) has no option \"$key\": it takes data, "
          'reset, reload, open and expect',
        );
      }
    }
    List<String> names(String option, String example, RegExp allowed) {
      final value = options[option];
      final all = [
        if (value != null)
          for (final one in value is List ? value : [value])
            if (!_isIncomplete(one, allowed)) one,
      ];
      if (all.every((one) => one is String && allowed.hasMatch(one))) {
        return all.cast<String>();
      }
      throw CycleUseException(
        "cycle.action('$name', …): $option takes names, such as "
        "{ $option: ['$example'] }",
      );
    }

    final open = options['open'];
    if (open != null && open is! String) {
      throw CycleUseException(
        "cycle.action('$name', …): open takes an address, such as "
        "{ open: '/tasks/:id' }",
      );
    }
    final expect = options['expect'];
    if (expect != null &&
        !(expect is Map &&
            expect.values.every((change) => change is FunctionClosure))) {
      throw CycleUseException(
        "cycle.action('$name', …): expect has a function for the name of a "
        'state or query, such as '
        '{ expect: { tasks: (tasks, input) => [...tasks, input] } }',
      );
    }
    final target = options['data'];
    final cell = switch (target) {
      null => null,
      _SyncedCycleState(_cell: final cell) => cell,
      _ => RenderContext.cellSetBy(target),
    };
    if (target != null && (cell == null || !_frame.cells.contains(cell))) {
      throw CycleUseException(
        "cycle.action('$name', …): data is the setter of a useState, or a "
        'cycle.state, of the same component',
      );
    }
    return ActionBinding(
      name,
      data: cell,
      reload: names('reload', 'tasks.list', _actionName),
      reset: names('reset', 'title', _stateName),
      open: open == '' ? null : open as String?,
      expect: {
        if (expect is Map)
          for (final MapEntry(:key, :value) in expect.entries)
            '$key': value as FunctionClosure,
      },
    );
  }

  // -------------------------------------------------------------------------
  // Navigation
  // -------------------------------------------------------------------------

  /// Opens other pages of the site from an event handler:
  ///
  /// ```jsx
  /// <button onClick={() => cycle.navigator.to('/tasks/:id', { id: task.id })}>
  /// ```
  CycleNavigator get navigator {
    _frame.needsBrowser = true;
    return const CycleNavigator();
  }

  // -------------------------------------------------------------------------
  // The page in the browser
  // -------------------------------------------------------------------------

  /// An element of the page, for handlers to work with:
  ///
  /// ```jsx
  /// const field = cycle.element();
  /// return <>
  ///   <input ref={field} />
  ///   <button onClick={() => field.focus()}>Write</button>
  /// </>;
  /// ```
  CycleElement element() {
    _frame.needsBrowser = true;
    return CycleElement(_rc.nextElementId());
  }

  /// The window of the browser.
  late final CycleWindow window = () {
    _frame.needsBrowser = true;
    return CycleWindow(_frame);
  }();

  /// Calls [handler] whenever [event] happens anywhere on the page, as long as
  /// the component is there:
  ///
  /// ```jsx
  /// cycle.on('keydown', () => isOpen.set(false), { key: 'Escape' });
  /// cycle.on('click', () => isOpen.set(false), { outside: menu });
  /// ```
  void on(Object? event, Object? handler, [Object? options]) {
    _checkPlace('on');
    if (event is! String || !domEvents.containsKey(event)) {
      final meant = event is String
          ? eventNamed(event) ??
                (event.length > 2 ? eventNamed(event.substring(2)) : null)
          : null;
      throw CycleUseException(
        'cycle.on() knows no event "$event"'
        '${meant == null ? ': the first argument is a name such as \'keydown\'' : ', but "$meant"'}',
      );
    }
    if (viewEvents.contains(event)) {
      throw CycleUseException(
        'cycle.on(): $event is about one element: give that one '
        '${event == 'enterview' ? 'onEnterView' : 'onLeaveView'}',
      );
    }
    final given = _optionsOf('on', options, const {
      'key',
      'inside',
      'outside',
      'when',
    });
    final keys = [
      for (final key in _listOf(given['key']))
        key is String
            ? key
            : throw CycleUseException(
                'cycle.on() takes a key as a text, such as '
                "{ key: 'Escape' } or { key: ['ArrowUp', 'ArrowDown'] }",
              ),
    ];
    for (final key in keys) {
      try {
        KeyCombo.parse(key);
      } on FormatException catch (error) {
        throw CycleUseException('cycle.on(): ${error.message}');
      }
    }
    if (keys.isNotEmpty && !event.startsWith('key')) {
      throw CycleUseException(
        'cycle.on(): only keydown and keyup have a key, not $event',
      );
    }
    List<String> elements(String name) => [
      for (final element in _listOf(given[name]))
        element is CycleElement
            ? element.id
            : throw CycleUseException(
                'cycle.on() takes elements for $name, as cycle.element() '
                'gives them, or a list of them',
              ),
    ];
    final inside = elements('inside');
    final outside = elements('outside');
    if (inside.length + outside.length > 0 &&
        domEvents[event] == DomReach.window) {
      throw CycleUseException(
        'cycle.on(): $event happens to the window, not inside or outside of '
        'an element',
      );
    }
    _react(
      handler,
      CycleReaction(
        'on',
        event: event,
        keys: keys,
        inside: inside,
        outside: outside,
      ),
    );
  }

  /// Calls [handler] once, [milliseconds] after the component is on the page
  /// or, with `{ when }`, after that became true or another value:
  ///
  /// ```jsx
  /// cycle.after(5000, () => note.set(null), { when: note.value });
  /// ```
  void after(Object? milliseconds, Object? handler, [Object? options]) =>
      _time('after', milliseconds, handler, options);

  /// Calls [handler] every [milliseconds] as long as the component is on the
  /// page and, with `{ when }`, as long as that is true:
  ///
  /// ```jsx
  /// cycle.every(1000, () => seconds.value++, { when: isRunning.value });
  /// ```
  void every(Object? milliseconds, Object? handler, [Object? options]) =>
      _time('every', milliseconds, handler, options);

  void _time(
    String method,
    Object? milliseconds,
    Object? handler,
    Object? options,
  ) {
    _checkPlace(method);
    final least = method == 'every' ? 10 : 0;
    if (milliseconds is! num || !(milliseconds >= least)) {
      // Without data, it may be the page's.
      if (milliseconds != null || !_rc.isExample) {
        throw CycleUseException(
          'cycle.$method() takes a number of milliseconds first'
          '${least > 0 ? ', at least $least' : ''}, not "$milliseconds"',
        );
      }
    }
    _optionsOf(method, options, const {'when'});
    _react(handler, CycleReaction(method));
  }

  void _checkPlace(String method) {
    if (!_frame.isDone) return;
    throw CycleUseException(
      'cycle.$method() belongs in the body of the component, before it '
      'returns its markup',
    );
  }

  Map<Object?, Object?> _optionsOf(
    String method,
    Object? options,
    Set<String> known,
  ) {
    if (options == null) return const {};
    if (options is! Map) {
      throw CycleUseException(
        'cycle.$method() takes an object as its options, such as '
        '{ when: isOpen.value }',
      );
    }
    for (final key in options.keys) {
      if (known.contains(key)) continue;
      throw CycleUseException(
        'cycle.$method() has no option "$key": it takes ${known.join(', ')}',
      );
    }
    return options;
  }

  static List<Object?> _listOf(Object? value) => switch (value) {
    null => const [],
    final List<Object?> list => list,
    final one => [one],
  };

  /// Without a [handler], as with a prop that was not given, nothing happens.
  void _react(Object? handler, CycleReaction reaction) {
    if (handler == null) return;
    if (handler is! FunctionClosure) {
      throw CycleUseException(
        'cycle.${reaction.method}() takes a function second, such as () => '
        'isOpen.set(false)',
      );
    }
    _frame
      ..needsBrowser = true
      ..reactions.add(reaction)
      ..lastReaction = reaction;
  }

  // -------------------------------------------------------------------------
  // IDs
  // -------------------------------------------------------------------------

  /// Deterministic, render-unique ID (`:r1:`, `:r2:`, ...).
  String id() => _frame.nextId();

  // -------------------------------------------------------------------------
  // Service stubs
  // -------------------------------------------------------------------------

  /// Returns a stub proxy for the named service.
  ///
  /// In the browser, this creates a [ServiceStub] that POSTs to
  /// `/_lahg/rpc/<name>.<method>` and returns the response state.
  /// On the server (SSR), it can call the service directly via
  /// the registered [ServiceRegistry].
  ///
  /// ```jsx
  /// function Todos(props, cycle) {
  ///   const stub = cycle.service('todos');
  ///   const result = cycle.query(() => stub.list({}), []);
  ///   // ...
  /// }
  /// ```
  CycleServiceStub service(String name) {
    return CycleServiceStub(name, rc: _rc);
  }

  // -------------------------------------------------------------------------
  // Internals
  // -------------------------------------------------------------------------

  /// Scope for effects — set by the interpreter when entering the component.
  /// Typed as `Object?` to avoid a circular import with the interpreter.
  Object? _frameScope;

  void setFrameScope(Object? scope) => _frameScope = scope;

  bool _depsEqual(List<Object?> previous, List<Object?> next) {
    if (previous.length != next.length) return false;
    for (var i = 0; i < previous.length; i++) {
      if (previous[i] != next[i]) return false;
    }
    return true;
  }
}

/// A service stub returned by `cycle.service(name)`.
///
/// On the server, calling a method returns a `Future` that resolves to
/// `null` — the browser runtime will handle the actual call client-side
/// via the browser-side [ServiceStub]. This means `cycle.query()` sees a
/// Future, marks itself busy, and renders a loading state until the
/// browser resolves it.
class CycleServiceStub {
  CycleServiceStub(this._name, {RenderContext? rc}) : _rc = rc;

  final String _name;
  final RenderContext? _rc;

  /// The service name.
  String get name => _name;

  /// Calls [method] on the service with [args].
  ///
  /// Returns a [Future] that resolves to `null` on the server. The browser
  /// runtime intercepts this and routes it to the browser-side ServiceStub,
  /// which makes the actual RPC call and updates island state.
  Future<Map<String, Object?>?> call(
    String method, [
    Map<String, Object?> args = const <String, Object?>{},
  ]) {
    // Record this as a pending query SYNCHRONOUSLY in the current frame
    // so the island emits data-lahg-query when it opens.
    final rc = _rc;
    if (rc != null) {
      final frame = rc.currentFrame;
      if (frame != null) {
        final argsJson = args.isEmpty ? '{}' : jsonEncode(args);
        frame.pendingQueries.add(
          PendingQuery(
            service: _name,
            method: method,
            argsSource: argsJson,
            islandId: '', // filled in when island opens
            stateKey: 'query_${_name}_$method',
            slot: 'pending',
          ),
        );
      }
    }
    // Return a Future resolving to null — cycle.query() sees it, marks
    // busy, and renders a loading state until the browser resolves it.
    return Future<Map<String, Object?>?>.value(null);
  }
}

/// A query the browser must resolve client-side via ServiceStub.
///
/// Recorded during server render when `cycle.query(() => stub.call(...))`
/// runs and gets a Future from [CycleServiceStub.call]. Serialized as
/// `data-lahg-query` on the island root so the browser runtime knows
/// what to fetch and which state key to update.
class PendingQuery {
  PendingQuery({
    required this.service,
    required this.method,
    required this.argsSource,
    required this.islandId,
    required this.stateKey,
    required this.slot,
  });

  /// Service name (`'todos'`), empty when the function has a name without dot.
  final String service;

  /// Method name (`'list'`).
  final String method;

  /// Args as a source expression, evaluated against island state in the
  /// browser (same as `data-lahg-rpc` args). When its value changes, the
  /// browser asks again.
  String argsSource;

  /// Island id this query belongs to.
  final String islandId;

  /// State key to write the resolved value into.
  String stateKey;

  /// Hook slot index (`h0`, `h1`, ...) for ordering.
  final String slot;

  /// JSON-ready map for `data-lahg-query`.
  Map<String, Object?> toJson() => <String, Object?>{
    'service': service,
    'method': method,
    'args': argsSource,
    'key': stateKey,
    'slot': slot,
  };
}

/// A mutable reference container created by `UICycle.ref()`.
class CycleRef {
  CycleRef(this.current);

  /// The referenced value. Mutating it does not trigger re-renders.
  Object? current;
}

/// The result of `UICycle.query()` — carries the busy/success/error lifecycle.
///
/// * `status` — `'idle'`, `'busy'`, `'success'` or `'error'`
/// * `data` — the resolved value (when `status == 'success'`)
/// * `error` — the thrown error (when `status == 'error'`)
class CycleQuery {
  CycleQuery._(this.status, this.data, this.error);

  /// Initial state before any query has run.
  CycleQuery.idle() : this._('idle', null, null);

  /// Query is in flight.
  CycleQuery.busy() : this._('busy', null, null);

  /// Query completed successfully.
  CycleQuery.success(Object? data) : this._('success', data, null);

  /// Query failed.
  CycleQuery.failure(Object? error) : this._('error', null, error);

  /// Current lifecycle state.
  String status;

  /// Resolved value, or `null` when not successful.
  Object? data;

  /// Error object, or `null` when not failed.
  Object? error;

  /// [error] in the form a page has it, on the server like in the browser:
  /// `{code, message, status, fields}`, or `null`.
  Map<String, Object?>? get failure => error == null
      ? null
      : <String, Object?>{
          'code': 'query_failed',
          'message': '$error',
          'status': 500,
          'fields': const <String, Object?>{},
        };

  bool get isIdle => status == 'idle';
  bool get isBusy => status == 'busy';
  bool get isSuccess => status == 'success';
  bool get isError => status == 'error';

  /// Resolves a busy query with [value] (called by the runtime when a
  /// Future completes).
  void _resolve(Object? value) {
    status = 'success';
    data = value;
    error = null;
  }

  /// Rejects a busy query with [err].
  void _reject(Object? err) {
    status = 'error';
    data = null;
    error = err;
  }
}

/// Wraps a [CycleState] so writes go through to the backing [StateCell]
/// (which the island payload serialises).
class _SyncedCycleState implements CycleState {
  _SyncedCycleState(this._inner, this._cell);

  final CycleState _inner;
  final StateCell _cell;

  @override
  String get key => _cell.key;

  @override
  Object? Function(Object? fn, List<Object?> args)? get invoke => _inner.invoke;

  @override
  Object? get value => _cell.value;

  @override
  set value(Object? v) {
    _cell.value = v;
    _inner.value = v;
  }

  @override
  void set(Object? newValue) {
    _cell.value = newValue;
    _inner.value = newValue;
  }

  @override
  void update(Object? fn) {
    final next = _inner.applyUpdate(fn, _cell.value);
    _cell.value = next;
    _inner.value = next;
  }

  @override
  Object? applyUpdate(Object? fn, Object? prev) => _inner.applyUpdate(fn, prev);
}

/// `useMemo` / `useRef` / `cycle.memo()` storage of one component instance.
class HookSlot {
  HookSlot(this.deps, this.value, {this.cleanup});

  final List<Object?>? deps;
  final Object? value;

  /// Cleanup function registered by `cycle.cleanup()` or returned from
  /// `cycle.effect()`. Runs before the next effect or on unmount. Typed as
  /// `Object?` so a JSX `FunctionClosure` can be stored; the interpreter's
  /// `UICycle` invokes it through `callTarget`.
  final Object? cleanup;
}

/// The identity of one component invocation during one render.
///
/// Keys are deterministic (`App#1/Counter#1`): the same render tree always
/// produces the same keys, which is what keeps `useId` stable and island
/// payloads reproducible.
class InstanceFrame {
  InstanceFrame(this.key);

  final String key;

  /// Shared hook counter — hooks must be called in the same order on every
  /// render of an instance (the same rule React enforces).
  int hookIndex = 0;

  /// `useState` cells, in declaration order.
  final List<StateCell> cells = [];

  /// Setter closures paired with the cell they mutate, so a handler like
  /// `() => setCount(count + 1)` can be recognised during rendering.
  final List<(Object, StateCell)> setters = [];

  /// `useMemo` / `useRef` / `cycle.memo()` storage, keyed by hook slot.
  final Map<String, HookSlot> slots = {};

  /// Child instance counters per component name, for deterministic keys.
  final Map<String, int> childCounts = {};

  /// Conditions that decide what the component returns, and the scope they are
  /// read in.
  final List<(Expression, Scope)> decisions = [];

  /// The first value of each state, and the scope it is read in.
  final List<(StateCell, Expression, Scope)> firstValues = [];

  /// Calls of `useEffect` and `cycle.effect`, and the scope they are in.
  final List<(Expression, Scope)> effectCalls = [];

  /// The input of each `cycle.query('tasks.list', {…})`, and its hook slot.
  final List<(Expression, Scope, String)> queryInputs = [];

  /// The `share` of each `cycle.state(first, {…})`.
  final List<(Expression, Scope)> shareNames = [];

  /// Whether the component asked for something of `cycle` that only the
  /// browser has, such as `cycle.navigator`, while it ran.
  bool needsBrowser = false;

  /// Each `cycle.on`, `cycle.after` and `cycle.every`.
  final List<CycleReaction> reactions = [];

  /// The most recent of [reactions].
  CycleReaction? lastReaction;

  /// Whether the component returned. What it gave is rendered after that.
  bool isDone = false;

  /// The `open` of each `cycle.action('tasks.add', {…})`.
  final List<(Expression, Scope)> openings = [];

  /// How many contexts were read, by hooks of its own too.
  int contextReads = 0;

  /// The most recent `useState` call — used to pair a
  /// `const [value, set] = useState(...)` declaration with its cell.
  StateCell? lastCell;
  Object? lastSetter;

  /// Effects queued by `useEffect` / `cycle.effect()`, run after render.
  /// Each entry is `(function, scope)` where scope is the component's
  /// lexical `Scope` (typed as `Object?` to avoid a circular import).
  final List<(Object? Function(), Object?)> _effects = [];

  /// Pending service queries registered during component body execution
  /// (via `cycle.service().call()`), transferred to the island on open.
  final List<PendingQuery> pendingQueries = [];

  /// Queues [fn] to run after the component renders. [scope] is the
  /// component's lexical scope, needed to evaluate the effect closure.
  void addEffect(Object? Function() fn, Object? scope) {
    _effects.add((fn, scope));
  }

  /// Effects queued during this render, in registration order.
  Iterable<(Object? Function(), Object?)> get effects => _effects;

  /// Next hook slot of this instance.
  String nextSlot() => 'h${hookIndex++}';

  /// Deterministic, render-unique id for this instance (`:r1:`, `:r2:`, ...).
  String nextId() => ':r${hookIndex}:';
}

/// A stateful component subtree inside one render.
///
/// The island owns the state that gets serialised into `data-lahg-state` and
/// is the scope every derived binding (`data-lahg-bind`, `data-lahg-update`)
/// resolves against.
class Island {
  Island(
    this.id,
    this.frame, {
    required this.decorateRoot,
    this.isExample = false,
    this.around,
  });

  /// DOM id of the island (`island-1`, ...), unique within the render.
  final String id;

  /// Component instance whose `useState` calls created this island.
  final InstanceFrame frame;

  /// Whether the first host element rendered must carry the island marker
  /// (the component returned a single element). When `false` the output is
  /// wrapped instead, because a fragment has no element to decorate.
  final bool decorateRoot;

  /// Whether the island lies in a template for the browser to copy. The page
  /// does not show it, and each copy starts from the marker it carries.
  final bool isExample;

  /// The island that this one lies in, or `null`.
  final Island? around;

  /// What this one uses of the island [around] it: under which name here,
  /// under which there, and the state it is when it is no item of a list.
  ///
  /// The browser has both the same at any time, and what this island changes
  /// changes there.
  final Map<String, ({String source, StateCell? cell})> links = {};

  /// The state whose first value depends on what is around, with the source
  /// of that value, for copies that the browser makes of this island.
  final Map<String, String> firstSources = {};

  /// Whether what is rendered leaves for the browser before all of the island
  /// is there. Then the page has [links] at its end, see `HydrationPayload`.
  bool isSentInParts = false;

  /// Stands in the marker for the attributes that are known only once all of
  /// the island is rendered.
  late final String linksMark = around == null || isSentInParts
      ? ''
      : '\u0000$id\u0000';

  /// Set once the marker has been written, so nested components never claim
  /// the root of an island that already has one.
  bool rootConsumed = false;

  /// Pending service queries for this island, transferred from the frame
  /// when the island opens. Serialized as `data-lahg-query`.
  final List<PendingQuery> pendingQueries = [];

  /// What components of this island do on their own, until there is an element
  /// to write it on.
  final List<CycleReaction> reactions = [];

  /// The values of the window in the state, with their keys.
  Map<String, String> get windowKeys => {
    for (final cell in frame.cells)
      if (cell.slot.startsWith('window_')) cell.key: cell.slot.substring(7),
  };

  int _blockSeq = 0;

  /// Deterministic id for a structural block (if/each) inside this island.
  String nextBlockId() => '${id}-b${_blockSeq++}';

  /// Declarative bindings derived from the event handlers of this island's
  /// elements, recorded for the hydration payload. Merged in render order:
  /// events union their state keys, while updates and rpcs keep the first
  /// expression per key, so the payload is deterministic.
  ///
  /// * `events` — event name → state keys it updates (`data-lahg-on`)
  /// * `updates` — state key → expression source (`data-lahg-update`)
  /// * `rpcs` — event name → `{service, method, args}` (`data-lahg-rpc`)
  Map<String, List<String>> events = <String, List<String>>{};
  Map<String, String> updates = <String, String>{};
  Map<String, Map<String, String>> rpcs = <String, Map<String, String>>{};

  /// Names under which the browser knows this island's state.
  ///
  /// Settled once the component's body ran, which is before the island opens.
  late final Set<String> stateKeys = RenderContext.stateKeys(this);

  /// Current state as a JSON-ready map (island id → state).
  Map<String, Object?> get state => <String, Object?>{
    for (final cell in frame.cells) cell.key: _jsonSafe(cell.value),
  };

  /// The keys of the state that is shared, with the names it is shared by.
  Map<String, String> get shares => {
    for (final cell in frame.cells) cell.key: ?cell.share,
  };

  /// The names of the shared state that the browser keeps.
  Set<String> get keeps => {
    for (final cell in frame.cells)
      if (cell.isKept) cell.share!,
  };

  /// State keys whose value could not be represented in JSON with its type
  /// intact (deeply) — the hydration payload reports these as diagnostics
  /// instead of silently shipping a different type to the browser.
  Set<String> get degradedStateKeys => <String>{
    for (final cell in frame.cells)
      if (_degradesToJson(cell.value)) cell.key,
  };
}

/// Whether [value] changes type when made JSON-safe: a function or opaque
/// object becomes a string, and so does anything nested inside one.
bool _degradesToJson(Object? value) {
  if (value == null || value is num || value is bool || value is String) {
    return false;
  }
  if (value is List) return value.any(_degradesToJson);
  if (value is Map) return value.values.any(_degradesToJson);
  return true;
}

/// A value as JSON can represent it — anything else degrades to its string
/// form instead of failing the whole render.
Object? _jsonSafe(Object? value) {
  if (value == null || value is num || value is bool || value is String) {
    return value;
  }
  if (value is List) return value.map(_jsonSafe).toList();
  if (value is Map) {
    return <String, Object?>{
      for (final entry in value.entries) '${entry.key}': _jsonSafe(entry.value),
    };
  }
  return '$value';
}

/// Everything one render needs: globals, CSS, contexts, hooks, islands.
class RenderContext {
  RenderContext({Map<Object?, Object?> globals = const {}, CssRegistry? css})
    : globals = Map<Object?, Object?>.unmodifiable(globals),
      css = css ?? CssRegistry();

  /// Values injected for this render (`renderModule(globals: ...)`) — the
  /// bridge between Dart-side state and JSX, resolved before rendering.
  final Map<Object?, Object?> globals;

  /// CSS registry this render writes to. Legacy string APIs pass the
  /// runtime's shared registry; [RenderResult]-producing APIs pass a fresh
  /// one so a request never sees another request's rules.
  final CssRegistry css;

  /// Non-fatal problems found while rendering (unserialisable handlers and
  /// the like), surfaced by the `RenderResult` APIs.
  final List<String> warnings = [];

  /// Whether what is being rendered lies in an element whose content is raw
  /// text, where markup would show up as such.
  bool inRawText = false;

  /// Whether what is being rendered is an example for the browser to copy,
  /// not something the page shows.
  bool isExample = false;

  /// How many more missing lists get an item while a page is tried without
  /// data (see `LahgRuntime.tryPage`); `null` in every other render.
  int? samples;

  /// Whether what is being rendered is one of the templates of a page.
  bool get isTemplate => isExample && samples == null;

  /// The state that components share, by its name.
  final Map<String, SharedState> shared = {};

  /// What the server said about the addresses that were checked: a list has
  /// the same one in every row.
  final Map<String, String?> checkedAddresses = {};

  /// The wrong uses of `cycle` that were met while a page was tried.
  final List<CycleUseException> misuses = [];

  /// The calls of methods that do not exist, which were met then.
  final List<LahgException> missing = [];

  BindingResolver? _resolver;

  /// Follows expressions back to the state of [island]; `null` outside one.
  BindingResolver? resolver(Evaluator evaluator) {
    final current = island;
    if (current == null) return null;
    final known = _resolver;
    if (known != null && identical(known.island, current)) return known;
    return _resolver = BindingResolver(evaluator, this, current);
  }

  /// The names of [extraBindingKeys] with the row that declares each, and the
  /// island the list is part of.
  Map<String, ({Scope row, Island island})> items = const {};

  /// The function of the language that returned last, with the names inside of
  /// it.
  (FunctionClosure, Scope)? lastCall;

  /// Extra identifiers (e.g. each-item params) treated as bindable by
  /// island binding source extraction.
  Set<String> extraBindingKeys = const <String>{};

  // -------------------------------------------------------------------------
  // Context API (`createContext` / `useContext` / `<X.Provider value>`)
  // -------------------------------------------------------------------------

  final Map<int, List<Object?>> _providers = <int, List<Object?>>{};
  final Map<int, List<Origin>> _providerOrigins = {};

  void pushProvider(
    Context context,
    Object? value, [
    Origin origin = const FixedOrigin(),
  ]) {
    (_providers[context.id] ??= <Object?>[]).add(value);
    (_providerOrigins[context.id] ??= []).add(origin);
  }

  void popProvider(Context context) {
    final stack = _providers[context.id];
    if (stack != null && stack.isNotEmpty) stack.removeLast();
    final origins = _providerOrigins[context.id];
    if (origins != null && origins.isNotEmpty) origins.removeLast();
  }

  /// Where what [readProvider] gives comes from.
  Origin originOfProvider(Context context) =>
      _providerOrigins[context.id]?.lastOrNull ?? const FixedOrigin();

  /// Innermost provided value of [context], or its default.
  Object? readProvider(Context context) {
    final stack = _providers[context.id];
    if (stack != null && stack.isNotEmpty) return stack.last;
    return context.defaultValue;
  }

  // -------------------------------------------------------------------------
  // `useId`
  // -------------------------------------------------------------------------

  int _idCounter = 0;

  /// Deterministic, render-unique id: `:r1:`, `:r2:`, ...
  String nextId() => ':r${++_idCounter}:';

  /// How many ids [nextId] has given.
  int get idCount => _idCounter;

  /// Those of the ids after the first [count] that [html] has in it.
  List<String> idsSince(int count, String html) => [
    for (var id = count + 1; id <= _idCounter; id++)
      if (html.contains(':r$id:')) ':r$id:',
  ];

  // -------------------------------------------------------------------------
  // Component instances (hook state)
  // -------------------------------------------------------------------------

  final List<InstanceFrame> _frames = <InstanceFrame>[];
  final Map<String, int> _rootCounts = <String, int>{};

  /// Instance whose body is executing right now, or `null` outside a
  /// component (where hooks are not allowed).
  InstanceFrame? get currentFrame => _frames.isEmpty ? null : _frames.last;

  /// Opens a component instance; every hook called before [exitInstance]
  /// lands on the returned frame.
  InstanceFrame enterInstance(String name) {
    final parent = currentFrame;
    final counts = parent?.childCounts ?? _rootCounts;
    final ordinal = (counts[name] ?? 0) + 1;
    counts[name] = ordinal;
    final key = parent == null || parent.key.isEmpty
        ? '$name#$ordinal'
        : '${parent.key}/$name#$ordinal';
    final frame = InstanceFrame(key);
    _frames.add(frame);
    return frame;
  }

  void exitInstance() {
    if (_frames.isNotEmpty) _frames.removeLast().isDone = true;
  }

  int _elementSeq = 0;

  /// The name of the next `cycle.element()`.
  String nextElementId() => 'e${++_elementSeq}';

  /// Whether a component used `cycle.element()`.
  bool get hasElements => _elementSeq > 0;

  // -------------------------------------------------------------------------
  // Islands (stateful components)
  // -------------------------------------------------------------------------

  /// Islands whose subtrees are being rendered, innermost last. The last
  /// entry is the island every binding written right now belongs to.
  final List<Island> _islandStack = <Island>[];

  /// Island whose subtree is being rendered, or `null` outside one.
  Island? get island => _islandStack.isEmpty ? null : _islandStack.last;

  /// Every island produced by this render, in creation order — the payload
  /// a `RenderResult` reports.
  final Map<String, Island> islands = <String, Island>{};

  /// The serialised state of every island (`island id → state`).
  Map<String, Map<String, Object?>> get islandState =>
      <String, Map<String, Object?>>{
        for (final entry in islands.entries) entry.key: entry.value.state,
      };

  int _islandSeq = 0;

  /// Opens an island around the output of a stateful component.
  Island openIsland(InstanceFrame frame, {required bool decorateRoot}) {
    final created = Island(
      'island-${++_islandSeq}',
      frame,
      decorateRoot: decorateRoot,
      isExample: isExample,
      around: island,
    );
    // Transfer pending queries from the frame, filling in the island id.
    for (final query in frame.pendingQueries) {
      created.pendingQueries.add(
        PendingQuery(
          service: query.service,
          method: query.method,
          argsSource: query.argsSource,
          islandId: created.id,
          stateKey: query.stateKey,
          slot: query.slot,
        ),
      );
    }
    frame.pendingQueries.clear();
    _islandStack.add(created);
    islands[created.id] = created;
    return created;
  }

  /// Whether an island is being rendered inside of another one.
  bool get isNested => _islandStack.length > 1;

  /// The name under which the browser has in [island] what is called [name] in
  /// the nearest island around it for which [owns] holds: the state [cell], or
  /// an item of a list. `null` when there is no such island.
  String? linkTo(
    Island island,
    String name,
    StateCell? cell,
    bool Function(Island island) owns,
  ) {
    final around = island.around;
    if (around == null) return null;
    final source = owns(around) ? name : linkTo(around, name, cell, owns);
    if (source == null) return null;
    for (final MapEntry(:key, :value) in island.links.entries) {
      if (value.source == source && identical(value.cell, cell)) return key;
    }
    // Not a name of the application: what looks like one is another one here.
    final base = source.endsWith(r'$') ? source : '$source\$';
    var key = base;
    for (
      var i = 2;
      island.stateKeys.contains(key) ||
          island.links.containsKey(key) ||
          items.containsKey(key);
      i++
    ) {
      key = '$base$i';
    }
    island.links[key] = (source: source, cell: cell);
    return key;
  }

  /// Closes the innermost island; bindings written afterwards belong to the
  /// island that encloses it (if any).
  void closeIsland() {
    if (_islandStack.isNotEmpty) _islandStack.removeLast();
  }

  /// State keys of [island], for deciding whether an expression can be
  /// evaluated by the browser-side runtime.
  static Set<String> stateKeys(Island island) => <String>{
    for (final cell in island.frame.cells) cell.key,
  };

  /// The cell [setter] writes to, of whatever island, or `null`.
  static StateCell? cellSetBy(Object setter) =>
      setter is Function ? _cells[setter] : null;

  static final Expando<StateCell> _cells = Expando('cells');

  /// Remembers that [setter] writes to [cell], a piece of state of [frame].
  static void addSetter(InstanceFrame frame, Object setter, StateCell cell) {
    frame.lastSetter = setter;
    frame.setters.add((setter, cell));
    _cells[setter] = cell;
  }

  /// The setter paired with [name] inside [island], or `null`.
  static StateCell? cellOfSetter(Island island, Object setter) {
    for (final pair in island.frame.setters) {
      if (identical(pair.$1, setter)) return pair.$2;
    }
    return null;
  }

  // -------------------------------------------------------------------------
  // Effects (`useEffect`)
  // -------------------------------------------------------------------------

  final List<(Object, Object?)> _effects = <(Object, Object?)>[];

  void addEffect(Object fn, Object? scope) => _effects.add((fn, scope));

  /// Drains the queued effects; the evaluator runs them (they may queue more).
  List<(Object, Object?)> takeEffects() {
    if (_effects.isEmpty) return const <(Object, Object?)>[];
    final taken = List<(Object, Object?)>.of(_effects);
    _effects.clear();
    return taken;
  }

  bool get hasEffects => _effects.isNotEmpty;

  // -------------------------------------------------------------------------
  // Warnings
  // -------------------------------------------------------------------------

  /// Records [message] once — a list of 100 identical items must not produce
  /// 100 warnings.
  void warn(String message) {
    if (!warnings.contains(message)) warnings.add(message);
  }

  /// What of [warnings] is about markup or handlers that do nothing in the
  /// browser, with the place in the source.
  final Set<(String, SourceSpan?)> withoutEffect = {};

  /// Whether what is being rendered lies inside of something that was reported
  /// already.
  bool isReported = false;

  /// [warn] about something at [span] that does nothing in the browser; also
  /// inside of something reported when it is a problem of its own, [nested].
  void warnWithoutEffect(
    String message,
    SourceSpan? span, {
    bool nested = false,
  }) {
    if (isReported && !nested) return;
    warn(message);
    withoutEffect.add((message, span));
  }

  // -------------------------------------------------------------------------
  // JSON helpers
  // -------------------------------------------------------------------------

  /// Encodes [state] for an attribute; a value JSON cannot represent is
  /// stringified by [Island.state] before it ever gets here.
  static String encodeState(Map<String, Object?> state) {
    try {
      return jsonEncode(state);
    } catch (_) {
      return '{}';
    }
  }
}
