/// One parsed module: its names, where they are declared and who uses them.
library;

import 'package:lahg_compiler/lahg_compiler.dart';

/// What a [Declaration] introduces.
enum DeclarationKind { import, function, variable, parameter }

/// A name introduced in a module.
class Declaration {
  Declaration(this.name, this.kind, this.span, {this.import, this.exported});

  final String name;
  final DeclarationKind kind;

  /// Where the name is written.
  final SourceSpan? span;

  /// The statement that imports it, for [DeclarationKind.import].
  final ImportStatement? import;

  /// The name it has in the imported module; `null` for a default import.
  final String? exported;

  /// Whether anything in the module refers to it.
  bool used = false;
}

/// A region of a module with its own names.
class LexicalScope {
  LexicalScope(this.parent, this.span);

  final LexicalScope? parent;

  /// The code the names are visible in; `null` for the module scope.
  final SourceSpan? span;

  final Map<String, Declaration> declarations = {};

  Declaration? lookup(String name) =>
      declarations[name] ?? parent?.lookup(name);
}

/// A use of a name.
class Reference {
  const Reference(this.name, this.span, this.declaration, {this.live = false});

  final String name;
  final SourceSpan span;

  /// What the name refers to, or `null` when the module does not declare it.
  final Declaration? declaration;

  /// Whether the use is in an event handler or an effect. That code belongs
  /// to the browser, where other names exist (`event`, `document`).
  final bool live;
}

/// The names of one module, resolved.
class ModuleNames {
  ModuleNames(this.statements) {
    _collect(statements, module);
    statements.forEach(_statement);
  }

  final List<Statement> statements;

  /// The names every function of the module sees, and other modules import.
  final LexicalScope module = LexicalScope(null, null);

  final List<LexicalScope> scopes = [];
  final List<Reference> references = [];

  /// Every `<script>` written in the module.
  final List<JsxElementNode> scripts = [];

  /// Every attribute of an HTML element whose text is a script: `onclick="…"`,
  /// `href="javascript:…"`.
  final List<JsxNameAttribute> scriptAttributes = [];

  /// Every attribute of an HTML element that is one of [lostAttributes].
  final List<JsxNameAttribute> lost = [];

  /// Every element written in the module, with what its tag refers to: `null`
  /// for an HTML element, and for a name nobody declares.
  final List<(JsxElementNode, Declaration?)> elements = [];

  /// Every server function that is named in a text of its own, as in
  /// `cycle.query('tasks.list')`.
  final List<(String, SourceSpan)> functions = [];

  /// Every address of the site that is, as in `<a href="/about">`.
  final List<(String, SourceSpan)> addresses = [];

  /// Attributes that other frameworks have and browsers do not know, with the
  /// one that does it here.
  static const lostAttributes = {
    'defaultValue': 'value',
    'defaultChecked': 'checked',
  };

  Iterable<ImportStatement> get imports =>
      statements.whereType<ImportStatement>();

  /// The reference written at [offset], if any.
  Reference? referenceAt(int offset) =>
      references.where((r) => _within(r.span, offset)).firstOrNull;

  /// The declaration written at [offset], if any.
  Declaration? declarationAt(int offset) => [module, ...scopes]
      .expand((scope) => scope.declarations.values)
      .where((d) => d.span != null && _within(d.span!, offset))
      .firstOrNull;

  /// Every name visible at [offset], innermost declaration first.
  Map<String, Declaration> visibleAt(int offset) {
    final visible = <String, Declaration>{};
    final around = scopes.where((s) => _within(s.span!, offset)).toList()
      ..sort((a, b) => a.span!.length.compareTo(b.span!.length));
    for (final scope in [...around, module]) {
      scope.declarations.forEach((k, v) => visible.putIfAbsent(k, () => v));
    }
    return visible;
  }

  static bool _within(SourceSpan span, int offset) =>
      span.start.offset <= offset && offset <= span.end.offset;

  // -------------------------------------------------------------------------
  // Resolution
  // -------------------------------------------------------------------------

  late LexicalScope _scope = module;
  bool _live = false;

  /// Declares what [statements] introduce in [scope]: a function may use a
  /// name that is declared further down.
  void _collect(List<Statement> statements, LexicalScope scope) {
    void declare(
      String name,
      DeclarationKind kind,
      SourceSpan? span, {
      ImportStatement? import,
      String? exported,
    }) => scope.declarations.putIfAbsent(
      name,
      () => Declaration(name, kind, span, import: import, exported: exported),
    );

    for (final statement in statements) {
      switch (statement) {
        case ImportStatement(:final defaultName, :final named):
          if (defaultName != null) {
            declare(
              defaultName,
              DeclarationKind.import,
              statement.defaultNameSpan,
              import: statement,
            );
          }
          named.forEach(
            (local, exported) => declare(
              local,
              DeclarationKind.import,
              statement.namedSpans[local],
              import: statement,
              exported: exported,
            ),
          );
        case FunctionDeclaration(:final name, :final nameSpan):
          declare(name, DeclarationKind.function, nameSpan);
        case VariableDeclaration(
          :final name,
          :final nameSpan,
          :final pattern,
          :final initializer,
        ):
          if (name != null) {
            declare(
              name,
              initializer is ArrowFunctionExpression
                  ? DeclarationKind.function
                  : DeclarationKind.variable,
              nameSpan,
            );
          }
          for (final binding in pattern ?? const <Binding>[]) {
            declare(binding.name, DeclarationKind.variable, binding.span);
          }
        default:
      }
    }
  }

  /// Runs [body] in a scope of its own that covers [span].
  void _nested(SourceSpan? span, void Function(LexicalScope scope) body) {
    final outer = _scope;
    _scope = LexicalScope(outer, span);
    if (span != null) scopes.add(_scope);
    body(_scope);
    _scope = outer;
  }

  void _block(List<Statement> statements, SourceSpan? span) =>
      _nested(span, (scope) {
        _collect(statements, scope);
        statements.forEach(_statement);
      });

  void _function(List<Param> params, Object body, SourceSpan? span) =>
      _nested(span, (scope) {
        for (final param in params) {
          scope.declarations[param.name] = Declaration(
            param.name,
            DeclarationKind.parameter,
            param.span,
          );
          _expression(param.defaultValue);
        }
        if (body is Expression) return _expression(body);
        body as List<Statement>;
        _collect(body, scope);
        body.forEach(_statement);
      });

  void _statement(Statement statement) {
    switch (statement) {
      case ImportStatement() || BreakStatement() || ContinueStatement():
        break;
      case FunctionDeclaration(:final params, :final body, :final span):
        _function(params, body, span);
      case VariableDeclaration(:final pattern, :final initializer):
        _expression(initializer);
        for (final binding in pattern ?? const <Binding>[]) {
          _expression(binding.defaultValue);
        }
      case ReturnStatement(:final expression):
        _expression(expression);
      case IfStatement(:final condition, :final thenBranch, :final elseBranch):
        _expression(condition);
        thenBranch.forEach(_statement);
        elseBranch?.forEach(_statement);
      case ForStatement(
        :final init,
        :final condition,
        :final update,
        :final body,
        :final span,
      ):
        _nested(span, (scope) {
          if (init != null) {
            _collect([init], scope);
            _statement(init);
          }
          _expression(condition);
          _expression(update);
          body.forEach(_statement);
        });
      case ForInOfStatement(:final iterable, :final body, :final span):
        _expression(iterable);
        _nested(span, (scope) {
          scope.declarations[statement.name] = Declaration(
            statement.name,
            DeclarationKind.variable,
            statement.nameSpan,
          );
          body.forEach(_statement);
        });
      case WhileStatement(:final condition, :final body):
      case DoWhileStatement(:final condition, :final body):
        _expression(condition);
        body.forEach(_statement);
      case TryStatement(
        :final body,
        :final catchParam,
        :final catchBody,
        :final finallyBody,
        :final span,
      ):
        _block(body, null);
        if (catchBody != null) {
          _nested(span, (scope) {
            if (catchParam != null) {
              scope.declarations[catchParam] = Declaration(
                catchParam,
                DeclarationKind.variable,
                statement.catchParamSpan,
              );
            }
            _collect(catchBody, scope);
            catchBody.forEach(_statement);
          });
        }
        if (finallyBody != null) _block(finallyBody, null);
      case BlockStatement(:final statements, :final span):
        _block(statements, span);
      case ExpressionStatement(:final expression):
      case ExportDefaultStatement(:final expression):
      case ThrowStatement(:final expression):
        _expression(expression);
    }
  }

  static const _effects = {
    'useEffect',
    'useLayoutEffect',
    'useInsertionEffect',
    'effect',
  };

  void _expression(Expression? expression) {
    switch (expression) {
      case null || LiteralExpression():
        break;
      case IdentifierExpression(:final name, :final span):
        _refer(name, span);
      case MemberExpression(:final object, :final property, :final computed):
        _expression(object);
        if (computed) _expression(property);
      case CallExpression(:final callee, :final arguments):
        _named(callee, arguments, expression.span);
        _expression(callee);
        final name = switch (callee) {
          IdentifierExpression(:final name) => name,
          MemberExpression(property: LiteralExpression(:final value)) => value,
          _ => null,
        };
        _inBrowser(
          _effects.contains(name),
          () => arguments.forEach(_expression),
        );
      case AssignmentExpression(:final target, :final value):
        _expression(value);
        // Assigning to an unknown name creates it.
        if (target case IdentifierExpression(:final name, :final span)
            when _scope.lookup(name) == null) {
          _scope.declarations[name] = Declaration(
            name,
            DeclarationKind.variable,
            span,
          );
        } else {
          _expression(target);
        }
      case UpdateExpression(:final target):
      case SpreadExpression(:final target):
        _expression(target);
      case BinaryExpression(:final left, :final right):
      case LogicalExpression(:final left, :final right):
        _expression(left);
        _expression(right);
      case UnaryExpression(:final operand):
        _expression(operand);
      case ConditionalExpression(
        :final condition,
        :final consequent,
        :final alternate,
      ):
        _expression(condition);
        _expression(consequent);
        _expression(alternate);
      case ObjectExpression(:final properties):
        properties.values.forEach(_expression);
      case ComputedPropertyExpression(:final key, :final value):
        _expression(key);
        _expression(value);
      case ObjectWithSpreads(:final object, :final spreads):
        _expression(object);
        spreads.forEach(_expression);
      case ArrayExpression(:final elements):
        elements.forEach(_expression);
      case ArrowFunctionExpression(:final params, :final body, :final span):
        _function(params, body, span);
      case TemplateExpression(:final parts):
        parts.whereType<Expression>().forEach(_expression);
      case JsxExpression(:final element):
        _node(element);
    }
  }

  /// Notes what a call of [callee] names.
  void _named(Expression callee, List<Expression> arguments, SourceSpan? span) {
    final first = arguments.firstOrNull;
    var isCall = false;
    switch (callee) {
      case IdentifierExpression(name: 'rpc') when _scope.lookup('rpc') == null:
        isCall = true;
      case MemberExpression(
        object: IdentifierExpression(name: 'cycle'),
        property: LiteralExpression(value: 'query' || 'action'),
      ):
        isCall = true;
      case MemberExpression(
        object: MemberExpression(
          object: IdentifierExpression(name: 'cycle'),
          property: LiteralExpression(value: 'navigator'),
        ),
        property: LiteralExpression(value: 'to' || 'replace'),
      ):
        _address(first);
      case MemberExpression(
            object: CallExpression(
              callee: IdentifierExpression(name: 'service'),
              arguments: [LiteralExpression(value: final String group)],
            ),
            property: LiteralExpression(value: final String method),
          )
          when span != null && _scope.lookup('service') == null:
        functions.add(('$group.$method', span));
      default:
    }
    if (!isCall) return;
    _functionName(first);
    for (final options in arguments.skip(1)) {
      if (options is! ObjectExpression) continue;
      if (options.properties['open'] case final page?
          when callee is MemberExpression) {
        _address(page);
      }
      switch (options.properties['reload']) {
        case ArrayExpression(:final elements):
          elements.forEach(_functionName);
        case final one:
          _functionName(one);
      }
    }
  }

  void _functionName(Expression? name) {
    if (name case LiteralExpression(value: final String name, :final span?)) {
      functions.add((name, span));
    }
  }

  void _address(Expression? address) {
    if (address case LiteralExpression(value: final String text, :final span?)
        when text.startsWith('/') && !text.startsWith('//')) {
      addresses.add((text, span));
    }
  }

  void _node(JsxNode node) {
    switch (node) {
      case JsxTextNode():
      case JsxStaticNode():
        break;
      case JsxExpressionContainerNode(:final expression):
        _expression(expression);
      case JsxFragmentNode(:final children):
        children.forEach(_node);
      case JsxElementNode(:final name, :final attributes, :final children):
        if (name.toLowerCase() == 'script') scripts.add(node);
        if (isComponent(name)) {
          final first = name.split('.').first;
          // `<Theme.Provider>` is not what `Theme` is.
          elements.add((node, first == name ? _scope.lookup(name) : null));
          final at = node.nameSpan;
          _refer(
            first,
            at == null || first == name
                ? at
                : SourceSpan(
                    start: at.start,
                    end: SourceLocation(
                      line: at.start.line,
                      column: at.start.column + first.length,
                      offset: at.start.offset + first.length,
                    ),
                    file: at.file,
                  ),
          );
        }
        if (!isComponent(name)) elements.add((node, null));
        for (final attribute in attributes) {
          switch (attribute) {
            case JsxNameAttribute(:final name, :final value):
              if (value case LiteralExpression(value: final String text)
                  when !isComponent(node.name) &&
                      (RegExp(
                            '^on[a-z]',
                            caseSensitive: false,
                          ).hasMatch(name) ||
                          RegExp(
                            r'^\s*javascript:',
                            caseSensitive: false,
                          ).hasMatch(text))) {
                scriptAttributes.add(attribute);
              }
              if (name == 'href' && node.name != 'link' ||
                  name == 'action' ||
                  name == 'formAction') {
                _address(value);
              }
              if (lostAttributes.containsKey(name) && !isComponent(node.name)) {
                lost.add(attribute);
              }
              _inBrowser(
                RegExp('^on[A-Z]').hasMatch(name),
                () => _expression(value),
              );
            case JsxSpreadAttributeNode(:final expression):
              _expression(expression);
          }
        }
        children.forEach(_node);
    }
  }

  void _inBrowser(bool live, void Function() body) {
    final before = _live;
    _live = before || live;
    body();
    _live = before;
  }

  void _refer(String name, SourceSpan? span) {
    final declaration = _scope.lookup(name)?..used = true;
    if (span != null) {
      references.add(Reference(name, span, declaration, live: _live));
    }
  }

  /// Whether the tag [name] is a component rather than an HTML element: the
  /// rule the renderer applies.
  static bool isComponent(String name) =>
      name.contains('.') || RegExp('^[A-Z]').hasMatch(name);
}
