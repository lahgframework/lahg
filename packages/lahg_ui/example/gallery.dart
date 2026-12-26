import 'dart:io';

import 'package:lahg_render/lahg_render.dart';
import 'package:lahg_server/lahg_server.dart';

/// Every component of lahg_ui on one page:
///
///     dart run example/gallery.dart
///
/// The page is `example/gallery/views/index.lah`.
Future<void> main() async {
  final runtime = ClientRuntime();
  await runtime.ensureBuilt();
  final app = LahgServer(
    root: Platform.script.resolve('gallery').toFilePath(),
    views: 'views',
    clientRuntime: runtime.artifact.path,
    data: (page, params, query) => {
      'page': (int.tryParse(query['page'] ?? '') ?? 1).clamp(1, 12),
      'found': query['q'] ?? '',
    },
    port: int.parse(Platform.environment['PORT'] ?? '8080'),
  );
  final server = await app.start();
  print('http://localhost:${server.port}');
}
