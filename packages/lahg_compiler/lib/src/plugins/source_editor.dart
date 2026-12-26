/// Changing the text of a module without losing track of where it came from.
library;

import '../shared/source_location.dart';

/// The text of a module, for a plugin to change before it is parsed.
///
/// Changes are described against [text] as the plugin got it and applied all
/// at once, so their order does not matter and offsets do not shift:
///
/// ```dart
/// for (final match in RegExp(r'@icon\((\w+)\)').allMatches(source.text)) {
///   source.replace(match.start, match.end, '<Icon name="${match[1]}" />');
/// }
/// ```
///
/// Errors in the result are reported where the original text was.
class SourceEditor {
  SourceEditor(this.text, {required this.path});

  final String text;

  /// The module, relative to the application (`views/index.lah`) or its
  /// package (`package:ui/button.lah`).
  final String path;

  final List<({int start, int end, String text})> _edits = [];

  /// Puts [replacement] in place of `text[start, end)`.
  void replace(int start, int end, String replacement) {
    RangeError.checkValidRange(start, end, text.length);
    _edits.add((start: start, end: end, text: replacement));
  }

  /// Puts [inserted] before the character at [offset].
  void insert(int offset, String inserted) => replace(offset, offset, inserted);

  /// Replaces every match of [pattern] by what [replacement] returns.
  void replaceAll(Pattern pattern, String Function(Match match) replacement) {
    for (final match in pattern.allMatches(text)) {
      replace(match.start, match.end, replacement(match));
    }
  }

  /// The changed text and where its parts were.
  ///
  /// Throws a [StateError] when two changes concern the same characters.
  (String, SourceMapping) apply() {
    if (_edits.isEmpty) return (text, SourceMapping.identity(text));
    // Insertions at one place stay in the order they were made.
    final edits = _edits.indexed.toList()
      ..sort((a, b) {
        final byStart = a.$2.start.compareTo(b.$2.start);
        return byStart != 0 ? byStart : a.$1.compareTo(b.$1);
      });
    final out = StringBuffer();
    final parts = <({int at, int from, int length})>[];
    var done = 0;
    for (final (_, edit) in edits) {
      if (edit.start < done) {
        throw StateError(
          'two changes concern the same text at offset ${edit.start}',
        );
      }
      parts.add((at: out.length, from: done, length: edit.start - done));
      out.write(text.substring(done, edit.start));
      parts.add((at: out.length, from: edit.start, length: 0));
      out.write(edit.text);
      done = edit.end;
    }
    parts.add((at: out.length, from: done, length: text.length - done));
    out.write(text.substring(done));
    return ('$out', SourceMapping._(text, parts, null));
  }
}

/// Where the characters of a changed text were in the original.
class SourceMapping {
  SourceMapping._(this._original, this._parts, this._before);

  /// Nothing changed.
  SourceMapping.identity(String text)
    : this._(text, [(at: 0, from: 0, length: text.length)], null);

  /// The text the parts refer to.
  final String _original;

  /// Runs of the new text, each copied `length` characters from `from`;
  /// what goes beyond that is new, and stands for the place `from`.
  final List<({int at, int from, int length})> _parts;

  /// What happened to the text before that.
  final SourceMapping? _before;

  /// Reads what [toJson] wrote, for a module whose text was [original].
  factory SourceMapping.fromJson(List<Object?> json, String original) {
    SourceMapping? before;
    for (final step in json) {
      final numbers = (step! as List).cast<int>();
      before = SourceMapping._(original, [
        for (var i = 0; i < numbers.length; i += 3)
          (at: numbers[i], from: numbers[i + 1], length: numbers[i + 2]),
      ], before);
    }
    return before!;
  }

  /// The parts of every step, first one first, as triples.
  List<List<int>> toJson() => [
    ...?_before?.toJson(),
    [
      for (final part in _parts) ...[part.at, part.from, part.length],
    ],
  ];

  /// This mapping for a text that [earlier] had changed already.
  SourceMapping after(SourceMapping earlier) =>
      SourceMapping._(_original, _parts, earlier);

  /// The offset in the original that [offset] in the new text stands for.
  int originalOffset(int offset) {
    var low = 0;
    var high = _parts.length - 1;
    while (low < high) {
      final middle = (low + high + 1) >> 1;
      if (_parts[middle].at <= offset) {
        low = middle;
      } else {
        high = middle - 1;
      }
    }
    final part = _parts[low];
    final into = offset - part.at;
    final original = part.from + (into < part.length ? into : part.length);
    return _before?.originalOffset(original) ?? original;
  }

  late final String _source = _before?._source ?? _original;
  late final List<int> _lines = [
    0,
    for (var i = 0; i < _source.length; i++)
      if (_source.codeUnitAt(i) == 0x0A) i + 1,
  ];

  /// The place in the original that [offset] in the new text stands for.
  SourceLocation locate(int offset) {
    final original = originalOffset(offset);
    var line = _lines.length - 1;
    while (_lines[line] > original) {
      line--;
    }
    return SourceLocation(
      line: line + 1,
      column: original - _lines[line] + 1,
      offset: original,
    );
  }
}
