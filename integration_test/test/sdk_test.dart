/// The SDK as somebody gets it: unpacked, and used through its program alone.
///
/// With `LAHG_TEST_SDK=<archive>` it tests that archive, else one built here.
@Timeout(Duration(minutes: 6))
library;

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'command.dart' show addressIn, deleteFolder;

late String _lahg;
late Directory _folder;

/// The tool as a program of its own, like in a terminal.
class _Program {
  _Program._(this._process) {
    for (final stream in [_process.stdout, _process.stderr]) {
      _ends.add(
        stream.transform(utf8.decoder).transform(const LineSplitter()).forEach((
          line,
        ) {
          output.add(line);
          _written.add(null);
        }),
      );
    }
  }

  static Future<_Program> start(
    String directory,
    List<String> arguments, {
    Map<String, String> environment = const {},
  }) async {
    final program = _Program._(
      await Process.start(
        _lahg,
        arguments,
        workingDirectory: directory,
        environment: {
          for (final MapEntry(:key, :value) in Platform.environment.entries)
            if (!key.startsWith('LAHG_') && key.toUpperCase() != 'PATH')
              key: value,
          // The Dart that runs this test is the one it finds.
          'PATH':
              '${File(Platform.resolvedExecutable).parent.path}'
              '${Platform.isWindows ? ';' : ':'}'
              '${Platform.environment['PATH'] ?? ''}',
          ...environment,
        },
        includeParentEnvironment: false,
      ),
    );
    addTearDown(program.stop);
    return program;
  }

  /// Runs a command that ends by itself.
  static Future<(int, String)> run(
    String directory,
    List<String> arguments, {
    Map<String, String> environment = const {},
  }) async {
    final program = await start(directory, arguments, environment: environment);
    final code = await program._process.exitCode;
    await Future.wait(program._ends);
    return (code, program.output.join('\n'));
  }

  final Process _process;
  final List<String> output = [];
  final List<Future<void>> _ends = [];
  final StreamController<void> _written = StreamController.broadcast();

  Future<String> says(String text) async {
    final deadline = DateTime.now().add(const Duration(seconds: 90));
    while (true) {
      final line = output.where((line) => line.contains(text)).firstOrNull;
      if (line != null) return line;
      final left = deadline.difference(DateTime.now());
      if (left.isNegative) fail('never said "$text":\n${output.join('\n')}');
      await _written.stream.first.timeout(left, onTimeout: () {});
    }
  }

  /// Ends it, and with it what it started: that reads from a pipe which
  /// closes.
  Future<void> stop() async {
    _process.kill();
    await _process.exitCode;
    await Future.wait(_ends);
  }
}

Future<void> _unreachable(String url) async {
  for (var i = 0; i < 100; i++) {
    try {
      await _request('GET', url);
    } on SocketException {
      return;
    } on HttpException {
      return; // another program has the port by now
    }
    await Future<void>.delayed(const Duration(milliseconds: 100));
  }
  fail('$url is still served');
}

Future<(int, String)> _request(
  String method,
  String url, {
  Object? json,
}) async {
  final client = HttpClient();
  try {
    final request = await client.openUrl(method, Uri.parse(url));
    request.headers.set(HttpHeaders.acceptHeader, 'text/html, */*');
    if (json != null) {
      request.headers
        ..contentType = ContentType.json
        ..set('Origin', Uri.parse(url).origin);
      request.write(jsonEncode(json));
    }
    final response = await request.close();
    return (response.statusCode, await utf8.decodeStream(response));
  } finally {
    client.close();
  }
}

void main() {
  final chromePath = findBrowser();

  setUpAll(() async {
    _folder = Directory(
      Directory.systemTemp
          .createTempSync('lahg sdk ') // the space is on purpose
          .resolveSymbolicLinksSync(),
    );
    var archive = Platform.environment['LAHG_TEST_SDK'];
    if (archive == null) {
      final built = await Process.run(Platform.resolvedExecutable, [
        'run',
        'tool/build_sdk.dart',
        '--out',
        _folder.path,
      ], workingDirectory: '../packages/lahg_cli');
      expect(built.exitCode, 0, reason: '${built.stdout}${built.stderr}');
      archive = (built.stdout as String).trim().split('\n').last.trim();
    }
    File(archive).copySync('${_folder.path}/sdk.tar.gz');
    final unpacked = await Process.run('tar', [
      '-xzf',
      'sdk.tar.gz',
    ], workingDirectory: _folder.path);
    expect(unpacked.exitCode, 0, reason: '${unpacked.stderr}');
    final sdk = _folder.listSync().whereType<Directory>().single;
    _lahg = '${sdk.path}/bin/lahg${Platform.isWindows ? '.exe' : ''}';
  });
  tearDownAll(() => deleteFolder(_folder));

  test('knows and checks itself', () async {
    final sdk = File(_lahg).parent.parent;
    final (code, text) = await _Program.run(_folder.path, ['sdk', 'verify']);
    expect(code, 0, reason: text);
    expect(text, contains('are as they were packed'));
    expect(
      (await _Program.run(_folder.path, ['sdk', 'info'])).$2,
      contains(sdk.path),
    );
    expect(
      File('${sdk.path}/LICENSE').readAsStringSync(),
      startsWith('MIT License'),
    );
    final licenses = File('${sdk.path}/THIRD_PARTY_LICENSES')
        .readAsStringSync();
    for (final name in ['Dart', 'crypto', 'sqlite3', 'yaml']) {
      expect(licenses, contains('=\n$name\n='));
    }
    // Nothing of the computer it was built on.
    final checkout = Directory.current.parent;
    final traces = [
      checkout.path.toLowerCase(),
      checkout.uri.path.toLowerCase(), // as in a `file:` address
    ];
    for (final file in sdk.listSync(recursive: true).whereType<File>()) {
      final content = latin1.decode(file.readAsBytesSync()).toLowerCase();
      for (final trace in traces) {
        expect(
          content.contains(trace),
          isFalse,
          reason: '${file.path}: $trace',
        );
      }
    }

    final page = File('${sdk.path}/packages/lahg_ui/pubspec.yaml');
    final more = File('${sdk.path}/packages/lahg_ui/lib/more.lah');
    final before = page.readAsBytesSync();
    addTearDown(() {
      page.writeAsBytesSync(before);
      if (more.existsSync()) more.deleteSync();
    });
    page.writeAsStringSync('name: other');
    more.writeAsStringSync('');
    final (damaged, report) = await _Program.run(_folder.path, [
      'sdk',
      'verify',
    ]);
    expect(damaged, 1);
    expect(report, contains('changed: packages/lahg_ui/pubspec.yaml'));
    expect(report, contains('not part of it: packages/lahg_ui/lib/more.lah'));
  });

  test('creates, develops, builds and runs an application', () async {
    final (created, creating) = await _Program.run(_folder.path, [
      'create',
      'shop',
      '--template',
      'fullstack',
    ]);
    expect(created, 0, reason: creating);
    final project = '${_folder.path}/shop';
    final sdk = File(_lahg).parent.parent.path;
    final packages = File('$project/.dart_tool/package_config.json');
    String source() =>
        (jsonDecode(packages.readAsStringSync())['packages'] as List)
            .cast<Map<String, Object?>>()
            .where((package) => package['name'] == 'lahg_server')
            .map((package) => Uri.parse('${package['rootUri']}').toFilePath())
            .single;
    expect(
      File('${source()}/pubspec.yaml').resolveSymbolicLinksSync(),
      startsWith(Directory(sdk).resolveSymbolicLinksSync()),
    );

    // What gets committed names no folder of this computer, and somebody
    // who gets it needs one command.
    final pubspec = File('$project/pubspec.yaml').readAsStringSync();
    expect(pubspec, isNot(contains('lahg sdk ')));
    expect(pubspec, contains(RegExp(r'ref: v\d+\.\d+\.\d+')));
    expect(
      File('$project/.gitignore').readAsStringSync(),
      contains('pubspec_overrides.yaml'),
    );
    File('$project/pubspec_overrides.yaml').deleteSync();
    packages.parent.deleteSync(recursive: true);
    final (used, using) = await _Program.run(project, ['sdk', 'use']);
    expect(used, 0, reason: using);
    // Something else may be using the port of the project here.
    final (healthy, doctor) = await _Program.run(
      project,
      ['doctor'],
      environment: {'LAHG_PORT': '0'},
    );
    expect(healthy, 0, reason: doctor);
    expect(doctor, contains('Everything is in order'));

    Future<void> addTask(String url, String title, int count) async {
      final chrome = await Browser.launch(chromePath!);
      addTearDown(chrome.close);
      await chrome.open('$url/');
      await chrome.type('#title', title);
      await chrome.click('#add');
      await chrome.until(
        "document.querySelectorAll('#tasks li').length === $count",
      );
      expect(chrome.errors, isEmpty);
    }

    final dev = await _Program.start(project, ['dev', '--port', '0']);
    final developed = addressIn(await dev.says('serving shop at'));
    expect((await _request('GET', '$developed/')).$1, 200);
    await addTask(developed, 'Made in development', 1);
    await dev.stop();
    await _unreachable(developed);

    final (built, building) = await _Program.run(project, [
      'build',
      '--strict',
    ]);
    expect(built, 0, reason: building);

    final start = await _Program.start(project, ['start', '--port', '0']);
    final url = addressIn(await start.says('http://'));
    final (status, page) = await _request('GET', '$url/');
    expect(status, 200);
    expect(page, contains('Made in development'));
    expect((await _request('GET', '$url/lib/app.dart')).$1, 404);
    await addTask(url, 'Made in production', 2);
    final (answered, answer) = await _request(
      'POST',
      '$url/_lahg/rpc/tasks.add',
      json: {
        'args': {'title': 'Made by a program'},
      },
    );
    expect(answered, 200, reason: answer);
    expect((await _request('GET', '$url/')).$2, contains('by a program'));
    await start.stop();
    await _unreachable(url);
  }, skip: chromePath == null ? 'needs Chrome' : false);

  test('leaves the overrides of somebody else alone', () async {
    final (created, creating) = await _Program.run(_folder.path, [
      'create',
      'mine',
      '--no-pub',
    ]);
    expect(created, 0, reason: creating);
    final file = File('${_folder.path}/mine/pubspec_overrides.yaml')
      ..writeAsStringSync('dependency_overrides: {}\n');
    final (code, text) = await _Program.run('${_folder.path}/mine', [
      'sdk',
      'use',
    ]);
    expect(code, 3);
    expect(text, contains('lahg_server:'));
    expect(file.readAsStringSync(), 'dependency_overrides: {}\n');
  });
}
