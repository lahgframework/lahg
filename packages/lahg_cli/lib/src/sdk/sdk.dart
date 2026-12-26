/// The unpacked SDK this tool was started from.
library;

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:yaml/yaml.dart';

import 'sdk_manifest.dart';

/// An SDK: `bin/lahg`, the packages it belongs to, and its manifest.
class Sdk {
  Sdk(this.root, this.manifest);

  /// The SDK [executable] is the program of, or `null` when the tool was
  /// installed in another way.
  static Sdk? detect({String? executable}) {
    // Behind a link in a folder of the PATH, too.
    final program = File(executable ?? Platform.resolvedExecutable);
    if (!program.existsSync()) return null;
    final root = p.dirname(p.dirname(program.resolveSymbolicLinksSync()));
    if (!File(p.join(root, SdkManifest.fileName)).existsSync()) return null;
    return Sdk(root, SdkManifest.read(root));
  }

  final String root;
  final SdkManifest manifest;

  String get packages => p.join(root, 'packages');

  /// [wanted] and the packages of this SDK they depend on, sorted. Names that
  /// are not in the SDK are left out.
  List<String> closure(Iterable<String> wanted) {
    final found = <String>{};
    final open = wanted.toList();
    while (open.isNotEmpty) {
      final name = open.removeLast();
      if (!manifest.packages.containsKey(name) || !found.add(name)) continue;
      final pubspec = loadYaml(
        File(p.join(packages, name, 'pubspec.yaml')).readAsStringSync(),
      );
      if (pubspec case {'dependencies': final Map<Object?, Object?> more}) {
        open.addAll(more.keys.cast());
      }
    }
    return found.toList()..sort();
  }

  /// The `pubspec_overrides.yaml` that makes a project take [wanted] from
  /// here. It names a folder of this computer, so it is not to be committed.
  String overridesFor(Iterable<String> wanted) {
    final folder = packages.replaceAll(r'\', '/').replaceAll("'", "''");
    return [
      '$overridesMark ${manifest.version}. Not for version control.',
      'dependency_overrides:',
      for (final name in closure(wanted)) "  $name:\n    path: '$folder/$name'",
      '',
    ].join('\n');
  }

  static const String overridesFile = 'pubspec_overrides.yaml';

  /// How a file [overridesFor] wrote begins; others are left alone.
  static const String overridesMark =
      '# Written by "lahg": the packages come from the lahg SDK';
}
