import 'dart:io';

import 'package:lahg_render/lahg_render.dart';
import 'package:lahg_server/lahg_server.dart';

import 'store.dart';

/// Artefak runtime klien, relatif terhadap working directory (repo root).
///
/// Ditulis dalam Dart di `packages/lahg_render/bin/runtime.dart`; yang
/// dikompilasi ke JS hanyalah keluaran `dart compile js`.
const _runtimeJs = 'packages/lahg_render/build/lahg.js';

Future<void> main() async {
  // Aplikasi todo dengan persistensi SQLite + client runtime lahg:
  //
  //   apps/todo_app/views/        halaman: beranda.lah -> /, selesai.lah -> /selesai
  //   apps/todo_app/components/   komponen: navbar, stats (island + RPC), todo-list,
  //                               todo-item, tambah-form
  //   apps/todo_app/partials/     potongan UI bersama: footer.lah
  //   apps/todo_app/store.dart    persistensi (SQLite lewat paket lahg_database)
  //   apps/todo_app/data/todos.db file database — direktori data/ privat, tak bisa
  //                               diunduh sebagai aset statis
  //
  // Tiga lapis routing, urut prioritas:
  //   1. code-first  — didaftarkan lewat callback routes: di bawah
  //   2. deklarasi   — export const route = '/x'; di dalam file .lah
  //   3. fallback    — sisa file di views/ jadi route sesuai path-nya
  //
  // Halaman berpenanda `data-lahg-*` dimuat bersama runtime klien, jadi
  // hapus/toggle/tambah menukar fragment tanpa reload. Tanpa JavaScript
  // (atau tanpa runtime) semuanya jatuh kembali ke Post/Redirect/Get.
  //
  // exposeErrors: true hanya untuk pengembangan — di produksi biarkan false
  // agar detail error tidak bocor ke klien (tetap tercatat di stderr).
  openStore();
  final runtimeJs = await _prepareRuntime();

  final app = LahgServer(
    root: 'apps/todo_app',
    port: 1234,
    exposeErrors: true,
    views: 'views',
    clientRuntime: runtimeJs,
    // Form HTML tanpa JavaScript hanya bisa POST; `_method=delete` di dalam
    // body diterjemahkan jadi DELETE sebelum routing (lihat hapus()).
    methodOverride: true,
    // Jembatan Dart -> halaman .lah: halaman tidak bisa mengimpor Dart,
    // jadi baris database dikirim sebagai prop `todos` lewat provider ini.
    // Provider boleh async (FutureOr): serve/renderPageAsync akan meng-await-nya.
    data: (page, params, query) async => {'todos': allTodos()},
    routes: (lahg) {
      // Route code-first: menang atas deklarasi & fallback berbasis file.
      lahg.redirect('/beranda', to: '/');

      // Form action: simpan tugas baru, lalu Post/Redirect/Get (303)
      // supaya refresh tidak mengulang submit. Dengan runtime klien, hasil
      // redirect yang sama di-swap jadi fragment — satu jalur, dua mode.
      lahg.post('/tambah', handler: tambah);

      // Hapus: menerima DELETE asli (runtime klien) maupun POST berisi
      // `_method=delete` (form HTML tanpa JavaScript — HTML hanya bisa
      // mengirim GET/POST).
      lahg.post('/todos/:id', handler: hapus, methods: const {'POST', 'DELETE'});

      // Toggle selesai/belum: checkbox mengirim POST lalu di-swap.
      lahg.post('/todos/:id/toggle', handler: toggle);

      // RPC: panggilan island -> handler Dart -> state penuh kembali
      // (bukan HTML). Papan skor di beranda.lah memanggilnya lewat
      // rpc('todos.refresh', {}) dan state jawabannya me-rebind angkanya.
      lahg.rpc('todos.refresh', (call) async {
        final todos = allTodos();
        final aktif = todos.where((item) => item['selesai'] != true).length;
        return <String, Object?>{
          'nAktif': aktif,
          'nSelesai': todos.length - aktif,
        };
      });

      // Service: kumpulan method RPC yang dipanggil lewat service('todos')
      // di .lah, atau ServiceStub di browser. Setiap method jadi POST
      // /_lahg/rpc/todos.<method>.
      lahg.service('todos', (s) {
        s.method('list', (call) async {
          final todos = allTodos();
          return <String, Object?>{
            'items': todos,
            'count': todos.length,
          };
        });
        s.method('refresh', (call) async {
          final todos = allTodos();
          final aktif = todos.where((item) => item['selesai'] != true).length;
          return <String, Object?>{
            'nAktif': aktif,
            'nSelesai': todos.length - aktif,
          };
        });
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

// ---------------------------------------------------------------------------
// Form actions
// ---------------------------------------------------------------------------

/// Simpan tugas baru dari form tambah.
Future<RedirectResult> tambah(
  HttpRequest request,
  Map<String, String> params,
) async {
  final fields = await request.form();
  final judul = (fields['judul'] ?? '').trim();
  if (judul.isNotEmpty) addTodo(judul);
  return RedirectResult(_kembali(request), status: HttpStatus.seeOther);
}

/// Hapus satu tugas — dua jalur masuk, satu hasil:
///
/// * `DELETE /todos/3` dari runtime klien (dengan `data-lahg-confirm`),
/// * `POST /todos/3` berisi `_method=delete` dari form tanpa JavaScript —
///   `methodOverride: true` sudah menerjemahkannya sebelum routing, jadi
///   [HttpRequest.effectiveMethod] DELETE di kedua kasus.
Future<RedirectResult> hapus(
  HttpRequest request,
  Map<String, String> params,
) async {
  final id = int.tryParse(params['id'] ?? '');
  if (id != null && request.effectiveMethod == 'DELETE') deleteTodo(id);
  return RedirectResult(_kembali(request), status: HttpStatus.seeOther);
}

/// Menukar status selesai/belum selesai satu tugas.
Future<RedirectResult> toggle(
  HttpRequest request,
  Map<String, String> params,
) async {
  final id = int.tryParse(params['id'] ?? '');
  if (id != null) toggleTodo(id);
  return RedirectResult(_kembali(request), status: HttpStatus.seeOther);
}

// ---------------------------------------------------------------------------
// Helpers
// ---------------------------------------------------------------------------

/// Halaman asal permintaan, diambil dari header `Referer`.
///
/// Setelah Post/Redirect/Get pengguna harus kembali ke tempat dia berada —
/// menghapus dari `/selesai` tidak boleh mendarat di `/`. Hanya path+query
/// yang dipakai, sehingga lokasi redirect selalu same-origin.
String _kembali(HttpRequest request) {
  final referer = request.headers.value(HttpHeaders.refererHeader);
  if (referer == null) return '/';
  final uri = Uri.tryParse(referer);
  if (uri == null || !uri.path.startsWith('/')) return '/';
  return uri.query.isEmpty ? uri.path : '${uri.path}?${uri.query}';
}

/// Membangun runtime klien bila sumbernya lebih baru dari artefaknya, lalu
/// mengembalikan path artefak — atau `null` bila tidak tersedia, supaya
/// halaman tidak memuat skrip yang pasti 404.
Future<String?> _prepareRuntime() async {
  try {
    final result = await ClientRuntime().ensureBuilt();
    if (result.built) {
      print(
        'client runtime dibangun dalam ${result.elapsed.inMilliseconds} ms '
        '(${result.bytes} mentah / ${result.gzipBytes} gzip)',
      );
    }
  } on LahgClientException catch (error) {
    stderr.writeln('client runtime gagal dibangun:');
    stderr.writeln(error.message);
    stderr.writeln('halaman tetap jalan; interaksi jatuh ke navigasi penuh.');
  }
  return File(_runtimeJs).existsSync() ? _runtimeJs : null;
}
