library;

import 'dart:async';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart' show ConfigurationError;
import 'package:lahg_server/host.dart';
import 'package:lahg_server/lahg_server.dart' show BuildAsset, BuildAssets;
import 'package:path/path.dart' as p;

import '../exit_codes.dart';
import '../process/dart.dart';
import 'command.dart';

class StartCommand extends LahgCommand {
  StartCommand(super.context) {
    addServerOptions(this);
    argParser.addOption(
      'out-dir',
      abbr: 'o',
      valueHelp: 'folder',
      help: 'Folder "lahg build" wrote, relative to the project.',
    );
  }

  @override
  String get name => 'start';

  @override
  String get description => 'Run the application built by "lahg build".';

  @override
  Future<int> run() async {
    expectNoArguments();
    final (host, port) = (this.host, this.port);
    var project = context.project();
    if (argResults!.option('out-dir') case final output?) {
      try {
        project = project.withConfig(withOutput(project.config, output));
      } on ConfigurationError catch (error) {
        usageException('--out-dir: ${error.message}');
      }
    }
    final output = Directory(project.output);
    final shown = project.display(output.path);
    if (!File(p.join(output.path, BundleManifest.fileName)).existsSync()) {
      throw CliException(
        'there is no production build in $shown',
        ExitCode.failure,
        hint: 'run "lahg build" first; "lahg dev" is for development',
      );
    }
    final BundleManifest manifest;
    final BuildAssets? assets;
    try {
      manifest = BundleManifest.read(output);
      assets = manifest.assets == null
          ? null
          : BuildAssets.read(File(p.join(output.path, manifest.assets)));
    } on ConfigurationError catch (error) {
      throw CliException(error.message, ExitCode.failure);
    }
    final executable = p.join(output.path, manifest.executable);
    for (final path in [
      executable,
      p.join(output.path, manifest.root),
      if (manifest.clientRuntime case final script?)
        p.join(output.path, script),
      for (final asset in assets?.files.values ?? const <BuildAsset>[])
        p.join(output.path, asset.file),
    ]) {
      if (FileSystemEntity.typeSync(path) == FileSystemEntityType.notFound) {
        throw CliException(
          'the production build is incomplete: ${project.display(path)} is '
          'missing',
          ExitCode.failure,
          hint: 'run "lahg build" again',
        );
      }
    }

    final Process process;
    try {
      process = await Process.start(
        executable,
        const [],
        workingDirectory: project.directory,
        environment: {
          ...context.environment,
          'LAHG_ENV': context.environment['LAHG_ENV'] ?? 'production',
          BundleHost.supervisedVariable: '1',
          'LAHG_HOST': ?host,
          if (port != null) 'LAHG_PORT': '$port',
        },
      );
    } on ProcessException catch (error) {
      throw CliException(
        'the built application cannot be run here: ${error.message}',
        ExitCode.environment,
        hint: 'a build only runs on the system it was made on',
      );
    }
    process.stdin.done.ignore();
    // It stops gracefully when its input ends, which also happens when this
    // process is killed.
    final interrupts = context.interrupts.listen(
      (_) => process.stdin.close().ignore(),
    );
    await Future.wait([
      linesOf(process.stdout).forEach(logger.passThrough),
      linesOf(process.stderr)
          .forEach((line) => logger.passThrough(line, error: true)),
    ]);
    final code = await process.exitCode;
    await interrupts.cancel();
    logger.debug('the application ended with exit code $code');
    return code;
  }
}
