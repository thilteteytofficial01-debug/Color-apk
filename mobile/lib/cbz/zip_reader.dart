// 随机访问 CBZ/ZIP 读取器：只解析中央目录 + 按需 seek 单条目，整包永不
// 物化进内存（300MB 漫画档也能在低端机上开）。供全自动页的 CBZ 批量上色
// （auto_panel.dart）使用。
//
// 页面顺序＝自然序（natural sort）：page_2 在 page_10 之前，纯字典序会把
// page_10 排到 page_2 前面——CBZ 页码必须按数字感知排序才「页码顺序正确」。
// 只暴露图片条目（png/jpg/jpeg/webp/bmp/gif），跳过目录、隐藏文件与
// __MACOSX 等杂物。CRC-32 用本文件自备的查表实现校验（package:crypto 只有
// 哈希没有 CRC；损坏页由批量流程逐页兜底，不炸整包）。
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// CRC-32（IEEE 802.3，ZIP/CD-ROM 同款多项式 0xEDB88320）——package:crypto
/// 只有哈希没有 CRC，故自备 256 项查表法（每字节 1 次查表，5MB 页 <20ms）。
final List<int> _crcTable = () {
  final t = <int>[];
  for (var i = 0; i < 256; i++) {
    var c = i;
    for (var k = 0; k < 8; k++) {
      c = (c & 1) != 0 ? (c >> 1) ^ 0xEDB88320 : c >> 1;
    }
    t.add(c);
  }
  return t;
}();

int _crc32(List<int> data) {
  var crc = 0xFFFFFFFF;
  for (final b in data) {
    crc = _crcTable[(crc ^ b) & 0xFF] ^ (crc >> 8);
  }
  return (crc ^ 0xFFFFFFFF) & 0xFFFFFFFF;
}

/// 归档内的一页图片（顺序＝自然序下标）。
class CbzPage {
  const CbzPage({
    required this.name,
    required this.method,
    required this.crc32,
    required this.compressedSize,
    required this.uncompressedSize,
    required this.localHeaderOffset,
  });

  /// 条目完整路径（可能含子目录，如 `Vol.1/page_003.png`）。
  final String name;

  /// 0=stored，8=deflate（CBZ 只会出现这两种）。
  final int method;
  final int crc32;
  final int compressedSize;
  final int uncompressedSize;
  final int localHeaderOffset;
}

/// 打开的归档：持有文件句柄，按 [pages] 顺序逐页读取，用完 [close]。
class CbzArchive {
  CbzArchive._(this._raf, this.pages, this.sourcePath);

  final RandomAccessFile _raf;

  /// 自然序图片页（过滤后）。
  final List<CbzPage> pages;

  /// 源文件路径（导出文件名取自它）。
  final String sourcePath;

  static const _imageExts = {
    'png',
    'jpg',
    'jpeg',
    'webp',
    'bmp',
    'gif',
  };

  /// 打开 .cbz/.zip：定位 EOCD → 解析中央目录 → 过滤图片 → 自然序。
  /// 非 ZIP / Zip64 / 损坏档抛 [FormatException]。
  static Future<CbzArchive> open(File file) async {
    final raf = await file.open();
    try {
      final size = await raf.length();
      if (size < 22) {
        throw const FormatException('File too small to be a ZIP archive');
      }
      // EOCD 记录（含注释）最长 22+0xFFFF；只读尾部即可。
      final tailLen = size < 0xFFFF + 22 ? size : 0xFFFF + 22;
      await raf.setPosition(size - tailLen);
      final tail = await raf.read(tailLen);
      final eocdPos = _findEocd(tail);
      if (eocdPos < 0) {
        throw const FormatException(
            'ZIP end-of-directory not found (not a CBZ/ZIP file?)');
      }
      final view = ByteData.sublistView(tail, eocdPos);
      final entriesTotal = view.getUint16(10, Endian.little);
      final cdSize = view.getUint32(12, Endian.little);
      final cdOffset = view.getUint32(16, Endian.little);
      if (entriesTotal == 0xFFFF || cdSize == 0xFFFFFFFF || cdOffset == 0xFFFFFFFF) {
        throw const FormatException('Zip64 archives are not supported');
      }
      if (cdOffset + cdSize > size) {
        throw const FormatException('Central directory out of range (corrupt?)');
      }
      await raf.setPosition(cdOffset);
      final cd = await raf.read(cdSize);
      final pages = <CbzPage>[];
      var pos = 0;
      while (pos + 46 <= cd.length) {
        final view2 = ByteData.sublistView(cd, pos);
        if (view2.getUint32(0, Endian.little) != 0x02014b50) {
          throw const FormatException('Bad central directory entry (corrupt?)');
        }
        final flags = view2.getUint16(8, Endian.little);
        final method = view2.getUint16(10, Endian.little);
        final crc = view2.getUint32(16, Endian.little);
        final compSize = view2.getUint32(20, Endian.little);
        final uncompSize = view2.getUint32(24, Endian.little);
        final nameLen = view2.getUint16(28, Endian.little);
        final extraLen = view2.getUint16(30, Endian.little);
        final commentLen = view2.getUint16(32, Endian.little);
        final localOffset = view2.getUint32(42, Endian.little);
        if (pos + 46 + nameLen > cd.length) {
          throw const FormatException('Truncated central directory');
        }
        final nameBytes = cd.sublist(pos + 46, pos + 46 + nameLen);
        // 名字一律 UTF-8 宽容解码（bit11 只是声明位；坏名字退化为替换符，
        // 只影响日志不影响排序稳定性），比严格模式少一类整档打不开的故障。
        final name = utf8.decode(nameBytes, allowMalformed: true);
        pos += 46 + nameLen + extraLen + commentLen;
        if ((flags & 0x1) != 0) continue; // 加密条目读不了，跳过
        if (name.isEmpty || name.endsWith('/')) continue; // 目录
        if (name.startsWith('__MACOSX/') || name.contains('/__MACOSX/')) {
          continue;
        }
        final base = name.split('/').last;
        if (base.startsWith('.')) continue; // .DS_Store 等
        final dot = base.lastIndexOf('.');
        final ext =
            dot < 0 ? '' : base.substring(dot + 1).toLowerCase();
        if (!_imageExts.contains(ext)) continue;
        pages.add(CbzPage(
          name: name,
          method: method,
          crc32: crc,
          compressedSize: compSize,
          uncompressedSize: uncompSize,
          localHeaderOffset: localOffset,
        ));
      }
      pages.sort((a, b) => naturalCompare(a.name, b.name));
      return CbzArchive._(raf, pages, file.path);
    } on Object {
      await raf.close();
      rethrow;
    }
  }

  /// 读出单页图片字节（seek 到本地头 → 跳过 name/extra → 解压 → 校验）。
  /// 本地头里的 size 在 data-descriptor 档中为 0，一律以中央目录为准。
  Future<Uint8List> readPage(CbzPage page) async {
    await _raf.setPosition(page.localHeaderOffset);
    final head = await _raf.read(30);
    if (head.length < 30 ||
        ByteData.sublistView(head).getUint32(0, Endian.little) != 0x04034b50) {
      throw FormatException('Bad local header for ${page.name}');
    }
    final hv = ByteData.sublistView(head);
    final nameLen = hv.getUint16(26, Endian.little);
    final extraLen = hv.getUint16(28, Endian.little);
    await _raf.setPosition(page.localHeaderOffset + 30 + nameLen + extraLen);
    final data = await _raf.read(page.compressedSize);
    if (data.length != page.compressedSize) {
      throw FormatException('Truncated entry: ${page.name}');
    }
    // if/else（而非 switch 语句）：final 变量的必达赋值在所有路径上一目了然。
    final Uint8List out;
    if (page.method == 0) {
      out = data;
    } else if (page.method == 8) {
      out = Uint8List.fromList(ZLibDecoder(raw: true).convert(data));
    } else {
      throw FormatException(
          'Unsupported compression method ${page.method} for ${page.name}');
    }
    if (page.uncompressedSize != 0 && out.length != page.uncompressedSize) {
      throw FormatException('Size mismatch (corrupt): ${page.name}');
    }
    if (page.crc32 != 0 && _crc32(out) != page.crc32) {
      throw FormatException('CRC mismatch (corrupt): ${page.name}');
    }
    return out;
  }

  Future<void> close() => _raf.close();

  /// 从尾部向前找 EOCD 签名（50 4b 05 06）；要求注释长度与文件尾严格对齐，
  /// 避免把数据里的巧合签名当目录。找不到返回 -1。
  static int _findEocd(Uint8List tail) {
    for (var i = tail.length - 22; i >= 0; i--) {
      if (tail[i] != 0x50 ||
          tail[i + 1] != 0x4b ||
          tail[i + 2] != 0x05 ||
          tail[i + 3] != 0x06) {
        continue;
      }
      final commentLen =
          ByteData.sublistView(tail, i + 20, i + 22).getUint16(0, Endian.little);
      if (i + 22 + commentLen == tail.length) return i;
    }
    return -1;
  }
}

/// 自然序（数字感知）比较：按数字段比较数值，其余按字符（忽略大小写）。
/// `page_2` < `page_10`，`Vol.1` < `Vol.10`；数值相同再按原文稳定决胜。
int naturalCompare(String a, String b) {
  var i = 0, j = 0;
  while (i < a.length && j < b.length) {
    final ca = a.codeUnitAt(i);
    final cb = b.codeUnitAt(j);
    final da = ca >= 0x30 && ca <= 0x39;
    final db = cb >= 0x30 && cb <= 0x39;
    if (da && db) {
      var i2 = i;
      while (i2 < a.length) {
        final c = a.codeUnitAt(i2);
        if (c < 0x30 || c > 0x39) break;
        i2++;
      }
      var j2 = j;
      while (j2 < b.length) {
        final c = b.codeUnitAt(j2);
        if (c < 0x30 || c > 0x39) break;
        j2++;
      }
      final na = a.substring(i, i2);
      final nb = b.substring(j, j2);
      final va = na.replaceFirst(RegExp(r'^0+(?=\d)'), '');
      final vb = nb.replaceFirst(RegExp(r'^0+(?=\d)'), '');
      if (va.length != vb.length) return va.length - vb.length;
      final byVal = va.compareTo(vb);
      if (byVal != 0) return byVal;
      // 数值相同（如 01 vs 1）：按原文决胜，保证比较器全序稳定。
      final byRaw = na.compareTo(nb);
      if (byRaw != 0) return byRaw;
      i = i2;
      j = j2;
      continue;
    }
    final la = _lower(ca);
    final lb = _lower(cb);
    if (la != lb) return la - lb;
    i++;
    j++;
  }
  return (a.length - i) - (b.length - j);
}

int _lower(int c) => (c >= 0x41 && c <= 0x5A) ? c + 0x20 : c;

/// 归档文件名 → 导出文件名前缀：去扩展名、去路径，仅保留
/// 字母数字与 `._- `（空格保留可读性），空则回退 `chapter`。
String cbzFileStem(String path) {
  var name = path.split(RegExp(r'[/\\]')).last;
  final dot = name.lastIndexOf('.');
  if (dot > 0) name = name.substring(0, dot);
  final cleaned = name.replaceAll(RegExp(r'[^A-Za-z0-9._\- ]'), '_').trim();
  return cleaned.isEmpty ? 'chapter' : cleaned;
}
