/// Writes the markup that never changes when the module is read, instead of
/// at every render.
library;

import '../jsx/ast.dart';
import 'dead_code.dart' show isInert;
import 'rewriter.dart';

/// Replaces constant JSX by the HTML it renders to.
///
/// Inside a host element, text and elements built from literals alone become
/// a [JsxStaticNode]; neighbours are joined. A host element whose attributes
/// are constant keeps its place in the tree but gets its opening tag
/// precomputed ([JsxElementNode.openTag]).
///
/// The HTML comes from the renderer itself, through [render] and
/// [renderOpenTag], so it is the same text a render would have written.
///
/// Left alone: components and their direct children (a component may look at
/// what it was given), the root of a JSX expression (an island may have to
/// mark it), and anything with an event handler, `ref`, spread or variable.
class StaticMarkup extends AstRewriter {
  const StaticMarkup({
    required this.render,
    required this.renderOpenTag,
    required this.isComponent,
  });

  /// HTML of a constant node.
  final String Function(JsxNode node) render;

  /// Opening tag of an element with constant attributes, without the `>`.
  final String Function(JsxElementNode node) renderOpenTag;

  /// Whether a tag name denotes a component.
  final bool Function(String name) isComponent;

  @override
  JsxNode jsx(JsxNode node) {
    final rewritten = super.jsx(node);
    if (rewritten is! JsxElementNode || isComponent(rewritten.name)) {
      return rewritten;
    }
    final children = _join(rewritten.children);
    final openTag =
        rewritten.openTag ??
        (_constantAttributes(rewritten)
            ? _attempt(() => renderOpenTag(rewritten))
            : null);
    if (identical(children, rewritten.children) &&
        openTag == rewritten.openTag) {
      return rewritten;
    }
    return rewritten.copyWith(children: children, openTag: openTag);
  }

  /// [children] with every run of constant nodes joined into one.
  List<JsxNode> _join(List<JsxNode> children) {
    final joined = <JsxNode>[];
    var changed = false;
    for (final child in children) {
      final html = _constantHtml(child);
      if (html == null) {
        joined.add(child);
        continue;
      }
      if (joined.isNotEmpty && joined.last is JsxStaticNode) {
        final previous = joined.removeLast() as JsxStaticNode;
        joined.add(JsxStaticNode('${previous.html}$html', span: previous.span));
        changed = true;
      } else if (child is JsxStaticNode) {
        joined.add(child);
      } else {
        joined.add(JsxStaticNode(html, span: child.span));
        changed = true;
      }
    }
    return changed ? joined : children;
  }

  String? _constantHtml(JsxNode node) {
    if (node is JsxStaticNode) return node.html;
    return _isConstant(node) ? _attempt(() => render(node)) : null;
  }

  bool _isConstant(JsxNode node) => switch (node) {
    JsxTextNode() || JsxStaticNode() => true,
    JsxFragmentNode(:final children) => children.every(_isConstant),
    JsxExpressionContainerNode(:final expression) =>
      expression == null || expression is LiteralExpression,
    // The parts of an element were rewritten first: all that is left below a
    // constant one is static.
    JsxElementNode(:final name, :final children, :final openTag) =>
      openTag != null && !isComponent(name) && children.every(_isConstant),
  };

  static bool _constantAttributes(JsxElementNode node) =>
      node.attributes.every((attribute) {
        if (attribute is! JsxNameAttribute) return false;
        final JsxNameAttribute(:name, :value) = attribute;
        if (name.startsWith('on') ||
            name == 'ref' ||
            name == 'key' ||
            name == 'dangerouslySetInnerHTML') {
          return false;
        }
        // Goes into the content.
        if (name == 'value' &&
            (node.name == 'textarea' || node.name == 'select')) {
          return false;
        }
        return value == null || (isInert(value) && _isData(value));
      });

  static bool _isData(Expression node) =>
      node is! ArrowFunctionExpression &&
      node is! JsxExpression &&
      childrenOf(node).every((child) => child is Expression && _isData(child));

  /// A constant that cannot be rendered is left for the render to report.
  static String? _attempt(String Function() write) {
    try {
      return write();
    } on Exception {
      return null;
    }
  }
}
