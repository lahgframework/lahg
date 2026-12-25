/// The scripts browsers run, compiled for one project.
library;

import 'dart:io';

import 'package:lahg_render/lahg_render.dart';
import 'package:path/path.dart' as p;

import '../exit_codes.dart';
import '../process/dart.dart';
import '../project/project.dart';

/// Compiles the framework's browser runtime for [project] unless it is up to
/// date, and returns the file.
Future<File> buildClientRuntime(Project project) async {
  final output = File(p.join(project.workspace, ClientRuntime.scriptName));
  try {
    final runtime = ClientRuntime(
      packageRoot: Directory(project.requirePackage('lahg_render')),
      output: output,
      packages: project.packageConfig,
      dart: dartExecutable(),
    );
    await runtime.ensureBuilt();
  } on LahgClientException catch (error) {
    throw CliException(
      'the browser runtime cannot be built: ${error.message}',
      ExitCode.environment,
    );
  }
  return output;
}

/// Compiles the development client. Only `lahg dev` asks for it.
Future<File> buildDevClient(Project project) async {
  final package = project.requirePackage('lahg_cli');
  final source = File(
    p.join(package, 'lib/src/development/client/dev_client.dart'),
  );
  final output = File(p.join(project.workspace, 'dev_client.js'));
  if (output.existsSync() &&
      output.lastModifiedSync().isAfter(source.lastModifiedSync())) {
    return output;
  }
  try {
    await ClientRuntime.compileForBrowser(
      source,
      output: output,
      packages: project.packageConfig,
      dart: dartExecutable(),
    );
  } on LahgClientException catch (error) {
    throw CliException(
      'the development client cannot be built: ${error.message}',
      ExitCode.environment,
    );
  }
  return output;
}
