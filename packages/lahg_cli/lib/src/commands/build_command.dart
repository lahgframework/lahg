library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_core/lahg_core.dart' show ConfigurationError;
import 'package:path/path.dart' as p;

import '../production/builder.dart';
import '../exit_codes.dart';
import 'command.dart';

class BuildCommand extends LahgCommand {
  BuildCommand(super.context) {
    argParser
      ..addOption(
        'out-dir',
        abbr: 'o',
        valueHelp: 'folder',
        help: 'Folder to build into, relative to the project.',
      )
      ..addFlag('strict', defaultsTo: null, help: 'Fail on warnings.')
      ..addFlag(
        'minify',
        defaultsTo: null,
        help: 'Shorten styles and the browser runtime.',
      )
      ..addFlag(
        'source-maps',
        defaultsTo: null,
        help: 'Publish source maps of the browser runtime.',
      )
      ..addFlag(
        'cache',
        defaultsTo: null,
        help: 'Reuse what earlier builds compiled.',
      )
      ..addFlag(
        'clear-cache',
        negatable: false,
        help: 'Delete what earlier builds compiled first.',
      )
      ..addOption(
        'report',
        valueHelp: 'file',
        help: 'Write sizes, addresses and durations to a JSON file.',
      );
  }

  @override
  String get name => 'build';

  @override
  String get description => 'Build the application for production.';

  @override
  Future<int> run() async {
    expectNoArguments();
    bool? flag(String name) =>
        argResults!.wasParsed(name) ? argResults!.flag(name) : null;
    var project = context.project();
    var config = project.config.copyWith(
      strict: flag('strict'),
      minify: flag('minify'),
      sourceMaps: flag('source-maps'),
      compilationCache: flag('cache'),
    );
    if (argResults!.option('out-dir') case final output?) {
      try {
        config = withOutput(config, output);
      } on ConfigurationError catch (error) {
        usageException('--out-dir: ${error.message}');
      }
    }
    project = project.withConfig(config);
    final builder = Builder(project, logger);
    if (argResults!.flag('clear-cache')) builder.cache.clear();
    final report = await builder.run();
    if (argResults!.option('report') case final path?) {
      final file = File(p.join(project.directory, path));
      try {
        file.parent.createSync(recursive: true);
        file.writeAsStringSync(
          '${const JsonEncoder.withIndent('  ').convert(report)}\n',
        );
      } on FileSystemException catch (error) {
        throw CliException(
          'the report cannot be written to ${project.display(file.path)}: '
          '${error.osError?.message ?? error.message}',
          ExitCode.failure,
        );
      }
    }
    logger.info(
      'built ${report.pages} ${report.pages == 1 ? 'page' : 'pages'} into '
      '${project.display(project.output)}: ${report.files} files, '
      '${(report.bytes / 1024 / 1024).toStringAsFixed(1)} MB '
      '(${(report.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s)',
    );
    report.lines.forEach(logger.info);
    logger.info('run it with "lahg start"');
    return ExitCode.success;
  }
}
