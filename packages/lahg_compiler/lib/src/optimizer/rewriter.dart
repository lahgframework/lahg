/// Walking and rewriting the AST, shared by the optimizer's passes.
library;

import '../jsx/ast.dart';

/// The nodes directly below [node], in source order.
///
/// [node] is a [Statement], [Expression], [JsxNode] or [JsxAttribute].
/// Default values of parameters and destructuring bindings are included.
Iterable<Object> childrenOf(Object node) sync* {
  switch (node) {
    case Statement():
      yield* _belowStatement(node);
    case Expression():
      yield* _belowExpression(node);
    case JsxElementNode(:final attributes, :final children):
      yield* attributes;
      yield* children;
    case JsxFragmentNode(:final children):
      yield* children;
    case JsxExpressionContainerNode(:final expression):
      if (expression != null) yield expression;
    case JsxNameAttribute(:final value):
      if (value != null) yield value;
    case JsxSpreadAttributeNode(:final expression):
      yield expression;
  }
}

Iterable<Object> _belowStatement(Statement node) sync* {
  switch (node) {
    case FunctionDeclaration(:final params, :final body):
      yield* _defaults(params);
      yield* body;
    case VariableDeclaration(:final pattern, :final initializer):
      yield initializer;
      for (final binding in pattern ?? const <Binding>[]) {
        if (binding.defaultValue case final value?) yield value;
      }
    case ForStatement(:final init, :final condition, :final update):
      if (init != null) yield init;
      if (condition != null) yield condition;
      yield* node.body;
      if (update != null) yield update;
    case ForInOfStatement(:final iterable, :final body):
      yield iterable;
      yield* body;
    case WhileStatement(:final condition, :final body):
      yield condition;
      yield* body;
    case DoWhileStatement(:final condition, :final body):
      yield* body;
      yield condition;
    case TryStatement(:final body, :final catchBody, :final finallyBody):
      yield* body;
      yield* catchBody ?? const [];
      yield* finallyBody ?? const [];
    case BlockStatement(:final statements):
      yield* statements;
    case ReturnStatement(:final expression):
      if (expression != null) yield expression;
    case IfStatement(:final condition, :final thenBranch, :final elseBranch):
      yield condition;
      yield* thenBranch;
      yield* elseBranch ?? const [];
    case ExpressionStatement(:final expression):
      yield expression;
    case ExportDefaultStatement(:final expression):
      yield expression;
    case ThrowStatement(:final expression):
      yield expression;
    case ImportStatement():
    case BreakStatement():
    case ContinueStatement():
      break;
  }
}

Iterable<Object> _belowExpression(Expression node) sync* {
  switch (node) {
    case LiteralExpression():
    case IdentifierExpression():
      break;
    case MemberExpression(:final object, :final property):
      yield object;
      yield property;
    case CallExpression(:final callee, :final arguments):
      yield callee;
      yield* arguments;
    case AssignmentExpression(:final target, :final value):
      yield target;
      yield value;
    case UpdateExpression(:final target):
      yield target;
    case SpreadExpression(:final target):
      yield target;
    case BinaryExpression(:final left, :final right):
      yield left;
      yield right;
    case LogicalExpression(:final left, :final right):
      yield left;
      yield right;
    case UnaryExpression(:final operand):
      yield operand;
    case ConditionalExpression():
      yield node.condition;
      yield node.consequent;
      yield node.alternate;
    case ObjectExpression(:final properties):
      yield* properties.values;
    case ComputedPropertyExpression(:final key, :final value):
      yield key;
      yield value;
    case ObjectWithSpreads(:final object, :final spreads):
      yield* spreads;
      yield object;
    case ArrayExpression(:final elements):
      yield* elements;
    case ArrowFunctionExpression(:final params, :final body):
      yield* _defaults(params);
      if (body is Expression) {
        yield body;
      } else {
        yield* body as List<Statement>;
      }
    case TemplateExpression(:final parts):
      yield* parts.whereType<Expression>();
    case JsxExpression(:final element):
      yield element;
  }
}

Iterable<Expression> _defaults(List<Param> params) sync* {
  for (final param in params) {
    if (param.defaultValue case final value?) yield value;
  }
}

/// Every name read or written below [nodes]: identifiers, and the first
/// segment of a component's tag (`Card`, `Theme` in `<Theme.Provider>`).
///
/// Names that are only declared are not included.
Set<String> referencedNames(Iterable<Object> nodes) {
  final names = <String>{};
  void visit(Object node) {
    if (node is IdentifierExpression) names.add(node.name);
    if (node is JsxElementNode) names.add(node.name.split('.').first);
    childrenOf(node).forEach(visit);
  }

  nodes.forEach(visit);
  return names;
}

/// Rebuilds a tree bottom-up. A subclass overrides what it wants to replace;
/// everything it leaves alone keeps its identity, so a pass that finds
/// nothing to do allocates nothing that outlives it.
abstract class AstRewriter {
  const AstRewriter();

  /// Rewrites a list of statements that run one after the other.
  List<Statement> statements(List<Statement> nodes) => _each(nodes, statement);

  Statement statement(Statement node) {
    switch (node) {
      case FunctionDeclaration(:final params, :final body):
        final newParams = _params(params);
        final newBody = statements(body);
        return identical(newParams, params) && identical(newBody, body)
            ? node
            : FunctionDeclaration(
                name: node.name,
                nameSpan: node.nameSpan,
                params: newParams,
                body: newBody,
                span: node.span,
              );
      case VariableDeclaration(:final pattern, :final initializer):
        final newInitializer = expression(initializer);
        final newPattern = pattern == null ? null : _each(pattern, _binding);
        return identical(newInitializer, initializer) &&
                identical(newPattern, pattern)
            ? node
            : VariableDeclaration(
                name: node.name,
                nameSpan: node.nameSpan,
                pattern: newPattern,
                initializer: newInitializer,
                isConstant: node.isConstant,
                span: node.span,
              );
      case ForStatement(:final init, :final condition, :final update):
        final newInit = init == null ? null : statement(init);
        final newCondition = _maybe(condition);
        final newUpdate = _maybe(update);
        final body = statements(node.body);
        return identical(newInit, init) &&
                identical(newCondition, condition) &&
                identical(newUpdate, update) &&
                identical(body, node.body)
            ? node
            : ForStatement(
                init: newInit,
                condition: newCondition,
                update: newUpdate,
                body: body,
                span: node.span,
              );
      case ForInOfStatement(:final iterable):
        final newIterable = expression(iterable);
        final body = statements(node.body);
        return identical(newIterable, iterable) && identical(body, node.body)
            ? node
            : ForInOfStatement(
                kind: node.kind,
                name: node.name,
                nameSpan: node.nameSpan,
                iterable: newIterable,
                body: body,
                declaration: node.declaration,
                span: node.span,
              );
      case WhileStatement(:final condition):
        final newCondition = expression(condition);
        final body = statements(node.body);
        return identical(newCondition, condition) && identical(body, node.body)
            ? node
            : WhileStatement(
                condition: newCondition,
                body: body,
                span: node.span,
              );
      case DoWhileStatement(:final condition):
        final newCondition = expression(condition);
        final body = statements(node.body);
        return identical(newCondition, condition) && identical(body, node.body)
            ? node
            : DoWhileStatement(
                body: body,
                condition: newCondition,
                span: node.span,
              );
      case TryStatement(:final catchBody, :final finallyBody):
        final body = statements(node.body);
        final newCatch = catchBody == null ? null : statements(catchBody);
        final newFinally = finallyBody == null ? null : statements(finallyBody);
        return identical(body, node.body) &&
                identical(newCatch, catchBody) &&
                identical(newFinally, finallyBody)
            ? node
            : TryStatement(
                body: body,
                catchParam: node.catchParam,
                catchParamSpan: node.catchParamSpan,
                catchBody: newCatch,
                finallyBody: newFinally,
                span: node.span,
              );
      case BlockStatement():
        final body = statements(node.statements);
        return identical(body, node.statements)
            ? node
            : BlockStatement(body, span: node.span);
      case ReturnStatement():
        final value = _maybe(node.expression);
        return identical(value, node.expression)
            ? node
            : ReturnStatement(value, span: node.span);
      case IfStatement(:final condition, :final thenBranch, :final elseBranch):
        final newCondition = expression(condition);
        final newThen = statements(thenBranch);
        final newElse = elseBranch == null ? null : statements(elseBranch);
        return identical(newCondition, condition) &&
                identical(newThen, thenBranch) &&
                identical(newElse, elseBranch)
            ? node
            : IfStatement(
                condition: newCondition,
                thenBranch: newThen,
                elseBranch: newElse,
                span: node.span,
              );
      case ExpressionStatement():
        final value = expression(node.expression);
        return identical(value, node.expression)
            ? node
            : ExpressionStatement(value, span: node.span);
      case ExportDefaultStatement():
        final value = expression(node.expression);
        return identical(value, node.expression)
            ? node
            : ExportDefaultStatement(value, span: node.span);
      case ThrowStatement():
        final value = expression(node.expression);
        return identical(value, node.expression)
            ? node
            : ThrowStatement(value, span: node.span);
      case ImportStatement():
      case BreakStatement():
      case ContinueStatement():
        return node;
    }
  }

  Expression expression(Expression node) {
    switch (node) {
      case LiteralExpression():
      case IdentifierExpression():
        return node;
      case MemberExpression(:final object, :final property):
        final newObject = expression(object);
        final newProperty = node.computed ? expression(property) : property;
        return identical(newObject, object) && identical(newProperty, property)
            ? node
            : MemberExpression(
                newObject,
                newProperty,
                computed: node.computed,
                optional: node.optional,
                span: node.span,
              );
      case CallExpression(:final callee, :final arguments):
        final newCallee = expression(callee);
        final newArguments = _each(arguments, expression);
        return identical(newCallee, callee) &&
                identical(newArguments, arguments)
            ? node
            : CallExpression(
                newCallee,
                newArguments,
                optional: node.optional,
                span: node.span,
              );
      case AssignmentExpression(:final target, :final value):
        final newTarget = expression(target);
        final newValue = expression(value);
        return identical(newTarget, target) && identical(newValue, value)
            ? node
            : AssignmentExpression(
                newTarget,
                node.operator,
                newValue,
                span: node.span,
              );
      case UpdateExpression(:final target):
        final newTarget = expression(target);
        return identical(newTarget, target)
            ? node
            : UpdateExpression(
                newTarget,
                node.operator,
                prefix: node.prefix,
                span: node.span,
              );
      case SpreadExpression(:final target):
        final newTarget = expression(target);
        return identical(newTarget, target)
            ? node
            : SpreadExpression(newTarget, span: node.span);
      case BinaryExpression(:final left, :final right):
        final newLeft = expression(left);
        final newRight = expression(right);
        return identical(newLeft, left) && identical(newRight, right)
            ? node
            : BinaryExpression(
                node.operator,
                newLeft,
                newRight,
                span: node.span,
              );
      case LogicalExpression(:final left, :final right):
        final newLeft = expression(left);
        final newRight = expression(right);
        return identical(newLeft, left) && identical(newRight, right)
            ? node
            : LogicalExpression(
                node.operator,
                newLeft,
                newRight,
                span: node.span,
              );
      case UnaryExpression(:final operand):
        final newOperand = expression(operand);
        return identical(newOperand, operand)
            ? node
            : UnaryExpression(node.operator, newOperand, span: node.span);
      case ConditionalExpression():
        final condition = expression(node.condition);
        final consequent = expression(node.consequent);
        final alternate = expression(node.alternate);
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
      case ObjectExpression():
        return _object(node);
      case ComputedPropertyExpression():
        final key = expression(node.key);
        final value = expression(node.value);
        return identical(key, node.key) && identical(value, node.value)
            ? node
            : ComputedPropertyExpression(key, value, span: node.span);
      case ObjectWithSpreads(:final object, :final spreads):
        final newObject = _object(object);
        final newSpreads = _each(spreads, expression);
        return identical(newObject, object) && identical(newSpreads, spreads)
            ? node
            : ObjectWithSpreads(newObject, newSpreads, span: node.span);
      case ArrayExpression(:final elements):
        final newElements = _each(elements, expression);
        return identical(newElements, elements)
            ? node
            : ArrayExpression(newElements, span: node.span);
      case ArrowFunctionExpression(:final params, :final body):
        final newParams = _params(params);
        final newBody = body is Expression
            ? expression(body)
            : statements(body as List<Statement>);
        return identical(newParams, params) && identical(newBody, body)
            ? node
            : ArrowFunctionExpression(
                newParams,
                newBody,
                isExpressionBody: node.isExpressionBody,
                span: node.span,
              );
      case TemplateExpression(:final parts):
        final newParts = _each<Object>(
          parts,
          (part) => part is Expression ? expression(part) : part,
        );
        return identical(newParts, parts)
            ? node
            : TemplateExpression(newParts, span: node.span);
      case JsxExpression(:final element):
        final newElement = jsx(element);
        return identical(newElement, element)
            ? node
            : JsxExpression(newElement, span: node.span);
    }
  }

  JsxNode jsx(JsxNode node) {
    switch (node) {
      case JsxElementNode(:final attributes, :final children):
        final newAttributes = _each(attributes, attribute);
        final newChildren = _each(children, jsx);
        return identical(newAttributes, attributes) &&
                identical(newChildren, children)
            ? node
            : node.copyWith(attributes: newAttributes, children: newChildren);
      case JsxFragmentNode(:final children):
        final newChildren = _each(children, jsx);
        return identical(newChildren, children)
            ? node
            : JsxFragmentNode(newChildren, span: node.span);
      case JsxExpressionContainerNode():
        final value = _maybe(node.expression);
        return identical(value, node.expression)
            ? node
            : JsxExpressionContainerNode(
                value,
                spread: node.spread,
                span: node.span,
              );
      case JsxTextNode():
      case JsxStaticNode():
        return node;
    }
  }

  JsxAttribute attribute(JsxAttribute node) {
    switch (node) {
      case JsxNameAttribute(:final name, :final value):
        final newValue = _maybe(value);
        return identical(newValue, value)
            ? node
            : JsxNameAttribute(name, newValue, span: node.span);
      case JsxSpreadAttributeNode():
        final value = expression(node.expression);
        return identical(value, node.expression)
            ? node
            : JsxSpreadAttributeNode(value, span: node.span);
    }
  }

  ObjectExpression _object(ObjectExpression node) {
    var changed = false;
    final properties = node.properties.map((key, value) {
      final replacement = expression(value);
      changed = changed || !identical(replacement, value);
      return MapEntry(key, replacement);
    });
    return changed ? ObjectExpression(properties, span: node.span) : node;
  }

  Expression? _maybe(Expression? node) =>
      node == null ? null : expression(node);

  List<Param> _params(List<Param> params) => _each(params, (param) {
    final value = _maybe(param.defaultValue);
    final old = param.binding;
    final binding = old == null ? null : _binding(old);
    return identical(value, param.defaultValue) && identical(binding, old)
        ? param
        : Param(
            param.name,
            destructured: param.destructured,
            argIndex: param.argIndex,
            rest: param.rest,
            defaultValue: value,
            binding: binding,
            span: param.span,
          );
  });

  Binding _binding(Binding binding) {
    final value = _maybe(binding.defaultValue);
    return identical(value, binding.defaultValue)
        ? binding
        : Binding(
            binding.name,
            key: binding.key,
            index: binding.index,
            rest: binding.rest,
            defaultValue: value,
            span: binding.span,
          );
  }

  /// [items] with [replace] applied, or [items] itself when nothing changed.
  static List<T> _each<T>(List<T> items, T Function(T item) replace) {
    List<T>? replaced;
    for (var i = 0; i < items.length; i++) {
      final item = replace(items[i]);
      if (identical(item, items[i])) continue;
      (replaced ??= List<T>.of(items))[i] = item;
    }
    return replaced ?? items;
  }
}
