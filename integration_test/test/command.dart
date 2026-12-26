/// The lahg command, run inside a test.
library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:test/test.dart';

/// The address in a line of output.
String addressIn(String line) =>
    RegExp(r'http://[\w.\-\[\]:]+:\d+').stringMatch(line)!;

/// The error of a request to a server that has ended. Its port is free then,
/// and another program may have it already: one that does not speak HTTP.
final Matcher throwsNoServer = throwsA(
  anyOf(isA<SocketException>(), isA<HttpException>()),
);

/// Deletes [folder] with the programs in it, which Windows releases a moment
/// after they ended.
Future<void> deleteFolder(Directory folder) async {
  for (var i = 0; folder.existsSync(); i++) {
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      if (i == 20) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 200));
    }
  }
}

/// One command with its output.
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
        environment: {...Platform.environment}
          ..removeWhere((key, _) => key.startsWith('LAHG_'))
          ..addAll(environment),
        interrupts: _interrupts.stream,
      ),
    );
  }

  final StreamController<void> _interrupts = StreamController();
  final List<String> output = [];
  final StreamController<void> _written = StreamController.broadcast();
  late final Future<int> exitCode;

  void _onLine(String line) {
    output.add(line);
    _written.add(null);
  }

  /// Waits for a line from [start] on that contains [text].
  Future<String> says(String text, {int start = 0}) async {
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (true) {
      final line = output
          .skip(start)
          .where((line) => line.contains(text))
          .firstOrNull;
      if (line != null) return line;
      final left = deadline.difference(DateTime.now());
      if (left.isNegative) fail('never said "$text":\n${output.join('\n')}');
      await _written.stream.first.timeout(left, onTimeout: () {});
    }
  }

  /// What Ctrl+C does.
  Future<int> interrupt() {
    _interrupts.add(null);
    return exitCode;
  }
}
