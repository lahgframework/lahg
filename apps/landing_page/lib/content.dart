import 'dart:convert';
import 'dart:io';

import 'content.g.dart';

/// The text of the site, written in content/ and compiled in by
/// tool/build_content.dart.
class Content {
  Content._(this.landing, this._pages);

  factory Content.load() => Content._(
    _decode(landingData)! as Map<String, Object?>,
    (_decode(docsData)! as List<Object?>).cast<Map<String, Object?>>(),
  );

  final Map<String, Object?> landing;
  final List<Map<String, Object?>> _pages;

  /// All pages of the documentation, by section, without their text.
  late final List<Map<String, Object?>> navigation = () {
    final sections = <String, List<Map<String, Object?>>>{};
    for (final page in _pages) {
      (sections[page['section']! as String] ??= []).add({
        'slug': page['slug'],
        'title': page['title'],
        'description': page['description'],
        'href': '/docs/${page['slug']}',
        // What the search looks at, in lower case.
        'terms': [
          page['title'],
          page['description'],
          for (final heading in page['headings']! as List<Object?>)
            (heading! as Map<String, Object?>)['text'],
        ].join(' ').toLowerCase(),
      });
    }
    return [
      for (final MapEntry(:key, :value) in sections.entries)
        {'title': key, 'pages': value},
    ];
  }();

  /// A page with its neighbours, or null.
  Map<String, Object?>? page(String? slug) {
    final index = _pages.indexWhere((page) => page['slug'] == slug);
    if (index < 0) return null;
    Map<String, Object?>? link(int i) => i < 0 || i >= _pages.length
        ? null
        : {'title': _pages[i]['title'], 'href': '/docs/${_pages[i]['slug']}'};
    return {
      ..._pages[index],
      'previous': link(index - 1),
      'next': link(index + 1),
    };
  }

  static Object? _decode(String data) =>
      jsonDecode(utf8.decode(gzip.decode(base64.decode(data))));
}
