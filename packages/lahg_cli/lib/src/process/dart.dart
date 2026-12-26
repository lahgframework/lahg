/// Running the Dart SDK.
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:path/path.dart' as p;

import '../exit_codes.dart';

/// The `dart` program: the one running this tool, else, for a tool installed
/// with `dart install`, the one on the PATH.
///
/// Throws a [CliException] when there is none.
String dartExecutable() {
  final own = Platform.resolvedExecutable;
  if (p.basenameWithoutExtension(own).startsWith('dart')) return own;
  final found = findDart(Platform.environment['PATH'] ?? '');
  if (found != null) return found;
  throw const CliException(
    'the Dart SDK is not on the PATH',
    ExitCode.environment,
    hint: 'install it (https://dart.dev/get-dart) and open a new terminal',
  );
}

/// The `dart` program in the folders of [path], the value of `PATH`.
String? findDart(String path, {bool? windows}) {
  final onWindows = windows ?? Platform.isWindows;
  final name = onWindows ? 'dart.exe' : 'dart';
  for (final folder in path.split(onWindows ? ';' : ':')) {
    if (folder.isEmpty) continue;
    // Flutter puts a script there; the program itself is in its cache.
    for (final candidate in [
      p.join(folder, 'cache', 'dart-sdk', 'bin', name),
      p.join(folder, name),
    ]) {
      if (File(candidate).existsSync()) return candidate;
    }
  }
  return null;
}

/// The version of the Dart SDK this tool runs, which need not be the one it
/// was compiled with; `null` when there is none.
Future<String?> dartVersion({required String directory}) async {
  final String program;
  try {
    program = dartExecutable();
  } on CliException {
    return null;
  }
  final version = RegExp(r'\d+\.\d+\.\d+\S*');
  try {
    // `<sdk>/bin/dart`, perhaps behind a link, and `<sdk>/version`.
    final own = File(program).resolveSymbolicLinksSync();
    final file = File(p.join(p.dirname(p.dirname(own)), 'version'));
    final text = file.readAsStringSync().trim();
    if (version.matchAsPrefix(text)?.end == text.length) return text;
  } on FileSystemException {
    // Not in an SDK: a program that starts another one.
  }
  final result = await runDart(['--version'], directory: directory);
  final said = version.firstMatch(result.output)?.group(0);
  return result.exitCode == 0 ? said : null;
}

/// Starts `dart` with [arguments].
///
/// Throws a [CliException] when there is no usable SDK.
Future<Process> startDart(
  List<String> arguments, {
  required String directory,
  Map<String, String> environment = const {},
  ProcessStartMode mode = ProcessStartMode.normal,
}) async {
  try {
    return await Process.start(
      dartExecutable(),
      arguments,
      workingDirectory: directory,
      environment: environment,
      mode: mode,
    );
  } on ProcessException catch (error) {
    throw CliException(
      'cannot run dart: ${error.message}',
      ExitCode.environment,
      hint: 'install the Dart SDK and put it on the PATH',
    );
  }
}

/// Runs `dart` with [arguments] to its end and collects what it prints.
Future<({int exitCode, String output})> runDart(
  List<String> arguments, {
  required String directory,
  Map<String, String> environment = const {},
}) async {
  final process = await startDart(
    arguments,
    directory: directory,
    environment: environment,
  );
  await process.stdin.close();
  final output = StringBuffer();
  await Future.wait([
    for (final stream in [process.stdout, process.stderr])
      linesOf(stream).forEach(output.writeln),
  ]);
  return (exitCode: await process.exitCode, output: output.toString());
}

/// [stream] as lines of text; bytes that are not UTF-8 become `�`.
Stream<String> linesOf(Stream<List<int>> stream) => stream
    .transform(const Utf8Decoder(allowMalformed: true))
    .transform(const LineSplitter());
