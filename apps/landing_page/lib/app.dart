import 'package:lahg_server/lahg_server.dart';

import 'content.dart';
import 'plugins.dart';

/// Builds the website.
LahgServer createApp({int port = 8080}) {
  final content = Content.load();
  return LahgServer(
    root: '.',
    port: port,
    views: 'views',
    publicDir: 'public',
    plugins: createPlugins(),
    data: (page, params, query) => switch (page) {
      'views/index.lah' => {'copy': content.landing},
      'views/docs/index.lah' => {
        'copy': content.landing,
        'navigation': content.navigation,
      },
      'views/docs/page.lah' => {
        'copy': content.landing,
        'navigation': content.navigation,
        'page':
            content.page(params['slug']) ??
            (throw NotFoundException('No such page: ${params['slug']}')),
      },
      _ => {'copy': content.landing},
    },
    routes: (app) => app
      ..use(securityHeaders(contentSecurityPolicy: hydrationSafeCsp))
      // What the demonstration on the landing page calls with rpc().
      ..serverFunction(
        'greet',
        access: Access.public,
        input: Field.object({
          'name': Field.string(min: 1, max: 40, trim: true),
        }),
        handler: (context, input) => 'Halo ${input['name']}!',
      ),
  );
}
