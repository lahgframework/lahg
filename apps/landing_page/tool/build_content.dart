/// Turns content/ into lib/content.g.dart.
///
///     dart run tool/build_content.dart          # write it
///     dart run tool/build_content.dart --check  # fail when it is out of date
///     dart run tool/build_content.dart --draft  # only warn of dead links
///
/// `lahg build` copies pages and public files, not files an application opens
/// by itself, so the text is compiled into the program.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_testing/lahg_testing.dart' show renderFile;
import 'package:markdown/markdown.dart' as md;

import 'highlight.dart';

const output = 'lib/content.g.dart';

void main(List<String> arguments) {
  final String source;
  try {
    source = buildContent(draft: arguments.contains('--draft'));
  } on FormatException catch (error) {
    stderr.writeln('content: ${error.message}');
    exitCode = 1;
    return;
  }
  final file = File(output);
  if (arguments.contains('--check')) {
    if (!file.existsSync() || file.readAsStringSync() != source) {
      stderr.writeln(
        '$output is out of date: dart run tool/build_content.dart',
      );
      exitCode = 1;
    }
    return;
  }
  file.writeAsStringSync(source);
  stdout.writeln('wrote $output');
}

String buildContent({bool draft = false}) {
  final landing = _withCode(
    jsonDecode(File('content/landing.json').readAsStringSync()),
  );
  final files =
      Directory('content/docs')
          .listSync()
          .whereType<File>()
          .where((file) => file.path.endsWith('.md'))
          .toList()
        ..sort((a, b) => _name(a).compareTo(_name(b)));
  final pages = [for (final file in files) _page(file)];
  try {
    _checkLinks(pages);
  } on FormatException catch (error) {
    if (!draft) rethrow;
    stderr.writeln(error.message);
  }
  for (final page in pages) {
    page.remove('ids');
  }
  // base64 keeps the generated source free of anything to escape.
  String encode(Object? value) {
    final packed = [...gzip.encode(utf8.encode(jsonEncode(value)))];
    // Names the system it was packed on. 255 is "unknown", so that the result
    // is the same on all of them.
    packed[9] = 255;
    final text = base64.encode(packed);
    return [
      for (var i = 0; i < text.length; i += 76)
        "    '${text.substring(i, i + 76 > text.length ? text.length : i + 76)}'",
    ].join('\n');
  }

  return '''
// Written by tool/build_content.dart from content/. Do not edit.

const landingData =
${encode(landing)};

const docsData =
${encode(pages)};
''';
}

/// Adds the highlighted 'html' to every {language, source}.
Object? _withCode(Object? value) => switch (value) {
  {'language': final String language, 'source': final String source} => {
    ...value,
    'html': highlight(source, language),
  },
  final Map<String, Object?> map => {
    for (final MapEntry(:key, :value) in map.entries) key: _withCode(value),
  },
  final List<Object?> list => [for (final item in list) _withCode(item)],
  _ => value,
};

String _name(File file) => file.uri.pathSegments.last;

Map<String, Object?> _page(File file) {
  final name = _name(file);
  final slug = RegExp(r'^\d+-([a-z0-9-]+)\.md$').firstMatch(name)?[1];
  if (slug == null) {
    throw FormatException('$name: the name has to look like 10-routing.md');
  }
  final text = file.readAsStringSync().replaceAll('\r\n', '\n');
  final front = RegExp(r'^---\n([\s\S]*?)\n---\n').firstMatch(text);
  if (front == null) throw FormatException('$name: no front matter');
  final fields = {
    for (final line in front[1]!.split('\n'))
      if (line.contains(':'))
        line.substring(0, line.indexOf(':')).trim(): line
            .substring(line.indexOf(':') + 1)
            .trim(),
  };
  for (final field in ['title', 'description', 'section']) {
    if ((fields[field] ?? '').isEmpty) {
      throw FormatException('$name: "$field" is missing');
    }
  }

  final document = md.Document(
    extensionSet: md.ExtensionSet.gitHubWeb,
    encodeHtml: true,
  );
  final nodes = document.parse(text.substring(front.end));
  final headings = <Map<String, Object?>>[];
  final ids = <String>{};
  _headings(name, nodes, headings, ids);
  return {
    'slug': slug,
    'title': fields['title'],
    'description': fields['description'],
    'section': fields['section'],
    'headings': headings,
    'html': _finish(md.renderToHtml(nodes)),
    'ids': ids,
  };
}

void _headings(
  String name,
  List<md.Node> nodes,
  List<Map<String, Object?>> headings,
  Set<String> ids,
) {
  for (final node in nodes) {
    if (node is! md.Element) continue;
    if (node.tag == 'h1') {
      throw FormatException('$name: the title is the only h1; begin with ##');
    }
    if (node.tag != 'h2' && node.tag != 'h3') {
      _headings(name, node.children ?? const [], headings, ids);
      continue;
    }
    final text = const HtmlUnescape().convert(node.textContent);
    final base = text
        .toLowerCase()
        .replaceAll(RegExp(r'[^a-z0-9]+'), '-')
        .replaceAll(RegExp(r'^-|-$'), '');
    var id = base;
    for (var i = 2; !ids.add(id); i++) {
      id = '$base-$i';
    }
    node.generatedId = id;
    headings.add({'id': id, 'text': text, 'level': node.tag == 'h2' ? 2 : 3});
  }
}

class HtmlUnescape {
  const HtmlUnescape();

  String convert(String text) => text
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'")
      .replaceAll('&amp;', '&');
}

/// `components/code.lah`, for pages that are Markdown.
String _codeBlock(String html, String language) => renderFile(
  'components/code.lah',
  props: {
    'code': {'html': html, 'language': language},
  },
).find('figure').outerHtml;

/// Highlights code, lets tables scroll and gives headings a link.
String _finish(String html) => html
    .replaceAllMapped(
      RegExp(
        r'<pre><code(?: class="language-([\w-]+)")?>([\s\S]*?)</code></pre>',
      ),
      (match) {
        // Components are .lah files, whatever the fence calls them.
        final language = switch (match[1]) {
          null => 'text',
          'jsx' || 'lahg' => 'lah',
          final name => name,
        };
        final code = highlight(
          const HtmlUnescape().convert(match[2]!),
          language,
        );
        return _codeBlock(code, language);
      },
    )
    .replaceAll('<table>', '<div class="table" tabindex="0"><table>')
    .replaceAll('</table>', '</table></div>')
    .replaceAllMapped(
      RegExp(r'<(h[23]) id="([^"]+)">([\s\S]*?)</\1>'),
      (match) =>
          '<${match[1]} id="${match[2]}">'
          '<a class="anchor" href="#${match[2]}">${match[3]}</a>'
          '</${match[1]}>',
    );

/// Links between pages have to lead somewhere.
void _checkLinks(List<Map<String, Object?>> pages) {
  final bySlug = {for (final page in pages) page['slug']: page};
  final problems = <String>[];
  for (final page in pages) {
    final links = RegExp(r'href="([^"]*)"').allMatches(page['html']! as String);
    for (final link in links.map((match) => match[1]!)) {
      if (link.startsWith('https://') || link == '/') continue;
      final parts = RegExp(r'^(?:/docs/([a-z0-9-]+))?(?:#(.+))?$')
          .firstMatch(link);
      final target = parts?[1] == null ? page : bySlug[parts![1]];
      final id = parts?[2];
      if (parts == null ||
          target == null ||
          (id != null && !(target['ids']! as Set<String>).contains(id))) {
        problems.add('${page['slug']}: $link leads nowhere');
      }
    }
  }
  if (problems.isNotEmpty) throw FormatException(problems.join('\n'));
}
