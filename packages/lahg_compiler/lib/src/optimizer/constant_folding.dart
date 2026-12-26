/// Computes what is already known when a module is read.
library;

import '../jsx/ast.dart';
import '../jsx/operators.dart';
import 'rewriter.dart';

/// Replaces operators whose operands are literals by their result:
/// `1 + 2` by `3`, `true ? a : b` by `a`, `` `x${1}` `` by `'x1'`.
///
/// Values come from the operators the interpreter itself uses. Identifiers
/// are never replaced, whatever they were declared with, and an operand is
/// only dropped when the program would not have evaluated it either.
class ConstantFolding extends AstRewriter {
  const ConstantFolding();

  @override
  Expression expression(Expression node) {
    final rewritten = super.expression(node);
    switch (rewritten) {
      case BinaryExpression(
        :final operator,
        left: LiteralExpression(value: final left),
        right: LiteralExpression(value: final right),
      ):
        return _literal(
          () => binaryOperation(operator, left, right),
          rewritten,
        );
      case UnaryExpression(
        :final operator,
        operand: LiteralExpression(value: final operand),
      ):
        return _literal(() => unaryOperation(operator, operand), rewritten);
      case LogicalExpression(
        :final operator,
        left: LiteralExpression(:final value) && final left,
        :final right,
      ):
        final takesRight = switch (operator) {
          '&&' => isTruthy(value),
          '||' => !isTruthy(value),
          _ => value == null,
        };
        return takesRight ? right : left;
      case ConditionalExpression(
        condition: LiteralExpression(:final value),
        :final consequent,
        :final alternate,
      ):
        return isTruthy(value) ? consequent : alternate;
      case TemplateExpression():
        return _template(rewritten);
      default:
        return rewritten;
    }
  }

  static Expression _literal(Object? Function() compute, Expression node) {
    final Object? value;
    try {
      value = compute();
    } on Exception {
      return node; // reported when, and if, the program gets there
    }
    return _hasSourceForm(value)
        ? LiteralExpression(value, span: node.span)
        : node;
  }

  /// Whether [value] can be written down and read back unchanged: handlers
  /// are printed as source for the browser.
  static bool _hasSourceForm(Object? value) {
    if (value is! num) return value is String || value is bool;
    if (!value.isFinite || (value == 0 && value.isNegative)) return false;
    final size = value.abs();
    return size == 0 || (size >= 1e-6 && size < 1e15);
  }

  static Expression _template(TemplateExpression node) {
    if (!node.parts.any((part) => part is LiteralExpression)) {
      return node.parts.length == 1
          ? LiteralExpression(node.parts.single, span: node.span)
          : node;
    }
    // Literal strings and expressions keep alternating.
    final parts = <Object>[''];
    for (final part in node.parts) {
      if (part is Expression && part is! LiteralExpression) {
        parts
          ..add(part)
          ..add('');
        continue;
      }
      final text = part is LiteralExpression
          ? stringify(part.value)
          : part as String;
      parts.last = '${parts.last}$text';
    }
    return parts.length == 1
        ? LiteralExpression(parts.single, span: node.span)
        : TemplateExpression(parts, span: node.span);
  }
}
