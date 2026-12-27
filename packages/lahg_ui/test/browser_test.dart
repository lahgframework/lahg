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
