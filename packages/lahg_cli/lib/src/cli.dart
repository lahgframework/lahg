/// The `lahg` command: arguments in, exit code out.
library;

import 'dart:io' show FileSystemException;

import 'package:args/args.dart';
import 'package:args/command_runner.dart';

import 'commands/analyze_command.dart';
import 'commands/build_command.dart';
import 'commands/command.dart';
import 'commands/create_command.dart';
import 'commands/dev_command.dart';
import 'commands/doctor_command.dart';
import 'commands/format_command.dart';
import 'commands/language_server_command.dart';
import 'commands/migrate_command.dart';
import 'commands/sdk_command.dart';
import 'commands/start_command.dart';
import 'commands/test_command.dart';
import 'exit_codes.dart';
import 'logging/logger.dart';
import 'process/dart.dart';
import 'version.dart';

/// Runs the tool with [arguments]. Never throws; every failure is reported
/// through the logger of [context] and as an [ExitCode].
Future<int> runLahg(List<String> arguments, {CliContext? context}) async {
  final cli = context ?? CliContext(logger: Logger());
  final logger = cli.logger;
  try {
    return await _LahgRunner(cli).run(arguments) ?? ExitCode.success;
  } on UsageException catch (error) {
    logger.error('${error.message}\n\n${error.usage}');
    return ExitCode.usage;
  } on CliException catch (error) {
    logger.error(
      [
        error.message,
        if (error.hint case final hint?) 'Hint: $hint',
      ].join('\n'),
    );
    return error.exitCode;
  } on FileSystemException catch (error) {
    logger.error(
      '${error.message}: ${error.path}'
      '${error.osError == null ? '' : ' (${error.osError!.message})'}',
    );
    return ExitCode.failure;
  } catch (error, stackTrace) {
    logger.error('this is a defect in lahg: $error');
    if (logger.isVerbose) {
      logger.error('$stackTrace');
    } else {
      logger.error('run it again with --verbose for details');
    }
    return ExitCode.failure;
  }
}

class _LahgRunner extends CommandRunner<int> {
  _LahgRunner(this._context)
    : super('lahg', 'Create, develop, build and run lahg applications.') {
    argParser
      ..addFlag('version', negatable: false, help: 'Print the version.')
      ..addFlag(
        'verbose',
        abbr: 'v',
        negatable: false,
        help: 'Say more about what happens.',
      )
      ..addFlag(
        'quiet',
        abbr: 'q',
        negatable: false,
        help: 'Only report warnings and errors.',
      );
    for (final command in [
      CreateCommand(_context),
      DevCommand(_context),
      BuildCommand(_context),
      StartCommand(_context),
      TestCommand(_context),
      AnalyzeCommand(_context),
      FormatCommand(_context),
      MigrateCommand(_context),
      DoctorCommand(_context),
      SdkCommand(_context),
      LanguageServerCommand(_context),
    ]) {
      // `lahg dev --verbose` reads as naturally as `lahg --verbose dev`.
      if (command.argParser.options.isNotEmpty) {
        command.argParser.addFlag(
          'verbose',
          abbr: 'v',
          negatable: false,
          help: 'Say more about what happens.',
        );
      }
      addCommand(command);
    }
  }

  final CliContext _context;

  @override
  void printUsage() => _context.logger.write(usage);

  @override
  Future<int?> runCommand(ArgResults topLevelResults) async {
    final logger = _context.logger;
    if (topLevelResults.flag('version')) {
      final dart = await dartVersion(directory: _context.directory);
      logger.write(
        'lahg $lahgCliVersion '
        '(${dart == null ? 'no Dart SDK on the PATH' : 'Dart $dart'})',
      );
      return ExitCode.success;
    }
    final command = topLevelResults.command;
    final verbose =
        topLevelResults.flag('verbose') ||
        command != null &&
            command.options.contains('verbose') &&
            command.flag('verbose');
    if (verbose && topLevelResults.flag('quiet')) {
      usageException('--verbose and --quiet exclude each other');
    }
    if (verbose) logger.level = LogLevel.debug;
    if (topLevelResults.flag('quiet')) logger.level = LogLevel.warn;
    return super.runCommand(topLevelResults);
  }
}
