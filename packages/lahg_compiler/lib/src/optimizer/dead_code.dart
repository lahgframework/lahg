/// Removes statements that can have no effect.
library;

import '../jsx/ast.dart';
import '../jsx/operators.dart';
import 'rewriter.dart';

/// Removes, inside one module:
///
/// * the branch of an `if` that a literal condition rules out, and
///   `while (false)`;
/// * whatever follows a `return`, `throw`, `break` or `continue`;
/// * expression statements that are a bare literal;
/// * local functions and variables whose name appears nowhere in the module
///   and whose initializer does nothing but build a value.
///
/// Declarations at the top level of a module always stay: another module, or
/// a render, may ask for them by name. An initializer that reads a variable
/// or calls something stays too, because either can fail or have an effect.
class DeadCodeElimination extends AstRewriter {
  DeadCodeElimination._(this._referenced);

  final Set<String> _referenced;

  /// Removes the dead code of [module].
  static List<Statement> run(List<Statement> module) {
    var current = module;
    // Dropping a declaration can leave another one without a use.
    while (true) {
      final pass = DeadCodeElimination._(referencedNames(current));
      final next = pass._list(current, topLevel: true);
      if (identical(next, current)) return current;
      current = next;
    }
  }

  @override
  List<Statement> statements(List<Statement> nodes) => _list(nodes);

  List<Statement> _list(List<Statement> nodes, {bool topLevel = false}) {
    final kept = <Statement>[];
    var changed = false;
    for (final (index, original) in nodes.indexed) {
      final node = statement(original);
      final replacement = _replacement(node, topLevel: topLevel);
      if (replacement == null) {
        kept.add(node);
        changed = changed || !identical(node, original);
      } else {
        kept.addAll(replacement);
        changed = true;
      }
      if (kept.isNotEmpty && _leaves(kept.last) && index < nodes.length - 1) {
        changed = true;
        break;
      }
    }
    return changed ? kept : nodes;
  }

  /// What [node] can be replaced by, or `null` to keep it.
  List<Statement>? _replacement(Statement node, {required bool topLevel}) {
    switch (node) {
      case IfStatement(
        condition: LiteralExpression(:final value),
        :final thenBranch,
        :final elseBranch,
      ):
        // The branches run in the scope of the `if` itself.
        return isTruthy(value) ? thenBranch : elseBranch ?? const [];
      case WhileStatement(condition: LiteralExpression(:final value))
          when !isTruthy(value):
        return const [];
      case ExpressionStatement(expression: LiteralExpression()):
      case BlockStatement(statements: []):
        return const [];
      case VariableDeclaration(name: final name?, :final initializer)
          when !topLevel && !_referenced.contains(name) && isInert(initializer):
        return const [];
      case FunctionDeclaration(:final name)
          when !topLevel && !_referenced.contains(name):
        return const [];
      default:
        return null;
    }
  }

  static bool _leaves(Statement node) => switch (node) {
    ReturnStatement() ||
    ThrowStatement() ||
    BreakStatement() ||
    ContinueStatement() => true,
    BlockStatement(:final statements) =>
      statements.isNotEmpty && _leaves(statements.last),
    _ => false,
  };
}

/// Whether evaluating [node] does nothing but produce a value: it reads no
/// variable, calls nothing and cannot fail.
bool isInert(Expression node) => switch (node) {
  LiteralExpression() || ArrowFunctionExpression() || JsxExpression() => true,
  ArrayExpression(:final elements) => elements.every(isInert),
  ObjectExpression(:final properties) => properties.values.every(isInert),
  TemplateExpression(:final parts) => parts.whereType<Expression>().every(
    isInert,
  ),
  ConditionalExpression() =>
    isInert(node.condition) &&
        isInert(node.consequent) &&
        isInert(node.alternate),
  LogicalExpression(:final left, :final right) =>
    isInert(left) && isInert(right),
  _ => false,
};
