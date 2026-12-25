// Tests for what a production build does to stylesheets and to the
// addresses of static files.
// Run with: dart run test/assets_test.dart

import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

int _failures = 0;
int _checks = 0;

void main() {
  stdout.writeln('== production assets');
  _minification();
  _cssUrls();
  _manifest();
  _html();
  _rendered();
  stdout.writeln('');
  stdout.writeln('$_checks checks, $_failures failed');
  if (_failures > 0) exitCode = 1;
}

void _equal(String what, Object? actual, Object? expected) {
  _checks++;
  if ('$actual' == '$expected') return;
  _failures++;
  stdout.writeln('FAIL $what\n  expected: $expected\n  actual:   $actual');
}

void _minification() {
  const cases = {
    'a { color : red ; }': 'a{color:red}',
    '/* x */ a,\n b { margin: 0  auto ; padding:0 }':
        'a,b{margin:0 auto;padding:0}',
    '/*! MIT */\na { color: red }': '/*! MIT */a{color:red}',
    // Descendants, pseudo-classes and combinators.
    'a :hover { x: y }': 'a :hover{x:y}',
    'a > b + c ~ d e { x: y }': 'a>b+c~d e{x:y}',
    'a * b, a *{ x: y }': 'a * b,a *{x:y}',
    ':is( a > b , c ) d { x: y }': ':is( a > b,c ) d{x:y}',
    'li:nth-child( 2n + 1 ) { x: y }': 'li:nth-child( 2n + 1 ){x:y}',
    '[data-a = "b  c" i] { x: y }': '[data-a = "b  c" i]{x:y}',
    '& > a { x: y }': '&>a{x:y}',
    // Values.
    'a { width: calc( 100% - (2px + 1em) ) }':
        'a{width:calc(100% - (2px + 1em))}',
    'a { color: red !important }': 'a{color:red!important}',
    'a { font: 12px/1.5 "A  B" , serif }': 'a{font:12px/1.5 "A  B",serif}',
    'a { background: url( "x y.png" ) no-repeat }':
        'a{background:url( "x y.png" ) no-repeat}',
    'a { background: url(data:image/png;base64,AA/*==) }':
        'a{background:url(data:image/png;base64,AA/*==)}',
    r'a { content: "\"}" ; x: y }': r'a{content:"\"}";x:y}',
    r'.a\:b , .\31 0 { x: y }': r'.a\:b,.\31 0{x:y}',
    'a { transition: a 1s , b 2s }': 'a{transition:a 1s,b 2s}',
    'a { margin: 1px/**/2px }': 'a{margin:1px/**/2px}',
    'a { margin: 1px /* x */ 2px }': 'a{margin:1px 2px}',
    // Custom properties can be read by scripts.
    ':root { --a:  1px  2px ; --b: ; --c: { x : y } }':
        ':root{--a:1px  2px;--b: ;--c:{ x : y }}',
    // At-rules.
    '@media screen and ( min-width : 10px ) , print { a { x: y } }':
        '@media screen and (min-width :10px),print{a{x:y}}',
    '@media (400px <= width <= 700px) { a { x: y } }':
        '@media (400px <= width <= 700px){a{x:y}}',
    '@supports not (display: grid) { a { x: y } }':
        '@supports not (display:grid){a{x:y}}',
    '@charset "utf-8";\n@import url( x.css ) screen;\na { x: y }':
        '@charset "utf-8";@import url( x.css ) screen;a{x:y}',
    '@layer a , b;\n@layer a { }': '@layer a,b;@layer a{}',
    '@keyframes k { from { top: 0 } 50.5% { top: 1px } }':
        '@keyframes k{from{top:0}50.5%{top:1px}}',
    '@font-face { font-family: "A"; src: url(a.woff2) format("woff2") }':
        '@font-face{font-family:"A";src:url(a.woff2) format("woff2")}',
    // Nesting.
    'a { x: y; &:hover { x: z } b & { x: w } }': 'a{x:y;&:hover{x:z}b &{x:w}}',
    // Nothing in it, nothing left.
    'a { } b { x: y } c { /* x */ }': 'b{x:y}',
    'a { x: y;; ; z: w }': 'a{x:y;z:w}',
    // Only an exact repetition is redundant.
    'a { color: red; color: blue; color: red }': 'a{color:blue;color:red}',
    'a { display: -webkit-box; display: flex }':
        'a{display:-webkit-box;display:flex}',
    'a { x: y !important; x: y }': 'a{x:y!important;x:y}',
    'a { x: y } a { x: y }': 'a{x:y}a{x:y}',
    // Not understood, not touched.
    'a { x: y': 'a { x: y',
    'a { x: y } }': 'a { x: y } }',
    'a { x: (y } b { x: y }': 'a { x: (y } b { x: y }',
    '': '',
  };
  cases.forEach((css, expected) {
    final once = minifyCss(css);
    _equal('minify: $css', once, expected);
    _equal('twice: $css', minifyCss(once), once);
  });
}

void _cssUrls() {
  String? replace(String url) => url == '/a.png' ? '/a.1.png' : null;
  const cases = {
    'a { b: url(/a.png) }': 'a { b: url("/a.1.png") }',
    'a { b: url( "/a.png" ), url(/b.png) }':
        'a { b: url("/a.1.png"), url(/b.png) }',
    "@import '/a.png'; a { b: '/a.png' }":
        "@import \"/a.1.png\"; a { b: '/a.png' }",
    '/* url(/a.png) */ a { b: "url(/a.png)" }':
        '/* url(/a.png) */ a { b: "url(/a.png)" }',
  };
  cases.forEach(
    (css, expected) =>
        _equal('urls: $css', rewriteCssUrls(css, replace), expected),
  );
}

final _assets = AssetManifest(const {
  '/logo.svg': '/logo.1a.svg',
  '/css/site.css': '/css/site.2b.css',
  '/big.png': '/big.3c.png',
});

void _manifest() {
  _equal(
    'hashed path',
    AssetManifest.hashedPath('/css/site.min.css', '2b'),
    '/css/site.min.2b.css',
  );
  _equal('no extension', AssetManifest.hashedPath('/a.b/c', '1'), '/a.b/c.1');
  _equal('dot file', AssetManifest.hashedPath('/.x', '1'), '/.x.1');
  _equal('original', _assets.originalOf('/logo.1a.svg'), '/logo.svg');
  _equal('not one', _assets.originalOf('/logo.svg'), null);
  const urls = {
    '/logo.svg': '/logo.1a.svg',
    '/logo.svg#dark': '/logo.1a.svg#dark',
    '/logo.svg?v=1': '/logo.1a.svg?v=1',
    '/other.svg': '/other.svg',
    'logo.svg': 'logo.svg',
    '//cdn/logo.svg': '//cdn/logo.svg',
    'https://x/logo.svg': 'https://x/logo.svg',
  };
  urls.forEach((url, expected) => _equal(url, _assets.urlOf(url), expected));
  _equal(
    'srcset',
    _assets.rewriteAttribute('img', 'srcset', '/logo.svg 1x, /big.png 2x'),
    '/logo.1a.svg 1x, /big.3c.png 2x',
  );
}

void _html() {
  const cases = {
    '<img src="/logo.svg">': '<img src="/logo.1a.svg">',
    "<IMG alt=x SRC = '/logo.svg' />": '<IMG alt=x SRC="/logo.1a.svg" />',
    '<link rel="stylesheet" href=/css/site.css>':
        '<link rel="stylesheet" href="/css/site.2b.css">',
    '<link rel=canonical href="/logo.svg"><a href="/logo.svg">x</a>':
        '<link rel=canonical href="/logo.svg"><a href="/logo.svg">x</a>',
    '<!-- <img src="/logo.svg"> -->/logo.svg':
        '<!-- <img src="/logo.svg"> -->/logo.svg',
    '<script>"<img src=\'/logo.svg\'>"</script><img src="/logo.svg">':
        '<script>"<img src=\'/logo.svg\'>"</script><img src="/logo.1a.svg">',
    '<style>a{b:url(/big.png)}</style>':
        '<style>a{b:url("/big.3c.png")}</style>',
    '<p style="background:url(/big.png)">a < b</p>':
        "<p style='background:url(\"/big.3c.png\")'>a < b</p>",
    '<use xlink:href="/logo.svg#a"/>': '<use xlink:href="/logo.1a.svg#a"/>',
  };
  cases.forEach(
    (html, expected) =>
        _equal(html, rewriteHtmlAssets(html, _assets), expected),
  );
}

void _rendered() {
  const source = '''
import './part.css';
const box = css`background: url(/big.png)`;
function Page({ photo }) { return <main class={box}>
  <link rel="stylesheet" href="/css/site.css" />
  <img src="/logo.svg" srcSet="/logo.svg 1x" />
  <img src={photo} />
  <a href="/logo.svg">file</a>
  <i style={{ backgroundImage: 'url(/logo.svg)' }}>{asset('/big.png')}</i>
</main>; }
export default Page;''';
  final folder = Directory.systemTemp.createTempSync('lahg_assets_');
  try {
    File('${folder.path}/part.css')
        .writeAsStringSync('b { background: url(/big.png) }');
    File('${folder.path}/page.lah').writeAsStringSync(source);
    String render(LahgRuntime runtime) {
      final result = runtime.renderModuleResult(
        'page.lah',
        props: const {'photo': '/big.png'},
      );
      return '${result.html}\n${result.css}';
    }

    final plain = render(LahgRuntime(root: folder));
    final hashed = render(LahgRuntime(root: folder, assets: _assets));
    _equal('nothing without a manifest', plain.contains('.1a.'), false);
    _equal(
      'every loaded address, and only those',
      hashed,
      plain
          .replaceAll('"/css/site.css"', '"/css/site.2b.css"')
          .replaceAll('"/logo.svg 1x"', '"/logo.1a.svg 1x"')
          .replaceAll('src="/logo.svg"', 'src="/logo.1a.svg"')
          .replaceAll('src="/big.png"', 'src="/big.3c.png"')
          .replaceAll('url(/logo.svg)', 'url(&quot;/logo.1a.svg&quot;)')
          .replaceAll('url(/big.png)', 'url("/big.3c.png")')
          .replaceAll('>/big.png<', '>/big.3c.png<'),
    );
  } finally {
    folder.deleteSync(recursive: true);
  }
}
