import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'components.dart';

Matcher failsWith(String text) => throwsA(
  isA<LahgException>().having((e) => '$e', 'message', contains(text)),
);

void main() {
  group('Button', () {
    test('is a native button that sends nothing by itself', () {
      final button = show('<Button>Save</Button>').role('button', name: 'Save');
      expect(button.localName, 'button');
      expect(button.attributes['type'], 'button');
      expect(button.classes, {
        'lahg-button',
        'lahg-button-primary',
        'lahg-button-medium',
      });
      expect(button.attributes, isNot(contains('disabled')));
    });

    test('has variants and sizes', () {
      for (final variant in [
        'primary',
        'secondary',
        'outline',
        'ghost',
        'destructive',
      ]) {
        for (final size in ['small', 'medium', 'large']) {
          final view = show(
            '<Button variant="$variant" size="$size">Go</Button>',
          );
          expect(view.role('button').classes, {
            'lahg-button',
            'lahg-button-$variant',
            'lahg-button-$size',
          });
          expect(view.css, contains('.lahg-button-$variant'));
        }
      }
    });

    test('passes attributes, classes and handlers on', () {
      final view = show(
        '<Button type="submit" id="go" form="order" data-kind="x" '
        'className="wide" title="Now" onClick={() => setN(n + 1)}>{n}</Button>',
        state: {'n': '0'},
      );
      final button = view.role('button');
      expect(button.attributes, containsPair('type', 'submit'));
      expect(button.attributes, containsPair('form', 'order'));
      expect(button.attributes, containsPair('data-kind', 'x'));
      expect(button.attributes, containsPair('title', 'Now'));
      expect(button.id, 'go');
      expect(button.classes, contains('wide'));
      expect(button.classes, contains('lahg-button'));
      expect(button.attributes, contains('data-lahg-on'));
    });

    test('cannot be used while busy, and says so', () {
      final button = show('<Button busy={true}>Save</Button>').role('button');
      expect(button.attributes, contains('disabled'));
      expect(button.attributes['aria-busy'], 'true');
      expect(button.querySelector('.lahg-spinner'), isNotNull);
    });

    test('changes its look with the state', () {
      final button = show(
        '<Button variant={on ? "primary" : "outline"} onClick={() => setOn(!on)}>A</Button>',
        state: {'on': 'true'},
      ).role('button');
      expect(button.classes, contains('lahg-button-primary'));
      expect(button.attributes['data-lahg-class'], contains('outline'));
    });

    test('is a link with an address', () {
      final view = show('<Button href="/a?b=1&c=2">Go</Button>');
      final link = view.role('link', name: 'Go');
      expect(link.localName, 'a');
      expect(link.attributes['href'], '/a?b=1&c=2');
      expect(link.classes, contains('lahg-button-primary'));
      expect(link.attributes, isNot(contains('type')));

      final off = show('<Button href="/a" disabled={true}>Go</Button>')
          .role('link', name: 'Go');
      expect(off.attributes, isNot(contains('href')));
      expect(off.attributes['aria-disabled'], 'true');
    });

    test('refuses what it does not know, and to be without a name', () {
      expect(
        () => show('<Button variant="blue">Go</Button>'),
        failsWith('Button: variant is "blue", but must be one of primary, '),
      );
      expect(
        () => show('<Button size="xl">Go</Button>'),
        failsWith('Button: size is "xl"'),
      );
      expect(() => show('<Button />'), failsWith('Button: has no name'));
      expect(() => show('<Button></Button>'), failsWith('has no name'));
      expect(
        show('<Button aria-label="Close" />').role('button', name: 'Close'),
        isNotNull,
      );
    });
  });

  group('Input, Textarea and Select', () {
    test('are native fields that share their look', () {
      final view = show('''
        <Input aria-label="A" name="a" placeholder="x" maxLength={5} required={true} />
        <Textarea aria-label="B" name="b" rows={4} value="one" />
        <Select aria-label="C" name="c" value="2"
          options={['1', { value: '2', label: 'Two' }, { value: '3', label: 'Three', disabled: true }]} />
        <Select aria-label="D" name="d"><option>only</option></Select>
      ''');
      expect(view, isAccessible);
      for (final label in ['A', 'B', 'C', 'D']) {
        expect(view.field(label).classes, {'lahg-control'});
        expect(view.field(label).attributes, isNot(contains('aria-invalid')));
      }
      expect(view.field('A').attributes, containsPair('type', 'text'));
      expect(view.field('A').attributes, containsPair('maxlength', '5'));
      expect(view.field('A').attributes, contains('required'));
      expect(view.field('B').localName, 'textarea');
      expect(view.field('B').text, 'one');
      final options = view.field('C').children;
      expect(options.map((o) => o.text), ['1', 'Two', 'Three']);
      expect(options.map((o) => o.attributes.containsKey('selected')), [
        false,
        true,
        false,
      ]);
      expect(options.last.attributes, contains('disabled'));
      expect(view.field('D').text, 'only');
    });

    test('can be invalid, disabled, and of another type', () {
      final view = show('''
        <Input aria-label="A" type="email" error="no" disabled={true} className="x" />
        <Textarea aria-label="B" error="no" />
        <Select aria-label="C" error="no" options={['1']} />
      ''');
      for (final label in ['A', 'B', 'C']) {
        expect(view.field(label).attributes['aria-invalid'], 'true');
        expect(view.field(label).attributes, isNot(contains('error')));
      }
      expect(view.field('A').attributes, containsPair('type', 'email'));
      expect(view.field('A').attributes, contains('disabled'));
      expect(view.field('A').classes, {'lahg-control', 'x'});
    });

    test('write what people typed as text', () {
      final view = show(
        '<Input aria-label="A" value={props.v} />'
        '<Textarea aria-label="B" value={props.v} />',
        props: {'v': '"></textarea><script>alert(1)</script>'},
      );
      expect(view.all('main script'), isEmpty);
      expect(view.field('A').attributes['value'], contains('<script>'));
      expect(view.field('B').text, contains('<script>'));
    });
  });

  test('Checkbox and Radio are labelled by what is inside', () {
    final view = show('''
      <Checkbox name="news" checked={true}>Send me <b>news</b></Checkbox>
      <Checkbox aria-label="All" error="needed" />
      <Radio name="size" value="s">Small</Radio>
    ''');
    expect(view, isAccessible);
    expect(
      view.field('Send me news').attributes,
      containsPair('type', 'checkbox'),
    );
    expect(view.field('Send me news').attributes, contains('checked'));
    expect(view.field('All').parent!.localName, 'main');
    expect(view.field('All').attributes['aria-invalid'], 'true');
    expect(view.field('Small').attributes, containsPair('type', 'radio'));
    expect(view.field('Small').attributes, containsPair('value', 's'));
  });

  test('Label', () {
    final view = show(
      '<Label htmlFor="a" required={true}>Name</Label><Input id="a" />',
    );
    expect(view.field('Name').id, 'a');
    expect(view.text, 'Name*');
  });

  test('Card', () {
    final view = show('''
      <h1>Page</h1>
      <Card title="Order" titleId="t" footer={<Button>Pay</Button>} aria-labelledby="t" role="region">Two books</Card>
      <Card level={3} title="More" />
      <Card>Plain</Card>
    ''');
    expect(view, isAccessible);
    final card = view.role('region', name: 'Order');
    expect(card.querySelector('h2')!.text, 'Order');
    expect(card.querySelector('.lahg-card-footer button')!.text, 'Pay');
    expect(view.all('h3').single.text, 'More');
    expect(view.all('.lahg-card-footer'), hasLength(1));
    expect(view.all('.lahg-card').last.innerHtml, 'Plain');
    expect(
      () => show('<Card level={1} title="A" />'),
      failsWith('Card: level'),
    );
  });

  test('Badge', () {
    for (final tone in ['neutral', 'success', 'warning', 'danger', 'info']) {
      final badge = show('<Badge tone="$tone" id="b">New</Badge>').find('#b');
      expect(badge.classes, {'lahg-badge', 'lahg-badge-$tone'});
      expect(badge.text, 'New');
    }
    expect(
      () => show('<Badge tone="pink">A</Badge>'),
      failsWith('Badge: tone'),
    );
  });

  test('Spinner says what is going on, unless something else does', () {
    expect(show('<Spinner />').role('status').text, 'Loading');
    expect(show('<Spinner label="Saving" />').role('status').text, 'Saving');
    final silent = show('<Spinner label="" />');
    expect(silent.all('[role]'), isEmpty);
    expect(silent.find('.lahg-spinner').attributes['aria-hidden'], 'true');
  });

  test('Dialog is a native one, with a name', () {
    final view = show(
      '<Dialog aria-label="Menu" open={open} onClose={() => setOpen(false)}>Hi</Dialog>',
      state: {'open': 'false'},
    );
    final dialog = view.find('dialog');
    expect(dialog.attributes, isNot(contains('open')));
    expect(dialog.attributes, contains('data-lahg-modal'));
    expect(accessibleName(dialog), 'Menu');
    expect(
      () => show('<Dialog open={true}>Hi</Dialog>'),
      failsWith('Dialog: has no name'),
    );
  });
}
