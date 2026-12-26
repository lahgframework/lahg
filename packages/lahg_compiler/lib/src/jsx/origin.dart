/// Where the values inside a component come from.
///
/// The browser only knows the state of an island, while a component inside it
/// is written in terms of its props:
///
/// ```jsx
/// function Button({ busy, onClick, children }) {
///   return <button disabled={busy} onClick={onClick}>{children}</button>;
/// }
///
/// function Counter() {
///   const [count, setCount] = useState(0);
///   return <Button busy={count > 9} onClick={() => setCount(count + 1)}>+</Button>;
/// }
/// ```
///
/// While an island renders, every prop and local constant of the components
/// inside it remembers the expression it was given ([Origin]). A
/// [BindingResolver] follows those back until only state is left — `busy`
/// becomes `count > 9` — which is what the browser runtime can evaluate.
library;

import '../optimizer/constant_folding.dart';
import '../optimizer/rewriter.dart';
import '../render/render_context.dart';
import 'ast.dart';
import 'interpreter.dart';
import 'operators.dart';
import 'print.dart';

/// What is known about the value behind a name.
sealed class Origin {
  const Origin();
}

/// The value of [expression], read in [scope] while [island] rendered.
///
/// With [fallback], what a missing value is replaced by (read in
/// [fallbackScope]).
class ExpressionOrigin extends Origin {
  const ExpressionOrigin(
    this.expression,
    this.scope,
    this.island, {
    this.fallback,
    this.fallbackScope,
  });

  final Expression expression;
  final Scope scope;
  final Island? island;
  final Expression? fallback;
  final Scope? fallbackScope;
}

/// Props, or what `...rest` left of them: one origin per prop.
class PropsOrigin extends Origin {
  const PropsOrigin(this.props);

  final Map<String, Origin> props;
}

/// The event a handler receives.
class EventOrigin extends Origin {
  const EventOrigin();
}

/// A value that no state goes into: it stays what it was during the render.
class FixedOrigin extends Origin {
  const FixedOrigin();
}

/// A value that may depend on state in a way that cannot be followed.
class UnknownOrigin extends Origin {
  const UnknownOrigin();
}

/// The origin of what [binding] takes out of a pattern whose value has
/// [origin]; its default is read in [scope].
Origin originOfBinding(Binding binding, Origin origin, Scope scope) {
  final fallback = binding.defaultValue;
  final key = binding.key;
  switch (origin) {
    case PropsOrigin(:final props):
      if (binding.rest case final taken?) {
        return PropsOrigin({
          for (final prop in props.entries)
            if (!taken.contains(prop.key)) prop.key: prop.value,
        });
      }
      final prop = props[key];
      if (prop == null) return const FixedOrigin();
      if (fallback == null || prop is FixedOrigin) return prop;
      if (prop is! ExpressionOrigin || prop.fallback != null) {
        return const UnknownOrigin();
      }
      return ExpressionOrigin(
        prop.expression,
        prop.scope,
        prop.island,
        fallback: fallback,
        fallbackScope: scope,
      );
    case ExpressionOrigin(:final expression, scope: final from, :final island)
        when binding.rest == null && origin.fallback == null:
      return ExpressionOrigin(
        MemberExpression(
          expression,
          LiteralExpression(key ?? binding.index),
          computed: key == null,
        ),
        from,
        island,
        fallback: fallback,
        fallbackScope: scope,
      );
    default:
      return const UnknownOrigin();
  }
}

/// One attribute of a host element, with the scope its value is read in.
typedef ResolvedAttribute = ({String name, Expression? value, Scope scope});

/// One statement of an event handler, with the scope it runs in.
typedef HandlerStep = ({Expression expression, Scope scope});

class _Handler {
  const _Handler(this.params, this.body, this.scope);

  final List<Param> params;

  /// An [Expression], or the statements of a block.
  final Object body;
  final Scope scope;
}

/// Thrown inside the resolver for what the browser cannot evaluate.
class _Unresolvable implements Exception {
  const _Unresolvable();
}

/// Rewrites expressions of components in terms of the state of [island].
class BindingResolver {
  BindingResolver(this._evaluator, this._rc, this.island);

  final Evaluator _evaluator;
  final RenderContext _rc;
  final Island island;

  /// How deep handlers may call each other before it counts as recursion.
  static const _maxDepth = 8;

  Set<String> get _items => _rc.extraBindingKeys;

  /// [expression] with every name replaced by what it stands for, or `null`
  /// when something in it has no meaning outside the server.
  ///
  /// With [requireState], also `null` when nothing in it can change.
  Expression? resolve(
    Expression expression,
    Scope scope, {
    bool requireState = true,
  }) {
    if (requireState && expression is LiteralExpression) return null;
    // Most of what cannot be resolved is markup. Throwing for that, on every
    // render, takes longer than all the rest.
    if (!_isEvaluable(expression)) return null;
    final Expression resolved;
    try {
      _depth = 0;
      _replaced = false;
      resolved = _resolve(expression, scope);
    } on _Unresolvable {
      return null;
    }
    if (requireState && !_readsItself(resolved)) return null;
    return _replaced ? const ConstantFolding().expression(resolved) : resolved;
  }

  /// The props behind [expression] (`props`, `rest`), or `null`.
  PropsOrigin? propsOf(Expression expression, Scope scope) =>
      switch (_follow(expression, scope)) {
        final PropsOrigin origin => origin,
        _ => null,
      };

  int _depth = 0;

  /// Whether a name was replaced by something else.
  bool _replaced = false;

  // -------------------------------------------------------------------------
  // Names
  // -------------------------------------------------------------------------

  /// What [name] stands for in [scope]; `null` when it is a piece of state, or
  /// an item of the list being rendered.
  Origin? _originOf(String name, Scope scope) {
    final holder = scope.holderOf(name);
    final known = holder?.origins?[name];
    if (known != null) return known;
    if (island.stateKeys.contains(name) || _items.contains(name)) return null;
    if (holder?.given case final given? when given.containsKey(name)) {
      final expression = given[name];
      if (expression == null || !_expressionReads(expression, holder!)) {
        return const FixedOrigin();
      }
    }
    return holder != null && scope.isTracked
        ? const FixedOrigin()
        : const UnknownOrigin();
  }

  /// The origin of [expression] when it is a name, or a prop of one.
  Origin? _follow(Expression expression, Scope scope) {
    switch (expression) {
      case IdentifierExpression(:final name):
        return _originOf(name, scope);
      case MemberExpression(
        :final object,
        property: LiteralExpression(value: final String key),
        computed: false,
      ):
        if (_follow(object, scope) case PropsOrigin(:final props)) {
          return props[key] ?? const FixedOrigin();
        }
      default:
    }
    return const UnknownOrigin();
  }

  // -------------------------------------------------------------------------
  // Expressions
  // -------------------------------------------------------------------------

  Expression _resolve(Expression node, Scope scope) {
    switch (node) {
      case LiteralExpression():
        return node;
      case IdentifierExpression():
        final origin = _originOf(node.name, scope);
        return origin == null ? node : _value(origin, node, scope);
      case MemberExpression(:final object, :final property):
        final origin = _follow(node, scope);
        if (origin is! UnknownOrigin) return _value(origin!, node, scope);
        if (_isFixed(node, scope)) return _freeze(node, scope);
        return MemberExpression(
          _resolve(object, scope),
          node.computed ? _resolve(property, scope) : property,
          computed: node.computed,
          optional: node.optional,
          span: node.span,
        );
      case CallExpression(callee: MemberExpression callee):
        return CallExpression(
          MemberExpression(
            _resolve(callee.object, scope),
            callee.computed
                ? _resolve(callee.property, scope)
                : callee.property,
            computed: callee.computed,
            optional: callee.optional,
            span: callee.span,
          ),
          _all(node.arguments, scope),
          optional: node.optional,
          span: node.span,
        );
      case BinaryExpression(:final operator, :final left, :final right):
        return BinaryExpression(
          operator,
          _resolve(left, scope),
          _resolve(right, scope),
          span: node.span,
        );
      case LogicalExpression(:final operator, :final left, :final right):
        return LogicalExpression(
          operator,
          _resolve(left, scope),
          _resolve(right, scope),
          span: node.span,
        );
      case UnaryExpression(:final operator, :final operand):
        return UnaryExpression(
          operator,
          _resolve(operand, scope),
          span: node.span,
        );
      case ConditionalExpression():
        return ConditionalExpression(
          _resolve(node.condition, scope),
          _resolve(node.consequent, scope),
          _resolve(node.alternate, scope),
          span: node.span,
        );
      case ArrayExpression(:final elements):
        return ArrayExpression(_all(elements, scope), span: node.span);
      case ObjectExpression():
        return _object(node, scope);
      case ComputedPropertyExpression(:final key, :final value):
        final name = _resolve(key, scope);
        final entry = _resolve(value, scope);
        return name is LiteralExpression
            ? ObjectExpression({'${name.value}': entry}, span: node.span)
            : ComputedPropertyExpression(name, entry, span: node.span);
      case ObjectWithSpreads(:final object, :final spreads):
        return ObjectWithSpreads(
          _object(object, scope),
          _all(spreads, scope),
          span: node.span,
        );
      case TemplateExpression(:final parts):
        return TemplateExpression([
          for (final part in parts)
            part is Expression ? _resolve(part, scope) : part,
        ], span: node.span);
      case SpreadExpression(:final target):
        return SpreadExpression(_resolve(target, scope), span: node.span);
      default:
        // Free functions, assignments, arrow functions and markup.
        throw const _Unresolvable();
    }
  }

  List<Expression> _all(List<Expression> nodes, Scope scope) => [
    for (final node in nodes) _resolve(node, scope),
  ];

  ObjectExpression _object(ObjectExpression node, Scope scope) =>
      ObjectExpression({
        for (final MapEntry(:key, :value) in node.properties.entries)
          key: _resolve(value, scope),
      }, span: node.span);

  /// [node], whose value has [origin], in terms of the state.
  Expression _value(Origin origin, Expression node, Scope scope) {
    _replaced = true;
    switch (origin) {
      case EventOrigin():
        return const IdentifierExpression(r'$event');
      case FixedOrigin():
        return _freeze(node, scope);
      case ExpressionOrigin(island: final from) when !identical(from, island):
        // State of the island around this one, which knows it only as the
        // value it was rendered with.
        if (_items.isNotEmpty) throw const _Unresolvable();
        return _freeze(node, scope);
      case ExpressionOrigin():
        if (!_reads(origin)) return _freeze(node, scope);
        if (++_depth > 200) throw const _Unresolvable();
        final value = _resolve(origin.expression, origin.scope);
        final fallback = origin.fallback;
        return fallback == null
            ? value
            : LogicalExpression(
                '??',
                value,
                _resolve(fallback, origin.fallbackScope!),
              );
      case PropsOrigin():
      case UnknownOrigin():
        throw const _Unresolvable();
    }
  }

  /// The value [node] has during this render, written as a literal.
  Expression _freeze(Expression node, Scope scope) {
    _replaced = true;
    final Object? value;
    try {
      value = _evaluator.evalExpr(node, scope, _rc);
    } on LahgException {
      return const LiteralExpression(null); // a property of a missing value
    }
    return switch (value) {
      null || bool() || String() => LiteralExpression(value),
      num() when value.isFinite => LiteralExpression(value),
      _ => throw const _Unresolvable(),
    };
  }

  // -------------------------------------------------------------------------
  // What depends on state
  // -------------------------------------------------------------------------

  /// Whether [resolved], an expression in terms of the state, reads any.
  bool _readsItself(Expression resolved) =>
      _collected(resolved).any((name) => name != r'$event');

  /// Whether no state goes into the value of [expression].
  bool isFixed(Expression expression, Scope scope) =>
      !_expressionReads(expression, scope);

  /// Whether [node] is a name, or a property of one, that no state goes into.
  bool _isFixed(Expression node, Scope scope) => switch (node) {
    IdentifierExpression(:final name) => switch (_originOf(name, scope)) {
      FixedOrigin() => true,
      final ExpressionOrigin origin => !_reads(origin),
      PropsOrigin() || EventOrigin() || UnknownOrigin() || null => false,
    },
    MemberExpression(:final object, :final property, :final computed) =>
      (_isFixed(object, scope) ||
              switch (_follow(node, scope)) {
                FixedOrigin() => true,
                final ExpressionOrigin origin => !_reads(origin),
                _ => false,
              }) &&
          (!computed ||
              property is LiteralExpression ||
              _isFixed(property, scope)),
    _ => false,
  };

  /// Whether state, or an item of a list, goes into [origin].
  bool _reads(Origin origin) => switch (origin) {
    FixedOrigin() => false,
    EventOrigin() || UnknownOrigin() => true,
    PropsOrigin(:final props) => props.values.any(_reads),
    ExpressionOrigin() when !identical(origin.island, island) =>
      _items.isNotEmpty,
    ExpressionOrigin(:final expression, :final scope, :final fallback) =>
      _expressionReads(expression, scope) ||
          (fallback != null &&
              _expressionReads(fallback, origin.fallbackScope!)),
  };

  bool _expressionReads(Expression expression, Scope scope) {
    if (expression is MemberExpression) {
      final origin = _follow(expression, scope);
      if (origin != null && origin is! UnknownOrigin) return _reads(origin);
    }
    for (final name in _identifiers(expression)) {
      // What a provider holds may be state.
      if (name == 'useContext') return true;
      final holder = scope.holderOf(name);
      if (holder == null) {
        if (island.stateKeys.contains(name) || _items.contains(name)) {
          return true;
        }
        continue; // a builtin
      }
      final origin = _originOf(name, scope);
      if (origin == null || origin is! FixedOrigin && _reads(origin)) {
        return true;
      }
      // A function of a module sees its arguments only; one written inside a
      // component may read anything around it.
      final value = holder.lookup(name);
      if (value is FunctionClosure && value.scope.parent != null) return true;
    }
    return false;
  }

  // -------------------------------------------------------------------------
  // Attributes
  // -------------------------------------------------------------------------

  /// The attributes of [node] with those that arrived through `{...props}`,
  /// later ones in place of earlier ones.
  List<ResolvedAttribute> attributesOf(JsxElementNode node, Scope scope) {
    List<ResolvedAttribute> written() => [
      for (final attribute in node.attributes)
        if (attribute case JsxNameAttribute(:final name, :final value))
          (name: name, value: value, scope: scope),
    ];
    if (!node.attributes.any((a) => a is JsxSpreadAttributeNode)) {
      return written();
    }
    final byName = <String, ResolvedAttribute>{};
    for (final attribute in node.attributes) {
      switch (attribute) {
        case JsxNameAttribute(:final name, :final value):
          byName[name] = (name: name, value: value, scope: scope);
        case JsxSpreadAttributeNode(:final expression):
          if (_follow(expression, scope) case PropsOrigin(:final props)) {
            for (final name in props.keys) {
              byName[name] = (
                name: name,
                value: MemberExpression(expression, LiteralExpression(name)),
                scope: scope,
              );
            }
          }
      }
    }
    return byName.values.toList();
  }

  // -------------------------------------------------------------------------
  // Event handlers
  // -------------------------------------------------------------------------

  /// What [handler] does, one entry per statement. A call of another handler
  /// — `onSearch(query)`, with `onSearch` a prop — is replaced by what that
  /// one does.
  ///
  /// `null` when it is no function written in a module, or does more than
  /// evaluate expressions one after the other.
  List<HandlerStep>? stepsOf(Expression? handler, Scope scope) {
    if (handler == null) return null;
    final found = _handler(handler, scope);
    if (found == null) return null;
    final local = _enter(found, [const EventOrigin()], fixed: false);
    return _steps(found, local, 0);
  }

  /// Whether [handler] is a function that belongs to another island, whose
  /// state cannot be reached from this one.
  bool isForeign(Expression? handler, Scope scope) {
    if (handler == null) return false;
    return switch (_follow(handler, scope)) {
      ExpressionOrigin(island: final from, :final expression, :final scope) =>
        !identical(from, island)
            ? _evaluator.isCallable(_try(expression, scope))
            : isForeign(expression, scope),
      _ => false,
    };
  }

  /// Whether [handler] is meant to do something in the browser: change the
  /// state of the island or call the server, however it is written, itself or
  /// through a function it calls.
  bool hasEffect(Expression? handler, Scope scope, [int depth = 0]) {
    if (handler == null) return false;
    if (setterCell(handler, scope) != null) return true;
    if (handler case IdentifierExpression(name: 'rpc' || 'service')) {
      return scope.lookup(handler.name) == null;
    }
    final found = _handler(handler, scope);
    if (found == null || depth >= _maxDepth) return false;
    bool inside(Object node) =>
        (node is IdentifierExpression || node is MemberExpression) &&
            hasEffect(node as Expression, found.scope, depth + 1) ||
        childrenOf(node).any(inside);
    return switch (found.body) {
      final Expression body => inside(body),
      final body => (body as List<Statement>).any(inside),
    };
  }

  List<HandlerStep>? _steps(_Handler handler, Scope scope, int depth) {
    if (handler.body case final Expression body) {
      return _step(body, scope, depth);
    }
    final steps = <HandlerStep>[];
    for (final statement in handler.body as List<Statement>) {
      if (statement is! ExpressionStatement) return null;
      steps.addAll(_step(statement.expression, scope, depth));
    }
    return steps;
  }

  List<HandlerStep> _step(Expression node, Scope scope, int depth) {
    switch (node) {
      // `onChange && onChange(value)`
      case LogicalExpression(operator: '&&', :final left, :final right)
          when _isKnown(left, scope):
        return isTruthy(_try(left, scope))
            ? _step(right, scope, depth)
            : const [];
      case CallExpression(:final callee, :final arguments):
        if (setterCell(callee, scope) != null || depth >= _maxDepth) break;
        if (node.optional &&
            _isKnown(callee, scope) &&
            _try(callee, scope) == null) {
          return const [];
        }
        final called = _handler(callee, scope);
        if (called == null) break;
        final local = _enter(called, [
          for (final argument in arguments)
            argument is SpreadExpression || _calls(argument, scope)
                ? const UnknownOrigin()
                : ExpressionOrigin(argument, scope, island),
        ], fixed: scope.isTracked);
        final steps = _steps(called, local, depth + 1);
        if (steps != null) return steps;
      default:
    }
    return [(expression: node, scope: scope)];
  }

  /// Whether [node] names a function, or a value no state goes into.
  bool _isKnown(Expression node, Scope scope) =>
      _isFixed(node, scope) ||
      _handler(node, scope) != null ||
      setterCell(node, scope) != null;

  _Handler? _handler(Expression node, Scope scope) {
    if (node is ArrowFunctionExpression) {
      return _Handler(node.params, node.body, scope);
    }
    if (node is! IdentifierExpression && node is! MemberExpression) return null;
    switch (_follow(node, scope)) {
      case ExpressionOrigin(
        island: final from,
        :final expression,
        scope: final origin,
        :final fallback,
        :final fallbackScope,
      ):
        if (!identical(from, island)) return null;
        final given = _handler(expression, origin);
        if (given != null || fallback == null) return given;
        return _handler(fallback, fallbackScope!);
      case EventOrigin() || PropsOrigin():
        return null;
      case FixedOrigin() || UnknownOrigin() || null:
        if (node is MemberExpression && !_isFixed(node, scope)) return null;
        final value = _try(node, scope);
        return value is FunctionClosure
            ? _Handler(value.params, value.body, value.scope)
            : null;
    }
  }

  /// The scope the body of [handler] runs in when called with [arguments].
  Scope _enter(
    _Handler handler,
    List<Origin> arguments, {
    required bool fixed,
  }) {
    final local = Scope(handler.scope);
    final origins = local.origins = <String, Origin>{};
    for (final param in handler.params) {
      final origin = param.destructured || param.rest
          ? const UnknownOrigin()
          : param.argIndex < arguments.length
          ? arguments[param.argIndex]
          : fixed
          ? const FixedOrigin()
          : const UnknownOrigin();
      origins[param.name] = origin;
      local.define(
        param.name,
        origin is ExpressionOrigin && !_reads(origin)
            ? _try(origin.expression, origin.scope)
            : null,
      );
    }
    return local;
  }

  /// Whether evaluating [argument] calls a function, whose result is only
  /// known once the event happens.
  bool _calls(Expression argument, Scope scope) =>
      argument is! IdentifierExpression &&
      argument is! MemberExpression &&
      argument is! ArrowFunctionExpression &&
      _identifiers(argument).any(
        (name) =>
            _evaluator.isCallable(_try(IdentifierExpression(name), scope)),
      );

  /// The state cell [callee] writes to, when it is one of its setters.
  StateCell? setterCell(Expression callee, Scope scope) {
    if (callee is! IdentifierExpression && callee is! MemberExpression) {
      return null;
    }
    // `count.set`, the setter of a UICycle state.
    if (callee case MemberExpression(
      :final object,
      property: LiteralExpression(value: 'set'),
      computed: false,
    )) {
      final key = stateKey(object, scope);
      if (key != null) {
        return island.frame.cells.where((cell) => cell.key == key).firstOrNull;
      }
    }
    final origin = _follow(callee, scope);
    if (origin is ExpressionOrigin) {
      if (!identical(origin.island, island)) return null;
      return setterCell(origin.expression, origin.scope);
    }
    if (origin is EventOrigin || origin is PropsOrigin) return null;
    if (callee is! IdentifierExpression) return null;
    final value = scope.lookup(callee.name);
    return value == null ? null : RenderContext.cellOfSetter(island, value);
  }

  /// The state key [node] is another name of, or `null`.
  String? stateKey(Expression node, Scope scope) {
    if (node is! IdentifierExpression && node is! MemberExpression) return null;
    try {
      _depth = 0;
      final resolved = _resolve(node, scope);
      return resolved is IdentifierExpression &&
              island.stateKeys.contains(resolved.name)
          ? resolved.name
          : null;
    } on _Unresolvable {
      return null;
    }
  }

  Object? _try(Expression node, Scope scope) {
    try {
      return _evaluator.evalExpr(node, scope, _rc);
    } on LahgException {
      return null;
    }
  }

  /// The names [expression], a part of a module, reads.
  static Set<String> _identifiers(Expression expression) =>
      _names[expression] ??= _collected(expression);

  static Set<String> _collected(Expression expression) {
    final names = <String>{};
    collectIdentifiers(expression, names);
    return names;
  }

  /// Whether [_resolve] knows [node] and everything in it: whether it can be
  /// an expression for the browser at all, whatever its names stand for.
  static bool _isEvaluable(Expression node) =>
      _evaluable[node] ??= switch (node) {
        LiteralExpression() || IdentifierExpression() => true,
        CallExpression(:final callee) when callee is! MemberExpression => false,
        CallExpression() ||
        MemberExpression() ||
        BinaryExpression() ||
        LogicalExpression() ||
        UnaryExpression() ||
        ConditionalExpression() ||
        ArrayExpression() ||
        ObjectExpression() ||
        ObjectWithSpreads() ||
        ComputedPropertyExpression() ||
        TemplateExpression() ||
        SpreadExpression() => childrenOf(
          node,
        ).every((child) => child is! Expression || _isEvaluable(child)),
        _ => false,
      };

  // Modules are parsed once and rendered often.
  static final Expando<Set<String>> _names = Expando('names');
  static final Expando<bool> _evaluable = Expando('evaluable');
}
