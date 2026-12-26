/// How values become attributes of an element, on the server and again in the
/// browser when state changes.
library;

import 'operators.dart';
import 'style.dart';

/// The text of the attribute [name] for [value], or `null` to leave the
/// attribute out.
///
/// `true` gives an empty attribute and `false` none, except where HTML
/// defines the words: `aria-expanded={false}` says something else than no
/// `aria-expanded` at all.
String? attributeText(String name, Object? value) {
  if (value == null) return null;
  if (value is bool) {
    if (_hasWords(name)) return '$value';
    return value ? '' : null;
  }
  if (value is Map && name == 'style') {
    final css = styleObjectToCss(value);
    return css.isEmpty ? null : css;
  }
  if (value is List) return value.map(stringify).join(' ');
  return stringify(value);
}

bool _hasWords(String name) =>
    name.startsWith('aria-') ||
    switch (name.toLowerCase()) {
      'contenteditable' || 'draggable' || 'spellcheck' => true,
      _ => false,
    };

/// Whether [name] can be the name of an attribute.
///
/// Names in a page are written by its author, but `{...values}` takes them
/// from data: one with a space or `>` in it would start another attribute, or
/// end the tag.
bool isAttributeName(String name) => _attributeName.hasMatch(name);

final RegExp _attributeName = RegExp('^[^\\s"\'<>/=\\x00-\\x1f\\x7f-\\x9f]+\$');

/// Whether [name] is an attribute whose text a browser runs as a script.
bool isScriptAttribute(String name) => _handler.hasMatch(name);

final RegExp _handler = RegExp('^on[a-z]', caseSensitive: false);

/// [value] for the attribute [name], made harmless when it is a `javascript:`
/// address in a place that a browser opens.
///
/// Such an address runs as part of the page. It reaches one where a page links
/// to what a user has entered.
String safeAttribute(String name, String value) =>
    _opensAddress(name) && isScriptUrl(value) ? 'unsafe:$value' : value;

bool _opensAddress(String name) => switch (name.toLowerCase()) {
  'href' ||
  'xlink:href' ||
  'xlinkhref' ||
  'src' ||
  'action' ||
  'formaction' ||
  'data' => true,
  _ => false,
};

/// Whether a browser takes [url] for a `javascript:` address: it ignores
/// control characters and spaces in front, and line breaks and tabs inside.
bool isScriptUrl(String url) => _scriptUrl.hasMatch(url);

final RegExp _scriptUrl = RegExp(
  '^[\\x00-\\x20]*${'javascript'.split('').join('[\\t\\n\\r]*')}[\\t\\n\\r]*:',
  caseSensitive: false,
);
