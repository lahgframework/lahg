/// What may be written at a position of a module.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_dom/lahg_dom.dart';

import 'html.dart';
import 'module.dart';
import 'needs.dart';
import 'place.dart';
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
  const Suggestion(
    this.label,
    this.kind, {
    this.detail,
    String? insert,
    this.snippet,
    this.isFirst = false,
  }) : insert = insert ?? label;

  final String label;
  final SuggestionKind kind;
  final String? detail;

  /// The text to write; [label] unless they differ.
  final String insert;

  /// [insert] with the places to fill in, as the snippets of the Language
  /// Server Protocol have them: `img src="$1" alt="$2" />`. `null` when there
  /// are none.
  final String? snippet;

  /// Whether it belongs before the others: something needed is missing.
  final bool isFirst;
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
  final place = Place.at(text, offset);
  switch (place.kind) {
    case PlaceKind.tag:
      final rest = restOfTag(text, _endOfName(text, offset));
      return [
        for (final declaration in visible.values)
          if (ModuleNames.isComponent(declaration.name))
            Suggestion(
              declaration.name,
              SuggestionKind.component,
              detail: _detail(declaration),
              snippet: rest.isTag
                  ? null
                  : _componentSnippet(
                      declaration.name,
                      propsOf(project, path, declaration),
                    ),
            ),
        for (final tag in htmlTags)
          Suggestion(
            tag,
            SuggestionKind.tag,
            snippet: rest.isTag ? null : _elementSnippet(tag),
          ),
      ];
    case PlaceKind.closingTag:
      final open = place.open;
      if (open == null) return const [];
      final end = _endOfName(text, offset);
      final isClosed = end < text.length && text[end] == '>';
      if (isClosed && open.isEmpty) return const [];
      return [
        Suggestion(
          open.isEmpty ? '>' : open,
          SuggestionKind.tag,
          insert: isClosed ? open : '$open>',
        ),
      ];
    case PlaceKind.attribute:
      return _attributes(project, path, text, offset, place, visible);
    case PlaceKind.value ||
        PlaceKind.string ||
        PlaceKind.text ||
        PlaceKind.nothing:
      return const [];
    case PlaceKind.code:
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

/// Where the name ends that [offset] is in.
int _endOfName(String text, int offset) =>
    RegExp(r'[\w.:-]*').matchAsPrefix(text, offset)!.end;

// ---------------------------------------------------------------------------
// Tags and attributes
// ---------------------------------------------------------------------------

/// The HTML element [tag] with the attributes it is of little use without;
/// `null` when its name is enough.
String? _elementSnippet(String tag) {
  final usual = usualAttributes[tag];
  if (usual == null) return null;
  return _filledIn(tag, [
    for (final name in usual)
      (name, !codeAttributes.contains(name), valuesOf(tag, name)),
  ], hasContent: !voidElements.contains(tag) && !emptyElements.contains(tag));
}

/// The component [name] with everything it needs; `null` when that is nothing
/// or not known.
String? _componentSnippet(String name, ComponentProps? component) {
  if (component == null || component.needs.isEmpty) return null;
  final needed = {for (final need in component.needs) need.names.first};
  return _filledIn(name, [
    for (final prop in component.props)
      // What is not open cannot be seen, though that is no mistake.
      if (needed.remove(prop.name) || prop.name == 'open')
        (prop.name, prop.isText, prop.values),
    for (final name in needed)
      if (name != 'children') (name, true, const []),
  ], hasContent: needed.contains('children'));
}

String _filledIn(
  String tag,
  List<(String, bool, List<String>)> attributes, {
  required bool hasContent,
}) => [
  tag,
  for (final (index, (name, isText, values)) in attributes.indexed)
    ' ${_given(name, isText, values, index + 1)}',
  hasContent ? '>\$0</$tag>' : ' />',
].join();

/// `name="…"` or `name={…}`, with the place to fill in that has [number]. With
/// [values], the editor offers them there.
String _given(String name, bool isText, List<String> values, int number) {
  if (name == 'style') return '$name={{ \$$number }}';
  if (!isText) return '$name={\$$number}';
  if (values.isEmpty) return '$name="\$$number"';
  final choice = values
      .map((v) => v.replaceAllMapped(RegExp(r'[\\,|$}]'), (m) => '\\${m[0]}'))
      .join(',');
  return '$name="\${$number|$choice|}"';
}

List<Suggestion> _attributes(
  LahgProject project,
  String path,
  String text,
  int offset,
  Place place,
  Map<String, Declaration> visible,
) {
  final tag = place.tag!;
  final end = _endOfName(text, offset);
  final given = {...place.given, ...restOfTag(text, end).given};
  // A name that has a value already only changes.
  final hasValue = RegExp(r'\s*=(?!>)').matchAsPrefix(text, end) != null;
  final isComponent = ModuleNames.isComponent(tag);
  final component = isComponent ? propsOf(project, path, visible[tag]) : null;
  final needs = isComponent ? component?.needs : needsOf(tag);
  final missing = {
    for (final need in needs ?? const <Need>[])
      if (!need.metBy(given))
        need.names.firstWhere((name) => name != 'children', orElse: () => ''),
  };

  Suggestion attribute(
    String name, {
    bool isText = true,
    List<String> values = const [],
    SuggestionKind kind = SuggestionKind.attribute,
  }) => Suggestion(
    name,
    kind,
    detail: missing.contains(name) ? 'required' : null,
    insert: hasValue
        ? name
        : isText
        ? '$name=""'
        : '$name={}',
    snippet: hasValue ? null : _given(name, isText, values, 1),
    isFirst: missing.contains(name),
  );

  final found = [
    if (isComponent) ...[
      for (final prop in component?.props ?? const <Prop>[])
        attribute(prop.name, isText: prop.isText, values: prop.values),
      for (final name in missing)
        if (name.startsWith('aria-')) attribute(name),
    ] else ...[
      for (final name in {
        ...?usualAttributes[tag],
        ...?attributesOf[tag],
        ...commonAttributes,
        'style',
        'key',
      })
        attribute(
          name,
          isText: !codeAttributes.contains(name),
          values: valuesOf(tag, name),
        ),
      for (final name in htmlFlags[tag] ?? const <String>[])
        Suggestion(name, SuggestionKind.attribute),
      for (final name in htmlEvents)
        attribute(name, isText: false, kind: SuggestionKind.event),
    ],
  ];
  return [
    for (final isFirst in [true, false])
      for (final suggestion in found)
        if (suggestion.isFirst == isFirst && !given.contains(suggestion.label))
          suggestion,
  ];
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
                (entry is Directory || RegExp(r'\.(lah|css)$').hasMatch(name)))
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
