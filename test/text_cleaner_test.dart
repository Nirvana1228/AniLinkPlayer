import 'package:flutter_test/flutter_test.dart';
import 'package:anilink_player_demo/utils/text_cleaner.dart';

void main() {
  group('cleanBangumiText', () {
    test('去掉行内 BBCode 标签，保留正文', () {
      expect(cleanBangumiText('[b]加粗[/b]文字'), '加粗文字');
      expect(cleanBangumiText('看[color=red]这里[/color]'), '看这里');
    });

    test('引用块转为 > 前缀，标记本身消失', () {
      const raw = '[quote][b]fy[/b] 说: 日本会怎么处理[/quote]\n我的回复';
      final cleaned = cleanBangumiText(raw);

      expect(cleaned.contains('['), isFalse, reason: '不应残留方括号');
      expect(cleaned.contains('日本会怎么处理'), isTrue, reason: '应保留被引内容');
      expect(cleaned.contains('我的回复'), isTrue);
      expect(cleaned.startsWith('> '), isTrue);
    });

    test('多段引用的每一行都加前缀', () {
      const raw = '[quote]第一行\n第二行[/quote]';
      final cleaned = cleanBangumiText(raw);
      expect(cleaned, '> 第一行\n> 第二行');
    });

    test('空引用被整体移除', () {
      expect(cleanBangumiText('前[quote][/quote]后'), '前后');
    });

    test('HTML 标签与实体被处理', () {
      expect(cleanBangumiText('第一行<br>第二行'), '第一行\n第二行');
      expect(cleanBangumiText('a &amp; b'), 'a & b');
      expect(cleanBangumiText('&lt;tag&gt;'), '<tag>');
    });

    test('压缩多余空行但不破坏段落', () {
      expect(cleanBangumiText('段一\n\n\n\n段二'), '段一\n\n段二');
    });

    test('未知方括号标签也被清掉', () {
      expect(cleanBangumiText('[unknown]文字[/unknown]'), '文字');
    });

    test('纯文本原样返回（除首尾空白）', () {
      expect(cleanBangumiText('  普通评论  '), '普通评论');
      expect(cleanBangumiText('还是太弱小了'), '还是太弱小了');
    });

    test('空字符串安全', () {
      expect(cleanBangumiText(''), '');
    });
  });
}
