library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:test/test.dart';

/// A temporary folder that is gone when the test, or group, is over.
Directory temporaryFolder() {
  final folder = Directory.systemTemp.createTempSync('lahg_tool_');
  addTearDown(() => _delete(folder));
  // The system may name its folder by a link or a short name; what programs
  // report is the real one.
  return Directory(folder.resolveSymbolicLinksSync());
}

Future<void> _delete(Directory folder) async {
  // Windows releases a program's files a moment after it ended.
  for (var i = 0; folder.existsSync(); i++) {
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      if (i == 25) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}

/// Writes [files], text by path, below [folder].
void writeFiles(Directory folder, Map<String, String> files) =>
    files.forEach((path, text) {
      File('${folder.path}/$path')
        ..createSync(recursive: true)
        ..writeAsStringSync(text);
    });

/// A command that runs in this process.
class Command {
  Command(
    Directory directory,
    List<String> arguments, {
    Map<String, String> environment = const {},
  }) {
    exitCode = runLahg(
      arguments,
      context: CliContext(
        logger: Logger(out: _onLine, err: _onLine, color: false),
        directory: directory.path,
        environment: environment,
        interrupts: _interrupts.stream,
      ),
    );
  }

  final StreamController<void> _interrupts = StreamController();
  final StreamController<void> _written = StreamController.broadcast();
  final List<String> lines = [];
  late final Future<int> exitCode;

  String get output => lines.join('\n');

  void _onLine(String line) {
    lines.add(line);
    _written.add(null);
  }

  /// Waits for [text] in a line from number [from] on.
  Future<String> says(String text, {int from = 0}) async {
    final deadline = DateTime.now().add(const Duration(seconds: 60));
    while (true) {
      for (final line in lines.skip(from)) {
        if (line.contains(text)) return line;
      }
      final left = deadline.difference(DateTime.now());
      if (left.isNegative) fail('never said "$text":\n$output');
      await _written.stream.first.timeout(left, onTimeout: () {});
    }
  }

  /// What Ctrl+C does.
  Future<int> interrupt() {
    _interrupts.add(null);
    return exitCode;
  }
}

/// Runs a command to its end.
Future<(int, String)> lahg(
  Directory directory,
  List<String> arguments, {
  Map<String, String> environment = const {},
}) async {
  final command = Command(directory, arguments, environment: environment);
  return (await command.exitCode, command.output);
}

/// Creates a project with its dependencies installed.
Future<Directory> createProject(String template, {String name = 'app'}) async {
  final folder = temporaryFolder();
  final (code, output) = await lahg(folder, ['create', name, '-t', template]);
  expect(code, ExitCode.success, reason: output);
  return Directory('${folder.path}/$name');
}

/// Answer to `GET` [url], as a browser would ask.
Future<({int status, String body, HttpHeaders headers})> get(
  String url, {
  Map<String, String> headers = const {},
}) async {
  final client = HttpClient();
  try {
    final request = await client.getUrl(Uri.parse(url));
    request.headers.set(HttpHeaders.acceptHeader, 'text/html');
    headers.forEach(request.headers.set);
    final response = await request.close();
    return (
      status: response.statusCode,
      body: await utf8.decodeStream(response),
      headers: response.headers,
    );
  } finally {
    client.close();
  }
}

/// The address in a line of output.
String addressIn(String line) =>
    RegExp(r'http://[\w.\-\[\]:]+:\d+').stringMatch(line)!;

/// The error of a request to a server that has ended. Its port is free then,
/// and another program may have it already: one that does not speak HTTP.
final Matcher throwsNoServer = throwsA(
  anyOf(isA<SocketException>(), isA<HttpException>()),
);
