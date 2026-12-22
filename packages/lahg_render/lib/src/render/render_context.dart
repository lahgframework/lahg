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

import '../css/css_rules.dart';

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
  StateCell({required this.slot, required this.initial})
      : value = initial;

  /// Hook slot the state was declared in (`h0`, `h1`, ...). Replaced by the
  /// destructured binding name (`count`) when the declaration names it.
  final String slot;

  /// Name the island payload uses: the destructured variable name when known,
  /// otherwise [slot].
  String? name;

  final Object? initial;
  Object? value;

  /// The key used in `data-lahg-state` and every derived binding.
  String get key => name ?? slot;
}

/// `useMemo` / `useRef` storage of one component instance.
class HookSlot {
  HookSlot(this.deps, this.value);

  final List<Object?>? deps;
  final Object? value;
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

  /// `useMemo` / `useRef` storage, keyed by hook slot.
  final Map<String, HookSlot> slots = {};

  /// Child instance counters per component name, for deterministic keys.
  final Map<String, int> childCounts = {};

  /// The most recent `useState` call — used to pair a
  /// `const [value, set] = useState(...)` declaration with its cell.
  StateCell? lastCell;
  Object? lastSetter;

  /// Next hook slot of this instance.
  String nextSlot() => 'h${hookIndex++}';
}

/// A stateful component subtree inside one render.
///
/// The island owns the state that gets serialised into `data-lahg-state` and
/// is the scope every derived binding (`data-lahg-bind`, `data-lahg-update`)
/// resolves against.
class Island {
  Island(this.id, this.frame, {required this.decorateRoot});

  /// DOM id of the island (`island-1`, ...), unique within the render.
  final String id;

  /// Component instance whose `useState` calls created this island.
  final InstanceFrame frame;

  /// Whether the first host element rendered must carry the island marker
  /// (the component returned a single element). When `false` the output is
  /// wrapped instead, because a fragment has no element to decorate.
  final bool decorateRoot;

  /// Set once the marker has been written, so nested components never claim
  /// the root of an island that already has one.
  bool rootConsumed = false;

  /// Current state as a JSON-ready map (island id → state).
  Map<String, Object?> get state => <String, Object?>{
        for (final cell in frame.cells) cell.key: _jsonSafe(cell.value),
      };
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

  // -------------------------------------------------------------------------
  // Context API (`createContext` / `useContext` / `<X.Provider value>`)
  // -------------------------------------------------------------------------

  final Map<int, List<Object?>> _providers = <int, List<Object?>>{};

  void pushProvider(Context context, Object? value) {
    (_providers[context.id] ??= <Object?>[]).add(value);
  }

  void popProvider(Context context) {
    final stack = _providers[context.id];
    if (stack != null && stack.isNotEmpty) stack.removeLast();
  }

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
    if (_frames.isNotEmpty) _frames.removeLast();
  }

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
  Map<String, Map<String, Object?>> get islandState => <String, Map<String, Object?>>{
        for (final entry in islands.entries) entry.key: entry.value.state,
      };

  int _islandSeq = 0;

  /// Opens an island around the output of a stateful component.
  Island openIsland(InstanceFrame frame, {required bool decorateRoot}) {
    final created = Island('island-${++_islandSeq}', frame,
        decorateRoot: decorateRoot);
    _islandStack.add(created);
    islands[created.id] = created;
    return created;
  }

  /// Closes the innermost island; bindings written afterwards belong to the
  /// island that encloses it (if any).
  void closeIsland() {
    if (_islandStack.isNotEmpty) _islandStack.removeLast();
  }

  /// State keys of [island], for deciding whether an expression can be
  /// evaluated by the browser-side runtime.
  static Set<String> stateKeys(Island island) =>
      <String>{for (final cell in island.frame.cells) cell.key};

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
