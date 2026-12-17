import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

/// 外挂字幕文件的「可播放性」修复。
///
/// ## 两类真实故障（都表现为「选了字幕，画面一个字都没有」）
///
/// ### 1. 文件不以 `[Script Info]` 开头 → mpv 连格式都认不出来
///
/// mpv 把 `sub-add` 交给 lavf 探测格式，而 ffmpeg 的 ASS/SSA 解复用器
/// 判断格式极其严格（`libavformat/assdec.c` 的 `ass_probe`）：
///
/// ```c
/// if (memcmp(p->buf, "[Script Info]", 13))
///     return 0;
/// ```
///
/// 字幕组导出的老脚本常常直接从 `[V4+ Styles]` 开头，于是：
///
/// ```
/// [demux]   Trying demuxers for level=normal.
/// [lavf]    No format found, try lowering probescore or forcing the format.
/// [cplayer] Can not open external file .../4948.ass.
/// ```
///
/// 轨道根本没被创建（`sid` 仍是 `no`）。网页端自己解析字幕、不走 lavf，
/// 所以同一份文件在 web 上完全正常——这就是「web 正常、App 外挂 ASS 全
/// 都不显示」的第一层原因。
///
/// ### 2. SSA v4 的样式表被当成 ASS v4+ 解析 → 对齐/边距全部错位
///
/// 老脚本常把 18 个字段的 SSA v4 样式行塞进 `[V4+ Styles]` 段（本项目的
/// 实测样张就是这种）。libass 按段名用 ASS 的 23 字段顺序读，于是
/// `Alignment`/`MarginL|R|V` 全部错位、甚至读成 0——文本会被算到画面
/// 之外，看起来就是「什么都不显示」。这类文件 ffmpeg 自己的解析器
/// 会兜底，但 libass 不会。
///
/// 处理办法：识别出这种「字段顺序与段名不符」的旧脚本，**保留全部对白
/// 与时间轴**，把样式表换成一份安全的默认样式（底端居中、白字黑边）。
/// 排版细节会退化，但字一定能看见——比整条字幕消失有意义得多。
class SubtitleScript {
  SubtitleScript._();

  /// 规范化产物的版本号。
  ///
  /// 一旦改了规范化后的样式（例如换字体族），把版本 +1 就能让**已经
  /// 落盘的旧产物**在下一次播放时被重新生成——否则用户的缓存里永远是
  /// 上一版样式写出来的文件，改了代码却看不到效果。
  static const String canonicalVersion = '2';

  /// 时间轴平移算法的版本号。
  ///
  /// 平移后的字幕会以 `<id>_<offsetMs>_v<版本>.<ext>` 的名字落盘复用；
  /// 改了平移逻辑（例如修掉「CRLF 的 SRT 静默不动」那次）就把版本 +1，
  /// 让**已经落盘的旧产物**被忽略并重新生成。否则用户升级后仍会命中
  /// 那份「名字对、内容没动」的缓存，改了代码却看不到任何变化。
  static const String shiftVersion = '2';

  /// 返回修复后的完整内容；无需改动返回 null。
  ///
  /// 正文用 **latin1** 解码再编码：它把每个字节一对一映射成字符，
  /// 因此 GBK / Shift-JIS / UTF-8 文件都能原样保留（我们只改 ASCII
  /// 结构，不碰文本字节）。UTF-16 是唯一需要真正转码的编码。
  static Uint8List? repair(Uint8List bytes) {
    if (bytes.isEmpty) return null;

    // UTF-16 的 BOM 同样让 lavf 探测失配（首字节不是 '['）。
    if (bytes.length >= 2 && bytes[0] == 0xFF && bytes[1] == 0xFE) {
      return _fromText(_decodeUtf16(bytes, bigEndian: false));
    }
    if (bytes.length >= 2 && bytes[0] == 0xFE && bytes[1] == 0xFF) {
      return _fromText(_decodeUtf16(bytes, bigEndian: true));
    }

    var offset = 0;
    if (bytes.length >= 3 &&
        bytes[0] == 0xEF &&
        bytes[1] == 0xBB &&
        bytes[2] == 0xBF) {
      // UTF-8 BOM 会让 `memcmp` 第一字节就失配，必须去掉。
      offset = 3;
    }
    final body = offset == 0 ? bytes : Uint8List.sublistView(bytes, offset);

    if (!_looksLikeScript(body)) {
      // 已经合规、或者根本不是 ASS/SSA（SRT/VTT 不经过 ass_probe）。
      return offset == 0 ? null : body;
    }

    final text = latin1.decode(body);
    if (_hasLegacySsaStyles(text) || _isOutdatedCanonical(text)) {
      return _canonicalize(text);
    }
    if (_startsWith(body, ascii.encode('[Script Info]'))) {
      return offset == 0 ? null : body;
    }
    return _prependHeader(body);
  }

  /// 就地修复一个字幕文件；返回是否真的改写过。
  ///
  /// 这个类刻意不依赖 Flutter（只用 `dart:io`/`dart:convert`），
  /// 于是可以用 `dart run tool/repair_smoke.dart <file>` 单独验证修复
  /// 逻辑，不必整包安装到设备上试。
  static Future<bool> repairFile(File file) async {
    try {
      if (!await file.exists()) return false;
      final bytes = await file.readAsBytes();
      final fixed = repair(bytes);
      if (fixed == null) return false;
      await file.writeAsBytes(fixed, flush: true);
      return true;
    } on Object {
      return false;
    }
  }

  // ---------------------------------------------------------------------------
  // 时间轴平移（字幕偏移的真正落点）
  // ---------------------------------------------------------------------------

  /// 按毫秒平移整份字幕的时间轴，返回**新内容**（不改入参）。
  ///
  /// ## 为什么不用 mpv 的 `sub-delay`
  ///
  /// `sub-delay` 是这个项目里反复失效的一处：属性写进去了（`setProperty`
  /// 不抛错、日志也确实打了 `applied`），画面上却看不出任何位移——
  /// media_kit 的 `NativePlayer.setProperty` 走的是
  /// `mpv_set_property_string` 且**丢弃返回值**，所以「写失败」和「写成功」
  /// 在 Dart 侧长得一模一样，无法判断。把时间轴直接写进字幕文件，
  /// 效果由 lavf/libass 解析器保证，与 mpv 版本、后端、容器全都无关。
  ///
  /// ## 符号约定（必须与网页端一致）
  ///
  /// 服务端的 `timeOffset` 由网页播放器写入，而网页用的是
  /// SubtitlesOctopus：它在渲染前执行 `setCurrentTime(t + offset)`，
  /// 也就是**正数 = 字幕整体提前**。这里沿用同一语义：
  /// `offsetMs > 0` → 每条 cue 的时间戳减去 offsetMs。
  ///
  /// 顺带说明之前为什么「看起来完全没生效」：App 把服务端的 +1s 当成
  /// mpv 的 `sub-delay=+1`（= 字幕推迟 1 秒），方向正好相反。方向反了
  /// 的 1 秒偏差在一部已经对齐的片子上几乎看不出来，只会显得「还是有
  /// 一点对不上」。
  ///
  /// 只处理两种结构：
  /// * ASS/SSA：`Dialogue:` / `Comment:` 行的第 2、3 个字段；
  /// * SRT/VTT：`-->` 分隔行两侧的时间戳。
  ///
  /// 解析不出时间戳的行原样返回——宁可让这一条坏掉，也不要整份写坏。
  static Uint8List shiftTiming(Uint8List bytes, int offsetMs) {
    if (bytes.isEmpty || offsetMs == 0) return bytes;
    final text = latin1.decode(bytes);
    final lower = text.toLowerCase();
    if (!lower.contains('dialogue:') && !text.contains('-->')) return bytes;

    final lines = text.split('\n');
    final out = <String>[];
    for (final line in lines) {
      out.add(_shiftTimingLine(line, offsetMs));
    }
    return Uint8List.fromList(latin1.encode(out.join('\n')));
  }

  static String _shiftTimingLine(String line, int offsetMs) {
    // CRLF 必须单独剥掉再匹配。
    //
    // Dart 的 `RegExp` 走 JS 语义：`.` 不匹配 `\r`，而 `$` 只在**输入末尾**
    // 匹配（没有 multiline 时不会停在换行前）。于是 `(.*)$` 在
    // `00:01:33,802 --> 00:01:35,804\r` 上根本匹配不到——这正是第一版
    // 平移对 CRLF 的 SRT **静默不生效**的原因（Windows 上导出的字幕
    // 几乎都是 CRLF）。剥掉 `\r` 再拼回去，两个问题一起解决。
    final cr = line.endsWith('\r');
    var body = cr ? line.substring(0, line.length - 1) : line;
    // 少数导出工具会把 BOM 留在第一个时间戳之前（UTF-8 BOM 已经在上层
    // 剥过一次，这里兜住「BOM 出现在非首行」的怪文件）。
    final bom = body.startsWith('\uFEFF');
    if (bom) body = body.substring(1);
    final bomText = bom ? '\uFEFF' : '';

    final trimmed = body.trimLeft();
    final lower = trimmed.toLowerCase();

    if (lower.startsWith('dialogue:') || lower.startsWith('comment:')) {
      final fields = _splitEvent(body);
      if (fields == null) return line;
      final start = _parseTime(fields[1]);
      final end = _parseTime(fields[2]);
      if (start == null || end == null) return line;
      final prefix = body.substring(0, body.indexOf(':') + 1);
      final shifted = [...fields];
      shifted[1] = _formatAssTime(start - offsetMs);
      shifted[2] = _formatAssTime(end - offsetMs);
      return '$bomText$prefix${shifted.join(',')}${cr ? '\r' : ''}';
    }

    final arrow = trimmed.indexOf('-->');
    if (arrow < 0) return line;
    final match = _cueArrow.firstMatch(body);
    if (match == null) return line;
    final from = _parseTime(match.group(2)!);
    final to = _parseTime(match.group(3)!);
    if (from == null || to == null) return line;
    final comma =
        match.group(2)!.contains(',') || match.group(3)!.contains(',');
    return '$bomText${match.group(1)}'
        '${_formatClockTime(from - offsetMs, comma: comma)}'
        ' --> '
        '${_formatClockTime(to - offsetMs, comma: comma)}'
        '${match.group(4) ?? ''}${cr ? '\r' : ''}';
  }

  /// 解析 `0:01:02.50`（ASS）、`00:01:02,500`（SRT）、`00:01:02.500`（VTT）。
  ///
  /// 小数位按位数折算：1 位 = 十分之一秒，2 位 = 厘秒，3 位 = 毫秒。
  static int? _parseTime(String raw) {
    final match = _timePattern.firstMatch(raw);
    if (match == null) return null;
    final hours = int.parse(match.group(1) ?? '0');
    final minutes = int.parse(match.group(2)!);
    final seconds = int.parse(match.group(3)!);
    final fraction = match.group(4);
    var millis = 0;
    if (fraction != null && fraction.isNotEmpty) {
      millis = switch (fraction.length) {
        1 => int.parse(fraction) * 100,
        2 => int.parse(fraction) * 10,
        _ => int.parse(fraction.substring(0, 3)),
      };
    }
    return ((hours * 60 + minutes) * 60 + seconds) * 1000 + millis;
  }

  /// ASS 规范写法：`H:MM:SS.cc`（厘秒，不进位）。
  static String _formatAssTime(int ms) {
    final clamped = ms < 0 ? 0 : ms;
    final total = clamped ~/ 1000;
    final centis = (clamped % 1000) ~/ 10;
    String two(int value) => value.toString().padLeft(2, '0');
    return '${total ~/ 3600}:${two((total ~/ 60) % 60)}:${two(total % 60)}'
        '.${two(centis)}';
  }

  /// SRT/VTT 写法：`HH:MM:SS,mmm` 或 `HH:MM:SS.mmm`。
  static String _formatClockTime(int ms, {required bool comma}) {
    final clamped = ms < 0 ? 0 : ms;
    final total = clamped ~/ 1000;
    final millis = clamped % 1000;
    String two(int value) => value.toString().padLeft(2, '0');
    return '${two(total ~/ 3600)}:${two((total ~/ 60) % 60)}:${two(total % 60)}'
        '${comma ? ',' : '.'}${millis.toString().padLeft(3, '0')}';
  }

  static final RegExp _timePattern = RegExp(
    r'^\s*(\d+):(\d{1,2}):(\d{1,2})(?:[.,](\d{1,3}))?\s*$',
  );

  /// `00:00:01,000 --> 00:00:04,500 align:start position:10%`
  ///
  /// `\r` 由调用方剥掉、BOM 由调用方剥掉，见 [_shiftTimingLine]。
  /// 这里刻意用 `[^\r]*` 而不是 `.*`：Dart 的 `.` 不匹配 `\r`，
  /// 万一有漏网的 CR 也不会让整条正则失配。
  static final RegExp _cueArrow = RegExp(
    r'^(\s*)(\d+:\d{1,2}:\d{1,2}(?:[.,]\d{1,3})?)'
    r'[ \t]*-->[ \t]*'
    r'(\d+:\d{1,2}:\d{1,2}(?:[.,]\d{1,3})?)([^\r]*)$',
  );

  // ---------------------------------------------------------------------------
  // 判定
  // ---------------------------------------------------------------------------

  static bool _looksLikeScript(Uint8List bytes) {
    return _contains(bytes, ascii.encode('[Events]')) ||
        _contains(bytes, ascii.encode('[V4+ Styles]')) ||
        _contains(bytes, ascii.encode('[V4 Styles]'));
  }

  /// 样式段名写的是 ASS（`[V4+ Styles]`），但字段顺序是 SSA v4
  /// （含 `TertiaryColour` / `AlphaLevel`）——这就是会把对齐读坏的那种。
  static bool _hasLegacySsaStyles(String text) {
    final lines = text.split('\n');
    var inV4Plus = false;
    for (final raw in lines) {
      final line = raw.trim();
      if (line.startsWith('[')) {
        inV4Plus = line.toLowerCase() == '[v4+ styles]';
        continue;
      }
      if (!inV4Plus) continue;
      if (line.toLowerCase().startsWith('format:')) {
        final lower = line.toLowerCase();
        return lower.contains('tertiarycolour') || lower.contains('alphalevel');
      }
    }
    return false;
  }

  /// 是不是我们自己写过、但版本已经落后的规范化产物。
  static bool _isOutdatedCanonical(String text) {
    final match = RegExp(r'AniLink-Canonical:\s*(\d+)').firstMatch(text);
    if (match == null) return false;
    return match.group(1) != canonicalVersion;
  }

  // ---------------------------------------------------------------------------
  // 修法
  // ---------------------------------------------------------------------------

  /// 只补一段最小的 `[Script Info]`，正文逐字节保留。
  static Uint8List? _prependHeader(Uint8List body) {
    // `ScriptType` 必须与样式段名匹配：`[V4 Styles]` 是 SSA v4，
    // `[V4+ Styles]` 是 ASS v4+。
    final scriptType = _contains(body, ascii.encode('[V4 Styles]'))
        ? 'v4.00'
        : 'v4.00+';
    final header = utf8.encode(
      '[Script Info]\n'
      '; ---------------------------------------------------------------\n'
      '; 由 AniLink 自动补写：原文件缺少 [Script Info] 段，ffmpeg 的\n'
      '; ass_probe 因此认不出格式，mpv 会静默丢弃这条字幕轨。\n'
      '; 只补这一段声明，正文（样式/时间轴/特效）保持原样。\n'
      '; ---------------------------------------------------------------\n'
      'ScriptType: $scriptType\n'
      '\n',
    );
    final out = Uint8List(header.length + body.length);
    out.setRange(0, header.length, header);
    out.setRange(header.length, out.length, body);
    return out;
  }

  /// 把「旧 SSA 样式表 + 时间轴」重写成一份干净的 ASS。
  ///
  /// 对白文本（含 `{\fad(...)}` 之类内联标签）原样搬运，只把每条
  /// Dialogue 的样式名指向我们自己的 `Default`。
  static Uint8List _canonicalize(String text) {
    final events = <String>[];
    for (final raw in text.split('\n')) {
      final line = raw.replaceAll('\r', '');
      final lower = line.toLowerCase();
      if (!lower.startsWith('dialogue:') && !lower.startsWith('comment:')) {
        continue;
      }
      final fields = _splitEvent(line);
      if (fields == null) continue;
      final prefix = lower.startsWith('dialogue:') ? 'Dialogue' : 'Comment';
      // 位置化取字段：Layer, Start, End, Style, Name, ML, MR, MV, Effect, Text
      // ——旧脚本的 `Marked`（SSA）与 `Layer`（ASS）在功能上等价。
      // 时间统一改写成 ASS 规范写法 `H:MM:SS.cc`：旧脚本常写 `00:01:42.72`
      // （两位小时），mpv 自己的解析器能吃，但 libass 的事件解析更严格，
      // 一旦它把这一行判为非法就把整条对白丢掉——表现就是「轨道挂上了、
      // 一个字都看不到」（mpv 的 `sub-text` 仍能读出文本，更容易误判）。
      events.add(
        '$prefix: 0,${_normalizeTime(fields[1])},'
        '${_normalizeTime(fields[2])},Default,,0,0,0,,${fields[9]}',
      );
    }
    if (events.isEmpty) return Uint8List.fromList(utf8.encode(text));

    // 头部是纯文本（含中文注释），按 UTF-8 编码；
    // 事件文本来自 latin1 解码的原文，按 latin1 编码回去，字节完全一致。
    // 两段不能混在同一个 StringBuffer 里编码——latin1 编不了中文注释。
    final header = utf8.encode(
      '[Script Info]\n'
      '; 由 AniLink 规范化：原文件是 SSA v4 旧样式表（字段顺序与\n'
      '; ASS v4+ 不符），libass 会把对齐/边距读错导致整条字幕\n'
      '; 画到画面之外。这里保留全部对白与时间轴，样式换成一份\n'
      '; 安全的默认样式（底端居中、白字黑边）。\n'
      '; AniLink-Canonical: $canonicalVersion\n'
      'ScriptType: v4.00+\n'
      'PlayResX: 1280\n'
      'PlayResY: 720\n'
      'WrapStyle: 0\n'
      'ScaledBorderAndShadow: yes\n'
      '\n'
      '[V4+ Styles]\n'
      'Format: Name, Fontname, Fontsize, PrimaryColour, SecondaryColour, '
      'OutlineColour, BackColour, Bold, Italic, Underline, StrikeOut, '
      'ScaleX, ScaleY, Spacing, Angle, BorderStyle, Outline, Shadow, '
      'Alignment, MarginL, MarginR, MarginV, Encoding\n'
      r'Style: Default,Noto Sans CJK SC,48,&H00FFFFFF,&H000000FF,&H00101010,'
      r'&H80000000,0,0,0,0,100,100,0,0,1,2,1,2,40,40,36,1'
      '\n'
      '\n'
      '[Events]\n'
      'Format: Layer, Start, End, Style, Name, MarginL, MarginR, '
      'MarginV, Effect, Text\n',
    );
    final body = latin1.encode('${events.join('\n')}\n');

    final out = Uint8List(header.length + body.length);
    out.setRange(0, header.length, header);
    out.setRange(header.length, out.length, body);
    return out;
  }

  /// 把 `00:01:42.72` / `0:01:42.72` 统一成 ASS 规范的 `0:01:42.72`。
  ///
  /// 解析失败时原样返回（宁可让这一个事件坏掉，也不要整份文件写坏）。
  static String _normalizeTime(String raw) {
    final match = RegExp(r'^\s*(\d+):(\d{1,2}):(\d{1,2})(?:[.,](\d{1,3}))?\s*$')
        .firstMatch(raw);
    if (match == null) return raw.trim();
    String two(String value) => value.padLeft(2, '0');
    var centis = (match.group(4) ?? '0');
    // 一位是「十分之一秒」、两位是厘秒、三位是毫秒，统一折成两位厘秒。
    if (centis.length == 1) {
      centis = '${int.parse(centis) * 10}';
    } else if (centis.length == 3) {
      centis = (int.parse(centis) ~/ 10).toString().padLeft(2, '0');
    } else {
      centis = centis.padLeft(2, '0');
    }
    return '${int.parse(match.group(1)!)}:${two(match.group(2)!)}:'
        '${two(match.group(3)!)}.$centis';
  }

  /// 把一条事件行按前 9 个逗号切成 10 段（最后一段是文本，可含逗号）。
  static List<String>? _splitEvent(String line) {
    final cut = line.indexOf(':');
    if (cut < 0) return null;
    final payload = line.substring(cut + 1);
    final fields = <String>[];
    var start = 0;
    for (var i = 0; i < payload.length && fields.length < 9; i++) {
      if (payload[i] == ',') {
        fields.add(payload.substring(start, i));
        start = i + 1;
      }
    }
    fields.add(payload.substring(start));
    return fields.length == 10 ? fields : null;
  }

  // ---------------------------------------------------------------------------
  // 工具
  // ---------------------------------------------------------------------------

  /// UTF-16 正文解码（跳过 2 字节 BOM）。
  static String _decodeUtf16(Uint8List bytes, {required bool bigEndian}) {
    final units = <int>[];
    for (var i = 2; i + 1 < bytes.length; i += 2) {
      units.add(
        bigEndian
            ? (bytes[i] << 8) | bytes[i + 1]
            : bytes[i] | (bytes[i + 1] << 8),
      );
    }
    return String.fromCharCodes(units);
  }

  /// 文本 → UTF-8 字节，并顺带补一次头。
  static Uint8List _fromText(String text) =>
      repair(Uint8List.fromList(utf8.encode(text))) ??
      Uint8List.fromList(utf8.encode(text));

  static bool _startsWith(Uint8List bytes, List<int> prefix) {
    if (bytes.length < prefix.length) return false;
    for (var i = 0; i < prefix.length; i++) {
      if (bytes[i] != prefix[i]) return false;
    }
    return true;
  }

  static bool _contains(Uint8List bytes, List<int> needle) {
    if (needle.isEmpty || bytes.length < needle.length) return false;
    final first = needle[0];
    final limit = bytes.length - needle.length;
    for (var i = 0; i <= limit; i++) {
      if (bytes[i] != first) continue;
      var match = true;
      for (var j = 1; j < needle.length; j++) {
        if (bytes[i + j] != needle[j]) {
          match = false;
          break;
        }
      }
      if (match) return true;
    }
    return false;
  }
}
