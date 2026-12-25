library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart' show diagnosticOf;
import 'package:lahg_language_server/analysis.dart';
import 'package:path/path.dart' as p;

import '../diagnostics/problem.dart';
import '../exit_codes.dart';
import 'command.dart';

class FormatCommand extends LahgCommand {
  FormatCommand(super.context) {
    argParser.addFlag(
      'check',
      negatable: false,
      help: 'Change nothing; fail when a file is not formatted.',
    );
  }

  @override
  String get name => 'format';

  @override
  String get description =>
      'Format .lah and .jsx files: indentation, trailing space, blank lines.';

  @override
  String get invocation => 'lahg format [files or folders]';

  @override
  Future<int> run() async {
    final project = context.project();
    final files = <String>{};
    if (argResults!.rest.isEmpty) {
      files.addAll(project.modules);
    }
    for (final argument in argResults!.rest) {
      final path = p.normalize(p.join(p.absolute(context.directory), argument));
      switch (FileSystemEntity.typeSync(path)) {
        case FileSystemEntityType.file:
          files.add(path);
        case FileSystemEntityType.directory:
          files.addAll(project.filesIn(path));
        default:
          usageException('there is no "$argument"');
      }
    }
    files.removeWhere(
      (file) => !const {'.lah', '.jsx'}.contains(p.extension(file)),
    );

    final check = argResults!.flag('check');
    var changed = 0;
    var invalid = 0;
    for (final file in files) {
      final source = File(file).readAsStringSync();
      final String formatted;
      try {
        formatted = formatSource(source);
      } on Exception catch (error) {
        final diagnostic = diagnosticOf(error, file: file);
        if (diagnostic == null) rethrow;
        Problem.of(diagnostic, display: project.display).log(logger);
        invalid++;
        continue;
      }
      if (formatted == source) continue;
      changed++;
      if (!check) File(file).writeAsStringSync(formatted);
      logger.info(
        '${check ? 'not formatted' : 'formatted'}: ${project.display(file)}',
      );
    }
    logger.info(
      '${files.length} files, $changed ${check ? 'not formatted' : 'changed'}',
    );
    return invalid > 0
        ? ExitCode.compilation
        : check && changed > 0
        ? ExitCode.failure
        : ExitCode.success;
  }
}
