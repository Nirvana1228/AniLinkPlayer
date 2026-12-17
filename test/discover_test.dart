import 'package:anilink_player_demo/data/player_settings.dart';
import 'package:anilink_player_demo/models/anime_detail.dart';
import 'package:anilink_player_demo/models/catalog.dart';
import 'package:anilink_player_demo/models/json_value.dart';
import 'package:anilink_player_demo/models/paged.dart';
import 'package:anilink_player_demo/models/user_profile.dart';
import 'package:anilink_player_demo/pages/player_settings_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// 包一层最小 MaterialApp，供设置页与浮层单独测试。
Widget _wrap(Widget child) => MaterialApp(home: child);

void main() {
  group('播放器设置项必须当场刷新（回归：点了开关没反应）', () {
    testWidgets('修改设置后控件立即翻转并由 draft 反映', (tester) async {
      final draft = ValueNotifier(const PlayerSettings());
      addTearDown(draft.dispose);
      final entries = buildPlayerSettingsEntries(
        draft: draft,
        onChanged: (_) {},
      );
      final gesture = entries.firstWhere((e) => e.title == '手势与双击');

      await tester.pumpWidget(
        _wrap(Scaffold(body: Builder(builder: gesture.builder))),
      );
      await tester.pumpAndSettle();

      Finder switchOf(String title) => find.descendant(
        of: find.ancestor(
          of: find.text(title),
          matching: find.byType(PlayerSettingTile),
        ),
        matching: find.byType(Switch),
      );
      bool valueOf(String title) =>
          tester.widget<Switch>(switchOf(title)).value;

      expect(valueOf('横向滑动调整视频进度'), isTrue);

      await tester.tap(switchOf('横向滑动调整视频进度'));
      await tester.pumpAndSettle();

      expect(valueOf('横向滑动调整视频进度'), isFalse);
      expect(draft.value.horizontalSwipeSeek, isFalse);
    });

    testWidgets('改动会通过 onChanged 实时回传', (tester) async {
      final draft = ValueNotifier(const PlayerSettings());
      addTearDown(draft.dispose);
      final received = <PlayerSettings>[];
      final entries = buildPlayerSettingsEntries(
        draft: draft,
        onChanged: received.add,
      );
      final gesture = entries.firstWhere((e) => e.title == '手势与双击');

      await tester.pumpWidget(
        _wrap(Scaffold(body: Builder(builder: gesture.builder))),
      );
      await tester.pumpAndSettle();

      final tile = find.ancestor(
        of: find.text('横向滑动调整视频进度'),
        matching: find.byType(PlayerSettingTile),
      );
      await tester.tap(
        find.descendant(of: tile, matching: find.byType(Switch)),
      );
      await tester.pumpAndSettle();

      expect(received, isNotEmpty);
      expect(received.last.horizontalSwipeSeek, isFalse);
    });
  });

  group('相关作品解析', () {
    test('读取 animeTitle 作为展示标题，并兼容关系字段', () {
      final related = AnimeRelated.fromJson(const {
        'animeId': 10944,
        'animeTitle': '进击的巨人 第二季',
        'imageUrl': 'https://example.com/poster.jpg',
      });
      expect(related.animeId, '10944');
      expect(related.title, '进击的巨人 第二季');
      expect(related.relation, '相关');

      final relationOnly = AnimeRelated.fromJson(const {
        'relation': '前传',
        'animeTitle': '',
      });
      expect(relationOnly.title, isNull);
      expect(relationOnly.relation, '前传');
    });
  });

  group('Paged 分页解析', () {
    test('totalElements 是字符串也能解析（服务端确实这么返回）', () {
      final page = Paged.fromJson<AnimeSearchItem>({
        'content': [
          {
            'id': '1',
            'animeId': '17947',
            'title': 'Re：从零开始的异世界生活 第三季',
            'type': 'tvseries',
          },
        ],
        'totalElements': '643',
        'totalPages': 215,
        'currentPage': 1,
        'pageSize': 24,
        'hasNext': true,
      }, AnimeSearchItem.fromJson);

      expect(page.total, 643);
      expect(page.totalPages, 215);
      expect(page.hasMore, isTrue);
      expect(page.items.single.animeId, 17947);
      expect(page.items.single.typeLabel, 'TV动画');
    });

    test('缺关键字段的条目被丢弃，不炸整页', () {
      final page = Paged.fromJson<AnimeSearchItem>({
        'content': [
          {'animeId': '17947', 'title': '有效条目'},
          {'title': '缺 animeId'},
          {'animeId': '0', 'title': 'id 非法'},
          'not-a-map',
        ],
        'totalElements': 4,
      }, AnimeSearchItem.fromJson);

      expect(page.items, hasLength(1));
      expect(page.items.single.title, '有效条目');
    });

    test('append 会拼接条目并继承页信息', () {
      final first = Paged<AnimeSearchItem>(
        items: [
          AnimeSearchItem.fromJson({'animeId': '1', 'title': 'A'})!,
        ],
        total: 2,
        page: 1,
        totalPages: 2,
        hasMore: true,
      );
      final second = Paged<AnimeSearchItem>(
        items: [
          AnimeSearchItem.fromJson({'animeId': '2', 'title': 'B'})!,
        ],
        total: 2,
        page: 2,
        totalPages: 2,
        hasMore: false,
      );

      final merged = first.append(second);
      expect(merged.items.map((e) => e.title), ['A', 'B']);
      expect(merged.page, 2);
      expect(merged.hasMore, isFalse);
    });
  });

  group('番剧资料库条目解析', () {
    test('rating 为 0 视为暂无评分', () {
      final item = BangumiLibraryItem.fromJson({
        'animeId': 20335,
        'animeTitle': '灵境行者',
        'rating': 0,
        'type': 'tvseries',
        'typeDescription': 'TV动画',
        'isOnAir': true,
        'airDay': 4,
      })!;

      expect(item.rating, isNull);
      expect(item.typeLabel, 'TV动画');
      expect(item.airDayLabel, '周四');
    });

    test('缺 typeDescription 时回退到 type 的中文映射', () {
      final item = BangumiLibraryItem.fromJson({
        'animeId': 1,
        'animeTitle': '某番',
        'type': 'movie',
      })!;
      expect(item.typeLabel, '剧场版');
    });

    test('排行榜条目中文名优先', () {
      final item = BangumiRankItem.fromJson({
        'subjectId': 326,
        'name': '攻殻機動隊 S.A.C. 2nd GIG',
        'nameCn': '攻壳机动队 S.A.C. 2nd GIG',
        'date': '2004-01-01',
        'rank': 2,
        'score': 9.16,
      })!;

      expect(item.displayName, '攻壳机动队 S.A.C. 2nd GIG');
      expect(item.yearLabel, '2004');
    });
  });

  group('个人中心数据解析', () {
    test('UserInfo 角色与首字母', () {
      final user = UserInfo.fromJson({
        'id': '1',
        'username': 'ezsky',
        'email': 'example@example.com',
        'roleCodeList': ['super-admin'],
        'isActive': true,
        'bangumiBound': true,
        'bangumiNickname': '事件视界',
      })!;

      expect(user.roleLabel, '超级管理员');
      expect(user.initial, 'E');
      expect(user.bangumiNickname, '事件视界');
    });

    test('播放历史的进度百分比与文案', () {
      final item = PlayHistoryItem.fromJson({
        'id': '801',
        'animeId': '19308',
        'animeTitle': '学生会也有洞！',
        'videoId': '2129262828483719168',
        'videoName': '第9话 驹絽与动物园',
        'episodeId': '193080009',
        'progressSeconds': '713',
        'durationSeconds': '1426',
        'progressPercentage': 50,
        'isCompleted': false,
      })!;

      expect(item.progressSeconds, 713);
      expect(item.durationSeconds, 1426);
      expect(item.ratio, closeTo(0.5, 0.001));
      expect(item.progressLabel, '11:53 / 23:46');
    });

    test('追番状态枚举映射', () {
      final item = FollowItem.fromJson({
        'id': '804',
        'animeId': '16054',
        'animeTitle': '鬼灭之刃 游郭篇',
        'status': 'wish',
        'unreadEpisodeCount': 11,
      })!;

      expect(item.status, FollowStatus.wish);
      expect(item.statusLabel, '想看');
      expect(item.isBgmOnly, isFalse);
    });

    test('只关联 Bangumi 的追番被识别为 bgm-only', () {
      final item = FollowItem.fromJson({
        'id': '1',
        'bangumiSubjectId': '328195',
        'animeTitle': '某番',
      })!;
      expect(item.isBgmOnly, isTrue);
    });
  });

  group('JSON 取值容错', () {
    test('字符串数字互转', () {
      expect(asInt('643'), 643);
      expect(asInt('  42 '), 42);
      expect(asInt(7), 7);
      expect(asInt(null), isNull);
      expect(asInt('abc'), isNull);
      expect(asDouble('9.15'), 9.15);
      expect(asBool('true'), isTrue);
      expect(asBool(0), isFalse);
    });

    test('空串与字面 "null" 视为缺失', () {
      expect(asString(''), isNull);
      expect(asString('   '), isNull);
      expect(asString('null'), isNull);
      expect(asString(' real '), 'real');
    });
  });
}
