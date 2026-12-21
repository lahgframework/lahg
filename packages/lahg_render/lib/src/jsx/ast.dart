/// AST for the JS/JSX subset understood by lahg_render.
library;

// ---------------------------------------------------------------------------
// Statements
// ---------------------------------------------------------------------------

sealed class Statement {
  const Statement();
}

class ImportStatement extends Statement {
  const ImportStatement({
    required this.source,
    this.defaultName,
    this.named = const {},
  });

  /// Module specifier, e.g. `'./styles.css'` or `'./card.jsx'`.
  final String source;

  /// `import App from './app.jsx'`
  final String? defaultName;

  /// `import { Header, Footer as F } from './layout.jsx'`
  final Map<String, String> named; // local name -> exported name
}

class FunctionDeclaration extends Statement {
  const FunctionDeclaration({
    required this.name,
    required this.params,
    required this.body,
  });

  final String name;
  final List<Param> params;
  final List<Statement> body;
}

class VariableDeclaration extends Statement {
  const VariableDeclaration({
    required this.name,
    required this.initializer,
  });

  final String name;
  final Expression initializer;
}

class ReturnStatement extends Statement {
  const ReturnStatement(this.expression);

  final Expression? expression;
}

class IfStatement extends Statement {
  const IfStatement({
    required this.condition,
    required this.thenBranch,
    this.elseBranch,
  });

  final Expression condition;
  final List<Statement> thenBranch;
  final List<Statement>? elseBranch;
}

class ExpressionStatement extends Statement {
  const ExpressionStatement(this.expression);

  final Expression expression;
}

class ExportDefaultStatement extends Statement {
  const ExportDefaultStatement(this.expression);

  final Expression expression;
}

class ThrowStatement extends Statement {
  const ThrowStatement(this.expression);

  final Expression expression;
}

// ---------------------------------------------------------------------------
// Expressions
// ---------------------------------------------------------------------------

sealed class Expression {
  const Expression();
}

/// A function parameter binding. [destructured] marks names that came from an
/// object/array pattern, e.g. `function Greeting({ name })`.
///
/// Several bindings can share one [argIndex] when they come from the same
/// pattern: `({ title, children })` is a single argument destructured twice.
class Param {
  const Param(this.name, {this.destructured = false, this.argIndex = 0});

  final String name;
  final bool destructured;
  final int argIndex;
}

class LiteralExpression extends Expression {
  const LiteralExpression(this.value);

  final Object? value;
}

class IdentifierExpression extends Expression {
  const IdentifierExpression(this.name);

  final String name;
}

class MemberExpression extends Expression {
  const MemberExpression(this.object, this.property, {this.computed = false});

  final Expression object;
  final Expression property;
  final bool computed;
}

class CallExpression extends Expression {
  const CallExpression(this.callee, this.arguments);

  final Expression callee;
  final List<Expression> arguments;
}

class BinaryExpression extends Expression {
  const BinaryExpression(this.operator, this.left, this.right);

  final String operator;
  final Expression left;
  final Expression right;
}

class LogicalExpression extends Expression {
  const LogicalExpression(this.operator, this.left, this.right);

  final String operator; // && || ??
  final Expression left;
  final Expression right;
}

class UnaryExpression extends Expression {
  const UnaryExpression(this.operator, this.operand);

  final String operator; // ! - + typeof
  final Expression operand;
}

class ConditionalExpression extends Expression {
  const ConditionalExpression(this.condition, this.consequent, this.alternate);

  final Expression condition;
  final Expression consequent;
  final Expression alternate;
}

class ObjectExpression extends Expression {
  const ObjectExpression(this.properties);

  /// property name -> value expression (spread handled by [ObjectWithSpreads])
  final Map<String, Expression> properties;
}

class ArrayExpression extends Expression {
  const ArrayExpression(this.elements);

  final List<Expression> elements;
}

class ArrowFunctionExpression extends Expression {
  const ArrowFunctionExpression(this.params, this.body, {this.isExpressionBody = true});

  final List<Param> params;

  /// Expression body, or statement body when [isExpressionBody] is false.
  final Object body; // Expression | List<Statement>
  final bool isExpressionBody;
}

class TemplateExpression extends Expression {
  const TemplateExpression(this.parts);

  /// Alternating literal strings and expressions; starts and ends with a
  /// literal string, so parts.length is always odd (>= 1).
  final List<Object> parts; // String | Expression
}

// ---------------------------------------------------------------------------
// JSX
// ---------------------------------------------------------------------------

class JsxExpression extends Expression {
  const JsxExpression(this.element);

  final JsxNode element;
}

/// Object literal plus spread entries, kept as a distinct node so the
/// interpreter can apply spreads in order.
class ObjectWithSpreads extends Expression {
  const ObjectWithSpreads(this.object, this.spreads);

  final ObjectExpression object;
  final List<Expression> spreads;
}

sealed class JsxNode {
  const JsxNode();
}

class JsxElementNode extends JsxNode {
  const JsxElementNode({
    required this.name,
    required this.attributes,
    required this.children,
    this.selfClosing = false,
  });

  /// Lowercase for host elements (`div`), capitalized for components (`Card`).
  final String name;
  final List<JsxAttribute> attributes;
  final List<JsxNode> children;
  final bool selfClosing;
}

class JsxFragmentNode extends JsxNode {
  const JsxFragmentNode(this.children);

  final List<JsxNode> children;
}

class JsxTextNode extends JsxNode {
  const JsxTextNode(this.text);

  final String text;
}

class JsxExpressionContainerNode extends JsxNode {
  const JsxExpressionContainerNode(this.expression, {this.spread = false});

  final Expression? expression; // null for `{}` empty container
  final bool spread; // `{...expr}` inside children (ignored)
}

sealed class JsxAttribute {
  const JsxAttribute();
}

class JsxNameAttribute extends JsxAttribute {
  const JsxNameAttribute(this.name, this.value);

  final String name;

  /// null means a bare attribute (`disabled`), which renders as `disabled=""`.
  final Expression? value;
}

class JsxSpreadAttributeNode extends JsxAttribute {
  const JsxSpreadAttributeNode(this.expression);

  final Expression expression;
}
