/// What a name means, for those who read the code or choose a suggestion: the
/// comment above its declaration, and what it takes.
library;

import 'package:lahg_compiler/lahg_compiler.dart';

import 'application.dart';
import 'comment.dart';
import 'completion.dart';
import 'dart_code.dart';
import 'members.dart';
import 'module.dart';
import 'needs.dart';
import 'place.dart';
import 'project.dart';

/// An explanation in Markdown of what is written from [start] to [end].
class Explanation {
  const Explanation(this.text, this.start, this.end);

  final String text;
  final int start;
  final int end;
}

/// Explains what is written at [offset] of the file at [path], whose text is
/// [text]; `null` when there is nothing to say about it.
///
/// [names] are those of the last version that parsed.
Explanation? explanationAt(
  LahgProject project,
  String path,
  String text,
  int offset, {
  ModuleNames? names,
}) {
  // Only attributes have dashes: `a-b` is two names.
  var (from, to) = _wordAt(text, offset, RegExp(r'[\w$-]'));
  final place = Place.at(text, from);
  if (place.kind != PlaceKind.attribute) {
    (from, to) = _wordAt(text, offset, RegExp(r'[\w$]'));
  }
  if (from == to) return null;
  final word = text.substring(from, to);
  final String? found;
  switch (place.kind) {
    case PlaceKind.tag || PlaceKind.closingTag:
      final declaration = names?.visibleAt(offset)[word];
      found = declaration == null
          ? builtinSummaries[word]
          : explain(project, path, declaration);
    case PlaceKind.attribute:
      final tag = place.tag!;
      found = ModuleNames.isComponent(tag)
          ? explainProp(project, path, names?.visibleAt(offset)[tag], word)
          : attributeSummaries[word];
    case PlaceKind.code:
      final before = text.substring(0, from);
      if (before.trimRight().endsWith('.') &&
          !before.trimRight().endsWith('..')) {
        final member = membersAt(before, Place.at(text, from))[word] ?? '';
        found = member.isEmpty ? null : member;
      } else {
        // Older positions would be those of other names.
        final current = project.module(path)?.names;
        final reference = current?.referenceAt(offset);
        final declaration =
            reference?.declaration ?? current?.declarationAt(offset);
        found = declaration != null
            ? explain(project, path, declaration)
            : reference != null
            ? builtinSummaries[word]
            : null;
      }
    case PlaceKind.value || PlaceKind.string:
      final named = nameAt(project, text, offset);
      if (named == null) return null;
      final (:function, :page, :start, :end) = named;
      return Explanation(
        function != null
            ? explainFunction(function, sourceOf(project, function.file))
            : 'The page *${sourceOf(project, page!)}*',
        start,
        end,
      );
    case PlaceKind.text || PlaceKind.nothing:
      return null;
  }
  return found == null ? null : Explanation(found, from, to);
}

/// The server function that the text in quotes at [offset] names, or the file
/// of the page; `null` when it names neither.
({ServerFunctionName? function, String? page, int start, int end})? nameAt(
  LahgProject project,
  String text,
  int offset,
) {
  final place = Place.at(text, offset);
  final kind = namedAt(text, place);
  if (kind == null || kind == NameKind.service) return null;
  final start = place.start;
  final end = text.indexOf(text[start - 1], start);
  if (end < 0) return null;
  final name = text.substring(start, end);
  final application = project.application;
  final function = kind == NameKind.function
      ? application.functions[name]
      : null;
  final page = kind == NameKind.function ? null : application.fileOf(name);
  return function == null && page == null
      ? null
      : (function: function, page: page, start: start, end: end);
}

/// Where the word at [offset] begins and ends, made of [letters].
(int, int) _wordAt(String text, int offset, RegExp letters) {
  var (start, end) = (offset, offset);
  while (start > 0 && letters.hasMatch(text[start - 1])) {
    start--;
  }
  while (end < text.length && letters.hasMatch(text[end])) {
    end++;
  }
  return (start, end);
}

/// Explains [declaration], made in the module at [path], in Markdown; `null`
/// when its code is not there, or says no more than its name.
String? explain(LahgProject project, String path, Declaration declaration) {
  if (declaration.kind == DeclarationKind.parameter) {
    return declaration.name == 'cycle' ? _cycle : null;
  }
  final target = definitionOf(project, path, declaration);
  final span = target.span;
  final text = project.module(target.path)?.text;
  if (span == null || text == null || span.start.offset > text.length) {
    return null;
  }
  final component = ModuleNames.isComponent(declaration.name)
      ? propsOf(project, path, declaration)
      : null;
  final comment = commentAbove(text, span.start.offset);
  return [
    '```lahg\n${_signature(text, span.start.offset)}\n```',
    if (comment.isNotEmpty) markdownOf(comment),
    if (component != null) ...[
      if (component.needs.isNotEmpty)
        'Needs ${component.needs.map(_needed).join('; ')}.',
      for (final prop in component.props)
        if (prop.values.isNotEmpty) '`${prop.name}` is ${_oneOf(prop.values)}.',
    ],
    if (target.path != LahgRuntime.normalizePath(path))
      '*${sourceOf(project, target.path)}*',
  ].join('\n\n');
}

/// Explains the prop [name] of the component that [declaration] stands for, in
/// Markdown; `null` when nothing is known but its name.
String? explainProp(
  LahgProject project,
  String path,
  Declaration? declaration,
  String name,
) {
  final component = propsOf(project, path, declaration);
  final prop = component?.props.where((prop) => prop.name == name).firstOrNull;
  if (prop == null) return null;
  final target = definitionOf(project, path, declaration!);
  final text = project.module(target.path)?.text ?? '';
  final comment = target.span == null
      ? ''
      : commentAbove(text, target.span!.start.offset);
  final need = component!.needs
      .where((need) => need.names.contains(name))
      .firstOrNull;
  final byDefault = prop.defaultText;
  // What the comment of the component says about it. In "the `id` of the
  // chosen one", it is that of something else.
  final about = RegExp('(?<!\\bthe )`$name`');
  final said = comment.split(_sentences).where(about.hasMatch).join(' ');
  if (need == null &&
      byDefault == null &&
      prop.values.isEmpty &&
      said.isEmpty) {
    return null;
  }
  return [
    '```lahg\n$name${byDefault == null ? '' : ' = $byDefault'}\n```',
    if (need != null)
      need.names.length == 1
          ? '`${declaration.name}` needs it.'
          : '`${declaration.name}` needs ${_needed(need)}.',
    if (prop.values.isNotEmpty) 'It is ${_oneOf(prop.values)}.',
    if (said.isNotEmpty) markdownOf(said),
  ].join('\n\n');
}

String _needed(Need need) => [
  for (final name in need.names)
    name == 'children' ? 'something between its tags' : '`$name`',
].join(' or ');

String _oneOf(List<String> values) =>
    'one of ${values.map((value) => "`'$value'`").join(', ')}';

final _sentences = RegExp(r'(?<=[.?!])\s+(?=[A-Z`])');

/// The declaration at [offset] of [text], without its body.
String _signature(String text, int offset) {
  final start = text.lastIndexOf('\n', offset) + 1;
  final lineEnd = text.indexOf('\n', offset);
  final line = text.substring(start, lineEnd < 0 ? text.length : lineEnd);
  final head = RegExp(
    r'^\s*(?:export\s+)?(?:default\s+)?'
    r'(?=function\b[^(]*\(|(?:const|let|var)\s+\w+\s*=\s*\([^()]*\)\s*=>'
    r'|(?:const|let|var)\s+\w+\s*=\s*\(\{)',
  ).firstMatch(line);
  if (head != null) {
    final end = _closing(text, text.indexOf('(', start));
    if (end > 0) return text.substring(start + head.end, end + 1);
  }
  final short = line.trim().replaceFirst(RegExp(r'^export\s+'), '');
  return short.length > 120 ? '${short.substring(0, 120)}…' : short;
}

/// Where the bracket at [open] of [text] is closed, or -1.
int _closing(String text, int open) {
  var depth = 0;
  for (var i = open; i < text.length; i++) {
    switch (text[i]) {
      case '(' || '[' || '{':
        depth++;
      case ')' || ']' || '}':
        if (--depth == 0) return i;
      case '"' || "'" || '`':
        final quote = text[i];
        for (i++; i < text.length && text[i] != quote; i++) {
          if (text[i] == r'\') i++;
        }
    }
  }
  return -1;
}

/// [file] as one would write it: in its package, or in the application.
String sourceOf(LahgProject project, String file) {
  for (final MapEntry(key: name, value: lib) in project.packages.entries) {
    if (file.startsWith('$lib/')) {
      return 'package:$name/${file.substring(lib.length + 1)}';
    }
  }
  return file.startsWith('${project.root}/')
      ? file.substring(project.root.length + 1)
      : file;
}

const _cycle =
    'What a component does besides rendering: state, server functions, '
    'events of the page, time. Write `cycle.` to see all of it.';

/// What the names mean that need no import.
const Map<String, String> builtinSummaries = {
  'css':
      'Styles of the module, written in it: ``css`color: red;` `` is the '
      'name of a class.',
  'Await':
      'Shows a `Deferred` value of the page once it is there: its '
      '`value` goes to the function between the tags. `error` is for when it '
      'fails.',
  'Math':
      'Whole numbers and the like: `abs`, `ceil`, `floor`, `max`, `min` and '
      '`round`.',
  'NaN': 'What is no number.',
  'Infinity': 'More than every number.',
  'undefined': 'The same as `null`.',
  'asset':
      "The address of a static file, as it is after a build: "
      "`asset('/logo.svg')`.",
  'createContext':
      'A value for all components inside of its `Provider`, to '
      'be read with `useContext`.',
  'rpc':
      "Calls a server function: `rpc('tasks.add', { title })`. "
      '`cycle.action` also knows whether it is busy, and what went wrong.',
  'service': "A group of server functions: `service('tasks').list()`.",
  'useState':
      'A value that the page follows, and a function that changes it: '
      '`const [open, setOpen] = useState(false)`.',
  'useReducer':
      'State that is changed by actions: '
      '`const [state, dispatch] = useReducer(reducer, first)`.',
  'useRef': 'A value that nothing follows, in `current`.',
  'useEffect':
      'Runs on the server, once per render, and never in the '
      'browser.',
  'useLayoutEffect': 'The same as `useEffect`.',
  'useInsertionEffect': 'The same as `useEffect`.',
  'useMemo':
      'A value that is worked out: '
      '`useMemo(() => sum(items), [items])`.',
  'useCallback': 'The function it is given.',
  'useId': 'An id that no other element has.',
  'useContext': 'The value of the nearest `Provider` of a context.',
  'useDebugValue': 'Does nothing here.',
  'useDeferredValue': 'The value it is given.',
  'useTransition': '`false`, and a function that runs the one it is given.',
};

/// What attributes of elements mean, where that is not plain HTML.
const Map<String, String> attributeSummaries = {
  'className': 'The classes of the element, with spaces between them.',
  'htmlFor': 'The `id` of the field that the label is for.',
  'key':
      'Tells the rows of a list apart, so that each keeps what belongs to '
      'it: `key={item.id}`.',
  'ref': 'Gives the element to a `cycle.element()`, for handlers to work with.',
  'style': "Styles of this element: `style={{ color: 'red' }}`.",
  'onEnterView':
      'Happens when a part of the element comes into view, also '
      'when it is in view from the beginning.',
  'onLeaveView': 'Happens when nothing of the element is in view any more.',
  'alt':
      'What the picture shows, for those who do not see it. Empty for one '
      'that only decorates.',
};
