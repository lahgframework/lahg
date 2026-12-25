/// The addresses static files have in a production build.
library;

import '../css/css_minifier.dart' show rewriteCssUrls;

/// Maps the URL a file is written with (`/logo.svg`) to one that names its
/// content (`/logo.3f9a1c22d0.svg`), which browsers may keep forever.
///
/// The original URL keeps working. An empty manifest changes nothing.
class AssetManifest {
  AssetManifest(Map<String, String> urls)
    : urls = Map.unmodifiable(urls),
      _originals = {
        for (final MapEntry(:key, :value) in urls.entries) value: key,
      };

  /// Original URL path to hashed URL path, both starting with `/`.
  final Map<String, String> urls;

  final Map<String, String> _originals;

  bool get isEmpty => urls.isEmpty;

  /// [path] with [digest] before its extension: `/css/site.3f9a1c22d0.css`.
  static String hashedPath(String path, String digest) {
    final slash = path.lastIndexOf('/');
    final dot = path.lastIndexOf('.');
    return dot <= slash + 1
        ? '$path.$digest'
        : '${path.substring(0, dot)}.$digest${path.substring(dot)}';
  }

  /// The original path of the hashed [path], or `null` when it is none.
  String? originalOf(String path) => _originals[path];

  /// The address to use for [url]; [url] itself when it is not a known file
  /// of this site. A query and a fragment are kept.
  String urlOf(String url) {
    if (isEmpty || !url.startsWith('/')) return url;
    final end = url.indexOf(_queryOrFragment);
    if (end < 0) return urls[url] ?? url;
    final hashed = urls[url.substring(0, end)];
    return hashed == null ? url : '$hashed${url.substring(end)}';
  }

  static final RegExp _queryOrFragment = RegExp('[?#]');

  /// [urlOf] for each `url(…)` and `@import` of [css].
  String rewriteCss(String css) => isEmpty ? css : rewriteCssUrls(css, urlOf);

  /// The [value] an attribute called [name] of a [tag] element should have.
  ///
  /// Covers what makes a browser load a file with the page. A link people
  /// follow or copy (`<a href>`, `<link rel="canonical">`) keeps its address.
  /// [rel] is the element's attribute of that name.
  String rewriteAttribute(
    String tag,
    String name,
    String value, {
    String? rel,
  }) {
    if (isEmpty) return value;
    switch (name.toLowerCase()) {
      case 'src' || 'poster':
      case 'data' when tag == 'object':
      case 'href' || 'xlink:href' when tag == 'image' || tag == 'use':
        return urlOf(value.trim() == value ? value : value.trim());
      case 'href' when tag == 'link' && _loads(rel):
        return urlOf(value);
      case 'srcset' || 'imagesrcset':
        return value.replaceAllMapped(
          _candidate,
          (match) => '${match[1]}${urlOf(match[2]!)}',
        );
      case 'style':
        return rewriteCss(value);
      default:
        return value;
    }
  }

  static bool _loads(String? rel) =>
      rel != null &&
      rel.toLowerCase().split(RegExp(r'\s+')).any(_loadingRelations.contains);

  static const Set<String> _loadingRelations = {
    'apple-touch-icon',
    'icon',
    'manifest',
    'mask-icon',
    'modulepreload',
    'prefetch',
    'preload',
    'stylesheet',
  };

  /// One candidate of a `srcset`: a URL after the start or a comma.
  static final RegExp _candidate = RegExp(r'(^\s*|,\s+|,(?=/))([^\s,]+)');
}
