// 「全自动」上色的编排视图 [AutoTab]：权重缺失 → 许可提示 + 引导下载；就绪 →
// 选图 → isolate 推理（进度条 + 取消）→ 预览/分享。推理本身在 AutoEngine（见
// onnx/auto_service.dart），本视图只做编排：权重目录经 path_provider 解析，
// 下载进度按 ~1% 节流重绘。由 screens/auto_screen.dart 承载为「全自动」目的地。
// CBZ 批量同页编排：选档（cbz/zip_reader.dart，随机访问 + 自然页序）→ 逐页
// 复用单图管线 → 结果落临时目录 → 导出 PNG / WebP / HTML（cbz/cbz_export.dart）。
// 不写任何端侧性能承诺（真机耗时未测，属合并后真机验收清单，见 docs 已知限制）。
//
// v0.6.1 起参考图模式同步桌面（tool/colorizer_service/service.py
// `_process_reference`）：原稿 + 人设彩图 → 模型语义色 ⊕ 参考图迁移色
// 在 Lab a/b 上 5:5 融合（L 恒取原稿），迁移算法/强度随设置持久化，
// 端到口在 reference_flow.dart 的 referenceColorizeInIsolate。
// 结果以 mode='reference' 入图库。v0.6.0 的「免模型纯迁移」与「对全自动
// 结果叠加参考图色调」两条旧路径已随全量替换移除（桌面无对应行为）。
import 'dart:async';
import 'dart:io';
import 'dart:isolate';
import 'dart:typed_data';

import 'package:file_picker/file_picker.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:manga_colorizer_core/manga_colorizer_core.dart'
    show kDefaultFinishScheme, kFinishSchemes, ReferenceMethod;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import 'onnx/auto_service.dart';
import 'onnx/backend_api.dart';
import 'onnx/color_tagger.dart';
import 'onnx/serving_seams.dart' show resolveBackendChoice;
import 'onnx/weights.dart';
import 'cbz/cbz_export.dart';
import 'cbz/zip_reader.dart';
import 'image_cap.dart';
import 'mem_info.dart';
import 'png_encode.dart';
import 'reference_flow.dart';
import 'theme/glass.dart';
import 'widgets/disclaimer_gate.dart';
import 'resource_tier.dart';
import 'app_settings.dart';
import 'logs/log_bus.dart';

/// 单文件下载的注入接缝：默认走 WeightsStore.download（真实网络），
/// 宿主测试替换成假下载器（测试不得访问真实网络）。
typedef DownloadOne = Future<void> Function(
    WeightFile f, void Function(int done, int total) onProgress);

/// 全自动成功回调：把结果/原图交给外部（图库入库），不在此 import store。
/// [mode] 为入库模式（'auto' 或参考图叠加后的 'reference'）。
typedef AutoOnCompleted = void Function({
  required Uint8List resultPng,
  required Uint8List sourcePng,
  required int width,
  required int height,
  required String mode,
});

Future<Uint8List> _rgbaToRgbInIsolate(Uint8List rgba) =>
    Isolate.run(() => rgbaToRgbBytes(rgba));

Future<Uint8List> _rgbaToGrayInIsolate(Uint8List rgba) =>
    Isolate.run(() => rgbaToGray(rgba));

/// 色彩方案的界面文案（id 与 kFinishSchemes/桌面 FINISH_SCHEMES 同源）。
const Map<String, String> kSchemeLabels = {
  'standard': 'Standard',
  'vivid-cel': 'Vivid Cel',
  'soft-pastel': 'Soft Pastel',
  'impasto': 'Impasto',
  'retro-showa': 'Retro Showa',
};

class ReferenceColorLabelsView extends StatelessWidget {
  const ReferenceColorLabelsView({super.key, required this.labels});

  final ReferenceColorLabels labels;

  static const _partNames = {
    ReferenceColorPart.hair: 'Hair',
    ReferenceColorPart.skin: 'Skin',
    ReferenceColorPart.eye: 'Eyes',
  };

  static const _colorNames = {
    'aqua': 'Aqua',
    'blue': 'Blue',
    'green': 'Green',
    'brown': 'Brown',
    'orange': 'Orange',
    'yellow': 'Yellow',
    'pink': 'Pink',
    'purple': 'Purple',
    'red': 'Red',
    'light': 'Light',
    'black': 'Black',
    'dark': 'Dark skin',
    'pale': 'Pale',
    'colored': 'Colored',
  };

  static String _colorName(ReferenceColorPart part, String label) {
    if (part == ReferenceColorPart.skin && label == 'light') return 'Light skin';
    return _colorNames[label] ?? label;
  }

  @override
  Widget build(BuildContext context) => Wrap(
        spacing: 8,
        runSpacing: 8,
        children: [
          for (final label in labels.all)
            Chip(
              label: Text(
                  '${_partNames[label.part]}: ${_colorName(label.part, label.label)} '
                  '${(label.score * 100).round()}%'),
            ),
        ],
      );
}

/// 下载进度节流：`WeightsStore.download` 按**网络分块**触发 onProgress，逐条
/// setState 会拖垮 UI。只在整百分比前进时返回新值；total<=0 或百分比未前进
/// 返回 null（不重绘）。
@visibleForTesting
int? nextDownloadPercent(int done, int total, int? lastPercent) {
  if (total <= 0) return lastPercent;
  final pct = (done * 100 / total).floor().clamp(0, 100);
  if (lastPercent != null && pct <= lastPercent) return null;
  return pct;
}

/// 「全自动」上色的编排视图：门控权重下载、选图、isolate 推理、预览/分享。
/// 由 [AutoScreen]（screens/auto_screen.dart）持有引擎并承载为底栏「全自动」目的地。
class AutoTab extends StatefulWidget {
  const AutoTab({
    super.key,
    required this.engine,
    required this.controller,
    required this.logs,
    this.resolveDir,
    this.resolveTier,
    this.downloadOne,
    this.onCompleted,
  });

  final AutoEngine engine;

  /// 全局设置控制器：下载源从此读取、经它落盘（与主题共享同一 settings.json）。
  final SettingsController controller;

  /// 端侧运行日志总线：由 [AutoScreen] 注入，本视图只写入、不释放。
  final LogBus logs;

  /// 权重目录解析：生产默认 getApplicationSupportDirectory()/manga-light-colorizer
  /// （与桌面 weights 布局同名）；测试注入临时目录（path_provider 在宿主测试不可用）。
  final Future<Directory> Function()? resolveDir;
  final Future<ResourceTier> Function()? resolveTier;
  final DownloadOne? downloadOne;

  /// 全自动成功回调：成功产出结果 PNG 后把结果/原图交给外部（图库入库）。
  final AutoOnCompleted? onCompleted;

  @override
  State<AutoTab> createState() => _AutoTabState();
}

class _AutoTabState extends State<AutoTab> {
  final ImagePicker _picker = ImagePicker();

  bool _checking = true; // 首帧探测权重目录中（纯文本，不放转圈以免 pumpAndSettle 不收敛）
  bool _initError = false;
  bool _weightsMissing = true;
  Directory? _dir;
  WeightsStore? _store;
  // 下载源单一真源＝controller.settings.downloadSource；本类不再缓存独立副本，
  // 避免与「设置页」的模型下载源选择互相漂移（IndexedStack 下各屏常驻、不重走
  // initState，旧本地副本不会自动跟随 settings 同步）。
  DownloadSource get _source => widget.controller.settings.downloadSource;
  DownloadSource _appliedSource = DownloadSource.auto;
  // 推理后端选择的本地镜像（防监听器重复重建 store），见 _appliedSource 注释。
  InferenceBackend _appliedBackend = InferenceBackend.auto;

  /// 当前设置对应的权重文件集：MNN 后端 → kMnnWeightFiles；auto/ort → ONNX 集。
  /// auto 规则的「MNN 就绪才用 MNN」在 resolveBackendChoice（ensureStarted 前）
  /// 兜底，本页就绪探测/下载始终跟随显式选择。
  List<WeightFile> _filesForChoice() =>
      widget.controller.settings.inferenceBackend == InferenceBackend.mnn
          ? kMnnWeightFiles
          : kWeightFiles;

  bool _busy = false;
  bool _downloading = false;
  int? _dlPct;
  bool _inferring = false;
  double _inferPct = 0;

  Uint8List? _gray;
  int _w = 0, _h = 0;
  Uint8List? _sourcePng;
  Uint8List? _resultPng;
  String _scheme = kDefaultFinishScheme;
  String _status = 'Checking weights…';

  // ---- CBZ 批量上色与导出状态 ----
  // 归档句柄（cbz/zip_reader.dart，随机访问）；换档/销毁时 close。
  CbzArchive? _cbz;
  String _cbzLabel = ''; // 归档名（去扩展名，作导出文件名前缀）
  String? _cbzSession; // 本批次临时结果目录（不入图库，见 _runCbz 注释）
  int _cbzTotal = 0; // 图片页总数（自然序）
  int _cbzDone = 0; // 已完成页数（失败页也推进，进度不卡）
  double _cbzPagePct = 0; // 当前页内部进度 0~1（与 _cbzDone 合成总进度）
  bool _cbzRunning = false;
  bool _cbzCancel = false;
  // (真实页码, 文件)：页码取自自然序下标，坏页跳过后编号仍与原档对齐。
  final List<(int, File)> _cbzResults = <(int, File)>[];
  Uint8List? _cbzPreviewPng; // 最近完成页的 PNG（批量过程实时预览）
  CbzExportFormat _cbzFormat = CbzExportFormat.png;

  // ---- 参考图上色（桌面同款，需模型）状态 ----
  Uint8List? _refSrcRgb; // 原稿 RGB（迁移源）
  Uint8List? _refSrcGray; // 原稿灰度（模型输入 + L 来源）
  int _refSrcW = 0, _refSrcH = 0;
  Uint8List? _refSrcPng; // 原稿预览/入库用 PNG
  Uint8List? _refRgb; // 参考图 RGB
  int _refW = 0, _refH = 0;
  Uint8List? _refThumbPng; // 参考图小预览
  Uint8List? _refOutPng; // 融合结果 PNG
  bool _refBusy = false;
  ReferenceMethod _refMethod = ReferenceMethod.reinhard;
  double _refStrength = 1.0;
  ResourceTier? _tier;
  bool _taggerAllowed = false;
  bool _taggerDownloading = false;
  int? _taggerPct;
  ReferenceColorLabels? _refColors;
  String? _refColorError;

  static const _license =
      'Model weights are licensed under CC BY-NC-SA 4.0, must be downloaded separately, and are for non-commercial use only. See docs/licensing in the repository.';

  @override
  void initState() {
    super.initState();
    _scheme = widget.controller.settings.colorScheme;
    _refMethod = _refMethodFromId(widget.controller.settings.refMethod);
    _refStrength = widget.controller.settings.refStrength;
    // 监听全局设置：设置页改下载源时同步本页 store（见 _onSettingsSourceChanged）。
    widget.controller.addListener(_onSettingsSourceChanged);
    unawaited(_init());
  }

  @override
  void dispose() {
    widget.controller.removeListener(_onSettingsSourceChanged);
    // 归档句柄尽力关闭（dispose 不能 await；RandomAccessFile 关失败无害）。
    unawaited(_cbz?.close());
    super.dispose();
  }

  /// 设置里的迁移算法 id → 枚举（白名单外回退 reinhard）。
  static ReferenceMethod _refMethodFromId(String id) =>
      id == 'histogram' ? ReferenceMethod.histogram : ReferenceMethod.reinhard;

  Future<Directory> _appWeightsDir() async {
    final base = await getApplicationSupportDirectory();
    return Directory('${base.path}/manga-light-colorizer');
  }

  Future<void> _init() async {
    try {
      final dir = await (widget.resolveDir ?? _appWeightsDir)();
      final tier = await (widget.resolveTier ?? ResourceTier.detect)();
      final source = widget.controller.settings.downloadSource;
      _appliedBackend = widget.controller.settings.inferenceBackend;
      final store =
          WeightsStore(dir: dir, source: source, files: _filesForChoice());
      final ok = await store.ready;
      if (!mounted) return;
      setState(() {
        _checking = false;
        _dir = dir;
        _appliedSource = source;
        _store = store;
        _tier = tier;
        _taggerAllowed = tier.hostTagger;
        _weightsMissing = !ok;
        _status = ok ? 'Weights ready.' : 'Weights not downloaded. See instructions below.';
      });
    } on Object catch (e) {
      if (!mounted) return;
      setState(() {
        _checking = false;
        _initError = true;
        _weightsMissing = true;
        _status = 'Initialization failed: $e';
      });
    }
  }

  /// 切换下载源：单一真源＝controller.settings.downloadSource。先标记本地
  /// [_appliedSource]（防 _onSettingsSourceChanged 重复建 store），再重建 store
  /// 并落盘。设置页改动同一字段时由监听器同步本页 store，两端永不漂移。
  void _applySource(DownloadSource source) {
    final dir = _dir;
    if (dir == null || !mounted) return;
    _appliedSource = source;
    setState(() {
      _store = WeightsStore(dir: dir, source: source);
    });
    widget.controller
        .update(widget.controller.settings.copyWith(downloadSource: source));
  }

  /// 监听全局设置：任何来源（含设置页）改了下载源或推理后端，都重建本页
  /// store 与之对齐；后端变更且引擎空闲时停掉引擎（下次 ensureStarted 用
  /// 新后端全新启动，避免旧 session 跨选择复用）。
  void _onSettingsSourceChanged() {
    final dir = _dir;
    if (dir == null || !mounted) return;
    final s = widget.controller.settings.downloadSource;
    final backend = widget.controller.settings.inferenceBackend;
    if (s != _appliedSource || backend != _appliedBackend) {
      _appliedSource = s;
      final backendChanged = backend != _appliedBackend;
      _appliedBackend = backend;
      setState(() {
        _store = WeightsStore(dir: dir, source: s, files: _filesForChoice());
      });
      // 重新探测就绪态（MNN 权重集与 ONNX 集不同）。
      unawaited(_recheck());
      if (backendChanged && !widget.engine.working) {
        unawaited(widget.engine.shutdown());
      }
    }
  }

  /// 重探权重就绪态（后端/源切换后调用；失败静默保持原状态）。
  Future<void> _recheck() async {
    final store = _store;
    if (store == null) return;
    try {
      final ok = await store.ready;
      if (!mounted) return;
      setState(() {
        _weightsMissing = !ok;
        _status = ok ? 'Weights ready.' : 'Weights not downloaded. See instructions below.';
      });
    } on Object {
      // 探测失败保持原状态（磁盘异常在下一次操作时再暴露）。
    }
  }

  Future<void> _pickSource() async {
    final chosen = await showDialog<DownloadSource>(
      context: context,
      builder: (ctx) => SimpleDialog(
        title: const Text('Model download source'),
        children: [
          RadioGroup<DownloadSource>(
            groupValue: _source,
            onChanged: (v) => Navigator.of(ctx).pop(v),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                for (final s in DownloadSource.values)
                  RadioListTile<DownloadSource>(
                    value: s,
                    title: Text(_sourceLabel(s)),
                    subtitle: Text(_sourceHint(s)),
                  ),
              ],
            ),
          ),
        ],
      ),
    );
    if (chosen != null && chosen != _source) _applySource(chosen);
  }

  static String _sourceLabel(DownloadSource s) => switch (s) {
        DownloadSource.auto => 'Auto (Recommended)',
        DownloadSource.primary => 'Primary only (huggingface.co)',
        DownloadSource.mirror => 'Mirror only (hf-mirror.com)',
      };

  static String _sourceHint(DownloadSource s) => switch (s) {
        DownloadSource.auto => 'Try primary first; fall back to mirror with resume on failure',
        DownloadSource.primary => 'Direct connection to Hugging Face (may fail on restricted networks)',
        DownloadSource.mirror => 'Connect directly to mirror without trying primary',
      };

  Future<void> _download() async {
    final store = _store;
    if (store == null || _busy) return;
    setState(() {
      _busy = true;
      _downloading = true;
      _dlPct = null;
      _status = 'Preparing download…';
    });
    try {
      store.dir.createSync(recursive: true);
      for (final f in store.files) {
        if (store.readyFor(f)) continue; // 完整文件跳过；半截 .part 由下载器续传
        if (mounted) {
          setState(() {
            _status = 'Downloading ${f.name}…';
            _dlPct = null;
          });
        }
        // download 的 onProgress 按网络分块高频触发，逐条 setState 会卡 UI：
        // 用 nextDownloadPercent 节流到"每前进 1% 至多重绘一次"。
        int? lastPct;
        void onProgress(int done, int total) {
          final next = nextDownloadPercent(done, total, lastPct);
          if (next == null) return;
          lastPct = next;
          if (mounted) setState(() => _dlPct = next);
        }

        final injected = widget.downloadOne;
        if (injected != null) {
          await injected(f, onProgress);
        } else {
          await store.download(f,
              onProgress: onProgress,
              onFallback: (file, from, next, why) => widget.logs.warn(
                  'weights',
                  'Weight ${file.name} primary download failed, falling back to mirror: '
                      '${Uri.parse(from).host}→${Uri.parse(next).host}: $why'));
        }
        widget.logs.info('weights', 'Weight ${f.name} downloaded (${f.size} bytes)');
      }
      // WD14 tagger（语义自举可选组件）：2026-11-22 默认不下载——真机 8 页
      // 回归证实全强度自举在典型漫画页比 zeros 旧路径差（桌面
      // kSemanticBootstrapEnabled=false 同源决策），不再给用户推 326MB。
      // 机制保留：kSemanticBootstrapEnabled=true 时恢复满配档下载。
      final tier = await ResourceTier.detect();
      if (kSemanticBootstrapEnabled &&
          tier.hostTagger &&
          !store.readyFor(kTaggerWeightFile)) {
        if (mounted) {
          setState(() {
            _status = 'Downloading ${kTaggerWeightFile.name} (semantic bootstrap)…';
            _dlPct = null;
          });
        }
        try {
          int? lastPct;
          void onTagProgress(int done, int total) {
            final next = nextDownloadPercent(done, total, lastPct);
            if (next == null) return;
            lastPct = next;
            if (mounted) setState(() => _dlPct = next);
          }

          final injected = widget.downloadOne;
          if (injected != null) {
            await injected(kTaggerWeightFile, onTagProgress);
          } else {
            await store.download(kTaggerWeightFile, onProgress: onTagProgress);
          }
          widget.logs
              .info('weights', 'Weight ${kTaggerWeightFile.name} downloaded (semantic bootstrap enabled)');
        } on WeightsException catch (e) {
          widget.logs.warn(
              'weights',
              'Tagger ${kTaggerWeightFile.name} download failed (non-fatal, semantic bootstrap disabled):'
                  ' ${e.message}');
        }
      }
      if (mounted) {
        setState(() {
          _weightsMissing = false;
          _status = 'Weights ready.';
        });
        widget.logs.info('weights', 'All weights ready');
      }
    } on WeightsException catch (e) {
      // 契约：下载器的传输失败只会以 WeightsException 出现。
      if (mounted) setState(() => _status = 'Download failed: ${e.message}');
      widget.logs.error('weights', 'Download failed: ${e.message}');
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'Download failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _downloading = false;
          _dlPct = null;
        });
      }
    }
  }

  // isolate 计算入口**必须 static**：闭包若在实例方法作用域创建，会被同方法内
  // 捕获 this 的 setState 闭包经共享 context 污染——SendPort 序列化闭包时沿
  // context 父链连 _AutoTabState（整棵 widget 树）一起走，抛 "object is
  // unsendable"，选图/编码必失败（v0.5.1 真机必现）。static 作用域无 this 可捕。

  /// 灰度单通道化（在工作 isolate 执行）：RGBA 由主 isolate 的 capDecodeRgba
  /// 按目标尺寸产出（见 image_cap.dart），isolate 内不再出现全分辨率位图——
  /// 旧路径对 50MP 原图的兜底解码瞬时可达 ~300MB。
  /// 源稿 PNG 不在这里编码：改走引擎线程原生编码（png_encode.dart），纯 Dart
  /// zlib 在 2048² 上可达秒级。
  static Future<Uint8List> _decodeGray(Uint8List rgba) {
    return Isolate.run(() => rgbaToGray(rgba));
  }

  /// 结果 RGB → PNG（引擎线程原生编码，主 isolate await）。
  static Future<Uint8List> _encodePng(Uint8List rgb, int width, int height) {
    return encodePngFromRgb(rgb, width, height);
  }

  Future<void> _pick() async {
    if (_busy) return;
    // 设备分级档位：picker 原生缩放与解码兜底共用同一上限（detect 有缓存，
    // 探测失败回退 v0.5.4 默认档）。
    final tier = await ResourceTier.detect();
    // maxWidth/maxHeight：让相册在原生侧就缩到长边上限（不落全分辨率位图，
    // 见 image_cap.dart）；未生效（部分 OEM 相册不认）时 capDecodeRgba 的
    // 按目标尺寸解码会在主 isolate 拦下，绝不物化全分辨率位图。
    final XFile? file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: tier.maxPickSide.toDouble(),
        maxHeight: tier.maxPickSide.toDouble());
    if (file == null) return;
    // 相册选择是异步挂起：期间本页可能被销毁，setState 前须验 mounted
    // （与本文件其余 post-await setState 的守卫一致）。
    if (!mounted) return;
    setState(() {
      _busy = true;
      _status = 'Loading image…';
      // 先丢上一张的整页缓冲：解码期间新旧两份不该同时在场。
      _gray = null;
      _sourcePng = null;
      _resultPng = null;
    });
    try {
      // readAsBytes 而非 File(path)：相册 content:// URI 在部分设备上
      // XFile.path 不是真实文件路径，须经平台通道解析。
      final bytes = await file.readAsBytes();
      final cap = await capDecodeRgba(bytes, maxSide: tier.maxPickSide);
      // 灰度（工作 isolate，RGBA+复制 ≈2 份）与源稿 PNG（引擎线程，
      // ImmutableBuffer 复制 ≈2 份）**串行**产出：并行时三份 RGBA 同场
      // ~50MB，串行各自 ~34MB——选图阶段多花百余毫秒，换低内存设备的
      // 峰值余量（picker 兜底路径最危险的一段）。
      final gray = await _decodeGray(cap.rgba);
      final png = await encodePngFromRgba(cap.rgba, cap.width, cap.height);
      if (!mounted) return;
      final origW = cap.origWidth;
      if (origW != null) {
        widget.logs.info(
            'auto',
            'Source $origW×${cap.origHeight} exceeds max edge limit '
                '${tier.maxPickSide}, resized to ${cap.width}×${cap.height}');
      }
      setState(() {
        _gray = gray;
        _w = cap.width;
        _h = cap.height;
        _sourcePng = png;
        _resultPng = null;
        _status = 'Loaded ${cap.width}×${cap.height}.';
      });
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'Failed to load image: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  Future<void> _run() async {
    final gray = _gray;
    final dir = _dir;
    if (gray == null ||
        dir == null ||
        _busy ||
        _refBusy ||
        _taggerDownloading) {
      return;
    }
    if (!widget.controller.settings.disclaimerAccepted) {
      setState(() => _status = 'Please accept the disclaimer first');
      return;
    }
    setState(() {
      _busy = true;
      _inferring = true;
      _inferPct = 0;
      _resultPng = null;
      _status = 'Loading model and colorizing tiles…';
    });
    widget.logs.info('auto', 'Auto colorization started $_w×$_h${rssSuffix()}');
    try {
      // 线程数/arena 策略/空闲保留时长随设备分级下发（低内存档 2 线程 +
      // arena 关闭 + 60s 空闲；高档 5min 空闲换连续多图不重加载），
      // 经 ['dir'] 消息进 worker、引擎侧持有空闲计时。
      // 推理后端按设置解析（auto = MNN 权重就绪则 mnn，否则 ort）。
      final tier = await ResourceTier.detect();
      final backend = resolveBackendChoice(
          dir.path, widget.controller.settings.inferenceBackend);
      await widget.engine.ensureStarted(dir.path,
          intraThreads: tier.intraThreads,
          useArena: tier.useArena,
          idleRelease: tier.idleRelease,
          backend: backend);
      widget.logs.info('auto', 'Color scheme: $_scheme');
      final out = await widget.engine.colorize(gray, _w, _h,
          scheme: _scheme,
          lineClean: widget.controller.settings.lineClean, onProgress: (p) {
        if (!mounted) return;
        setState(() {
          _inferPct = p;
          _status = 'Colorizing ${(p * 100).round()}%';
        });
      });
      if (out == null) {
        if (mounted) setState(() => _status = 'Canceled.');
        widget.logs.info('auto', 'Auto colorization canceled');
        return;
      }
      if (mounted) setState(() => _status = 'Encoding PNG…');
      final w = _w, h = _h;
      final png = await _encodePng(out, w, h);
      widget.logs.info('auto', 'PNG encoded $w×$h${rssSuffix()}');
      if (!mounted) return;
      setState(() {
        _resultPng = png;
        _status = 'Done. Ready to preview or share.';
      });
      final src = _sourcePng;
      if (src != null) {
        widget.onCompleted?.call(
            resultPng: png, sourcePng: src, width: w, height: h, mode: 'auto');
      }
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'Auto colorization failed: $e');
      widget.logs.error('auto', 'Auto colorization failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _inferring = false;
          _inferPct = 0;
        });
      }
    }
  }

  Future<void> _cancelRun() => widget.engine.shutdown();

  // ---- CBZ 批量：选档 → 按自然页序整本上色 → 导出 PNG / WebP / HTML ----
  // 归档读取在 cbz/zip_reader.dart（EOCD/中央目录 seek，整包不进内存）；
  // 导出在 cbz/cbz_export.dart。批量结果只落临时目录、不入图库——批量
  // 几十上百页会顶满图库软上限（kGallerySoftCap=300），分享/导出才是
  // 批量场景的正解。

  /// 选 .cbz/.zip。SAF 的 content:// 由 file_picker 复制成真实缓存路径后，
  /// RandomAccessFile 才能 seek（zip_reader 的前提）。只读解析，不需模型。
  Future<void> _pickCbz() async {
    if (_busy || _cbzRunning || _refBusy) return;
    // file_picker v10+ 扁平化了 API：静态方法直调（v8 的 .platform 已移除）。
    final picked = await FilePicker.pickFiles(type: FileType.any);
    if (picked == null || !mounted) return;
    final path = picked.files.isEmpty ? null : picked.files.single.path;
    if (path == null) {
      setState(() => _status = 'Could not read the selected file.');
      return;
    }
    setState(() {
      _busy = true;
      _status = 'Opening CBZ…';
    });
    CbzArchive? archive;
    try {
      archive = await CbzArchive.open(File(path));
      if (archive.pages.isEmpty) {
        setState(() =>
            _status = 'No image pages found (PNG/JPG/WEBP/BMP/GIF only).');
        return;
      }
      if (!mounted) return;
      final stem = cbzFileStem(path);
      final temp = await getTemporaryDirectory();
      final session = Directory(
          '${temp.path}/cbz_${stem}_${DateTime.now().millisecondsSinceEpoch}');
      await session.create(recursive: true);
      final old = _cbz;
      final total = archive.pages.length;
      setState(() {
        _cbz = archive;
        _cbzLabel = stem;
        _cbzSession = session.path;
        _cbzTotal = total;
        _cbzDone = 0;
        _cbzPagePct = 0;
        _cbzResults.clear();
        _cbzPreviewPng = null;
        _busy = false;
        _status = 'Loaded $stem — $total pages (page order kept).';
      });
      archive = null; // 所有权已转给 state（下次换档或 dispose 时 close）
      await old?.close();
    } on Object catch (e) {
      if (mounted) {
        setState(() {
          _busy = false;
          _status = 'Failed to open CBZ: $e';
        });
      }
      widget.logs.error('cbz', 'Open failed: $e');
    } finally {
      final orphan = archive;
      if (orphan != null) unawaited(orphan.close());
      // 成功路径已在 setState 里清 _busy；空页/中早返回在此兜底。
      if (mounted && _busy) setState(() => _busy = false);
    }
  }

  /// CBZ 批量上色：自然序逐页复用单图管线（capDecodeRgba → 灰度 isolate →
  /// engine.colorize → PNG 落盘）。引擎整批只 ensureStarted 一次——空闲
  /// 保留本就是为「连续多图不重载」设计（见 ResourceTier.idleRelease）。
  Future<void> _runCbz() async {
    final archive = _cbz;
    final dir = _dir;
    final session = _cbzSession;
    if (archive == null ||
        dir == null ||
        session == null ||
        _busy ||
        _cbzRunning ||
        _refBusy ||
        _taggerDownloading) {
      return;
    }
    if (!widget.controller.settings.disclaimerAccepted) {
      setState(() => _status = 'Please accept the disclaimer first');
      return;
    }
    setState(() {
      _busy = true;
      _cbzRunning = true;
      _cbzCancel = false;
      _cbzDone = 0;
      _cbzPagePct = 0;
      _cbzResults.clear();
      _cbzPreviewPng = null;
      _status = 'Loading model…';
    });
    widget.logs.info('cbz', 'Batch start: ${archive.pages.length} pages');
    var failed = 0;
    try {
      final tier = await ResourceTier.detect();
      final backend = resolveBackendChoice(
          dir.path, widget.controller.settings.inferenceBackend);
      await widget.engine.ensureStarted(dir.path,
          intraThreads: tier.intraThreads,
          useArena: tier.useArena,
          idleRelease: tier.idleRelease,
          backend: backend);
      final total = archive.pages.length;
      final pad = '$total'.length < 3 ? 3 : '$total'.length;
      for (var i = 0; i < total; i++) {
        if (_cbzCancel) break;
        final pageNo = i + 1;
        final name = archive.pages[i].name.split('/').last;
        setState(() => _status = 'Colorizing page $pageNo/$total — $name');
        // 整页（读档→解码→灰度→推理→编码→落盘）都在页级 try 内：单页
        // 损坏只跳过该页、批处理继续，页码仍按原档序（缺页在导出里可见）。
        try {
          final bytes = await archive.readPage(archive.pages[i]);
          final cap = await capDecodeRgba(bytes, maxSide: tier.maxPickSide);
          final gray = await _decodeGray(cap.rgba);
          final out = await widget.engine.colorize(gray, cap.width, cap.height,
              scheme: _scheme,
              lineClean: widget.controller.settings.lineClean,
              onProgress: (p) {
                if (!mounted) return;
                setState(() {
                  _cbzPagePct = p;
                  _status =
                      'Colorizing page $pageNo/$total — ${(p * 100).round()}%';
                });
              });
          if (out == null) break; // 取消（engine 已 shutdown）
          final png = await _encodePng(out, cap.width, cap.height);
          final f = File(
              '$session/${_cbzLabel}_page_${'$pageNo'.padLeft(pad, '0')}.png');
          await f.writeAsBytes(png, flush: true);
          _cbzResults.add((pageNo, f));
          _cbzDone = pageNo;
          if (mounted) {
            setState(() {
              _cbzPreviewPng = png;
              _cbzPagePct = 0;
              _status = 'Page $pageNo/$total done';
            });
          }
        } on Object catch (e) {
          // 单页坏档/解码失败：跳过并继续，页码仍按原档序（缺页可见）。
          failed++;
          _cbzDone = pageNo;
          if (mounted) setState(() => _cbzPagePct = 0);
          widget.logs.error('cbz', 'Page $pageNo failed: $e');
        }
      }
      if (!mounted) return;
      final done = _cbzResults.length;
      setState(() {
        _status = _cbzCancel
            ? 'Canceled — $done page(s) ready to export.'
            : failed > 0
                ? 'Finished with errors — $done/$total pages ready.'
                : 'All $total pages colored — choose an export format.';
      });
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'CBZ colorize failed: $e');
      widget.logs.error('cbz', 'Batch failed: $e');
    } finally {
      if (mounted) {
        setState(() {
          _busy = false;
          _cbzRunning = false;
          _cbzPagePct = 0;
        });
      }
    }
  }

  /// 取消整批：置标志 + 停引擎（colorize 返回 null → 循环 break，与单图同款）。
  void _cancelCbz() {
    _cbzCancel = true;
    unawaited(widget.engine.shutdown());
    if (mounted) setState(() => _status = 'Canceling batch…');
  }

  /// 导出选中格式并调起系统分享：PNG 直传；WebP 逐页重编码（isolate）；
  /// HTML 单文件阅读器（JPEG data-URI，带 Page i / N 页码）。
  Future<void> _exportCbz() async {
    final pages = List<(int, File)>.of(_cbzResults);
    final session = _cbzSession;
    if (pages.isEmpty || session == null || _busy) return;
    final fmt = _cbzFormat;
    setState(() {
      _busy = true;
      _status = 'Exporting ${exportFormatLabel(fmt)}…';
    });
    try {
      final List<File> files;
      if (fmt == CbzExportFormat.webp) {
        files = await exportCbzWebp(pages: pages);
      } else if (fmt == CbzExportFormat.html) {
        files = [
          await exportCbzHtml(
            pages: pages,
            archiveTotal: _cbzTotal,
            title: _cbzLabel,
            outDir: session,
          ),
        ];
      } else {
        files = [for (final (_, f) in pages) f];
      }
      widget.logs
          .info('cbz', 'Export ${exportFormatLabel(fmt)}: ${files.length} file(s)');
      await Share.shareXFiles(
        [for (final f in files) XFile(f.path)],
        text:
            'Manga Colorizer — $_cbzLabel (${exportFormatLabel(fmt)}, ${files.length} file(s))',
      );
      if (mounted) {
        setState(() =>
            _status = 'Shared ${files.length} file(s) — ${exportFormatLabel(fmt)}.');
      }
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'Export failed: $e');
      widget.logs.error('cbz', 'Export failed: $e');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  /// 切换色彩方案：本页即时生效并经全局控制器落盘（同 settings.json 单一真源）。
  void _applyScheme(String id) {
    if (!kFinishSchemes.containsKey(id)) return;
    setState(() => _scheme = id);
    widget.controller
        .update(widget.controller.settings.copyWith(colorScheme: id));
    widget.logs.info('auto', 'Color scheme switched to ${kSchemeLabels[id] ?? id}');
  }

  /// 通用选图（参考图模式路径）：相册原生缩放 + capDecodeRgba 兜底，
  /// 返回 RGBA 与尺寸（与 _pick 的缓冲纪律一致）。
  Future<({Uint8List rgba, int width, int height})?> _pickRgba() async {
    final tier = await ResourceTier.detect();
    final XFile? file = await _picker.pickImage(
        source: ImageSource.gallery,
        maxWidth: tier.maxPickSide.toDouble(),
        maxHeight: tier.maxPickSide.toDouble());
    if (file == null) return null;
    final bytes = await file.readAsBytes();
    final cap = await capDecodeRgba(bytes, maxSide: tier.maxPickSide);
    return (rgba: cap.rgba, width: cap.width, height: cap.height);
  }

  WeightsStore? get _taggerStore {
    final dir = _dir;
    if (dir == null) return null;
    return WeightsStore(dir: dir, source: _source, files: kAnimeChTaggerFiles);
  }

  bool get _taggerReady {
    final store = _taggerStore;
    return store != null && store.files.every(store.readyFor);
  }

  Future<void> _downloadColorTaggers() async {
    final store = _taggerStore;
    if (store == null ||
        !_taggerAllowed ||
        _taggerDownloading ||
        _busy ||
        _refBusy) {
      return;
    }
    setState(() {
      _taggerDownloading = true;
      _taggerPct = null;
      _refColorError = null;
    });
    try {
      store.dir.createSync(recursive: true);
      for (final file in store.files) {
        if (store.readyFor(file)) continue;
        if (!mounted) return;
        setState(() => _taggerPct = null);
        int? lastPct;
        void onProgress(int done, int total) {
          final next = nextDownloadPercent(done, total, lastPct);
          if (next == null || !mounted) return;
          lastPct = next;
          setState(() => _taggerPct = next);
        }

        final injected = widget.downloadOne;
        if (injected != null) {
          await injected(file, onProgress);
        } else {
          await store.download(file, onProgress: onProgress);
        }
        widget.logs.info('weights', 'Color tagger weight ${file.name} downloaded');
      }
    } on Object catch (e) {
      if (mounted) setState(() => _refColorError = 'Color tagger download failed (does not affect colorization): $e');
      widget.logs.warn('weights', 'Color tagger weight download failed (does not affect colorization): $e');
    } finally {
      if (mounted) {
        setState(() {
          _taggerDownloading = false;
          _taggerPct = null;
        });
      }
    }
  }

  Future<void> _readRefColors() async {
    final rgb = _refRgb;
    final dir = _dir;
    final tier = _tier;
    if (rgb == null ||
        dir == null ||
        tier == null ||
        !_taggerAllowed ||
        !_taggerReady ||
        _refBusy ||
        _busy ||
        _taggerDownloading) {
      return;
    }
    setState(() {
      _refBusy = true;
      _refColors = null;
      _refColorError = null;
    });
    try {
      final labels = await readReferenceColors(
        rgb: rgb,
        width: _refW,
        height: _refH,
        weightsDir: dir.path,
        intraThreads: tier.intraThreads,
      );
      if (mounted) setState(() => _refColors = labels);
    } on Object catch (e) {
      if (mounted) setState(() => _refColorError = 'Failed to read color tags (does not affect colorization): $e');
      widget.logs.warn('reference', 'Failed to read color tags (does not affect colorization): $e');
    } finally {
      if (mounted) setState(() => _refBusy = false);
    }
  }

  /// 参考图模式选原稿：RGBA → RGB（迁移源）+ 灰度（模型输入 + L 来源）
  /// + PNG（预览/入库），串行产出（与 _pick 同款缓冲纪律）。
  Future<void> _pickRefSource() async {
    if (_refBusy) return;
    final picked = await _pickRgba();
    if (!mounted) return;
    if (picked == null) return;
    setState(() {
      _refBusy = true;
      _status = 'Loading source image…';
      _refSrcRgb = null;
      _refSrcGray = null;
      _refSrcPng = null;
      _refOutPng = null;
    });
    try {
      final rgb = await _rgbaToRgbInIsolate(picked.rgba);
      final gray = await _rgbaToGrayInIsolate(picked.rgba);
      final png =
          await encodePngFromRgba(picked.rgba, picked.width, picked.height);
      if (!mounted) return;
      setState(() {
        _refSrcRgb = rgb;
        _refSrcGray = gray;
        _refSrcW = picked.width;
        _refSrcH = picked.height;
        _refSrcPng = png;
        _status = 'Source ${picked.width}×${picked.height} ready.';
      });
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'Failed to load image: $e');
    } finally {
      if (mounted) setState(() => _refBusy = false);
    }
  }

  Future<void> _pickReference() async {
    if (_refBusy) return;
    final picked = await _pickRgba();
    if (!mounted) return;
    if (picked == null) return;
    setState(() {
      _refBusy = true;
      _status = 'Loading reference image…';
      _refRgb = null;
      _refW = 0;
      _refH = 0;
      _refThumbPng = null;
      _refOutPng = null;
      _refColors = null;
      _refColorError = null;
    });
    try {
      final rgb = await _rgbaToRgbInIsolate(picked.rgba);
      final png =
          await encodePngFromRgba(picked.rgba, picked.width, picked.height);
      if (!mounted) return;
      setState(() {
        _refRgb = rgb;
        _refW = picked.width;
        _refH = picked.height;
        _refThumbPng = png;
        _status = 'Reference image ready.';
      });
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'Failed to load image: $e');
    } finally {
      if (mounted) setState(() => _refBusy = false);
    }
  }

  /// 参考图模式（桌面同款，service.py `_process_reference` 的 Dart 镜像）：
  /// 原稿 + 人设彩图 → 模型语义色 ⊕ 参考图迁移色 Lab a/b 5:5 融合，L 恒取
  /// 原稿灰度。模型部分固定 standard 方案（桌面参考图路径同样写死
  /// DEFAULT_SCHEME，不吃 auto 页的方案选择）。结果以 mode='reference' 入库。
  Future<void> _runReference() async {
    final srcRgb = _refSrcRgb;
    final srcGray = _refSrcGray;
    final ref = _refRgb;
    final dir = _dir;
    if (srcRgb == null || srcGray == null || ref == null || dir == null) return;
    if (_refBusy || _busy) return;
    if (!widget.controller.settings.disclaimerAccepted) {
      setState(() => _status = 'Please accept the disclaimer first');
      return;
    }
    setState(() {
      _refBusy = true;
      _status = 'Reference colorizing…';
      _refOutPng = null;
    });
    widget.logs.info(
        'reference',
        'Reference colorization started $_refSrcW×$_refSrcH method=${_refMethod.name} '
            'strength=$_refStrength${rssSuffix()}');
    try {
      // 线程数/arena 策略随设备分级下发（与全自动同源；引擎常驻复用）。
      // 推理后端按设置解析（与全自动同源）。
      final tier = await ResourceTier.detect();
      final backend = resolveBackendChoice(
          dir.path, widget.controller.settings.inferenceBackend);
      await widget.engine.ensureStarted(dir.path,
          intraThreads: tier.intraThreads,
          useArena: tier.useArena,
          idleRelease: tier.idleRelease,
          backend: backend);
      final autoRgb = await widget.engine.colorize(srcGray, _refSrcW, _refSrcH,
          scheme: kDefaultFinishScheme,
          lineClean: widget.controller.settings.lineClean, onProgress: (p) {
        if (!mounted) return;
        setState(() => _status = 'Model colorizing ${(p * 100).round()}%');
      });
      if (autoRgb == null) {
        if (mounted) setState(() => _status = 'Canceled.');
        widget.logs.info('reference', 'Reference colorization canceled');
        return;
      }
      if (!mounted) return;
      setState(() => _status = 'Blending reference tones…');
      final outRgb = await referenceColorizeInIsolate(
          srcRgb: srcRgb,
          refRgb: ref,
          autoRgb: autoRgb,
          srcGray: srcGray,
          width: _refSrcW,
          height: _refSrcH,
          method: _refMethod,
          strength: _refStrength);
      if (!mounted) return;
      setState(() => _status = 'Encoding PNG…');
      final png = await _encodePng(outRgb, _refSrcW, _refSrcH);
      widget.logs
          .info('reference', 'Reference colorization completed $_refSrcW×$_refSrcH${rssSuffix()}');
      if (!mounted) return;
      setState(() {
        _refOutPng = png;
        _status = 'Done. Ready to preview or share.';
      });
      final srcPng = _refSrcPng;
      if (srcPng != null) {
        widget.onCompleted?.call(
            resultPng: png,
            sourcePng: srcPng,
            width: _refSrcW,
            height: _refSrcH,
            mode: 'reference');
      }
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'Reference colorization failed: $e');
      widget.logs.error('reference', 'Reference colorization failed: $e');
    } finally {
      if (mounted) setState(() => _refBusy = false);
    }
  }

  /// 切换迁移算法：本页即时生效并经全局控制器落盘（同 settings.json 单一真源）。
  void _applyRefMethod(ReferenceMethod m) {
    if (m == _refMethod) return;
    setState(() => _refMethod = m);
    widget.controller
        .update(widget.controller.settings.copyWith(refMethod: m.name));
    widget.logs.info('reference',
        'Transfer algorithm switched to ${m == ReferenceMethod.histogram ? 'Distribution (Histogram)' : 'Mood (Reinhard)'}');
  }

  /// 调整迁移强度：本页即时生效并经全局控制器落盘。
  void _applyRefStrength(double v) {
    final clamped = v.clamp(0.0, 1.0);
    setState(() => _refStrength = clamped);
    widget.controller
        .update(widget.controller.settings.copyWith(refStrength: clamped));
  }

  Future<void> _shareRef() async {
    final png = _refOutPng;
    if (png == null) return;
    try {
      final temp = await getTemporaryDirectory();
      final f =
          File('${temp.path}/ref_${DateTime.now().millisecondsSinceEpoch}.png');
      await f.writeAsBytes(png);
      await Share.shareXFiles([XFile(f.path)], text: 'Manga Colorizer Reference Colorize Result');
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'Share failed: $e');
    }
  }

  Future<void> _share() async {
    final png = _resultPng;
    if (png == null) return;
    try {
      final temp = await getTemporaryDirectory();
      final f = File(
          '${temp.path}/auto_${DateTime.now().millisecondsSinceEpoch}.png');
      await f.writeAsBytes(png);
      await Share.shareXFiles([XFile(f.path)], text: 'Manga Colorizer Auto Colorize Result');
    } on Object catch (e) {
      if (mounted) setState(() => _status = 'Share failed: $e');
    }
  }

  void _setDisclaimerAccepted(bool v) {
    widget.controller
        .update(widget.controller.settings.copyWith(disclaimerAccepted: v));
    setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final files = _filesForChoice();
    final totalMb =
        (files.fold<int>(0, (s, f) => s + f.size) / 1000000).round();
    return ListView(
      padding: const EdgeInsets.all(16),
      children: [
        Text(_status, style: Theme.of(context).textTheme.bodyMedium),
        const SizedBox(height: 4),
        Align(
          alignment: Alignment.centerLeft,
          child: TextButton.icon(
            onPressed: _busy ? null : _pickSource,
            icon: const Icon(Icons.tune),
            label: Text('Download source: ${_sourceLabel(_source)}'),
          ),
        ),
        const SizedBox(height: 4),
        DisclaimerCheck(
          accepted: widget.controller.settings.disclaimerAccepted,
          onChanged: _setDisclaimerAccepted,
          enabled: !_busy,
        ),
        const SizedBox(height: 8),
        if (!_checking && _weightsMissing) ..._guide(context, totalMb),
        if (!_weightsMissing && !_checking) ..._ready(context),
        // 参考图卡片常驻展示（含权重缺失时的下载引导提示）：
        // 与桌面参考图模式同语义，需要模型权重才能运行。
        if (!_checking) ...[
          const SizedBox(height: 16),
          ..._referenceCard(context),
        ],
      ],
    );
  }

  List<Widget> _guide(BuildContext context, int totalMb) {
    final files = _filesForChoice();
    return [
      Text('Model weights not found (${files.length} files, ~$totalMb MB).'),
      const SizedBox(height: 8),
      Text(_license, style: Theme.of(context).textTheme.bodySmall),
      const SizedBox(height: 12),
      OutlinedButton.icon(
        onPressed: (_store == null || _busy) ? null : _download,
        icon: const Icon(Icons.file_download_outlined),
        label: Text('Download weights (~$totalMb MB)'),
      ),
      if (_initError)
        TextButton(onPressed: _busy ? null : _init, child: const Text('Retry')),
      if (_downloading) ...[
        const SizedBox(height: 8),
        LinearProgressIndicator(value: (_dlPct ?? 0) / 100.0),
      ],
    ];
  }

  List<Widget> _ready(BuildContext context) {
    return [
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: _busy ? null : _pick,
              icon: const Icon(Icons.photo_library_outlined),
              label: const Text('Pick image'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.icon(
              onPressed: (_busy ||
                      _refBusy ||
                      _taggerDownloading ||
                      _gray == null ||
                      !widget.controller.settings.disclaimerAccepted)
                  ? null
                  : _run,
              icon: const Icon(Icons.auto_fix_high),
              label: const Text('Auto Colorize'),
            ),
          ),
          if (_inferring)
            IconButton(
              onPressed: _cancelRun,
              icon: const Icon(Icons.stop_circle_outlined),
              tooltip: 'Cancel',
            ),
        ],
      ),
      const SizedBox(height: 8),
      // 色彩方案：随 job 下发推理端收尾（与桌面 FINISH_SCHEMES 同表）。
      DropdownButtonFormField<String>(
        initialValue: _scheme,
        decoration: InputDecoration(
          labelText: 'Color scheme',
          hintText: 'Standard = raw model colors (others apply finishing)',
          // 圆角填充、无描边无阴影：扁平卡片观感。
          filled: true,
          fillColor: Theme.of(context).colorScheme.surfaceContainerHighest,
          isDense: true,
          border: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          enabledBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide.none,
          ),
          focusedBorder: OutlineInputBorder(
            borderRadius: BorderRadius.circular(12),
            borderSide: BorderSide(
                color: Theme.of(context).colorScheme.primary, width: 1.5),
          ),
          suffixIcon: _scheme == kDefaultFinishScheme
              ? null
              : IconButton(
                  onPressed:
                      _busy ? null : () => _applyScheme(kDefaultFinishScheme),
                  icon: const Icon(Icons.restart_alt),
                  tooltip: 'Reset to default',
                ),
        ),
        items: [
          for (final id in kFinishSchemes.keys)
            DropdownMenuItem(value: id, child: Text(kSchemeLabels[id] ?? id)),
        ],
        onChanged: _busy ? null : (v) => v == null ? null : _applyScheme(v),
      ),
      const SizedBox(height: 10),
      // ---- CBZ 批量：选档 → 整本按页序上色 → 导出（页序＝自然序）----
      Row(
        children: [
          Expanded(
            child: OutlinedButton.icon(
              onPressed: (_busy || _cbzRunning || _refBusy) ? null : _pickCbz,
              icon: const Icon(Icons.library_add_outlined),
              label: Text(_cbz == null ? 'Load CBZ' : 'CBZ · $_cbzTotal pages'),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: FilledButton.tonalIcon(
              onPressed: (_busy ||
                      _cbzRunning ||
                      _refBusy ||
                      _cbz == null ||
                      !widget.controller.settings.disclaimerAccepted)
                  ? null
                  : _runCbz,
              icon: const Icon(Icons.auto_stories_outlined),
              label: const Text('Colorize CBZ'),
            ),
          ),
          if (_cbzRunning)
            IconButton(
              onPressed: _cancelCbz,
              icon: const Icon(Icons.stop_circle_outlined),
              tooltip: 'Cancel batch',
            ),
        ],
      ),
      if (_cbzRunning) ...[
        const SizedBox(height: 8),
        LinearProgressIndicator(
          value: _cbzTotal == 0 ? null : (_cbzDone + _cbzPagePct) / _cbzTotal,
        ),
      ],
      if (_cbzPreviewPng != null) ...[
        const SizedBox(height: 8),
        Text('Last colored page — $_cbzDone/$_cbzTotal',
            style: Theme.of(context).textTheme.labelSmall),
        const SizedBox(height: 4),
        Image.memory(_cbzPreviewPng!,
            fit: BoxFit.contain, cacheWidth: 1024, gaplessPlayback: true),
      ],
      if (!_cbzRunning && _cbzResults.isNotEmpty) ...[
        const SizedBox(height: 8),
        Wrap(
          spacing: 8,
          runSpacing: 6,
          crossAxisAlignment: WrapCrossAlignment.center,
          children: [
            Text('Export', style: Theme.of(context).textTheme.labelLarge),
            ChoiceChip(
              label: const Text('PNG'),
              selected: _cbzFormat == CbzExportFormat.png,
              onSelected: _busy
                  ? null
                  : (_) =>
                      setState(() => _cbzFormat = CbzExportFormat.png),
            ),
            ChoiceChip(
              label: const Text('WebP'),
              selected: _cbzFormat == CbzExportFormat.webp,
              onSelected: _busy
                  ? null
                  : (_) =>
                      setState(() => _cbzFormat = CbzExportFormat.webp),
            ),
            ChoiceChip(
              label: const Text('HTML reader'),
              selected: _cbzFormat == CbzExportFormat.html,
              onSelected: _busy
                  ? null
                  : (_) =>
                      setState(() => _cbzFormat = CbzExportFormat.html),
            ),
            FilledButton.tonalIcon(
              onPressed: _busy ? null : _exportCbz,
              icon: const Icon(Icons.ios_share, size: 18),
              label: const Text('Export & Share'),
            ),
          ],
        ),
      ],
      if (_inferring) ...[
        const SizedBox(height: 8),
        LinearProgressIndicator(value: _inferPct),
      ],
      const SizedBox(height: 12),
      if (_sourcePng != null) ...[
        Text('Source (grayscale)', style: Theme.of(context).textTheme.labelSmall),
        // cacheWidth 限纹理：2048² 的 PNG 全尺寸解码一张 16.8MB，预览用
        // 1024 宽足够，两张（原稿+结果）同屏省 ~25MB。
        Image.memory(_sourcePng!,
            fit: BoxFit.contain, cacheWidth: 1024, gaplessPlayback: true),
        const SizedBox(height: 12),
      ],
      if (_resultPng != null) ...[
        Row(
          children: [
            Expanded(
              child:
                  Text('Colorized result', style: Theme.of(context).textTheme.labelSmall),
            ),
            IconButton(
              onPressed: _share,
              icon: const Icon(Icons.ios_share),
              tooltip: 'Share / Save',
            ),
          ],
        ),
        Image.memory(_resultPng!,
            fit: BoxFit.contain, cacheWidth: 1024, gaplessPlayback: true),
      ],
    ];
  }

  /// 参考图模式卡片（桌面同款，service.py `_process_reference`）：
  /// 原稿（黑白线稿）+ 人设彩图 → 模型语义色 ⊕ 参考图迁移色 Lab 5:5 融合。
  /// 需模型权重；迁移算法与强度随设置持久化（与桌面选项同语义）。
  List<Widget> _referenceCard(BuildContext context) {
    return [
      GlassCard(
        padding: const EdgeInsets.all(12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                const Icon(Icons.wallpaper, size: 20),
                const SizedBox(width: 8),
                Expanded(
                  child: Text('Reference Colorize',
                      style: Theme.of(context).textTheme.titleSmall),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
                'Colorize using a character color reference: blends model semantic colors '
                '+ reference tone transfer (Lab 5:5), preserving luminance and paper white.',
                style: Theme.of(context).textTheme.bodySmall),
            if (_taggerAllowed && !_taggerReady) ...[
              const SizedBox(height: 8),
              OutlinedButton.icon(
                onPressed: (_taggerDownloading || _busy || _refBusy)
                    ? null
                    : _downloadColorTaggers,
                icon: const Icon(Icons.download_outlined),
                label: const Text('Download color tagger (~51 MB)'),
              ),
              const SizedBox(height: 4),
              Text('Color tagger is optional; missing or damaged files will not block colorization.',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                OutlinedButton.icon(
                  onPressed: _refBusy ? null : _pickRefSource,
                  icon: const Icon(Icons.image_outlined),
                  label: Text(_refSrcRgb == null ? 'Pick source' : 'Change source'),
                ),
                OutlinedButton.icon(
                  onPressed: _refBusy ? null : _pickReference,
                  icon: const Icon(Icons.palette_outlined),
                  label: Text(_refRgb == null ? 'Pick reference' : 'Change reference'),
                ),
                FilledButton.icon(
                  onPressed: (_refBusy ||
                          _busy ||
                          _taggerDownloading ||
                          _weightsMissing ||
                          _refSrcRgb == null ||
                          _refRgb == null ||
                          !widget.controller.settings.disclaimerAccepted)
                      ? null
                      : _runReference,
                  icon: const Icon(Icons.colorize),
                  label: const Text('Start colorizing'),
                ),
                if (_taggerAllowed && _refRgb != null && _taggerReady)
                  OutlinedButton.icon(
                    onPressed: (_refBusy || _busy || _taggerDownloading)
                        ? null
                        : _readRefColors,
                    icon: const Icon(Icons.label_outline),
                    label: const Text('Read color tags'),
                  ),
                if (_refThumbPng != null)
                  ClipRRect(
                    borderRadius: BorderRadius.circular(6),
                    child: Image.memory(_refThumbPng!,
                        width: 44, height: 44, fit: BoxFit.cover),
                  ),
              ],
            ),
            if (_taggerDownloading) ...[
              const SizedBox(height: 8),
              LinearProgressIndicator(
                  value: _taggerPct == null ? null : _taggerPct! / 100.0,
                  minHeight: 2),
            ],
            if (_refColorError != null) ...[
              const SizedBox(height: 8),
              Text(_refColorError!,
                  style: Theme.of(context).textTheme.bodySmall),
            ],
            if (_refColors != null) ...[
              const SizedBox(height: 8),
              ReferenceColorLabelsView(labels: _refColors!),
            ],
            if (_weightsMissing) ...[
              const SizedBox(height: 8),
              Text('Model weights are required first (see guide above) — Reference Colorize relies on the model for semantic colors.',
                  style: Theme.of(context).textTheme.bodySmall),
            ],
            const SizedBox(height: 4),
            // 迁移算法（与桌面 ref-method 同选项，随设置持久化）
            Wrap(
              spacing: 8,
              crossAxisAlignment: WrapCrossAlignment.center,
              children: [
                ChoiceChip(
                  label: const Text('Mood (Reinhard)'),
                  selected: _refMethod == ReferenceMethod.reinhard,
                  onSelected: (_) => _applyRefMethod(ReferenceMethod.reinhard),
                ),
                ChoiceChip(
                  label: const Text('Distribution (Histogram)'),
                  selected: _refMethod == ReferenceMethod.histogram,
                  onSelected: (_) => _applyRefMethod(ReferenceMethod.histogram),
                ),
              ],
            ),
            // 迁移强度（与桌面 ref-strength 同语义，5% 步进）
            Row(
              children: [
                Text('Transfer strength', style: Theme.of(context).textTheme.bodySmall),
                Expanded(
                  child: Slider(
                    value: _refStrength,
                    min: 0,
                    max: 1,
                    divisions: 20,
                    label: '${(_refStrength * 100).round()}%',
                    onChanged: _refBusy ? null : _applyRefStrength,
                  ),
                ),
                SizedBox(
                  width: 40,
                  child: Text('${(_refStrength * 100).round()}%',
                      style: Theme.of(context).textTheme.bodySmall),
                ),
              ],
            ),
            if (_refBusy) ...[
              const SizedBox(height: 8),
              const LinearProgressIndicator(minHeight: 2),
            ],
            if (_refOutPng != null) ...[
              const SizedBox(height: 8),
              Row(
                children: [
                  Expanded(
                    child: Text('Colorized result',
                        style: Theme.of(context).textTheme.labelSmall),
                  ),
                  IconButton(
                    onPressed: _shareRef,
                    icon: const Icon(Icons.ios_share),
                    tooltip: 'Share / Save',
                  ),
                ],
              ),
              Image.memory(_refOutPng!,
                  fit: BoxFit.contain, cacheWidth: 1024, gaplessPlayback: true),
            ],
          ],
        ),
      ),
    ];
  }
}
