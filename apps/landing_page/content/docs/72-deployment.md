---
title: Deployment
description: Build produksi, pengaturan server, proxy, dan container.
section: Pengujian dan rilis
---

Bangun aplikasi, kemudian jalankan hasilnya:

```console
lahg build --strict
lahg start
```

`lahg build` menghasilkan folder `build/` yang berisi program, halaman, dan berkas statis. Dengan `--strict`, peringatan juga menggagalkan build. `lahg start` menjalankan hasilnya di komputer yang sama.

Hasil build dapat dijalankan tanpa Dart SDK, tetapi hanya pada sistem operasi dan jenis prosesor yang sama dengan komputer tempat build dibuat. Di server Linux, jalankan programnya secara langsung:

```console
LAHG_ENV=production ./build/bin/server
```

Simpan data di luar `build/`, karena build berikutnya mengganti folder tersebut.

## Variabel lingkungan

| Variabel | Nilai bawaan | Kegunaan |
|---|---|---|
| `LAHG_ENV` | Menurut perintah | `production` menolak pengaturan yang tidak aman. `bin/server` tidak mengisinya. |
| `LAHG_HOST` | `127.0.0.1` | Alamat server; `0.0.0.0` untuk semua alamat |
| `LAHG_PORT` | 8080 | Port |
| `LAHG_LOG_FORMAT` | `text` | `json` untuk pengumpul log |
| `LAHG_HEALTH_CHECKS` | `false` | Menyediakan `/health/live` dan `/health/ready` |
| `SESSION_SECURE` | `true` | Cookie session hanya melalui HTTPS |

LAHG tidak membaca berkas `.env`. Isi variabel melalui shell, pengelola layanan, atau platform hosting.

## Proxy

Server LAHG menggunakan HTTP. Tempatkan proxy di depannya untuk menyediakan HTTPS, misalnya nginx:

```text
server {
  listen 443 ssl;
  server_name tugas.example;

  location / {
    proxy_pass http://127.0.0.1:8080;
    proxy_http_version 1.1;
    proxy_set_header Host $host;
    proxy_set_header Connection "";
  }
}
```

Header `Host` harus diteruskan. Tanpa header tersebut, formulir dan server function dijawab `403` setelah session dipasang.

## Container

```text
FROM dart:3.14 AS build
ADD https://github.com/lahgframework/lahg/releases/download/v2.2.0/lahg-sdk-2.2.0-linux-x64.tar.gz /tmp/lahg.tar.gz
RUN tar -xzf /tmp/lahg.tar.gz -C /opt
ENV PATH="/opt/lahg-sdk-2.2.0/bin:$PATH"
WORKDIR /app
COPY . .
RUN rm -f pubspec_overrides.yaml && lahg sdk use && lahg build --strict

FROM debian:stable-slim
COPY --from=build /app/build /app
RUN mkdir /data && chown 1000 /data
VOLUME /data
WORKDIR /data
ENV LAHG_ENV=production LAHG_HOST=0.0.0.0
USER 1000
EXPOSE 8080
CMD ["/app/bin/server"]
```

Alamat `sqlite:data/app.db` berada di dalam volume `/data`. Bangun image, kemudian jalankan dengan volume bernama agar data tetap tersimpan ketika container diganti:

```console
docker build -t tugas .
docker run -p 8080:8080 -v tugas-data:/data tugas
```

Jika aplikasi menggunakan login, tambahkan `-e APP_SECRET=…` pada perintah `docker run`. Cookie session tetap memerlukan HTTPS.

## Daftar periksa

- `LAHG_ENV=production` sudah diisi dan situs dibuka melalui HTTPS.
- `publicDir` sudah diisi, sehingga hanya folder tersebut yang dapat diunduh.
- Kata sandi dan kunci disimpan di variabel lingkungan, bukan di repository.
- Session disimpan di basis data.
- Basis data dicadangkan secara berkala. LAHG tidak membuat cadangan.
- Header keamanan sudah dipasang di dalam `routes`:

```dart
import 'package:lahg_server/lahg_server.dart';

void routes(Lahg app) {
  app.use(securityHeaders(contentSecurityPolicy: hydrationSafeCsp));
}
```

Untuk menjalankan lebih dari satu server, gunakan PostgreSQL, karena berkas SQLite hanya dapat digunakan di satu komputer.
