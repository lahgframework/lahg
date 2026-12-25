/// Loading modules: from nothing, unchanged, and after an edit.
library;

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

import 'fixtures.dart';
import 'measure.dart';

/// Sizes of the generated applications.
const Map<String, int> projectSizes = {
  'small': 10,
  'medium': 100,
  'large': 500,
};

Future<List<Metric>> compilerSuite() async => [
  for (final MapEntry(key: size, value: modules) in projectSizes.entries)
    ...await inTemporaryFolder((folder) => _project(folder, size, modules)),
  // The highest use of memory so far; this suite runs first.
  Metric(
    'compiler.peak-memory',
    ProcessInfo.maxRss / (1 << 20),
    'MiB',
    noise: 0.05,
  ),
];

Future<List<Metric>> _project(
  Directory folder,
  String size,
  int modules,
) async {
  writeModuleGraph(folder, modules);
  final pages = [
    for (final file in Directory('${folder.path}/views').listSync()) file.path,
  ]..sort();
  void load(LahgRuntime runtime) => pages.forEach(runtime.loadModule);

  // Editing the last component concerns the one page that uses it; editing
  // the first one, all of them.
  var edits = 0;
  void edit(int module) {
    final file = File('${folder.path}/components/part$module.lah');
    final source = file.readAsStringSync().split('\n// edit').first;
    file.writeAsStringSync('$source\n// edit ${edits++}');
    file.setLastModifiedSync(DateTime.now().add(Duration(seconds: edits)));
    // A virus scanner looks at a new file when it is first read.
    file.readAsStringSync();
  }

  final warm = LahgRuntime(root: folder);
  load(warm);
  final samples = modules > 200 ? 7 : 9;
  return [
    await timeOnce(
      'compiler.$size.cold',
      () => LahgRuntime(root: folder),
      load,
      samples: samples,
    ),
    await timePerCall('compiler.$size.unchanged', () => load(warm)),
    await timeOnce(
      'compiler.$size.edit-leaf',
      () => edit(modules - 1),
      (_) => load(warm),
      samples: samples,
    ),
    await timeOnce(
      'compiler.$size.edit-shared',
      () => edit(0),
      (_) => load(warm),
      samples: samples,
    ),
  ];
}
