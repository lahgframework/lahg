/// Saves the website as plain files, for a host that runs no programs, such as
/// GitHub Pages.
///
///     dart run tool/export_site.dart               # for the root of a domain
///     dart run tool/export_site.dart --base=/lahg  # for a folder of it
///
/// Builds the application for production, runs it, follows every link from the
/// landing page on and writes what it answers to site/. Fails when a link leads
/// nowhere or a page needs a server, so that nothing broken gets published.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

const output = 'site';

Future<void> main(List<String> arguments) async {
  var base = '';
  for (final argument in arguments) {
    if (!argument.startsWith('--base=')) {
      stderr.writeln('usage: dart run tool/export_site.dart [--base=/folder]');
      exitCode = 2;
      return;
    }
    base = argument.substring('--base='.length);
  }
  try {
    final files = await exportSite(Directory(output), base: base);
    stdout.writeln('wrote $files files to $output/');
  } on FormatException catch (error) {
    stderr.writeln('export: ${error.message}');
    exitCode = 1;
  }
}

/// Replaces [out] by the website, whose address begins with [base]: empty, or
/// a path such as `/lahg`. Answers the number of files.
Future<int> exportSite(Directory out, {String base = ''}) async {
  if (!RegExp(r'^(/[A-Za-z0-9._-]+)*$').hasMatch(base)) {
    throw FormatException('--base has to look like /lahg, not "$base"');
  }
  const app = '.dart_tool/site_app';
  final build = await Process.run(Platform.resolvedExecutable, [
    'run',
    'lahg_cli:lahg',
    'build',
    '--out-dir=$app',
  ]);
  if (build.exitCode != 0) {
    throw FormatException('lahg build failed\n${build.stdout}${build.stderr}');
  }

  final server = await Process.start(
    File('$app/bin/server${Platform.isWindows ? '.exe' : ''}').absolute.path,
    const [],
    workingDirectory: app,
    environment: {'LAHG_HOST': '127.0.0.1', 'LAHG_PORT': '0'},
  );
  final Map<String, Answer> answers;
  try {
    answers = await _crawl(await _addressOf(server));
  } finally {
    server.kill();
    await server.exitCode;
  }

  final files = staticFiles(answers, base);
  if (out.existsSync()) out.deleteSync(recursive: true);
  for (final MapEntry(key: path, value: bytes) in files.entries) {
    File('${out.path}/$path')
      ..createSync(recursive: true)
      ..writeAsBytesSync(bytes);
  }
  return files.length;
}

/// What the server answered to a request.
class Answer {
  Answer(this.status, this.bytes, {this.html = false, this.policy});

  final int status;
  final List<int> bytes;
  final bool html;

  /// The header Content-Security-Policy.
  final String? policy;
}

/// The page of a path that does not exist.
const missing = '/404';

Future<Uri> _addressOf(Process server) {
  final address = Completer<Uri>();
  final said = StringBuffer();
  void listen(Stream<List<int>> stream) => stream
      .transform(utf8.decoder)
      .transform(const LineSplitter())
      .listen((line) {
        said.writeln(line);
        final port = RegExp(r'http://[^/\s]+:(\d+)').firstMatch(line)?[1];
        if (port != null && !address.isCompleted) {
          address.complete(Uri.parse('http://127.0.0.1:$port'));
        }
      });
  listen(server.stdout);
  listen(server.stderr);
  return address.future.timeout(
    const Duration(seconds: 30),
    onTimeout: () => throw FormatException('the server did not start\n$said'),
  );
}

Future<Map<String, Answer>> _crawl(Uri server) async {
  final client = HttpClient();
  final answers = <String, Answer>{};
  final problems = <String>[];
  final waiting = [(missing, 'the server'), ('/', 'the server')];
  try {
    while (waiting.isNotEmpty) {
      final (path, from) = waiting.removeLast();
      if (answers.containsKey(path)) continue;
      final request = await client.getUrl(server.resolve(path));
      request.followRedirects = false;
      final response = await request.close();
      final answer = answers[path] = Answer(
        response.statusCode,
        await response.fold(<int>[], (all, part) => all..addAll(part)),
        html: response.headers.contentType?.mimeType == 'text/html',
        policy: response.headers.value('content-security-policy'),
      );
      if (answer.status != (path == missing ? 404 : 200)) {
        problems.add('$path, linked from $from, answers ${answer.status}');
      } else if (answer.html) {
        rewriteAddresses(utf8.decode(answer.bytes), (address) {
          waiting.add((_split(address).$1, path));
          return address;
        });
      }
    }
  } finally {
    client.close(force: true);
  }
  if (problems.isNotEmpty) throw FormatException(problems.join('\n'));
  return answers;
}

/// The files that make a static host answer like the server did, by path.
Map<String, List<int>> staticFiles(Map<String, Answer> answers, String base) {
  // Next to a folder docs/, a file docs.html would be out of reach.
  bool isFolder(String path) =>
      path == '/' || answers.keys.any((other) => other.startsWith('$path/'));

  String move(String address) {
    final (path, rest) = _split(address);
    final slash = path != '/' && answers[path]!.html && isFolder(path);
    return '$base$path${slash ? '/' : ''}$rest';
  }

  final files = <String, List<int>>{};
  for (final MapEntry(key: path, value: answer) in answers.entries) {
    if (!answer.html) {
      files[path.substring(1)] = answer.bytes;
      continue;
    }
    final html = utf8.decode(answer.bytes);
    final needed = _needsServer(html);
    if (needed != null) {
      throw FormatException(
        '$path has $needed, which needs a server; this site has none',
      );
    }
    final name = isFolder(path)
        ? '${path == '/' ? '' : '$path/'}index.html'
        : '$path.html';
    files[name.startsWith('/') ? name.substring(1) : name] = utf8.encode(
      _withPolicy(rewriteAddresses(html, move), answer.policy),
    );
  }
  return files;
}

/// Path, and what follows it: `?query#fragment`.
(String, String) _split(String address) {
  final end = address.indexOf(RegExp('[?#]'));
  return end < 0
      ? (address, '')
      : (address.substring(0, end), address.substring(end));
}

/// Comments, scripts, styles and tags. `<` is escaped everywhere else, so the
/// text of a page, which is full of code, is never taken for one.
final _markup = RegExp(
  r'<!--[\s\S]*?-->'
  r'|(<script\b[^>]*>)([\s\S]*?)(</script>)'
  r'|(<style\b[^>]*>)([\s\S]*?)(</style>)'
  r'|<[a-zA-Z](?:[^>"]|"[^"]*")*>',
);
final _attribute = RegExp(
  r'(\s(?:href|src|action|data-lahg-state)=")([^"]*)(")',
);
final _url = RegExp(r'(url\(")(/[^"]*)("\))');

/// Whether [value] is an address of this site.
bool _isLocal(String value) => value.startsWith('/') && !value.startsWith('//');

/// [html] with [move] applied to every address of this site: in attributes, in
/// styles, and in the state islands start with.
String rewriteAddresses(String html, String Function(String address) move) {
  String state(String json) => jsonEncode(_moveLinks(jsonDecode(json), move));

  String tag(String text) => text.replaceAllMapped(_attribute, (match) {
    final value = _unescape(match[2]!);
    final moved = match[1]!.contains('data-lahg-state')
        ? state(value)
        : _isLocal(value)
        ? move(value)
        : value;
    return moved == value
        ? match[0]!
        : '${match[1]}${_escape(moved)}${match[3]}';
  });

  return html.replaceAllMapped(_markup, (match) {
    if (match[1] case final open?) {
      final source = match[2]!;
      final json = open.contains('application/json') && source.isNotEmpty;
      // "<" could end the script.
      final content = json ? state(source).replaceAll('<', r'\u003c') : source;
      return '${tag(open)}$content${match[3]}';
    }
    if (match[4] case final open?) {
      final css = match[5]!.replaceAllMapped(
        _url,
        (url) =>
            _isLocal(url[2]!) ? '${url[1]}${move(url[2]!)}${url[3]}' : url[0]!,
      );
      return '$open$css${match[6]}';
    }
    return match[0]!.startsWith('<!--') ? match[0]! : tag(match[0]!);
  });
}

/// Every "href" in the state of an island.
Object? _moveLinks(Object? value, String Function(String) move) =>
    switch (value) {
      final Map<String, Object?> map => {
        for (final MapEntry(:key, :value) in map.entries)
          key: key == 'href' && value is String && _isLocal(value)
              ? move(value)
              : _moveLinks(value, move),
      },
      final List<Object?> list => [
        for (final item in list) _moveLinks(item, move),
      ],
      _ => value,
    };

/// The first thing in [html] that sends a request a static host cannot answer.
String? _needsServer(String html) {
  final attribute = RegExp(
    r'\s(data-lahg-(?:get|post|put|patch|delete|rpc)|method="(?!get")[^"]*")',
    caseSensitive: false,
  );
  for (final match in _markup.allMatches(html)) {
    if (match[1] != null || match[4] != null) continue;
    final found = attribute.firstMatch(match[0]!);
    if (found != null && !match[0]!.startsWith('<!--')) return found[1];
  }
  return null;
}

/// A static host sends no headers of ours, but pages can carry their policy
/// themselves, all of it but `frame-ancestors`.
String _withPolicy(String html, String? policy) {
  if (policy == null) return html;
  final rules = policy
      .split(';')
      .map((rule) => rule.trim())
      .where((rule) => rule.isNotEmpty && !rule.startsWith('frame-ancestors'))
      .join('; ');
  const before = '<meta charset="UTF-8">';
  if (!html.contains(before))
    throw const FormatException('no charset in the page');
  return html.replaceFirst(
    before,
    '$before\n<meta http-equiv="Content-Security-Policy" '
    'content="${_escape(rules)}">',
  );
}

String _unescape(String text) => text
    .replaceAll('&lt;', '<')
    .replaceAll('&gt;', '>')
    .replaceAll('&quot;', '"')
    .replaceAll('&#39;', "'")
    .replaceAll('&amp;', '&');

String _escape(String text) => text
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');
