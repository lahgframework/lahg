library;

import '../exit_codes.dart';
import '../project/migration.dart';
import 'command.dart';

class MigrateCommand extends LahgCommand {
  MigrateCommand(super.context) {
    argParser.addFlag(
      'check',
      negatable: false,
      help: 'Change nothing; fail when there is something to change.',
    );
  }

  @override
  String get name => 'migrate';

  @override
  String get description =>
      'Turn .jsx files and .html pages into .lah files, as LAHG 2.0 needs them.';

  @override
  Future<int> run() async {
    expectNoArguments();
    final project = context.project();
    final migration = Migration.of(project);
    final check = argResults!.flag('check');
    if (!check) migration.apply();

    for (final MapEntry(key: from, value: to) in migration.moves.entries) {
      logger.info('${project.display(from)} -> ${project.display(to)}');
    }
    for (final file in migration.edited) {
      logger.info('${project.display(file)}: names of files');
    }
    for (final (place, what) in migration.remaining) {
      logger.warn('$place: $what');
    }
    final changes = migration.moves.length + migration.edited.length;
    logger.info(
      migration.isEmpty
          ? 'nothing to do for LAHG 2.0'
          : '$changes files ${check ? 'to change' : 'changed'}, '
                '${migration.remaining.length} places to look at',
    );
    return migration.remaining.isNotEmpty || check && changes > 0
        ? ExitCode.failure
        : ExitCode.success;
  }
}
