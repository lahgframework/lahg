/// The island engine: the pure, DOM-free half of the lahg client runtime.
///
/// `lahg_server` renders a stateful component into declarative attributes:
///
/// ```html
/// <div data-lahg-island="island-1" data-lahg-state='{"count":0}'>
///   <button data-lahg-on='{"click":["count"]}'
///           data-lahg-update='{"count":"count + 1"}'
///           data-lahg-bind="count">0</button>
///   <button data-lahg-rpc='{"click":{"action":"counter.sync","args":"{}"}}'>
///     Sync
///   </button>
/// </div>
/// ```
///
/// This library parses exactly those attributes and evaluates the
/// expressions inside them against the island state. It never touches a
/// DOM, so it runs — and is tested — anywhere; `bin/runtime.dart` is the
/// only file that knows elements exist.
///
/// The expression subset is the one `lahg_compiler`'s `printExpression`
/// emits: literals, identifiers (island state and `$event`), member access
/// and whitelisted method calls, the usual operators, ternaries, arrays,
/// objects and template literals. Anything else throws [IslandException],
/// which the runtime reports instead of silently doing nothing.
library;

import 'dart:collection';
import 'dart:convert';

import 'package:lahg_core/language.dart';

/// A binding the browser runtime cannot evaluate (unknown identifier, method
/// outside the whitelist, syntax the subset does not cover).
class IslandException implements Exception {
  IslandException(this.message);

  final String message;

  @override
  String toString() => 'Island error: $message';
}

// ---------------------------------------------------------------------------
// Attribute contract
// ---------------------------------------------------------------------------

/// `data-lahg-state` → the island's live state map.
Map<String, Object?> islandState(String source) {
  final Object? decoded = _json(source, 'state');
  if (decoded is! Map) {
    throw IslandException('state is not an object: $source');
  }
  final out = <String, Object?>{};
  decoded.forEach((key, value) => out['$key'] = value);
  return out;
}

/// `data-lahg-update` → state key → expression to evaluate on update.
Map<String, String> islandUpdates(String source) {
  if (source.trim().isEmpty) return <String, String>{};
  final decoded = _json(source, 'update');
  if (decoded is! Map) {
    throw IslandException('update is not an object: $source');
  }
  final out = <String, String>{};
  decoded.forEach((key, value) => out['$key'] = '$value');
  return out;
}

/// The expressions of [updates] for [event], which changes the state keys
/// [keys]: `{"form": …, "blur form": …}` has one for `blur`, and one for every
/// other event.
Map<String, String> islandUpdatesOf(
  String event,
  Iterable<String> keys,
  Map<String, String> updates,
) => {for (final key in keys) key: ?(updates['$event $key'] ?? updates[key])};

/// `data-lahg-on` → DOM event name → the state keys that event updates.
Map<String, List<String>> islandEvents(String source) {
  if (source.trim().isEmpty) return <String, List<String>>{};
  final decoded = _json(source, 'on');
  if (decoded is! Map) {
    throw IslandException('on is not an object: $source');
  }
  final out = <String, List<String>>{};
  decoded.forEach((key, value) {
    out['$key'] = value is List
        ? <String>[for (final item in value) '$item']
        : <String>['$value'];
  });
  return out;
}

/// `data-lahg-attrs` → attribute name → expression producing its value.
Map<String, String> islandAttributes(String source) {
  if (source.trim().isEmpty) return <String, String>{};
  final decoded = _json(source, 'attrs');
  if (decoded is! Map) {
    throw IslandException('attrs is not an object: $source');
  }
  final out = <String, String>{};
  decoded.forEach((key, value) => out['$key'] = '$value');
  return out;
}

/// `data-lahg-rpc` → DOM event name → the action to call and the args
/// **source**, evaluated against island state when the event fires.
///
/// ```dart
/// islandRpc('{"click":{"action":"todos.toggle","args":"{id: 3}"}}');
/// // → {click: (action: todos.toggle, args: {id: 3})}
/// ```
Map<String, ({String action, String args})> islandRpc(String source) {
  if (source.trim().isEmpty) return <String, ({String action, String args})>{};
  final decoded = _json(source, 'rpc');
  if (decoded is! Map) {
    throw IslandException('rpc is not an object: $source');
  }
  return {
    for (final MapEntry(:key, :value) in decoded.entries)
      '$key': switch (islandCall(value)) {
        (:final action, :final args, targets: _, options: _) => (
          action: action,
          args: args,
        ),
      },
  };
}

/// One call of the server: what [islandRpc], [islandRpcTargets] and
/// [islandActions] tell about one event.
typedef IslandCall = ({
  String action,
  String args,
  Map<String, String> targets,
  IslandAction? options,
});

/// The call that [value], decoded from an attribute, describes.
IslandCall islandCall(Object? value) {
  if (value is! Map) {
    throw IslandException('rpc binding is not an object: $value');
  }
  final action = value['action'];
  if (action is! String || action.isEmpty) {
    throw IslandException('rpc binding needs an action name: $value');
  }
  return (
    action: action,
    args: '${value['args'] ?? '{}'}',
    targets: _callTargets(value),
    options: _callOptions(value),
  );
}

Map<String, String> _callTargets(Map<Object?, Object?> value) => {
  for (final target in const ['data', 'error', 'busy'])
    if (value[target] case final String name) target: name,
};

IslandAction? _callOptions(Map<Object?, Object?> value) {
  final into = value['into'];
  if (into is! String) return null;
  String? text(String name) => switch (value[name]) {
    final String text => text,
    _ => null,
  };
  List<String> names(String name) => switch (text(name)) {
    null || '' => const [],
    final names => names.split(' '),
  };
  return (
    into: into,
    key: text('key'),
    open: text('open'),
    reload: names('reload'),
    reset: names('reset'),
    expect: {
      for (final MapEntry(:key, :value) in value.entries)
        if (key is String && key.startsWith('expect:'))
          key.substring(7): '$value',
    },
  );
}

/// `data-lahg-rpc` → DOM event name → the state keys that receive the outcome
/// of the call: `data` the answer, `error` what went wrong (`null` after a
/// success), `busy` whether it is still running. Empty for a call without
/// them.
///
/// ```dart
/// islandRpcTargets('{"click":{"action":"notes.add","error":"problem"}}');
/// // → {click: {error: problem}}
/// ```
Map<String, Map<String, String>> islandRpcTargets(String source) {
  if (source.trim().isEmpty) return const {};
  final decoded = _json(source, 'rpc');
  if (decoded is! Map) {
    throw IslandException('rpc is not an object: $source');
  }
  return {
    for (final MapEntry(:key, :value) in decoded.entries)
      if (value is Map) '$key': _callTargets(value),
  };
}

/// `data-lahg-rpc` → DOM event name → the state that follows the call, for
/// those that are a `cycle.action()`: `into` is its key, and `key` the source
/// of what tells one run from another, as in `finish.of(task.id)`. After a
/// success the state `reset` names goes back to its first value, the queries
/// `reload` names are asked again, and the page `open` is opened. `expect` has,
/// for a state or the `data` of a query, the source of what it will be, made of
/// what it is, `$was`, and of the `$input` of the call.
///
/// ```dart
/// islandActions('{"click":{"action":"tasks.add","into":"add","reset":"title open"}}');
/// // → {click: (into: add, key: null, open: null, reload: [], reset: [title, open])}
/// ```
Map<String, IslandAction> islandActions(String source) {
  if (source.trim().isEmpty) return const {};
  final decoded = _json(source, 'rpc');
  if (decoded is! Map) {
    throw IslandException('rpc is not an object: $source');
  }
  return {
    for (final MapEntry(:key, :value) in decoded.entries)
      if (value is Map) '$key': ?_callOptions(value),
  };
}

/// What [islandActions] tells about one event.
typedef IslandAction = ({
  String into,
  String? key,
  String? open,
  List<String> reload,
  List<String> reset,
  Map<String, String> expect,
});

/// `data-lahg-go` → DOM event name → what a handler does with
/// `cycle.navigator`: `method` is `to`, `replace`, `back` or `setQuery`. The
/// first two have the source of the `address` and maybe of the `values` for its
/// places, and `setQuery` that of the `values` for the query.
///
/// ```dart
/// islandNavigations('{"click":{"method":"to","address":"\'/tasks\'"}}');
/// // → {click: (method: to, address: '/tasks', values: null)}
/// ```
Map<String, IslandNavigation> islandNavigations(String source) {
  if (source.trim().isEmpty) return const {};
  final decoded = _json(source, 'go');
  if (decoded is! Map) {
    throw IslandException('go is not an object: $source');
  }
  return {
    for (final MapEntry(:key, :value) in decoded.entries)
      '$key': islandNavigation(value),
  };
}

/// The use of `cycle.navigator` that [value], decoded from an attribute,
/// describes.
IslandNavigation islandNavigation(Object? value) => switch (value) {
  {'method': 'back'} => (method: 'back', address: '', values: null),
  {'method': 'setQuery', 'values': final String values} => (
    method: 'setQuery',
    address: '',
    values: values,
  ),
  {
    'method': final String method && ('to' || 'replace'),
    'address': final String address,
  } =>
    (
      method: method,
      address: address,
      values: switch (value['values']) {
        final String values => values,
        _ => null,
      },
    ),
  _ => throw IslandException('go has no method and address: $value'),
};

/// `data-lahg-run` → DOM event name → the steps of a handler that does more
/// than the other attributes can say, for [runIslandSteps].
///
/// | step | meaning |
/// |---|---|
/// | `{"set": "count", "to": "count + 1"}` | changes state |
/// | `{"let": "$0", "to": "$event.target.value"}` | remembers a value until the handler ends |
/// | `{"if": "count > 9", "then": […], "else": […]}` | one or the other; `else` may be missing |
/// | `{"call": {…}}` | calls the server, see [islandCall] |
/// | `{"go": {…}}` | opens a page, see [islandNavigation] |
/// | `{"do": […]}` | a function the handler calls: `stop` ends it alone |
/// | `{"stop": true}` | `return` |
/// | `{"dom": "focus", "at": "e1", …}` | does something with an element, see [IslandElement] |
/// | `{"read": "$0", "of": "width", "at": "e1", …}` | remembers a value of an element |
/// | `{"window": "scrollTo", "with": "[{top: 0}]"}` | does something with the window |
/// | `{"read": "$0", "window": "confirm", "with": "[\"Sure?\"]"}` | remembers what the visitor answers |
/// | `{"prevent": true}` | the browser does not do what it would |
Map<String, List<Object?>> islandPrograms(String source) {
  if (source.trim().isEmpty) return const {};
  final decoded = _json(source, 'run');
  if (decoded is! Map || decoded.values.any((steps) => steps is! List)) {
    throw IslandException('run is not an object of steps: $source');
  }
  return {
    for (final MapEntry(:key, :value) in decoded.entries)
      '$key': value as List<Object?>,
  };
}

/// Whether [steps] change state and do nothing else, whatever the state is.
bool changesStateOnly(List<Object?> steps) => steps.every(
  (step) =>
      step is Map &&
      !const ['call', 'go', 'dom', 'window'].any(step.containsKey) &&
      const ['then', 'else', 'do'].every(
        (part) => switch (step[part]) {
          final List<Object?> steps => changesStateOnly(steps),
          _ => true,
        },
      ),
);

/// The state keys that [steps] may set.
Set<String> stateSetBy(List<Object?> steps) => {
  for (final step in steps)
    if (step is Map) ...{
      if (step['set'] case final String key) key,
      for (final part in const ['then', 'else', 'do'])
        if (step[part] case final List<Object?> steps) ...stateSetBy(steps),
    },
};

/// How a step names the element it is about: [at] is its `data-lahg-ref`, or
/// `$target` or `$current` for those of the event, and [find] the selector of
/// one inside of it.
typedef IslandElement = ({String at, String? find});

/// The element that an argument of a method stands for, or `null`.
IslandElement? islandElement(Object? argument) => switch (argument) {
  {'at': final String at} => (
    at: at,
    find: switch (argument['find']) {
      null => null,
      final find => '$find',
    },
  ),
  _ => null,
};

/// What handlers do with the page itself. Nothing in this library knows how.
abstract interface class IslandPage {
  /// Calls [method] of [element].
  void onElement(IslandElement element, String method, List<Object?> arguments);

  /// The value [name] of [element].
  Object? valueOf(IslandElement element, String name);

  /// Calls [method] of the window. The result is the answer to a question.
  Object? onWindow(String method, List<Object?> arguments);

  /// Keeps the browser from doing what it does by itself after the event.
  void preventDefault();
}

/// Runs the [steps] of a handler against [state], one after the other: each
/// sees what those before it changed.
///
/// A call of the server is handed to [call] and a page to open to [go], with
/// the names their expressions may read. Neither is waited for. What is about
/// elements and the window goes to [page].
///
/// Throws an [IslandException] for what cannot be evaluated; what was done
/// until then stays.
void runIslandSteps(
  List<Object?> steps,
  Map<String, Object?> state, {
  Object? event,
  required void Function(IslandCall call, Map<String, Object?> scope) call,
  required void Function(IslandNavigation page, Map<String, Object?> scope) go,
  IslandPage? page,
}) {
  final scope = _RunScope(state);
  Object? value(Object? source) =>
      evaluateIsland('$source', state: scope, event: event);
  IslandElement elementOf(Map<Object?, Object?> step) => (
    at: '${step['at']}',
    find: switch (step['find']) {
      null => null,
      final source => '${value(source)}',
    },
  );
  List<Object?> argumentsOf(Map<Object?, Object?> step) =>
      switch (step['with']) {
        null => const [],
        final source => value(source)! as List<Object?>,
      };

  /// Whether [steps] ran to their end.
  bool run(List<Object?> steps) {
    for (final step in steps) {
      switch (step) {
        case {'set': final String key, 'to': final source}:
          scope[key] = value(source);
        case {'let': final String name, 'to': final source}:
          scope.held[name] = value(source);
        case {'if': final source}:
          final chosen = step[isTruthy(value(source)) ? 'then' : 'else'];
          if (chosen is List<Object?> && !run(chosen)) return false;
        case {'do': final List<Object?> steps}:
          run(steps);
        case {'call': final binding}:
          call(islandCall(binding), scope);
        case {'go': final binding}:
          go(islandNavigation(binding), scope);
        case {'stop': _}:
          return false;
        case {'dom': final String method, 'at': _}:
          page?.onElement(elementOf(step), method, argumentsOf(step));
        case {'read': final String name, 'of': final String wanted, 'at': _}:
          scope.held[name] = page?.valueOf(elementOf(step), wanted);
        case {'window': final String method}:
          final answer = page?.onWindow(method, argumentsOf(step));
          if (step['read'] case final String name) scope.held[name] = answer;
        case {'prevent': _}:
          page?.preventDefault();
        default:
          throw IslandException('unknown step of a handler: $step');
      }
    }
    return true;
  }

  run(steps);
}

/// What a component does on its own when something happens on the page:
/// [event], with one of [keys], from an element [inside] of one of these and
/// [outside] of all of those, while [when] is true.
typedef IslandListener = ({
  String event,
  List<String> keys,
  List<String> inside,
  List<String> outside,
  String? when,
  List<Object?> steps,
});

/// `data-lahg-listen` → what `cycle.on` was given.
List<IslandListener> islandListeners(String source) => [
  for (final entry in _reactions(source, 'listen'))
    (
      event: '${entry['on']}',
      keys: _names(entry['keys']),
      inside: _names(entry['inside']),
      outside: _names(entry['outside']),
      when: entry['when'] as String?,
      steps: entry['steps']! as List<Object?>,
    ),
];

/// What a component does after some time, or again and again: [time] is the
/// source of the milliseconds, and it goes on while [when] is true.
typedef IslandTimer = ({
  String time,
  bool isRepeated,
  String? when,
  List<Object?> steps,
});

/// `data-lahg-timers` → what `cycle.after` and `cycle.every` were given.
List<IslandTimer> islandTimers(String source) => [
  for (final entry in _reactions(source, 'timers'))
    (
      time: '${entry['every'] ?? entry['after']}',
      isRepeated: entry.containsKey('every'),
      when: entry['when'] as String?,
      steps: entry['steps']! as List<Object?>,
    ),
];

List<Map<Object?, Object?>> _reactions(String source, String what) {
  final decoded = _json(source, what);
  if (decoded is! List ||
      decoded.any((entry) => entry is! Map || entry['steps'] is! List)) {
    throw IslandException('$what is not a list with steps: $source');
  }
  return decoded.cast();
}

List<String> _names(Object? value) => switch (value) {
  final List<Object?> names => [for (final name in names) '$name'],
  _ => const [],
};

/// `data-lahg-window` → state key → the value of the window it has.
Map<String, String> islandWindow(String source) {
  final decoded = _json(source, 'window');
  if (decoded is! Map) {
    throw IslandException('window is not an object: $source');
  }
  return {
    for (final MapEntry(:key, :value) in decoded.entries) '$key': '$value',
  };
}

/// The state, and what one run of a handler remembers.
class _RunScope extends MapBase<String, Object?> {
  _RunScope(this.state);

  final Map<String, Object?> state;
  final Map<String, Object?> held = {};

  @override
  Object? operator [](Object? key) =>
      held.containsKey(key) ? held[key] : state[key];

  @override
  void operator []=(String key, Object? value) => state[key] = value;

  @override
  bool containsKey(Object? key) =>
      held.containsKey(key) || state.containsKey(key);

  @override
  Iterable<String> get keys => {...held.keys, ...state.keys};

  @override
  Object? remove(Object? key) => state.remove(key);

  @override
  void clear() => state.clear();
}

/// What [islandNavigations] tells about one event.
typedef IslandNavigation = ({String method, String address, String? values});

/// The address that a handler gave `cycle.navigator`, with its [values] filled
/// in; see [fillAddress]. Without values it stays as it is.
///
/// Throws an [IslandException] when there is none, or a value is missing.
String navigationAddress(Object? address, Object? values) {
  if (address is! String || address.isEmpty) {
    throw IslandException('"$address" is no address');
  }
  if (values == null) return address;
  if (values is! Map) throw IslandException('"$values" is no object');
  try {
    return fillAddress(address, values);
  } on FormatException catch (error) {
    throw IslandException(error.message);
  }
}

/// The page that `open` of a `cycle.action()` names, with its places filled in
/// from the [answer] of the server.
///
/// Throws an [IslandException] when the answer has no value for one.
String openedAddress(String address, Object? answer) =>
    navigationAddress(address, {
      for (final name in addressParameters(address))
        name: answer is Map ? answer[name] : null,
    });

/// What `cycle.navigator.setQuery` makes of [values]: the text of each name, or
/// `null` for one that leaves the address, for `null` and an empty text.
///
/// Throws an [IslandException] for a value that is no text, number or boolean.
Map<String, String?> navigationQuery(Object? values) {
  if (values is! Map) throw IslandException('"$values" is no object');
  return {
    for (final MapEntry(:key, :value) in values.entries)
      '$key': switch (value) {
        null || '' => null,
        String() || num() || bool() => stringify(value),
        _ => throw IslandException(
          '"$key" is neither a text, a number nor a boolean',
        ),
      },
  };
}

/// `data-lahg-share` → state key → the name under which islands share it.
///
/// ```dart
/// islandShares('{"isOpen":"panel"}'); // {isOpen: panel}
/// ```
Map<String, String> islandShares(String source) => _nameMap(source, 'share');

/// `data-lahg-props` → what an island uses of the one around it: the key in its
/// state → the name around it, of state or of an item of a list.
///
/// ```dart
/// islandProps(r'{"task$":"task"}'); // {task$: task}
/// ```
Map<String, String> islandProps(String source) => _nameMap(source, 'props');

/// `data-lahg-first` → state key → the source of its first value, for a copy
/// of an island that lies in a template.
///
/// ```dart
/// islandFirstValues(r'{"title":"task$.title"}'); // {title: task$.title}
/// ```
Map<String, String> islandFirstValues(String source) =>
    _nameMap(source, 'first');

Map<String, String> _nameMap(String source, String what) {
  if (source.trim().isEmpty) return const {};
  final decoded = _json(source, what);
  if (decoded is! Map || decoded.values.any((name) => name is! String)) {
    throw IslandException('$what is not an object of names: $source');
  }
  return {
    for (final MapEntry(:key, :value) in decoded.entries)
      '$key': value as String,
  };
}

/// `data-lahg-query` → list of pending queries the browser must resolve
/// via ServiceStub.
///
/// ```dart
/// islandQueries('[{"service":"todos","method":"list","args":"{}","key":"query_todos_list","slot":"h0"}]');
/// ```
List<({String service, String method, String args, String key, String slot})>
islandQueries(String source) {
  if (source.trim().isEmpty) return [];
  final decoded = _json(source, 'query');
  if (decoded is! List) {
    throw IslandException('query is not an array: $source');
  }
  return decoded.map((item) {
    if (item is! Map) {
      throw IslandException('query entry is not an object: $item');
    }
    final service = item['service'];
    final method = item['method'];
    // Empty for a function whose name has no dot.
    if (service is! String) {
      throw IslandException('query entry needs a service name: $item');
    }
    if (method is! String || method.isEmpty) {
      throw IslandException('query entry needs a method name: $item');
    }
    return (
      service: service,
      method: method,
      args: '${item['args'] ?? '{}'}',
      key: '${item['key'] ?? ''}',
      slot: '${item['slot'] ?? ''}',
    );
  }).toList();
}

Object? _json(String source, String what) {
  try {
    return jsonDecode(source);
  } on FormatException catch (error) {
    throw IslandException('invalid data-lahg-$what JSON: ${error.message}');
  }
}

// ---------------------------------------------------------------------------
// Updates and rendering helpers
// ---------------------------------------------------------------------------

/// Evaluates every expression in [updates] against [state] and writes the
/// results back, returning the keys that changed.
///
/// Expressions run in order, each seeing the writes of the previous ones —
/// the same order the setters ran in on the server.
Set<String> applyIslandUpdates(
  Map<String, String> updates,
  Map<String, Object?> state, {
  Object? event,
}) {
  final changed = <String>{};
  updates.forEach((key, source) {
    final value = evaluateIsland(source, state: state, event: event);
    state[key] = value;
    changed.add(key);
  });
  return changed;
}

/// Text a binding produces — what the server's `{expression}` rendered:
/// `null` and booleans are empty, numbers print without a trailing `.0`, and
/// the items of a list follow each other.
String islandText(Object? value) {
  if (value == null || value is bool) return '';
  if (value is List) return value.map(islandText).join();
  return stringify(value);
}

/// Value for a `data-lahg-attrs` expression: `true` renders as `''`
/// (a bare attribute), `false`/`null` drop it (see [islandDropsAttribute]).
String islandAttributeValue(Object? value) {
  if (value == null || value is bool) return '';
  if (value is List) return value.map(stringify).join(' ');
  return stringify(value);
}

/// Whether an attribute expression's value means "do not render this
/// attribute" — mirroring the server's `value == null || value == false`.
@Deprecated(
  'Not true for attributes like aria-expanded, where false is a value. '
  'Use attributeText of package:lahg_core/language.dart. '
  'Will be removed in 2.0.0.',
)
bool islandDropsAttribute(Object? value) => value == null || value == false;

/// `data-lahg-value` target value; `null` becomes `''` (an empty field,
/// never the string "null").
String islandInputValue(Object? value) =>
    value == null || value is bool ? '' : stringify(value);

// ---------------------------------------------------------------------------
// Expression evaluation
// ---------------------------------------------------------------------------

/// JavaScript-like truthiness used by island expression evaluation.
bool isIslandTruthy(Object? value) => isTruthy(value);

/// Evaluates [source] — one island binding or update expression — against
/// the island [state], with [event] available as `$event`.
Object? evaluateIsland(
  String source, {
  required Map<String, Object?> state,
  Object? event,
}) {
  final node = _parse(source);
  return _Evaluator(state, event).eval(node);
}

/// Parses [source] **without evaluating it** and returns the state
/// identifiers it reads (`$event` excluded — it is supplied per run, never
/// part of state).
///
/// Throws [IslandException] for syntax outside the subset — exactly what
/// [evaluateIsland] would raise — so callers can validate a binding before
/// it ever runs. Hydration uses this to check a payload's expressions
/// against the state it carries, with no side effects: an update like
/// `count + 1` is inspected, never executed.
Set<String> islandExpressionIdentifiers(String source) {
  final found = <String>{};
  final own = <String?>{};
  final stack = <_Node>[_parse(source)];
  while (stack.isNotEmpty) {
    final node = stack.removeLast();
    if (node case _Function(:final item, :final index)) {
      own
        ..add(item)
        ..add(index);
    }
    if (node case _Ident(:final name)) {
      if (name != r'$event') found.add(name);
    }
    stack.addAll(_childrenOf(node));
  }
  // The compiler calls them like nothing else.
  return found.difference(own);
}

/// Sub-expressions of [node] — every child that can read state.
List<_Node> _childrenOf(_Node node) => switch (node) {
  _Literal() => const <_Node>[],
  _Ident() => const <_Node>[],
  _Member(:final object, :final index) =>
    index == null ? <_Node>[object] : <_Node>[object, index],
  _Call(:final callee, :final arguments) => <_Node>[callee, ...arguments],
  _Binary(:final left, :final right) => <_Node>[left, right],
  _Unary(:final operand) => <_Node>[operand],
  _Conditional(:final condition, :final consequent, :final alternate) =>
    <_Node>[condition, consequent, alternate],
  _Array(:final elements) => elements,
  _ObjectLiteral(:final entries) => <_Node>[for (final e in entries) e.$2],
  _Template(:final parts) => <_Node>[
    for (final part in parts)
      if (part is _Node) part,
  ],
  _ComputedEntry(:final key, :final value) => <_Node>[key, value],
  _Spread(:final target) => <_Node>[target],
  _Function(:final body) => <_Node>[body],
};

/// Thrown for anything outside the island subset.
Never _fail(String message) => throw IslandException(message);

// ---------------------------------------------------------------------------
// Tokens
// ---------------------------------------------------------------------------

enum _Kind { number, string, template, identifier, punct, end }

class _Token {
  const _Token(this.kind, this.text, [this.value]);

  final _Kind kind;
  final String text;
  final Object? value;
}

/// Multi-character operators, longest first (a `?` before `?.` would eat
/// the dot of an optional chain).
const List<String> _punctuation = <String>[
  '...',
  '=>',
  '===',
  '!==',
  '==',
  '!=',
  '<=',
  '>=',
  '&&',
  '||',
  '??',
  '?.',
  '+',
  '-',
  '*',
  '/',
  '%',
  '<',
  '>',
  '!',
  '?',
  ':',
  ',',
  '.',
  '(',
  ')',
  '[',
  ']',
  '{',
  '}',
];

List<_Token> _tokenize(String source) {
  final out = <_Token>[];
  var i = 0;
  while (i < source.length) {
    final char = source[i];
    if (_isSpace(char)) {
      i++;
      continue;
    }
    if (char == '"' || char == "'") {
      final end = _stringEnd(source, i);
      out.add(
        _Token(
          _Kind.string,
          source.substring(i, end),
          _unescape(source.substring(i + 1, end - 1)),
        ),
      );
      i = end;
      continue;
    }
    if (char == '`') {
      final end = _templateEnd(source, i);
      out.add(_Token(_Kind.template, source.substring(i + 1, end - 1)));
      i = end;
      continue;
    }
    if (_isDigit(char)) {
      final start = i;
      while (i < source.length &&
          (_isDigit(source[i]) ||
              source[i] == '.' ||
              source[i] == 'e' ||
              source[i] == 'E' ||
              ((source[i] == '+' || source[i] == '-') &&
                  i > start &&
                  (source[i - 1] == 'e' || source[i - 1] == 'E')))) {
        i++;
      }
      out.add(_Token(_Kind.number, source.substring(start, i)));
      continue;
    }
    if (_isIdentifierStart(char)) {
      final start = i;
      while (i < source.length && _isIdentifierPart(source[i])) {
        i++;
      }
      out.add(_Token(_Kind.identifier, source.substring(start, i)));
      continue;
    }

    final three = i + 3 <= source.length ? source.substring(i, i + 3) : '';
    final two = i + 2 <= source.length ? source.substring(i, i + 2) : '';
    if (_punctuation.contains(three)) {
      out.add(_Token(_Kind.punct, three));
      i += 3;
      continue;
    }
    if (_punctuation.contains(two)) {
      out.add(_Token(_Kind.punct, two));
      i += 2;
      continue;
    }
    if (_punctuation.contains(char)) {
      out.add(_Token(_Kind.punct, char));
      i++;
      continue;
    }
    _fail('unexpected character "$char" in expression "$source"');
  }
  out.add(const _Token(_Kind.end, ''));
  return out;
}

bool _isSpace(String char) =>
    char == ' ' || char == '\t' || char == '\n' || char == '\r';

bool _isDigit(String char) =>
    char.codeUnitAt(0) >= 48 && char.codeUnitAt(0) <= 57;

bool _isIdentifierStart(String char) {
  final code = char.codeUnitAt(0);
  return (code >= 97 && code <= 122) ||
      (code >= 65 && code <= 90) ||
      code == 95 ||
      code == 36;
}

bool _isIdentifierPart(String char) =>
    _isIdentifierStart(char) || _isDigit(char);

/// Index just past the closing quote of a string literal starting at [start].
int _stringEnd(String source, int start) {
  final quote = source[start];
  var i = start + 1;
  while (i < source.length) {
    final char = source[i];
    if (char == '\\') {
      i += 2;
      continue;
    }
    if (char == quote) return i + 1;
    i++;
  }
  _fail('unterminated string in expression');
}

/// Index just past the closing backtick of a template starting at [start].
int _templateEnd(String source, int start) {
  var i = start + 1;
  while (i < source.length) {
    final char = source[i];
    if (char == '\\') {
      i += 2;
      continue;
    }
    if (char == '`') return i + 1;
    if (char == r'$' && source.startsWith('{', i + 1)) {
      i = _substitutionEnd(source, i + 1) + 1;
      continue;
    }
    i++;
  }
  _fail('unterminated template literal in expression');
}

/// Index of the `}` closing the substitution that starts at [start]
/// (the `{`), skipping nested braces and string literals.
int _substitutionEnd(String text, int start) {
  var depth = 0;
  var i = start;
  while (i < text.length) {
    final char = text[i];
    if (char == '\\') {
      i += 2;
      continue;
    }
    if (char == '"' || char == "'") {
      i = _stringEnd(text, i);
      continue;
    }
    if (char == '`') {
      i = _templateEnd(text, i);
      continue;
    }
    if (char == '{') {
      depth++;
    } else if (char == '}') {
      depth--;
      if (depth == 0) return i;
    }
    i++;
  }
  _fail('unterminated \${...} in template literal');
}

String _unescape(String text) {
  final out = StringBuffer();
  var i = 0;
  while (i < text.length) {
    final char = text[i];
    if (char != '\\' || i + 1 >= text.length) {
      out.write(char);
      i++;
      continue;
    }
    final next = text[i + 1];
    switch (next) {
      case 'n':
        out.write('\n');
      case 'r':
        out.write('\r');
      case 't':
        out.write('\t');
      case 'b':
        out.write('\b');
      case 'f':
        out.write('\f');
      case 'u':
        if (text.length >= i + 6) {
          final hex = text.substring(i + 2, i + 6);
          final code = int.tryParse(hex, radix: 16);
          if (code != null) {
            out.writeCharCode(code);
            i += 6;
            continue;
          }
        }
        out.write('u');
      default:
        out.write(next);
    }
    i += 2;
  }
  return out.toString();
}

// ---------------------------------------------------------------------------
// Nodes
// ---------------------------------------------------------------------------

sealed class _Node {
  const _Node();
}

class _Literal extends _Node {
  const _Literal(this.value);

  final Object? value;
}

class _Ident extends _Node {
  const _Ident(this.name);

  final String name;
}

class _Member extends _Node {
  const _Member(this.object, {this.name, this.index, this.optional = false});

  final _Node object;
  final String? name;
  final _Node? index;
  final bool optional;
}

class _Call extends _Node {
  const _Call(this.callee, this.arguments, {this.optional = false});

  final _Node callee;
  final List<_Node> arguments;
  final bool optional;
}

class _Binary extends _Node {
  const _Binary(this.left, this.operator, this.right);

  final _Node left;
  final String operator;
  final _Node right;
}

class _Unary extends _Node {
  const _Unary(this.operator, this.operand);

  final String operator;
  final _Node operand;
}

class _Conditional extends _Node {
  const _Conditional(this.condition, this.consequent, this.alternate);

  final _Node condition;
  final _Node consequent;
  final _Node alternate;
}

class _Array extends _Node {
  const _Array(this.elements);

  final List<_Node> elements;
}

/// `[key]: value`, as the object it adds.
class _ComputedEntry extends _Node {
  const _ComputedEntry(this.key, this.value);

  final _Node key;
  final _Node value;
}

class _ObjectLiteral extends _Node {
  const _ObjectLiteral(this.entries);

  /// `key` is `null` for a spread (`...value`).
  final List<(String? key, _Node value)> entries;
}

class _Template extends _Node {
  const _Template(this.parts);

  /// `String` for literal text, `[_Node]` for `${...}` substitutions.
  final List<Object> parts;
}

class _Spread extends _Node {
  const _Spread(this.target);

  final _Node target;
}

/// `item => body` or `(item, index) => body`, for a method of a list.
class _Function extends _Node {
  const _Function(this.item, this.index, this.body);

  final String item;
  final String? index;
  final _Node body;
}

// ---------------------------------------------------------------------------
// Parser
// ---------------------------------------------------------------------------

_Node _parse(String source) {
  if (source.trim().isEmpty) _fail('empty expression');
  final parser = _Parser(_tokenize(source), source);
  final node = parser.expression();
  parser.expectEnd();
  return node;
}

class _Parser {
  _Parser(this.tokens, this.source);

  final List<_Token> tokens;
  final String source;
  int pos = 0;

  _Token get current => tokens[pos];

  bool at(String text) => current.kind == _Kind.punct && current.text == text;

  void next() => pos++;

  void expect(String text) {
    if (!at(text)) {
      _fail('expected "$text" but found "${current.text}" in "$source"');
    }
    next();
  }

  void expectEnd() {
    if (current.kind != _Kind.end) {
      _fail('unexpected "${current.text}" in expression "$source"');
    }
  }

  String expectIdentifier() {
    if (current.kind != _Kind.identifier) {
      _fail('expected a name but found "${current.text}" in "$source"');
    }
    return tokens[pos++].text;
  }

  /// conditional → logical-or
  _Node expression() {
    final condition = _logicalOr();
    if (!at('?')) return condition;
    next();
    final consequent = expression();
    expect(':');
    final alternate = expression();
    return _Conditional(condition, consequent, alternate);
  }

  _Node _logicalOr() {
    var left = _logicalAnd();
    while (at('||') || at('??')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _logicalAnd());
    }
    return left;
  }

  _Node _logicalAnd() {
    var left = _equality();
    while (at('&&')) {
      next();
      left = _Binary(left, '&&', _equality());
    }
    return left;
  }

  _Node _equality() {
    var left = _relational();
    while (at('==') || at('!=') || at('===') || at('!==')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _relational());
    }
    return left;
  }

  _Node _relational() {
    var left = _additive();
    while (at('<') || at('>') || at('<=') || at('>=')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _additive());
    }
    return left;
  }

  _Node _additive() {
    var left = _multiplicative();
    while (at('+') || at('-')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _multiplicative());
    }
    return left;
  }

  _Node _multiplicative() {
    var left = _unary();
    while (at('*') || at('/') || at('%')) {
      final operator = tokens[pos++].text;
      left = _Binary(left, operator, _unary());
    }
    return left;
  }

  _Node _unary() {
    if (at('!') || at('-') || at('+')) {
      final operator = tokens[pos++].text;
      return _Unary(operator, _unary());
    }
    if (current.kind == _Kind.identifier && current.text == 'typeof') {
      next();
      return _Unary('typeof', _unary());
    }
    return _postfix();
  }

  _Node _postfix() {
    var node = _primary();
    while (true) {
      if (at('?.')) {
        next();
        if (at('(')) {
          node = _Call(node, _arguments(), optional: true);
          continue;
        }
        if (at('[')) {
          next();
          final index = expression();
          expect(']');
          node = _Member(node, index: index, optional: true);
          continue;
        }
        node = _Member(node, name: expectIdentifier(), optional: true);
        continue;
      }
      if (at('.')) {
        next();
        node = _Member(node, name: expectIdentifier());
        continue;
      }
      if (at('[')) {
        next();
        final index = expression();
        expect(']');
        node = _Member(node, index: index);
        continue;
      }
      if (at('(')) {
        node = _Call(node, _arguments());
        continue;
      }
      break;
    }
    return node;
  }

  List<_Node> _arguments() {
    expect('(');
    final args = <_Node>[];
    while (!at(')')) {
      if (at('...')) {
        next();
        args.add(_Spread(expression()));
      } else {
        args.add(expression());
      }
      if (at(',')) next();
    }
    expect(')');
    return args;
  }

  _Node _primary() {
    final token = current;
    switch (token.kind) {
      case _Kind.number:
        next();
        final value = num.tryParse(token.text);
        if (value == null) _fail('invalid number "${token.text}"');
        return _Literal(value);
      case _Kind.string:
        next();
        return _Literal(token.value);
      case _Kind.template:
        next();
        return _Template(_templateParts(token.text));
      case _Kind.identifier:
        next();
        if (at('=>')) return _function(token.text, null);
        switch (token.text) {
          case 'true':
            return const _Literal(true);
          case 'false':
            return const _Literal(false);
          case 'null':
            return const _Literal(null);
          case 'undefined':
            return const _Literal(null);
          default:
            return _Ident(token.text);
        }
      case _Kind.punct:
        if (token.text == '(') {
          next();
          final inner = expression();
          if (inner is _Ident && at(',')) {
            next();
            final index = expectIdentifier();
            expect(')');
            return _function(inner.name, index);
          }
          expect(')');
          return inner;
        }
        if (token.text == '[') {
          next();
          final elements = <_Node>[];
          while (!at(']')) {
            if (at('...')) {
              next();
              elements.add(_Spread(expression()));
            } else {
              elements.add(expression());
            }
            if (at(',')) next();
          }
          expect(']');
          return _Array(elements);
        }
        if (token.text == '{') {
          next();
          final entries = <(String?, _Node)>[];
          while (!at('}')) {
            if (at('...')) {
              next();
              entries.add((null, expression()));
            } else if (at('[')) {
              next();
              final key = expression();
              expect(']');
              expect(':');
              entries.add((null, _ComputedEntry(key, expression())));
            } else {
              final key = _objectKey();
              expect(':');
              entries.add((key, expression()));
            }
            if (at(',')) next();
          }
          expect('}');
          return _ObjectLiteral(entries);
        }
        break;
      case _Kind.end:
        break;
    }
    _fail('unexpected "${token.text}" in expression "$source"');
  }

  _Node _function(String item, String? index) {
    expect('=>');
    return _Function(item, index, expression());
  }

  String _objectKey() {
    final token = current;
    if (token.kind == _Kind.identifier ||
        token.kind == _Kind.number ||
        token.kind == _Kind.string) {
      next();
      return '${token.value ?? token.text}';
    }
    _fail('expected an object key but found "${token.text}"');
  }

  /// Splits `text ${expr} more` into literal text and parsed expressions.
  List<Object> _templateParts(String text) {
    final parts = <Object>[];
    final buffer = StringBuffer();
    var i = 0;
    while (i < text.length) {
      final char = text[i];
      if (char == '\\' && i + 1 < text.length) {
        buffer.write(char);
        buffer.write(text[i + 1]);
        i += 2;
        continue;
      }
      if (char == r'$' && i + 1 < text.length && text[i + 1] == '{') {
        final close = _substitutionEnd(text, i + 1);
        if (buffer.isNotEmpty) {
          parts.add(buffer.toString());
          buffer.clear();
        }
        parts.add(_parse(text.substring(i + 2, close)));
        i = close + 1;
        continue;
      }
      buffer.write(char);
      i++;
    }
    if (buffer.isNotEmpty) parts.add(buffer.toString());
    return parts;
  }
}

// ---------------------------------------------------------------------------
// Evaluation
// ---------------------------------------------------------------------------

class _Evaluator {
  _Evaluator(this.state, this.event);

  final Map<String, Object?> state;
  final Object? event;

  /// What the functions around [eval] are called with now.
  final Map<String?, Object?> _given = {};

  Object? eval(_Node node) {
    switch (node) {
      case _Literal(:final value):
        return value;
      case _Ident(:final name):
        if (name == r'$event') return event;
        if (_given.containsKey(name)) return _given[name];
        if (!state.containsKey(name)) {
          _fail('"$name" is not island state');
        }
        return state[name];
      case _Member(:final object, :final name, :final index, :final optional):
        final target = eval(object);
        // `a?.b` short-circuits: the property is not even read.
        if (optional && target == null) return null;
        return _member(target, index != null ? eval(index) : name);
      case _Call(:final callee, :final arguments):
        if (callee is! _Member) {
          _fail('only method calls are available in the browser runtime');
        }
        final target = eval(callee.object);
        if (target == null && _isOptional(node)) return null;
        final name = callee.name ?? '${eval(callee.index!)}';
        if (arguments case [_Function(:final item, :final index, :final body)]
            when target is List) {
          return callListMethod(target, name, (value, i) {
            _given[item] = value;
            _given[index] = i;
            return eval(body);
          });
        }
        return _invoke(target, name, [for (final arg in arguments) eval(arg)]);
      case _Binary(:final left, :final operator, :final right):
        final value = eval(left);
        // Short-circuit: the right side of `name && name.trim()` must not
        // even be evaluated when the left side already decides.
        return switch (operator) {
          '&&' => isTruthy(value) ? eval(right) : value,
          '||' => isTruthy(value) ? value : eval(right),
          '??' => value ?? eval(right),
          _ => _checked(() => binaryOperation(operator, value, eval(right))),
        };
      case _Unary(:final operator, :final operand):
        return unaryOperation(operator, eval(operand));
      case _Conditional(:final condition, :final consequent, :final alternate):
        return isTruthy(eval(condition)) ? eval(consequent) : eval(alternate);
      case _Array(:final elements):
        final out = <Object?>[];
        for (final element in elements) {
          if (element is _Spread) {
            final spread = eval(element.target);
            if (spread is List) {
              out.addAll(spread);
            } else if (spread != null) {
              out.add(spread);
            }
          } else {
            out.add(eval(element));
          }
        }
        return out;
      case _ComputedEntry(:final key, :final value):
        return <String, Object?>{'${eval(key)}': eval(value)};
      case _ObjectLiteral(:final entries):
        final out = <String, Object?>{};
        for (final (key, value) in entries) {
          if (key == null) {
            final spread = eval(value);
            if (spread is Map) {
              spread.forEach((k, v) => out['$k'] = v);
            }
          } else {
            out[key] = eval(value);
          }
        }
        return out;
      case _Template(:final parts):
        final buffer = StringBuffer();
        for (final part in parts) {
          buffer.write(
            part is String
                ? _unescapeTemplate(part)
                : stringify(eval(part as _Node)),
          );
        }
        return buffer.toString();
      case _Spread() || _Function():
        _fail('unexpected ... or => in an expression');
    }
  }

  /// Whether there is a `?.` in the chain [node] ends.
  static bool _isOptional(_Node node) => switch (node) {
    _Member(:final object, :final optional) => optional || _isOptional(object),
    _Call(:final callee, :final optional) => optional || _isOptional(callee),
    _ => false,
  };

  // -- members and methods --------------------------------------------------

  Object? _member(Object? object, Object? key) {
    if (object == null) return null;
    // Never let a binding reach into JavaScript internals: `constructor`,
    // `__proto__` and `prototype` have no meaning in the island subset.
    if (key is String && _blockedProperties.contains(key)) {
      _fail('"$key" is not available in the browser runtime');
    }
    if (object is Map) {
      final value = object[key];
      return value ?? object['$key'];
    }
    if (object is String) {
      if (key == 'length') return object.length;
      final index = listIndex(key);
      return index != null && index < object.length ? object[index] : null;
    }
    if (object is List) {
      if (key == 'length') return object.length;
      final index = listIndex(key);
      return index != null && index < object.length ? object[index] : null;
    }
    // Numbers, strings and booleans have no readable properties in the
    // subset — except `.value`, which unwraps a UICycle state cell
    // (`count.value` where the island state stores the raw value).
    if (key == 'value') return object;
    return null;
  }

  Object? _invoke(Object? target, String name, List<Object?> args) {
    final result = _checked(() => callMethod(target, name, args));
    if (identical(result, noSuchMethodResult)) {
      _fail(
        '"$name" is not available on ${_describe(target)} in the browser '
        'runtime',
      );
    }
    return result;
  }
}

T _checked<T>(T Function() work) {
  try {
    return work();
  } on ArgumentError catch (error) {
    _fail('${error.message}');
  }
}

// ---------------------------------------------------------------------------
// Names and texts
// ---------------------------------------------------------------------------

/// Properties no binding may read — they would expose the host JavaScript
/// object model instead of island state.
const Set<String> _blockedProperties = <String>{
  'constructor',
  'prototype',
  '__proto__',
};

String _describe(Object? value) => switch (value) {
  List() => 'a list',
  _ => typeName(value),
};

/// Template-literal text: only the escapes `printExpression` writes.
String _unescapeTemplate(String text) {
  if (!text.contains(r'\')) return text;
  final out = StringBuffer();
  var i = 0;
  while (i < text.length) {
    final char = text[i];
    if (char == '\\' && i + 1 < text.length) {
      out.write(text[i + 1]);
      i += 2;
      continue;
    }
    out.write(char);
    i++;
  }
  return out.toString();
}
