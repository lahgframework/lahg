import 'dart:io';
import 'dart:math';

import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'components.dart';

Map<String, String> _colors(String css) => {
  for (final match in RegExp(
    r'--lahg-color-([\w-]+): (#[0-9a-f]{6});',
  ).allMatches(css))
    match[1]!: match[2]!,
};

double _luminance(String color) {
  double channel(int at) {
    final value = int.parse(color.substring(at, at + 2), radix: 16) / 255;
    return value <= 0.04045
        ? value / 12.92
        : pow((value + 0.055) / 1.055, 2.4).toDouble();
  }

  return 0.2126 * channel(1) + 0.7152 * channel(3) + 0.0722 * channel(5);
}

double _contrast(String a, String b) {
  final [dark, light] = [_luminance(a), _luminance(b)]..sort();
  return (light + 0.05) / (dark + 0.05);
}

void main() {
  final tokens = File('lib/styles/tokens.css').readAsStringSync();
  final styles = {
    for (final file in Directory('lib/styles').listSync().cast<File>())
      file.uri.pathSegments.last: file.readAsStringSync(),
  };

  test('every page gets a style once, however many use it', () {
    final view = show('''
      <Button>A</Button><Button>B</Button><Input aria-label="C" />
      <FormField label="D" name="d" /><SearchField />
    ''');
    for (final selector in [
      '.lahg-button-small {',
      'textarea.lahg-control {',
      '.lahg-field {',
      '.lahg-badge {',
      ':where(:root) {',
    ]) {
      expect(selector.allMatches(view.css), hasLength(1), reason: selector);
    }
  });

  test('a page does not get styles it does not use', () {
    final css = show('<Badge>A</Badge>').css;
    expect(css, isNot(contains('.lahg-button')));
    expect(css, isNot(contains('.lahg-field')));
  });

  test('components have no styles of their own', () {
    for (final file in Directory(
      'lib',
    ).listSync(recursive: true).whereType<File>()) {
      if (!file.path.endsWith('.lah')) continue;
      final source = file.readAsStringSync();
      // How far Parallax is shifted is no style: it changes as one scrolls.
      if (!file.path.endsWith('parallax.lah')) {
        expect(source, isNot(contains('style=')), reason: file.path);
      }
      expect(source, isNot(contains('css`')), reason: file.path);
    }
  });

  test('colors are tokens, and every token used exists', () {
    final defined = {
      for (final match in RegExp(r'(--lahg-[\w-]+):').allMatches(tokens))
        match[1]!,
    };
    for (final MapEntry(key: name, value: css) in styles.entries) {
      if (name == 'tokens.css') continue;
      expect(
        RegExp(r'#[0-9a-fA-F]{3,8}\b|rgba?\(|hsla?\(').allMatches(css),
        isEmpty,
        reason: name,
      );
      for (final match in RegExp(r'var\((--[\w-]+)\)').allMatches(css)) {
        expect(defined, contains(match[1]), reason: name);
      }
    }
    final all = styles.values.join();
    for (final token in defined) {
      if (token == '--lahg-color-background') continue; // for the page itself
      expect(all, contains('var($token)'), reason: '$token is of no use');
    }
  });

  test('text can be read in both schemes', () {
    final split = tokens.indexOf('@media (prefers-color-scheme: dark)');
    final light = _colors(tokens.substring(0, split));
    final dark = {...light, ..._colors(tokens.substring(split))};
    expect(dark.length, light.length);
    const text = {
      'text': ['background', 'surface', 'hover'],
      'muted': ['background', 'surface'],
      'danger': ['background', 'surface'],
      'on-primary': ['primary', 'primary-hover'],
      'on-secondary': ['secondary', 'secondary-hover'],
      'on-danger': ['danger', 'danger-hover'],
      'on-success': ['success-surface'],
      'on-warning': ['warning-surface'],
      'on-danger-surface': ['danger-surface'],
      'on-info': ['info-surface'],
    };
    const edges = {
      'border': ['background', 'surface'],
      'focus': ['background', 'surface'],
    };
    for (final (scheme, colors) in [('light', light), ('dark', dark)]) {
      for (final (needed, pairs) in [(4.5, text), (3.0, edges)]) {
        for (final MapEntry(key: front, value: backs) in pairs.entries) {
          for (final back in backs) {
            expect(
              _contrast(colors[front]!, colors[back]!),
              greaterThanOrEqualTo(needed),
              reason: '$front on $back ($scheme)',
            );
          }
        }
      }
    }
  });

  test('the gallery is accessible', () {
    final view = renderFile(
      'example/gallery/views/index.lah',
      props: {'page': 4, 'found': 'x'},
    );
    expect(view, isAccessible);
  });
}
