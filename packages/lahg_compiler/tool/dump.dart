import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_render/lahg_render.dart';

Future<void> main(List<String> args) async {
  final root = Directory('packages/lahg_compiler/test/fixtures');
  final runtime = LahgRuntime(root: root, cacheModules: false);
  final compiler = PageCompiler(runtime: runtime, lang: 'id');

  for (final name in ['home.lah', 'detail.lah']) {
    stdout.writeln('===== $name =====');
    stdout.writeln(compiler.render(File('${root.path}/$name')));
    stdout.writeln('===== end $name =====');
  }
}
