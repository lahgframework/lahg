/// What every command promises, and those that need no installed project.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_cli/src/commands/create_command.dart';
import 'package:lahg_cli/src/process/dart.dart';
import 'package:lahg_cli/src/project/framework_source.dart';
import 'package:test/test.dart';

import 'support.dart';

const _pubspec = 'name: app\ndependencies:\n  lahg_server: any\n';

void main() {
  late Directory folder;
  setUp(() => folder = temporaryFolder());

  test('exit codes are what the documentation says', () {
    expect(
      [
        ExitCode.success,
        ExitCode.failure,
        ExitCode.usage,
        ExitCode.configuration,
        ExitCode.compilation,
        ExitCode.environment,
      ],
      [0, 1, 2, 3, 4, 5],
    );
  });

  test('--help, --version and no arguments', () async {
    for (final arguments in [
      <String>[],
      ['--help'],
    ]) {
      final (code, output) = await lahg(folder, arguments);
      expect(code, 0);
      for (final command in [
        'create', 'dev', 'build', 'start', 'test', 'doctor', //
      ]) {
        expect(output, contains(RegExp('^  $command ', multiLine: true)));
        final (code, help) = await lahg(folder, [command, '--help']);
        expect(code, 0);
        expect(help, contains('lahg $command'));
      }
    }
    final (code, output) = await lahg(folder, ['--version']);
    expect(code, 0);
    expect(output, startsWith('lahg $lahgCliVersion '));
    final version = RegExp(
      r'^version: (\S+)',
      multiLine: true,
    ).firstMatch(File('pubspec.yaml').readAsStringSync())!.group(1);
    expect(version, lahgCliVersion);
  });

  test('arguments that make no sense end with 2', () async {
    for (final arguments in [
      ['nonsense'],
      ['--nonsense'],
      ['dev', '--port', 'many'],
      ['dev', '--port', '70000'],
      ['dev', 'extra'],
      ['start', '--host', ''],
      ['build', '--fast'],
      ['doctor', 'extra'],
      ['create'],
      ['create', 'a', 'b'],
      ['create', 'app', '--template', 'none'],
      ['--quiet', '--verbose', 'doctor'],
    ]) {
      final (code, output) = await lahg(folder, arguments);
      expect(code, ExitCode.usage, reason: '$arguments\n$output');
      expect(output, contains('Usage:'), reason: '$arguments');
    }
  });

  test('outside of a project, commands for one end with 3', () async {
    for (final command in ['dev', 'build', 'start', 'test', 'analyze']) {
      final (code, output) = await lahg(folder, [command]);
      expect(code, ExitCode.configuration, reason: command);
      expect(output, contains('lahg create'));
    }
  });

  test('an invalid pubspec ends with 3 and says what is wrong', () async {
    for (final (pubspec, reason) in [
      ('name: [', 'not valid YAML'),
      ('dependencies: {}', 'has no name'),
      ('name: other', 'does not depend on lahg_server'),
      ('${_pubspec}lahg:\n  prot: 1\n', 'unknown setting "prot"'),
      ('${_pubspec}lahg:\n  port: x\n', 'port must be a number'),
    ]) {
      writeFiles(folder, {'pubspec.yaml': pubspec});
      for (final command in ['dev', 'build', 'doctor']) {
        final (code, output) = await lahg(folder, [command]);
        expect(code, ExitCode.configuration, reason: '$command: $output');
        expect(output, contains(reason));
      }
    }
  });

  test('a project is found from its folders, and checked', () async {
    writeFiles(folder, {'pubspec.yaml': _pubspec, 'lib/x.txt': ''});
    final inside = Directory('${folder.path}/lib');
    var (code, output) = await lahg(inside, ['build']);
    expect(code, ExitCode.configuration);
    expect(output, contains('bin/server.dart does not exist'));

    writeFiles(folder, {'bin/server.dart': 'void main() {}'});
    (code, output) = await lahg(inside, ['build']);
    expect(code, ExitCode.environment);
    expect(output, contains('dart pub get'));

    (code, output) = await lahg(inside, ['start']);
    expect(code, ExitCode.failure);
    expect(output, contains('run "lahg build" first'));
  });

  test('--out-dir may not hold or be inside the source', () async {
    writeFiles(folder, {
      'pubspec.yaml': _pubspec,
      'bin/server.dart': 'void main() {}',
    });
    for (final output in ['..', '.', 'lib', 'views/x', 'C:/x', '/x']) {
      final (code, text) = await lahg(folder, ['build', '--out-dir', output]);
      expect(code, ExitCode.usage, reason: '$output: $text');
    }
  });

  test('--quiet leaves warnings and errors, --verbose adds', () async {
    writeFiles(folder, {
      'pubspec.yaml': _pubspec,
      'views/index.lah': 'function A() { return <p>a</p>; }\nexport default A;',
    });
    expect((await lahg(folder, ['analyze'])).$2, contains('no problems'));
    expect((await lahg(folder, ['--quiet', 'analyze'])).$2, isEmpty);
    writeFiles(folder, {'views/index.lah': 'function A() { return <p>; }'});
    expect(
      (await lahg(folder, ['--quiet', 'analyze'])).$2,
      contains('views/index.lah:1'),
    );
  });

  group('analyze and format', () {
    test('report problems with their place and end with 4', () async {
      writeFiles(folder, {
        'pubspec.yaml': _pubspec,
        'views/index.lah':
            "import A from '../components/none.lah';\n"
            'function B() { return <A />; }\nexport default B;\n',
        'views/other.lah':
            'function C() {\n  return <p>;\n}\nexport default C;\n',
      });
      final (code, output) = await lahg(folder, ['analyze', '--json']);
      expect(code, ExitCode.compilation);
      final problems = (jsonDecode(output) as List).cast<Map>();
      expect(problems.map((p) => p['file']), [
        'views/index.lah',
        'views/other.lah',
      ]);
      expect(problems.first['line'], 1);
      expect(problems.first['kind'], 'module');

      final (formatted, _) = await lahg(folder, ['format']);
      expect(formatted, ExitCode.compilation);
    });

    test(
      'fail for a component or a page that is no .lah file and for scripts',
      () async {
        writeFiles(folder, {
          'pubspec.yaml': _pubspec,
          'views/index.lah': 'export default () => <p>a</p>;\n',
          'views/old.jsx': 'export default () => <p>a</p>;\n',
          'public/app.js': 'go();',
          'public/site.css': 'p {}',
        });
        final (code, output) = await lahg(folder, ['analyze', '--json']);
        expect(code, ExitCode.compilation);
        final problems = (jsonDecode(output) as List).cast<Map>();
        expect(problems.map((p) => p['file']), [
          'public/app.js',
          'views/old.jsx',
        ]);
        expect(problems.map((p) => p['code']), everyElement('LAHG2004'));
      },
    );

    test('what is no code of the application is left alone', () async {
      writeFiles(folder, {
        'pubspec.yaml': _pubspec,
        'views/index.lah':
            'export default ({ k }) => (\n  <main>\n'
            '    <script type="application/ld+json">{\'{}\'}</script>\n'
            '  </main>\n);\n',
        // Output of tools, notes, and what has no address.
        'doc/api/index.html': '<script>go()</script>',
        'doc/api/search.js': 'go();',
        'tool/build.js': 'go();',
        'views/_old.html': '<p>a</p>',
        'public/site.css': 'p {}',
        'public/data.json': '{}',
      });
      final (code, output) = await lahg(folder, ['analyze', '--strict']);
      expect(code, ExitCode.success, reason: output);
      expect(output, contains('no problems in 1 files'));
    });

    test('a script of another site fails only with --strict', () async {
      writeFiles(folder, {
        'pubspec.yaml': _pubspec,
        'views/index.lah':
            'export default ({ k }) => '
            '<script src={`https://maps.example/js?key=\${k}`} />;\n',
      });
      final (code, output) = await lahg(folder, ['analyze']);
      expect(code, ExitCode.success, reason: output);
      expect(output, contains('0 errors, 1 warnings'));
      expect(
        (await lahg(folder, ['analyze', '--strict'])).$1,
        ExitCode.compilation,
      );
    });

    test('every ending counts, however it is written', () async {
      final files = {
        'views/A.HTML': '<p>a</p>',
        'components/B.JSX': 'export default () => <p>a</p>;\n',
        'public/c.mjs': 'go();',
        'public/d/e.cjs': 'go();',
        'public/f.html': '<p>a</p>',
      };
      writeFiles(folder, {
        'pubspec.yaml': _pubspec,
        'views/index.lah': 'export default () => <p>a</p>;\n',
        ...files,
      });
      final (code, output) = await lahg(folder, ['analyze', '--json']);
      expect(code, ExitCode.compilation);
      expect(
        (jsonDecode(output) as List).map((p) => (p as Map)['file']),
        unorderedEquals(files.keys),
      );
      // It formats modules only.
      expect((await lahg(folder, ['format'])).$1, ExitCode.success);
      for (final MapEntry(:key, :value) in files.entries) {
        expect(File('${folder.path}/$key').readAsStringSync(), value);
      }
    });

    test('format changes what --check complains about', () async {
      writeFiles(folder, {
        'pubspec.yaml': _pubspec,
        'views/index.lah':
            'function A() {\nreturn (\n<p>a</p>\n);\n}\nexport default A;\n',
      });
      expect((await lahg(folder, ['format', '--check'])).$1, 1);
      expect((await lahg(folder, ['format'])).$1, 0);
      expect(
        File('${folder.path}/views/index.lah').readAsStringSync(),
        'function A() {\n  return (\n    <p>a</p>\n  );\n}\nexport default A;\n',
      );
      expect((await lahg(folder, ['format', '--check'])).$1, 0);
      expect((await lahg(folder, ['format', 'nowhere'])).$1, ExitCode.usage);
    });
  });

  group('test', () {
    test('needs tests, and package:test', () async {
      writeFiles(folder, {'pubspec.yaml': _pubspec});
      var (code, output) = await lahg(folder, ['test']);
      expect(code, ExitCode.failure);
      expect(output, contains('no test folder'));
      writeFiles(folder, {'test/a_test.dart': ''});
      (code, output) = await lahg(folder, ['test']);
      expect(code, ExitCode.environment);
      expect(output, contains('dart pub add dev:test'));
    });
  });

  group('doctor', () {
    test('works outside of a project', () async {
      final (code, output) = await lahg(folder, ['doctor']);
      expect(code, 0, reason: output);
      expect(output, contains('[PASS] Dart SDK 3.'));
      expect(output, contains('not in a project'));
      expect(folder.listSync(), isEmpty);
    });

    test('says when pubspec.yaml changed, not when a clock did', () async {
      writeFiles(folder, {
        'pubspec.yaml': _pubspec,
        '.dart_tool/package_config.json': '{"configVersion":2,"packages":[]}',
      });
      final installed = DateTime(2026, 1, 1, 12);
      File('${folder.path}/.dart_tool/package_config.json')
          .setLastModifiedSync(installed);
      for (final (seconds, changed) in [(-9, false), (2, false), (9, true)]) {
        File('${folder.path}/pubspec.yaml')
            .setLastModifiedSync(installed.add(Duration(seconds: seconds)));
        final (_, output) = await lahg(folder, ['doctor']);
        expect(
          output.contains('pubspec.yaml changed after'),
          changed,
          reason: '$seconds s: $output',
        );
      }
    });

    test('says what to do about missing dependencies', () async {
      writeFiles(folder, {'pubspec.yaml': _pubspec});
      final (code, output) = await lahg(folder, ['doctor']);
      expect(code, ExitCode.environment);
      expect(output, contains('[FAIL] the dependencies are not installed'));
      expect(output, contains('Run "dart pub get".'));
      expect(folder.listSync(), hasLength(1));
    });
  });

  group('create', () {
    test('writes a project, and only where nothing is', () async {
      final (code, output) = await lahg(folder, ['create', 'app', '--no-pub']);
      expect(code, 0, reason: output);
      expect(output, contains('cd app\n  dart pub get\n  lahg dev'));
      final project = Directory('${folder.path}/app');
      expect(
        [
          for (final file in Directory('${project.path}/views').listSync())
            file.uri.pathSegments.last,
        ],
        ['home.lah'],
      );

      final views = File('${project.path}/views/home.lah')
        ..writeAsStringSync('mine');
      final (again, reason) = await lahg(folder, [
        'create', 'app', '--no-pub', //
      ]);
      expect(again, ExitCode.failure);
      expect(reason, contains('already exists and is not empty'));
      expect(views.readAsStringSync(), 'mine');

      Directory('${folder.path}/empty').createSync();
      expect((await lahg(folder, ['create', 'empty', '--no-pub'])).$1, 0);
      File('${folder.path}/file').writeAsStringSync('mine');
      expect((await lahg(folder, ['create', 'file', '--no-pub'])).$1, 1);
    });

    test('the page at / has the name that --entry gives', () async {
      for (final (i, (template, name, file)) in [
        ('minimal', 'dashboard', 'dashboard'),
        ('ssr', 'sign-in.lah', 'sign-in'),
        ('fullstack', 'Task_List2', 'Task_List2'),
        ('minimal', 'index', 'index'),
      ].indexed) {
        final (code, output) = await lahg(folder, [
          'create', 'app$i', '--no-pub', '-t', template, '--entry', name, //
        ]);
        expect(code, 0, reason: output);
        String read(String path) =>
            File('${folder.path}/app$i/$path').readAsStringSync();
        expect(read('views/$file.lah'), contains('export default Home;'));
        expect(read('lib/app.dart'), contains("entry = '$file.lah';"));
        expect(
          File('${folder.path}/app$i/views/home.lah').existsSync(),
          isFalse,
        );
      }
    });

    test('refuses an --entry that cannot be a page', () async {
      for (final (template, name, reason) in [
        ('minimal', '', 'cannot name a page'),
        ('minimal', '_home', 'cannot name a page'),
        ('minimal', '../home', 'cannot name a page'),
        ('minimal', 'shop/home', 'cannot name a page'),
        ('minimal', '404', 'cannot name a page'),
        ('minimal', 'home.html', 'cannot name a page'),
        ('minimal', 'my page', 'cannot name a page'),
        ('ssr', 'Post', 'has another page called "Post"'),
        ('api', 'home', 'has no pages'),
      ]) {
        final (code, output) = await lahg(folder, [
          'create', 'app', '--no-pub', '-t', template, '--entry', name, //
        ]);
        expect(code, ExitCode.usage, reason: name);
        expect(output, contains(reason), reason: name);
      }
      expect(folder.listSync(), isEmpty);
    });

    test('refuses names that are not package names', () async {
      for (final (name, reason) in [
        ('My-App', '(like "my_app")'),
        ('1st', '(like "st")'),
        ('ä', 'not a valid project name'),
        ('class', 'a word of the Dart language'),
        ('test', 'the name of a package'),
        ('lahg_server', 'the name of a package'),
      ]) {
        expect(CreateCommand.nameProblem(name), contains(reason));
        final (code, _) = await lahg(folder, ['create', name, '--no-pub']);
        expect(code, ExitCode.usage, reason: name);
      }
      expect(CreateCommand.nameProblem('my_app2'), isNull);
      expect(folder.listSync(), isEmpty);
    });

    test('takes the packages from where the tool came from', () {
      const commit = '0123456789abcdef0123456789abcdef01234567';
      final git = FrameworkSource.of(
        '${folder.path}/git/lahg-$commit/packages/lahg_cli',
      );
      expect(git.commit, commit);
      expect(
        git.dependency('lahg_server', folder.path),
        '  lahg_server:\n    git:\n'
        '      url: ${FrameworkSource.repository}\n'
        '      ref: $commit\n      path: packages/lahg_server\n',
      );

      final lock = FrameworkSource.ofLock(
        'packages:\n  lahg_cli:\n    source: git\n    description:\n'
        '      url: "https://me:secret@example.com/lahg.git"\n'
        '      path: packages/lahg_cli\n      ref: main\n'
        '      resolved-ref: "$commit"\n',
      )!;
      expect(lock.commit, commit);
      expect(lock.url, 'https://example.com/lahg.git');

      writeFiles(folder, {
        'lahg/packages/lahg_cli/pubspec.yaml': '',
        'lahg/packages/lahg_server/pubspec.yaml': '',
      });
      final path = FrameworkSource.checkout('${folder.path}/lahg');
      expect(
        path.dependency('lahg_server', '${folder.path}/apps/one'),
        "  lahg_server:\n    path: '../../lahg/packages/lahg_server'\n",
      );
      expect(
        () => FrameworkSource.of(folder.path),
        throwsA(isA<CliException>().having((e) => e.exitCode, 'exitCode', 5)),
      );
      expect(
        () => FrameworkSource.checkout(folder.path),
        throwsA(isA<CliException>()),
      );
    });
  });

  test('the SDK is found on the PATH, behind the script of Flutter too', () {
    writeFiles(folder, {
      'flutter/bin/dart.bat': '',
      'flutter/bin/cache/dart-sdk/bin/dart.exe': '',
      'dart/bin/dart': '',
      'dart/bin/dart.exe': '',
    });
    final base = folder.path;
    expect(
      findDart('$base/none;;$base/flutter/bin;$base/dart/bin', windows: true),
      contains('dart-sdk'),
    );
    expect(findDart('$base/none', windows: true), isNull);
    if (!Platform.isWindows) {
      expect(findDart('$base/none:$base/dart/bin'), '$base/dart/bin/dart');
    }
  });
}
