import 'dart:io';

import 'package:test/test.dart';

/// A folder holding [files] (path → content), deleted after the test.
///
/// It lies inside the package under test, below `.dart_tool`, so its modules
/// can `import` from the packages this one depends on.
Directory projectWith(Map<String, String> files) {
  final base = Directory('${Directory.current.path}/.dart_tool/lahg_testing')
    ..createSync(recursive: true);
  final root = base.createTempSync('app_');
  addTearDown(() => _delete(root));
  files.forEach((path, content) => writeFile(root, path, content));
  return root;
}

/// Writes [content] to [path] inside [root].
File writeFile(Directory root, String path, String content) =>
    File('${root.path}/$path')
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(content);

/// Windows releases files a moment after the program using them ended.
Future<void> _delete(Directory folder) async {
  for (var attempt = 0; folder.existsSync(); attempt++) {
    try {
      folder.deleteSync(recursive: true);
    } on FileSystemException {
      if (attempt == 20) rethrow;
      await Future<void>.delayed(const Duration(milliseconds: 100));
    }
  }
}
