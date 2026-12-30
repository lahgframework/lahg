/// lahg_compiler — the lahg compiler: translates `.lah` source modules into
/// the target artefacts a browser renders (HTML document + CSS + island
/// state), following the classic compiler pipeline:
///
/// 1. **front-end** — `src/jsx/{lexer,parser,ast}` tokenises and parses the
///    JSX-identical `.lah` syntax into an AST;
/// 2. **middle-end** — `src/jsx/interpreter.dart` evaluates the module
///    (scope, hooks, islands, expressions) in `LahgRuntime`;
/// 3. **back-end (codegen)** — the same evaluator emits the target: HTML
///    with escaping, the declarative `data-lahg-*` instructions the browser
///    runtime executes, collected CSS and serialised island state;
/// 4. **assembly** — `src/page.dart` wraps the result in a complete
///    document (generated skeleton, `<title>/<meta>/<link>` hoisting,
///    `<style>` injection).
///
/// A `.lah` file is a plain JSX module — **identical syntax to `.jsx`** —
/// that additionally acts as a route entry point. It contains no HTML
/// skeleton:
///
/// ```lahg
/// function Login() {
///   return <main style={styles.page}>...</main>;
/// }
///
/// export default Login;
/// ```
///
/// When rendered as a page its default export is wrapped in a generated
/// document (`<!DOCTYPE html>`, `<html>`, `<head>`, `<body>`); when the same
/// file is imported by another module it behaves like any other component,
/// so pages stay composable.
///
/// The browser half of the framework lives in `package:lahg_render`, which
/// executes the `data-lahg-*` contract this package emits.
library;

export 'src/assets/asset_manifest.dart' show AssetManifest;
export 'src/compiler.dart';
export 'src/compiler/compiler_options.dart';
export 'src/css/css_minifier.dart' show minifyCss, rewriteCssUrls;
export 'src/css/css_rules.dart' hide styleElement;
export 'src/diagnostics/diagnose.dart';
export 'src/diagnostics/diagnostic.dart';
export 'src/html/html_assets.dart' show rewriteHtmlAssets;
export 'src/html/html_document.dart';
export 'src/jsx/ast.dart';
export 'src/jsx/interpreter.dart'
    show
        BoundJsx,
        ChildrenValue,
        CssTag,
        Evaluator,
        FunctionClosure,
        LahgException,
        LahgFunction,
        LahgModule,
        LahgRuntime,
        ModuleRejected,
        Scope,
        escapeHtml,
        sourceSpanOf;
export 'src/jsx/lexer.dart' show Lexer, LexerException, Token, TokenType;
export 'src/jsx/parser.dart' show Parser, ParseException;
export 'src/jsx/print.dart' show printExpression;
export 'src/module_graph.dart' show ModuleGraph;
export 'src/module_metadata.dart' show DeclaredRoute, ModuleMetadata;
export 'src/optimizer/constant_folding.dart' show ConstantFolding;
export 'src/optimizer/dead_code.dart' show DeadCodeElimination;
export 'src/optimizer/optimizer.dart' show optimizeModule;
export 'src/optimizer/static_markup.dart' show StaticMarkup;
export 'src/optimizer/tree_shaking.dart' show ShakenModules, shakeModules;
export 'src/optimizer/rewriter.dart'
    show AstRewriter, childrenOf, referencedNames;
export 'src/packages/package_config.dart';
export 'src/page.dart';
export 'src/plugins/build_plugin.dart';
export 'src/plugins/compiler_plugin.dart';
export 'src/plugins/source_editor.dart';
export 'src/render/deferred.dart' show Deferred;
export 'src/render/render_context.dart'
    show
        ActionBinding,
        Context,
        CycleAction,
        CycleNavigator,
        CycleQuery,
        CycleRef,
        CycleServiceStub,
        CycleState,
        CycleUseException,
        HookSlot,
        InstanceFrame,
        Island,
        RenderContext,
        SharedState,
        StateCell,
        UICycle;
export 'src/render/render_result.dart' show RenderResult;
export 'src/rendering/hydration_serializer.dart';
export 'src/shared/source_location.dart';

/// Version of this package, mirrored in `pubspec.yaml` and the CHANGELOG so
/// a dependency's behaviour can be traced to the exact release that
/// introduced it.
const String lahgCompilerVersion = '1.8.0';
