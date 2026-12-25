library;

import 'dart:io';

import 'package:args/args.dart';

import '../exit_codes.dart';
import '../process/dart.dart';
import 'command.dart';

class TestCommand extends LahgCommand {
  TestCommand(super.context);

  /// Everything is for `dart test`, options included.
  @override
  final ArgParser argParser = ArgParser.allowAnything();

  @override
  String get name => 'test';

  @override
  String get description => 'Run the tests of the project with "dart test".';

  @override
  String get invocation => 'lahg test [arguments of "dart test"]';

  @override
  Future<int> run() async {
    final arguments = argResults!.arguments.toList();
    if (arguments.contains('--help') || arguments.contains('-h')) {
      logger
        ..write('$description\n\nUsage: $invocation\n')
        ..write(
          'Examples:\n'
          '  lahg test                      all tests\n'
          '  lahg test test/app_test.dart   one file\n'
          '  lahg test --name login         tests whose name contains "login"\n'
          '\nThe exit code is that of "dart test"; run "dart test --help" for '
          'its options.',
        );
      return ExitCode.success;
    }
    if (arguments.firstOrNull == '--') arguments.removeAt(0);
    final project = context.project();
    final hasPath = arguments.any(
      (argument) =>
          !argument.startsWith('-') &&
          FileSystemEntity.typeSync(project.path(argument)) !=
              FileSystemEntityType.notFound,
    );
    if (!hasPath && !Directory(project.path('test')).existsSync()) {
      throw const CliException(
        'this project has no test folder',
        ExitCode.failure,
        hint: 'create test/app_test.dart, or name the files to run',
      );
    }
    if (!project.dependencies.contains('test')) {
      throw const CliException(
        'this project does not depend on package:test',
        ExitCode.environment,
        hint: 'run "dart pub add dev:test"',
      );
    }
    logger.debug('dart test ${arguments.join(' ')}');
    final process = await startDart(
      ['test', ...arguments],
      directory: project.directory,
      environment: {'LAHG_ENV': context.environment['LAHG_ENV'] ?? 'test'},
    );
    await process.stdin.close();
    // Ctrl+C reaches the test runner as well, which cleans up and ends.
    final interrupts = context.interrupts.listen((_) => process.kill());
    await Future.wait([
      linesOf(process.stdout).forEach(logger.passThrough),
      linesOf(process.stderr)
          .forEach((line) => logger.passThrough(line, error: true)),
    ]);
    final code = await process.exitCode;
    await interrupts.cancel();
    return code;
  }
}
