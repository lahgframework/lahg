/// What an element or a component cannot do without, and what else it takes.
library;

import 'package:lahg_compiler/lahg_compiler.dart';

import 'completion.dart';
import 'module.dart';
import 'project.dart';

/// Something a tag has to have: one of [names] is enough, and the first is
/// the one to propose.
class Need {
  const Need(this.names);

  /// Attributes, or `children` for what stands between the tags.
  final List<String> names;

  bool metBy(Set<String> given) => names.any(given.contains);

  /// [names] in words, for a message.
  @override
  String toString() => [
    for (final name in names)
      name == _children ? 'something between its tags' : '"$name"',
  ].join(' or ');
}

const _children = 'children';

/// One prop that a component takes.
class Prop {
  const Prop(
    this.name, {
    this.isText = false,
    this.values = const [],
    this.defaultText,
  });

  final String name;

  /// Whether it is usually a text, to be written in quotes.
  final bool isText;

  /// What it may be, if that is a list of texts.
  final List<String> values;

  /// The code of what it is when it is not given.
  final String? defaultText;
}

/// What a component says about its props.
class ComponentProps {
  const ComponentProps(this.props, this.needs, {this.isOpen = true});

  /// Whether it may take more than [props]: with `...rest`, or without names
  /// for what it is given.
  final bool isOpen;

  /// The props it names, without `children` and `...rest`.
  final List<Prop> props;

  final List<Need> needs;
}

/// What is usually a text, in every component.
final _texts = RegExp(r'^(label|title|name|id|text|aria-.+)$');

/// Reads the component that [declaration], made in the module at [path],
/// stands for; `null` when that is no function whose code is there.
///
/// What it needs is what it asks for before anything else, with the functions
/// of `package:lahg_ui/utilities/check.lah`, or others of the same names:
///
/// ```jsx
/// function Price({ amount, currency = 'IDR' }) {
///   required('Price', 'amount', amount);
///   oneOf('Price', 'currency', currency, ['IDR', 'USD']);
/// ```
///
/// A prop without a default is not taken for a needed one: most are not.
ComponentProps? propsOf(
  LahgProject project,
  String path,
  Declaration? declaration,
) {
  if (declaration == null) return null;
  final target = definitionOf(project, path, declaration);
  final module = project.module(target.path);
  final names = module?.names;
  if (names == null) return null;
  for (final statement in names.statements) {
    final (params, body) = switch (statement) {
      FunctionDeclaration(:final name, :final params, :final body)
          when name == target.name =>
        (params, body),
      VariableDeclaration(
        :final name,
        initializer: ArrowFunctionExpression(:final params, :final body),
      )
          when name == target.name =>
        (params, body is List<Statement> ? body : const <Statement>[]),
      _ => (null, const <Statement>[]),
    };
    if (params != null) return _read(names, module!.text, params, body);
  }
  return null;
}

ComponentProps _read(
  ModuleNames module,
  String text,
  List<Param> params,
  List<Statement> body,
) {
  final taken = {
    for (final param in params)
      if (param.argIndex == 0 && param.binding?.key != null)
        param.binding!.key!: param,
  };
  final needs = <Need>[];
  final values = <String, List<String>>{};
  // Only what is asked for in every case: an `if` has its reasons.
  for (final statement in body) {
    if (statement case ExpressionStatement(
      expression: CallExpression(
        callee: IdentifierExpression(name: final called),
        :final arguments,
      ),
    )) {
      final declared = module.module.declarations[called];
      switch ((declared?.exported ?? called, arguments)) {
        case (
          'required' || 'expected',
          [_, LiteralExpression(value: final String prop), _],
        ):
          final either = prop.split(' or ');
          if (either.every(
            (name) => taken.containsKey(name) || name.startsWith('aria-'),
          )) {
            needs.add(Need(either));
          } else if (arguments[2] case IdentifierExpression(:final name)
              when taken.containsKey(name)) {
            needs.add(Need([name])); // 'the code' for `children`
          }
        case ('named', [_, final children, _]):
          needs.add(
            Need([
              if (children is IdentifierExpression) _children,
              'aria-label',
              'aria-labelledby',
              if (!taken.containsKey('title')) 'title',
            ]),
          );
        case (
          'oneOf',
          [_, LiteralExpression(value: final String prop), _, final allowed],
        ):
          values[prop] = _textsOf(module, allowed);
      }
    }
  }
  return ComponentProps(
    [
      for (final MapEntry(key: name, value: param) in taken.entries)
        if (name != _children)
          Prop(
            name,
            isText:
                _texts.hasMatch(name) ||
                values.containsKey(name) ||
                _defaultOf(param) is String,
            values: values[name] ?? const [],
            defaultText: switch ((param.binding?.defaultValue ??
                    param.defaultValue)
                ?.span) {
              final span? when span.end.offset <= text.length => text.substring(
                span.start.offset,
                span.end.offset,
              ),
              _ => null,
            },
          ),
    ],
    needs,
    isOpen: taken.isEmpty || params.any(_takesMore),
  );
}

/// Whether [param] has props that are not named: `props`, or `...rest`.
bool _takesMore(Param param) =>
    param.argIndex == 0 && (param.rest || param.binding?.key == null);

Object? _defaultOf(Param param) =>
    switch (param.binding?.defaultValue ?? param.defaultValue) {
      LiteralExpression(:final value) => value,
      _ => null,
    };

/// The texts in [list], which may be a constant of [module].
List<String> _textsOf(ModuleNames module, Expression list) {
  var found = list;
  if (found case IdentifierExpression(:final name)) {
    for (final statement in module.statements) {
      if (statement
          case VariableDeclaration(name: final declared, :final initializer)
          when declared == name) {
        found = initializer;
      }
    }
  }
  return [
    if (found case ArrayExpression(:final elements))
      for (final element in elements)
        if (element case LiteralExpression(value: final String text)) text,
  ];
}

/// What browsers or people who cannot see the page do not get along without,
/// of the HTML element [tag].
List<Need> needsOf(String tag) => switch (tag) {
  'img' => const [
    Need(['src', 'srcSet']),
    Need(['alt']),
  ],
  _ => const [],
};

/// What [element] is given, `children` included; `null` when it may be given
/// more than is written there, with `{...rest}`.
Set<String>? givenTo(JsxElementNode element) {
  final given = <String>{
    if (element.children.any(
      (child) => switch (child) {
        JsxTextNode(:final text) => text.trim().isNotEmpty,
        JsxExpressionContainerNode(:final expression) => expression != null,
        _ => true,
      },
    ))
      _children,
  };
  for (final attribute in element.attributes) {
    switch (attribute) {
      case JsxSpreadAttributeNode():
        return null;
      case JsxNameAttribute(:final name):
        // HTML does not care about capitals, and both are written.
        given.add(name == 'srcset' ? 'srcSet' : name);
    }
  }
  return given;
}
