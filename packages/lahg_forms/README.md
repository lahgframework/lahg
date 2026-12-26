# lahg_forms

Forms in LAHG applications: what was typed, touched and changed, what is wrong with
it, and sending it. The state is an ordinary `useState` value and sending is an
ordinary server function; there is no second reactive system.

```dart
// Dart: what the form asks for, and what to do with it.
import 'package:lahg_forms/lahg_forms.dart';

final contact = FormDefinition(Field.object({
  'email': Field.email(),
  'text': Field.string(min: 1, max: 1000),
}));

LahgServer(
  root: 'app',
  data: (page, params, query) => {'contact': contact.props()},
  routes: (app) => app.formFunction(
    'contact',
    contact,
    access: Access.public,
    onSubmit: (context, values) async {
      await mail.send(values['email']! as String, values['text']! as String);
      return const FormResult.done(message: 'Thank you!', clear: true);
    },
  ),
);
```

```jsx
// JSX: how it looks.
import Control, { reset } from 'package:lahg_forms/control.lah';

function Contact({ contact }) {
  const [form, setForm] = useState(contact.state);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState(null);
  return (
    <form noValidate onSubmit={() =>
      rpc('contact', {form}, {data: setForm, error: setProblem, busy: setBusy})}>
      <label htmlFor="email">Email</label>
      <Control {...contact.fields.email} name="email" form={form} setForm={setForm} />
      {form.errors.email && <p id="email-error">{form.errors.email}</p>}

      <label htmlFor="text">Message</label>
      <Control {...contact.fields.text} name="text" form={form} setForm={setForm} />
      {form.errors.text && <p id="text-error">{form.errors.text}</p>}

      <button disabled={busy}>Send</button>
      <button type="button" onClick={() => reset(form, setForm)}>Reset</button>
      {form.message && <p role="status">{form.message}</p>}
    </form>
  );
}
```

## `Control`

Binds one field to the form. It takes `name`, `form`, `setForm`; everything else goes
to the field. `type` may be `checkbox` or `radio` (with `value`). The id is the name
(`name-value` for a radio button) unless given.

`as={TextField}` shows a component of yours instead of a plain `<input>`. It gets
`id`, `name`, `type`, `value` or `checked`, the handlers, and `error` with what is
wrong; pass what you do not use on to the field. The fields of `lahg_ui` work this
way:

```jsx
<Control as={FormField} label="Email" name="email" form={form} setForm={setForm} />
```

## The state

| | |
|---|---|
| `form.values.email` | text, or a boolean for a checkbox |
| `form.initial` | what it started with, or was last accepted with |
| `form.touched.email` | somebody has been there and left |
| `form.dirty.email`, `form.changes` | differs from the start; how many do |
| `form.errors.email` | what is wrong |
| `form.status` | `idle`, `invalid`, `submitted` |
| `form.message` | about the form as a whole |

Leaving a field shows what the browser thinks of it, in the visitor's language, based
on the attributes in `contact.fields`. On sending, the schema on the server decides.
Typing clears the error of that field and the message.

Whether it is being sent right now is the `busy` of `rpc`, and a failure of the server
its `error`.

In Dart the same is a `FormState`, with the steps `enter`, `leave`, `reset`, `refuse`
and `accept`: for tests, or for answering a form in your own way.

## Answers

`FormResult.done(message:, clear:)` accepts. `FormResult.invalid({'email': 'is taken'})`
or a `ValidationException` refuses. Rules that need a query belong into the schema:
`Field.email().ruleAsync(...)`.

An optional field left empty is missing from `values`.

Fields named in `FormDefinition(secrets: {'password'})` come back empty after every
answer. For signing in, prefer a plain `<form method="post">`, which never puts the
password into the state of the page (see `lahg_auth`).

## Limits

- Fields hold one value. There are no nested objects, lists of rows or file uploads.
- It needs JavaScript. A form that must work without it is a plain
  `<form method="post">` and `context.validBody(schema)`.
- What is typed while the form is being sent is overwritten by the answer. Disable the
  button, or set `readOnly={busy}`.

Run `dart run example/sign_up.dart`.
