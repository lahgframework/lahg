library;

import 'dart:convert';

import '../diagnostics/problem.dart';
import '../exit_codes.dart';
import '../project/app_plugins.dart';
import '../project/module_check.dart';
import 'command.dart';

class AnalyzeCommand extends LahgCommand {
  AnalyzeCommand(super.context) {
    argParser
      ..addFlag('strict', defaultsTo: null, help: 'Fail on warnings.')
      ..addFlag('json', negatable: false, help: 'Print the problems as JSON.');
  }

  @override
  String get name => 'analyze';

  @override
  String get description =>
      'Check .lah, .jsx and .html files without running the application.';

  @override
  Future<int> run() async {
    expectNoArguments();
    final project = context.project();
    final plugins = await AppPlugins.start(project, logger);
    final List<Problem> problems;
    try {
      problems = await ModuleCheck(project).runWith(plugins);
    } finally {
      await plugins?.close();
    }
    final errors = problems.where((problem) => problem.isError).length;
    if (argResults!.flag('json')) {
      logger.write(jsonEncode([for (final p in problems) p.toJson()]));
    } else {
      for (final problem in problems) {
        problem.log(logger);
      }
      logger.info(
        problems.isEmpty
            ? 'no problems in ${project.modules.length} files'
            : '$errors errors, ${problems.length - errors} warnings',
      );
    }
    final strict = argResults!.wasParsed('strict')
        ? argResults!.flag('strict')
        : project.config.strict;
    return errors > 0 || strict && problems.isNotEmpty
        ? ExitCode.compilation
        : ExitCode.success;
  }
}
