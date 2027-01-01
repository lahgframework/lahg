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
      failsWith('FormField "A": name or id is missing'),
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

  test('ConfirmButton', () {
    final view = show('''
      <h1>Page</h1>
      <ConfirmButton size="small" variant="ghost" aria-label="Delete Tea" title="Delete?" details="Tea"
        confirmLabel="Delete" cancelLabel="Keep" destructive={true} onConfirm={() => cycle.window.print()}>x</ConfirmButton>
      ''');
    expect(view, isAccessible);
    final button = view.role('button', name: 'Delete Tea');
    expect(button.classes, contains('lahg-button-ghost'));
    expect(button.attributes, containsPair('aria-haspopup', 'dialog'));
    final dialog = view.all('dialog').single;
    expect(dialog.attributes, isNot(contains('open')));
    expect(accessibleName(dialog), 'Delete?');
    expect(
      [for (final b in dialog.querySelectorAll('button')) b.text],
      ['Keep', 'Delete'],
    );
    expect(
      () => show(
        '<ConfirmButton onConfirm={() => cycle.window.print()}>x</ConfirmButton>',
      ),
      failsWith('title is missing'),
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

  group('what moves the focus and opens', () {
    test('Menu', () {
      final view = show(
        '''
        <Menu label="File" id="file" side="bottom-end" className="wide" size="small" onSelect={setT}
          items={[{ id: 'a', label: 'New' }, { id: 'b', label: 'Gone', disabled: true }, { id: 'c', label: 'Open', href: '/open' }]} />
        <Menu label="More" items={[]}>…</Menu>
        ''',
        state: {'t': "''"},
      );
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      final button = view.role('button', name: 'File');
      expect(button.attributes, containsPair('popovertarget', 'file'));
      expect(button.attributes, containsPair('aria-haspopup', 'menu'));
      expect(button.classes, contains('lahg-button-small'));
      expect(button.parent!.classes, {'lahg-popup-box', 'wide'});
      final menu = view.find('#file');
      expect(roleOf(menu), 'menu');
      expect(accessibleName(menu), 'File');
      final items = menu.querySelectorAll('[role=menuitem]');
      expect(items.map((e) => e.localName), ['button', 'button', 'a']);
      expect(items[1].attributes, contains('disabled'));
      expect(items[2].attributes['href'], '/open');
      expect(view.role('button', name: 'More').text, '…');
      expect(
        () => show('<Menu items={[]} />'),
        failsWith('Menu: label is missing'),
      );
      expect(
        () => show('<Menu label="A" />'),
        failsWith('Menu: items is missing'),
      );
    });

    test('Tooltip', () {
      final view = show(
        '<Tooltip id="why" text="Because"><Button aria-describedby="why">Do</Button></Tooltip>',
      );
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      final tip = view.find('#why');
      expect(roleOf(tip), 'tooltip');
      expect(tip.text, 'Because');
      expect(tip.attributes, containsPair('popover', 'manual'));
      expect(
        () => show('<Tooltip text="A">B</Tooltip>'),
        failsWith('Tooltip: id is missing'),
      );
    });

    test('Toast', () {
      String of(String message) =>
          '<Toast message={$message} tone="success" onClose={() => setT(null)} />';
      final view = show(of('t'), state: {'t': "'Saved'"});
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      final toast = view.find('[role=status] > .lahg-toast-success');
      expect(toast.querySelector('span')!.text, 'Saved');
      expect(view.role('button', name: 'Close'), isNotNull);
      // The place for it is there before it is.
      final none = show(of('t'), state: {'t': 'null'});
      expect(none.find('[role=status]').children.map((e) => e.localName), [
        'template',
      ]);
      expect(
        () => show('<Toast message="A" />'),
        failsWith('Toast: onClose is missing'),
      );
      expect(
        () => show('<Toast message="A" tone="loud" onClose={() => {}} />'),
        failsWith('loud'),
      );
    });

    test('Counter has the whole number for everybody', () {
      for (final (props, text) in [
        ('value={128000} suffix="+"', '128,000+'),
        ('value={0}', '0'),
        ('value={999}', '999'),
        ('value={1000}', '1,000'),
        ('value={1234567.891} decimals={2} prefix="\$"', r'$1,234,567.89'),
        ('value={1234.5} decimals={1} separator="." point=","', '1.234,5'),
        ('value={-1234} prefix="€"', '-€1,234'),
      ]) {
        final view = show('<Counter $props className="big" />');
        expect(view.find('.lahg-counter.big').text, text, reason: props);
        expect(view, isAccessible);
        expect(view.warnings, isEmpty);
      }
      expect(() => show('<Counter />'), failsWith('Counter: value is missing'));
    });

    test('Countdown', () {
      String timeOf(num seconds) =>
          show('<Countdown seconds={$seconds} />')
              .all('[role=timer] b')
              .map((e) => e.text)
              .join(':');
      expect(timeOf(0), '00:00:00:00');
      expect(timeOf(59), '00:00:00:59');
      expect(timeOf(90061), '01:01:01:01');
      expect(timeOf(100 * 86400), '100:00:00:00');
      expect(timeOf(-5), '00:00:00:00');
      final view = show('<Countdown seconds={60} label="Sisa" days="Hari" />');
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      expect(view.role('timer', name: 'Sisa'), isNotNull);
      expect(
        () => show('<Countdown />'),
        failsWith('Countdown: seconds is missing'),
      );
    });

    test('Carousel shows the first slide without a script', () {
      const slides =
          "[{ id: 'a', label: 'Ada', content: <p>One</p> }, "
          "{ id: 'b', content: <p>Two</p> }]";
      final view = show('<Carousel label="Quotes" slides={$slides} />');
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      expect(view.find('.lahg-slide-shown').text, 'One');
      expect(view.all('.lahg-slide[inert]').map((e) => e.text), ['Two']);
      expect(view.role('button', name: 'Ada'), isNotNull);
      expect(view.role('button', name: '2 / 2'), isNotNull);
      expect(view.all('button').map((e) => e.text), isNot(contains('Pause')));
      // One that goes on by itself can be stopped.
      expect(
        show('<Carousel label="Quotes" interval={5000} slides={$slides} />')
            .role('button', name: 'Pause'),
        isNotNull,
      );
      final one = show(
        "<Carousel label='One' slides={[{ id: 1, content: 'x' }]} />",
      );
      expect(one.all('button'), isEmpty);
      expect(
        () => show('<Carousel slides={[]} />'),
        failsWith('Carousel: label is missing'),
      );
    });

    test('Parallax and Reveal leave everything where it is', () {
      final view = show(
        '<Parallax speed={0.2} className="sky" aria-hidden="true" style={{ height: 9 }}>A</Parallax>'
        '<Reveal from="left" id="r">B</Reveal><Reveal>C</Reveal>',
      );
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      final sky = view.find('.lahg-parallax.sky');
      expect(sky.attributes['aria-hidden'], 'true');
      expect(
        sky.attributes['style'],
        allOf(contains('height: 9px'), contains('translate3d(0, 0.0px, 0)')),
      );
      expect(view.find('#r.lahg-reveal-left').text, 'B');
      expect(view.find('.lahg-reveal-below').text, 'C');
      expect(
        () => show('<Reveal from="top">A</Reveal>'),
        failsWith('from is "top", but must be one of below'),
      );
    });

    test('Tabs show their content without a script, too', () {
      final view = show(
        '''
        <Tabs label="Drinks" id="d" selected={t} onSelect={setT} className="wide"
          tabs={[{ id: 'tea', label: 'Tea', content: <b>Leaves</b> }, { id: 'milk', label: 'Milk', content: 'Cows' }]} />
        ''',
        state: {'t': "'milk'"},
      );
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      expect(view.find('#d').classes, {'wide'});
      final tab = view.role('tab', name: 'Milk');
      expect(tab.attributes, containsPair('aria-selected', 'true'));
      expect(tab.attributes, containsPair('tabindex', '0'));
      expect(
        view.role('tab', name: 'Tea').attributes,
        containsPair('tabindex', '-1'),
      );
      expect(view.find('#d-tea').attributes, contains('hidden'));
      expect(view.find('#d-tea b').text, 'Leaves');
      final panel = view.find('#d-milk');
      expect(panel.attributes, isNot(contains('hidden')));
      expect(panel.text, 'Cows');
      expect(accessibleName(panel), 'Milk');
      expect(
        () => show('<Tabs label="A" tabs={[]} />'),
        failsWith('Tabs: selected is missing'),
      );
    });

    test('Combobox', () {
      final view = show(
        '''
        <Combobox label="City" name="city" hint="Where?" error="is missing" required={true} value={t} onChange={setT}
          options={['Bandung', { value: 'jkt', label: 'Jakarta' }]} />
        ''',
        state: {'t': "'jak'"},
      );
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      final field = view.field('City');
      expect(roleOf(field), 'combobox');
      expect(field.attributes, containsPair('value', 'jak'));
      expect(field.attributes, containsPair('aria-controls', 'city-options'));
      expect(field.attributes, containsPair('aria-expanded', 'false'));
      expect(field.attributes, contains('required'));
      expect(field.attributes['aria-describedby'], 'city-hint city-error');
      final [bandung, jakarta] = view.all('#city-options [role=option]');
      expect(bandung.attributes, contains('hidden'));
      expect(jakarta.attributes, isNot(contains('hidden')));
      expect(
        () => show('<Combobox name="a" options={[]} />'),
        failsWith('label is missing'),
      );
    });

    test('SortableList', () {
      final view = show(
        '<SortableList label="Tasks" name="task" items={t} onChange={setT} upLabel="Naik" />',
        state: {'t': "[{ id: 7, label: 'Plan' }, { id: 9, label: 'Do' }]"},
      );
      expect(view, isAccessible);
      expect(view.warnings, isEmpty);
      final items = view.all('ol > li');
      expect(items.map((e) => e.attributes['draggable']), ['true', 'true']);
      expect(view.all('[name=task]').map((e) => e.attributes['value']), [
        '7',
        '9',
      ]);
      expect(
        view.role('button', name: 'Naik: Plan, 1/2').attributes,
        contains('disabled'),
      );
      expect(
        view.role('button', name: 'Naik: Do, 2/2').attributes,
        isNot(contains('disabled')),
      );
      expect(
        view.role('button', name: 'Move down: Do, 2/2').attributes,
        contains('disabled'),
      );
    });
  });

  test('what a component cannot do without is asked for by its own name', () {
    const missing = {
      '<AlertDialog title="A" />': 'AlertDialog: onClose',
      '<Combobox label="A" name="a" onChange={() => 1} />': 'Combobox: options',
      '<Combobox label="A" name="a" options={[]} />': 'Combobox: onChange',
      '<ConfirmButton title="A" onConfirm={() => 1} />':
          'ConfirmButton: has no name',
      '<ConfirmButton title="A">x</ConfirmButton>': 'ConfirmButton: onConfirm',
      '<ConfirmDialog title="A" onCancel={() => 1} />':
          'ConfirmDialog: onConfirm',
      '<ConfirmDialog title="A" onConfirm={() => 1} />':
          'ConfirmDialog: onCancel',
      '<DropdownField name="a" />': 'DropdownField: label',
      '<Pagination pages={3} onPage={() => 1} />': 'Pagination: page is',
      '<SortableList label="A" onChange={() => 1} />': 'SortableList: items',
      '<SortableList label="A" items={[]} />': 'SortableList: onChange',
      '<Tabs label="A" tabs={[]} selected="a" />': 'Tabs: onSelect',
    };
    missing.forEach((jsx, message) {
      expect(() => show(jsx), failsWith(message), reason: jsx);
    });
  });
}
