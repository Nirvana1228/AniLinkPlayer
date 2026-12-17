/// 把 Bangumi 评论里的 BBCode / HTML 片段转成可读纯文本。
///
/// Bangumi 的楼中楼会带 `[quote][b]xxx[/b] 说:[/quote]` 这类标记，
/// Flutter 的 `Text` 不解析它们，直接展示会是一堆方括号标签。
/// 这里做保守清洗：去标签、解常用实体、压缩空行，**保留正文**。
String cleanBangumiText(String raw) {
  if (raw.isEmpty) return raw;

  var text = raw;

  // 1. 引用块：`[quote]...[/quote]` → 去掉标记但保留被引用的文字，
  //    并在前面加「> 」让层次仍可辨认。
  text = text.replaceAllMapped(
    RegExp(r'\[quote\]([\s\S]*?)\[/quote\]', caseSensitive: false),
    (match) {
      final inner = match.group(1)?.trim() ?? '';
      if (inner.isEmpty) return '';
      return inner
          .split('\n')
          .map((line) => line.trim().isEmpty ? '' : '> $line')
          .join('\n');
    },
  );

  // 2. 其余成对 BBCode 标签（b/i/u/s/color/size/url/mask 等）只去标签留文字。
  text = text.replaceAll(
    RegExp(
      r'\[/?(?:b|i|u|s|del|color|size|url|mask|img|code|center|left|right)'
      r'(?:=[^\]]*)?\]',
      caseSensitive: false,
    ),
    '',
  );

  // 3. 残留的孤立方括号标签（未知标签）一并去掉，避免露出 `[foo]`。
  text = text.replaceAll(
    RegExp(r'\[/?(?:[a-z]{1,12})(?:=[^\]]*)?\]', caseSensitive: false),
    '',
  );

  // 4. HTML 标签与常见实体。
  text = text
      .replaceAll(RegExp(r'<br\s*/?>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'</p>', caseSensitive: false), '\n')
      .replaceAll(RegExp(r'<[^>]+>'), '')
      .replaceAll('&nbsp;', ' ')
      .replaceAll('&amp;', '&')
      .replaceAll('&lt;', '<')
      .replaceAll('&gt;', '>')
      .replaceAll('&quot;', '"')
      .replaceAll('&#39;', "'");

  // 5. 压缩空行与行首尾空白。
  text = text.split('\n').map((line) => line.trimRight()).join('\n');
  text = text.replaceAll(RegExp(r'\n{3,}'), '\n\n');

  return text.trim();
}
