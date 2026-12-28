---
title: API compiler
description: Referensi lahg_compiler, yaitu mengompilasi berkas .lah, membaca diagnostic, dan memperluas compiler serta build lewat plugin.
section: Referensi API
---

`lahg_compiler` mengubah berkas `.lah` menjadi dokumen HTML beserta CSS dan data island-nya. Server memakainya untuk Anda. Pakai langsung bila Anda membuat alat bantu, me-render halaman tanpa server, atau menulis plugin.

```dart
import 'package:lahg_compiler/lahg_compiler.dart';
```

`lahg_server` mengekspor semua nama ini. Bagian [Nama tingkat lanjut](#nama-tingkat-lanjut) memuat nama yang dapat berubah di versi minor; selain itu semuanya stable.

## Mengompilasi

### LahgCompiler

Satu pintu masuk yang mengembalikan HTML, CSS, data hydration, dan diagnostic sekaligus. Kesalahan di sumber `.lah` tidak dilempar, melainkan muncul di `diagnostics`.

```dart
LahgCompiler({String? root, CompilerConfig? config, CompilerOptions? options, PluginRegistry? plugins})
```

| Parameter | Arti |
|---|---|
| `root` | Folder tempat import relatif dicari. |
| `config` | [`CompilerConfig`](/docs/api-core#compilerconfig), diperiksa saat dibuat. |
| `options` | [`CompilerOptions`](#compileroptions) bawaan untuk setiap pemanggilan. |
| `plugins` | Registry berisi plugin compiler. Panggil `await initialize()` sebelum mengompilasi. |

```dart
CompilationResult compile(String source, {String? filename, Map<Object?, Object?>? globals, CompilerOptions? options})
CompilationResult compileFile(File file, {Map<Object?, Object?>? globals, CompilerOptions? options})
CompilationResult compileDocument(String source, {String? filename, Map<Object?, Object?>? globals, Map<Object?, Object?>? props, CompilerOptions? options})
CompilationResult compilePage(File file, {Map<Object?, Object?>? props, Map<Object?, Object?>? globals, CompilerOptions? options})
```

| Method | Masukan | Hasil |
|---|---|---|
| `compile` | Teks sumber | Potongan markup |
| `compileFile` | Berkas | Potongan markup |
| `compileDocument` | Teks sumber dengan export default | Dokumen lengkap |
| `compilePage` | Berkas halaman | Dokumen lengkap |

`props` diteruskan ke komponen halaman, `globals` menjadi nama yang dikenal seluruh modul. `options` yang Anda berikan pada satu pemanggilan **menggantikan** seluruh opsi milik compiler, bukan digabung per field.

Exception dari fungsi Dart yang Anda berikan lewat `globals` atau `props` diteruskan apa adanya. `initialize` setelah `dispose` melempar `LifecycleError` dengan kode `LAHG_CORE1301`.

```dart
import 'package:lahg_compiler/lahg_compiler.dart';

void main() {
  final compiler = LahgCompiler();
  final result = compiler.compileDocument('''
function Hello({ name }) {
  return <h1>Halo {name}</h1>;
}
export default Hello;
''', filename: 'hello.lah', props: {'name': 'Mira'});

  if (!result.success) {
    result.errors.forEach(print);
    return;
  }
  print(result.html);
}
```

### CompilerOptions

```dart
CompilerOptions({
  String filename = '<source>',
  String lang = 'en',
  bool asDocument = false,
  bool emitHydration = true,
  String? runtimeScriptUrl,
  bool warningsAsErrors = false,
  String? title,
  Map<String, String> meta = const <String, String>{},
  Map<String, String> link = const <String, String>{},
})
```

| Parameter | Arti |
|---|---|
| `filename` | Nama yang muncul di diagnostic. |
| `lang` | Atribut `lang` pada `<html>`. |
| `asDocument` | `compile` dan `compileFile` menghasilkan dokumen lengkap. |
| `emitHydration` | Menyertakan data island di dokumen. |
| `runtimeScriptUrl` | Alamat runtime browser yang dimuat dokumen. Tanpa nilai ini tidak ada skrip. |
| `warningsAsErrors` | Peringatan membuat `success` bernilai `false`. |
| `title` | Judul dokumen, menggantikan `<title>` halaman. |
| `meta`, `link` | Elemen `<meta>` dan `<link>` tambahan. |

`copyWith(...)` menyalin opsi dengan perubahan. `validate()` melempar `ConfigurationError` dengan kode `LAHG_CORE1130` sampai `LAHG_CORE1135` untuk nilai yang tidak masuk akal.

### CompilationResult

| Anggota | Arti |
|---|---|
| `success` | `true` bila tidak ada error. |
| `html` | Markup atau dokumen. |
| `css` | CSS yang dikumpulkan. |
| `hydration` | [`HydrationPayload`](#hydrationpayload), atau `null`. |
| `hydrationOrEmpty` | Payload yang sama, atau payload kosong sebagai ganti `null`. |
| `diagnostics` | Semua [`Diagnostic`](#diagnostic). |
| `errors`, `warnings` | Diagnostic menurut tingkatnya. |
| `filename` | Nama sumbernya. |

### PageCompiler

Merakit berkas halaman menjadi dokumen. Server memilikinya sebagai `app.compiler`. Berbeda dengan `LahgCompiler`, kesalahan di sumber dilempar sebagai exception.

```dart
PageCompiler({
  required LahgRuntime runtime,
  String lang = 'en',
  void Function(String)? onWarning,
  String? runtimeScriptUrl,
  bool embedHydration = true,
  String? titleOverride,
  Map<String, String> meta = const <String, String>{},
  Map<String, String> link = const <String, String>{},
})
```

| Method | Kembalian |
|---|---|
| `render(File file, {props})` | Dokumen sebagai `String` |
| `renderResult(File file, {props, globals})` | [`RenderResult`](#renderresult) |
| `renderSource(String source, {required String filename, props, globals})` | `RenderResult` dari teks |
| `renderAsync(File file, {props, globals})` | Dokumen, setelah semua `Future` di props selesai |
| `renderResultAsync(File file, {props, globals})` | `RenderResult`, setelah semua `Future` selesai |
| `renderStreamed(File file, {props, globals, required write})` | Mengirim dokumen bertahap lewat `write(html, last: ...)`; mengembalikan `RenderResult` bila tidak ada yang perlu ditunggu |

`onWarning` menerima setiap peringatan, misalnya handler yang tidak dapat dijalankan browser. Method sinkron menolak `Future` di props.

```dart
import 'dart:io';

import 'package:lahg_compiler/lahg_compiler.dart';

Future<void> main() async {
  final compiler = PageCompiler(
    runtime: LahgRuntime(root: '.'),
    lang: 'id',
    onWarning: stderr.writeln,
  );
  final html = await compiler.renderAsync(
    File('views/index.lah'),
    props: {'items': Future.value(['Teh', 'Kopi'])},
  );
  File('index.html').writeAsStringSync(html);
}
```

### RenderResult

| Anggota | Arti |
|---|---|
| `html` | Markup atau dokumen. |
| `css` | CSS dari render ini saja. |
| `styleTag()` | CSS itu dalam elemen `<style>`; kosong bila tidak ada. |
| `state` | State awal setiap island, menurut id island. |
| `warnings` | Peringatan sebagai teks. |
| `hydration`, `hydrationOrEmpty` | [`HydrationPayload`](#hydrationpayload). |

### Deferred

```dart
Deferred<T>(Future<T> future)
```

Menandai props yang boleh menyusul. Halaman menunggunya hanya di tempat `<Await>` menampilkannya. Lihat [Data dan streaming](/docs/data-and-streaming#streaming).

### HydrationPayload

Data yang dibaca runtime browser: daftar island, state awalnya, dan perubahan yang dipicu setiap event. Isinya data, bukan kode.

| Anggota | Arti |
|---|---|
| `islands` | Daftar `HydrationIsland`: `id`, `component`, `state`, `events`, `updates`, `rpcs`, `queries`. |
| `isEmpty` | Tidak ada island. |
| `encode()` | JSON ringkas. |
| `embeddableJson()` | JSON yang aman ditaruh di dalam `<script>`. |
| `scriptTag()` | Elemen `<script>` lengkap; kosong bila tidak ada island. |
| `HydrationPayload.schemaVersion` | Versi formatnya. |

Class ini stable, tetapi format JSON-nya bersifat internal dan dapat berubah di versi minor.

## Diagnostic

### Diagnostic

Satu error atau peringatan beserta letaknya.

```dart
Diagnostic({
  required String code,
  required String message,
  required DiagnosticSeverity severity,
  int? line,
  int? column,
  String? file,
  String? expected,
  String? received,
  SourceSpan? span,
  String? suggestion,
})
```

`severity` adalah `DiagnosticSeverity.error` atau `DiagnosticSeverity.warning`; `isError` memeriksanya. `suggestion` berisi saran perbaikan bila ada. `toJson()` dan `Diagnostic.fromJson(json)` mengubahnya dari dan ke JSON. Bandingkan `code`, bukan `message`.

### LahgErrorCodes

Kode diagnostic sebagai konstanta.

| Kode | Konstanta | Arti |
|---|---|---|
| `LAHG1001` | `unexpectedClosingTag` | Tag penutup yang tidak diharapkan |
| `LAHG1002` | `missingClosingTag` | Tag penutup tidak ada |
| `LAHG1003` | `unexpectedTokenInJsx` | Token yang tidak diharapkan di dalam markup |
| `LAHG1004` | `unterminatedString` | String tidak ditutup |
| `LAHG1005` | `unterminatedTemplate` | Template literal tidak ditutup |
| `LAHG1006` | `unexpectedCharacter` | Karakter yang tidak dikenal |
| `LAHG1007` | `unexpectedToken` | Token yang tidak diharapkan |
| `LAHG1008` | `expectedToken` | Token tertentu diharapkan, yang ditemukan lain |
| `LAHG1009` | `undefinedVariable` | Nama tidak dikenal |
| `LAHG1010` | `notAFunction` | Yang dipanggil bukan fungsi |
| `LAHG1011` | `missingDefaultExport` | Modul tidak memiliki export default |
| `LAHG1012` | `invalidAssignmentTarget` | Sasaran penugasan tidak valid |
| `LAHG1013` | `unsupportedFeature` | Fitur yang tidak ada dalam bahasa ini, misalnya `await` |
| `LAHG1014` | `importNotFound` | Berkas atau paket yang diimpor tidak ditemukan |
| `LAHG1015` | `exportNotFound` | Nama yang diimpor tidak diekspor modul itu |
| `LAHG1016` | `duplicateExport` | Export yang sama dideklarasikan dua kali |
| `LAHG1017` | `nativeError` | Fungsi Dart yang dipanggil halaman melempar error |
| `LAHG1018` | `invalidCycleCall` | Method `cycle` diberi sesuatu yang tidak diterimanya, misalnya opsi yang tidak dikenal |
| `LAHG2001` | `nonAnalyzableHandler` | Peringatan: bagian ini tidak dapat dijalankan atau mengikuti state di browser |
| `LAHG2002` | `unserializableState` | Peringatan: nilai state tidak dapat menjadi JSON dan diubah menjadi teks |
| `LAHG2003` | `unusedImport` | Peringatan: import tidak dipakai |

## Plugin compiler

### CompilerPlugin

Mixin untuk [`LahgPlugin`](/docs/api-core#lahgplugin) yang mengubah atau memeriksa modul. Semua method memiliki implementasi bawaan yang tidak berbuat apa-apa.

```dart
void transformSource(SourceEditor source)
List<Statement> transformModule(ParsedModule module)
Iterable<Diagnostic> check(ParsedModule module)
String transformStylesheet(String css, String path)
String transformDocument(String html, String path)
```

| Method | Dipanggil untuk |
|---|---|
| `transformSource` | Teks setiap modul, sebelum diurai |
| `transformModule` | Pohon sintaks setiap modul |
| `check` | Setiap modul setelah diubah; mengembalikan masalah yang ditemukan |
| `transformStylesheet` | Setiap stylesheet yang diimpor |
| `transformDocument` | Setiap halaman yang sudah jadi |

Masukan yang sama harus memberi hasil yang sama. Letak error selalu mengacu ke teks asli.

```dart
import 'package:lahg_compiler/lahg_compiler.dart';
import 'package:lahg_core/lahg_core.dart';

class YearStamp extends LahgPlugin with CompilerPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.year',
    version: '1.0.0',
    description: 'Mengganti @year dengan tahun.',
  );

  @override
  void transformSource(SourceEditor source) =>
      source.replaceAll('@year', (_) => '2026');
}
```

### SourceEditor

Teks modul yang dapat diubah tanpa kehilangan letak aslinya. `text` adalah teks saat plugin menerimanya, `path` nama modulnya. Semua offset mengacu ke `text`, jadi urutan perubahan tidak berpengaruh.

| Method | Arti |
|---|---|
| `replace(int start, int end, String replacement)` | Mengganti `text[start, end)`. |
| `insert(int offset, String inserted)` | Menyisipkan sebelum `offset`. |
| `replaceAll(Pattern pattern, String Function(Match) replacement)` | Mengganti setiap kecocokan. |

Dua perubahan pada karakter yang sama melempar `StateError`.

### ParsedModule

`path` dan `statements`, yaitu pohon sintaks modul. Node pohonnya bertingkat advanced.

## Plugin build

### BuildPlugin

Mixin untuk plugin yang ikut dalam `lahg build`. Method berjalan dalam urutan ini:

```dart
FutureOr<void> beforeBuild(BuildContext build)
FutureOr<List<int>?> processFile(StaticFile file, BuildContext build)
FutureOr<void> finishFiles(StaticFiles files, BuildContext build)
FutureOr<void> afterBuild(BuildSummary summary, BuildContext build)
```

| Method | Kapan |
|---|---|
| `beforeBuild` | Sebelum apa pun dibaca. Berkas yang ditulis ke proyek di sini ikut dalam build. |
| `processFile` | Untuk setiap berkas statis. Mengembalikan isi baru, atau `null` bila tidak berubah. |
| `finishFiles` | Setelah semua berkas diproses, sebelum minify dan penentuan alamat. |
| `afterBuild` | Setelah build baru terpasang. |

Kegagalan di salah satunya menggagalkan build dan membiarkan build lama tetap ada, kecuali di `afterBuild`.

```dart
import 'package:lahg_server/lahg_server.dart';

class Robots extends LahgPlugin with BuildPlugin {
  @override
  PluginInfo get info => const PluginInfo(
    id: 'acme.robots',
    version: '1.0.0',
    description: 'Menulis robots.txt.',
  );

  @override
  void finishFiles(StaticFiles files, BuildContext build) =>
      files.writeText('/robots.txt', 'User-agent: *\nAllow: /\n');
}
```

### Objek untuk plugin build

| Tipe | Anggota |
|---|---|
| `BuildContext` | `name`, `directory` (path absolut proyek), `report(Diagnostic problem)` |
| `StaticFile` | `url`, `bytes`, `text` |
| `StaticFiles` | `urls`, `files['/logo.svg']`, `write(url, bytes)`, `writeText(url, text)`, `remove(url)` |
| `BuildSummary` | `output`, `pages`, `files`, `bytes`, `elapsed`, `addresses` (alamat akhir setiap berkas) |

`report` dengan sebuah error menggagalkan build setelah method itu selesai, sehingga beberapa masalah dapat dilaporkan sekaligus.

## Nama tingkat lanjut

Nama berikut dapat berubah di versi minor mana pun.

| Nama | Kegunaan |
|---|---|
| `LahgRuntime` | Memuat dan menjalankan modul; dibutuhkan constructor `PageCompiler` |
| `Lexer`, `Parser`, `Token`, `TokenType` | Dari teks ke pohon sintaks |
| `Statement`, `Expression`, `JsxNode`, dan turunannya | Node pohon sintaks |
| `AstRewriter`, `childrenOf`, `printExpression`, `referencedNames` | Menelusuri dan mengubah pohon sintaks |
| `Evaluator`, `Scope`, `RenderContext`, `Island`, `UICycle` | Bagian dalam render |
| `ModuleGraph`, `shakeModules`, `optimizeModule`, `minifyCss` | Bagian dalam build |
| `HtmlDocument`, `CssRegistry`, `AssetManifest`, `PackageConfig` | Kerangka HTML, CSS, alamat berkas, dan pencarian paket |
| `SourceSpan`, `SourceLocation`, `SourceMapping` | Letak di dalam sumber |
| `LahgException`, `ParseException`, `LexerException` | Error yang dilempar `PageCompiler` dan `LahgRuntime` |
| `diagnosticOf`, `sourceSpanOf` | Mengubah error menjadi `Diagnostic`, atau mencari letaknya |
| `escapeHtml`, `contentHash`, `rewriteCssUrls`, `rewriteHtmlAssets`, `styleObjectToCss` | Fungsi bantu |

Library `package:lahg_compiler/plugin_host.dart` bersifat internal.
