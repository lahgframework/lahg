/// Reading the output of the Dart compiler.
library;

import 'package:path/path.dart' as p;

import 'problem.dart';

final _error = RegExp(
  r'^((?:file:///|package:|org-dartlang-app:///)?[^\s:][^:\n]*(?::[\\/][^:\n]*)?\.dart)'
  r':(\d+):(\d+): (?:Error|Warning): (.*)$',
);

/// The errors in [output], what `dart run` and `dart build` print when a
/// program does not compile. [directory] is where they ran.
///
/// Only locations the compiler gave are reported, never derived ones.
List<Problem> dartProblems(
  String output, {
  required String directory,
  required String Function(String path) display,
  String? Function(String package)? packageDirectory,
}) {
  final problems = <Problem>[];
  final lines = output.split('\n').map((l) => l.trimRight()).toList();
  for (var i = 0; i < lines.length; i++) {
    final match = _error.firstMatch(lines[i]);
    if (match == null) continue;
    final message = [match.group(4)!];
    // The message may go on; the source line quoted after it is indented.
    var next = i + 1;
    while (next < lines.length &&
        lines[next].isNotEmpty &&
        !lines[next].startsWith(' ') &&
        !lines[next].startsWith('\t') &&
        !_error.hasMatch(lines[next]) &&
        !(next + 1 < lines.length &&
            RegExp(r'^\s*\^+\s*$').hasMatch(lines[next + 1]))) {
      message.add(lines[next++]);
    }
    final line = int.parse(match.group(2)!);
    final path = _absolute(match.group(1)!, directory, packageDirectory);
    problems.add(
      Problem(
        kind: ProblemKind.compile,
        message: message.join('\n'),
        file: path == null ? match.group(1) : display(path),
        line: line,
        column: int.parse(match.group(3)!),
        excerpt: path == null ? const [] : Problem.excerptOf(path, line),
      ),
    );
  }
  return problems;
}

/// The file a stack trace or compiler names as [uri], or `null` when that is
/// not a file here (`dart:core`).
String? _absolute(
  String uri,
  String directory,
  String? Function(String package)? packageDirectory,
) {
  if (uri.startsWith('file:')) return p.normalize(p.fromUri(Uri.parse(uri)));
  if (uri.startsWith('package:')) {
    final slash = uri.indexOf('/');
    final folder = packageDirectory?.call(uri.substring(8, slash));
    if (folder == null) return null;
    return p.normalize(p.join(folder, 'lib', uri.substring(slash + 1)));
  }
  if (uri.startsWith('dart:') || uri.contains(':///')) return null;
  return p.normalize(p.join(directory, uri));
}

final _frame = RegExp(
  r'^#\d+\s+.*\((.+\.dart):(\d+):(\d+)\)$',
  multiLine: true,
);

/// The failure [message] of a running app, placed at the first frame of
/// [stackTrace] that is in the project's own code.
Problem runtimeProblem(
  String message,
  String stackTrace, {
  required String directory,
  required String Function(String path) display,
  String? Function(String package)? packageDirectory,
}) {
  for (final frame in _frame.allMatches(stackTrace)) {
    final path = _absolute(frame.group(1)!, directory, packageDirectory);
    if (path == null ||
        !p.isWithin(directory, path) ||
        p.isWithin(p.join(directory, '.dart_tool'), path)) {
      continue;
    }
    final line = int.parse(frame.group(2)!);
    return Problem(
      kind: ProblemKind.runtime,
      message: message,
      file: display(path),
      line: line,
      column: int.parse(frame.group(3)!),
      excerpt: Problem.excerptOf(path, line),
    );
  }
  return Problem(kind: ProblemKind.runtime, message: message);
}
