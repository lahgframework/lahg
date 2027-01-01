/// What completion knows of CSS.
library;

/// The classes that the stylesheet [css] has rules for, in the order of their
/// first rule.
Set<String> classesOf(String css) {
  final plain = css.replaceAll(
    RegExp(r'''/\*.*?\*/|"[^"\n]*"|'[^'\n]*'|url\([^)]*\)''', dotAll: true),
    ' ',
  );
  return {
    // What stands before a `{` is a selector, or an `@media` without classes.
    for (final rule in RegExp(r'([^{};]+)\{').allMatches(plain))
      for (final name in RegExp(r'\.(-?[A-Za-z_][\w-]*)').allMatches(rule[1]!))
        name[1]!,
  };
}

/// The properties to propose in `style={{ … }}`, as they are written there.
const List<String> cssProperties = [
  'accentColor', 'alignContent', 'alignItems', 'alignSelf', 'animation', //
  'appearance', 'aspectRatio', 'backdropFilter', 'background',
  'backgroundColor', 'backgroundImage', 'backgroundPosition',
  'backgroundRepeat', 'backgroundSize', 'blockSize', 'border', 'borderBottom',
  'borderCollapse', 'borderColor', 'borderInline', 'borderLeft',
  'borderRadius', 'borderRight', 'borderSpacing', 'borderStyle', 'borderTop',
  'borderWidth', 'bottom', 'boxShadow', 'boxSizing', 'clipPath', 'color',
  'colorScheme', 'columnCount', 'columnGap', 'content', 'cursor', 'display',
  'filter', 'flex', 'flexBasis', 'flexDirection', 'flexGrow', 'flexShrink',
  'flexWrap', 'float', 'font', 'fontFamily', 'fontSize', 'fontStyle',
  'fontVariantNumeric', 'fontWeight', 'gap', 'gridArea', 'gridAutoFlow',
  'gridAutoRows', 'gridColumn', 'gridRow', 'gridTemplateAreas',
  'gridTemplateColumns', 'gridTemplateRows', 'height', 'inlineSize', 'inset',
  'isolation', 'justifyContent', 'justifyItems', 'justifySelf', 'left',
  'letterSpacing', 'lineHeight', 'listStyle', 'margin', 'marginBlock',
  'marginBottom', 'marginInline', 'marginLeft', 'marginRight', 'marginTop',
  'maxHeight', 'maxWidth', 'minHeight', 'minWidth', 'mixBlendMode',
  'objectFit', 'objectPosition', 'opacity', 'order', 'outline',
  'outlineOffset', 'overflow', 'overflowWrap', 'overflowX', 'overflowY',
  'padding', 'paddingBlock', 'paddingBottom', 'paddingInline', 'paddingLeft',
  'paddingRight', 'paddingTop', 'placeContent', 'placeItems', 'pointerEvents',
  'position', 'resize', 'right', 'rotate', 'rowGap', 'scale',
  'scrollBehavior', 'scrollMarginTop', 'scrollSnapAlign', 'scrollSnapType',
  'textAlign', 'textDecoration', 'textOverflow', 'textTransform', 'textWrap',
  'top', 'touchAction', 'transform', 'transformOrigin', 'transition',
  'translate', 'userSelect', 'verticalAlign', 'visibility', 'whiteSpace',
  'width', 'willChange', 'wordBreak', 'zIndex',
];
