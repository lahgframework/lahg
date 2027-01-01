/// Comments, as an explanation shows them.
library;

/// The comment right above the line that [offset] of [text] is in, without
/// its slashes; empty when there is none.
String commentAbove(String text, int offset) {
  final lines = text
      .substring(0, text.lastIndexOf('\n', offset) + 1)
      .trimRight()
      .split('\n');
  // An empty line in between: the comment is about something else.
  final gap = text
      .substring(0, text.lastIndexOf('\n', offset) + 1)
      .substring(lines.join('\n').length);
  if ('\n'.allMatches(gap).length > 1) return '';
  final found = <String>[];
  if (lines.last.trimRight().endsWith('*/')) {
    for (final line in lines.reversed) {
      found.insert(
        0,
        line
            .trim()
            .replaceFirst(RegExp(r'\s*\*+/$'), '')
            .replaceFirst(RegExp(r'^(/\*+|\*)\s?'), ''),
      );
      if (line.trimLeft().startsWith('/*')) break;
      if (line.contains('/*')) return ''; // behind code
    }
  } else {
    for (final line in lines.reversed) {
      final comment = RegExp(r'^\s*//+ ?(.*)$').firstMatch(line.trimRight());
      if (comment == null) break;
      found.insert(0, comment[1]!);
    }
  }
  return found.join('\n').replaceFirst('@internal', '').trim();
}

/// [comment] as Markdown, which would take `<button>` for HTML.
String markdownOf(String comment) => comment.splitMapJoin(
  RegExp('`[^`]*`'),
  onNonMatch: (text) => text.replaceAll('<', r'\<'),
);
