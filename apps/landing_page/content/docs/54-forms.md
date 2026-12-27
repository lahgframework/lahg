---
title: Formulir
description: Formulir interaktif dengan state, pesan per field, dan pengiriman ke server lewat lahg_forms.
section: Paket
---

`lahg_forms` mencatat apa yang diketik, apa yang berubah, dan apa yang salah, lalu mengirimnya ke [server function](/docs/server-functions). State-nya adalah nilai `useState` biasa.

Formulir yang harus bekerja tanpa JavaScript tidak memerlukan paket ini: pakai `<form method="post">` dan [`context.validBody`](/docs/validation#di-server).

## Mendefinisikan formulir

Di Dart, nyatakan apa yang diminta formulir dan apa yang dilakukan dengan isinya:

```dart
import 'package:lahg_forms/lahg_forms.dart';
import 'package:lahg_server/lahg_server.dart';

final contact = FormDefinition(
  Field.object({
    'email': Field.email(),
    'text': Field.string(min: 1, max: 1000),
  }),
);

LahgServer createApp() => LahgServer(
  root: '.',
  views: 'views',
  publicDir: 'public',
  data: (page, params, query) => {'contact': contact.props()},
  routes: (app) => app.formFunction(
    'contact',
    contact,
    access: Access.public,
    onSubmit: (context, values) async {
      print('Pesan dari ${values['email']}');
      return const FormResult.done(message: 'Terima kasih!', clear: true);
    },
  ),
);
```

## Menampilkan formulir

```lah
import Control, { reset } from 'package:lahg_forms/control.lah';

function Contact({ contact }) {
  const [form, setForm] = useState(contact.state);
  const [busy, setBusy] = useState(false);
  const [problem, setProblem] = useState(null);
  return (
    <form noValidate onSubmit={() => rpc('contact', { form }, { data: setForm, error: setProblem, busy: setBusy })}>
      <title>Kontak</title>
      <label htmlFor="email">Surel</label>
      <Control {...contact.fields.email} name="email" form={form} setForm={setForm} />
      {form.errors.email && <p>{form.errors.email}</p>}

      <label htmlFor="text">Pesan</label>
      <Control {...contact.fields.text} name="text" form={form} setForm={setForm} />
      {form.errors.text && <p>{form.errors.text}</p>}

      <button type="submit" disabled={busy}>Kirim</button>
      <button type="button" onClick={() => reset(form, setForm)}>Kosongkan</button>
      {problem && <p role="alert">{problem.message}</p>}
      {form.message && <p role="status">{form.message}</p>}
    </form>
  );
}

export default Contact;
```

Saat pengunjung meninggalkan sebuah field, browser memeriksanya menurut atribut di `contact.fields`. Saat dikirim, skema di server yang menentukan. Mengetik lagi menghapus pesan field itu.

## Control

`Control` menghubungkan satu field dengan formulir. `name`, `form`, dan `setForm` wajib diisi; props lain diteruskan ke field. `type` boleh `checkbox`, atau `radio` dengan `value`. `id`-nya sama dengan `name`, dan `name-value` untuk radio, kecuali Anda mengisinya.

`as` menampilkan komponen lain sebagai pengganti `<input>`:

```lah
import Control from 'package:lahg_forms/control.lah';
import FormField from 'package:lahg_ui/composites/form-field.lah';

function Newsletter({ contact }) {
  const [form, setForm] = useState(contact.state);
  return (
    <form noValidate onSubmit={() => rpc('contact', { form }, { data: setForm })}>
      <Control as={FormField} label="Surel" name="email" form={form} setForm={setForm} />
      <button type="submit">Kirim</button>
    </form>
  );
}

export default Newsletter;
```

Komponen itu menerima `id`, `name`, `type`, `value` atau `checked`, para handler, dan `error`. Teruskan yang tidak Anda pakai ke field aslinya.

## Isi state

| | |
|---|---|
| `form.values.email` | Teks, atau boolean untuk kotak centang |
| `form.initial` | Nilai awal, atau yang terakhir diterima |
| `form.touched.email` | Pengunjung pernah meninggalkan field ini |
| `form.dirty.email`, `form.changes` | Berbeda dari nilai awal, dan berapa field yang berbeda |
| `form.errors.email` | Apa yang salah |
| `form.status` | `idle`, `invalid`, atau `submitted` |
| `form.message` | Pesan tentang seluruh formulir |

Apakah formulir sedang dikirim diketahui dari `busy` pada `rpc`, dan kegagalan server dari `error`-nya.

## Jawaban

| | |
|---|---|
| `FormResult.done(message:, clear:)` | Diterima. `clear: true` mengosongkan formulir. |
| `FormResult.invalid({'email': 'sudah dipakai'})` | Ditolak, dengan pesan per field |

`ValidationException` yang dilempar dari `onSubmit` juga menolak. Aturan yang memerlukan query ditulis di skema dengan [`ruleAsync`](/docs/validation#aturan-sendiri).

Field opsional yang dibiarkan kosong tidak ada di `values`. Field yang disebut di `FormDefinition(schema, secrets: {'password'})` selalu kembali kosong.

> Untuk login, pakailah `<form method="post">` biasa. Dengan begitu kata sandinya tidak pernah masuk ke state halaman. Lihat [Session dan login](/docs/sessions-and-sign-in#halaman-login).

## Batasan

- Satu field berisi satu nilai. Tidak ada objek bersarang, daftar baris, atau unggahan berkas.
- Memerlukan JavaScript.
- Yang diketik selama pengiriman ditimpa oleh jawabannya. Matikan tombolnya, atau isi `readOnly={busy}`.

Tanda tangan fungsinya ada di [API lahg_forms](/docs/api-packages#lahg-forms).
