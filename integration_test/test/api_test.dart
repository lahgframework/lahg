/// The public API of every package, written down in `api/`.
///
/// A change of the API has to be meant: it shows up here first. Look at what
/// changed, say so in the CHANGELOG, and write the files again with
/// `LAHG_UPDATE_API=1 dart test test/api_test.dart`.
@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:analyzer/dart/analysis/analysis_context_collection.dart';
import 'package:analyzer/dart/analysis/results.dart';
import 'package:analyzer/dart/element/element.dart';
import 'package:test/test.dart';

/// Folders of Dart packages. `lahg_ui` has components only.
final List<Directory> _packages = [
  for (final folder in Directory('../packages').listSync()..sort(_byPath))
    if (folder is Directory &&
        Directory('${folder.path}/lib').listSync().any(_isLibrary))
      folder,
];

int _byPath(FileSystemEntity a, FileSystemEntity b) => a.path.compareTo(b.path);

bool _isLibrary(FileSystemEntity entry) =>
    entry is File && entry.path.endsWith('.dart');

String _nameOf(Directory folder) =>
    folder.uri.pathSegments.lastWhere((segment) => segment.isNotEmpty);

void main() {
  final update = Platform.environment['LAHG_UPDATE_API'] == '1';

  for (final folder in _packages) {
    final package = _nameOf(folder);
    test(package, () async {
      final api = await _apiOf(folder);
      final file = File('api/$package.txt');
      if (update) {
        file
          ..createSync(recursive: true)
          ..writeAsStringSync(api.text);
      }
      final written = file.existsSync()
          ? file.readAsStringSync().replaceAll('\r\n', '\n')
          : '';
      final before = written.split('\n').toSet();
      final now = api.text.split('\n').toSet();
      expect(
        [
          for (final line in before.difference(now)) '- $line',
          for (final line in now.difference(before)) '+ $line',
        ],
        isEmpty,
        reason: 'the public API changed: see the top of test/api_test.dart',
      );
      expect(written, api.text);
      expect(
        api.undocumented.join(', '),
        isEmpty,
        reason: 'without a doc comment',
      );
    });
  }
}

/// What the libraries of [folder] export, as text, and the names among them
/// that no comment describes.
Future<({String text, List<String> undocumented})> _apiOf(
  Directory folder,
) async {
  final package = _nameOf(folder);
  final lib = Directory('${folder.path}/lib').absolute.uri
      .normalizePath()
      .toFilePath();
  final contexts = AnalysisContextCollection(
    includedPaths: [
      lib.endsWith(Platform.pathSeparator)
          ? lib.substring(0, lib.length - 1)
          : lib,
    ],
  );
  addTearDown(contexts.dispose);
  final session = contexts.contexts.single.currentSession;
  final out = StringBuffer();
  final undocumented = <String>{};
  final files = Directory(lib).listSync().where(_isLibrary).toList()
    ..sort(_byPath);
  for (final file in files) {
    final name = file.uri.pathSegments.last;
    final result = await session.getLibraryByUri('package:$package/$name');
    if (result is! LibraryElementResult) fail('$name: $result');
    out.writeln('library package:$package/$name\n');
    final elements =
        result.element.exportNamespace.definedNames2.entries.toList()
          ..sort((a, b) => a.key.compareTo(b.key));
    final elsewhere = <String, List<String>>{};
    for (final MapEntry(:key, value: element) in elements) {
      final home = element.library!.uri.pathSegments.first;
      if (home != package) {
        (elsewhere[home] ??= []).add(key);
        continue;
      }
      final declared = element is PropertyAccessorElement
          ? element.variable
          : element;
      if (declared.documentationComment == null) undocumented.add(key);
      _declaration(declared, out);
    }
    for (final MapEntry(key: home, value: names) in elsewhere.entries) {
      out.writeln('from $home: ${names.join(', ')}');
    }
    out.writeln();
  }
  return (text: '$out', undocumented: [...undocumented]);
}

void _declaration(Element element, StringBuffer out) {
  out.writeln(element.displayString());
  final members = <Element>[
    if (element is InstanceElement) ...[
      ...element.fields.where((field) => field.isOriginDeclaration),
      ...element.getters.where((getter) => getter.isOriginDeclaration),
      ...element.setters.where((setter) => setter.isOriginDeclaration),
      ...element.methods,
    ],
    if (element is InterfaceElement) ...element.constructors,
  ];
  final lines = [
    for (final member in members)
      if (member.isPublic) '  ${_kind(member)}${member.displayString()}',
  ]..sort();
  lines.toSet().forEach(out.writeln);
}

String _kind(Element member) => switch (member) {
  FieldElement(isEnumConstant: true) => 'value ',
  FieldElement(:final isStatic, :final isConst, :final isFinal) =>
    '${isStatic ? 'static ' : ''}${isConst
        ? 'const '
        : isFinal
        ? 'final '
        : ''}',
  ExecutableElement(isStatic: true) => 'static ',
  _ => '',
};
