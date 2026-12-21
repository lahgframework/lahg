/// lahg_compiler - assembles complete HTML documents from `.lah` page modules.
///
/// A `.lah` file is a plain JSX module — **identical syntax to `.jsx`** — that
/// additionally acts as a route entry point. It contains no HTML skeleton:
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
/// document (`<!DOCTYPE html>`, `<html>`, `<head>`, `<body>`), `<title>`,
/// `<meta>` and `<link>` elements it renders are hoisted into `<head>`, and
/// collected CSS is injected as a `<style>` tag.
///
/// When the same file is imported by another module it behaves like any other
/// component: no skeleton is added, so pages stay composable and reusable.
library;

export 'src/page.dart';
