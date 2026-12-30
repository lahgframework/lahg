/// What may be written at a position of a module.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_dom/lahg_dom.dart';

import 'module.dart';
import 'project.dart';

/// What a suggestion stands for; editors show an icon for it.
enum SuggestionKind {
  component,
  tag,
  attribute,
  event,
  function,
  variable,
  keyword,
  file,
}

/// One entry of a completion list.
class Suggestion {
  const Suggestion(this.label, this.kind, {this.detail, String? insert})
    : insert = insert ?? label;

  final String label;
  final SuggestionKind kind;
  final String? detail;

  /// The text to write; [label] unless they differ.
  final String insert;
}

/// Suggestions at [offset] of the file at [path], whose text is [text].
///
/// [names] are those of the last version that parsed: while someone types, the
/// current one rarely does.
List<Suggestion> completionsAt(
  LahgProject project,
  String path,
  String text,
  int offset, {
  ModuleNames? names,
}) {
  final before = text.substring(0, offset);

  final import = RegExp(r'''\bimport\b[^;'"]*['"]([^'"\n]*)$''')
      .firstMatch(before);
  if (import != null) return _files(path, import.group(1)!);

  final visible = names?.visibleAt(offset) ?? const {};
  if (RegExp(r'<[A-Za-z][\w.]*$|<$').hasMatch(before)) {
    return [
      for (final declaration in visible.values)
        if (ModuleNames.isComponent(declaration.name))
          Suggestion(
            declaration.name,
            SuggestionKind.component,
            detail: _detail(declaration),
          ),
      for (final tag in _tags) Suggestion(tag, SuggestionKind.tag),
    ];
  }

  final tag = _openTag(before);
  if (tag != null) {
    if (ModuleNames.isComponent(tag)) {
      return [
        for (final prop in _propsOf(project, path, visible[tag]))
          Suggestion(prop, SuggestionKind.attribute, insert: '$prop={}'),
      ];
    }
    return [
      for (final name in [..._attributes, ...?_attributesOf[tag]])
        Suggestion(name, SuggestionKind.attribute, insert: '$name=""'),
      for (final name in _flags)
        if (_attributesOf['$tag!']?.contains(name) ?? false)
          Suggestion(name, SuggestionKind.attribute),
      const Suggestion('style', SuggestionKind.attribute, insert: 'style={}'),
      const Suggestion('key', SuggestionKind.attribute, insert: 'key={}'),
      for (final name in _events)
        Suggestion(name, SuggestionKind.event, insert: '$name={}'),
    ];
  }

  if (RegExp(r'\bcycle\.(navigator\.|window\.)?\w*$').firstMatch(before)
      case final cycle?) {
    final members = switch (cycle.group(1)) {
      null => _cycle,
      'window.' => _window,
      _ => _navigator,
    };
    return [
      for (final MapEntry(:key, :value) in members.entries)
        Suggestion(key, SuggestionKind.function, detail: value),
    ];
  }
  if (RegExp(r'\b(\w+)\.\w*$').firstMatch(before)?.group(1) case final name?
      when RegExp('\\b(const|let)\\s+$name\\s*=\\s*cycle\\.element\\(')
          .hasMatch(before)) {
    return [
      for (final MapEntry(:key, :value) in _element.entries)
        Suggestion(key, SuggestionKind.function, detail: value),
    ];
  }
  // After a dot come the members of a value, which only exists at run time.
  if (RegExp(r'\.\w*$').hasMatch(before)) return const [];
  return [
    for (final declaration in visible.values)
      Suggestion(
        declaration.name,
        declaration.kind == DeclarationKind.function
            ? SuggestionKind.function
            : SuggestionKind.variable,
        detail: _detail(declaration),
      ),
    for (final name in builtinNames)
      if (!visible.containsKey(name))
        Suggestion(name, SuggestionKind.function, detail: 'lahg'),
    for (final keyword in _keywords)
      Suggestion(keyword, SuggestionKind.keyword),
  ];
}

String _detail(Declaration declaration) => switch (declaration.kind) {
  DeclarationKind.import => "from '${declaration.import!.source}'",
  final kind => kind.name,
};

/// The name of the tag whose attributes are being written at the end of
/// [before], or `null` when that is not where it ends.
String? _openTag(String before) {
  var depth = 0;
  String? quote;
  // Backwards to the `<`, skipping attribute values. The scan ends at the
  // first character that cannot belong to a tag.
  for (var i = before.length - 1; i >= 0; i--) {
    final char = before[i];
    if (quote != null) {
      if (char == quote) quote = null;
      continue;
    }
    switch (char) {
      case '}':
        depth++;
      case '{':
        if (--depth < 0) return null;
      case '"' || "'" when depth == 0:
        quote = char;
      case '>' when depth == 0:
        return null;
      case ';' when depth == 0:
        return null;
      case '<' when depth == 0:
        final match = RegExp(r'^<([A-Za-z][\w.:-]*)\s')
            .firstMatch(before.substring(i));
        // `name=` waits for a value, not for another attribute.
        return before.trimRight().endsWith('=') ? null : match?.group(1);
    }
  }
  return null;
}

/// Names the component [declaration] takes out of its props.
List<String> _propsOf(
  LahgProject project,
  String path,
  Declaration? declaration,
) {
  if (declaration == null) return const [];
  final target = definitionOf(project, path, declaration);
  final statements = project.module(target.path)?.names?.statements;
  if (statements == null) return const [];
  for (final statement in statements) {
    final params = switch (statement) {
      FunctionDeclaration(:final name, :final params)
          when name == target.name =>
        params,
      VariableDeclaration(
        :final name,
        initializer: ArrowFunctionExpression(:final params),
      )
          when name == target.name =>
        params,
      _ => null,
    };
    if (params == null) continue;
    return [
      for (final param in params)
        if (param.destructured &&
            param.argIndex == 0 &&
            param.name != 'children')
          param.name,
    ];
  }
  return const [];
}

/// Where [declaration], made in the module at [path], comes from: through
/// imports to the module that defines the name.
({String path, String? name, SourceSpan? span}) definitionOf(
  LahgProject project,
  String path,
  Declaration declaration,
) {
  final seen = <Declaration>{};
  var file = LahgRuntime.normalizePath(path);
  var current = declaration;
  while (seen.add(current)) {
    final import = current.import;
    if (import == null) break;
    final String target;
    try {
      target = project.resolve(file, import.source);
    } on LahgException {
      break;
    }
    final module = project.module(target);
    if (module == null) break;
    file = target;
    final names = module.names;
    if (names == null) return (path: file, name: null, span: null);
    var name = current.exported;
    if (name == null) {
      final exported = names.statements
          .whereType<ExportDefaultStatement>()
          .firstOrNull
          ?.expression;
      if (exported is! IdentifierExpression) {
        return (path: file, name: null, span: exported?.span);
      }
      name = exported.name;
    }
    final next = names.module.declarations[name];
    if (next == null) return (path: file, name: null, span: null);
    current = next;
  }
  return (path: file, name: current.name, span: current.span);
}

/// Files an import of [typed] could name, relative to the module at [path].
List<Suggestion> _files(String path, String typed) {
  if (!typed.startsWith('.')) {
    return const [
      Suggestion('./', SuggestionKind.file),
      Suggestion('../', SuggestionKind.file),
    ];
  }
  final folder = typed.substring(0, typed.lastIndexOf('/') + 1);
  final directory = Directory('${File(path).parent.path}/$folder');
  try {
    final self = path.split('/').last;
    return [
      for (final entry in directory.listSync()) ...[
        if (entry.uri.pathSegments.lastWhere((s) => s.isNotEmpty)
            case final name
            when !name.startsWith('.') &&
                name != self &&
                (entry is Directory ||
                    RegExp(r'\.(lah|jsx|css)$').hasMatch(name)))
          Suggestion(entry is Directory ? '$name/' : name, SuggestionKind.file),
      ],
    ]..sort((a, b) => a.label.compareTo(b.label));
  } on FileSystemException {
    return const [];
  }
}

const _cycle = {
  'state': 'a value that the page follows',
  'query': 'asks a server function when the page is open',
  'action': 'calls a server function from an event handler',
  'navigator': 'opens other pages of the site',
  'element': 'an element of the page, for handlers to work with',
  'window': 'the window of the browser: its size, scrolling, the clipboard',
  'on': "hears an event of the whole page: on('keydown', close, { key: 'Escape' })",
  'after': 'does something once, after some milliseconds',
  'every': 'does something again and again, every so many milliseconds',
  'memo': 'a value that is worked out',
  'effect': 'runs after the render',
  'cleanup': 'runs when the render is over',
  'ref': 'a value that nothing follows',
  'id': 'an id that no other element has',
  'service': 'a group of server functions',
};

const _navigator = {
  'to': "opens a page: to('/tasks/:id', { id: task.id })",
  'replace': 'opens a page in the place of this one',
  'back': 'does what the back button does',
  'setQuery': "changes the address after ?: setQuery({ filter: 'done' })",
};

final _window = {
  for (final MapEntry(:key, :value) in windowValues.entries) key: value.summary,
  for (final MapEntry(:key, :value) in windowMethods.entries)
    key: _described(key, value),
};

final _element = {
  for (final MapEntry(:key, :value) in elementMethods.entries)
    key: _described(key, value),
  findMethod: "an element in it: $findMethod('li')",
  ...elementValues,
};

String _described(String name, DomMethod method) => method.example.isEmpty
    ? method.summary
    : '${method.summary}: $name(${method.example})';

const _keywords = [
  'const', 'let', 'function', 'return', 'if', 'else', 'for', 'while', //
  'try', 'catch', 'finally', 'throw', 'break', 'continue', 'import', 'export',
  'default', 'from', 'true', 'false', 'null', 'typeof',
];

const _tags = [
  'a', 'article', 'aside', 'audio', 'b', 'blockquote', 'br', 'button', //
  'canvas', 'caption', 'code', 'dd', 'details', 'dialog', 'div', 'dl', 'dt',
  'em', 'fieldset', 'figcaption', 'figure', 'footer', 'form', 'h1', 'h2',
  'h3', 'h4', 'h5', 'h6', 'header', 'hr', 'i', 'iframe', 'img', 'input',
  'label', 'legend', 'li', 'link', 'main', 'meta', 'nav', 'ol', 'optgroup',
  'option', 'p', 'picture', 'pre', 'progress', 'section', 'select', 'small',
  'source', 'span', 'strong', 'sub', 'summary', 'sup', 'svg', 'table',
  'tbody', 'td', 'template', 'textarea', 'tfoot', 'th', 'thead', 'time',
  'title', 'tr', 'u', 'ul', 'video',
];

const _attributes = [
  'className', 'id', 'title', 'role', 'lang', 'dir', 'tabIndex', //
  'aria-label', 'aria-hidden', 'aria-live', 'aria-describedby',
];

const _attributesOf = {
  'a': ['href', 'target', 'rel'],
  'audio': ['src'],
  'button': ['type', 'name', 'value', 'formAction', 'formMethod'],
  'button!': ['disabled'],
  'form': ['action', 'method', 'encType', 'autoComplete'],
  'iframe': ['src', 'width', 'height', 'loading'],
  'img': ['src', 'alt', 'width', 'height', 'loading', 'srcSet', 'sizes'],
  'input': [
    'type', 'name', 'value', 'defaultValue', 'placeholder', 'min', 'max', //
    'step', 'minLength', 'maxLength', 'pattern', 'autoComplete',
  ],
  'input!': ['checked', 'disabled', 'readOnly', 'required', 'multiple'],
  'label': ['htmlFor'],
  'link': ['rel', 'href', 'type', 'media'],
  'meta': ['name', 'content', 'charSet', 'property'],
  'option': ['value'],
  'option!': ['disabled', 'selected'],
  'select': ['name', 'value'],
  'select!': ['disabled', 'required', 'multiple'],
  'source': ['src', 'srcSet', 'type', 'media'],
  'td': ['colSpan', 'rowSpan'],
  'textarea': ['name', 'value', 'placeholder', 'rows', 'cols'],
  'textarea!': ['disabled', 'readOnly', 'required'],
  'th': ['colSpan', 'rowSpan', 'scope'],
  'time': ['dateTime'],
  'video': ['src', 'poster', 'width', 'height'],
};

const _flags = [
  'checked', 'disabled', 'multiple', 'readOnly', 'required', 'selected', //
];

const _events = [
  'onClick', 'onChange', 'onInput', 'onSubmit', 'onKeyDown', 'onKeyUp', //
  'onFocus', 'onBlur', 'onFocusIn', 'onFocusOut', 'onMouseEnter',
  'onMouseLeave', 'onPointerDown', 'onPointerMove', 'onPointerUp',
  'onDoubleClick', 'onContextMenu', 'onWheel', 'onScroll', 'onPaste',
  'onDragStart', 'onDragOver', 'onDrop', 'onDragEnd', 'onToggle',
  'onBeforeToggle', 'onLoad', 'onError',
];
