/// Source locations and spans shared by every compiler stage.
///
/// A [SourceSpan] records where a construct started and ended in the
/// original source. Diagnostics attach one so an error can point at exact
/// text instead of only a line number.
library;

/// A single position in a source file.
///
/// [line] and [column] are 1-based; [offset] is a 0-based character index
/// into the source.
class SourceLocation {
  const SourceLocation({
    required this.line,
    required this.column,
    required this.offset,
  });

  /// 1-based line number.
  final int line;

  /// 1-based column number.
  final int column;

  /// 0-based character offset from the start of the source.
  final int offset;

  @override
  bool operator ==(Object other) =>
      other is SourceLocation &&
      other.line == line &&
      other.column == column &&
      other.offset == offset;

  @override
  int get hashCode => Object.hash(line, column, offset);

  @override
  String toString() => '$line:$column';
}

/// The half-open source range `[start, end)` of a construct.
///
/// [file] is `null` for snippets compiled from a string without a name.
/// [endLine]/[endColumn] are 1-based positions of the first character
/// *after* the construct.
class SourceSpan {
  const SourceSpan({required this.start, required this.end, this.file});

  /// Spans [startOffset, endOffset) in [file].
  SourceSpan.offsets({
    required int startOffset,
    required int endOffset,
    required int line,
    required int column,
    this.file,
  }) : start = SourceLocation(line: line, column: column, offset: startOffset),
       end = SourceLocation(line: line, column: column, offset: endOffset);

  /// First character of the construct.
  final SourceLocation start;

  /// First character *after* the construct.
  final SourceLocation end;

  /// Source file path this span refers to, when known.
  final String? file;

  /// Number of characters covered.
  int get length => end.offset - start.offset;

  /// Whether this span is inside [other] (or equal to it).
  bool contains(SourceSpan other) =>
      other.start.offset >= start.offset && other.end.offset <= end.offset;

  /// The span covering both this span and [other].
  SourceSpan expand(SourceSpan other) {
    final a = start.offset <= other.start.offset ? start : other.start;
    final b = end.offset >= other.end.offset ? end : other.end;
    return SourceSpan(start: a, end: b, file: file ?? other.file);
  }

  @override
  bool operator ==(Object other) =>
      other is SourceSpan &&
      other.start == start &&
      other.end == end &&
      other.file == file;

  @override
  int get hashCode => Object.hash(start, end, file);

  @override
  String toString() {
    final name = file ?? '<source>';
    return '$name:${start.line}:${start.column}';
  }
}
