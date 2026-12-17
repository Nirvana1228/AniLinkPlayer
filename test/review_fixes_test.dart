import 'dart:convert';

import 'package:anilink_player_demo/data/anilink_api.dart';
import 'package:anilink_player_demo/data/download_manager.dart';
import 'package:anilink_player_demo/data/download_store.dart';
import 'package:anilink_player_demo/data/progress_reporter.dart';
import 'package:anilink_player_demo/data/update_service.dart';
import 'package:anilink_player_demo/models/paged.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:shared_preferences/shared_preferences.dart';

void main() {
  group('下载缓存合并', () {
    test('新批次没有 detailJson 时保留已有离线详情与封面', () {
      const existing = CachedAnime(
        animeId: 1,
        title: '旧标题',
        coverUrl: '/cache/1/cover.jpg',
        summary: '旧简介',
        detailJson: {
          'bangumi': {'animeTitle': '旧标题'},
        },
        episodes: [
          CachedEpisode(
            videoId: '1',
            episodeTitle: '第1话',
            videoPath: '/cache/1/1.mp4',
          ),
        ],
      );
      const incoming = CachedAnime(
        animeId: 1,
        title: '新标题',
        episodes: [CachedEpisode(videoId: '2', episodeTitle: '第2话')],
      );

      final merged = mergeCachedAnime(existing, incoming);

      expect(merged.title, '新标题');
      expect(merged.coverUrl, '/cache/1/cover.jpg');
      expect(merged.summary, '旧简介');
      expect(merged.detailJson, existing.detailJson);
      expect(merged.episodes.map((e) => e.videoId), ['2', '1']);
    });

    test('已有剧集的下载状态不会被新元数据覆盖', () {
      const existing = CachedAnime(
        animeId: 1,
        title: 'A',
        episodes: [
          CachedEpisode(
            videoId: '1',
            episodeTitle: '第1话',
            videoPath: '/cache/1/1.mp4',
          ),
        ],
      );
      const incoming = CachedAnime(
        animeId: 1,
        title: 'A',
        episodes: [CachedEpisode(videoId: '1', episodeTitle: '第1话')],
      );

      final merged = mergeCachedAnime(existing, incoming);

      expect(merged.episodes.single.videoPath, '/cache/1/1.mp4');
    });
  });

  group('分页解析', () {
    test('缺少 totalPages 时回退到 hasNext', () {
      final page = Paged.fromJson<int>({
        'content': [1, 2],
        'currentPage': 1,
        'hasNext': true,
      }, (json) => 1);

      expect(page.hasMore, isTrue);
      expect(page.totalPages, 2);
    });

    test('totalPages 存在时仍以 currentPage < totalPages 为准', () {
      final page = Paged.fromJson<int>({
        'content': [1],
        'currentPage': 1,
        'totalPages': 3,
        'hasNext': false,
      }, (json) => 1);

      expect(page.hasMore, isTrue);
      expect(page.totalPages, 3);
    });
  });

  group('字幕轨道', () {
    test('未知/路径穿越格式回退为 ass', () {
      final track = SubtitleTrackInfo.fromJson({
        'id': 7,
        'trackName': '测试',
        'subtitleFormat': '../../evil',
      });

      expect(track, isNotNull);
      expect(track!.format, 'ass');
    });
  });

  group('进度队列', () {
    test('切换服务器前先持久化旧队列，切回后仍能恢复', () async {
      SharedPreferences.setMockInitialValues({});
      final api = AniLinkApi(
        baseUrl: 'http://example.invalid',
        client: MockClient((request) async => http.Response('{}', 500)),
      );
      addTearDown(api.dispose);
      final reporter = ProgressReporter(api: api);
      await reporter.setServer('server-a');
      await reporter.report(
        const PendingProgress(
          videoId: '101',
          videoName: '第1话',
          progressSeconds: 30,
          durationSeconds: 100,
          capturedAt: 1000,
        ),
        offline: true,
      );
      expect(reporter.pendingCount, 1);

      await reporter.setServer('server-b');
      expect(reporter.pendingCount, 0);

      await reporter.setServer('server-a');
      expect(reporter.pendingCount, 1);
    });
  });

  group('更新包', () {
    test('解析 GitHub Release asset 的 sha256 digest', () async {
      final client = MockClient((request) async {
        return http.Response(
          jsonEncode({
            'tag_name': 'v1.5.0',
            'html_url': 'https://github.com/owner/repo/releases/tag/v1.5.0',
            'body': '更新说明',
            'draft': false,
            'prerelease': false,
            'assets': [
              for (final name in [
                'AniLinkPlayer-v1.5.0-arm64-v8a.apk',
                'AniLinkPlayer-v1.5.0-armeabi-v7a.apk',
                'AniLinkPlayer-v1.5.0-x86_64.apk',
                'AniLinkPlayer-v1.5.0-windows-x64.zip',
                'AniLinkPlayer-v1.5.0-macos.zip',
                'AniLinkPlayer-v1.5.0-ios-unsigned.ipa',
                'AniLinkPlayer-v1.5.0-linux-x64.tar.gz',
              ])
                {
                  'name': name,
                  'browser_download_url':
                      'https://github.com/owner/repo/releases/download/v1.5.0/$name',
                  'size': 1024,
                  'digest': 'sha256:0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef',
                },
            ],
          }),
          200,
          headers: {'content-type': 'application/json'},
        );
      });

      final info = await UpdateService.checkForUpdates(
        client: client,
        currentVersion: '1.4.9',
        repository: 'owner/repo',
      );

      expect(info, isNotNull);
      expect(info!.asset?.digest, startsWith('sha256:'));
    });
  });
}
