/// The program `lahg`.
///
/// It is in `lib/`, and `bin/lahg.dart` only passes it on, because a compiled
/// program contains the address of its main file: as part of a package that is
/// `package:lahg_cli/src/lahg.dart` wherever it was compiled.
library;

import 'dart:io';

import 'cli.dart';

Future<void> main(List<String> arguments) async {
  final code = await runLahg(arguments);
  // What is left (a signal handler, standard input) must not keep the
  // process alive once the command is done.
  await Future.wait([stdout.flush(), stderr.flush()]);
  exit(code);
}
