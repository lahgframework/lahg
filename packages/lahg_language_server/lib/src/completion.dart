/// What may be written at a position of a module.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

import 'application.dart';
import 'css.dart';
import 'explain.dart';
import 'html.dart';
import 'imports.dart';
import 'members.dart';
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
  value,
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
    this.import,
    this.explanation,
    this.start,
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

  /// What to add to the imports of the file, for a component it does not have
  /// yet.
  final TextInsert? import;

  /// What it is, in Markdown.
  final String? explanation;

  /// Where that which [insert] replaces begins, if not at the word that is
  /// being written: what is a word differs, and `tasks.list` may be two.
  final int? start;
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

  final import = RegExp(
    r'''\b(?:import\b[^;'"]*|export\s*\{[^;'"]*\}\s*from\s*)['"]([^'"\n]*)$''',
  ).firstMatch(before);
  if (import != null) return _files(project, path, import.group(1)!);
  if (RegExp(r'''(?:^|\n)[ \t]*import\s[^;'"]*$''').hasMatch(before)) {
    return _imported(project, path, text, offset);
  }
  if (_inExportList.hasMatch(before) &&
      _toFrom.hasMatch(text.substring(offset))) {
    return _imported(project, path, text, offset);
  }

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
              explanation: explain(project, path, declaration),
            ),
        for (final component in importableFor(project, path))
          if (!visible.containsKey(component.name))
            if (importOf(project, path, text, component) case final import?)
              Suggestion(
                component.name,
                SuggestionKind.component,
                detail: "import from '${component.source}'",
                snippet: rest.isTag
                    ? null
                    : _componentSnippet(
                        component.name,
                        propsOf(
                          project,
                          component.path,
                          component.declarationIn(project),
                        ),
                      ),
                import: import,
                explanation: switch (component.declarationIn(project)) {
                  final declaration? => explain(
                    project,
                    component.path,
                    declaration,
                  ),
                  null => null,
                },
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
    case PlaceKind.value || PlaceKind.string:
      if (namedAt(text, place) case final kind?) {
        return _names(project, text, offset, place, kind);
      }
      return _values(project, path, text, offset, place, names, visible);
    case PlaceKind.text || PlaceKind.nothing:
      return const [];
    case PlaceKind.code when place.attribute == 'style' && place.isKey:
      final given = text.substring(0, place.start);
      final object = given.substring(given.lastIndexOf('{') + 1);
      final written = {
        for (final key in RegExp(r'(\w+)\s*:').allMatches(object)) key[1],
      };
      final hasValue = text.startsWith(RegExp(r'\w*\s*:'), offset);
      return [
        for (final name in cssProperties)
          if (!written.contains(name))
            Suggestion(
              name,
              SuggestionKind.attribute,
              insert: hasValue ? name : '$name: ',
            ),
      ];
    case PlaceKind.code:
  }

  if (RegExp(r'\.\w*$').hasMatch(before)) {
    final service = RegExp(
      r'''(?<![\w$])service\s*\(\s*(['"])([^'"\n]+)\1\s*\)\s*\.\w*$''',
    ).firstMatch(before);
    if (service != null) {
      final group = '${service[2]}.';
      return [
        for (final MapEntry(key: name, value: function)
            in project.application.functions.entries)
          if (name.startsWith(group) && !name.contains('.', group.length))
            Suggestion(
              name.substring(group.length),
              SuggestionKind.function,
              detail: inputOf(function),
              explanation: explainFunction(
                function,
                sourceOf(project, function.file),
              ),
            ),
      ];
    }
    return [
      for (final MapEntry(:key, :value) in membersAt(before, place).entries)
        Suggestion(
          key,
          SuggestionKind.function,
          detail: value.isEmpty ? null : value,
        ),
    ];
  }
  return [
    for (final declaration in visible.values)
      Suggestion(
        declaration.name,
        declaration.kind == DeclarationKind.function
            ? SuggestionKind.function
            : SuggestionKind.variable,
        detail: _detail(declaration),
        explanation: explain(project, path, declaration),
      ),
    for (final name in builtinNames)
      if (!visible.containsKey(name))
        Suggestion(
          name,
          SuggestionKind.function,
          detail: 'lahg',
          explanation: builtinSummaries[name],
        ),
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
    explanation: isComponent
        ? explainProp(project, path, visible[tag], name)
        : attributeSummaries[name],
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

// ---------------------------------------------------------------------------
// Values
// ---------------------------------------------------------------------------

/// Attributes that name other elements of the page by their `id`.
const _references = {
  'htmlFor', 'aria-labelledby', 'aria-describedby', 'aria-controls', //
};

/// Attributes that take several names, with spaces between them.
const _lists = {'className', 'aria-labelledby', 'aria-describedby', 'rel'};

/// The server functions or pages of the application, for the text at [place].
List<Suggestion> _names(
  LahgProject project,
  String text,
  int offset,
  Place place,
  NameKind kind,
) {
  final application = project.application;
  final start = place.start;
  // In a list, those it has already.
  final list = RegExp(r'\breload\s*:\s*\[([^\]]*)$')
      .firstMatch(text.substring(0, start - 1));
  final given = {
    if (list != null)
      for (final name in RegExp(r'''['"]([^'"]*)['"]''').allMatches(list[1]!))
        name[1],
  };
  return switch (kind) {
    NameKind.function => [
      for (final MapEntry(key: name, value: function)
          in application.functions.entries)
        if (!given.contains(name))
          Suggestion(
            name,
            SuggestionKind.function,
            detail: inputOf(function),
            explanation: explainFunction(
              function,
              sourceOf(project, function.file),
            ),
            start: start,
          ),
    ],
    NameKind.service => [
      for (final name in application.services)
        Suggestion(name, SuggestionKind.value, start: start),
    ],
    NameKind.page || NameKind.link || NameKind.target => [
      for (final address in {
        if (kind == NameKind.target) ...application.targets,
        ...application.pages,
      })
        // Nothing fills in the `:id` of a link.
        if (kind == NameKind.page || !address.contains(RegExp('/[:*]')))
          Suggestion(
            address,
            SuggestionKind.file,
            detail: switch (application.fileOf(address)) {
              final file? => sourceOf(project, file),
              null => null,
            },
            start: start,
          ),
    ],
  };
}

/// What the text in quotes at [place] may be.
List<Suggestion> _values(
  LahgProject project,
  String path,
  String text,
  int offset,
  Place place,
  ModuleNames? names,
  Map<String, Declaration> visible,
) {
  final (tag, attribute) = (place.tag, place.attribute);
  if (tag == null || attribute == null) return const [];
  final List<String> values;
  if (attribute == 'className') {
    values = _classes(project, path, names);
  } else if (_references.contains(attribute)) {
    values = [
      ...{
        for (final id in RegExp(
          r'''\sid=(["'])([^"'\s]+)\1''',
        ).allMatches(text))
          id[2]!,
      },
    ];
  } else if (place.depth > 0) {
    return const []; // `{f('…')}` is for `f`
  } else if (ModuleNames.isComponent(tag)) {
    final prop = propsOf(
      project,
      path,
      visible[tag],
    )?.props.where((prop) => prop.name == attribute).firstOrNull;
    final own = prop?.values ?? const [];
    values = own.isEmpty ? valuesOf('', attribute) : own;
  } else {
    values = valuesOf(tag, attribute);
  }
  // What is in the quotes already, apart from the word at the cursor.
  final written = <String>{};
  if (_lists.contains(attribute)) {
    final start = text.substring(place.start, offset).split(RegExp(r'\s+'));
    written.addAll(start.take(start.length - 1));
  } else if (text.substring(place.start, offset).contains(' ')) {
    return const [];
  }
  return [
    for (final value in values)
      if (!written.contains(value)) Suggestion(value, SuggestionKind.value),
  ];
}

/// The classes that the stylesheets have that the module at [path] imports,
/// itself or through other modules of the application. A component often
/// leaves that to the page: then they are those of all stylesheets.
List<String> _classes(LahgProject project, String path, ModuleNames? names) {
  final own = '${project.root}/';
  bool isOwnSheet(String file) =>
      file.startsWith(own) && file.toLowerCase().endsWith('.css');

  final sheets = <String>{};
  for (final import in names?.imports ?? const <ImportStatement>[]) {
    try {
      final target = project.resolve(
        LahgRuntime.normalizePath(path),
        import.source,
      );
      if (target.toLowerCase().endsWith('.css')) {
        sheets.add(target); // also that of a package: it was asked for
      } else if (target.startsWith(own)) {
        sheets.addAll(project.closureOf(target).where(isOwnSheet));
      }
    } on LahgException {
      continue;
    }
  }
  if (sheets.isEmpty) sheets.addAll(project.filesIn(project.root, '.css'));
  return [
    ...{for (final sheet in sheets) ...classesOf(project.textOf(sheet) ?? '')},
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

final RegExp _inExportList = RegExp(r'''(?:^|\n)[ \t]*export\s*\{[^{};'"]*$''');
final RegExp _toFrom = RegExp(r'''^[^{};'"]*\}\s*from\s*['"]''');

/// The names in `import { … } from '…'` and `export { … } from '…'` at
/// [offset], once it says from where.
List<Suggestion> _imported(
  LahgProject project,
  String path,
  String text,
  int offset,
) {
  final start = text.lastIndexOf(RegExp(r'\bimport\s|\bexport\s*\{'), offset);
  final written = text.substring(start, offset);
  final rest = RegExp(r'''^([^{}'";]*)\}\s*from\s*['"]([^'"\n]+)['"]''')
      .firstMatch(text.substring(offset));
  if (rest == null || !written.contains('{')) return const [];
  final String target;
  try {
    target = project.resolve(LahgRuntime.normalizePath(path), rest[2]!);
  } on LahgException {
    return const [];
  }
  final module = project.module(target);
  if (module == null) return const [];
  final before = written.substring(written.indexOf('{') + 1);
  final given = {
    // The word at the cursor is the one being written.
    for (final name in [
      ...before.split(',').reversed.skip(1),
      ...rest[1]!.split(',').skip(1),
    ])
      name.trim().split(RegExp(r'\s')).first,
  };
  return [
    for (final name in exportsOf(module))
      if (!given.contains(name))
        Suggestion(
          name,
          ModuleNames.isComponent(name)
              ? SuggestionKind.component
              : SuggestionKind.variable,
        ),
  ];
}

/// Files an import of [typed] could name, from the module at [path] or in a
/// package.
List<Suggestion> _files(LahgProject project, String path, String typed) {
  final inPackage = RegExp(r'^package:(\w+)/(?!.*\.\.)(.*/)?')
      .firstMatch(typed);
  if (!typed.startsWith('.') && inPackage == null) {
    if (typed.contains('/')) return const [];
    return [
      if (!typed.startsWith('package:')) ...const [
        Suggestion('./', SuggestionKind.file),
        Suggestion('../', SuggestionKind.file),
      ],
      for (final MapEntry(key: name, value: lib) in project.packages.entries)
        if (project.filesIn(lib, '.lah').isNotEmpty)
          Suggestion(
            'package:$name/',
            SuggestionKind.file,
            // The colon ends a word, so what is before it stays.
            insert: typed.startsWith('package:') ? '$name/' : null,
          ),
    ];
  }
  final String folder;
  if (inPackage != null) {
    final lib = project.packages[inPackage[1]];
    if (lib == null) return const [];
    folder = '$lib/${inPackage[2] ?? ''}';
  } else {
    folder =
        '${File(path).parent.path}/'
        '${typed.substring(0, typed.lastIndexOf('/') + 1)}';
  }
  final directory = Directory(folder);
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

const _keywords = [
  'const', 'let', 'function', 'return', 'if', 'else', 'for', 'while', //
  'try', 'catch', 'finally', 'throw', 'break', 'continue', 'import', 'export',
  'default', 'from', 'true', 'false', 'null', 'typeof',
];
