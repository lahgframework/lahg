import 'package:lahg_server/lahg_server.dart';

/// The plugins of the application, also run by `lahg build`.
PluginRegistry createPlugins() => PluginRegistry()..register(IndonesianPages());

/// Says that pages are in Indonesian. The server always writes `lang="en"`,
/// and [LahgServer] has no argument to change that.
class IndonesianPages extends LahgPlugin with CompilerPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'site.indonesian',
    version: '1.0.0',
    description: 'Sets the language of pages to Indonesian.',
  );

  @override
  bool get transformsDocuments => true;

  @override
  String transformDocument(String html, String path) =>
      html.replaceFirst('<html lang="en">', '<html lang="id">');
}
