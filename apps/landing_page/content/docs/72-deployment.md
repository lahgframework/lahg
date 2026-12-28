---
title: Deployment
description: Membangun aplikasi untuk produksi dan menjalankannya di belakang proxy, sebagai layanan, atau dalam container.
section: Operasional
---

`lahg build` menghasilkan satu folder yang berisi semua yang diperlukan untuk berjalan. Halaman ini menjelaskan cara menjalankannya di produksi dan apa yang perlu diatur di sekitarnya.

## Build

```console
lahg build --strict
```

Folder `build/` berisi program yang sudah dikompilasi, halaman, berkas statis, dan runtime browser. Server tujuan tidak memerlukan Dart SDK, tetapi sistem operasi dan jenis prosesornya harus sama dengan tempat membangunnya.

Dengan `--strict`, peringatan menggagalkan build. Pakailah di CI, karena peringatan biasanya berarti ada bagian halaman yang tidak akan bekerja.

Jalankan di Linux:

```console
cd build && LAHG_ENV=production LAHG_HOST=127.0.0.1 LAHG_PORT=8080 ./bin/server
```

Bila perintah `lahg` terpasang, `lahg start` di folder proyek melakukan hal yang sama. Path yang dibuka aplikasi sendiri, misalnya `sqlite:data/shop.db`, relatif terhadap folder tempat program dijalankan. Simpan data di luar `build/`, karena build berikutnya menggantinya.

## Daftar periksa

| | |
|---|---|
| `LAHG_ENV=production` | `lahg start` mengisinya, `bin/server` tidak. Dengan nilai ini plugin menolak pengaturan yang tidak aman. |
| HTTPS | Session memerlukannya. Server berbicara HTTP; proxy menambahkan TLS. |
| `publicDir` | Terisi, agar hanya folder itu yang dapat diunduh |
| `exposeErrors` | Tidak dipakai |
| Session | Di basis data (`DatabaseSessionStore`), bukan di memori |
| Rahasia | Di variabel lingkungan, bukan di berkas proyek |
| `LAHG_LOG_FORMAT=json` | Satu objek JSON per request, untuk pengumpul log |
| `LAHG_HEALTH_CHECKS=true` | Untuk yang memulai ulang atau membagi beban |
| Cadangan | Untuk basis data; `lahg` tidak membuatnya |

## Di belakang proxy

Pasang nginx, Caddy, atau load balancer platform Anda di depan. Proxy menangani TLS dan menahan klien yang lambat.

```text
server {
  listen 443 ssl;
  server_name shop.example;

  location / {
    proxy_pass http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header Connection "";
    client_max_body_size 1m;
  }
}
```

- **Teruskan header `Host`.** Perlindungan CSRF membandingkannya dengan `Origin`. Tanpa itu formulir dijawab `403`.
- LAHG tidak membaca `X-Forwarded-For`. `rateLimit()` dan batas percobaan login melihat alamat proxy. Isi `rateLimit(key: ...)` dengan header yang ditulis proxy, dan batasi login di proxy juga.
- Untuk halaman yang memakai [streaming](/docs/data-and-streaming#streaming), matikan buffering: `proxy_buffering off`.
- Tanpa proxy, klien yang mengirim header dengan lambat menahan koneksi sampai dua kali batas `LAHG_IDLE_TIMEOUT`, yaitu empat menit dengan nilai bawaan.

## Sebagai layanan

Contoh untuk systemd:

```text
[Unit]
Description=shop
After=network.target

[Service]
User=shop
WorkingDirectory=/srv/shop
ExecStart=/srv/shop/build/bin/server
Environment=LAHG_ENV=production LAHG_PORT=8080 LAHG_LOG_FORMAT=json
EnvironmentFile=/etc/shop.env
Restart=on-failure
TimeoutStopSec=30

[Install]
WantedBy=multi-user.target
```

Saat menerima `SIGTERM`, server berhenti menerima koneksi baru dan membiarkan request yang masih berjalan selesai, paling lama `LAHG_SHUTDOWN_TIMEOUT` detik.

## Dalam container

```text
FROM dart:3.14 AS build
WORKDIR /app
COPY . .
RUN dart pub get && dart run lahg_cli:lahg build --strict

FROM debian:stable-slim
COPY --from=build /app/build /app
RUN mkdir /data && chown 1000 /data
VOLUME /data
WORKDIR /data
ENV LAHG_ENV=production LAHG_HOST=0.0.0.0 LAHG_PORT=8080 LAHG_LOG_FORMAT=json
USER 1000
EXPOSE 8080
CMD ["/app/bin/server"]
```

`LAHG_HOST=0.0.0.0` diperlukan di sini, karena alamat bawaan hanya menjawab container itu sendiri. Server berjalan di `/data`, jadi `sqlite:data/shop.db` berada di bawah folder itu. Beri volume itu nama agar isinya tetap ada saat container diganti:

```console
docker run -p 8080:8080 -v shop-data:/data shop
```

Bila proyek memakai arsip SDK, taruh arsip Linux di samping `Dockerfile` dan ganti bagian pertamanya:

```text
FROM dart:3.14 AS build
ADD lahg-sdk-1.3.0-linux-x64.tar.gz /opt
ENV PATH="/opt/lahg-sdk-1.3.0/bin:$PATH"
WORKDIR /app
COPY . .
RUN rm -f pubspec_overrides.yaml && lahg sdk use && lahg build --strict
```

## Health check

Dengan `LAHG_HEALTH_CHECKS=true`, server menjawab di dua alamat:

| Alamat | Menjawab |
|---|---|
| `/health/live` | Apakah prosesnya hidup |
| `/health/ready` | Apakah server siap menerima request, termasuk hasil pemeriksaan di `LahgServer(health: ...)` |

`/health/ready` menyatakan `unavailable` begitu server diminta berhenti. `LAHG_DRAIN_DELAY=5` membuatnya tetap melayani lima detik lagi, sampai load balancer mengetahuinya.

## Lebih dari satu server

Proses tidak berbagi apa pun. Pindahkan yang disimpan di memori:

- session ke basis data;
- SQLite ke PostgreSQL, karena berkas SQLite milik satu mesin.

`lahg_cache`, batas request, dan batas percobaan login dihitung per proses. Entri cache yang dibatalkan di satu proses tetap ada di proses lain.

## Migrasi

Migrasi berjalan saat server mulai, satu proses setiap kali. Migrasi yang menghapus data ditolak; jalankan sendiri. Dengan `DATABASE_MIGRATE=false`, server tidak berjalan selama ada migrasi yang belum dijalankan, sehingga migrasi dapat menjadi langkah terpisah.

Selama server diganti satu per satu, kode lama berjalan dengan skema baru. Tambahkan kolom lebih dulu, dan hapus kolom di rilis berikutnya. Lihat [Migrasi](/docs/database#migrasi).

## Header keamanan

Setiap jawaban memuat `X-Content-Type-Options`, `X-Frame-Options`, `Referrer-Policy`, dan `X-Lahg-Version`. Header terakhir memberi tahu versi framework; proxy dapat menghapusnya dengan `proxy_hide_header X-Lahg-Version`. Content-Security-Policy adalah [pilihan Anda](/docs/security#content-security-policy).

## Browser

Pengujian framework menjalankan runtime di Chrome, Firefox, dan WebKit. Versi 1.3.0 tidak diuji di Safari atau di macOS sebelum dirilis. Tautan dan formulir biasa bekerja tanpa skrip.
