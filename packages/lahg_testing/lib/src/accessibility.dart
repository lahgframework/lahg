import 'package:html/dom.dart';
import 'package:test/test.dart';

import 'component.dart';

/// Matches a [Rendered], [Document] or [Element] in which [accessibilityProblems]
/// finds nothing.
const Matcher isAccessible = _IsAccessible();

class _IsAccessible extends Matcher {
  const _IsAccessible();

  @override
  Description describe(Description description) =>
      description.add('markup without accessibility problems');

  @override
  bool matches(Object? item, Map<Object?, Object?> matchState) =>
      accessibilityProblems(_nodeOf(item)).isEmpty;

  @override
  Description describeMismatch(
    Object? item,
    Description mismatchDescription,
    Map<Object?, Object?> matchState,
    bool verbose,
  ) => mismatchDescription.add(
    'has:\n${accessibilityProblems(_nodeOf(item)).join('\n')}',
  );

  static Node _nodeOf(Object? item) => switch (item) {
    Rendered(:final document) => document,
    Node() => item,
    _ => throw ArgumentError.value(item, 'item', 'is not markup'),
  };
}

/// What in [root] keeps people who use a keyboard or a screen reader out, as
/// far as markup alone can tell:
///
/// * fields, buttons, links and dialogs without an accessible name,
/// * images without `alt`,
/// * ids used twice, and `aria-labelledby`, `aria-describedby`,
///   `aria-controls` or `for` pointing at an id that is not there,
/// * roles that need a keyboard on something that cannot be focused,
/// * something focusable inside `aria-hidden`.
///
/// It does not look at colors, order or behavior: no findings do not prove
/// that a page is accessible.
List<String> accessibilityProblems(Node root) {
  final elements = _elements(root).toList();
  final ids = <String>{};
  final problems = <String>[];
  for (final element in elements) {
    final id = element.id;
    if (id.isNotEmpty && !ids.add(id))
      problems.add('the id "$id" is used twice');
  }
  for (final element in elements) {
    final tag = element.localName!;
    final role = roleOf(element);
    String shown() {
      final copy = element.clone(false).outerHtml;
      return copy.length > 160 ? '${copy.substring(0, 160)}…' : copy;
    }

    for (final attribute in const [
      'aria-labelledby',
      'aria-describedby',
      'aria-controls',
      'aria-errormessage',
      'for',
    ]) {
      for (final id in _words(element.attributes[attribute])) {
        if (!ids.contains(id)) {
          problems.add(
            '$attribute names "$id", which is not there: ${shown()}',
          );
        }
      }
    }
    if (_isHidden(element)) {
      if (_hiddenByAria(element) && _isFocusable(element)) {
        problems.add('focusable, but hidden from screen readers: ${shown()}');
      }
      continue;
    }
    if (tag == 'img' && !element.attributes.containsKey('alt')) {
      problems.add('image without alt: ${shown()}');
    } else if (_needName.contains(role) && accessibleName(element).isEmpty) {
      problems.add('$role without an accessible name: ${shown()}');
    }
    // One that is disabled need not be focused, like those of HTML.
    if (_needFocus.contains(role) &&
        element.attributes['aria-disabled'] != 'true' &&
        !_isFocusable(element, orDisabled: true)) {
      problems.add('$role that cannot be focused: ${shown()}');
    }
  }
  return problems;
}

const Set<String> _needFocus = {
  'button', 'link', 'checkbox', 'radio', 'switch', 'textbox', //
  'searchbox', 'combobox', 'listbox', 'slider', 'spinbutton',
};
const Set<String> _needName = {
  ..._needFocus, 'dialog', 'alertdialog', 'img', //
};

/// The role of [element]: the one it states, or the one HTML gives it. `null`
/// when it has none that matters to assistive technology.
String? roleOf(Element element) {
  final stated = _words(element.attributes['role']).firstOrNull;
  if (stated != null) return stated;
  final type = element.attributes['type']?.toLowerCase();
  return switch (element.localName) {
    'button' || 'summary' => 'button',
    'a' || 'area' when element.attributes.containsKey('href') => 'link',
    'input' => switch (type) {
      'hidden' => null,
      'button' || 'submit' || 'reset' || 'image' => 'button',
      'checkbox' => 'checkbox',
      'radio' => 'radio',
      'range' => 'slider',
      'number' => 'spinbutton',
      'search' => 'searchbox',
      // The rest has no role of its own but is used, and named, like one.
      _ => 'textbox',
    },
    'textarea' => 'textbox',
    'select' =>
      element.attributes.containsKey('multiple') ||
              (int.tryParse(element.attributes['size'] ?? '') ?? 1) > 1
          ? 'listbox'
          : 'combobox',
    'option' => 'option',
    'img' => element.attributes['alt'] == '' ? null : 'img',
    'dialog' => 'dialog',
    'nav' => 'navigation',
    'main' => 'main',
    'form' => 'form',
    'article' => 'article',
    'ul' || 'ol' => 'list',
    'li' => 'listitem',
    'table' => 'table',
    'fieldset' => 'group',
    'output' => 'status',
    'progress' => 'progressbar',
    'h1' || 'h2' || 'h3' || 'h4' || 'h5' || 'h6' => 'heading',
    _ => null,
  };
}

/// The name assistive technology announces [element] by, worked out from
/// `aria-labelledby`, `aria-label`, labels, contents and `title`.
String accessibleName(Element element) {
  final byId = [
    for (final id in _words(element.attributes['aria-labelledby']))
      if (_byId(element, id) case final label?) _content(label),
  ].join(' ').trim();
  if (byId.isNotEmpty) return byId;
  if (_text(element.attributes['aria-label']) case final label?) return label;

  final tag = element.localName;
  if (const {'input', 'select', 'textarea'}.contains(tag)) {
    final type = element.attributes['type']?.toLowerCase();
    if (const {'submit', 'reset', 'button'}.contains(type)) {
      final value = _text(element.attributes['value']);
      if (value != null) return value;
      if (type != 'button') return type == 'submit' ? 'Submit' : 'Reset';
    }
    if (type == 'image') return _text(element.attributes['alt']) ?? '';
    final labels = [
      for (final label in _elements(_rootOf(element)))
        if (label.localName == 'label' &&
            (element.id.isNotEmpty && label.attributes['for'] == element.id ||
                !label.attributes.containsKey('for') &&
                    _ancestors(element).contains(label)))
          _content(label, without: element),
    ].join(' ').trim();
    if (labels.isNotEmpty) return labels;
  } else if (tag == 'img') {
    return _text(element.attributes['alt']) ?? '';
  } else if (tag == 'fieldset') {
    final legend = element.children
        .where((child) => child.localName == 'legend')
        .firstOrNull;
    if (legend != null) return _content(legend);
  } else if (const {
    'button', 'link', 'heading', 'option', 'tab', 'menuitem', //
    'checkbox', 'radio', 'switch',
  }.contains(roleOf(element))) {
    final content = _content(element);
    if (content.isNotEmpty) return content;
  }
  return _text(element.attributes['title']) ?? '';
}

/// What a screen reader reads of [element]'s contents.
String _content(Element element, {Element? without}) {
  final buffer = StringBuffer();
  void visit(Node node) {
    if (node is Text) buffer.write(node.data);
    if (node is! Element || node == without) return;
    if (node != element && _hidesItself(node)) return;
    if (const {'script', 'style'}.contains(node.localName)) return;
    final own = node == element
        ? null
        : _text(node.attributes['aria-label']) ??
              (node.localName == 'img' ? node.attributes['alt'] : null);
    if (own != null) {
      buffer.write(' $own ');
      return;
    }
    node.nodes.forEach(visit);
  }

  visit(element);
  return _text('$buffer') ?? '';
}

bool _hidesItself(Element element) =>
    element.attributes.containsKey('hidden') ||
    element.attributes['aria-hidden'] == 'true';

bool _hiddenByAria(Element element) =>
    _ancestors(element)
        .followedBy([element])
        .every((e) => !e.attributes.containsKey('hidden'));

bool _isHidden(Element element) =>
    element.localName == 'input' &&
        element.attributes['type']?.toLowerCase() == 'hidden' ||
    _hidesItself(element) ||
    _ancestors(element).any(_hidesItself);

bool _isFocusable(Element element, {bool orDisabled = false}) {
  final tabIndex = int.tryParse(element.attributes['tabindex'] ?? '');
  final native = switch (element.localName) {
    'button' || 'select' || 'textarea' || 'summary' => true,
    'input' => element.attributes['type']?.toLowerCase() != 'hidden',
    'a' || 'area' => element.attributes.containsKey('href'),
    _ => false,
  };
  if (native) {
    return orDisabled ||
        !element.attributes.containsKey('disabled') && (tabIndex ?? 0) >= 0;
  }
  return tabIndex != null && (orDisabled || tabIndex >= 0);
}

Iterable<Element> _ancestors(Element element) sync* {
  for (var e = element.parent; e != null; e = e.parent) {
    yield e;
  }
}

Node _rootOf(Node node) {
  while (node.parentNode != null) {
    node = node.parentNode!;
  }
  return node;
}

Element? _byId(Element element, String id) =>
    _elements(_rootOf(element))
        .where((candidate) => candidate.id == id)
        .firstOrNull;

Iterable<Element> _elements(Node root) sync* {
  if (root is Element) yield root;
  if (root is Element && root.localName == 'template') return; // not shown
  for (final child in root.nodes) {
    yield* _elements(child);
  }
}

List<String> _words(String? text) =>
    text?.split(RegExp(r'\s+')).where((word) => word.isNotEmpty).toList() ??
    const [];

String? _text(String? text) {
  final plain = text?.replaceAll(RegExp(r'\s+'), ' ').trim();
  return plain == null || plain.isEmpty ? null : plain;
}
