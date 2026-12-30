@Timeout(Duration(minutes: 3))
library;

import 'dart:io';

import 'package:lahg_forms/lahg_forms.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

import 'components.dart';

final _order = FormDefinition(
  Field.object({
    'email': Field.email(),
    'secret': Field.string(min: 8),
    'size': Field.string(oneOf: {'s', 'm'}),
    'note': Field.string(max: 100),
    'terms': Field.boolean(),
  }),
  initial: {'size': 's'},
  secrets: {'secret'},
);

const _orderPage = '''
import Control from 'package:lahg_forms/control.lah';
import Button from 'package:lahg_ui/primitives/button.lah';
import Checkbox from 'package:lahg_ui/primitives/checkbox.lah';
import FormField from 'package:lahg_ui/composites/form-field.lah';
import DropdownField from 'package:lahg_ui/composites/dropdown-field.lah';
import PasswordField from 'package:lahg_ui/composites/password-field.lah';

function Page({ order }) {
  const [form, setForm] = useState(order.state);
  const [busy, setBusy] = useState(false);
  const [shown, setShown] = useState(false);
  return (
    <main>
      <h1>Order</h1>
      <form noValidate onSubmit={() => rpc('order', {form}, {data: setForm, busy: setBusy})}>
        <Control {...order.fields.email} as={FormField} label="Email" name="email" form={form} setForm={setForm} />
        <Control {...order.fields.secret} as={PasswordField} label="Secret" name="secret" shown={shown} onToggle={() => setShown(!shown)} form={form} setForm={setForm} />
        <Control {...order.fields.size} as={DropdownField} label="Size" options={[{ value: 's', label: 'Small' }, { value: 'm', label: 'Medium' }]} name="size" form={form} setForm={setForm} />
        <Control {...order.fields.note} as={FormField} multiline={true} label="Note" name="note" form={form} setForm={setForm} />
        <Control {...order.fields.terms} as={Checkbox} name="terms" form={form} setForm={setForm}>I agree</Control>
        <Button id="send" type="submit" busy={busy}>Send</Button>
      </form>
      {form.message && <p role="status" id="message">{form.message}</p>}
    </main>
  );
}
export default Page;
''';

void main() {
  group('in the browser', () {
    late String runtime;
    late Browser browser;
    setUpAll(() async {
      runtime = await buildClientRuntime();
      browser = await openBrowser();
    });
    tearDown(() => expect(browser.errors, isEmpty));

    Future<TestServer> gallery() => serveFiles(
      {
        for (final name in ['index.lah', 'gallery.css'])
          'views/$name': File('example/gallery/views/$name').readAsStringSync(),
      },
      clientRuntime: runtime,
      data: (page, params, query) => {
        'page': int.tryParse(query['page'] ?? '') ?? 1,
        'found': query['q'] ?? '',
      },
    );

    Future<bool> isOpen(String id) async =>
        await browser.eval("document.querySelector('$id').matches(':modal')") ==
        true;

    test('the gallery hydrates without changing anything', () async {
      await browser.open('${(await gallery()).uri('/?q=a&page=3')}');
      expect(await browser.hydrationChanges(), isEmpty);
      expect(await browser.text('#found'), 'You searched for “a”.');
    });

    test('a button works with mouse and keyboard, until it is busy', () async {
      final server = await serveFiles({
        'views/index.lah': page(
          '<Button id="b" busy={n > 2} onClick={() => setN(n + 1)}>{n}</Button>',
          state: {'n': '0'},
        ),
      }, clientRuntime: runtime);
      await browser.open('${server.uri('/')}');
      await browser.click('#b');
      expect(await browser.hasFocus('#b'), isTrue);
      await browser.press('Enter');
      await browser.press(' ');
      await browser.until("document.querySelector('#b').disabled");
      await browser.until("document.querySelector('#b .lahg-spinner')");
      await browser.press('Enter');
      await browser.click('#b');
      expect(await browser.text('#b'), '3');
      expect(
        await browser.eval(
          "document.querySelector('#b').getAttribute('aria-busy')",
        ),
        'true',
      );
    });

    group('ConfirmDialog', () {
      test('asks, holds the focus, and gives it back', () async {
        await browser.open('${(await gallery()).uri('/')}');
        expect(await isOpen('#delete'), isFalse);
        await browser.click('#ask');
        await browser.until("document.querySelector('#delete').open");
        expect(await isOpen('#delete'), isTrue);
        const cancel = '#delete .lahg-button-outline';
        const confirm = '#delete .lahg-button-destructive';
        expect(await browser.hasFocus(cancel), isTrue);

        await browser.press('Tab');
        expect(await browser.hasFocus(confirm), isTrue);
        // Never onto the page behind.
        for (var i = 0; i < 4; i++) {
          await browser.press('Tab');
          expect(
            await browser.eval(
              "document.activeElement === document.body || "
              "!!document.activeElement.closest('#delete')",
            ),
            isTrue,
          );
        }

        await browser.press('Escape');
        await browser.until("!document.querySelector('#delete').open");
        expect(await browser.hasFocus('#ask'), isTrue);
        expect(await browser.text('.lahg-badge'), '3 drafts');
      });

      test('confirms once, and opens again', () async {
        await browser.open('${(await gallery()).uri('/')}');
        for (final left in [2, 1]) {
          await browser.click('#ask');
          await browser.until("document.querySelector('#delete').open");
          await browser.press('Tab');
          await browser.press('Enter');
          await browser.until("!document.querySelector('#delete').open");
          expect(await browser.text('.lahg-badge'), '$left drafts');
          expect(await browser.hasFocus('#ask'), isTrue);
        }
        await browser.click('#ask');
        await browser.until("document.querySelector('#delete').open");
        await browser.click('#delete .lahg-button-outline');
        await browser.until("!document.querySelector('#delete').open");
        expect(await browser.text('.lahg-badge'), '1 drafts');
      });

      test('tells confirming from cancelling', () async {
        final server = await serveFiles({
          'views/index.lah': page(
            '''
          <Button id="open" onClick={() => setOpen(true)}>Open</Button>
          <ConfirmDialog id="d" open={open} title="Sure?"
            onConfirm={() => { setLog(log + 'yes '); setOpen(false); }}
            onCancel={() => { setLog(log + 'no '); setOpen(false); }}>Really</ConfirmDialog>
          <pre id="log">{log}</pre>
          ''',
            state: {'open': 'false', 'log': "''"},
          ),
        }, clientRuntime: runtime);
        await browser.open('${server.uri('/')}');
        for (final (step, log) in [
          (() => browser.click('#d .lahg-button-primary'), 'yes'),
          (() => browser.click('#d .lahg-button-outline'), 'yes no'),
          (() => browser.press('Escape'), 'yes no no'),
        ]) {
          await browser.click('#open');
          await browser.until("document.querySelector('#d').open");
          await step();
          await browser.until("!document.querySelector('#d').open");
          // Its close event comes a moment later.
          await browser.until(
            "document.querySelector('#log').textContent.trim() === "
            "'$log'",
          );
        }
      });
    });

    test('ConfirmButton asks first, in every row of a list', () async {
      final server = await serveFiles({
        'views/index.lah': page(
          '''
          <ul>{list.map((item, index) => (
            <li key={item}><ConfirmButton title="Delete?" details={item} onConfirm={() => setList([...list.slice(0, index), ...list.slice(index + 1)])}>{'x' + item}</ConfirmButton></li>
          ))}</ul>
          <Button id="add" onClick={() => setList([...list, 'new'])}>Add</Button>
          ''',
          state: {'list': "['tea', 'milk']"},
        ),
      }, clientRuntime: runtime);
      await browser.open('${server.uri('/')}');
      Future<void> ask(int row, String shown) async {
        await browser.click('li:nth-of-type($row) > div > .lahg-button');
        await browser.until(
          "document.querySelector('li:nth-of-type($row) dialog').open",
        );
        expect(
          await browser.eval(
            "document.querySelectorAll('dialog[open]').length",
          ),
          1,
        );
        expect(
          await browser.text('li:nth-of-type($row) dialog [id\$="-text"]'),
          shown,
        );
      }

      Future<void> rows(int count) => browser.until(
        "document.querySelectorAll('li').length === $count && "
        "!document.querySelector('dialog[open]')",
      );
      await ask(1, 'tea');
      await browser.press('Escape');
      await rows(2);
      await ask(2, 'milk');
      await browser.click('li:nth-of-type(2) dialog .lahg-button-outline');
      await rows(2);
      await browser.click('#add');
      await rows(3);
      await ask(1, 'tea');
      await browser.click('li:nth-of-type(1) dialog .lahg-button-primary');
      await rows(2);
      await ask(2, 'new');
      await browser.click('li:nth-of-type(2) dialog .lahg-button-primary');
      await rows(1);
      await ask(1, 'milk');
    });

    test('AlertDialog closes with Enter', () async {
      await browser.open('${(await gallery()).uri('/')}');
      await browser.click('#tell');
      await browser.until("document.querySelector('#about').open");
      expect(await browser.hasFocus('#about button'), isTrue);
      await browser.press('Enter');
      await browser.until("!document.querySelector('#about').open");
      expect(await browser.hasFocus('#tell'), isTrue);
    });

    test('fields react to the state around them', () async {
      await browser.open('${(await gallery()).uri('/')}');
      await browser.type('#name', 'Ada Lovelace');
      await browser.until("document.querySelector('#name-error')");
      expect(
        await browser.eval(
          "document.querySelector('#name').getAttribute('aria-describedby')",
        ),
        'name-hint name-error',
      );
      await browser.type('#name', 'Ada');
      await browser.until("!document.querySelector('#name-error')");
      expect(
        await browser.eval(
          "document.querySelector('#name').hasAttribute('aria-invalid')",
        ),
        isFalse,
      );

      await browser.type('#password', 'hunter22');
      const button = 'button[aria-controls=password]';
      await browser.click(button);
      await browser.until(
        "document.querySelector('#password').type === 'text'",
      );
      expect(
        await browser.eval("document.querySelector('$button').ariaPressed"),
        'true',
      );
      expect(
        await browser.eval("document.querySelector('#password').value"),
        'hunter22',
      );
    });

    test('CodeBlock copies its code, and what the state made of it', () async {
      final server = await serveFiles(
        {
          'views/index.lah': page(
            '<CodeBlock id="a" title="a.dart">{props.code}</CodeBlock>'
            '<CodeBlock id="b">{"n = " + n}</CodeBlock>'
            '<Button id="more" onClick={() => setN(n + 1)}>More</Button>',
            state: {'n': '0'},
          ),
        },
        clientRuntime: runtime,
        data: (_, _, _) => {'code': 'a < b;\n  c;\n'},
      );
      await browser.open('${server.uri('/')}');
      // Not the clipboard of whoever runs this.
      await browser.eval('''
        window.copied = [];
        Object.defineProperty(navigator, 'clipboard', {value: {
          writeText: async (text) => { copied.push(text); },
        }});
      ''');
      await browser.click('#more');
      await browser.click('#a button');
      await browser.until(
        "document.querySelector('#a [role=status]').textContent === 'Copied'",
      );
      expect(await browser.text('#b [role=status]'), isEmpty);
      await browser.click('#b button');
      await browser.until('copied.length === 2');
      expect(
        await browser.eval('JSON.stringify(copied)'),
        r'["a < b;\n  c;","n = 1"]',
      );
    });

    test('searching and paging', () async {
      await browser.open('${(await gallery()).uri('/')}');
      await browser.type('#q', 'dart');
      await browser.navigates(() => browser.press('Enter'));
      expect(await browser.text('#found'), 'You searched for “dart”.');
      await browser.navigates(() => browser.click('[aria-label="Page 2"]'));
      expect(await browser.text('[aria-current=page]'), '2');

      const next = 'nav[aria-label=Steps] button:last-child';
      await browser.click(next);
      await browser.click(next);
      await browser.until("document.querySelector('$next').disabled");
      expect(
        await browser.text('nav[aria-label=Steps] [role=status]'),
        'Step 3 / 3',
      );
    });

    test('Menu opens, moves the focus, chooses, and gives it back', () async {
      await browser.open('${(await gallery()).uri('/')}');
      const button = '[popovertarget=file]';
      const open = "document.querySelector('#file').matches(':popover-open')";
      Future<Object?> focused() =>
          browser.eval('document.activeElement.textContent');

      // With room below it.
      await browser.eval(
        "document.querySelector('$button').scrollIntoView({block: 'center'})",
      );
      await browser.click(button);
      await browser.until("document.activeElement.textContent === 'New'");
      final [below, start] = await browser.eval('''(() => {
            const a = document.querySelector('$button').getBoundingClientRect();
            const b = document.querySelector('#file').getBoundingClientRect();
            return [b.top - a.bottom, b.left - a.left];
          })()''') as List;
      expect(below, inInclusiveRange(0, 12));
      expect(start, closeTo(0, 1));
      // Not on what is disabled, and around.
      await browser.press('ArrowDown');
      expect(await focused(), 'Share');
      await browser.press('ArrowDown');
      expect(await focused(), 'New');
      await browser.press('End');
      expect(await focused(), 'Share');
      await browser.press('Enter');
      await browser.until("document.querySelector('.lahg-toast')");
      expect(await browser.text('.lahg-toast span'), 'Share was chosen.');
      expect(await browser.eval(open), isFalse);
      expect(await browser.hasFocus(button), isTrue);

      await browser.press('ArrowDown');
      await browser.until("document.activeElement.textContent === 'New'");
      await browser.press('Escape');
      await browser.until('!$open');
      expect(await browser.hasFocus(button), isTrue);

      await browser.click(button);
      await browser.until(open);
      await browser.click('h1');
      await browser.until('!$open');
    });

    test('Toast goes when it is closed, or by itself', () async {
      final server = await serveFiles({
        'views/index.lah': page(
          '<Button id="a" onClick={() => setT("Saved")}>A</Button>'
          '<Button id="b" onClick={() => setU("Stays")}>B</Button>'
          '<Toast message={t} duration={300} onClose={() => { setT(null); setN(n + 1); }} />'
          '<Toast message={u} duration={0} onClose={() => setU(null)} className="stays" />'
          '<p id="n">{n}</p>',
          state: {'t': 'null', 'u': 'null', 'n': '0'},
        ),
      }, clientRuntime: runtime);
      await browser.open('${server.uri('/')}');
      await browser.click('#a');
      await browser.until("document.querySelector('.lahg-toast')");
      await browser.until("!document.querySelector('.lahg-toast')");
      expect(await browser.text('#n'), '1');
      await browser.click('#b');
      await browser.until("document.querySelector('.stays .lahg-toast')");
      await Future<void>.delayed(const Duration(milliseconds: 500));
      await browser.click('.stays .lahg-toast button');
      await browser.until("!document.querySelector('.lahg-toast')");
      expect(await browser.text('#n'), '1');
    });

    test('Tooltip shows for the mouse and for the focus', () async {
      await browser.open('${(await gallery()).uri('/')}');
      const open =
          "document.querySelector('#undo-tip').matches(':popover-open')";
      await browser.hover('#undo');
      await browser.until(open);
      expect(
        await browser.eval(
          "document.querySelector('#undo-tip').getBoundingClientRect().bottom"
          " <= document.querySelector('#undo').getBoundingClientRect().top",
        ),
        isTrue,
      );
      await browser.hover('h1');
      await browser.until('!$open');
      await browser.click('[popovertarget=file]');
      await browser.press('Escape');
      await browser.press('Tab');
      expect(await browser.hasFocus('#undo'), isTrue);
      await browser.until(open);
      await browser.press('Escape');
      await browser.until('!$open');
    });

    test('Tabs change with a click and with the arrows', () async {
      await browser.open('${(await gallery()).uri('/')}');
      Future<void> shows(String name) => browser.until('''
        [...document.querySelectorAll('[role=tabpanel]')]
            .filter((e) => e.checkVisibility()).map((e) => e.id).join() === 'drinks-$name'
        && document.querySelector('[role=tab][aria-selected=true]').id === 'drinks-tab-$name'
        && document.querySelectorAll('[role=tab][tabindex="0"]').length === 1
      ''');
      await shows('tea');
      await browser.click('#drinks-tab-coffee');
      await shows('coffee');
      await browser.press('ArrowRight');
      await shows('cocoa');
      await browser.press('ArrowRight');
      await shows('tea');
      await browser.press('ArrowLeft');
      await shows('cocoa');
      await browser.press('Home');
      await shows('tea');
      await browser.press('Tab');
      expect(await browser.hasFocus('#drinks-tea'), isTrue);
    });

    test('Combobox proposes what has the text', () async {
      final server = await serveFiles({
        'views/index.lah': page(
          '<Combobox label="City" name="city" value={t} onChange={setT} onSelect={setV} '
          'options={["Bandung", {value: "jkt", label: "Jakarta"}, {value: "mdn", label: "Medan"}]} />'
          '<p id="v">{v}</p>',
          state: {'t': "''", 'v': "''"},
        ),
      }, clientRuntime: runtime);
      await browser.open('${server.uri('/')}');
      const field = "document.querySelector('#city')";
      Future<Object?> shown() => browser.eval(
        "[...document.querySelectorAll('[role=option]')]"
        ".filter((e) => e.checkVisibility()).map((e) => e.textContent).join()",
      );
      Future<void> expanded(bool isOpen) =>
          browser.until("$field.getAttribute('aria-expanded') === '$isOpen'");

      await browser.click('#city');
      await expanded(true);
      expect(await shown(), 'Bandung,Jakarta,Medan');
      await browser.press('d');
      await browser.until("$field.value === 'd'");
      expect(await shown(), 'Bandung,Medan');
      expect(await browser.hasFocus('#city'), isTrue);
      await browser.press('ArrowDown');
      await browser.press('ArrowDown');
      expect(await browser.eval('document.activeElement.textContent'), 'Medan');
      await browser.press('Enter');
      await browser.until("$field.value === 'Medan'");
      await expanded(false);
      expect(await browser.text('#v'), 'mdn');
      expect(await browser.hasFocus('#city'), isTrue);

      await browser.type('#city', 'jak');
      await expanded(true);
      await browser.click('[role=option]:not([hidden])');
      await browser.until("$field.value === 'Jakarta'");
      expect(await browser.text('#v'), 'jkt');
      await browser.press('ArrowDown');
      await expanded(true);
      await browser.press('Escape');
      await expanded(false);
      expect(await browser.hasFocus('#city'), isTrue);
    });

    test('SortableList is put in order with buttons and the mouse', () async {
      await browser.open('${(await gallery()).uri('/')}');
      Future<void> order(String labels, String ids) => browser.until('''
        [...document.querySelectorAll('#tasks .lahg-sortable-label')]
            .map((e) => e.textContent).join() === '$labels'
        && [...document.querySelectorAll('#tasks [name=task]')]
            .map((e) => e.value).join() === '$ids'
      ''');
      await order('Plan,Write,Test', '1,2,3');
      const down = '#tasks [data-item="1"] [data-way=down]';
      const up = '#tasks [data-item="1"] [data-way=up]';
      await browser.click(down);
      await order('Write,Plan,Test', '2,1,3');
      expect(await browser.hasFocus(down), isTrue);
      await browser.press('Enter');
      await order('Write,Test,Plan', '2,3,1');
      expect(await browser.hasFocus(up), isTrue, reason: 'down is disabled');

      await browser.drag(
        '#tasks li:nth-of-type(3) .lahg-sortable-label',
        '#tasks li:nth-of-type(1)',
      );
      await order('Plan,Write,Test', '1,2,3');
      await browser.drag(
        '#tasks li:nth-of-type(1) .lahg-sortable-label',
        '#tasks li:nth-of-type(2)',
      );
      await order('Write,Plan,Test', '2,1,3');
    });

    test('is the look of a form of lahg_forms', () async {
      final got = <Object?>[];
      final server = await serveFiles(
        {'views/index.lah': _orderPage},
        clientRuntime: runtime,
        data: (page, params, query) => {'order': _order.props()},
        routes: (app) => app.formFunction(
          'order',
          _order,
          access: Access.public,
          onSubmit: (context, values) {
            if (values['email'] == 'taken@example.com') {
              return FormResult.invalid({'email': 'is taken'});
            }
            got.add(values);
            return const FormResult.done(message: 'Thank you!');
          },
        ),
      );
      final page = (await server.client().get('/')).page;
      expect(page, isAccessible);
      expect(page.field('Email').attributes, contains('required'));

      await browser.open('${server.uri('/')}');
      expect(await browser.hydrationChanges(), isEmpty);
      await browser.click('#email');
      await browser.press('Tab');
      await browser.until("document.querySelector('#email-error')");
      await browser.type('#email', 'taken@example.com');
      await browser.until("!document.querySelector('#email-error')");
      await browser.type('#secret', 'correct horse');
      await browser.eval('''(() => {
      const size = document.querySelector('#size');
      size.value = 'm';
      size.dispatchEvent(new Event('input', {bubbles: true}));
    })()''');
      await browser.type('#note', 'Ring twice');
      await browser.click('#terms');
      await browser.click('#send');
      await browser.until("document.querySelector('#email-error')");
      expect(await browser.text('#email-error'), 'is taken');

      await browser.type('#email', 'ada@example.com');
      await browser.type('#secret', 'correct horse');
      await browser.click('#send');
      await browser.until("document.querySelector('#message')");
      expect(got, [
        {
          'email': 'ada@example.com',
          'secret': 'correct horse',
          'size': 'm',
          'note': 'Ring twice',
          'terms': true,
        },
      ]);
    });
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
