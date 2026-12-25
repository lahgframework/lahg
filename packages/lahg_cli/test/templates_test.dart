/// Every template gives a project that works as it is.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_cli/src/project/templates.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  for (final template in projectTemplates) {
    test(template.name, () async {
      final project = await createProject(template.name);
      final dart = Platform.resolvedExecutable;
      final checks = await Future.wait([
        for (final arguments in [
          ['analyze', '--fatal-infos'],
          ['format', '--output=none', '--set-exit-if-changed', '.'],
        ])
          Process.run(dart, arguments, workingDirectory: project.path),
      ]);
      for (final check in checks) {
        expect(check.exitCode, 0, reason: '${check.stdout}${check.stderr}');
      }
      for (final arguments in [
        ['analyze', '--strict'],
        ['format', '--check'],
        ['doctor'],
        ['test'],
      ]) {
        final (code, output) = await lahg(project, arguments);
        expect(code, 0, reason: '$arguments\n$output');
        expect(output, isNot(contains('[FAIL]')));
      }
      expect(
        Directory('${project.path}/views').existsSync(),
        template.hasPages,
      );
      // Nothing left to fill in.
      for (final file in project.listSync(recursive: true).whereType<File>()) {
        if (file.path.contains('.dart_tool')) continue;
        expect(file.readAsStringSync(), isNot(contains('{{')));
      }
      if (template.name != 'minimal') return;

      // The exit code of failing tests is passed on, and so are arguments.
      writeFiles(project, {
        'test/failing_test.dart':
            "import 'package:test/test.dart';\n"
            "void main() => test('fails', () => fail('on purpose'));\n",
      });
      final (failed, output) = await lahg(project, ['test']);
      expect(failed, 1);
      expect(output, contains('on purpose'));
      final (passed, _) = await lahg(project, ['test', '--name', 'serves']);
      expect(passed, 0);
      expect((await lahg(project, ['test', 'test/app_test.dart'])).$1, 0);
      expect(
        (await lahg(project, ['test', '--name', 'none'])).$1,
        isNot(ExitCode.success),
      );
    });
  }
}
