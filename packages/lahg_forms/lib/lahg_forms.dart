/// Forms: what was typed, touched and changed, what is wrong with it, and
/// what became of it.
///
/// The state of a form is one value of a component:
///
/// ```jsx
/// import Control from 'package:lahg_forms/control.lah';
///
/// function Contact({ contact }) {
///   const [form, setForm] = useState(contact.state);
///   return (
///     <form noValidate onSubmit={() => rpc('contact', {form}, {data: setForm})}>
///       <label htmlFor="email">Email</label>
///       <Control {...contact.fields.email} name="email" form={form} setForm={setForm} />
///       {form.errors.email && <p id="email-error">{form.errors.email}</p>}
///       <button>Send</button>
///     </form>
///   );
/// }
/// ```
///
/// It is made, checked and answered on the server:
///
/// ```dart
/// final contact = FormDefinition(Field.object({'email': Field.email()}));
///
/// LahgServer(
///   data: (page, params, query) => {'contact': contact.props()},
///   routes: (app) => app.formFunction(
///     'contact', contact,
///     access: Access.public,
///     onSubmit: (context, values) async {
///       await mail.send(values['email']! as String);
///       return const FormResult.done(message: 'Thank you!');
///     },
///   ),
/// );
/// ```
///
/// [FormDefinition] and [FormState] do not need a server and can be used on
/// their own.
library;

export 'src/definition.dart';
export 'src/server.dart';
export 'src/state.dart';
