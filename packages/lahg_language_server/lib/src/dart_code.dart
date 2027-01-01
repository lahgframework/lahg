/// The names that the Dart code of an application gives to server functions
/// and addresses, read from its text: nothing of it runs.
library;

import 'comment.dart';

/// A server function, or an action of `rpc` or of a service.
class ServerFunctionName {
  const ServerFunctionName(
    this.name,
    this.file,
    this.offset, {
    this.takes,
    this.comment = '',
  });

  final String name;

  /// The file that registers it, and where its name is written there.
  final String file;
  final int offset;

  /// The names of its input; empty when it takes nothing, `null` when that
  /// does not stand there.
  final List<String>? takes;

  /// What is said above its registration.
  final String comment;
}

/// What the code of one file, or of several, says.
class DartNames {
  DartNames();

  /// Reads the [text] of [file].
  factory DartNames.of(String file, String text) {
    final found = DartNames();
    // Most files have nothing to do with it.
    if (_mayRegister.hasMatch(text)) _Reader(file, text, found).read();
    return found;
  }

  static final _mayRegister = RegExp(
    r'\.(?:serverFunction|rpc|service|get|post|any|redirect|group|api|put'
    r'|patch|delete)\b',
  );

  final List<ServerFunctionName> functions = [];

  /// What services are called of which not all methods are known.
  final Set<String> openServices = {};

  /// Whether a function has a name that is worked out.
  bool hasOtherFunctions = false;

  /// The patterns that are opened with a link, as in `/tasks/:id`.
  final Set<String> pages = {};

  /// The patterns that a form is sent to.
  final Set<String> targets = {};

  /// Patterns below which there are others that are not known.
  final Set<String> openGroups = {};

  void addAll(DartNames other) {
    functions.addAll(other.functions);
    openServices.addAll(other.openServices);
    hasOtherFunctions |= other.hasOtherFunctions;
    pages.addAll(other.pages);
    targets.addAll(other.targets);
    openGroups.addAll(other.openGroups);
  }
}

enum _Kind { name, text, sign }

class _Token {
  const _Token(this.kind, this.value, this.start, {this.isWhole = true});

  final _Kind kind;
  final String value;
  final int start;

  /// Whether a text is all there: one with `$` in it is worked out.
  final bool isWhole;

  bool isSign(String sign) => kind == _Kind.sign && value == sign;
}

/// Splits Dart code into names, texts and signs. Comments are left out, and
/// what is in the `${…}` of a text.
List<_Token> _tokensOf(String code) {
  final found = <_Token>[];
  final name = RegExp(r'[A-Za-z_$][\w$]*');
  var i = 0;

  /// Goes over the text that begins at [i], and says what is in it.
  (String, bool) text({required bool isRaw}) {
    final quote = code[i];
    final isLong = code.startsWith(quote * 3, i);
    final end = isLong ? quote * 3 : quote;
    final value = StringBuffer();
    var isWhole = true;
    i += end.length;
    while (i < code.length && !code.startsWith(end, i)) {
      if (!isLong && code[i] == '\n') break; // is being written
      if (!isRaw && code[i] == r'\' && i + 1 < code.length) {
        value.write(code[i + 1]);
        i += 2;
      } else if (!isRaw && code[i] == r'$') {
        isWhole = false;
        i++;
        if (i < code.length && code[i] == '{') {
          var depth = 0;
          while (i < code.length) {
            if (code[i] == '"' || code[i] == "'") {
              text(isRaw: false);
              continue;
            }
            if (code[i] == '{') depth++;
            if (code[i] == '}' && --depth == 0) {
              i++;
              break;
            }
            i++;
          }
        }
      } else {
        value.write(code[i++]);
      }
    }
    if (i < code.length && code.startsWith(end, i)) i += end.length;
    return (value.toString(), isWhole);
  }

  while (i < code.length) {
    final char = code[i];
    if (code.startsWith('//', i)) {
      final end = code.indexOf('\n', i);
      i = end < 0 ? code.length : end;
    } else if (code.startsWith('/*', i)) {
      // These may have others in them.
      var depth = 0;
      do {
        if (code.startsWith('/*', i)) {
          depth++;
          i += 2;
        } else if (code.startsWith('*/', i)) {
          depth--;
          i += 2;
        } else {
          i++;
        }
      } while (depth > 0 && i < code.length);
    } else if (char == '"' || char == "'") {
      final start = i;
      final (value, isWhole) = text(isRaw: false);
      found.add(_Token(_Kind.text, value, start, isWhole: isWhole));
    } else if (char == 'r' &&
        i + 1 < code.length &&
        (code[i + 1] == '"' || code[i + 1] == "'")) {
      final start = i++;
      final (value, _) = text(isRaw: true);
      found.add(_Token(_Kind.text, value, start));
    } else if (name.matchAsPrefix(code, i) case final match?) {
      found.add(_Token(_Kind.name, match[0]!, i));
      i = match.end;
    } else {
      if (char.trim().isNotEmpty) found.add(_Token(_Kind.sign, char, i));
      i++;
    }
  }
  return found;
}

class _Reader {
  _Reader(this.file, this.text, this.found) : tokens = _tokensOf(text);

  final String file;
  final String text;
  final DartNames found;
  final List<_Token> tokens;

  /// Whether a function is given a group: its routes belong below an address
  /// that stands elsewhere.
  late final bool _hasLooseGroup = [
    for (var i = 0; i < tokens.length; i++)
      tokens[i].value == 'RouteGroup' &&
          _at(i + 1)?.kind == _Kind.name &&
          const {',', ')'}.contains(_at(i + 2)?.value),
  ].contains(true);

  void read() => _read(0, tokens.length, '');

  _Token? _at(int i) => i >= 0 && i < tokens.length ? tokens[i] : null;

  void _read(int from, int to, String prefix) {
    for (var i = from; i < to; i++) {
      if (tokens[i].kind != _Kind.name || !(_at(i - 1)?.isSign('.') ?? false)) {
        continue;
      }
      final open = _opening(i + 1);
      if (open == null) continue;
      final first = _at(open + 1);
      final name =
          first != null &&
              first.kind == _Kind.text &&
              first.isWhole &&
              // `'a' 'b'` and `'a' + b` go on.
              ((_at(open + 2)?.isSign(',') ?? false) ||
                  (_at(open + 2)?.isSign(')') ?? false))
          ? first.value
          : null;
      final isAddress = name != null && name.startsWith('/');
      switch (tokens[i].value) {
        case 'serverFunction' || 'rpc':
          if (name == null) {
            found.hasOtherFunctions = true;
          } else {
            _function(name, i, open, first!.start);
          }
        case 'service' when name != null:
          final close = _closing(open);
          _service(name, open + 3, close);
          i = close;
        case 'group' || 'api' when isAddress:
          final close = _closing(open);
          final below = prefix + _clean(name);
          // `(api) => …` or `(api) { … }`; else it is a function elsewhere.
          if (_at(open + 3)?.isSign('(') ?? false) {
            _read(open + 3, close, below);
          } else {
            found.openGroups.add(below.isEmpty ? '/' : below);
          }
          i = close;
        case 'get' || 'redirect' || 'any' when isAddress && _isRoute(prefix):
          found.pages.add(_join(prefix, name));
          if (tokens[i].value == 'any') found.targets.add(_join(prefix, name));
        case 'post' || 'put' || 'patch' || 'delete'
            when isAddress && _isRoute(prefix):
          found.targets.add(_join(prefix, name));
      }
    }
  }

  bool _isRoute(String prefix) => prefix.isNotEmpty || !_hasLooseGroup;

  static String _clean(String address) => address.endsWith('/')
      ? address.substring(0, address.length - 1)
      : address;

  static String _join(String prefix, String address) {
    final whole = prefix + _clean(address);
    return whole.isEmpty ? '/' : whole;
  }

  /// The methods between [from] and [to] of the service [group].
  void _service(String group, int from, int to) {
    // `(s) {`: anything else is a function that stands elsewhere.
    final parameter = (_at(from)?.isSign('(') ?? false) ? _at(from + 1) : null;
    if (parameter?.kind != _Kind.name ||
        !(_at(from + 2)?.isSign(')') ?? false)) {
      found.openServices.add(group);
      return;
    }
    for (var i = from + 3; i < to; i++) {
      final token = tokens[i];
      if (token.kind != _Kind.name) continue;
      if (token.value == parameter!.value &&
          !(_at(i - 1)?.isSign('.') ?? false) &&
          !(_at(i + 1)?.isSign('.') ?? false)) {
        found.openServices.add(group); // it is handed on
      }
      if (token.value != 'method' || !(_at(i - 1)?.isSign('.') ?? false)) {
        continue;
      }
      final open = _opening(i + 1);
      final name = open == null ? null : _at(open + 1);
      if (name == null) continue;
      if (name.kind == _Kind.text && name.isWhole) {
        _function('$group.${name.value}', i, open!, name.start);
      } else {
        found.openServices.add(group);
      }
    }
  }

  void _function(String name, int at, int open, int start) =>
      found.functions.add(
        ServerFunctionName(
          name,
          file,
          start,
          takes: _takes(open),
          comment: commentAbove(text, tokens[at].start),
        ),
      );

  /// The bracket of the call whose name ends before the token [i]:
  /// `<T>(` has it further on.
  int? _opening(int i) {
    var at = i;
    if (_at(at)?.isSign('<') ?? false) {
      var depth = 0;
      for (; at < tokens.length; at++) {
        if (tokens[at].isSign('<')) depth++;
        if (tokens[at].isSign('>') && --depth == 0) break;
      }
      at++;
    }
    return _at(at)?.isSign('(') ?? false ? at : null;
  }

  int _closing(int open) {
    var depth = 0;
    for (var i = open; i < tokens.length; i++) {
      if (tokens[i].kind != _Kind.sign) continue;
      if (const {'(', '[', '{'}.contains(tokens[i].value)) depth++;
      if (const {')', ']', '}'}.contains(tokens[i].value) && --depth == 0) {
        return i;
      }
    }
    return tokens.length;
  }

  /// The names in `input: Field.object({…})` of the call with the bracket at
  /// [open]. The input may also be a name that is given to one in the file.
  List<String>? _takes(int open) {
    final close = _closing(open);
    for (var i = open + 1; i < close; i++) {
      if (const {'(', '[', '{'}.contains(tokens[i].value) &&
          tokens[i].kind == _Kind.sign) {
        i = _closing(i);
      } else if (tokens[i].value == 'input' &&
          (_at(i + 1)?.isSign(':') ?? false)) {
        final value = _at(i + 2);
        if (value?.value == 'Field') return _fields(i + 2);
        for (var k = 1; k < tokens.length; k++) {
          if (tokens[k].isSign('=') &&
              tokens[k - 1].value == value?.value &&
              _at(k + 1)?.value == 'Field') {
            return _fields(k + 1);
          }
        }
        return null;
      }
    }
    return null;
  }

  /// The names in the `Field.object({…})` at [i].
  List<String>? _fields(int i) {
    final made = _at(i + 2)?.value;
    if (made == 'nothing') return const [];
    if (made != 'object') return null;
    final open = _at(i + 4)?.value == 'const' ? i + 5 : i + 4;
    if (!(_at(open)?.isSign('{') ?? false)) return null;
    final close = _closing(open);
    final names = <String>[];
    for (var k = open + 1; k < close; k++) {
      if (tokens[k].kind == _Kind.text && (_at(k + 1)?.isSign(':') ?? false)) {
        names.add(tokens[k].value);
      } else if (tokens[k].kind == _Kind.sign &&
          const {'(', '[', '{'}.contains(tokens[k].value)) {
        k = _closing(k);
      } else if (tokens[k].isSign('.') && (_at(k + 1)?.isSign('.') ?? false)) {
        return null; // `...others`
      }
    }
    return names;
  }
}
