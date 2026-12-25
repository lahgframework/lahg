# Lahg VS Code Extension

Dukungan editor untuk file `.lah` pada framework Lahg.

## Fitur

Selalu tersedia:

- Mengenali file `.lah` sebagai bahasa **Lahg**
- Syntax highlighting berbasis grammar JavaScript/JSX (sesuai sintaks `.lah`)
- Comment toggle (`//`, `/* */`), bracket matching, dan auto-closing pairs

Dengan perintah `lahg` terpasang (language server):

- Diagnostik saat mengetik: kesalahan sintaks, import yang tidak ditemukan,
  nama yang tidak dikenal, import yang tidak dipakai
- Completion untuk nama dalam scope, hooks, dan komponen
- Go to definition, juga ke file lain
- Outline (daftar deklarasi)
- Format Document: indentasi, spasi di akhir baris, baris kosong

Semua itu berasal dari `lahg language-server`, yang memakai parser compiler
Lahg yang sama. Ekstensi ini hanya menghubungkannya ke VS Code.

## Instalasi (lokal)

Pasang [perintah `lahg`](../../packages/lahg_cli/README.md#installation), lalu:

```powershell
npm install
npx @vscode/vsce package
code --install-extension .\lahg-vscode-extension-0.6.0.vsix
```

`lahg-vscode-extension-0.0.1.vsix` di folder ini adalah versi lama yang hanya
berisi syntax highlighting.

## Pengaturan

| Pengaturan | Arti |
|---|---|
| `lahg.path` | Path perintah `lahg`. Kosong: pakai yang ada di `PATH`. |
| `lahg.languageServer.enabled` | Matikan untuk syntax highlighting saja. |

Perintah **Lahg: Restart Language Server** menjalankan ulang server, misalnya
setelah memperbarui `lahg`. Di workspace yang tidak dipercaya, perintah `lahg`
tidak dijalankan.

## Pengujian

```powershell
node test/run.js [path ke lahg]
```

Membuka VS Code sementara dengan profil sendiri, lalu menutupnya lagi.
