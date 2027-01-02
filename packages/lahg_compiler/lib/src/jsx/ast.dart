/// AST for the JS/JSX subset understood by lahg_compiler.
///
/// Every node optionally carries a [SourceSpan] locating it in the original
/// source; the parser populates spans for statements, expressions and JSX
/// nodes so diagnostics can point at exact text instead of only a line.
library;

import '../shared/source_location.dart';

// ---------------------------------------------------------------------------
// Statements
// ---------------------------------------------------------------------------

/// A statement of a module or function.
sealed class Statement {
  const Statement({this.span});

  /// Where this statement appeared in the source, when the parser
  /// tracked it. `null` for synthesized or pre-span parser output.
  final SourceSpan? span;
}

/// `import Name, {other as alias} from 'path';`, and with [isExport]
/// `export {other as alias} from 'path';`.
class ImportStatement extends Statement {
  const ImportStatement({
    required this.source,
    this.defaultName,
    this.named = const {},
    this.sourceSpan,
    this.defaultNameSpan,
    this.namedSpans = const {},
    this.isExport = false,
    super.span,
  });

  /// Module specifier, e.g. `'./styles.css'` or `'./card.lah'`.
  final String source;

  /// `import App from './app.lah'`
  final String? defaultName;

  /// `import { Header, Footer as F } from './layout.lah'`
  ///
  /// `default` stands for the default export, on either side: as a local name,
  /// which only an export can have, it is what this module exports as its own.
  final Map<String, String> named; // local name -> exported name

  /// Where [source] is written, quotes included.
  final SourceSpan? sourceSpan;

  /// Where [defaultName] is written.
  final SourceSpan? defaultNameSpan;

  /// Where each entry of [named] is written (`Footer as F`), by local name.
  final Map<String, SourceSpan> namedSpans;

  /// Whether this module exports the names, too.
  final bool isExport;
}

/// `function name(params) { ... }`
class FunctionDeclaration extends Statement {
  const FunctionDeclaration({
    required this.name,
    required this.params,
    required this.body,
    this.nameSpan,
    super.span,
  });

  final String name;

  /// Where [name] is written.
  final SourceSpan? nameSpan;
  final List<Param> params;
  final List<Statement> body;
}

/// `const name = value;`, also with a destructuring pattern.
class VariableDeclaration extends Statement {
  const VariableDeclaration({
    this.name,
    this.pattern,
    required this.initializer,
    this.nameSpan,
    this.isConstant = false,
    super.span,
  });

  /// Whether it is a `const`, whose names are not assigned to again.
  final bool isConstant;

  /// Simple binding (`const x = ...`); `null` when [pattern] is set.
  final String? name;

  /// Where [name] is written.
  final SourceSpan? nameSpan;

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
  const Binding(
    this.name, {
    this.key,
    this.index,
    this.rest,
    this.defaultValue,
    this.span,
  });

  /// Local name introduced by the binding.
  final String name;

  /// Key to read from an object pattern (`{ key: name }`), if present.
  final String? key;

  /// Position to read from an array pattern, if present.
  final int? index;

  /// `...name`: the keys the pattern takes on its own, which is what [name]
  /// goes without. Empty in an array pattern, where [index] says from where.
  final Set<String>? rest;

  /// Default used when the extracted value is `null` (`[a = 1]`).
  final Expression? defaultValue;

  /// Where [name] is written.
  final SourceSpan? span;
}

/// `for (init; condition; update) body`
class ForStatement extends Statement {
  const ForStatement({
    this.init,
    this.condition,
    this.update,
    required this.body,
    super.span,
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
    this.nameSpan,
    super.span,
  });

  final String kind;
  final String name;

  /// Where [name] is written.
  final SourceSpan? nameSpan;

  final Expression iterable;
  final List<Statement> body;

  /// Whether the binding was introduced with `const`/`let`/`var`.
  final bool declaration;
}

/// `while (condition) body`
class WhileStatement extends Statement {
  const WhileStatement({
    required this.condition,
    required this.body,
    super.span,
  });

  final Expression condition;
  final List<Statement> body;
}

/// `do body while (condition);`
class DoWhileStatement extends Statement {
  const DoWhileStatement({
    required this.body,
    required this.condition,
    super.span,
  });

  final List<Statement> body;
  final Expression condition;
}

/// `break;`
class BreakStatement extends Statement {
  const BreakStatement({super.span});
}

/// `continue;`
class ContinueStatement extends Statement {
  const ContinueStatement({super.span});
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
    this.catchParamSpan,
    super.span,
  });

  final List<Statement> body;
  final String? catchParam;

  /// Where [catchParam] is written.
  final SourceSpan? catchParamSpan;

  final List<Statement>? catchBody;
  final List<Statement>? finallyBody;
}

/// `{ ... }`
class BlockStatement extends Statement {
  const BlockStatement(this.statements, {super.span});

  /// Introduces a scope: `let`/`const` declared inside do not leak out.
  final List<Statement> statements;
}

/// `return value;`
class ReturnStatement extends Statement {
  const ReturnStatement(this.expression, {super.span});

  final Expression? expression;
}

/// `if (condition) { ... } else { ... }`
class IfStatement extends Statement {
  const IfStatement({
    required this.condition,
    required this.thenBranch,
    this.elseBranch,
    super.span,
  });

  final Expression condition;
  final List<Statement> thenBranch;
  final List<Statement>? elseBranch;
}

/// An expression on its own, for what it does: `list(1);`
class ExpressionStatement extends Statement {
  const ExpressionStatement(this.expression, {super.span});

  final Expression expression;
}

/// `export default expression;`
class ExportDefaultStatement extends Statement {
  const ExportDefaultStatement(this.expression, {super.span});

  final Expression expression;
}

/// `throw value;`
class ThrowStatement extends Statement {
  const ThrowStatement(this.expression, {super.span});

  final Expression expression;
}

// ---------------------------------------------------------------------------
// Expressions
// ---------------------------------------------------------------------------

/// Something with a value.
sealed class Expression {
  const Expression({this.span});

  /// Where this expression appeared in the source, when the parser
  /// tracked it. `null` for synthesized or pre-span parser output.
  final SourceSpan? span;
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
    this.binding,
    this.span,
  });

  final String name;

  /// Whether [name] is one name of a pattern (`{a, b: c, ...rest}`), read
  /// from the argument the way [binding] says.
  final bool destructured;
  final Binding? binding;
  final int argIndex;

  /// `...rest` collects every remaining argument into a list.
  final bool rest;

  /// Default used when no argument arrives (`function f(a = 1)`).
  final Expression? defaultValue;

  /// Where [name] is written.
  final SourceSpan? span;
}

/// A value written out: `1`, `"text"`, `true`, `null`.
class LiteralExpression extends Expression {
  const LiteralExpression(this.value, {super.span});

  final Object? value;
}

/// A name.
class IdentifierExpression extends Expression {
  const IdentifierExpression(this.name, {super.span});

  final String name;
}

/// `object.name`, `object[expression]`, and both with `?.`.
class MemberExpression extends Expression {
  const MemberExpression(
    this.object,
    this.property, {
    this.computed = false,
    this.optional = false,
    super.span,
  });

  final Expression object;
  final Expression property;
  final bool computed;

  /// `a?.b` — evaluates to `null` instead of throwing when `a` is null.
  final bool optional;
}

/// `callee(arguments)`
class CallExpression extends Expression {
  const CallExpression(
    this.callee,
    this.arguments, {
    this.optional = false,
    super.span,
  });

  final Expression callee;
  final List<Expression> arguments;

  /// `a?.b()` — evaluates to `null` instead of calling when `a` is null.
  final bool optional;
}

/// `target = value` and compound assignments (`+=`, `-=`, `??=`, ...).
class AssignmentExpression extends Expression {
  const AssignmentExpression(
    this.target,
    this.operator,
    this.value, {
    super.span,
  });

  /// [IdentifierExpression] or [MemberExpression].
  final Expression target;

  /// `=`, `+=`, `-=`, `*=`, `/=`, `%=`, `&&=`, `||=`, `??=`.
  final String operator;
  final Expression value;
}

/// `count++`, `--count`, ... — [prefix] distinguishes `++count` from
/// `count++` (the expression's value differs, the effect does not).
class UpdateExpression extends Expression {
  const UpdateExpression(
    this.target,
    this.operator, {
    this.prefix = false,
    super.span,
  });

  /// [IdentifierExpression] or [MemberExpression].
  final Expression target;

  /// `++` or `--`.
  final String operator;

  final bool prefix;
}

/// `f(...args)` / `[a, ...rest]` — expands a list into the surrounding
/// argument list or array literal.
class SpreadExpression extends Expression {
  const SpreadExpression(this.target, {super.span});

  final Expression target;
}

/// `left + right`, and the other operators that need both sides.
class BinaryExpression extends Expression {
  const BinaryExpression(this.operator, this.left, this.right, {super.span});

  final String operator;
  final Expression left;
  final Expression right;
}

/// `left && right`, `||` and `??`, which may leave [right] alone.
class LogicalExpression extends Expression {
  const LogicalExpression(this.operator, this.left, this.right, {super.span});

  final String operator; // && || ??
  final Expression left;
  final Expression right;
}

/// `!operand`, `-operand`, `+operand`, `typeof operand`.
class UnaryExpression extends Expression {
  const UnaryExpression(this.operator, this.operand, {super.span});

  final String operator; // ! - + typeof
  final Expression operand;
}

/// `test ? consequent : alternate`
class ConditionalExpression extends Expression {
  const ConditionalExpression(
    this.condition,
    this.consequent,
    this.alternate, {
    super.span,
  });

  final Expression condition;
  final Expression consequent;
  final Expression alternate;
}

/// `{name: value}`, an object with fixed names.
class ObjectExpression extends Expression {
  const ObjectExpression(this.properties, {super.span});

  /// property name -> value expression (spread handled by [ObjectWithSpreads])
  final Map<String, Expression> properties;
}

/// `[a, b]`
class ArrayExpression extends Expression {
  const ArrayExpression(this.elements, {super.span});

  final List<Expression> elements;
}

/// `(params) => body`
class ArrowFunctionExpression extends Expression {
  const ArrowFunctionExpression(
    this.params,
    this.body, {
    this.isExpressionBody = true,
    super.span,
  });

  final List<Param> params;

  /// Expression body, or statement body when [isExpressionBody] is false.
  final Object body; // Expression | List<Statement>
  final bool isExpressionBody;
}

/// A template literal: texts and expressions in turn.
class TemplateExpression extends Expression {
  const TemplateExpression(this.parts, {super.span});

  /// Alternating literal strings and expressions; starts and ends with a
  /// literal string, so parts.length is always odd (>= 1).
  final List<Object> parts; // String | Expression
}

// ---------------------------------------------------------------------------
// JSX
// ---------------------------------------------------------------------------

/// Markup used as a value.
class JsxExpression extends Expression {
  const JsxExpression(this.element, {super.span});

  final JsxNode element;
}

/// Object literal plus spread entries, kept as a distinct node so the
/// interpreter can apply spreads in order.
class ObjectWithSpreads extends Expression {
  const ObjectWithSpreads(this.object, this.spreads, {super.span});

  final ObjectExpression object;
  final List<Expression> spreads;
}

/// The entry `[key]: value` of an object literal, among the spreads of an
/// [ObjectWithSpreads]: its value is an object with this one property.
class ComputedPropertyExpression extends Expression {
  const ComputedPropertyExpression(this.key, this.value, {super.span});

  final Expression key;
  final Expression value;
}

/// A piece of markup.
sealed class JsxNode {
  const JsxNode({this.span});

  /// Where this node appeared in the source, when the parser tracked it.
  final SourceSpan? span;
}

/// `<tag attribute={value}>children</tag>`, HTML or component.
class JsxElementNode extends JsxNode {
  const JsxElementNode({
    required this.name,
    required this.attributes,
    required this.children,
    this.selfClosing = false,
    this.openTag,
    this.nameSpan,
    super.span,
  });

  /// Lowercase for host elements (`div`), capitalized for components (`Card`).
  final String name;

  /// Where [name] is written in the opening tag.
  final SourceSpan? nameSpan;

  final List<JsxAttribute> attributes;
  final List<JsxNode> children;
  final bool selfClosing;

  /// `<name attr="…"` as every render writes it, set by the optimizer when
  /// [attributes] are constant.
  final String? openTag;

  JsxElementNode copyWith({
    List<JsxAttribute>? attributes,
    List<JsxNode>? children,
    String? openTag,
  }) => JsxElementNode(
    name: name,
    attributes: attributes ?? this.attributes,
    children: children ?? this.children,
    selfClosing: selfClosing,
    openTag: openTag ?? this.openTag,
    nameSpan: nameSpan,
    span: span,
  );
}

/// HTML computed when the module was read, in place of the nodes it came
/// from. The optimizer creates it; the parser never does.
class JsxStaticNode extends JsxNode {
  const JsxStaticNode(this.html, {super.span});

  final String html;
}

/// `<>children</>`
class JsxFragmentNode extends JsxNode {
  const JsxFragmentNode(this.children, {super.span});

  final List<JsxNode> children;
}

/// Text between tags.
class JsxTextNode extends JsxNode {
  const JsxTextNode(this.text, {super.span});

  final String text;
}

/// `{expression}` between tags.
class JsxExpressionContainerNode extends JsxNode {
  const JsxExpressionContainerNode(
    this.expression, {
    this.spread = false,
    super.span,
  });

  final Expression? expression; // null for `{}` empty container
  final bool spread; // `{...expr}` inside children (ignored)
}

/// What stands in a tag after its name.
sealed class JsxAttribute {
  const JsxAttribute({this.span});

  /// Where this attribute appeared in the source, when tracked.
  final SourceSpan? span;
}

/// `name="text"` or `name={expression}`
class JsxNameAttribute extends JsxAttribute {
  const JsxNameAttribute(this.name, this.value, {super.span});

  final String name;

  /// null means a bare attribute (`disabled`), which renders as `disabled=""`.
  final Expression? value;
}

/// `{...expression}`
class JsxSpreadAttributeNode extends JsxAttribute {
  const JsxSpreadAttributeNode(this.expression, {super.span});

  final Expression expression;
}
