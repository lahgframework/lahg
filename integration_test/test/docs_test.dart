/// The documentation says what is true: links lead somewhere, and code that is
/// complete works.
library;

import 'dart:convert';
import 'dart:io';

import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'command.dart';

final List<File> _documents = [
  File('../README.md'),
  for (final folder in ['../docs', '../packages', '../examples'])
    for (final entry in Directory(folder).listSync())
      if (entry is File && entry.path.endsWith('.md'))
        entry
      else if (entry is Directory)
        for (final name in ['README.md', 'CHANGELOG.md'])
          if (File('${entry.path}/$name') case final file
              when file.existsSync())
            file,
];

final Iterable<File> _guides = _documents.where(
  (file) => file.path.contains('docs'),
);

/// The code in [language] of [file], with the name of the file it is when that
/// stands above it, as in "`lib/app.dart`:".
Iterable<(String?, String)> _blocks(File file, String language) => RegExp(
  '(?:^`([\\w./-]+)`:\\n\\n)?^```$language\\n(.*?)^```',
  multiLine: true,
  dotAll: true,
).allMatches(file.readAsStringSync()).map((match) => (match[1], match[2]!));

/// Packages of others that examples show and this repository does not need.
/// What uses them is not checked here.
const Set<String> _foreign = {'redis'};

/// Writes the files with a name into [folder]: all guides together show one
/// application, `tasks_app`.
void _writeApplication(Directory folder) {
  for (final file in _guides) {
    for (final language in ['dart', 'jsx']) {
      for (final (name, code) in _blocks(file, language)) {
        if (name == null || _isForeign(code)) continue;
        final target = File('${folder.path}/$name');
        expect(target.existsSync(), isFalse, reason: '$name is there twice');
        target
          ..parent.createSync(recursive: true)
          ..writeAsStringSync(code);
      }
    }
  }
  // The packages of this one, and the application itself.
  final config = File('.dart_tool/package_config.json').absolute;
  final content = jsonDecode(config.readAsStringSync()) as Map<String, Object?>;
  final packages = (content['packages']! as List).cast<Map<String, Object?>>();
  final languageVersion = packages.first['languageVersion'];
  for (final package in packages) {
    package['rootUri'] = '${config.uri.resolve(package['rootUri']! as String)}';
  }
  packages.add({
    'name': 'tasks_app',
    'rootUri': '../',
    'packageUri': 'lib/',
    'languageVersion': languageVersion,
  });
  File('${folder.path}/.dart_tool/package_config.json')
    ..parent.createSync(recursive: true)
    ..writeAsStringSync(jsonEncode(content));
  File('${folder.path}/pubspec.yaml')
      .writeAsStringSync('name: tasks_app\nenvironment:\n  sdk: ^3.14.0\n');
}

bool _isForeign(String code) =>
    _foreign.any((package) => code.contains("import 'package:$package/"));

/// The anchor GitHub gives a heading.
String _anchor(String heading) => heading
    .toLowerCase()
    .replaceAll(RegExp(r'[^\w\- ]'), '')
    .trim()
    .replaceAll(' ', '-');

void main() {
  test('links lead somewhere', () {
    final broken = <String>[];
    for (final file in _documents) {
      final text = file.readAsStringSync().replaceAll(
        RegExp('^```.*?^```', multiLine: true, dotAll: true),
        '',
      );
      for (final match in RegExp(r'\]\(([^)\s]+)\)').allMatches(text)) {
        final link = Uri.parse(match[1]!);
        if (link.hasScheme) continue;
        final target = link.path.isEmpty
            ? file.path
            : '${file.parent.path}/${link.path}';
        if (FileSystemEntity.typeSync(target) ==
            FileSystemEntityType.notFound) {
          broken.add('${file.path}: $link');
        } else if (link.hasFragment && target.endsWith('.md')) {
          final anchors = RegExp(r'^#+ (.*)$', multiLine: true)
              .allMatches(File(target).readAsStringSync())
              .map((heading) => _anchor(heading[1]!));
          if (!anchors.contains(link.fragment)) {
            broken.add('${file.path}: $link');
          }
        }
      }
    }
    expect(broken, isEmpty);
  });

  test('complete pages in the guides render, and are accessible', () {
    var count = 0;
    for (final file in _guides) {
      for (final (name, page) in _blocks(file, 'jsx')) {
        if (name != null || !page.contains('export default')) continue;
        count++;
        final view = renderComponent(
          page,
          props: {
            'orders': [
              {'number': 1, 'items': 2},
            ],
          },
        );
        expect(view, isAccessible, reason: '${file.path}\n$page');
      }
    }
    expect(count, greaterThan(3));
  });

  test('the application in the guides renders, and is accessible', () {
    final folder = Directory.systemTemp.createTempSync('docs_app_');
    addTearDown(() => deleteFolder(folder));
    _writeApplication(folder);
    final view = renderFile('views/index.lah', root: folder);
    expect(view, isAccessible);
    // Both of its components are in it.
    expect(view.html, allOf(contains('New task'), contains('Loading')));
  });

  test('complete programs in the guides are free of problems', () async {
    // Inside of this package, whose dependencies they use.
    final folder = Directory('.dart_tool').createTempSync('docs_');
    addTearDown(() => deleteFolder(folder));
    var count = 0;
    for (final file in _guides) {
      for (final (written, code) in _blocks(file, 'dart')) {
        if (written != null || !code.startsWith('import ')) continue;
        final name = file.uri.pathSegments.last.replaceAll(RegExp(r'\W'), '_');
        File('${folder.path}/${name}_${count++}.dart').writeAsStringSync(code);
      }
    }
    expect(count, greaterThan(5));
    _writeApplication(Directory('${folder.path}/tasks_app')..createSync());
    final result = await Process.run(Platform.resolvedExecutable, [
      'analyze',
      folder.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
