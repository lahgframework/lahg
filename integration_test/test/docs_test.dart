/// The documentation says what is true: links lead somewhere, and code that is
/// complete works.
library;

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

Iterable<String> _blocks(File file, String language) => RegExp(
  '^```$language\\n(.*?)^```',
  multiLine: true,
  dotAll: true,
).allMatches(file.readAsStringSync()).map((match) => match[1]!);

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
      for (final page in _blocks(file, 'jsx')) {
        if (!page.contains('export default')) continue;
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

  test('complete programs in the guides are free of problems', () async {
    // Inside of this package, whose dependencies they use.
    final folder = Directory('.dart_tool').createTempSync('docs_');
    addTearDown(() => deleteFolder(folder));
    var count = 0;
    for (final file in _guides) {
      for (final code in _blocks(file, 'dart')) {
        if (!code.startsWith('import ')) continue;
        final name = file.uri.pathSegments.last.replaceAll(RegExp(r'\W'), '_');
        File('${folder.path}/${name}_${count++}.dart').writeAsStringSync(code);
      }
    }
    expect(count, greaterThan(5));
    final result = await Process.run(Platform.resolvedExecutable, [
      'analyze',
      folder.path,
    ]);
    expect(result.exitCode, 0, reason: '${result.stdout}');
  }, timeout: const Timeout(Duration(minutes: 2)));
}
