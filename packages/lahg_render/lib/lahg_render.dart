/// lahg_render - server-side rendering of HTML documents with JSX components.
///
/// The HTML file is the skeleton of the page. Any element that carries a
/// `module="*.jsx"` attribute is filled with the rendered JSX module:
///
/// ```html
/// <div module="app.jsx"></div>
/// ```
///
/// Styling happens inside JSX through `className`, inline style objects and
/// CSS-in-JS (`css` tagged templates, `import './styles.css'`).
library;

export 'src/css/css_rules.dart';
export 'src/html/html_document.dart';
export 'src/jsx/ast.dart';
export 'src/jsx/interpreter.dart'
    show BoundJsx, ChildrenValue, CssTag, Evaluator, FunctionClosure,
        LahgException, LahgFunction, LahgModule, LahgRuntime, Scope, escapeHtml;
export 'src/jsx/lexer.dart' show LexerException;
export 'src/jsx/parser.dart' show ParseException;
