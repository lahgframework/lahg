import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'components.dart';

Matcher failsWith(String text) => throwsA(
  isA<LahgException>().having((e) => '$e', 'message', contains(text)),
);

void main() {
  test('composites use primitives instead of elements of their own', () {
    final native = RegExp('<(button|select|textarea|dialog|label|h[1-6])[ >]');
    for (final file in Directory('lib/composites').listSync().cast<File>()) {
      final source = file.readAsStringSync();
      expect(native.allMatches(source), isEmpty, reason: file.path);
      for (final input in RegExp('<input [^>]*>').allMatches(source)) {
        expect(input[0], contains('type="hidden"'), reason: file.path);
      }
    }
  });

  test('FormField', () {
    final view = show('''
      <FormField label="Email" name="email" type="email" required={true} hint="Work" error="is taken" value="a@b.c" className="wide" />
      <FormField label="Note" name="note" id="n" multiline={true} value="hi" />
      <FormField label="Plain" name="plain" hint="Hint" />
    ''');
    expect(view, isAccessible);
    final email = view.field('Email');
    expect(email.id, 'email');
    expect(email.classes, {'lahg-control'});
    expect(email.attributes, contains('required'));
    expect(email.attributes['aria-invalid'], 'true');
    expect(email.attributes['aria-describedby'], 'email-hint email-error');
    expect(view.find('#email-hint').text, 'Work');
    expect(view.find('#email-error').text, 'is taken');
    expect(email.parent!.classes, {'lahg-field', 'wide'});
    expect(view.field('Note').localName, 'textarea');
    expect(view.field('Note').id, 'n');
    expect(view.field('Note').attributes, isNot(contains('aria-describedby')));
    expect(view.field('Plain').attributes['aria-describedby'], 'plain-hint');
  });

  test('fields without a label, or anything to refer to, are refused', () {
    expect(() => show('<FormField name="a" />'), failsWith('label is missing'));
    expect(
      () => show('<FormField label="A" />'),
      failsWith('Field "A": id or name is missing'),
    );
    expect(
      () => show('<DropdownField name="a" options={[]} />'),
      failsWith('label is missing'),
    );
  });

  group('CodeBlock', () {
    test('shows code as it is, with a button that copies it', () {
      final view = show(
        '<CodeBlock title="a.dart" language="dart" id="x" className="wide">{props.code}</CodeBlock>',
        props: {'code': 'if (a < b) {\n  c("&amp;");\n}\n'},
      );
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      final code = view.find('#x pre > code');
      expect(code.text, 'if (a < b) {\n  c("&amp;");\n}\n');
      expect(code.classes, {'language-dart'});
      expect(view.find('#x').classes, {'lahg-code', 'wide'});
      expect(view.find('figcaption').text, 'a.dart');
      final button = view.role('button', name: 'Copy a.dart');
      expect(button.attributes, containsPair('data-lahg-copy', 'pre'));
      expect(button.attributes, containsPair('data-lahg-copied', 'Copied'));
      expect(button.parent!.children.first.attributes['role'], 'status');
    });

    test('takes elements that color the code', () {
      final view = show(
        '<CodeBlock language="dart"><span dangerouslySetInnerHTML={{ __html: props.html }} /></CodeBlock>',
        props: {'html': '<i class="k">var</i> a;'},
      );
      expect(view.find('pre .k').text, 'var');
      expect(view.find('figcaption').text, 'dart');
      expect(view.find('pre').text, 'var a;');
    });

    test('has labels of yours, or no button', () {
      final button = show(
        '<CodeBlock copyLabel="Salin" copiedLabel="Tersalin" failedLabel="Gagal">x</CodeBlock>',
      ).role('button', name: 'Salin');
      expect(button.attributes, containsPair('data-lahg-copied', 'Tersalin'));
      expect(button.attributes, containsPair('data-lahg-uncopied', 'Gagal'));

      final plain = show('<CodeBlock copy={false}>x</CodeBlock>');
      expect(plain.html, isNot(contains('data-lahg-copy')));
      expect(plain.html, isNot(contains('<figcaption')));
    });

    test('without code is refused', () {
      expect(
        () => show('<CodeBlock title="a" />'),
        failsWith('CodeBlock: the code is missing'),
      );
    });
  });

  test('DropdownField', () {
    final view = show(
      '<DropdownField label="Size" name="size" value="m" options={["s", "m"]} error="gone" />',
    );
    expect(view, isAccessible);
    expect(view.field('Size').localName, 'select');
    expect(view.find('option[selected]').text, 'm');
    expect(view.field('Size').attributes['aria-describedby'], 'size-error');
  });

  test('PasswordField', () {
    final view = show(
      '<PasswordField shown={shown} onToggle={() => setShown(!shown)} />',
      state: {'shown': 'false'},
    );
    expect(view, isAccessible);
    final field = view.field('Password');
    expect(field.attributes, containsPair('type', 'password'));
    expect(field.attributes, containsPair('autocomplete', 'current-password'));
    final button = view.role('button', name: 'Show password');
    expect(button.classes, contains('lahg-button'));
    expect(button.attributes['aria-pressed'], 'false');
    expect(button.attributes['aria-controls'], 'password');

    final plain = show(
      '<PasswordField label="New" name="new" autocomplete="new-password" />',
    );
    expect(plain.all('button'), isEmpty);
    expect(
      plain.field('New').attributes,
      containsPair('autocomplete', 'new-password'),
    );
  });

  test('SearchField is a form that works without a script', () {
    final view = show(
      '<SearchField label="Search books" action="/books" value="dart" placeholder="Title" />',
    );
    expect(view, isAccessible);
    final form = view.role('search');
    expect(form.attributes, containsPair('method', 'get'));
    expect(form.attributes, containsPair('action', '/books'));
    final field = view.field('Search books');
    expect(field.attributes, containsPair('name', 'q'));
    expect(field.attributes, containsPair('value', 'dart'));
    expect(field.attributes, containsPair('placeholder', 'Title'));
    expect(field.classes, {'lahg-control'});
    final button = view.role('button', name: 'Search');
    expect(button.attributes, containsPair('type', 'submit'));
    expect(button.classes, contains('lahg-button'));
  });

  test('ConfirmDialog and AlertDialog', () {
    final view = show(
      '''
      <h1>Page</h1>
      <ConfirmDialog open={open} title="Sure?" destructive={true} confirmLabel="Delete"
        onConfirm={() => setOpen(false)} onCancel={() => setOpen(false)}>It is gone then.</ConfirmDialog>
      <AlertDialog open={open} title="Done" onClose={() => setOpen(false)}>All of it.</AlertDialog>
      ''',
      state: {'open': 'true'},
    );
    expect(view, isAccessible);
    final [confirm, alert] = view.all('dialog');
    expect(confirm.id, isNot(alert.id));
    expect(accessibleName(confirm), 'Sure?');
    expect(
      view.document
          .getElementById(confirm.attributes['aria-describedby']!)!
          .text,
      'It is gone then.',
    );
    expect(confirm.querySelector('.lahg-card'), isNotNull);
    final [cancel, delete] = confirm.querySelectorAll('button.lahg-button');
    expect(cancel.text, 'Cancel');
    expect(cancel.attributes, contains('autofocus'));
    expect(delete.text, 'Delete');
    expect(delete.classes, contains('lahg-button-destructive'));

    expect(roleOf(alert), 'alertdialog');
    expect(alert.querySelectorAll('button').single.text, 'OK');

    expect(
      () => show('<ConfirmDialog open={true}>Hi</ConfirmDialog>'),
      failsWith('ConfirmDialog: title is missing'),
    );
  });

  group('Pagination', () {
    List<String> shown(int page, int pages) => [
      for (final item in show(
        '<Pagination page={props.page} pages={props.pages} href={(n) => "?p=" + n} />',
        props: {'page': page, 'pages': pages},
      ).all('li'))
        item.text,
    ];

    test('shows the pages around the current one', () {
      List<String> all(String numbers) => [
        'Previous',
        ...numbers.split(' '),
        'Next',
      ];
      expect(shown(1, 1), all('1'));
      expect(shown(1, 2), all('1 2'));
      expect(shown(2, 3), all('1 2 3'));
      expect(shown(1, 9), all('1 2 … 9'));
      expect(shown(3, 9), all('1 2 3 4 … 9'));
      expect(shown(5, 9), all('1 … 4 5 6 … 9'));
      expect(shown(9, 9), all('1 … 8 9'));
      expect(shown(500, 1000000), all('1 … 499 500 501 … 1000000'));
    });

    test('links, and says where one is', () {
      final view = show(
        '<Pagination page={1} pages={3} href={(n) => "/list?page=" + n} />',
      );
      expect(view, isAccessible);
      expect(view.role('navigation', name: 'Pages'), isNotNull);
      expect(
        view.role('link', name: 'Page 1').attributes['aria-current'],
        'page',
      );
      expect(
        view.role('link', name: 'Page 2').attributes['href'],
        '/list?page=2',
      );
      expect(
        view.role('link', name: 'Previous').attributes['aria-disabled'],
        'true',
      );
      expect(view.role('link', name: 'Next').attributes['rel'], 'next');
    });

    test('has to lead somewhere', () {
      expect(
        () => show('<Pagination page={1} pages={3} />'),
        failsWith('href or onPage is missing'),
      );
    });
  });

  test('LoginForm posts without a script', () {
    final view = show(
      '<LoginForm csrfToken="t0ken" next="/account" problem="Wrong password." email="a@b.c" />',
    );
    expect(view, isAccessible);
    final form = view.find('form');
    expect(form.attributes, containsPair('method', 'post'));
    expect(form.attributes, containsPair('action', '/login'));
    expect(view.find('[name=_csrf]').attributes['value'], 't0ken');
    expect(view.find('[name=next]').attributes['value'], '/account');
    expect(view.role('alert').text, 'Wrong password.');
    expect(view.field('Email').attributes['value'], 'a@b.c');
    expect(view.field('Password').attributes, isNot(contains('value')));
    expect(
      view.role('button', name: 'Sign in').attributes,
      containsPair('type', 'submit'),
    );
    expect(show('<LoginForm />').all('[type=hidden], [role=alert]'), isEmpty);
  });
}
