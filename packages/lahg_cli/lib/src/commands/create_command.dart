library;

import 'dart:io';

import 'package:path/path.dart' as p;

import '../exit_codes.dart';
import '../process/dart.dart';
import '../project/framework_source.dart';
import '../project/templates.dart';
import 'command.dart';

class CreateCommand extends LahgCommand {
  CreateCommand(super.context) {
    argParser
      ..addOption(
        'template',
        abbr: 't',
        defaultsTo: 'minimal',
        allowed: [for (final template in projectTemplates) template.name],
        allowedHelp: {
          for (final template in projectTemplates)
            template.name: template.description,
        },
        help: 'What to start from.',
      )
      ..addOption(
        'entry',
        abbr: 'e',
        valueHelp: 'name',
        help:
            'What to call the page at "/": a file in views/ '
            '(defaults to "$defaultEntry").',
      )
      ..addFlag(
        'pub',
        defaultsTo: true,
        help: 'Install the dependencies with "dart pub get".',
      )
      ..addOption(
        'lahg-path',
        valueHelp: 'folder',
        help: 'Use the lahg packages of this checkout.',
      );
  }

  @override
  String get name => 'create';

  @override
  String get description => 'Create a new application.';

  @override
  String get invocation => 'lahg create <name>';

  @override
  Future<int> run() async {
    final rest = argResults!.rest;
    if (rest.isEmpty) usageException('name the project to create');
    if (rest.length > 1) usageException('unexpected argument "${rest[1]}"');
    final folder = p.normalize(
      p.join(p.absolute(context.directory), rest.single),
    );
    final project = p.basename(folder);
    if (nameProblem(project) case final problem?) usageException(problem);

    final template = projectTemplates.singleWhere(
      (template) => template.name == argResults!.option('template'),
    );
    final named = argResults!.option('entry');
    final entry = named?.replaceFirst(RegExp(r'\.lah$'), '') ?? defaultEntry;
    if (named != null) {
      if (entryProblem(entry, template) case final problem?) {
        usageException(problem);
      }
    }
    final source = switch (argResults!.option('lahg-path')) {
      final path? => FrameworkSource.checkout(p.join(context.directory, path)),
      null => await FrameworkSource.detect(),
    };
    _write(folder, {
      ...template.files(
        project,
        (package) => source.dependency(package, folder),
        entry: entry,
      ),
      ...source.filesFor(['lahg_server', 'lahg_cli', ...template.packages]),
    });
    final shown = p.relative(folder, from: context.directory);
    logger.info(
      'created $project from the template ${template.name} in $shown',
    );

    var installed = false;
    if (argResults!.flag('pub')) {
      logger.info('installing the dependencies');
      final result = await runDart(['pub', 'get'], directory: folder);
      installed = result.exitCode == 0;
      if (installed) {
        logger.debug(result.output);
      } else {
        logger.error('dart pub get failed:\n${result.output.trim()}');
      }
    }
    if (!logger.isQuiet) {
      logger.write(
        '\nNext:\n\n'
        '  cd $shown\n'
        '${installed ? '' : '  dart pub get\n'}'
        '  lahg dev\n',
      );
    }
    return installed || !argResults!.flag('pub')
        ? ExitCode.success
        : ExitCode.environment;
  }

  /// Why the page at `/` of a [template] cannot be called [name], or `null`.
  static String? entryProblem(String name, ProjectTemplate template) {
    if (!template.hasPages) {
      return 'the template ${template.name} has no pages, so no --entry';
    }
    if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]*$').hasMatch(name)) {
      return '"$name" cannot name a page: use letters, digits, - and _, and '
          'start with a letter';
    }
    if (template.hasPage(name.toLowerCase())) {
      return 'the template ${template.name} has another page called "$name"';
    }
    return null;
  }

  /// Why [name] cannot be the name of a project, or `null`: it becomes the
  /// name of a Dart package.
  static String? nameProblem(String name) {
    if (!RegExp(r'^[a-z_][a-z0-9_]*$').hasMatch(name)) {
      final better = name
          .toLowerCase()
          .replaceAll(RegExp('[^a-z0-9_]+'), '_')
          .replaceAll(RegExp(r'^[0-9_]+|_+$'), '');
      return '"$name" is not a valid project name: use lowercase letters, '
          'digits and _, and do not start with a digit'
          '${better.isEmpty || nameProblem(better) != null ? '' : ' (like "$better")'}';
    }
    if (_reserved.contains(name)) {
      return '"$name" is a word of the Dart language and cannot name a project';
    }
    if (name.startsWith('lahg_') || _taken.contains(name)) {
      return '"$name" is the name of a package the project depends on';
    }
    return null;
  }

  static const _taken = {
    'test',
    'args',
    'path',
    'web',
    'yaml',
    'watcher',
    'crypto',
    'sqlite3',
  };

  static const _reserved = {
    'assert', 'await', 'break', 'case', 'catch', 'class', 'const', //
    'continue', 'default', 'do', 'else', 'enum', 'extends', 'false', 'final',
    'finally', 'for', 'if', 'in', 'is', 'new', 'null', 'rethrow', 'return',
    'super', 'switch', 'this', 'throw', 'true', 'try', 'var', 'void', 'while',
    'with', 'yield',
  };

  static void _write(String folder, Map<String, String> files) {
    final directory = Directory(folder);
    switch (FileSystemEntity.typeSync(folder)) {
      case FileSystemEntityType.notFound:
        break;
      case FileSystemEntityType.directory when directory.listSync().isEmpty:
        break;
      default:
        throw CliException(
          '$folder already exists and is not empty',
          ExitCode.failure,
          hint: 'choose another name; nothing was changed',
        );
    }
    final existed = directory.existsSync();
    try {
      files.forEach((path, text) {
        // `exclusive`: whatever appeared there meanwhile is not ours.
        File(p.join(folder, path))
          ..createSync(recursive: true, exclusive: true)
          ..writeAsStringSync(text);
      });
    } on FileSystemException catch (error) {
      // Half a project helps nobody.
      if (!existed && directory.existsSync()) {
        directory.deleteSync(recursive: true);
      }
      throw CliException(
        'cannot create $folder: ${error.osError?.message ?? error.message}',
        ExitCode.failure,
      );
    }
  }
}
