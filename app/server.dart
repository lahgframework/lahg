import 'dart:convert';
import 'dart:io';

import 'package:lahg_server/lahg_server.dart';

import 'store.dart';

Future<void> main() async {
  // Aplikasi todo dengan persistensi SQLite + form action dinamis:
  //
  //   app/views/        halaman: index.lah -> /, selesai.lah -> /selesai
  //   app/components/   komponen: navbar, todo-list, todo-item, tambah-form
  //   app/partials/     potongan UI bersama: footer.lah
  //   app/store.dart    persistensi (SQLite lewat paket lahg_database)
  //   data/todos.db     file database — DI LUAR root web, tak bisa diunduh
  //
  // Tiga lapis routing, urut prioritas:
  //   1. code-first  — didaftarkan lewat callback routes: di bawah
  //   2. deklarasi   — export const route = '/x'; di dalam file .lah
  //   3. fallback    — sisa file di views/ jadi route sesuai path-nya
  //
  // exposeErrors: true hanya untuk pengembangan — di produksi biarkan false
  // agar detail error tidak bocor ke klien (tetap tercatat di stderr).
  openStore();

  final app = LahgServer(
    root: 'app',
    port: 1234,
    exposeErrors: true,
    views: 'views',
    // Jembatan Dart -> halaman .lah: halaman tidak bisa mengimpor Dart,
    // jadi baris database dikirim sebagai prop `todos` lewat provider ini.
    data: (page, params, query) => {'todos': allTodos()},
    routes: (lahg) {
      // Route code-first: menang atas deklarasi & fallback berbasis file.
      lahg.redirect('/beranda', to: '/');

      // Form action: simpan tugas baru, lalu Post/Redirect/Get (303 -> /)
      // supaya refresh tidak mengulang submit.
      lahg.post('/tambah', handler: (request, params) async {
        final body = await utf8.decoder.bind(request).join();
        final fields = Uri.splitQueryString(body);
        final judul = (fields['judul'] ?? '').trim();
        if (judul.isNotEmpty) addTodo(judul);
        return RedirectResult('/', status: HttpStatus.seeOther);
      });
    },
  );
  final server = await app.start();

  final routes = <String>{
    ...app.lahg.routes.patterns,
    ...app.lahg.declaredRoutes.map((route) => route.pattern),
    ...app.lahg.pages,
  }.toList()
    ..sort();

  print('server listening at http://${server.address.address}:${server.port}');
  print('routes: ${routes.join(', ')}');
}
