/// Giving the files an HTML page loads their addresses of a production
/// build.
library;

import '../assets/asset_manifest.dart';

/// [html] with the attributes and `<style>` elements that load a file of
/// [assets] pointing at its hashed address. Everything else — comments,
/// scripts, text — is returned as it was written.
String rewriteHtmlAssets(String html, AssetManifest assets) {
  if (assets.isEmpty) return html;
  final out = StringBuffer();
  var copied = 0;
  var at = 0;
  while (true) {
    at = html.indexOf('<', at);
    if (at < 0) break;
    if (html.startsWith('<!--', at)) {
      final end = html.indexOf('-->', at + 4);
      if (end < 0) break;
      at = end + 3;
      continue;
    }
    final open = _tagName.matchAsPrefix(html, at + 1);
    if (open == null) {
      at++;
      continue;
    }
    final tag = open[0]!.toLowerCase();
    final attributes = <Match>[];
    at = open.end;
    while (true) {
      final attribute = _attribute.matchAsPrefix(html, at);
      if (attribute == null) break;
      attributes.add(attribute);
      at = attribute.end;
    }
    String valueOf(Match match) => match[3] ?? match[4] ?? match[5] ?? '';
    String? rel;
    for (final attribute in attributes) {
      if (attribute[1]!.toLowerCase() == 'rel') rel = valueOf(attribute);
    }
    for (final attribute in attributes) {
      if (attribute[2] == null) continue;
      final value = valueOf(attribute);
      // An address with an entity in it is not one of a plain file.
      final next = assets.rewriteAttribute(tag, attribute[1]!, value, rel: rel);
      if (next == value) continue;
      final quote = next.contains('"') ? "'" : '"';
      if (next.contains(quote)) continue;
      final start = attribute.end - attribute[2]!.length;
      out.write(html.substring(copied, start));
      out.write('=$quote$next$quote');
      copied = attribute.end;
    }
    if (!_rawText.contains(tag)) continue;
    final body = html.indexOf('>', at);
    if (body < 0) break;
    final close = html.toLowerCase().indexOf('</$tag', body);
    if (close < 0) break;
    if (tag == 'style') {
      final css = html.substring(body + 1, close);
      out
        ..write(html.substring(copied, body + 1))
        ..write(assets.rewriteCss(css));
      copied = close;
    }
    at = close + 1;
  }
  if (copied == 0) return html;
  out.write(html.substring(copied));
  return '$out';
}

final RegExp _tagName = RegExp('[a-zA-Z][^\\s/>]*');

/// White space, a name, and maybe `=` with a value (group 2 as written,
/// groups 3 to 5 without quotes).
final RegExp _attribute = RegExp(
  r'''[\s/]+([^\s"'<>/=]+)(\s*=\s*(?:"([^"]*)"|'([^']*)'|([^\s"'=<>`]+)))?''',
);

const Set<String> _rawText = {'script', 'style', 'textarea', 'title'};
