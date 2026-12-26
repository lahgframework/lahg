/// The structured result of a render: markup, CSS, island state and warnings.
library;

import '../css/css_rules.dart' show styleElement;

import '../rendering/hydration_serializer.dart';

/// What a render produced, beyond the markup.
///
/// The string-returning APIs (`renderModule`, `renderJsx`) predate this class
/// and keep their historical behaviour: they write into the runtime's shared
/// CSS registry and discard warnings. The `*Result` APIs isolate everything:
///
/// ```dart
/// final result = runtime.renderModuleResult('app.jsx');
/// result.html;        // markup with islands
/// result.css;         // only the CSS this render collected
/// result.state;       // island id → initial state (JSON-ready)
/// result.warnings;    // things the browser runtime cannot do
/// result.hydration;   // versioned hydration payload (schema v1)
/// ```
class RenderResult {
  const RenderResult({
    required this.html,
    required this.css,
    required this.state,
    required this.warnings,
    this.hydration,
  });

  /// Rendered markup.
  final String html;

  /// Stylesheet body collected by this render alone (`import './x.css'` plus
  /// CSS-in-JS templates), safe to inject as a `<style>` tag.
  final String css;

  /// Initial state of every island the render produced: island id → state.
  final Map<String, Map<String, Object?>> state;

  /// Non-fatal problems (handlers that could not be serialised to the
  /// browser, state values JSON cannot represent, ...).
  final List<String> warnings;

  /// Versioned hydration payload, or `null` when the caller did not build
  /// one. [hydrationOrEmpty] never returns `null`.
  final HydrationPayload? hydration;

  /// The hydration payload, falling back to an empty (version-only)
  /// payload so consumers never special-case `null`.
  HydrationPayload get hydrationOrEmpty =>
      hydration ?? HydrationSerializer.empty();

  /// The `<style>` tag for [css], or `''` when there is none.
  String styleTag() => css.trim().isEmpty ? '' : styleElement(css);

  @override
  String toString() =>
      'RenderResult(html: ${html.length} chars, css: ${css.length} chars, '
      'islands: ${state.length}, warnings: ${warnings.length})';
}
