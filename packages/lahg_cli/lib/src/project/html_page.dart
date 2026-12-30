/// Writing an `.html` page as a `.lah` page.
library;

import 'package:html/dom.dart';
import 'package:html/parser.dart' as html;
import 'package:lahg_language_server/analysis.dart';
import 'package:path/path.dart' as p;

/// The text of the `.lah` page that shows what the `.html` page [source] at
/// [path] did.
///
/// An element with `module="app.jsx"` gets the component of that module as
/// its content; [rename] gives the name of the file by then.
///
/// Throws a [FormatException] saying what has no counterpart: a script.
String pageOfHtml(
  String source, {
  required String path,
  String Function(String specifier)? rename,
}) => _Page(rename ?? (specifier) => specifier).write(source, path);

class _Page {
  _Page(this.rename);

  final String Function(String specifier) rename;

  /// Name of the component by the specifier of its module.
  final Map<String, String> _imports = {};

  String write(String source, String path) {
    final document = html.parse(source);
    final root = document.documentElement!;
    final out = StringBuffer();
    _block(root, 2, out);

    var name = _nameOf(path);
    if (_imports.containsValue(name)) name = 'Page';
    final page = StringBuffer();
    for (final node in document.nodes) {
      if (node is Comment) page.writeln('/*${_comment(node)}*/');
    }
    for (final MapEntry(key: specifier, value: component) in _imports.entries) {
      page.writeln("import $component from '$specifier';");
    }
    if (page.isNotEmpty) page.writeln();
    page
      ..writeln('function $name() {')
      ..writeln('  return (')
      ..write(out)
      ..writeln('  );')
      ..writeln('}')
      ..writeln()
      ..writeln('export default $name;');
    final text = formatSource('$page');
    return source.contains('\r\n') ? text.replaceAll('\n', '\r\n') : text;
  }

  // -------------------------------------------------------------------------
  // Elements
  // -------------------------------------------------------------------------

  /// Writes [element] on lines of its own.
  void _block(Element element, int depth, StringBuffer out) {
    final indent = '  ' * depth;
    if (!_isWide(element)) {
      out.writeln('$indent${_inline(element)}');
      return;
    }
    out.writeln('$indent${_open(element)}>');
    final line = StringBuffer();
    void endLine() {
      final text = '$line'.trim();
      if (text.isNotEmpty) out.writeln('$indent  $text');
      line.clear();
    }

    for (final node in element.nodes) {
      if (_isRuntime(node)) continue;
      if (node is Element && _isWide(node)) {
        endLine();
        _block(node, depth + 1, out);
      } else if (node is Element && !_flows.contains(node.localName)) {
        endLine();
        out.writeln('$indent  ${_inline(node)}');
      } else {
        line.write(_inline(node));
      }
    }
    endLine();
    out.writeln('$indent</${element.localName}>');
  }

  /// [node] on one line. Space at its ends stays, as it does in a browser.
  String _inline(Node node, {bool keepSpace = false}) {
    switch (node) {
      case Text():
        return keepSpace ? _literal(node.data) : _text(node.data);
      case Comment():
        return '{/*${_comment(node)}*/}';
      case Element():
        if (_isRuntime(node)) return '';
        final open = _open(node);
        final name = node.localName!;
        if (_void.contains(name)) return '$open />';
        if (_module(node) case final specifier?) {
          return '$open><${_component(specifier)} /></$name>';
        }
        if (name == 'script' || name == 'style') {
          // Its text is not escaped in HTML, and escaped in LAH.
          return node.text.trim().isEmpty
              ? '$open></$name>'
              : '$open dangerouslySetInnerHTML={{ __html: ${_template(node.text)} }} />';
        }
        final keeps = keepSpace || name == 'pre' || name == 'textarea';
        final content = node.nodes
            .map((child) => _inline(child, keepSpace: keeps))
            .join();
        if (!keeps && !_flows.contains(name)) {
          return '$open>${content.trim()}</$name>';
        }
        return '$open>$content</$name>';
      default:
        return '';
    }
  }

  /// `<name attribute="…"`, without the end of the tag.
  String _open(Element element) {
    if (element.localName == 'script' && !_isAllowed(element)) {
      throw const FormatException('it has a script of its own');
    }
    final out = StringBuffer('<${element.localName}');
    for (final MapEntry(key: key, value: value) in element.attributes.entries) {
      final name = '$key';
      if (name == 'module' || name == 'data-module') continue;
      if (name.startsWith('on')) {
        throw FormatException('it has a script of its own, in $name="…"');
      }
      out.write(' ${_renamed[name] ?? name}');
      if (value.isNotEmpty) out.write('="${_escape(value)}"');
    }
    return '$out';
  }

  String? _module(Element element) {
    final path =
        element.attributes['module'] ?? element.attributes['data-module'];
    return path == null || path.isEmpty ? null : path;
  }

  String _component(String path) {
    var specifier = rename(path);
    if (!specifier.startsWith('.') &&
        !specifier.startsWith('/') &&
        !specifier.startsWith('package:')) {
      specifier = './$specifier';
    }
    return _imports.putIfAbsent(specifier, () {
      final name = _nameOf(specifier);
      var free = name;
      for (var i = 2; _imports.containsValue(free); i++) {
        free = '$name$i';
      }
      return free;
    });
  }

  /// Whether [element] needs several lines: something in it does not flow
  /// with text.
  bool _isWide(Element element) =>
      element.localName != 'pre' &&
      _module(element) == null &&
      (const {'html', 'head', 'body'}.contains(element.localName) ||
          element.children.any(
            (child) => !_flows.contains(child.localName) || _isWide(child),
          ));

  /// Whether [node] is the script of LAHG, which pages get by themselves.
  static bool _isRuntime(Node node) =>
      node is Element &&
      node.localName == 'script' &&
      (node.attributes['src'] ?? '').startsWith('/_lahg/');

  static bool _isAllowed(Element script) {
    final type = (script.attributes['type'] ?? '').trim().toLowerCase();
    if (type.endsWith('json') || type == 'speculationrules') return true;
    return RegExp(
      r'^\s*(https?:)?//',
      caseSensitive: false,
    ).hasMatch(script.attributes['src'] ?? '');
  }

  // -------------------------------------------------------------------------
  // Texts
  // -------------------------------------------------------------------------

  static String _escape(String text) => text
      .replaceAll('&', '&amp;')
      .replaceAll('<', '&lt;')
      .replaceAll('>', '&gt;')
      .replaceAll('"', '&quot;')
      .replaceAll('\u00a0', '&nbsp;');

  static String _text(String text) => text
      .replaceAll(RegExp(r'[ \t\r\n\f]+'), ' ')
      .splitMapJoin(
        RegExp('[{}]'),
        onMatch: (match) => "{'${match[0]}'}",
        onNonMatch: (part) => _escape(part).replaceAll('&quot;', '"'),
      );

  static String _literal(String text) {
    if (text.isEmpty) return '';
    final escaped = text
        .replaceAll(r'\', r'\\')
        .replaceAll("'", r"\'")
        .replaceAll('\r', '')
        .replaceAll('\n', r'\n')
        .replaceAll('\t', r'\t');
    return "{'$escaped'}";
  }

  static String _template(String text) =>
      '`${text.replaceAll('\r', '').replaceAll(r'\', r'\\').replaceAll('`', r'\`').replaceAll(r'${', r'\${')}`';

  static String _comment(Comment comment) =>
      (comment.data ?? '').replaceAll('*/', '* /');

  /// `contact-form.html` is `ContactForm`; what cannot be a name is `Page`.
  static String _nameOf(String path) {
    final name = p.posix
        .basenameWithoutExtension(path.replaceAll(r'\', '/'))
        .split(RegExp('[^A-Za-z0-9]+'))
        .where((word) => word.isNotEmpty)
        .map((word) => word[0].toUpperCase() + word.substring(1))
        .join();
    return RegExp('^[A-Z]').hasMatch(name) ? name : 'Page$name';
  }

  static const _renamed = {'class': 'className', 'for': 'htmlFor'};

  static const _void = {
    'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', //
    'meta', 'param', 'source', 'track', 'wbr',
  };

  /// Elements that stand in a line of text, where a space between them shows.
  static const _flows = {
    'a', 'abbr', 'b', 'bdi', 'bdo', 'br', 'button', 'cite', 'code', //
    'data', 'del', 'dfn', 'em', 'i', 'img', 'input', 'ins', 'kbd', 'label',
    'mark', 'meter', 'output', 'picture', 'progress', 'q', 's', 'samp',
    'select', 'small', 'span', 'strong', 'sub', 'sup', 'svg', 'textarea',
    'time', 'u', 'var', 'wbr',
  };
}
