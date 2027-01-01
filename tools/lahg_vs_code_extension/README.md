# Lahg VS Code Extension

Dukungan editor untuk file `.lah` pada framework Lahg.

## Fitur

Selalu tersedia:

- Mengenali file `.lah` sebagai bahasa **Lahg**
- Syntax highlighting berbasis grammar JavaScript/JSX (sesuai sintaks `.lah`)
- Comment toggle (`//`, `/* */`), bracket matching, dan auto-closing pairs
- Tag penutup ditambahkan saat `>` diketik
- Emmet: `ul>li.item` menjadi markup dengan `className`
- [Snippet](#snippet)
- Ikon Lahg untuk file `.lah`, bila tema ikon Anda tidak punya ikon sendiri

Dengan perintah `lahg` terpasang (language server):

- Diagnostik saat mengetik: kesalahan sintaks, import yang tidak ditemukan,
  nama yang tidak dikenal, import yang tidak dipakai, atribut wajib yang belum diisi
- Completion untuk nama dalam scope, hooks, dan komponen
- Memilih tag langsung menulis atribut yang dibutuhkan: `img` menjadi `<img src="" alt="" />`.
  Tab berpindah ke isian berikutnya
- Komponen yang belum di-import juga ditawarkan, termasuk dari `lahg_ui`. Import ditambahkan
  otomatis saat komponen dipilih
- Completion untuk nilai atribut (`type="email"`), class CSS, properti `style`, dan anggota
  setelah titik, misalnya `value` milik `cycle.state`
- Penjelasan saat kursor berada di atas nama, juga di daftar completion: komentar di atas
  komponen, parameternya, atribut wajib, dan nilai yang diperbolehkan
- Nama server function dan alamat halaman dari kode Dart: ditawarkan di `cycle.query('')`,
  `cycle.navigator.to('')`, `href`, dan lainnya, dengan peringatan bila salah ketik
- Go to definition, juga ke file lain dan ke server function di Dart
- Outline (daftar deklarasi)
- Format Document: indentasi, spasi di akhir baris, baris kosong

- Status bar menunjukkan versi `lahg` yang sedang berjalan. Klik untuk melihat
  semua perintah.

Diagnostik sampai Format Document berasal dari `lahg language-server`, yang memakai parser compiler
Lahg yang sama. Ekstensi ini hanya menghubungkannya ke VS Code.

## Instalasi (lokal)

Pasang [perintah `lahg`](../../packages/lahg_cli/README.md#installation), lalu:

```powershell
npm install
npx @vscode/vsce package
code --install-extension .\lahg-vscode-extension-0.11.0.vsix
```

`lahg-vscode-extension-0.0.1.vsix` di folder ini adalah versi lama yang hanya
berisi syntax highlighting.

## Perintah

Buka Command Palette dan ketik `Lahg`:

| Perintah | Menjalankan |
|---|---|
| Start Development Server | `lahg dev` |
| Build for Production | `lahg build` |
| Check All Pages | `lahg analyze` |
| Check Installation and Project | `lahg doctor` |
| Restart Language Server | server bahasa, sekali lagi |
| Show Output | catatan server bahasa |

Empat yang pertama berjalan di terminal, di folder `pubspec.yaml` terdekat dari
file yang terbuka.

## Snippet

| Ketik | Hasil |
|---|---|
| `page`, `component` | komponen dengan `export default`, bernama seperti filenya |
| `route` | alamat halaman |
| `state` | `cycle.state` |
| `useState` | `useState`, untuk fungsi tanpa `cycle` |
| `field` | label dan field yang disimpan di state |
| `each` | satu elemen untuk setiap item |
| `when` | markup bersyarat |
| `rpc`, `form` | formulir yang memanggil server function |
| `element` | `cycle.element`, elemen untuk event handler (lahg 1.6) |
| `key` | `cycle.on`, tombol untuk seluruh halaman (lahg 1.6) |
| `after`, `every` | `cycle.after` dan `cycle.every`, sekali atau berulang (lahg 1.6) |
| `style` | import stylesheet |
| `copy` | tombol yang menyalin teks (lahg 1.1 atau yang lebih baru) |

## Pengaturan

| Pengaturan | Arti |
|---|---|
| `lahg.path` | Path perintah `lahg`. Kosong: pakai yang ada di `PATH`. |
| `lahg.languageServer.enabled` | Matikan untuk bekerja tanpa language server. |
| `lahg.autoClosingTags` | Matikan bila tag penutup tidak perlu ditambahkan. |

Perintah **Lahg: Restart Language Server** menjalankan ulang server, misalnya
setelah memperbarui `lahg`. Di workspace yang tidak dipercaya, perintah `lahg`
tidak dijalankan.

Bila status bar masih menunjukkan versi lama setelah `lahg` diperbarui, tutup
semua jendela VS Code lalu buka lagi: VS Code menyimpan `PATH` dari saat dibuka.

## Pengujian

```powershell
node test/run.js [path ke lahg]
```

Membuka VS Code sementara dengan profil sendiri, lalu menutupnya lagi.
`node test/tags.js` hanya menguji tag penutup, tanpa VS Code.

## Ikon

Garisnya sama dengan favicon situs web. `icons/file-light.svg` dan
`icons/file-dark.svg` adalah ikon file `.lah`. `icon.png` dibuat dari
`icons/icon.svg`, berukuran 256 × 256.
