@Timeout(Duration(minutes: 3))
library;

import 'package:lahg_forms/lahg_forms.dart';
import 'package:lahg_server/lahg_server.dart';
import 'package:lahg_testing/lahg_testing.dart';
import 'package:test/test.dart';

final _form = FormDefinition(
  Field.object({
    'email': Field.email(),
    'note': Field.string(max: 5),
    'size': Field.string(oneOf: {'s', 'm'}),
    'gift': Field.boolean(),
  }),
  initial: {'size': 's'},
);

const _page = '''
import Control, { reset } from 'package:lahg_forms/control.lah';
import TextField from './text-field.lah';

function Page({ order }) {
  const [form, setForm] = useState(order.state);
  const [problem, setProblem] = useState(null);
  const [busy, setBusy] = useState(false);
  return (
    <main>
      <form noValidate onSubmit={() => rpc('order', {form}, {data: setForm, error: setProblem, busy: setBusy})}>
        <Control {...order.fields.email} name="email" as={TextField} label="Email" form={form} setForm={setForm} />
        <label htmlFor="note">Note</label>
        <Control {...order.fields.note} name="note" form={form} setForm={setForm} />
        {form.errors.note && <p id="note-error">{form.errors.note}</p>}
        <label><Control type="radio" name="size" value="s" form={form} setForm={setForm} /> Small</label>
        <label><Control type="radio" name="size" value="m" form={form} setForm={setForm} /> Medium</label>
        <label><Control {...order.fields.gift} name="gift" form={form} setForm={setForm} /> A gift</label>
        <button id="send" disabled={form.changes === 0}>Send</button>
        <button id="reset" type="button" onClick={() => reset(form, setForm)}>Reset</button>
      </form>
      {form.message && <p role="status" id="message">{form.message}</p>}
      <pre id="state">{form.status} {form.changes}{form.touched.email ? ' touched' : ''}</pre>
    </main>
  );
}
export default Page;
''';

const _textField = '''
function TextField({ id, label, error, ...rest }) {
  return (
    <div>
      <label htmlFor={id}>{label}</label>
      <input {...rest} id={id} aria-invalid={error ? 'true' : 'false'} aria-describedby={error ? id + '-error' : null} />
      {error && <p id={id + '-error'}>{error}</p>}
    </div>
  );
}
export default TextField;
''';

void main() {
  test('renders fields people can use', () {
    final root = projectWith({'text-field.lah': _textField});
    final view = renderComponent(
      _page,
      root: root,
      props: {
        'order': _form.props({'gift': true, 'note': 'hi'}),
      },
    );
    expect(view, isAccessible);
    final email = view.field('Email');
    expect(email.attributes, containsPair('type', 'email'));
    expect(email.attributes, contains('required'));
    expect(view.field('Note').attributes['value'], 'hi');
    expect(view.field('Note').attributes['maxlength'], '5');
    expect(view.field('Small').attributes, contains('checked'));
    expect(view.field('Medium').attributes, isNot(contains('checked')));
    expect(view.field('Medium').id, 'size-m');
    expect(view.field('A gift').attributes, contains('checked'));
    expect(view.role('button', name: 'Send').attributes, contains('disabled'));
  });

  group('in the browser', () {
    late String runtime;
    late Browser browser;
    setUpAll(() async {
      runtime = await buildClientRuntime();
      browser = await openBrowser();
    });

    test('takes the steps FormState takes', () async {
      final sent = <Object?>[];
      final server = await serveFiles(
        {'views/index.lah': _page, 'views/text-field.lah': _textField},
        clientRuntime: runtime,
        data: (page, params, query) => {'order': _form.props()},
        routes: (app) => app.formFunction(
          'order',
          _form,
          access: Access.public,
          onSubmit: (context, values) {
            sent.add(values);
            return const FormResult.done(message: 'Thank you!', clear: true);
          },
        ),
      );
      await browser.open('${server.uri('/')}');
      expect(await browser.hydrationChanges(), isEmpty);

      await browser.click('#email');
      await browser.press('Tab');
      await browser.until("document.querySelector('#email-error')");
      expect(await browser.text('#state'), 'idle 0 touched');
      expect(
        await browser.eval("document.querySelector('#email').ariaInvalid"),
        'true',
      );

      await browser.type('#email', 'ada');
      await browser.until("!document.querySelector('#email-error')");
      await browser.type('#note', 'hello');
      await browser.click('#size-m');
      await browser.click('#gift');
      expect(await browser.text('#state'), 'idle 4 touched');

      // The same, step by step, in Dart.
      final expected = _form
          .start()
          .enter('email', 'ada')
          .enter('note', 'hello')
          .enter('size', 'm')
          .enter('gift', true);
      final now = await browser.eval(
        '''
        Object.fromEntries([...new FormData(document.querySelector('form'))])''',
      );
      expect(now, {'email': 'ada', 'note': 'hello', 'size': 'm', 'gift': 'on'});
      expect(expected.dirty, hasLength(4));

      // The server has the last word, in place of what the browser said when
      // the field was left.
      await browser.click('#send');
      await browser.until(
        "document.querySelector('#state').innerText.startsWith('invalid')",
      );
      expect(await browser.text('#email-error'), 'must be an email address');
      expect(await browser.text('#state'), 'invalid 4 touched');
      expect(sent, isEmpty);

      await browser.click('#reset');
      expect(await browser.text('#state'), 'idle 0');
      final after = await browser.eval('''
        [document.querySelector('#email').value,
         document.querySelector('#size-s').checked,
         document.querySelector('#size-m').checked,
         document.querySelector('#gift').checked,
         document.querySelector('#send').disabled]''');
      expect(after, ['', true, false, false, true]);

      await browser.type('#email', 'ada@example.com');
      await browser.click('#gift');
      await browser.press('Enter'); // on a checkbox: sends the form
      await browser.until("document.querySelector('#message')");
      expect(await browser.text('#message'), 'Thank you!');
      expect(sent.single, {
        'email': 'ada@example.com', 'note': '', 'size': 's', 'gift': true, //
      });
      expect(await browser.text('#state'), 'submitted 0');
      expect(await browser.eval("document.querySelector('#email').value"), '');
      await browser.type('#note', 'x');
      await browser.until("!document.querySelector('#message')");
      expect(browser.errors, isEmpty);
      expect(browser.messages, isEmpty);
    });

    test('the state in the browser equals the one in Dart', () async {
      final server = await serveFiles(
        {'views/index.lah': _page, 'views/text-field.lah': _textField},
        clientRuntime: runtime,
        data: (page, params, query) => {'order': _form.props()},
        routes: (app) => app.formFunction(
          'order',
          _form,
          access: Access.public,
          onSubmit: (context, values) => const FormResult.done(),
        ),
      );
      await browser.open('${server.uri('/')}');
      await browser.eval('''
        window.sent = [];
        const fetched = window.fetch;
        window.fetch = (url, options) => {
          window.sent.push(JSON.parse(options.body).args.form);
          return fetched(url, options);
        }''');
      await browser.type('#note', 'a');
      await browser.type('#note', '');
      await browser.type('#email', 'x@y.zz');
      await browser.click('#gift');
      await browser.click('#send');
      await browser.until('window.sent.length === 1');
      final sent = (await browser.eval('window.sent[0]'))! as Map;
      final expected = _form
          .start()
          .leave('note')
          .enter('email', 'x@y.zz')
          .leave('email')
          .enter('gift', true)
          .toJson();
      for (final key in [
        'initial', 'values', 'touched', 'changes', 'status', 'message', //
      ]) {
        expect(sent[key], expected[key], reason: key);
      }
      Object? holding(Object? map) => {
        for (final MapEntry(:key, :value) in (map! as Map).entries)
          if (value != false && value != '') key: value,
      };
      expect(holding(sent['dirty']), expected['dirty']);
      expect(holding(sent['errors']), expected['errors']);
    });
  }, skip: findBrowser() == null ? 'needs Chrome' : null);
}
