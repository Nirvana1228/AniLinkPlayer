import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:path_provider/path_provider.dart';

/// 为 Android 上的 libass 准备字体环境。
///
/// ## 为什么需要这一层
///
/// libass 渲染 ASS 时通过 **fontconfig** 找字体。Android 的系统字体
/// （`/system/fonts/*`）默认不在 fontconfig 的搜索路径里，所以直接打开
/// libass 会得到「字幕一个都不显示」——不是解析失败，是找不到字形。
///
/// media_kit 内置的解法是往 `flutter_assets` 塞一个 ttf，再把 fontconfig
/// 指过去。但内置字体有两个问题：
/// * 中文字体动辄 15MB，为一个 demo 撑大包体不划算；
/// * 内置字体的字形/字重和网页端（用系统字体）不一致，反而不「还原」。
///
/// 这里的做法是**把设备上已有的 CJK 字体软链到 fontconfig 目录**：
/// 不增加包体、字形与网页端一致，还顺带覆盖了 emoji 与多语言。
///
/// ★ 用软链（symlink）而不是复制：系统字体单个 15~20MB，复制到 cache
/// 会白占用户空间，而且系统字体更新后就不同步了。
/// Android 的 `data` 分区与 `system` 分区同属一个可读文件系统，
/// 软链可用；万一某机型禁止跨分区软链，退回复制（见 [ensureFonts]）。
///
/// ## ★ 关键：libass 认的是**字体族名**，不是文件名
///
/// 之前这里只准备了字体文件，然后由调用方把 `sub-font` 设成
/// `options.subtitleFontFamily`——而那个值来自系统字体枚举，是
/// **文件名**（`NotoSansCJK-Regular`）。libass 在没有 fontconfig 的
/// 构建里（media_kit 会设 `sub-font-provider=none`）只做两件事：
/// 按**族名**在已加载的字体里找，找不到就用 `sub-font` 这个默认族名再找
/// 一次，还找不到就**什么都不画**（只在 verbose 日志里留一行
/// `fontselect: failed to find any fallback with glyph 0x0`）。
///
/// 于是「文件在、字体加载了、ASS 也解析了、cue 也有」——但画面一个字都没有。
/// 因此这里必须**从字体文件里解析出真实的族名**（SFNT `name` 表），
/// 调用方拿这个族名去设 `sub-font`，libass 才能命中。
class SubtitleFontBootstrap {
  SubtitleFontBootstrap._();

  /// 供 libass 使用的 fontconfig 目录。
  static String? _configDir;

  /// 是否已经成功准备过（避免每次起播都扫一遍字体）。
  static bool _ready = false;

  /// 上次准备失败的原因，供诊断面板显示。
  static String? lastError;

  /// 已加载字体文件里出现的族名（真实族名，不是文件名）。
  ///
  /// 由 [readFamilies] 从 SFNT `name` 表解析，见 [ensureFonts]。
  static List<String> _families = const [];

  /// 首选族名：`sub-font` 的默认值。
  ///
  /// 优先带 `SC` / `Hans` 的那个（简体中文）；没有就退到第一个。
  /// 为空表示还没准备好——调用方此时应当**不要**覆盖 `sub-font`，
  /// 让 mpv 用内置默认值（虽然大概率也没字，但至少不制造一个假族名）。
  static String get defaultFamily {
    for (final family in _families) {
      final lower = family.toLowerCase();
      if (lower.contains(' sc') ||
          lower.endsWith('sc') ||
          lower.contains('hans') ||
          lower.contains('gb')) {
        return family;
      }
    }
    return _families.isEmpty ? '' : _families.first;
  }

  /// 已加载字体文件的全部族名（供诊断/下拉使用）。
  static List<String> get families => _families;

  /// 候选字体：按「中文字形覆盖度」排序。
  ///
  /// 各厂商 ROM 的字体文件名不一样，这里列的是 AOSP 与主流 ROM 的常见路径。
  /// `.ttc` 是字体集合，fontconfig 支持，libass 也能用。
  static const List<String> _candidateFonts = [
    '/system/fonts/NotoSansCJK-Regular.ttc',
    '/system/fonts/NotoSansSC-Regular.otf',
    '/system/fonts/NotoSansHans-Regular.otf',
    '/system/fonts/DroidSansFallback.ttf',
    '/system/fonts/DroidSansChinese.ttf',
    '/system/fonts/MiSans-Regular.ttf',
    '/system/fonts/HwChinese-Regular.ttf',
    '/system/fonts/Roboto-Regular.ttf',
  ];

  /// 准备字体环境；返回 fontconfig 目录（失败返回 null）。
  ///
  /// 只在 Android 上做事：桌面端 libass 直接用系统 fontconfig，无需干预。
  static Future<String?> ensureFonts() async {
    if (!Platform.isAndroid) return null;
    if (_ready) return _configDir;

    try {
      final cacheDir = await getApplicationCacheDirectory();
      final fontDir = Directory('${cacheDir.path}/mpv-fonts');
      if (!fontDir.existsSync()) {
        fontDir.createSync(recursive: true);
      }

      // 挑第一个存在的候选字体。
      String? source;
      for (final path in _candidateFonts) {
        if (File(path).existsSync()) {
          source = path;
          break;
        }
      }
      if (source == null) {
        lastError = '未找到可用的系统 CJK 字体';
        _ready = true;
        return null;
      }

      final target = File('${fontDir.path}/${source.split('/').last}');
      if (!target.existsSync()) {
        try {
          // 优先软链，省空间且随系统字体更新。
          Link(target.path).createSync(source);
        } on Object {
          // 部分机型禁止跨分区软链，退回复制。
          try {
            File(source).copySync(target.path);
          } on Object catch (error) {
            lastError = '字体复制失败：$error';
          }
        }
      }

      // 写 fontconfig 配置：只指向本目录。
      final confFile = File('${fontDir.path}/fonts.conf');
      confFile.writeAsStringSync('''<?xml version="1.0"?>
<!DOCTYPE fontconfig SYSTEM "fonts.dtd">
<fontconfig>
  <dir>${fontDir.path}</dir>
  <cachedir>${fontDir.path}/cache</cachedir>
  <match target="pattern">
    <edit name="dpi" mode="assign"><double>72</double></edit>
  </match>
</fontconfig>
''');

      _configDir = fontDir.path;
      // 从字体文件里读出**真实族名**（SFNT name 表）。这一步是必需的：
      // libass 只按族名匹配，文件名叫什么都不算数。
      _families = readFamilies(source);
      if (_families.isEmpty) {
        lastError = '无法从字体文件解析族名：${source.split('/').last}';
      }
      _ready = true;
      return _configDir;
    } on Object catch (error) {
      lastError = '字体环境准备失败：$error';
      _ready = true;
      return null;
    }
  }

  // ---------------------------------------------------------------------------
  // SFNT 族名解析（支持 .ttf / .otf / .ttc 字体集）
  // ---------------------------------------------------------------------------

  /// 读取字体文件里所有 face 的族名（nameID = 1）。
  ///
  /// 只读 `name` 表，不做任何字形解析——足够便宜，可以在起播前同步跑。
  /// 解析失败返回空列表（调用方会退回到「不覆盖 sub-font」）。
  static List<String> readFamilies(String path) {
    try {
      final bytes = File(path).readAsBytesSync();
      final data = ByteData.sublistView(bytes);
      final offsets = <int>[];

      // TTC：ttcf + version(4) + numFonts(4) + offset[numFonts]
      if (bytes.length >= 12 &&
          bytes[0] == 0x74 &&
          bytes[1] == 0x74 &&
          bytes[2] == 0x63 &&
          bytes[3] == 0x66) {
        final numFonts = data.getUint32(8, Endian.big);
        for (var i = 0; i < numFonts; i++) {
          final at = 12 + i * 4;
          if (at + 4 > bytes.length) break;
          offsets.add(data.getUint32(at, Endian.big));
        }
      } else {
        offsets.add(0);
      }

      final seen = <String>{};
      final result = <String>[];
      for (final faceOffset in offsets) {
        final families = _readFaceFamilies(data, faceOffset);
        for (final family in families) {
          if (seen.add(family.toLowerCase())) result.add(family);
        }
      }
      return result;
    } on Object {
      return const [];
    }
  }

  static List<String> _readFaceFamilies(ByteData data, int faceOffset) {
    if (faceOffset + 12 > data.lengthInBytes) return const [];
    final numTables = data.getUint16(faceOffset + 4, Endian.big);
    int? nameOffset;
    for (var i = 0; i < numTables; i++) {
      final rec = faceOffset + 12 + i * 16;
      if (rec + 16 > data.lengthInBytes) break;
      // tag 'name'
      if (data.getUint8(rec) == 0x6E &&
          data.getUint8(rec + 1) == 0x61 &&
          data.getUint8(rec + 2) == 0x6D &&
          data.getUint8(rec + 3) == 0x65) {
        nameOffset = data.getUint32(rec + 8, Endian.big);
        break;
      }
    }
    if (nameOffset == null || nameOffset + 6 > data.lengthInBytes) {
      return const [];
    }

    final count = data.getUint16(nameOffset + 2, Endian.big);
    final stringOffset =
        nameOffset + data.getUint16(nameOffset + 4, Endian.big);
    final families = <String>[];
    // 优先 Windows/Unicode 平台（UTF-16BE），退到 Mac Roman（ASCII）。
    for (var pass = 0; pass < 2; pass++) {
      for (var i = 0; i < count; i++) {
        final rec = nameOffset + 6 + i * 12;
        if (rec + 12 > data.lengthInBytes) break;
        final platformId = data.getUint16(rec, Endian.big);
        final nameId = data.getUint16(rec + 6, Endian.big);
        if (nameId != 1 && nameId != 16) {
          continue; // 1=family, 16=typographic family
        }
        if (pass == 0 && platformId != 3 && platformId != 0) continue;
        if (pass == 1 && platformId != 1) continue;
        final length = data.getUint16(rec + 8, Endian.big);
        final offset = stringOffset + data.getUint16(rec + 10, Endian.big);
        if (offset + length > data.lengthInBytes) continue;
        final raw = data.buffer.asUint8List(offset, length);
        final text = platformId == 1
            ? String.fromCharCodes(raw)
            : _utf16be(raw);
        final trimmed = text.trim();
        if (trimmed.isNotEmpty && !families.contains(trimmed)) {
          families.add(trimmed);
        }
      }
    }
    return families;
  }

  static String _utf16be(List<int> bytes) {
    final units = <int>[];
    for (var i = 0; i + 1 < bytes.length; i += 2) {
      units.add((bytes[i] << 8) | bytes[i + 1]);
    }
    return String.fromCharCodes(units);
  }

  /// 供诊断显示的一句话状态。
  static String get status {
    if (!Platform.isAndroid) return '非 Android，使用系统 fontconfig';
    if (_configDir != null) return 'libass 字体就绪';
    return lastError ?? '尚未初始化';
  }

  @visibleForTesting
  static void resetForTest() {
    _configDir = null;
    _ready = false;
    lastError = null;
    _families = const [];
  }
}
