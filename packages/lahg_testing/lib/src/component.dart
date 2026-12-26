import 'dart:io';

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:test/test.dart';

import 'accessibility.dart';

/// Renders [source], a `.lah` module, the way the server does.
///
/// ```dart
/// final view = renderComponent('''
///   import Button from 'package:lahg_ui/button.lah';
///   function Page() { return <Button disabled={true}>Save</Button>; }
///   export default Page;
/// ''');
/// expect(view.role('button', name: 'Save').attributes, contains('disabled'));
/// ```
///
/// Imports are resolved from [root], the package under test unless given, as
/// if the module were the file [filename] in there. [props] go to the default
/// export.
///
/// Warnings of the compiler fail the test, because most of them mean that
/// something will not work in the browser; expect them with
/// [allowWarnings], and read [Rendered.warnings].
Rendered renderComponent(
  String source, {
  Map<String, Object?> props = const {},
  Directory? root,
  String filename = 'component_under_test.lah',
  bool allowWarnings = false,
}) => _render(
  root,
  allowWarnings,
  (compiler) => compiler.renderSource(source, filename: filename, props: props),
);

/// Renders the existing module [path] in [root]; otherwise like
/// [renderComponent].
Rendered renderFile(
  String path, {
  Map<String, Object?> props = const {},
  Directory? root,
  bool allowWarnings = false,
}) => _render(
  root,
  allowWarnings,
  (compiler) => compiler.renderResult(
    File('${(root ?? Directory.current).path}/$path'),
    props: props,
  ),
);

Rendered _render(
  Directory? root,
  bool allowWarnings,
  RenderResult Function(PageCompiler compiler) render,
) {
  final runtime = LahgRuntime(root: (root ?? Directory.current).path);
  final result = render(PageCompiler(runtime: runtime));
  if (!allowWarnings && result.warnings.isNotEmpty) {
    fail('rendered with warnings:\n${result.warnings.join('\n')}');
  }
  return Rendered(result.html, css: result.css, warnings: result.warnings);
}

/// Markup, and ways to find things in it.
///
/// Looking for one thing fails the test, showing the markup, when there is
/// none, or more than one.
class Rendered {
  Rendered(this.html, {this.css = '', this.warnings = const []})
    : document = parseDocument(html);

  /// The whole document.
  final String html;

  /// The styles it came with.
  final String css;

  /// What the compiler had to say.
  final List<String> warnings;

  final Document document;

  Element get body => document.body!;

  /// The text a reader sees, white space collapsed.
  String get text => textOf(body);

  /// The element [selector] (CSS) finds.
  Element find(String selector) => _one(all(selector), 'matches "$selector"');

  /// All elements [selector] finds. What is inside a `<template>` is not part
  /// of the page, as in browsers.
  List<Element> all(String selector) => [
    for (final element in document.querySelectorAll(selector))
      if (!_isInTemplate(element)) element,
  ];

  static bool _isInTemplate(Element element) {
    for (var e = element.parent; e != null; e = e.parent) {
      if (e.localName == 'template') return true;
    }
    return false;
  }

  /// The element with the role [role], and the accessible name [name] if
  /// given. Roles are explicit, or those HTML elements have by themselves.
  Element role(String role, {String? name}) => _one([
    for (final element in all('*'))
      if (roleOf(element) == role &&
          (name == null || accessibleName(element) == name))
        element,
  ], 'has the role $role${name == null ? '' : ' and the name "$name"'}');

  /// The field labelled [label].
  Element field(String label) => _one([
    for (final element in all('input, select, textarea'))
      if (accessibleName(element) == label) element,
  ], 'is a field labelled "$label"');

  Element _one(List<Element> found, String what) => found.length == 1
      ? found.single
      : fail(
          '${found.isEmpty ? 'no element' : '${found.length} elements'} '
          'instead of one $what in\n${body.innerHtml}',
        );

  @override
  String toString() => body.innerHtml;
}

/// Parses a page as browsers do.
Document parseDocument(String source) => html.parse(source);

/// The text of [element] as a reader sees it: white space collapsed, a space
/// between blocks, no scripts and styles.
String textOf(Element element) {
  final buffer = StringBuffer();
  void visit(Node node) {
    if (node is Text) buffer.write(node.data);
    if (node is! Element) return;
    if (const {'script', 'style', 'template'}.contains(node.localName)) return;
    final block = !_inline.contains(node.localName);
    if (block) buffer.write(' ');
    node.nodes.forEach(visit);
    if (block) buffer.write(' ');
  }

  visit(element);
  return '$buffer'.replaceAll(RegExp(r'\s+'), ' ').trim();
}

const Set<String> _inline = {
  'a', 'abbr', 'b', 'cite', 'code', 'em', 'i', 'kbd', 'mark', 'output', //
  'q', 's', 'small', 'span', 'strong', 'sub', 'sup', 'time', 'u', 'var',
};
