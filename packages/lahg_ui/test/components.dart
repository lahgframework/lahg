import 'package:lahg_testing/lahg_testing.dart';

const _primitives = {
  'Badge': 'badge',
  'Button': 'button',
  'Card': 'card',
  'Checkbox': 'checkbox',
  'Dialog': 'dialog',
  'Input': 'input',
  'Label': 'label',
  'Radio': 'radio',
  'Select': 'select',
  'Spinner': 'spinner',
  'Textarea': 'textarea',
};

const _composites = {
  'AlertDialog': 'alert-dialog',
  'Carousel': 'carousel',
  'CodeBlock': 'code-block',
  'Combobox': 'combobox',
  'ConfirmButton': 'confirm-button',
  'ConfirmDialog': 'confirm-dialog',
  'Countdown': 'countdown',
  'Counter': 'counter',
  'DropdownField': 'dropdown-field',
  'FormField': 'form-field',
  'LoginForm': 'login-form',
  'Menu': 'menu',
  'Pagination': 'pagination',
  'Parallax': 'parallax',
  'PasswordField': 'password-field',
  'Reveal': 'reveal',
  'SearchField': 'search-field',
  'SortableList': 'sortable-list',
  'Tabs': 'tabs',
  'Toast': 'toast',
  'Tooltip': 'tooltip',
};

/// A page showing [jsx], with those components imported that it mentions, and
/// [state] (`text: "'a'"`) as `text` and `setText`.
String page(String jsx, {Map<String, String> state = const {}}) {
  final imports = [
    for (final MapEntry(:key, :value) in _primitives.entries)
      if (jsx.contains('<$key'))
        "import $key from 'package:lahg_ui/primitives/$value.lah';",
    for (final MapEntry(:key, :value) in _composites.entries)
      if (jsx.contains('<$key'))
        "import $key from 'package:lahg_ui/composites/$value.lah';",
  ];
  final hooks = [
    for (final MapEntry(:key, :value) in state.entries)
      'const [$key, set${key[0].toUpperCase()}${key.substring(1)}] = '
          'useState($value);',
  ];
  return '''
${imports.join('\n')}
function Page(props, cycle) {
  ${hooks.join('\n  ')}
  return <main>$jsx</main>;
}
export default Page;
''';
}

Rendered show(
  String jsx, {
  Map<String, String> state = const {},
  Map<String, Object?> props = const {},
}) => renderComponent(page(jsx, state: state), props: props);
