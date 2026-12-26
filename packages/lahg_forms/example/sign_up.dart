import 'dart:io';

import 'package:lahg_forms/lahg_forms.dart';
import 'package:lahg_render/lahg_render.dart';
import 'package:lahg_server/lahg_server.dart';

/// A form that is checked while one fills it in, and again on the server:
///
///     dart run example/sign_up.dart
///
/// The page is `example/sign_up/views/index.lah`.
final Set<String> _names = {'ada'};

final signUp = FormDefinition(
  Field.object({
    'name': Field.string(min: 3, max: 20, pattern: RegExp(r'^[a-z]+$'))
        .ruleAsync(
          (name) async => _names.contains(name) ? 'is taken already' : null,
        ),
    'email': Field.email(),
    'size': Field.string(oneOf: {'small', 'large'}),
    'terms': Field.boolean().rule(
      (agreed) => agreed ? null : 'must be accepted',
    ),
  }),
  initial: {'size': 'small'},
);

LahgServer build({int port = 8080, Directory? root, String? clientRuntime}) =>
    LahgServer(
      root: root ?? Directory.fromUri(Platform.script.resolve('sign_up')),
      port: port,
      views: 'views',
      clientRuntime: clientRuntime,
      data: (page, params, query) => {'signUp': signUp.props()},
      routes: (app) => app.formFunction(
        'signUp',
        signUp,
        access: Access.public,
        onSubmit: (context, values) {
          final name = values['name']! as String;
          _names.add(name);
          return FormResult.done(message: 'Welcome, $name!', clear: true);
        },
      ),
    );

Future<void> main() async {
  final runtime = ClientRuntime();
  await runtime.ensureBuilt();
  final http = await build(clientRuntime: runtime.artifact.path).start();
  print('http://localhost:${http.port}');
}
