/// Static analysis of `.lah` modules, without rendering them:
/// diagnostics, import graph, name resolution, completion and formatting.
///
/// Everything is derived from the lexer, parser and import resolver of
/// `package:lahg_compiler`, so tools agree with what the server will run.
library;

export 'src/completion.dart';
export 'src/explain.dart' show Explanation, explanationAt;
export 'src/foreign.dart' show foreignFile, ownScripts;
export 'src/format.dart';
export 'src/imports.dart' show TextInsert;
export 'src/module.dart';
export 'src/project.dart';
