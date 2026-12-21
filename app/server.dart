import 'package:lahg_server/lahg_server.dart';

Future<void> main() async {
  // Aplikasi todo sederhana (static — belum ada handler dinamis):
  //
  //   app/views/        halaman: index.lah -> /, selesai.lah -> /selesai
  //   app/components/   komponen: navbar, todo-list, todo-item, tambah-form,
  //                     data.lah (data statis bersama lewat named export)
  //   app/partials/     potongan UI bersama: footer.lah
  //   app/favicon.svg   aset statis
  //
  // Tiga lapis routing, urut prioritas:
  //   1. code-first  — didaftarkan lewat callback routes: di bawah
  //   2. deklarasi   — export const route = '/x'; di dalam file .lah
  //   3. fallback    — sisa file di views/ jadi route sesuai path-nya
  //
  // exposeErrors: true hanya untuk pengembangan — di produksi biarkan false
  // agar detail error tidak bocor ke klien (tetap tercatat di stderr).
  final app = LahgServer(
    root: 'app',
    port: 1234,
    exposeErrors: true,
    views: 'views',
    routes: (lahg) {
      // Route code-first: menang atas deklarasi & fallback berbasis file.
      lahg.redirect('/beranda', to: '/');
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
