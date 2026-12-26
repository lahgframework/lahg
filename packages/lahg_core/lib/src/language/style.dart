/// `style={{ … }}`, on the server and again in the browser.
library;

import 'operators.dart';

const _unitlessProperties = <String>{
  'animationIterationCount',
  'aspectRatio',
  'borderImageOutset',
  'borderImageSlice',
  'borderImageWidth',
  'boxFlex',
  'boxFlexGroup',
  'boxOrdinalGroup',
  'columnCount',
  'columns',
  'flex',
  'flexGrow',
  'flexPositive',
  'flexShrink',
  'flexNegative',
  'flexOrder',
  'gridArea',
  'gridRow',
  'gridRowEnd',
  'gridRowSpan',
  'gridRowStart',
  'gridColumn',
  'gridColumnEnd',
  'gridColumnSpan',
  'gridColumnStart',
  'fontWeight',
  'lineClamp',
  'lineHeight',
  'opacity',
  'order',
  'orphans',
  'scale',
  'tabSize',
  'widows',
  'zIndex',
  'zoom',
  'fillOpacity',
  'floodOpacity',
  'stopOpacity',
  'strokeDasharray',
  'strokeDashoffset',
  'strokeMiterlimit',
  'strokeOpacity',
  'strokeWidth',
};

/// Converts an inline style object (JSX `style={{ ... }}`) into a CSS
/// declaration string: `{fontSize: 12, color: 'red'}` becomes
/// `font-size: 12px; color: red;`.
String styleObjectToCss(Map<Object?, Object?> style) {
  final buffer = StringBuffer();
  style.forEach((key, value) {
    if (value == null || value is bool) return;
    final name = _kebabCase('$key');
    var text = stringify(value).trim();
    if (text.isEmpty) return;
    if (value is num && !_unitlessProperties.contains('$key')) {
      text = '${text}px';
    }
    buffer.write('$name: $text; ');
  });
  return buffer.toString().trimRight();
}

/// `fontSize` -> `font-size`, `backgroundColor` -> `background-color`,
/// `--custom-prop` stays as-is.
String _kebabCase(String name) {
  if (name.startsWith('--')) return name;
  final buffer = StringBuffer();
  for (final char in name.split('')) {
    final code = char.codeUnitAt(0);
    if (code >= 65 && code <= 90) {
      buffer.write('-');
      buffer.write(char.toLowerCase());
    } else {
      buffer.write(char);
    }
  }
  return buffer.toString();
}
