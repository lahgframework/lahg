/// What surrounds a position of a module, also while its code does not parse,
/// which is most of the time while somebody types.
library;

/// What can be written at a [Place].
enum PlaceKind {
  /// An expression or a statement.
  code,

  /// Text between tags.
  text,

  /// The name of a tag, after `<`.
  tag,

  /// The name after `</`.
  closingTag,

  /// The name of an attribute.
  attribute,

  /// A text in quotes that is the value of an attribute.
  value,

  /// Another text in quotes.
  string,

  /// Nothing that could be proposed: a comment, or after `name=`.
  nothing,
}

/// A position of a module, by the code before it.
class Place {
  const Place(
    this.kind,
    this.start, {
    this.tag,
    this.attribute,
    this.given = const {},
    this.open,
    this.isKey = false,
    this.depth = 0,
  });

  /// The place at [offset] of [text].
  factory Place.at(String text, int offset) =>
      (_Scanner(text, offset)..run()).place();

  final PlaceKind kind;

  /// Where that which is being written begins, without its quote.
  final int start;

  /// The tag whose attributes are being written, or one of their values.
  final String? tag;

  /// The attribute whose value this is in: itself, or the code in its braces.
  final String? attribute;

  /// The attributes [tag] has before this place.
  final Set<String> given;

  /// The element that is open here, `''` for `<>`; `null` outside of all.
  final String? open;

  /// Whether the key of an object in [attribute] is being written.
  final bool isKey;

  /// How many brackets are open inside of [attribute].
  final int depth;
}

/// What follows a tag name or an attribute: the attributes from [offset] of
/// [text] on, and whether there is a tag at all that they belong to, rather
/// than code that comes after an unfinished one.
({Set<String> given, bool isTag}) restOfTag(String text, int offset) {
  final tag = _Tag('');
  final scanner = _Scanner(text, text.length, from: offset, inside: tag)..run();
  return (given: tag.given, isTag: tag.isAssigned || scanner.hasEnded);
}

/// The elements that have no closing tag.
const Set<String> voidElements = {
  'area', 'base', 'br', 'col', 'embed', 'hr', 'img', 'input', 'link', //
  'meta', 'source', 'track', 'wbr',
};

sealed class _Frame {}

/// Code in brackets, or that of the module.
class _Code extends _Frame {
  _Code(this.bracket, {this.attribute});

  final String? bracket;

  /// The attribute it is the value of.
  final String? attribute;
}

class _Element extends _Frame {
  _Element(this.name);

  final String name;
}

/// A tag that is not finished yet.
class _Tag extends _Frame {
  _Tag(this.name);

  final String name;
  final Set<String> given = {};

  /// Whether something in it can only be an attribute.
  bool isAssigned = false;
}

class _Template extends _Frame {
  _Template(this.start);

  final int start;
}

class _Scanner {
  _Scanner(this.text, this.end, {int from = 0, _Tag? inside})
    : at = from,
      frames = [_Code(null), ?inside],
      only = inside;

  final String text;
  final int end;
  final List<_Frame> frames;

  /// The tag after which to stop, if any.
  final _Tag? only;

  /// Whether [only] was closed by `>`.
  bool hasEnded = false;

  int at;

  /// Whether a value was just written, so `<` compares it.
  bool _afterValue = false;

  /// Where the scan ended inside of something.
  Place? _found;

  static final _word = RegExp(r'[\w$]+');
  static final _tagName = RegExp(r'[A-Za-z][\w.:-]*');
  static final _attributeName = RegExp(r'[A-Za-z_][\w.:-]*');
  static final _newStatement = RegExp(r'(export|function|const|import)\b');

  /// Words that are followed by a value.
  static const _openers = {
    'return', 'typeof', 'default', 'else', 'do', 'of', 'in', 'throw', //
  };

  void run() {
    while (at < end && _found == null) {
      if (only != null && !frames.contains(only)) return;
      // A statement at the beginning of a line ends whatever was left open
      // above: otherwise one unfinished tag would hide the rest of the file.
      if (only == null &&
          frames.length > 1 &&
          frames.last is! _Template &&
          text[at - 1] == '\n' &&
          _newStatement.matchAsPrefix(text, at) != null) {
        frames.removeRange(1, frames.length);
        _afterValue = false;
      }
      switch (frames.last) {
        case _Code():
          _code();
        case _Element():
          _text();
        case final _Tag tag:
          _attributes(tag);
        case _Template():
          _template();
      }
    }
  }

  Place place() {
    if (_found case final found?) return found;
    switch (frames.last) {
      case _Template(:final start):
        return _inside(PlaceKind.string, start);
      case final _Tag tag:
        return _attribute(tag, end);
      case _Element():
        return _inside(PlaceKind.text, end);
      case _Code(:final bracket):
        var start = end;
        while (start > 0 && _word.hasMatch(text[start - 1])) {
          start--;
        }
        final before = text.substring(0, start).trimRight();
        return _inside(
          PlaceKind.code,
          start,
          isKey:
              bracket == '{' && (before.endsWith('{') || before.endsWith(',')),
        );
    }
  }

  // -------------------------------------------------------------------------
  // The kinds of text
  // -------------------------------------------------------------------------

  void _code() {
    final char = text[at];
    switch (char) {
      case '/' when _next == '/':
        _skipTo('\n', from: at + 2);
      case '/' when _next == '*':
        _skipTo('*/', from: at + 2);
      case '"' || "'":
        final start = ++at;
        while (at < end && text[at] != char && text[at] != '\n') {
          at += text[at] == r'\' ? 2 : 1;
        }
        if (at >= end) {
          _found = _inside(PlaceKind.string, start);
          return;
        }
        at++;
        _afterValue = true;
      case '`':
        frames.add(_Template(++at));
      case '{' || '(' || '[':
        frames.add(_Code(char));
        at++;
        _afterValue = false;
      case '}' || ')' || ']':
        _close(char);
        at++;
        _afterValue = char != '}';
      case '<' when !_afterValue || _next == '/':
        if (!_tag()) at++;
      default:
        final word = _word.matchAsPrefix(text, at);
        if (word != null) {
          at = word.end;
          _afterValue = !_openers.contains(word[0]);
        } else {
          if (char.trim().isNotEmpty) _afterValue = false;
          at++;
        }
    }
  }

  void _text() {
    switch (text[at]) {
      case '{':
        frames.add(_Code('{'));
        at++;
        _afterValue = false;
      case '<' when _tag():
        break;
      default:
        at++;
    }
  }

  void _template() {
    switch (text[at]) {
      case r'\':
        at += 2;
      case '`':
        frames.removeLast();
        at++;
        _afterValue = true;
      case r'$' when _next == '{':
        frames.add(_Code('{'));
        at += 2;
        _afterValue = false;
      default:
        at++;
    }
  }

  void _attributes(_Tag tag) {
    final char = text[at];
    if (char.trim().isEmpty) {
      at++;
      return;
    }
    if (char == '>' || char == '/' && _next == '>') {
      frames.removeLast();
      if (tag == only) hasEnded = true;
      if (char == '>' && !voidElements.contains(tag.name)) {
        frames.add(_Element(tag.name));
      }
      at += char.length + (char == '/' ? 1 : 0);
      _afterValue = false;
      return;
    }
    if (char == '{') {
      if (text.startsWith(RegExp(r'\{\s*\.\.\.'), at)) tag.isAssigned = true;
      frames.add(_Code('{'));
      at++;
      _afterValue = false;
      return;
    }
    if (char == '/') {
      at++;
      return;
    }
    final name = _attributeName.matchAsPrefix(text, at);
    if (name == null) {
      // Not an attribute, so the tag was never finished.
      frames.removeLast();
      return;
    }
    if (name.end >= end) {
      _found = _attribute(tag, at);
      return;
    }
    at = name.end;
    _skipSpace();
    if (at < end && text[at] == '=' && !text.startsWith('=>', at)) {
      tag.isAssigned = true;
      at++;
      _skipSpace();
      if (at >= end) {
        _found = Place(PlaceKind.nothing, end);
        return;
      }
      final quote = text[at];
      if (quote == '"' || quote == "'") {
        final start = ++at;
        final close = text.indexOf(quote, start);
        if (close < 0 || close >= end) {
          _found = Place(
            PlaceKind.value,
            start,
            tag: tag.name,
            attribute: name[0],
            given: tag.given,
          );
          return;
        }
        at = close + 1;
      } else if (quote == '{') {
        frames.add(_Code('{', attribute: name[0]));
        at++;
        _afterValue = false;
      }
    }
    tag.given.add(name[0]!);
  }

  // -------------------------------------------------------------------------
  // Helpers
  // -------------------------------------------------------------------------

  String get _next => at + 1 < end ? text[at + 1] : '';

  /// Reads the tag that begins at `<`, and says whether there is one.
  bool _tag() {
    final closing = _next == '/';
    final start = at + (closing ? 2 : 1);
    if (!closing && _next == '>') {
      frames.add(_Element(''));
      at += 2;
      return true;
    }
    final name = start < end ? _tagName.matchAsPrefix(text, start) : null;
    if (start >= end || name != null && name.end >= end) {
      _found = _inside(closing ? PlaceKind.closingTag : PlaceKind.tag, start);
      return true;
    }
    if (closing) {
      final closed = name?[0] ?? '';
      final element = frames.lastIndexWhere(
        (frame) => frame is _Element && frame.name == closed,
      );
      if (element > 0) frames.removeRange(element, frames.length);
      final close = text.indexOf('>', start);
      at = close < 0 || close >= end ? end : close + 1;
      _afterValue = false;
      return true;
    }
    if (name == null) return false;
    frames.add(_Tag(name[0]!));
    at = name.end;
    return true;
  }

  /// Ends the code that [bracket] closes; one that fits nothing is ignored.
  void _close(String bracket) {
    final opened = switch (bracket) {
      '}' => '{',
      ')' => '(',
      _ => '[',
    };
    for (var i = frames.length - 1; i > 0; i--) {
      final frame = frames[i];
      if (frame is! _Code) return;
      if (frame.bracket == opened) {
        frames.removeRange(i, frames.length);
        return;
      }
    }
  }

  void _skipTo(String close, {required int from}) {
    final found = text.indexOf(close, from);
    if (found < 0 || found + close.length > end) {
      _found = Place(PlaceKind.nothing, end);
    } else {
      at = found + close.length;
    }
  }

  void _skipSpace() {
    while (at < end && text[at].trim().isEmpty) {
      at++;
    }
  }

  Place _attribute(_Tag tag, int start) =>
      Place(PlaceKind.attribute, start, tag: tag.name, given: tag.given);

  /// A place in the innermost frame, with the attribute it belongs to.
  Place _inside(PlaceKind kind, int start, {bool isKey = false}) {
    String? tag;
    String? attribute;
    var depth = 0;
    for (var i = frames.length - 1; i > 0; i--) {
      final frame = frames[i];
      if (frame is _Code && frame.attribute != null) {
        attribute = frame.attribute;
        tag = (frames[i - 1] as _Tag).name;
        break;
      }
      if (frame is _Tag || frame is _Element) break;
      depth++;
    }
    return Place(
      kind,
      start,
      tag: tag,
      attribute: attribute,
      open: frames.whereType<_Element>().lastOrNull?.name,
      isKey: isKey && attribute != null && depth > 0,
      depth: attribute == null ? 0 : depth,
    );
  }
}
