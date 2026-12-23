/// Compiles the lahg client runtime: `dart run build.dart [--force]`.
///
/// Produces `build/lahg.js`, which `lahg_server` serves as
/// `/_lahg/runtime.js`. The output is a build artifact and stays out of
/// version control; sources in `bin/` and `lib/` are the truth.
import 'dart:io';

import 'package:lahg_render/lahg_render.dart';

Future<void> main(List<String> args) async {
  final runtime = ClientRuntime();
  try {
    final result = await runtime.build(force: args.contains('--force'));
    if (result.built) {
      stdout.writeln('built  ${runtime.artifact.path}');
      stdout.writeln('  raw   ${result.bytes} bytes');
      stdout.writeln('  gzip  ${result.gzipBytes} bytes');
      stdout.writeln('  took  ${result.elapsed.inMilliseconds} ms');
    } else {
      stdout.writeln(
        'fresh  ${runtime.artifact.path} '
        '(${result.bytes} raw, ${result.gzipBytes} gzip)',
      );
    }
  } on LahgClientException catch (error) {
    stderr.writeln(error.message);
    exitCode = 1;
  }
}
