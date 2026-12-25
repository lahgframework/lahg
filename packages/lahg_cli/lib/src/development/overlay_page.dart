/// The page a browser gets when there is no page to show.
library;

import 'package:lahg_server/lahg_server.dart' show escapeHtml;

import '../diagnostics/problem.dart';

/// [problems] as a complete HTML document that needs no script. Everything
/// in it that comes from a problem is escaped.
String overlayPage(List<Problem> problems) {
  final body = StringBuffer();
  for (final problem in problems) {
    body
      ..write('<section><h2>${escapeHtml(problem.kind.label)}')
      ..write(
        problem.code == null
            ? ''
            : ' <small>${escapeHtml(problem.code)}</small>',
      )
      ..write('</h2><p class="message">${escapeHtml(problem.message)}</p>');
    if (problem.location case final location?) {
      body.write('<p class="location">${escapeHtml(location)}</p>');
    }
    if (problem.excerpt.isNotEmpty) {
      body.write('<pre>');
      for (final (number, text) in problem.excerpt) {
        final marked = number == problem.line;
        final line = '${'$number'.padLeft(4)} | ${escapeHtml(text)}';
        body.writeln(marked ? '<mark>$line</mark>' : line);
      }
      body.write('</pre>');
    }
    if (problem.suggestion case final suggestion?) {
      body.write('<p>${escapeHtml(suggestion)}</p>');
    }
    body.writeln('</section>');
  }
  return '''
<!DOCTYPE html>
<html lang="en">
<head>
<meta charset="UTF-8">
<meta name="viewport" content="width=device-width, initial-scale=1.0">
<title>lahg dev: ${problems.length == 1 ? '1 problem' : '${problems.length} problems'}</title>
<style>
body { margin: 0; padding: 2rem; background: #16181d; color: #e6e8ee; font: 15px/1.5 system-ui, sans-serif; }
main { max-width: 60rem; margin: 0 auto; }
section { margin: 0 0 1.5rem; padding: 1rem 1.25rem; background: #1f232b; border-left: 4px solid #ff6b6b; border-radius: 4px; }
h2 { margin: 0; font-size: 1rem; color: #ff8f8f; }
small { color: #9aa3b2; font-weight: normal; }
.message { font: 1rem/1.5 ui-monospace, monospace; white-space: pre-wrap; overflow-wrap: anywhere; }
.location { color: #8ab4f8; font-family: ui-monospace, monospace; }
pre { overflow-x: auto; padding: .75rem; background: #16181d; border-radius: 4px; }
mark { background: #4a2328; color: inherit; }
footer { color: #9aa3b2; }
</style>
</head>
<body>
<main id="lahg-problems">
$body<footer>This page updates by itself once the problem is fixed.</footer>
</main>
</body>
</html>
''';
}
