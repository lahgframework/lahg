library;

import 'package:lahg_core/lahg_core.dart' show ConfigurationError;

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
      ..addFlag('strict', defaultsTo: null, help: 'Fail on warnings.');
  }

  @override
  String get name => 'build';

  @override
  String get description => 'Build the application for production.';

  @override
  Future<int> run() async {
    expectNoArguments();
    var project = context.project();
    var config = project.config.copyWith(
      strict: argResults!.wasParsed('strict')
          ? argResults!.flag('strict')
          : null,
    );
    if (argResults!.option('out-dir') case final output?) {
      try {
        config = withOutput(config, output);
      } on ConfigurationError catch (error) {
        usageException('--out-dir: ${error.message}');
      }
    }
    project = project.withConfig(config);
    final report = await Builder(project, logger).run();
    logger.info(
      'built ${report.pages} ${report.pages == 1 ? 'page' : 'pages'} into '
      '${project.display(project.output)}: ${report.files} files, '
      '${(report.bytes / 1024 / 1024).toStringAsFixed(1)} MB '
      '(${(report.elapsed.inMilliseconds / 1000).toStringAsFixed(1)} s)',
    );
    logger.info('run it with "lahg start"');
    return ExitCode.success;
  }
}
