// CBZ 批量结果导出器：
//   • PNG  —— 批量阶段已按 `<stem>_page_001.png` 落盘，直传分享；
//   • WebP —— image 包纯 Dart 编码器（encodeWebP，有损 q≈85），体积约减半；
//   • HTML —— 单文件自包含阅读器：每页 JPEG data-URI（通用兼容）+ `Page i / N`
//     页码说明，按自然序排列，发给谁都能直接翻页看。
// 解码/编码全部丢进 Isolate.run（纯 Dart，不碰平台通道），长批次不卡 UI。
//
// 页码是**真实档内页码**（自然序下标，坏页跳过后编号仍与原档对齐），
// 所以 caption/文件名用 pageNo 而不是列表下标——「页码顺序正确」是硬要求。
import 'dart:convert';
import 'dart:io';
import 'dart:isolate';

import 'package:image/image.dart' as img;

/// 导出格式（与 UI ChoiceChip 的选择一一对应）。
enum CbzExportFormat { png, webp, html }

/// 格式 → 人类可读名。
String exportFormatLabel(CbzExportFormat f) => switch (f) {
      CbzExportFormat.png => 'PNG',
      CbzExportFormat.webp => 'WebP',
      CbzExportFormat.html => 'HTML reader',
    };

/// PNG 结果 → 同目录同名 `.webp`（有损；`lossless: false` 必须显式传——
/// image 包该参数默认 true，不传会得到比 PNG 还大的无损 WebP）。
Future<List<File>> exportCbzWebp({
  required List<(int, File)> pages,
  int quality = 85,
}) async {
  final out = <File>[];
  for (final (_, f) in pages) {
    final path = f.path;
    final bytes = await f.readAsBytes();
    final webp = await Isolate.run(() {
      final im = img.decodePng(bytes);
      if (im == null) {
        throw FormatException('Cannot re-decode $path');
      }
      return img.encodeWebP(im, lossless: false, quality: quality, method: 6);
    });
    final target = File('${path.substring(0, path.length - 4)}.webp');
    await target.writeAsBytes(webp, flush: true);
    out.add(target);
  }
  return out;
}

/// 生成自包含 HTML 阅读器（单文件）：流式写盘，页数再多也不会把整包
/// base64 同时堆在内存里。[archiveTotal]＝原档图片页总数（含跳过的坏页），
/// caption 写真实页码 `Page i / archiveTotal`。
Future<File> exportCbzHtml({
  required List<(int, File)> pages,
  required int archiveTotal,
  required String title,
  required String outDir,
}) async {
  final safeTitle = _htmlEscape(title);
  final file = File('$outDir/${_fileStem(title)}_reader.html');
  final sink = file.openWrite();
  try {
    sink.write('''
<!doctype html>
<html lang="en">
<head>
<meta charset="utf-8">
<meta name="viewport" content="width=device-width,initial-scale=1">
<meta name="generator" content="Manga Colorizer v0.7.0">
<title>$safeTitle — Colorized</title>
<style>
  :root { color-scheme: dark; }
  * { box-sizing: border-box; }
  body { margin: 0; background: #14151a; color: #e8e6e3;
         font: 15px/1.5 system-ui, -apple-system, "Segoe UI", Roboto, sans-serif; }
  header { position: sticky; top: 0; z-index: 2; backdrop-filter: blur(8px);
           background: rgba(20,21,26,.92); border-bottom: 1px solid #2a2c33;
           padding: 10px 16px; display: flex; align-items: baseline; gap: 12px; }
  header h1 { font-size: 15px; font-weight: 650; margin: 0; white-space: nowrap;
              overflow: hidden; text-overflow: ellipsis; }
  header .meta { font-size: 12px; color: #9aa0ab; white-space: nowrap; }
  main { max-width: 900px; margin: 0 auto; padding: 12px 10px 48px; }
  figure { margin: 0 0 14px; }
  figure img { width: 100%; height: auto; display: block; border-radius: 8px;
               background: #000; }
  figcaption { text-align: center; font-size: 12px; color: #9aa0ab;
               padding: 6px 0 2px; letter-spacing: .04em; }
  footer { text-align: center; font-size: 12px; color: #6d727c; padding: 8px 0 24px; }
</style>
</head>
<body>
<header><h1>$safeTitle</h1>
<span class="meta">$archiveTotal pages · colorized with Manga Colorizer</span></header>
<main>
''');
    for (final (pageNo, f) in pages) {
      final path = f.path;
      final bytes = await f.readAsBytes();
      final jpeg = await Isolate.run(() {
        final im = img.decodePng(bytes);
        if (im == null) {
          throw FormatException('Cannot re-decode $path');
        }
        return img.encodeJpg(im, quality: 88);
      });
      sink.write(
          '<figure id="page-$pageNo">'
          '<img loading="lazy" alt="Page $pageNo" '
          'src="data:image/jpeg;base64,${base64Encode(jpeg)}">'
          '<figcaption>Page $pageNo / $archiveTotal</figcaption>'
          '</figure>\n');
    }
    sink.write('''
</main>
<footer>Page order and numbering follow the original CBZ · Manga Colorizer v0.7.0</footer>
</body>
</html>
''');
    await sink.flush();
  } finally {
    await sink.close();
  }
  return file;
}

String _htmlEscape(String s) => s
    .replaceAll('&', '&amp;')
    .replaceAll('<', '&lt;')
    .replaceAll('>', '&gt;')
    .replaceAll('"', '&quot;');

/// 标题 → HTML 文件名前缀（与 zip_reader.cbzFileStem 同规则，独立一份
/// 避免导出层反向依赖读取层）。
String _fileStem(String raw) {
  var name = raw.replaceAll(RegExp(r'[^A-Za-z0-9._\- ]'), '_').trim();
  if (name.isEmpty) name = 'chapter';
  return name;
}
