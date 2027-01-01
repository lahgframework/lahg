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
/// While a component runs, every prop and local constant remembers the
/// expression it was given ([Origin]), and every state variable its cell. A
/// [BindingResolver] follows those back until only state is left — `busy`
/// becomes `count > 9` — which is what the browser runtime can evaluate.
library;

import 'package:lahg_dom/lahg_dom.dart';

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

/// A piece of state.
class StateOrigin extends Origin {
  const StateOrigin(this.cell);

  /// What a variable holds that was given what a call for [cell] returned.
  factory StateOrigin.of(StateCell cell) =>
      cell.isCycle ? CycleStateOrigin(cell) : StateOrigin(cell);

  final StateCell cell;
}

/// The object `cycle.state()` returns. The browser has no such object, only
/// what the [cell] holds: the `value` of it.
class CycleStateOrigin extends StateOrigin {
  const CycleStateOrigin(super.cell);
}

/// The value of [expression], read in [scope].
///
/// With [fallback], what a missing value is replaced by (read in
/// [fallbackScope]).
class ExpressionOrigin extends Origin {
  const ExpressionOrigin(
    this.expression,
    this.scope, {
    this.fallback,
    this.fallbackScope,
  });

  final Expression expression;
  final Scope scope;
  final Expression? fallback;
  final Scope? fallbackScope;
}

/// Props, or what `...rest` left of them: one origin per prop.
class PropsOrigin extends Origin {
  const PropsOrigin(this.props);

  final Map<String, Origin> props;
}

/// A list of known length, such as the pair `useState` returns.
class TupleOrigin extends Origin {
  const TupleOrigin(this.items);

  final List<Origin> items;
}

/// The event a handler receives.
class EventOrigin extends Origin {
  const EventOrigin();
}

/// A value that is only there while a handler runs: a constant or variable
/// declared in it. The browser keeps it under [name].
class HeldOrigin extends Origin {
  const HeldOrigin(this.name);

  final String name;
}

/// An item of a list, or its index, that belongs to an island around the one
/// being rendered: [name] there.
class LinkedOrigin extends Origin {
  const LinkedOrigin(this.name, this.owner);

  final String name;
  final Island owner;
}

/// The `cycle` of a component.
class CycleOrigin extends Origin {
  const CycleOrigin(this.cycle);

  final UICycle cycle;
}

/// `cycle.window`, whose values are state.
class WindowOrigin extends Origin {
  const WindowOrigin(this.window);

  final CycleWindow window;
}

/// The origin of property [key] of something with [origin], when that is
/// `cycle` or its window.
Origin? _memberOfCycle(Origin origin, Object? key) => switch (origin) {
  CycleOrigin(:final cycle) =>
    key == 'window' ? WindowOrigin(cycle.window) : const FixedOrigin(),
  WindowOrigin(:final window) =>
    windowValues.containsKey(key)
        ? StateOrigin(window.cell('$key'))
        : const FixedOrigin(),
  _ => null,
};

/// A value that no state goes into: it stays what it was during the render.
class FixedOrigin extends Origin {
  const FixedOrigin();
}

/// A value made of [parts] in a way that is not followed, such as a variable
/// that was assigned to. As long as no state goes into them it is fixed.
class MixedOrigin extends Origin {
  const MixedOrigin(this.parts);

  final List<Origin> parts;
}

/// A value that may depend on state in a way that cannot be followed.
class UnknownOrigin extends Origin {
  const UnknownOrigin();
}

/// The origin of [expression] in [scope] when it is a name, a property of
/// something known, or the call of a hook; else [UnknownOrigin].
Origin follow(Expression expression, Scope scope) {
  switch (expression) {
    case IdentifierExpression(:final name):
      return scope.holderOf(name)?.originOf(name) ?? const UnknownOrigin();
    case CallExpression():
      return scope.originOfCall(expression) ?? const UnknownOrigin();
    case MemberExpression(
      :final object,
      property: LiteralExpression(value: final Object key),
    ):
      return _memberOf(object, scope, key);
    default:
      return const UnknownOrigin();
  }
}

/// [origin], or what it is only another name of.
Origin settle(Origin origin) {
  var current = origin;
  while (current is ExpressionOrigin && current.fallback == null) {
    final next = follow(current.expression, current.scope);
    if (next is UnknownOrigin) break;
    current = next;
  }
  return current;
}

/// The origin of property or item [key] of what [object] gives in [scope].
Origin _memberOf(Expression object, Scope scope, Object key) {
  switch (object) {
    case ObjectExpression(:final properties):
      final value = properties['$key'];
      return value == null
          ? const FixedOrigin()
          : ExpressionOrigin(value, scope);
    case ObjectWithSpreads(object: ObjectExpression(:final properties)):
      final value = properties['$key'];
      return value == null
          ? const UnknownOrigin()
          : ExpressionOrigin(value, scope);
    case ArrayExpression(:final elements)
        when key is int &&
            key >= 0 &&
            !elements.take(key + 1).any((e) => e is SpreadExpression):
      return key < elements.length
          ? ExpressionOrigin(elements[key], scope)
          : const FixedOrigin();
    case IdentifierExpression() || MemberExpression() || CallExpression():
      return switch (follow(object, scope)) {
        PropsOrigin(:final props) => props['$key'] ?? const FixedOrigin(),
        TupleOrigin(:final items) when key is int && key >= 0 =>
          key < items.length ? items[key] : const FixedOrigin(),
        CycleStateOrigin(:final cell) when key == 'value' => StateOrigin(cell),
        ExpressionOrigin(
          fallback: null,
          :final expression,
          scope: final from,
        ) =>
          _memberOf(expression, from, key),
        FixedOrigin() => const FixedOrigin(),
        final origin => _memberOfCycle(origin, key) ?? const UnknownOrigin(),
      };
    default:
      return const UnknownOrigin();
  }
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
        fallback: fallback,
        fallbackScope: scope,
      );
    case TupleOrigin(:final items) when binding.rest == null:
      final index = binding.index ?? 0;
      return fallback == null && index < items.length
          ? items[index]
          : MixedOrigin(items);
    case ExpressionOrigin(:final expression, scope: final from)
        when binding.rest == null && origin.fallback == null:
      final member = MemberExpression(
        expression,
        LiteralExpression(key ?? binding.index),
        computed: key == null,
      );
      final known = follow(member, from);
      if (known is! UnknownOrigin && fallback == null) return known;
      return ExpressionOrigin(
        member,
        from,
        fallback: fallback,
        fallbackScope: scope,
      );
    case StateOrigin(:final cell) when binding.rest == null:
      final names = Scope()
        ..define('state', cell.value)
        ..origins = {'state': origin};
      return originOfBinding(
        binding,
        ExpressionOrigin(const IdentifierExpression('state'), names),
        scope,
      );
    case FixedOrigin():
      return origin;
    case CycleOrigin() || WindowOrigin()
        when binding.rest == null && fallback == null:
      return _memberOfCycle(origin, key)!;
    default:
      return MixedOrigin([origin]);
  }
}

/// One attribute of a host element, with the scope its value is read in.
typedef ResolvedAttribute = ({String name, Expression? value, Scope scope});

/// A `cycle.action()` and, of `action.of(key)`, the key, read in [scope].
typedef ResolvedAction = ({StateCell cell, Expression? key, Scope scope});

/// An element that [BindingResolver.elementBy] found: [at] is what its `ref`
/// is called, or `$target` or `$current` for those of an event, and [selector],
/// read in [scope], finds one inside of it.
typedef ResolvedElement = ({String at, Expression? selector, Scope scope});

/// What `tasks.view({ … })` shows for a status: [body] when [test] holds, both
/// read in [scope].
typedef ViewCase = ({Expression test, Expression body, Scope scope});

/// One statement of an event handler, with the scope it runs in.
typedef HandlerStep = ({Expression expression, Scope scope});

/// A part of a handler that does more than one thing after the other.
sealed class HandlerNode {
  const HandlerNode();
}

/// An expression that is evaluated for what it does.
class DoNode extends HandlerNode {
  const DoNode(this.step);

  final HandlerStep step;
}

/// Keeps [value], read in [scope], under [name] until the handler ends.
class HoldNode extends HandlerNode {
  const HoldNode(this.name, this.value, this.scope);

  final String name;
  final Expression value;
  final Scope scope;
}

/// [then] when [test], read in [scope], holds, and [otherwise] when not.
class ChoiceNode extends HandlerNode {
  const ChoiceNode(this.test, this.scope, this.then, this.otherwise);

  final Expression test;
  final Scope scope;
  final List<HandlerNode> then;
  final List<HandlerNode> otherwise;
}

/// What a function does that the handler calls, and that may return early.
class CalledNode extends HandlerNode {
  const CalledNode(this.nodes);

  final List<HandlerNode> nodes;
}

/// `return`
class StopNode extends HandlerNode {
  const StopNode();
}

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

/// What `target operator value` assigns: `count *= a + b` gives
/// `count * (a + b)`.
Expression valueAssigned(String operator, Expression target, Expression value) {
  final binary = operator.substring(0, operator.length - 1);
  return switch (operator) {
    '=' => value,
    '&&=' || '||=' || '??=' => LogicalExpression(binary, target, value),
    _ => BinaryExpression(binary, target, value),
  };
}

/// Rewrites expressions of components in terms of the state of [island].
class BindingResolver {
  BindingResolver(this._evaluator, this._rc, this.island);

  final Evaluator _evaluator;
  final RenderContext _rc;
  final Island island;

  /// How deep handlers may call each other before it counts as recursion.
  static const _maxDepth = 8;

  /// [expression] with every name replaced by what it stands for, or `null`
  /// when something in it has no meaning outside the server.
  ///
  /// With [requireState], also `null` when nothing in it can change. With
  /// [isNewState], the result becomes state, and with [isStyle] it is a
  /// style. The page holds all of either anyway: only then may the result
  /// include whole objects and lists.
  Expression? resolve(
    Expression expression,
    Scope scope, {
    bool requireState = true,
    bool isNewState = false,
    bool isStyle = false,
  }) {
    if (requireState && expression is LiteralExpression) return null;
    // Most of what cannot be resolved is markup. Throwing for that, on every
    // render, takes longer than all the rest.
    if (!_isEvaluable(expression)) return null;
    final Expression resolved;
    try {
      _depth = 0;
      _replaced = false;
      _wholeValues = isNewState || isStyle;
      withoutValue = null;
      resolved = _resolve(expression, scope);
    } on _Unresolvable {
      return null;
    } finally {
      _wholeValues = false;
    }
    if (requireState) {
      // Only what is part of a module comes up again.
      final names = identical(resolved, expression)
          ? _identifiers(resolved)
          : _collected(resolved);
      if (!names.any((name) => name != r'$event' && name != 'Math')) {
        return null;
      }
    }
    return _replaced ? const ConstantFolding().expression(resolved) : resolved;
  }

  /// [resolved], which [resolve] gave for [written], as source. It is the same
  /// every time when nothing in [written] had to be replaced.
  static String? printed(Expression resolved, Expression written) =>
      identical(resolved, written)
      ? _sources[written] ??= printExpression(written)
      : printExpression(resolved);

  /// The props behind [expression] (`props`, `rest`), or `null`.
  static PropsOrigin? propsOf(Expression expression, Scope scope) =>
      switch (follow(expression, scope)) {
        final PropsOrigin origin => origin,
        _ => null,
      };

  /// [expression] and its scope or, when it is the name of markup that was
  /// put into a constant, that markup.
  static (Expression, Scope) unfold(Expression expression, Scope scope) {
    if (expression is! IdentifierExpression &&
        expression is! MemberExpression) {
      return (expression, scope);
    }
    return switch (settle(follow(expression, scope))) {
      ExpressionOrigin(fallback: null, expression: final given, scope: final at)
          when _givesMarkup(given) =>
        (given, at),
      _ => (expression, scope),
    };
  }

  /// Whether [node] is markup, or chooses or repeats some.
  static bool _givesMarkup(Expression node) => switch (node) {
    JsxExpression() => true,
    ConditionalExpression(:final consequent, :final alternate) =>
      _givesMarkup(consequent) || _givesMarkup(alternate),
    LogicalExpression(:final left, :final right) =>
      _givesMarkup(left) || _givesMarkup(right),
    CallExpression(arguments: [ObjectExpression(:final properties)])
        when isView(node) =>
      properties.values.any(
        (shown) => switch (shown) {
          ArrowFunctionExpression(body: final Expression body) => _givesMarkup(
            body,
          ),
          ArrowFunctionExpression(
            body: [..., ReturnStatement(:final expression?)],
          ) =>
            _givesMarkup(expression),
          // Most likely a function that gives some.
          IdentifierExpression() => true,
          _ => _givesMarkup(shown),
        },
      ),
    CallExpression(
      callee: MemberExpression(property: LiteralExpression(value: 'map')),
      arguments: [ArrowFunctionExpression(:final body), ...],
    ) =>
      switch (body) {
        final Expression body => _givesMarkup(body),
        [..., ReturnStatement(:final expression?)] => _givesMarkup(expression),
        _ => false,
      },
    _ => false,
  };

  int _depth = 0;

  /// Whether a name was replaced by something else.
  bool _replaced = false;

  /// What of the expression [resolve] saw last is the object of a
  /// `cycle.state()`, where the `value` of it was meant.
  Expression? withoutValue;

  // -------------------------------------------------------------------------
  // Names
  // -------------------------------------------------------------------------

  /// What [name] stands for in [scope]; `null` when it is an item of the list
  /// being rendered, which the browser knows by that name.
  Origin? _originOf(String name, Scope scope) {
    final holder = scope.holderOf(name);
    if (holder == null) {
      // Known by its key only, without a declaration.
      return island.stateKeys.contains(name) ? null : const UnknownOrigin();
    }
    final known = holder.origins?[name];
    if (known != null) return known;
    if (_rc.items[name] case (:final row, island: final from)
        when identical(row, holder)) {
      return identical(from, island) ? null : LinkedOrigin(name, from);
    }
    return scope.isTracked ? const FixedOrigin() : const UnknownOrigin();
  }

  /// [follow], for names that have no origin of their own too.
  Origin? _follow(Expression expression, Scope scope) =>
      expression is IdentifierExpression
      ? _originOf(expression.name, scope)
      : follow(expression, scope);

  bool _isOwn(StateCell cell) => island.frame.cells.contains(cell);

  /// The name under which the browser has [cell] in this island: its key, or
  /// that of the link to the island around this one that has it. `null` when
  /// none of them does.
  String? keyOf(StateCell cell) => _isOwn(cell)
      ? cell.key
      : _rc.linkTo(island, cell.key, cell, (from) {
          return from.frame.cells.contains(cell);
        });

  /// Whether a row of a list of this island has the name [key].
  bool _isHidden(String key) => identical(_rc.items[key]?.island, island);

  // -------------------------------------------------------------------------
  // Expressions
  // -------------------------------------------------------------------------

  Expression _resolve(Expression node, Scope scope) {
    switch (node) {
      case LiteralExpression():
        return node;
      case IdentifierExpression():
        final origin = _originOf(node.name, scope);
        // State under its own name is what it was.
        if (origin case StateOrigin(:final cell)
            when cell.key == node.name &&
                _isOwn(cell) &&
                !_isHidden(node.name)) {
          if (origin is CycleStateOrigin) withoutValue ??= node;
          return node;
        }
        return origin == null ? node : _value(origin, node, scope);
      case MemberExpression(:final object, :final property):
        if (_elementValue(node, scope) case final element?) {
          return _read(
            element,
            (property as LiteralExpression).value! as String,
            node,
          );
        }
        final origin = _follow(node, scope);
        if (origin is! UnknownOrigin) return _value(origin!, node, scope);
        if (_isFixed(node, scope)) return _freeze(node, scope);
        final target = _partly(object, scope);
        final key = node.computed ? _partly(property, scope) : property;
        // `{type: 'add'}.type`, what a reducer asks its action for.
        if (target is ObjectExpression && key is LiteralExpression) {
          _replaced = true;
          return target.properties['${key.value}'] ??
              const LiteralExpression(null);
        }
        // The browser has the status of a query or an action, not what is
        // derived from it.
        if (key
            case LiteralExpression(
              value: final String asked &&
                  ('isIdle' || 'isBusy' || 'isSuccess' || 'isError'),
            )
            when hasStatus(target)) {
          _replaced = true;
          final status = MemberExpression(
            target,
            const LiteralExpression('status'),
          );
          return BinaryExpression(
            '===',
            // A row whose action never ran has none.
            asked == 'isIdle' && target is MemberExpression
                ? LogicalExpression(
                    '??',
                    status,
                    const LiteralExpression('idle'),
                  )
                : status,
            LiteralExpression(asked.substring(2).toLowerCase()),
          );
        }
        if (identical(target, object) && identical(key, property)) return node;
        return MemberExpression(
          target,
          key,
          computed: node.computed,
          optional: node.optional,
          span: node.span,
        );
      case CallExpression() when scope.originOfCall(node) != null:
        return _value(scope.originOfCall(node)!, node, scope);
      // `finish.of(task.id)`: the browser keeps one state for each key.
      case CallExpression(
            callee: MemberExpression(
              :final object,
              property: LiteralExpression(value: 'of'),
              computed: false,
            ),
            arguments: [final key],
          )
          when cellOf(object, scope)?.action != null:
        _replaced = true;
        return MemberExpression(
          MemberExpression(
            _partly(object, scope),
            const LiteralExpression('of'),
          ),
          _partly(key, scope),
          computed: true,
        );
      case CallExpression() when _isQuestion(node, scope):
        return _ask(node, scope);
      case CallExpression(arguments: [ObjectExpression()]) when isView(node):
        final cases = _evaluator.viewCases(node, scope, _rc);
        if (cases == null) throw const _Unresolvable();
        _replaced = true;
        Expression shown = const LiteralExpression(null);
        for (final ViewCase(:test, :body, scope: at) in cases.reversed) {
          shown = ConditionalExpression(
            _resolve(test, at),
            _resolve(body, at),
            shown,
          );
        }
        return shown;
      case CallExpression(:final callee) when _isMath(callee, scope):
        return CallExpression(
          callee,
          _all(node.arguments, scope),
          span: node.span,
        );
      case CallExpression(callee: MemberExpression callee):
        // Written into the page, it would fail once somebody clicks.
        if (callee
            case MemberExpression(
              property: LiteralExpression(:final value),
              computed: false,
              optional: false,
            )
            when !node.optional && !isMethodName('$value')) {
          throw const _Unresolvable();
        }
        final function = _isListCall(node)
            ? _handler(node.arguments.single, scope)
            : null;
        return CallExpression(
          MemberExpression(
            _partly(callee.object, scope),
            callee.computed
                ? _resolve(callee.property, scope)
                : callee.property,
            computed: callee.computed,
            optional: callee.optional,
            span: callee.span,
          ),
          function == null
              ? _all(node.arguments, scope)
              : [_listFunction(function)],
          optional: node.optional,
          span: node.span,
        );
      case BinaryExpression(:final operator, :final left, :final right):
        final first = _resolve(left, scope);
        final second = _resolve(right, scope);
        return identical(first, left) && identical(second, right)
            ? node
            : BinaryExpression(operator, first, second, span: node.span);
      case LogicalExpression(:final operator, :final left, :final right):
        final first = _resolve(left, scope);
        final second = _resolve(right, scope);
        return identical(first, left) && identical(second, right)
            ? node
            : LogicalExpression(operator, first, second, span: node.span);
      case UnaryExpression(:final operator, :final operand):
        final value = _resolve(operand, scope);
        return identical(value, operand)
            ? node
            : UnaryExpression(operator, value, span: node.span);
      case ConditionalExpression():
        final condition = _resolve(node.condition, scope);
        final consequent = _resolve(node.consequent, scope);
        final alternate = _resolve(node.alternate, scope);
        return identical(condition, node.condition) &&
                identical(consequent, node.consequent) &&
                identical(alternate, node.alternate)
            ? node
            : ConditionalExpression(
                condition,
                consequent,
                alternate,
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

  /// Whether [node] is `tasks.view({ … })`, whatever `tasks` is.
  static bool isView(Expression node) => switch (node) {
    CallExpression(
      callee: MemberExpression(
        property: LiteralExpression(value: 'view'),
        computed: false,
      ),
      arguments: [ObjectExpression()],
    ) =>
      true,
    _ => false,
  };

  /// Whether [callee] is a function of `Math`, which the browser has too.
  static bool _isMath(Expression callee, Scope scope) => switch (callee) {
    MemberExpression(
      object: IdentifierExpression(name: 'Math'),
      property: LiteralExpression(:final value),
      computed: false,
    ) =>
      mathFunctions.contains(value) && !scope.contains('Math'),
    _ => false,
  };

  /// Whether [node] calls a method of a list with a function.
  static bool _isListCall(CallExpression node) => switch (node) {
    CallExpression(
      callee: MemberExpression(
        property: LiteralExpression(:final value),
        computed: false,
      ),
      arguments: [
        ArrowFunctionExpression() ||
            IdentifierExpression() ||
            MemberExpression(),
      ],
    ) =>
      takesFunction('$value'),
    _ => false,
  };

  /// How many functions of lists are around what is resolved now.
  int _functions = 0;

  /// [function], which a method of a list calls for every item, for the
  /// browser.
  Expression _listFunction(_Handler function) {
    final id = ++_functions;
    final given = ['\$item$id', '\$index$id'];
    try {
      return listFunction(given.first, given.last, _bodyWith(function, given));
    } finally {
      _functions--;
    }
  }

  /// What [function] makes of the value of a state, `$was`, and of what an
  /// action is called with, `$input`; `null` when the browser cannot know.
  Expression? expected(FunctionClosure function) {
    try {
      _depth = 0;
      _wholeValues = true;
      return const ConstantFolding().expression(
        _bodyWith(
          _Handler(function.params, function.body, function.scope),
          const [r'$was', r'$input'],
        ),
      );
    } on _Unresolvable {
      return null;
    } finally {
      _wholeValues = false;
    }
  }

  /// What [function] returns, called with values that have the names [given]
  /// in the browser.
  Expression _bodyWith(_Handler function, List<String> given) {
    final names = Scope()
      ..origins = {for (final name in given) name: HeldOrigin(name)};
    for (final name in given) {
      names.define(name, null);
    }
    final local = Scope(function.scope)..tracked = true;
    final readBefore = reads?.length;
    for (final param in function.params) {
      if (param.rest || param.defaultValue != null) {
        throw const _Unresolvable();
      }
      _declare(
        local,
        param.name,
        param.binding,
        param.argIndex < 2 ? IdentifierExpression(given[param.argIndex]) : null,
        names,
      );
    }
    final body = switch (function.body) {
      final Expression body => _resolve(body, local),
      final body => _returned(body as List<Statement>, local),
    };
    // Nothing can be read of an element, or asked, once for every item.
    if (reads?.length != readBefore) {
      reads!.length = readBefore!;
      throw const _Unresolvable();
    }
    return body;
  }

  /// Whether [target], in terms of the state, holds a status: a query, an
  /// action or one key of an action.
  bool hasStatus(Expression target) => switch (target) {
    IdentifierExpression(:final name) => _cellNamed(name)?.hasStatus ?? false,
    MemberExpression(
      object: MemberExpression(
        object: IdentifierExpression(:final name),
        property: LiteralExpression(value: 'of'),
      ),
      computed: true,
    ) =>
      _cellNamed(name)?.action != null,
    _ => false,
  };

  /// The state that the browser has under [name] in this island.
  StateCell? _cellNamed(String name) =>
      island.frame.cells.where((cell) => cell.key == name).firstOrNull ??
      island.links[name]?.cell;

  /// [_resolve], for something of which only a part is used: the rest of an
  /// object must not end up in the page.
  Expression _partly(Expression node, Scope scope) {
    final whole = _wholeValues;
    _wholeValues = false;
    try {
      return _resolve(node, scope);
    } finally {
      _wholeValues = whole;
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
      case HeldOrigin(:final name):
        return IdentifierExpression(name);
      case LinkedOrigin(:final name, :final owner):
        return IdentifierExpression(
          _rc.linkTo(island, name, null, (from) => identical(from, owner))!,
        );
      case FixedOrigin():
        return _freeze(node, scope);
      case StateOrigin(:final cell):
        if (origin is CycleStateOrigin) withoutValue ??= node;
        final key = keyOf(cell);
        // Of a component that is not around this one.
        if (key == null) return _freeze(node, scope);
        // A row of a list that uses the same name would hide it.
        if (_isHidden(key)) throw const _Unresolvable();
        return IdentifierExpression(key);
      case MixedOrigin():
        if (!_reads(origin)) return _freeze(node, scope);
        throw const _Unresolvable();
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
      case TupleOrigin():
      case CycleOrigin():
      case WindowOrigin():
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
    return _literal(value, 0);
  }

  /// While set, objects and lists may be written out.
  bool _wholeValues = false;

  Expression _literal(Object? value, int depth) => switch (value) {
    null || bool() || String() => LiteralExpression(value),
    num() when value.isFinite => LiteralExpression(value),
    // A limit, since a list can hold itself.
    List() when _wholeValues && depth < 50 => ArrayExpression([
      for (final item in value) _literal(item, depth + 1),
    ]),
    Map<String, Object?>() when _wholeValues && depth < 50 => ObjectExpression({
      for (final MapEntry(:key, value: item) in value.entries)
        key: _literal(item, depth + 1),
    }),
    _ => throw const _Unresolvable(),
  };

  // -------------------------------------------------------------------------
  // Elements and the window
  // -------------------------------------------------------------------------

  /// The steps that read values of elements for what is resolved now, each into
  /// a name of its own; `null` outside of handlers, where nothing can be read.
  List<Map<String, Object>>? reads;

  /// Reads the value [name] of [element] before the step that uses it.
  Expression _read(ResolvedElement element, String name, Expression node) {
    final reads = this.reads;
    if (reads == null) {
      throw CycleUseException(
        '"$name" of an element is only known in the browser: read it in an '
        'event handler',
        span: node.span,
      );
    }
    _replaced = true;
    final (:at, :selector, :scope) = element;
    final find = selector == null
        ? null
        : printExpression(_partly(selector, scope));
    if (selector != null && find == null) throw const _Unresolvable();
    final wanted = {'of': name, 'at': at, 'find': ?find};
    for (final read in reads) {
      if (read['of'] == name &&
          read['at'] == wanted['at'] &&
          read['find'] == wanted['find']) {
        return IdentifierExpression(read['read']! as String);
      }
    }
    final held = '\$${_held++}';
    reads.add({'read': held, ...wanted});
    return IdentifierExpression(held);
  }

  /// Whether [node] is `cycle.window.confirm(…)`.
  bool _isQuestion(Object node, Scope scope) =>
      node is CallExpression &&
      switch (node.callee) {
        MemberExpression(
          property: LiteralExpression(value: windowQuestion),
          computed: false,
        ) =>
          windowMethodBy(node.callee, scope) == windowQuestion,
        _ => false,
      };

  bool _asks(Object node, Scope scope) =>
      _mayAsk(node) &&
      (_isQuestion(node, scope) ||
          childrenOf(node).any((child) => _asks(child, scope)));

  /// Whether something in [node] is called like a question: most are not, and
  /// need no closer look.
  static bool _mayAsk(Object node) => _mayAskOf[node] ??= switch (node) {
    ArrowFunctionExpression() => false,
    CallExpression(
      callee: MemberExpression(
        property: LiteralExpression(value: windowQuestion),
      ),
    ) =>
      true,
    _ => childrenOf(node).any(_mayAsk),
  };

  static final Expando<bool> _mayAskOf = Expando('mayAsk');

  /// Asks what [question] does before the step that uses the answer.
  Expression _ask(CallExpression question, Scope scope) {
    final reads = this.reads;
    if (reads == null) throw const _Unresolvable();
    final arguments = question.arguments;
    final method = windowMethods[windowQuestion]!;
    if (method.problemWith(arguments.length) case final problem?) {
      throw CycleUseException(
        'cycle.window.$windowQuestion() $problem',
        span: question.span,
      );
    }
    final text = printExpression(
      ArrayExpression([_partly(arguments.single, scope)]),
    );
    if (text == null) throw const _Unresolvable();
    _replaced = true;
    final held = '\$${_held++}';
    reads.add({'read': held, 'window': windowQuestion, 'with': text});
    return IdentifierExpression(held);
  }

  /// [test] in a way that a question in it is asked only when the answer
  /// matters: what is done before, and what is left to decide after that.
  (List<HandlerNode>, Expression, Scope) _asked(Expression test, Scope scope) {
    switch (test) {
      case LogicalExpression(:final operator, :final left, :final right)
          when _asks(test, scope):
        final (before, first, from) = _asked(left, scope);
        final name = '\$${_held++}';
        final names = Scope(scope)
          ..define(name, null)
          ..origins = {name: HeldOrigin(name)};
        final value = IdentifierExpression(name);
        final (after, second, at) = _asked(right, scope);
        return (
          [
            ...before,
            HoldNode(name, first, from),
            ChoiceNode(
              switch (operator) {
                '&&' => value,
                '||' => UnaryExpression('!', value),
                _ => BinaryExpression(
                  '===',
                  value,
                  const LiteralExpression(null),
                ),
              },
              names,
              [...after, HoldNode(name, second, at)],
              const [],
            ),
          ],
          value,
          names,
        );
      case UnaryExpression(:final operator, :final operand)
          when _asks(operand, scope):
        final (before, value, from) = _asked(operand, scope);
        return (before, UnaryExpression(operator, value), from);
      case ConditionalExpression() when _asks(test, scope):
        throw const _Unresolvable();
      default:
        return (const [], test, scope);
    }
  }

  List<HandlerNode> _choose(
    Expression condition,
    Scope scope,
    List<HandlerNode> then,
    List<HandlerNode> otherwise,
  ) {
    final (before, test, from) = _asked(condition, scope);
    return [...before, ChoiceNode(test, from, then, otherwise)];
  }

  /// The element that [node] stands for, whatever it is called here: what
  /// `cycle.element()` gave, `e.target`, `e.currentTarget`, or what `find()`
  /// finds in one of these.
  ResolvedElement? elementBy(Expression node, Scope scope) {
    switch (node) {
      case CallExpression(
        callee: MemberExpression(
          :final object,
          property: LiteralExpression(value: findMethod),
          computed: false,
        ),
        :final arguments,
      ):
        final around = elementBy(object, scope);
        if (around == null) return null;
        final selector = arguments.length == 1 ? arguments.single : null;
        if (selector == null || selector is SpreadExpression) {
          throw CycleUseException(
            'find() takes one selector, such as '
            "menu.find('[role=menuitem]')",
            span: node.span,
          );
        }
        if (around.selector != null) {
          throw CycleUseException(
            'find() of what find() gave: write one selector for both, such '
            "as list.find('li:first-child button')",
            span: node.span,
          );
        }
        return (at: around.at, selector: selector, scope: scope);
      case MemberExpression(
            :final object,
            property: LiteralExpression(
              value: final String part && ('target' || 'currentTarget'),
            ),
            computed: false,
          )
          when _isEvent(object, scope):
        return (
          at: part == 'target' ? r'$target' : r'$current',
          selector: null,
          scope: scope,
        );
      case IdentifierExpression() || MemberExpression():
        if (_rc.hasElements &&
            _isDeclared(node, scope) &&
            _try(node, scope) is CycleElement) {
          final element = _try(node, scope)! as CycleElement;
          return (at: element.id, selector: null, scope: scope);
        }
        return switch (_named(node, scope)) {
          (final expression, final from) => elementBy(expression, from),
          null => null,
        };
      default:
        return null;
    }
  }

  bool _isEvent(Expression node, Scope scope) =>
      (node is IdentifierExpression || node is MemberExpression) &&
      settle(_follow(node, scope) ?? const UnknownOrigin()) is EventOrigin;

  /// The element whose value [node] is, such as `menu.width`.
  ResolvedElement? _elementValue(Expression node, Scope scope) {
    if (node
        case MemberExpression(
          :final object,
          property: LiteralExpression(value: final String name),
          computed: false,
        )
        when elementValues.containsKey(name) &&
            (_rc.hasElements || isMeasured(name) && _mayBeOfEvent(object))) {
      final element = elementBy(object, scope);
      if (element == null) return null;
      // The event has these already.
      if (element.at.startsWith(r'$') &&
          element.selector == null &&
          !isMeasured(name)) {
        return null;
      }
      return element;
    }
    return null;
  }

  /// Whether [node] may be the `target` of an event: spares looking for it.
  static bool _mayBeOfEvent(Expression node) => switch (node) {
    IdentifierExpression() => true,
    MemberExpression(property: LiteralExpression(:final value)) =>
      value == 'target' || value == 'currentTarget',
    CallExpression(callee: MemberExpression(:final object)) => _mayBeOfEvent(
      object,
    ),
    _ => false,
  };

  bool _isElementValue(Expression node, Scope scope) =>
      _elementValue(node, scope) != null;

  /// Whether a value of an element is read somewhere in [node].
  bool readsElement(Object node, Scope scope) =>
      node is! ArrowFunctionExpression &&
      node is! JsxExpression &&
      (node is Expression && _isElementValue(node, scope) ||
          childrenOf(node).any((child) => readsElement(child, scope)));

  /// What calling [callee] does with an element, such as `menu.focus`.
  ///
  /// Throws a [CycleUseException] for a method that no element has.
  ({String method, ResolvedElement element})? elementMethodBy(
    Expression callee,
    Scope scope,
  ) {
    if (callee
        case MemberExpression(
          :final object,
          property: LiteralExpression(value: final String name),
          computed: false,
        )
        when _rc.hasElements || elementMethods.containsKey(name)) {
      final element = elementBy(object, scope);
      if (element != null) {
        if (elementMethods.containsKey(name)) {
          return (method: name, element: element);
        }
        // An event has more than is known here.
        if (name == findMethod ||
            elementValues.containsKey(name) ||
            element.at.startsWith(r'$') && element.selector == null) {
          return null;
        }
        try {
          CycleElement.method(name);
        } on CycleUseException catch (error) {
          throw CycleUseException(error.message, span: callee.span);
        }
      }
    }
    return switch (_named(callee, scope)) {
      (final MemberExpression expression, final from) => elementMethodBy(
        expression,
        from,
      ),
      _ => null,
    };
  }

  /// The method of `cycle.window` that [callee] is, whatever it is called here.
  ///
  /// Throws a [CycleUseException] for one that does not exist.
  String? windowMethodBy(Expression callee, Scope scope) {
    if (callee
        case MemberExpression(
          :final object,
          property: LiteralExpression(value: final String name),
          computed: false,
        )
        when _isNamed(object) &&
            settle(_follow(object, scope) ?? const UnknownOrigin())
                is WindowOrigin) {
      if (windowMethods.containsKey(name)) return name;
      if (windowValues.containsKey(name)) return null;
      throw CycleUseException(
        'cycle.window has no "$name": it has '
        '${[...windowValues.keys, ...windowMethods.keys].join(', ')}',
        span: callee.span,
      );
    }
    return switch (_named(callee, scope)) {
      (final MemberExpression expression, final from) => windowMethodBy(
        expression,
        from,
      ),
      _ => null,
    };
  }

  static bool _isNamed(Expression node) =>
      node is IdentifierExpression || node is MemberExpression;

  /// Whether [node] is `e.preventDefault()`.
  bool isPrevention(Expression node, Scope scope) => switch (node) {
    CallExpression(
      callee: MemberExpression(
        :final object,
        property: LiteralExpression(value: 'preventDefault'),
      ),
    ) =>
      _isEvent(object, scope),
    _ => false,
  };

  /// The [arguments] of a method of an element or of the window, as one list
  /// for the browser; `null` when it cannot evaluate them. Elements among them
  /// become `{at: 'e1'}`.
  String? argumentsOf(List<Expression> arguments, Scope scope) {
    final resolved = <Expression>[];
    for (final argument in arguments) {
      if (elementBy(argument, scope) case final element?) {
        final (:at, :selector, scope: from) = element;
        final found = selector == null
            ? null
            : resolve(selector, from, requireState: false);
        if (selector != null && found == null) return null;
        resolved.add(
          ObjectExpression({'at': LiteralExpression(at), 'find': ?found}),
        );
        continue;
      }
      final value = resolve(
        argument,
        scope,
        requireState: false,
        isNewState: true,
      );
      if (value == null) return null;
      resolved.add(value);
    }
    return printExpression(ArrayExpression(resolved));
  }

  /// How the browser finds [element]: `at` is what its `ref` is called, or
  /// `$target` or `$current` for those of the event, and `find` the source of
  /// the selector of one inside of it. `null` when it cannot evaluate that.
  Map<String, Object>? sourceOf(ResolvedElement element) {
    final (:at, :selector, :scope) = element;
    if (selector == null) return {'at': at};
    final found = resolve(selector, scope, requireState: false);
    final source = found == null ? null : printExpression(found);
    return source == null ? null : {'at': at, 'find': source};
  }

  // -------------------------------------------------------------------------
  // What depends on state
  // -------------------------------------------------------------------------

  /// Whether no state goes into the value of [expression].
  bool isFixed(Expression expression, Scope scope) =>
      !_expressionReads(expression, scope);

  /// Whether [node] is a name, or a property of one, that no state goes into.
  bool _isFixed(Expression node, Scope scope) => switch (node) {
    IdentifierExpression(:final name) => switch (_originOf(name, scope)) {
      FixedOrigin() || CycleOrigin() => true,
      StateOrigin() ||
      ExpressionOrigin() ||
      MixedOrigin() => !_reads(_originOf(name, scope)!),
      PropsOrigin() ||
      TupleOrigin() ||
      WindowOrigin() ||
      EventOrigin() ||
      HeldOrigin() ||
      LinkedOrigin() ||
      UnknownOrigin() ||
      null => false,
    },
    MemberExpression() when _isElementValue(node, scope) => false,
    MemberExpression(:final object, :final property, :final computed) =>
      (_isFixed(object, scope) ||
              switch (_follow(node, scope)) {
                FixedOrigin() => true,
                final StateOrigin origin => !_reads(origin),
                final ExpressionOrigin origin => !_reads(origin),
                final MixedOrigin origin => !_reads(origin),
                _ => false,
              }) &&
          (!computed ||
              property is LiteralExpression ||
              _isFixed(property, scope)),
    _ => false,
  };

  /// Whether state, or an item of a list, goes into [origin].
  bool _reads(Origin origin) => switch (origin) {
    FixedOrigin() || CycleOrigin() => false,
    WindowOrigin(:final window) => window.cells.isNotEmpty,
    StateOrigin() ||
    EventOrigin() ||
    HeldOrigin() ||
    LinkedOrigin() ||
    UnknownOrigin() => true,
    PropsOrigin(:final props) => props.values.any(_reads),
    TupleOrigin(items: final parts) ||
    MixedOrigin(:final parts) => parts.any(_reads),
    ExpressionOrigin(:final expression, :final scope, :final fallback) =>
      _expressionReads(expression, scope) ||
          (fallback != null &&
              _expressionReads(fallback, origin.fallbackScope!)),
  };

  bool _expressionReads(Expression expression, Scope scope) {
    // What an element is like is known when it is read.
    if (_rc.hasElements && readsElement(expression, scope)) return true;
    if (expression is MemberExpression) {
      final origin = _follow(expression, scope);
      if (origin != null && origin is! UnknownOrigin) return _reads(origin);
    }
    for (final call in _callsIn(expression)) {
      final origin = scope.originOfCall(call);
      if (origin != null) {
        if (_reads(origin)) return true;
      } else if (call.callee case IdentifierExpression(name: 'useContext')) {
        return true; // what a provider holds may be state
      }
    }
    for (final function in _listFunctionsIn(expression)) {
      if (_bodyReads(
        FunctionClosure(
          params: function.params,
          body: function.body,
          isExpressionBody: function.isExpressionBody,
          scope: scope,
        ),
      )) {
        return true;
      }
    }
    for (final name in _identifiers(expression)) {
      final holder = scope.holderOf(name);
      if (holder == null) {
        if (island.stateKeys.contains(name)) return true;
        continue; // a builtin
      }
      final origin = _originOf(name, scope);
      if (origin == null || _reads(origin)) return true;
      // A function of a module sees its arguments only; one written inside a
      // component may read anything around it.
      final value = holder.lookup(name);
      if (value is FunctionClosure &&
          value.scope.parent != null &&
          _bodyReads(value)) {
        return true;
      }
    }
    return false;
  }

  /// Functions [_bodyReads] is looking into: one may call itself.
  final Set<FunctionClosure> _reading = Set.identity();

  /// Whether state goes into what [function] gives, apart from what it is
  /// called with.
  bool _bodyReads(FunctionClosure function) {
    if (!_reading.add(function)) return false;
    final local = Scope(function.scope)
      ..origins = {
        for (final param in function.params) param.name: const FixedOrigin(),
      };
    for (final param in function.params) {
      local.define(param.name, null);
    }
    bool reads(Object node) {
      switch (node) {
        case IdentifierExpression():
          return _expressionReads(node, local);
        case MemberExpression():
          final origin = _follow(node, local);
          if (origin != null && origin is! UnknownOrigin) return _reads(origin);
        case CallExpression(callee: IdentifierExpression(name: 'useContext')):
          return true;
        default:
      }
      return childrenOf(node).any(reads);
    }

    try {
      return switch (function.body) {
        final Expression body => reads(body),
        final body => (body as List<Statement>).any(reads),
      };
    } finally {
      _reading.remove(function);
    }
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
    handsStateOver = false;
    if (handler == null) return null;
    final found = _handler(handler, scope);
    if (found == null) return null;
    final local = _enter(found, [const EventOrigin()], fixed: false);
    return _steps(found, local, 0);
  }

  /// Whether a function that [stepsOf] looked into last was given something
  /// that depends on state: it has to be read before the function changes that.
  bool handsStateOver = false;

  /// What [handler] does, with conditions, constants, variables and the early
  /// `return` in it and in the functions it calls.
  ///
  /// `null` when it is no function written in a module, or has loops, `try` or
  /// a value that only the server can work out.
  List<HandlerNode>? programOf(Expression? handler, Scope scope) {
    final found = handler == null ? null : _handler(handler, scope);
    if (found == null) return null;
    _held = 0;
    final local = _enter(found, [const EventOrigin()], fixed: false);
    try {
      return _bodyOf(found, local, 0);
    } on _Unresolvable {
      return null;
    }
  }

  /// How many values the handler keeps.
  int _held = 0;

  List<HandlerNode> _bodyOf(_Handler handler, Scope scope, int depth) {
    final body = handler.body;
    if (body is Expression) return _perform(body, scope, depth);
    final nodes = _performAll(body as List<Statement>, scope, depth, {
      for (final statement in body) ..._assignedIn(statement),
    });
    // There it ends anyway.
    if (nodes.lastOrNull is StopNode) nodes.removeLast();
    return nodes;
  }

  /// The names that something in [node] assigns to.
  static Iterable<String> _assignedIn(Object node) sync* {
    if (node
        case AssignmentExpression(target: IdentifierExpression(:final name)) ||
            UpdateExpression(target: IdentifierExpression(:final name))) {
      yield name;
    }
    for (final child in childrenOf(node)) {
      yield* _assignedIn(child);
    }
  }

  /// What [statements] do. Of the names they declare, those in [assigned] are
  /// variables.
  List<HandlerNode> _performAll(
    List<Statement> statements,
    Scope scope,
    int depth,
    Set<String> assigned,
  ) {
    // Known before they are declared.
    for (final statement in statements) {
      if (statement case FunctionDeclaration(
        :final name,
        :final params,
        :final body,
      )) {
        _nameAs(name, ArrowFunctionExpression(params, body), scope);
      }
    }
    List<HandlerNode> inner(List<Statement> body) =>
        _performAll(body, Scope(scope), depth, assigned);

    final nodes = <HandlerNode>[];
    for (final statement in statements) {
      switch (statement) {
        case FunctionDeclaration():
          break;
        case ExpressionStatement(:final expression):
          nodes.addAll(_perform(expression, scope, depth));
        case VariableDeclaration(:final name?, :final initializer):
          nodes.addAll(_declareIn(scope, name, initializer, assigned));
        case VariableDeclaration(:final pattern?, :final initializer):
          for (final binding in pattern) {
            if (binding.rest != null) throw const _Unresolvable();
            final part = MemberExpression(
              initializer,
              LiteralExpression(binding.key ?? binding.index),
              computed: binding.key == null,
            );
            final value = switch (binding.defaultValue) {
              null => part,
              final value => LogicalExpression('??', part, value),
            };
            nodes.addAll(_declareIn(scope, binding.name, value, assigned));
          }
        case IfStatement(
          :final condition,
          :final thenBranch,
          :final elseBranch,
        ):
          nodes.addAll(
            _choose(
              condition,
              scope,
              inner(thenBranch),
              inner(elseBranch ?? const []),
            ),
          );
        case BlockStatement(statements: final body):
          nodes.addAll(inner(body));
        case ReturnStatement(:final expression):
          if (expression != null) {
            nodes.addAll(_perform(expression, scope, depth));
          }
          return nodes..add(const StopNode());
        default:
          throw const _Unresolvable();
      }
    }
    return nodes;
  }

  /// Makes [name] another name of [value].
  void _nameAs(String name, Expression value, Scope scope) {
    // A function sees what is declared after it, anything else what was
    // before: `const add = add` must not lead to itself.
    final from = value is ArrowFunctionExpression ? scope : _until(scope);
    (scope.origins ??= {})[name] = ExpressionOrigin(value, from);
    scope.define(name, _try(value, from));
  }

  /// [scope] with the names it has now, whatever is declared later.
  static Scope _until(Scope scope) => Scope(scope.parent)
    ..values.addAll(scope.values)
    ..origins = {...?scope.origins};

  /// Declares [name] in the handler: as another name of what [value] is, or
  /// as something to keep, since state may change before it is used.
  List<HandlerNode> _declareIn(
    Scope scope,
    String name,
    Expression value,
    Set<String> assigned,
  ) {
    if (!assigned.contains(name) && _isName(value, scope)) {
      _nameAs(name, value, scope);
      return const [];
    }
    final (before, given, from) = _asked(value, scope);
    final node = _hold(given, from);
    (scope.origins ??= {})[name] = HeldOrigin(node.name);
    scope.define(name, null);
    return [...before, node];
  }

  HoldNode _hold(Expression value, Scope scope) =>
      HoldNode('\$${_held++}', value, _until(scope));

  /// Whether [value] names something that stays what it is while a handler
  /// runs, or that the browser has no value for: a function, a setter, props.
  bool _isName(Expression value, Scope scope) {
    if (value is ArrowFunctionExpression ||
        _actionOf(value, scope) != null ||
        value is CallExpression && elementBy(value, scope) != null) {
      return true;
    }
    if (value is! IdentifierExpression && value is! MemberExpression) {
      return false;
    }
    if (_isFixed(value, scope) ||
        _handler(value, scope) != null ||
        cellSetBy(value, scope) != null ||
        actionRunBy(value, scope) != null ||
        navigationBy(value, scope) != null ||
        elementBy(value, scope) != null ||
        commands(value, scope)) {
      return true;
    }
    return switch (settle(_follow(value, scope) ?? const UnknownOrigin())) {
      CycleStateOrigin() ||
      PropsOrigin() ||
      TupleOrigin() ||
      WindowOrigin() ||
      EventOrigin() => true,
      StateOrigin(:final cell) => cell.hasStatus,
      _ => false,
    };
  }

  /// What evaluating [node] does.
  List<HandlerNode> _perform(Expression node, Scope scope, int depth) {
    List<HandlerNode> inner(Expression node) => _perform(node, scope, depth);
    switch (node) {
      case LogicalExpression(:final operator, :final left, :final right):
        final after = inner(right);
        if (after.isEmpty) break;
        if (_isKnown(left, scope)) {
          final value = _try(left, scope);
          final goesOn = switch (operator) {
            '&&' => isTruthy(value),
            '||' => !isTruthy(value),
            _ => value == null,
          };
          return goesOn ? after : const [];
        }
        return switch (operator) {
          '&&' => _choose(left, scope, after, const []),
          '||' => _choose(left, scope, const [], after),
          _ => _choose(
            BinaryExpression('===', left, const LiteralExpression(null)),
            scope,
            after,
            const [],
          ),
        };
      case ConditionalExpression(
        :final condition,
        :final consequent,
        :final alternate,
      ):
        final then = inner(consequent);
        final otherwise = inner(alternate);
        if (then.isEmpty && otherwise.isEmpty) break;
        return _choose(condition, scope, then, otherwise);
      case AssignmentExpression(
            target: IdentifierExpression(:final name) && final target,
            :final operator,
            :final value,
          )
          when _originOf(name, scope) is HeldOrigin:
        return [
          _holdAgain(name, valueAssigned(operator, target, value), scope),
        ];
      case UpdateExpression(
            target: IdentifierExpression(:final name) && final target,
            :final operator,
          )
          when _originOf(name, scope) is HeldOrigin:
        return [
          _holdAgain(
            name,
            BinaryExpression(
              operator == '++' ? '+' : '-',
              target,
              const LiteralExpression(1),
            ),
            scope,
          ),
        ];
      // A parameter with a value known on the server, or a variable around the
      // component: the browser has neither.
      case AssignmentExpression(target: final IdentifierExpression target) ||
              UpdateExpression(target: final IdentifierExpression target)
          when stateKey(target, scope) == null:
        throw const _Unresolvable();
      case CallExpression(:final callee, :final arguments):
        if (cellSetBy(callee, scope) != null || depth >= _maxDepth) break;
        if (node.optional &&
            _isKnown(callee, scope) &&
            _try(callee, scope) == null) {
          return const [];
        }
        final called = _handler(callee, scope);
        if (called == null) break;
        // What it is given is read before it does something.
        final kept = <HoldNode>[];
        final local = _enter(called, [
          for (final argument in arguments) _argument(argument, scope, kept),
        ], fixed: scope.isTracked);
        final List<HandlerNode> nodes;
        try {
          nodes = _bodyOf(called, local, depth + 1);
        } on _Unresolvable {
          if (effectWithin(node, scope)) rethrow;
          return const [];
        }
        return [...kept, if (_stops(nodes)) CalledNode(nodes) else ...nodes];
      default:
    }
    // Which part of it decides whether to ask cannot be told apart here.
    if (_asksLate(node, scope)) throw const _Unresolvable();
    return [DoNode((expression: node, scope: scope))];
  }

  /// Whether something in [node] decides whether a question is asked.
  bool _asksLate(Object node, Scope scope) =>
      _mayAsk(node) &&
      ((node is LogicalExpression || node is ConditionalExpression) &&
              _asks(node, scope) ||
          childrenOf(node).any((child) => _asksLate(child, scope)));

  HoldNode _holdAgain(String name, Expression value, Scope scope) =>
      HoldNode((_originOf(name, scope)! as HeldOrigin).name, value, scope);

  Origin _argument(Expression argument, Scope scope, List<HoldNode> kept) {
    if (argument is SpreadExpression || _callsFunction(argument, scope)) {
      return const UnknownOrigin();
    }
    final origin = ExpressionOrigin(argument, scope);
    if (_isName(argument, scope) ||
        !_reads(origin) ||
        resolve(argument, scope, requireState: false, isNewState: true) ==
            null) {
      return origin;
    }
    final node = _hold(argument, scope);
    kept.add(node);
    return HeldOrigin(node.name);
  }

  static bool _stops(List<HandlerNode> nodes) => nodes.any(
    (node) => switch (node) {
      StopNode() => true,
      ChoiceNode(:final then, :final otherwise) =>
        _stops(then) || _stops(otherwise),
      _ => false,
    },
  );

  /// Whether [handler] is meant to do something in the browser: change the
  /// state of the island, call the server or open a page, however it is written, itself or
  /// through a function it calls.
  bool hasEffect(Expression? handler, Scope scope) =>
      handler != null && _mentions(handler, scope, _isEffect);

  /// Whether [handler] is not a function that does something, but what such a
  /// function would call.
  bool isEffect(Expression? handler, Scope scope) =>
      handler != null && _isEffect(handler, scope);

  /// Whether calling [callee] changes state of this island or the server, or
  /// opens a page.
  bool _isEffect(Expression callee, Scope scope) =>
      cellSetBy(callee, scope) != null ||
      actionRunBy(callee, scope) != null ||
      navigationBy(callee, scope) != null ||
      commands(callee, scope) ||
      callee is IdentifierExpression &&
          const {'rpc', 'service'}.contains(callee.name) &&
          !scope.contains(callee.name);

  /// Whether calling [callee] does something with an element or the window.
  ///
  /// Throws a [CycleUseException] for what belongs in the body of a component.
  bool commands(Expression callee, Scope scope) {
    if (callee
        case MemberExpression(
          :final object,
          property: LiteralExpression(
            value: final String name &&
                ('on' || 'after' || 'every' || 'element'),
          ),
          computed: false,
        )
        when _isNamed(object) &&
            settle(_follow(object, scope) ?? const UnknownOrigin())
                is CycleOrigin) {
      throw CycleUseException(
        'cycle.$name() belongs in the body of the component, not in a '
        'function that runs later'
        '${name == 'element' ? '' : ': { when: isOpen.value } says when it is to happen'}',
        span: callee.span,
      );
    }
    return elementMethodBy(callee, scope) != null ||
        windowMethodBy(callee, scope) != null;
  }

  /// Whether [found] holds for [handler], or for a name that it, or a function
  /// it calls, uses.
  bool _mentions(
    Expression handler,
    Scope scope,
    bool Function(Expression callee, Scope scope) found, [
    int depth = 0,
  ]) {
    if (found(handler, scope)) return true;
    final function = _handler(handler, scope);
    if (function == null || depth >= _maxDepth) return false;
    return switch (function.body) {
      final Expression body => _within(body, function.scope, found, depth),
      final body => (body as List<Statement>).any(
        (statement) => _within(statement, function.scope, found, depth),
      ),
    };
  }

  bool _within(
    Object node,
    Scope scope,
    bool Function(Expression callee, Scope scope) found,
    int depth,
  ) =>
      (node is IdentifierExpression || node is MemberExpression) &&
          _mentions(node as Expression, scope, found, depth + 1) ||
      _isAssigned(node, scope, found) ||
      childrenOf(node).any((child) => _within(child, scope, found, depth));

  /// Whether [found] holds for what `count.value = 1` and `count.value++` are
  /// other ways to write: `count.set(…)`.
  bool _isAssigned(
    Object node,
    Scope scope,
    bool Function(Expression callee, Scope scope) found,
  ) => switch (node) {
    AssignmentExpression(:final target) ||
    UpdateExpression(:final target) => switch (target) {
      MemberExpression(
        :final object,
        property: LiteralExpression(value: 'value'),
        computed: false,
      ) =>
        found(MemberExpression(object, const LiteralExpression('set')), scope),
      _ => false,
    },
    _ => false,
  };

  /// Whether something in [node], a part of a handler, changes state, calls
  /// the server or opens a page.
  bool effectWithin(Expression node, Scope scope) =>
      _within(node, scope, _isEffect, 0);

  /// Whether something in [node], a part of a handler, opens a page.
  bool navigatesWithin(Expression node, Scope scope) =>
      _within(node, scope, (callee, at) => navigationBy(callee, at) != null, 0);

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
        if (cellSetBy(callee, scope) != null || depth >= _maxDepth) break;
        if (node.optional &&
            _isKnown(callee, scope) &&
            _try(callee, scope) == null) {
          return const [];
        }
        final called = _handler(callee, scope);
        if (called == null) break;
        handsStateOver =
            handsStateOver ||
            arguments.any((argument) => _dependsOnState(argument, scope));
        final local = _enter(called, [
          for (final argument in arguments)
            argument is SpreadExpression || _callsFunction(argument, scope)
                ? const UnknownOrigin()
                : ExpressionOrigin(argument, scope),
        ], fixed: scope.isTracked);
        final steps = _steps(called, local, depth + 1);
        if (steps != null) return steps;
      default:
    }
    return [(expression: node, scope: scope)];
  }

  /// Whether [argument] is a value that is another one after a change.
  bool _dependsOnState(Expression argument, Scope scope) {
    if (argument is SpreadExpression || _isName(argument, scope)) return false;
    final value = resolve(
      argument,
      scope,
      requireState: false,
      isNewState: true,
    );
    return value != null &&
        _collected(value).any(
          (name) =>
              island.stateKeys.contains(name) || island.links.containsKey(name),
        );
  }

  /// Whether [node] names a function, or a value no state goes into.
  bool _isKnown(Expression node, Scope scope) =>
      _isFixed(node, scope) ||
      _handler(node, scope) != null ||
      cellSetBy(node, scope) != null;

  _Handler? _handler(Expression node, Scope scope) {
    if (node is ArrowFunctionExpression) {
      return _Handler(node.params, node.body, scope);
    }
    if (node is! IdentifierExpression && node is! MemberExpression) return null;
    switch (_follow(node, scope)) {
      case ExpressionOrigin(
        :final expression,
        scope: final origin,
        :final fallback,
        :final fallbackScope,
      ):
        final given = _handler(expression, origin);
        if (given != null || fallback == null) return given;
        return _handler(fallback, fallbackScope!);
      case EventOrigin() ||
          HeldOrigin() ||
          LinkedOrigin() ||
          PropsOrigin() ||
          TupleOrigin() ||
          CycleOrigin() ||
          WindowOrigin() ||
          StateOrigin():
        return null;
      case FixedOrigin() || MixedOrigin() || UnknownOrigin() || null:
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

  /// What [cell] is set to when [function] is given its value and then
  /// [argument], read in [scope]; `null` when the browser cannot know.
  ///
  /// This is how a reducer, and `(count) => count + 1`, become expressions.
  Expression? next(
    StateCell cell,
    FunctionClosure function,
    Expression? argument,
    Scope scope,
  ) {
    final names = Scope()
      ..define('state', cell.value)
      ..origins = {'state': StateOrigin(cell)};
    final local = Scope(function.scope)..tracked = true;
    try {
      _depth = 0;
      _wholeValues = true;
      for (final param in function.params) {
        if (param.rest || param.defaultValue != null) return null;
        final (given, from) = switch (param.argIndex) {
          0 => (const IdentifierExpression('state'), names),
          1 => (argument, scope),
          _ => (null, scope),
        };
        _declare(local, param.name, param.binding, given, from);
      }
      final result = switch (function.body) {
        final Expression body => _resolve(body, local),
        final body => _returned(body as List<Statement>, local),
      };
      return const ConstantFolding().expression(result);
    } on _Unresolvable {
      return null;
    } finally {
      _wholeValues = false;
    }
  }

  /// Declares [name] as [given], or what [binding] takes out of that.
  void _declare(
    Scope scope,
    String name,
    Binding? binding,
    Expression? given,
    Scope from,
  ) {
    final origins = scope.origins ??= {};
    if (given == null) {
      origins[name] = const FixedOrigin();
      scope.define(name, null);
    } else if (binding == null) {
      origins[name] = ExpressionOrigin(given, from);
      scope.define(name, _try(given, from));
    } else if (binding.rest != null) {
      origins[name] = const UnknownOrigin();
      scope.define(name, null);
    } else {
      origins[name] = originOfBinding(
        binding,
        ExpressionOrigin(given, from),
        scope,
      );
      final part = MemberExpression(
        given,
        LiteralExpression(binding.key ?? binding.index),
        computed: binding.key == null,
      );
      final fallback = binding.defaultValue;
      scope.define(
        name,
        _try(part, from) ?? (fallback == null ? null : _try(fallback, scope)),
      );
    }
  }

  /// What a function with the body [statements] returns, as one expression:
  /// an `if` becomes `?:`, a constant what it was given. When they do not
  /// return, [after] tells what the statements after them do.
  Expression _returned(
    List<Statement> statements,
    Scope scope, [
    Expression Function()? after,
  ]) {
    for (final (index, statement) in statements.indexed) {
      if (++_depth > 200) throw const _Unresolvable();
      switch (statement) {
        case ReturnStatement(:final expression):
          return expression == null
              ? const LiteralExpression(null)
              : _resolve(expression, scope);
        case VariableDeclaration(:final name?, :final initializer):
          _declare(scope, name, null, initializer, scope);
        case VariableDeclaration(:final pattern?, :final initializer):
          for (final binding in pattern) {
            _declare(scope, binding.name, binding, initializer, scope);
          }
        case BlockStatement(statements: final body):
          return _returned(
            body,
            Scope(scope),
            () => _returned(statements.sublist(index + 1), scope, after),
          );
        case IfStatement(
          :final condition,
          :final thenBranch,
          :final elseBranch,
        ):
          final test = const ConstantFolding().expression(
            _resolve(condition, scope),
          );
          Expression branch(List<Statement> body) => _returned(
            body,
            Scope(scope),
            () => _returned(statements.sublist(index + 1), scope, after),
          );
          if (test is LiteralExpression) {
            return branch(
              isTruthy(test.value) ? thenBranch : elseBranch ?? const [],
            );
          }
          return ConditionalExpression(
            test,
            branch(thenBranch),
            branch(elseBranch ?? const []),
          );
        default:
          throw const _Unresolvable();
      }
    }
    return after == null ? const LiteralExpression(null) : after();
  }

  /// Whether evaluating [argument] calls a function, whose result is only
  /// known once the event happens.
  bool _callsFunction(Expression argument, Scope scope) =>
      argument is! IdentifierExpression &&
      argument is! MemberExpression &&
      argument is! ArrowFunctionExpression &&
      _identifiers(argument).any(
        (name) =>
            _evaluator.isCallable(_try(IdentifierExpression(name), scope)),
      );

  /// The state cell [callee] writes to, of this island or one around it, when
  /// it is a setter.
  StateCell? cellSetBy(Expression callee, Scope scope) {
    if (callee is! IdentifierExpression && callee is! MemberExpression) {
      return null;
    }
    // `count.set` and `count.update`, of a UICycle state.
    if (callee case MemberExpression(
      :final object,
      property: LiteralExpression(value: 'set' || 'update'),
      computed: false,
    )) {
      final cell = cellOf(object, scope);
      if (cell != null) return cell;
    }
    final origin = settle(_follow(callee, scope) ?? const UnknownOrigin());
    if (origin is ExpressionOrigin) {
      return origin.fallback == null &&
              (origin.expression is IdentifierExpression ||
                  origin.expression is MemberExpression)
          ? cellSetBy(origin.expression, origin.scope)
          : null;
    }
    if (origin is! FixedOrigin && origin is! UnknownOrigin) return null;
    final value = _isDeclared(callee, scope) ? _try(callee, scope) : null;
    return value == null ? null : RenderContext.cellSetBy(value);
  }

  /// The action [callee] runs, of whatever island: `add.run`,
  /// `finish.of(task.id).run`, or another name for one of these.
  ResolvedAction? actionRunBy(Expression callee, Scope scope) {
    if (callee case MemberExpression(
      :final object,
      property: LiteralExpression(value: 'run'),
      computed: false,
    )) {
      final action = _actionOf(object, scope);
      if (action != null) return action;
    }
    return switch (_named(callee, scope)) {
      (final expression, final from) => actionRunBy(expression, from),
      null => null,
    };
  }

  /// The method of `cycle.navigator` that [callee] is, such as `to`, whatever
  /// it is called here, or `null`.
  ///
  /// Throws a [CycleUseException] for one that does not exist: the handler is
  /// not run on the server, and would do nothing in the browser.
  String? navigationBy(Expression callee, Scope scope) {
    if (!_isDeclared(callee, scope) || _isElementValue(callee, scope)) {
      return null;
    }
    try {
      return CycleNavigator.nameOf(_evaluator.evalExpr(callee, scope, _rc));
    } on CycleUseException catch (error) {
      throw CycleUseException(error.message, span: error.span ?? callee.span);
    } on LahgException {
      return null;
    }
  }

  ResolvedAction? _actionOf(Expression node, Scope scope) {
    final cell = cellOf(node, scope);
    if (cell != null) {
      return cell.action == null ? null : (cell: cell, key: null, scope: scope);
    }
    if (node
        case CallExpression(
          callee: MemberExpression(
            :final object,
            property: LiteralExpression(value: 'of'),
            computed: false,
          ),
          arguments: [final key],
        )
        when key is! SpreadExpression) {
      final cell = cellOf(object, scope);
      if (cell?.action != null) return (cell: cell!, key: key, scope: scope);
    }
    return switch (_named(node, scope)) {
      (final expression, final from) => _actionOf(expression, from),
      null => null,
    };
  }

  /// What [node], a name or a property of one, was given.
  (Expression, Scope)? _named(Expression node, Scope scope) {
    if (node is! IdentifierExpression && node is! MemberExpression) return null;
    return switch (settle(_follow(node, scope) ?? const UnknownOrigin())) {
      ExpressionOrigin(fallback: null, :final expression, scope: final from)
          when expression is IdentifierExpression ||
              expression is MemberExpression ||
              expression is CallExpression =>
        (expression, from),
      _ => null,
    };
  }

  /// Whether [node] is a name [scope] knows, or a property of one. Asking for
  /// the value of others is an error, and those are slow.
  static bool _isDeclared(Expression node, Scope scope) => switch (node) {
    IdentifierExpression(:final name) => scope.contains(name),
    MemberExpression(:final object, property: LiteralExpression()) =>
      _isDeclared(object, scope),
    _ => false,
  };

  /// The state cell [node] is a name of, or `null`.
  StateCell? cellOf(Expression node, Scope scope) =>
      switch (settle(_follow(node, scope) ?? const UnknownOrigin())) {
        StateOrigin(:final cell) => cell,
        _ => null,
      };

  /// The state key [node] is another name of, or `null`.
  String? stateKey(Expression node, Scope scope) {
    final cell = cellOf(node, scope);
    if (cell != null) return keyOf(cell);
    return node is IdentifierExpression &&
            !scope.contains(node.name) &&
            island.stateKeys.contains(node.name)
        ? node.name
        : null;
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

  /// The calls of functions by name in [expression].
  static List<CallExpression> _callsIn(Expression expression) =>
      _calls[expression] ??= () {
        final calls = <CallExpression>[];
        void visit(Object node) {
          if (node case CallExpression(callee: IdentifierExpression())) {
            calls.add(node);
          }
          childrenOf(node).forEach(visit);
        }

        visit(expression);
        return calls;
      }();

  /// The functions written in [expression] for the methods of lists, unless
  /// they give markup.
  static List<ArrowFunctionExpression> _listFunctionsIn(
    Expression expression,
  ) => _functionsIn[expression] ??= () {
    final functions = <ArrowFunctionExpression>[];
    void visit(Object node) {
      if (node
          case CallExpression(
            arguments: [final ArrowFunctionExpression function],
          )
          when _isListCall(node) && _isEvaluableFunction(function)) {
        functions.add(function);
      }
      if (node is! ArrowFunctionExpression) childrenOf(node).forEach(visit);
    }

    visit(expression);
    return functions;
  }();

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
        CallExpression(arguments: [ObjectExpression(:final properties)])
            when isView(node) =>
          properties.values.every(
            (shown) => shown is ArrowFunctionExpression
                ? _isEvaluableFunction(shown)
                : _isEvaluable(shown),
          ),
        CallExpression(
          :final callee,
          arguments: [final ArrowFunctionExpression function],
        ) =>
          _isListCall(node) &&
              _isEvaluable(callee) &&
              _isEvaluableFunction(function),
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

  static bool _isEvaluableFunction(ArrowFunctionExpression function) =>
      switch (function.body) {
        final Expression body => _isEvaluable(body),
        // The rest is known when it is resolved.
        final body => !(body as List<Statement>).any(_hasMarkup),
      };

  static bool _hasMarkup(Object node) =>
      node is JsxExpression || childrenOf(node).any(_hasMarkup);

  // Modules are parsed once and rendered often.
  static final Expando<List<ArrowFunctionExpression>> _functionsIn = Expando(
    'functions',
  );
  static final Expando<Set<String>> _names = Expando('names');
  static final Expando<List<CallExpression>> _calls = Expando('calls');
  static final Expando<bool> _evaluable = Expando('evaluable');
  static final Expando<String> _sources = Expando('sources');
}
