import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';

Future<void> main(List<String> arguments) async {
  final code = await runLahg(arguments);
  // What is left (a signal handler, standard input) must not keep the
  // process alive once the command is done.
  await Future.wait([stdout.flush(), stderr.flush()]);
  exit(code);
}
