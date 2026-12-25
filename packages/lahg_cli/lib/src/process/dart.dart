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
