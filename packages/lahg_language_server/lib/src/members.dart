/// What comes after a dot: the members of a value, as far as the code says
/// what the value is.
library;

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_dom/lahg_dom.dart';

import 'module.dart';
import 'place.dart';

/// The members of what is written before the dot at the end of [before], with
/// what they are; empty when that is not known, as for data of the server.
Map<String, String> membersAt(String before, Place place) {
  final written = _chain.firstMatch(before)?.group(1);
  if (written == null) return const {};
  final [name, ...path] = written.split(RegExp(r'[\s?]*\.\s*'));
  var shape = _Names(before, place).shapeOf(name);
  for (final member in path) {
    shape = shape?.next?.call(member);
  }
  return shape?.members ?? const {};
}

/// Names with dots between them, and the one that is being written.
final _chain = RegExp(
  r'(?<![\w$.)\]])([A-Za-z_$][\w$]*(?:\s*\??\.\s*[A-Za-z_$][\w$]*)*)\s*\??\.\w*$',
);

/// What is known of a value.
class _Shape {
  const _Shape(this.members, {this.next, this.item});

  final Map<String, String> members;

  /// The shape of a member.
  final _Shape? Function(String member)? next;

  /// For a list, the shape of what is in it.
  final _Shape? Function()? item;
}

/// Finds out what names stand for, from the code above the position.
///
/// It looks at the text, since the code does not parse while a member is
/// being written, and a name may be newer than the last version that did.
class _Names {
  _Names(this.before, this.place, [this._seen = const {}]);

  final String before;
  final Place place;

  /// Names that are being looked up: one may be declared with itself.
  final Set<String> _seen;

  _Shape? shapeOf(String name) {
    if (name == 'cycle') return _cycleShape;
    if (_seen.contains(name)) return null;
    final parameter = _parameter(name);
    if (parameter != null) return _parameterShape(name, parameter);
    final quoted = RegExp.escape(name);
    final declared = RegExp(
      '\\b(?:const|let|var)\\s+'
      '(?:$quoted|(\\[)\\s*$quoted\\s*(?:,[^\\]]*)?\\])\\s*=(?![=>])\\s*',
    ).allMatches(before).lastOrNull;
    if (declared == null) {
      if (name == 'Math') return const _Shape(mathMembers);
      return const {'e', 'event'}.contains(name) ? _event : null;
    }
    final value = _valueAt(declared.end);
    if (value == null) return null;
    final names = _Names(before.substring(0, declared.start), place, {
      ..._seen,
      name,
    });
    if (declared[1] == null) return names._shape(value);
    // `const [open, setOpen] = useState(…)`
    return switch (value) {
      CallExpression(
        callee: IdentifierExpression(name: 'useState'),
        arguments: [final first, ...],
      ) =>
        names._shape(first),
      _ => null,
    };
  }

  /// The innermost `name =>` or `(name, …) =>` whose function is still open.
  Match? _parameter(String name) {
    final arrow = RegExp(
      '(?:\\(\\s*(?:\\w+\\s*,\\s*)*${RegExp.escape(name)}\\s*(?:,[^()]*)?\\)'
      '|(?<![\\w\$.])${RegExp.escape(name)})\\s*=>',
    );
    return arrow
        .allMatches(before)
        .where((match) => _end(match.end) == before.length)
        .lastOrNull;
  }

  _Shape? _parameterShape(String name, Match arrow) {
    final call = RegExp(
      r'([\w$.?\s]+?)\s*\??\.(?:map|filter|find|findIndex|some|every|forEach)'
      r'\(\s*$',
    ).firstMatch(before.substring(0, arrow.start));
    if (call != null) {
      // The second one is the number of the row.
      if (!RegExp('^\\(?\\s*${RegExp.escape(name)}\\b').hasMatch(arrow[0]!)) {
        return _number;
      }
      final list = call[1]!.trim().split(RegExp(r'\s'));
      final [root, ...path] = list.last.split(RegExp(r'\??\.'));
      var shape = _Names(before.substring(0, arrow.start), place, {
        ..._seen,
        name,
      }).shapeOf(root);
      for (final member in path) {
        shape = shape?.next?.call(member);
      }
      return shape?.item?.call();
    }
    final tag = place.tag;
    final isHandler =
        tag != null &&
        !ModuleNames.isComponent(tag) &&
        RegExp('^on[A-Z]').hasMatch(place.attribute ?? '');
    return isHandler || const {'e', 'event'}.contains(name) ? _event : null;
  }

  /// Where the expression at [start] of [before] ends; the end of [before]
  /// when it goes on there.
  int _end(int start) {
    var depth = 0;
    for (var i = start; i < before.length; i++) {
      final char = before[i];
      switch (char) {
        case '"' || "'" || '`':
          // One in a text between tags is an apostrophe, and has no partner.
          final close = before.indexOf(char, i + 1);
          final line = before.indexOf('\n', i);
          if (close > 0 && (char == '`' || line < 0 || close < line)) i = close;
        case '(' || '[' || '{':
          depth++;
        case ')' || ']' || '}':
          if (--depth < 0) return i;
        case ';' || ',' when depth == 0:
          return i;
        case '\n' when depth == 0:
          final rest = before.substring(i).trimLeft();
          final soFar = before.substring(start, i).trimRight();
          if (soFar.isNotEmpty &&
              rest.isNotEmpty &&
              !rest.startsWith(RegExp(r'[.?:&|+\-*/<]')) &&
              !soFar.endsWith('=>')) {
            return i;
          }
      }
    }
    return before.length;
  }

  Expression? _valueAt(int start) {
    final end = _end(start);
    if (end == before.length) return null; // it is being written
    try {
      final statements = Parser('const it = ${before.substring(start, end)};')
          .parseProgram();
      return switch (statements) {
        [VariableDeclaration(:final initializer)] => initializer,
        _ => null,
      };
    } on Exception {
      return null;
    }
  }

  _Shape? _shape(Expression value) {
    switch (value) {
      case LiteralExpression(value: String()) || TemplateExpression():
        return _text;
      case LiteralExpression(value: num()):
        return _number;
      case ArrayExpression(:final elements):
        return _Shape(
          _listMembers,
          next: (member) => member == 'length' ? _number : null,
          item: () => elements.isEmpty ? null : _shape(elements.first),
        );
      case ObjectExpression(:final properties):
        return _Shape(
          {
            for (final key in properties.keys)
              if (RegExp(r'^[A-Za-z_$][\w$]*$').hasMatch(key)) key: '',
          },
          next: (member) => switch (properties[member]) {
            final value? => _shape(value),
            null => null,
          },
        );
      case ObjectWithSpreads(:final object):
        return _shape(object);
      case IdentifierExpression(:final name):
        return shapeOf(name);
      case MemberExpression(
        :final object,
        property: LiteralExpression(value: final String member),
        computed: false,
      ):
        return _shape(object)?.next?.call(member);
      case ConditionalExpression(:final consequent, :final alternate):
        return _shape(consequent) ?? _shape(alternate);
      case CallExpression(
        callee: MemberExpression(
          object: IdentifierExpression(name: 'cycle'),
          property: LiteralExpression(value: final String made),
        ),
        :final arguments,
      ):
        return switch (made) {
          'state' => _Shape(
            _stateMembers,
            next: (member) => member == 'value' && arguments.isNotEmpty
                ? _shape(arguments.first)
                : null,
          ),
          'query' => const _Shape(_queryMembers, next: _ofAnswer),
          'action' => const _Shape(_actionMembers, next: _ofAnswer),
          'element' => _element,
          _ => null,
        };
      default:
        return null;
    }
  }
}

_Shape? _ofAnswer(String member) =>
    member == 'error' ? const _Shape(_errorMembers) : null;

final _Shape _cycleShape = _Shape(
  _cycle,
  next: (member) => switch (member) {
    'navigator' => const _Shape(_navigator),
    'window' => _Shape(_window),
    _ => null,
  },
);

final _Shape _element = _Shape(
  _elementMembers,
  next: (member) => switch (member) {
    'value' || 'text' => _text,
    _ => null,
  },
);

final _Shape _event = _Shape(
  {
    'target': 'the element where it happened',
    'currentTarget': 'the element with the handler',
    'preventDefault': 'keeps the browser from what it would do',
    'type': 'the name of the event',
    ...eventValues,
  },
  next: (member) => switch (member) {
    'target' || 'currentTarget' => _element,
    'key' || 'data' || 'type' => _text,
    _ => null,
  },
);

const _text = _Shape(_textMembers);
const _number = _Shape(_numberMembers);

const _stateMembers = {
  'value': 'what it holds, to read and to change',
  'set': "changes it: set('a')",
  'update': 'changes it, from what it was: update((old) => old + 1)',
};

const _queryMembers = {
  'view':
      'shows something for each status: '
      'view({ busy: …, error: (problem) => …, success: (data) => … })',
  'data': 'what the server function answered',
  'isBusy': 'whether the answer is still to come',
  'error': 'what went wrong, or null',
  'isSuccess': 'whether there is an answer',
  'isError': 'whether something went wrong',
  'isIdle': 'whether it was not asked yet',
  'status': "'idle', 'busy', 'success' or 'error'",
};

const _actionMembers = {
  'run': 'calls the server function: run({ title: title.value })',
  'of': 'the same action for one row: of(task.id)',
  ..._queryMembers,
};

const _errorMembers = {
  'message': 'what to tell the visitor',
  'fields': 'what is wrong with each field',
  'code': 'which error it is',
  'status': 'the status of HTTP',
};

/// What a text has; `docs/language.md` lists the same.
const Map<String, String> _textMembers = {
  'length': 'how many characters', 'at': '', 'charAt': '', //
  'charCodeAt': '', 'concat': '', 'endsWith': '', 'includes': '',
  'indexOf': '', 'lastIndexOf': '', 'padEnd': '', 'padStart': '',
  'repeat': '', 'replace': '', 'replaceAll': '', 'slice': '', 'split': '',
  'startsWith': '', 'substring': '', 'toLowerCase': '', 'toUpperCase': '',
  'trim': '', 'trimEnd': '', 'trimStart': '',
};

/// What a list has.
const Map<String, String> _listMembers = {
  'length': 'how many there are', 'map': '', 'filter': '', 'find': '', //
  'findIndex': '', 'some': '', 'every': '', 'at': '', 'concat': '',
  'fill': '', 'flat': 'the lists in it, joined', 'forEach': '',
  'includes': '', 'indexOf': '', 'join': '', 'lastIndexOf': '',
  'reduce': '', 'reverse': 'a new list, the other way round', 'slice': '',
  'sort': 'a new list, in order: sort((a, b) => a.price - b.price)',
  'toSpliced': '',
};

const _numberMembers = {'toFixed': '', 'toPrecision': '', 'toString': ''};

/// What `Math` has, and nothing else of it.
const Map<String, String> mathMembers = {
  'abs': 'without the minus',
  'ceil': 'the next whole number',
  'floor': 'the whole number before',
  'max': 'the greatest one: max(a, b), max(...list)',
  'min': 'the smallest one: min(a, b), min(...list)',
  'round': 'the nearest whole number; a half goes up',
};

/// The members of a text, a list and a number.
const List<Map<String, String>> plainMembers = [
  _textMembers,
  _listMembers,
  _numberMembers,
];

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

final _elementMembers = {
  for (final MapEntry(:key, :value) in elementMethods.entries)
    key: _described(key, value),
  findMethod: "an element in it: $findMethod('li')",
  ...elementValues,
};

String _described(String name, DomMethod method) => method.example.isEmpty
    ? method.summary
    : '${method.summary}: $name(${method.example})';
