/// The passes that run over a module between parsing and evaluation.
library;

import '../jsx/ast.dart';
import 'constant_folding.dart';
import 'dead_code.dart';
import 'static_markup.dart';

/// Runs the optimizer over the statements of one module.
///
/// Every pass keeps what the module does: what it renders, what it exports,
/// in which order effects happen and which errors are reported where. Passes
/// are independent of each other and of other modules, so a module's result
/// depends on its own source only.
///
/// 1. [ConstantFolding] exposes literal conditions,
/// 2. [DeadCodeElimination] drops what they rule out,
/// 3. [StaticMarkup] writes down the HTML of what is left and constant.
List<Statement> optimizeModule(
  List<Statement> statements, {
  required StaticMarkup staticMarkup,
}) => staticMarkup.statements(
  DeadCodeElimination.run(const ConstantFolding().statements(statements)),
);
