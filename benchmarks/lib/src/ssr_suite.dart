/// Rendering pages the way the server does, without HTTP.
library;

import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

import 'fixtures.dart';
import 'measure.dart';

const List<String> ssrPages = [
  'static',
  'dynamic',
  'nested',
  'large',
  'islands',
];

Lahg pagesApp(Directory folder) => Lahg(
  root: folder.path,
  views: 'views',
  publicDir: 'public',
  data: (page, params, query) => pageData(page),
);

Future<List<Metric>> ssrSuite() => inTemporaryFolder((folder) async {
  writePages(folder);
  final app = pagesApp(folder);
  return [
    for (final page in ssrPages)
      await timePerCall(
        'ssr.$page',
        () => app.renderPageAsync('views/$page.lah', const {}, const {}),
      ),
  ];
});
