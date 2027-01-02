---
title: Memulai
description: Pemasangan LAHG, pembuatan aplikasi pertama, dan perintah yang digunakan selama pengembangan.
section: Mulai
---

LAHG memerlukan [Dart SDK](https://dart.dev/get-dart) 3.14 atau yang lebih baru.

## Pemasangan

### Linux x64

```console
url=https://github.com/lahgframework/lahg/releases/download/v2.5.0
file=lahg-sdk-2.5.0-linux-x64.tar.gz
curl -L -O "$url/$file" -O "$url/$file.sha256"
sha256sum -c "$file.sha256"
tar -xzf "$file"
export PATH="$PATH:$PWD/lahg-sdk-2.5.0/bin"
lahg doctor
```

Keluaran `sha256sum` harus memuat `OK`. Tambahkan baris `export` ke profil shell agar berlaku di setiap terminal.

### Windows x64

Jalankan perintah berikut di PowerShell:

```console
$url = 'https://github.com/lahgframework/lahg/releases/download/v2.5.0'
$file = 'lahg-sdk-2.5.0-windows-x64.tar.gz'
curl.exe -L -O "$url/$file" -O "$url/$file.sha256"
(Get-FileHash $file).Hash -eq (-split (Get-Content "$file.sha256"))[0]
tar -xzf $file
$env:PATH += ";$PWD\lahg-sdk-2.5.0\bin"
lahg doctor
```

Baris keempat harus menghasilkan `True`. Tambahkan folder `bin` ke variabel `Path` di pengaturan Windows agar berlaku di setiap jendela.

### macOS dan platform lain

```console
dart install 'lahg_cli@{git: {url: https://github.com/lahgframework/lahg.git, ref: v2.5.0, path: packages/lahg_cli}}'
lahg doctor
```

Jika `dart install` menampilkan sebuah folder, tambahkan folder tersebut ke `PATH`. Versi 2.5.0 tidak diuji di macOS dan Safari sebelum dirilis.

## Membuat aplikasi

```console
lahg create tugas
cd tugas
lahg dev
```

Buka `http://localhost:8080`. Halaman diperbarui setiap kali berkas disimpan. Kesalahan ditampilkan di terminal dan di halaman.

| Lokasi | Isi |
|---|---|
| `views/` | Halaman. `views/about.lah` tersedia di `/about`, dan `views/home.lah` di `/`. |
| `lib/app.dart` | Susunan aplikasi: data, server function, dan layanan |
| `styles/` | CSS yang diimpor dari berkas `.lah` |
| `public/` | Berkas yang dapat diunduh siapa saja |
| `test/` | Pengujian |
| `bin/server.dart` | Program yang menjalankan server |

Nama halaman utama dapat ditentukan sendiri. `lahg create tugas --entry dashboard` membuat `views/dashboard.lah`, dan nilai `entry` di `lib/app.dart` menentukan halaman yang tersedia di `/`.

Simpan komponen yang digunakan bersama di folder `components/`.

## Halaman pertama

`views/about.lah`:

```lah
function About() {
  return (
    <main>
      <title>Tentang</title>
      <h1>Tentang kami</h1>
      <p>Halaman ini ditulis dengan LAH.</p>
    </main>
  );
}

export default About;
```

Halaman tersebut tersedia di `/about`. Bahasa LAH dijelaskan di [Pengantar LAH](/docs/language).

## Perintah

| Perintah | Kegunaan |
|---|---|
| `lahg dev` | Menjalankan aplikasi selama pengembangan |
| `lahg analyze` | Memeriksa semua berkas `.lah` |
| `lahg format` | Merapikan berkas `.lah` |
| `lahg test` | Menjalankan pengujian |
| `lahg build` | Membangun aplikasi untuk produksi |
| `lahg start` | Menjalankan hasil build |
| `lahg doctor` | Memeriksa pemasangan dan proyek |

Perintah `lahg help <perintah>` menampilkan opsinya. Untuk VS Code tersedia [ekstensi](https://github.com/lahgframework/lahg/tree/master/tools/lahg_vs_code_extension) dengan pemeriksaan kesalahan, pelengkapan nama, dan perapian berkas.

## Menambah paket LAHG

Paket LAHG tidak tersedia di pub.dev. Tambahkan paket ke `pubspec.yaml` melalui git. Nilai `ref` harus sama dengan nilai pada `lahg_server` di berkas tersebut:

```yaml
dependencies:
  lahg_ui:
    git:
      url: https://github.com/lahgframework/lahg.git
      ref: v2.5.0
      path: packages/lahg_ui
```

Jika LAHG dipasang dari arsip SDK, jalankan `lahg sdk use`. Jika LAHG dipasang dari git, jalankan `dart pub get`. Perintah yang sama diperlukan setelah proyek di-clone ke komputer lain.
