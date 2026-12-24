/// AST for the JS/JSX subset understood by lahg_compiler.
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
    this.name,
    this.pattern,
    required this.initializer,
  });

  /// Simple binding (`const x = ...`); `null` when [pattern] is set.
  final String? name;

  /// Destructuring bindings (`const [a, b] = ...`, `const {a, b: c} = ...`);
  /// `null` for a simple binding.
  final List<Binding>? pattern;

  final Expression initializer;
}

/// One binding of a destructuring pattern.
///
/// `const [a, b] = pair` produces `Binding('a', index: 0)` and
/// `Binding('b', index: 1)`; `const {x, y: z} = obj` produces
/// `Binding('x', key: 'x')` and `Binding('z', key: 'y')`.
class Binding {
  const Binding(this.name, {this.key, this.index, this.defaultValue});

  /// Local name introduced by the binding.
  final String name;

  /// Key to read from an object pattern (`{ key: name }`), if any.
  final String? key;

  /// Position to read from an array pattern, if any.
  final int? index;

  /// Default used when the extracted value is `null` (`[a = 1]`).
  final Expression? defaultValue;
}

class ForStatement extends Statement {
  const ForStatement({
    this.init,
    this.condition,
    this.update,
    required this.body,
  });

  /// `for (init; ...)` — a [VariableDeclaration] or an expression statement.
  final Statement? init;

  /// `for (...; condition; ...)`; `null` loops forever.
  final Expression? condition;

  /// `for (...; ...; update)` — evaluated after every iteration.
  final Expression? update;

  final List<Statement> body;
}

/// `for (const item of list)` / `for (const key in object)`.
class ForInOfStatement extends Statement {
  const ForInOfStatement({
    required this.kind, // 'of' | 'in'
    required this.name,
    required this.iterable,
    required this.body,
    this.declaration = true,
  });

  final String kind;
  final String name;
  final Expression iterable;
  final List<Statement> body;

  /// Whether the binding was introduced with `const`/`let`/`var`.
  final bool declaration;
}

class WhileStatement extends Statement {
  const WhileStatement({required this.condition, required this.body});

  final Expression condition;
  final List<Statement> body;
}

class DoWhileStatement extends Statement {
  const DoWhileStatement({required this.body, required this.condition});

  final List<Statement> body;
  final Expression condition;
}

class BreakStatement extends Statement {
  const BreakStatement();
}

class ContinueStatement extends Statement {
  const ContinueStatement();
}

/// `try { ... } catch (e) { ... } finally { ... }` — the catch parameter and
/// the finally block are both optional (at least one of them must be present,
/// enforced by the parser).
class TryStatement extends Statement {
  const TryStatement({
    required this.body,
    this.catchParam,
    this.catchBody,
    this.finallyBody,
  });

  final List<Statement> body;
  final String? catchParam;
  final List<Statement>? catchBody;
  final List<Statement>? finallyBody;
}

class BlockStatement extends Statement {
  const BlockStatement(this.statements);

  /// Introduces a scope: `let`/`const` declared inside do not leak out.
  final List<Statement> statements;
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
  const Param(
    this.name, {
    this.destructured = false,
    this.argIndex = 0,
    this.rest = false,
    this.defaultValue,
  });

  final String name;
  final bool destructured;
  final int argIndex;

  /// `...rest` collects every remaining argument into a list.
  final bool rest;

  /// Default used when no argument arrives (`function f(a = 1)`).
  final Expression? defaultValue;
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
  const MemberExpression(
    this.object,
    this.property, {
    this.computed = false,
    this.optional = false,
  });

  final Expression object;
  final Expression property;
  final bool computed;

  /// `a?.b` — evaluates to `null` instead of throwing when `a` is null.
  final bool optional;
}

class CallExpression extends Expression {
  const CallExpression(this.callee, this.arguments, {this.optional = false});

  final Expression callee;
  final List<Expression> arguments;

  /// `a?.b()` — evaluates to `null` instead of calling when `a` is null.
  final bool optional;
}

/// `target = value` and compound assignments (`+=`, `-=`, `??=`, ...).
class AssignmentExpression extends Expression {
  const AssignmentExpression(this.target, this.operator, this.value);

  /// [IdentifierExpression] or [MemberExpression].
  final Expression target;

  /// `=`, `+=`, `-=`, `*=`, `/=`, `%=`, `&&=`, `||=`, `??=`.
  final String operator;
  final Expression value;
}

/// `count++`, `--count`, ... — [prefix] distinguishes `++count` from
/// `count++` (the expression's value differs, the effect does not).
class UpdateExpression extends Expression {
  const UpdateExpression(this.target, this.operator, {this.prefix = false});

  /// [IdentifierExpression] or [MemberExpression].
  final Expression target;

  /// `++` or `--`.
  final String operator;

  final bool prefix;
}

/// `f(...args)` / `[a, ...rest]` — expands a list into the surrounding
/// argument list or array literal.
class SpreadExpression extends Expression {
  const SpreadExpression(this.target);

  final Expression target;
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
  const ArrowFunctionExpression(
    this.params,
    this.body, {
    this.isExpressionBody = true,
  });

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
