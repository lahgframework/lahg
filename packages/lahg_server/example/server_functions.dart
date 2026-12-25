// A server function, and a page calling it from the browser.
//
//   dart run bin/build.dart               (once, in packages/lahg_render)
//   dart run example/server_functions.dart

import 'package:lahg_server/lahg_server.dart';

LahgServer build({int port = 8080}) => LahgServer(
  root: 'example',
  views: 'views',
  port: port,
  clientRuntime: '../lahg_render/build/lahg.js',
  routes: (lahg) => lahg.serverFunction(
    'greet',
    access: Access.public,
    input: Field.object({'name': Field.string(min: 1, max: 40, trim: true)}),
    // Runs on the server only. views/index.lah calls it with
    // rpc('greet', {name: name}, {data: setGreeting, error: setProblem}).
    handler: (context, input) => 'Hello ${input['name']}!',
  ),
);

Future<void> main() async {
  final server = await build().start();
  print('http://localhost:${server.port}');
}
