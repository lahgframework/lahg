/// The manifest of an SDK, and whether versions fit together.
library;

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:lahg_cli/lahg_cli.dart';
import 'package:lahg_cli/src/project/compatibility.dart';
import 'package:lahg_cli/src/project/framework_source.dart';
import 'package:lahg_cli/src/sdk/sdk.dart';
import 'package:lahg_cli/src/sdk/sdk_manifest.dart';
import 'package:test/test.dart';

import 'support.dart';

void main() {
  late Directory folder;
  setUp(() => folder = temporaryFolder());

  Matcher fails(int code, String text) => throwsA(
    isA<CliException>()
        .having((e) => e.exitCode, 'exitCode', code)
        .having((e) => e.message, 'message', contains(text)),
  );

  Sdk sdk() {
    writeFiles(folder, {
      'bin/lahg': 'program',
      'packages/lahg_core/pubspec.yaml': 'name: lahg_core\n',
      'packages/lahg_server/pubspec.yaml':
          'name: lahg_server\n'
          'dependencies:\n  crypto: any\n  lahg_core:\n    path: ../lahg_core\n'
          'dev_dependencies:\n  lahg_ui: any\n',
      'packages/lahg_ui/pubspec.yaml': 'name: lahg_ui\n',
    });
    final manifest = SdkManifest(
      version: '1.2.3',
      platform: SdkManifest.currentPlatform,
      dart: '^3.14.0',
      packages: const {
        'lahg_core': '1.2.3',
        'lahg_server': '1.2.3',
        'lahg_ui': '1.2.3',
      },
      files: {
        for (final file in folder.listSync(recursive: true).whereType<File>())
          file.path.substring(folder.path.length + 1).replaceAll(r'\', '/'):
              '${sha256.convert(file.readAsBytesSync())}',
      },
    );
    File('${folder.path}/sdk.json').writeAsStringSync(jsonEncode(manifest));
    return Sdk.detect(executable: '${folder.path}/bin/lahg')!;
  }

  test('is found from its program and reports damage', () {
    expect(Sdk.detect(executable: '${folder.path}/bin/lahg'), isNull);
    final found = sdk();
    expect(found.root, folder.path);
    expect(found.manifest.version, '1.2.3');
    expect(found.manifest.damage(folder.path), isEmpty);

    writeFiles(folder, {
      'bin/lahg': 'another',
      'packages/lahg_ui/lib/x.lah': '',
    });
    File('${folder.path}/packages/lahg_core/pubspec.yaml').deleteSync();
    expect(found.manifest.damage(folder.path), [
      'changed: bin/lahg',
      'missing: packages/lahg_core/pubspec.yaml',
      'not part of it: packages/lahg_ui/lib/x.lah',
    ]);
  });

  test('is found through a link', () {
    sdk();
    final link = Link('${folder.path}/elsewhere')
      ..createSync('${folder.path}/bin/lahg');
    expect(Sdk.detect(executable: link.path)!.root, folder.path);
  }, skip: Platform.isWindows ? 'links need a privilege on Windows' : false);

  test('a damaged manifest is an error, not another kind of installation', () {
    sdk();
    for (final (text, reason) in [
      ('{', 'is not valid JSON'),
      ('[]', 'is incomplete'),
      ('{"format": 1}', 'is incomplete'),
      ('{"format": 2}', 'has format 2'),
    ]) {
      File('${folder.path}/sdk.json').writeAsStringSync(text);
      expect(
        () => Sdk.detect(executable: '${folder.path}/bin/lahg'),
        fails(ExitCode.environment, reason),
      );
    }
  });

  test('gives a project the release in git, and the folder on the side', () {
    final source = FrameworkSource.sdk(sdk());
    expect(
      source.dependency('lahg_server', '/anywhere'),
      '  lahg_server:\n    git:\n'
      '      url: ${FrameworkSource.repository}\n'
      '      ref: v1.2.3\n      path: packages/lahg_server\n',
    );
    final overrides = source.filesFor(['lahg_server', 'crypto']);
    final packages = '${folder.path}/packages'.replaceAll(r'\', '/');
    expect(overrides.keys, ['pubspec_overrides.yaml']);
    // What the server needs comes along; what only its tests need does not.
    expect(
      overrides.values.single,
      endsWith(
        'dependency_overrides:\n'
        "  lahg_core:\n    path: '$packages/lahg_core'\n"
        "  lahg_server:\n    path: '$packages/lahg_server'\n",
      ),
    );
    expect(FrameworkSource.path(packages).filesFor(['lahg_server']), isEmpty);
  });

  test('versions that do and do not fit', () {
    Compatibility of(Map<String, String> versions) =>
        Compatibility(versions, tool: '1.2.0');

    final same = of({'lahg_server': '1.2.0', 'lahg_cli': '1.2.0'});
    expect((same.problem, same.remark), (null, null));

    final mixed = of({'lahg_server': '1.2.0', 'lahg_auth': '1.3.0'});
    expect(mixed.problem, endsWith('1.2.0 (lahg_server), 1.3.0 (lahg_auth)'));
    expect(mixed.hint, contains('pubspec.yaml'));

    final other = of({'lahg_server': '1.1.0', 'lahg_cli': '1.1.0'});
    expect(other.problem, contains('lahg 1.1.0'));
    expect(other.hint, contains('dart run lahg_cli:lahg'));
    expect(of({'lahg_cli': '2.2.0'}).problem, isNotNull);

    final patch = of({'lahg_server': '1.2.1', 'lahg_cli': '1.2.0'});
    expect(patch.problem, isNull);
    expect(patch.remark, contains('not of one release'));
    expect(of({'lahg_cli': '1.2.4'}).remark, contains('1.2.4'));
    // Not installed is for others to report.
    expect(of({}).problem, isNull);
  });

  test('the version in pubspec.yaml, which everybody else gets', () {
    Compatibility named(String release, {bool isOverridden = true}) =>
        Compatibility(
          {'lahg_server': '1.2.0', 'lahg_cli': '1.2.0'},
          tool: '1.2.0',
          releases: {'lahg_server': release, 'lahg_ui': '0.1.0'},
          isOverridden: isOverridden,
        );

    expect((named('1.2.0').problem, named('1.2.0').remark), (null, null));
    const said = 'pubspec.yaml names lahg 1.1.3 (lahg_server), and 1.2.0';
    expect(named('1.1.3').problem, startsWith(said));
    expect(named('1.1.3').remark, isNull);
    expect(named('1.1.3').hint, contains('"ref: v1.2.0"'));
    expect(named('1.3.0', isOverridden: false).hint, 'run "dart pub get"');
    expect(named('1.2.1').problem, isNull);
    expect(named('1.2.1').remark, contains('names lahg 1.2.1'));
  });

  test('a build stops before it compiles something that cannot work', () async {
    final version = lahgCliVersion.split('.');
    final next = '${version[0]}.${int.parse(version[1]) + 1}.0';
    writeFiles(folder, {
      'app/pubspec.yaml': 'name: app\ndependencies:\n  lahg_server: any\n',
      'app/bin/server.dart': 'void main() {}',
      'server/pubspec.yaml': 'name: lahg_server\nversion: $next\n',
      'cli/pubspec.yaml': 'name: lahg_cli\nversion: $lahgCliVersion\n',
      'app/.dart_tool/package_config.json': jsonEncode({
        'configVersion': 2,
        'packages': [
          for (final name in ['server', 'cli'])
            {
              'name': 'lahg_$name',
              'rootUri': '../../$name',
              'packageUri': 'lib/',
            },
        ],
      }),
    });
    final app = Directory('${folder.path}/app');
    Future<void> stops(String why) async {
      for (final command in ['build', 'dev', 'doctor']) {
        final (code, text) = await lahg(app, [command]);
        expect(code, ExitCode.environment, reason: '$command: $text');
        expect(text, contains(why), reason: command);
      }
    }

    await stops('$next (lahg_server)');

    // What an SDK installs fits, but the project asks for something else.
    writeFiles(folder, {
      'server/pubspec.yaml': 'name: lahg_server\nversion: $lahgCliVersion\n',
      'app/pubspec.yaml':
          'name: app\ndependencies:\n  lahg_server:\n    git:\n'
          '      url: ${FrameworkSource.repository}\n      ref: v0.9.0\n'
          '      path: packages/lahg_server\n',
    });
    await stops('pubspec.yaml names lahg 0.9.0 (lahg_server)');
  });

  test('"lahg sdk" without an SDK says so', () async {
    final (code, text) = await lahg(folder, ['sdk', 'info']);
    expect(code, 0);
    expect(text, contains('packages'));
    for (final command in ['verify', 'use']) {
      final (code, text) = await lahg(folder, ['sdk', command]);
      expect(code, ExitCode.environment);
      expect(text, contains('was not installed as an SDK'));
    }
    expect((await lahg(folder, ['sdk', 'nonsense'])).$1, ExitCode.usage);
  });
}
