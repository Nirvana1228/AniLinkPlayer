import 'dart:convert';
import 'dart:io';

import 'package:anilink_player_demo/data/update_service.dart';
import 'package:anilink_player_demo/models/trending.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  group('更新源自动加速', () {
    test('下载时探测最快渠道，校验失败自动切换下一个来源', () async {
      final payload = utf8.encode('anilink-update-payload');
      final digest = 'sha256:${sha256.convert(payload)}';
      final temp = Directory.systemTemp.createTempSync('anilink-update-');
      addTearDown(() {
        if (temp.existsSync()) temp.deleteSync(recursive: true);
      });

      final client = MockClient((request) async {
        final host = request.url.host;
        if (request.method == 'HEAD') {
          // GitHub 直连探测最快；两个加速链路依次更慢。
          if (host == 'gh-proxy.com') {
            await Future<void>.delayed(const Duration(milliseconds: 25));
          } else if (host == 'ghfast.top') {
            await Future<void>.delayed(const Duration(milliseconds: 60));
          }
          return http.Response.bytes(const [], 200);
        }
        if (request.method == 'GET') {
          if (host == 'github.com') {
            // 直连文件损坏（digest 不匹配），应被丢弃并切换镜像。
            return http.Response.bytes(
              utf8.encode('corrupted'),
              200,
              headers: {'content-length': '9'},
            );
          }
          if (host == 'gh-proxy.com') {
            return http.Response.bytes(
              payload,
              200,
              headers: {'content-length': '${payload.length}'},
            );
          }
        }
        return http.Response('not found', 404);
      });

      final asset = UpdateAsset(
        name: 'AniLinkPlayer-v1.5.2-windows-x64.zip',
        downloadUrl: 'https://github.com/owner/repo/releases/download/v1.5.2/AniLinkPlayer-v1.5.2-windows-x64.zip',
        size: payload.length,
        digest: digest,
      );
      final info = UpdateInfo(
        version: '1.5.2',
        tagName: 'v1.5.2',
        releaseUrl: 'https://github.com/owner/repo/releases/tag/v1.5.2',
        notes: '',
        asset: asset,
      );
      final sources = <String>[];
      final result = await UpdateService.downloadUpdate(
        info,
        client: client,
        directory: temp,
        onSourceChanged: sources.add,
      );

      expect(result.readAsBytesSync(), payload);
      expect(sources.first, 'GitHub 直连');
      expect(sources, contains('gh-proxy.com 加速'));
    });

    test('rankDownloadSources 把不可达渠道排在可达渠道之后', () async {
      final client = MockClient((request) async {
        if (request.url.host == 'github.com') {
          throw const SocketException('blocked');
        }
        return http.Response.bytes(const [], 200);
      });

      final ranked = await UpdateService.rankDownloadSources(
        'https://github.com/owner/repo/releases/download/v1.5.2/a.zip',
        client: client,
      );

      expect(ranked.first.isMirror, isTrue);
      expect(ranked.last.isMirror, isFalse);
    });

    test('GitHub API 直连失败时改用加速链路查询 Release', () async {
      final client = MockClient((request) async {
        if (request.url.host == 'api.github.com') {
          return http.Response('rate limited', 403);
        }
        if (request.url.host == 'gh-proxy.com') {
          return http.Response(
            jsonEncode({
              'tag_name': 'v1.5.2',
              'html_url': 'https://github.com/owner/repo/releases/tag/v1.5.2',
              'body': '修复更新',
              'draft': false,
              'prerelease': false,
              'assets': [
                for (final name in [
                  'AniLinkPlayer-v1.5.2-arm64-v8a.apk',
                  'AniLinkPlayer-v1.5.2-windows-x64.zip',
                  'AniLinkPlayer-v1.5.2-linux-x64.tar.gz',
                  'AniLinkPlayer-v1.5.2-macos.zip',
                  'AniLinkPlayer-v1.5.2-ios-unsigned.ipa',
                ])
                  {
                    'name': name,
                    'browser_download_url':
                        'https://github.com/owner/repo/releases/download/v1.5.2/$name',
                    'size': 10,
                  },
              ],
            }),
            200,
            headers: {'content-type': 'application/json'},
          );
        }
        return http.Response('', 404);
      });

      final info = await UpdateService.checkForUpdates(
        client: client,
        currentVersion: '1.5.1',
        repository: 'owner/repo',
      );

      expect(info, isNotNull);
      expect(info!.version, '1.5.2');
    });
  });

  group('榜单时间区间', () {
    test('本季新番榜退化成同一天时按数据日期所在季度修正', () {
      final board = TrendingBoard.fromJson({
        'summary': {
          'title': '本季新番热播榜',
          'period': 'season',
          'dateFrom': '2026-12-16',
          'dateTo': '2026-12-16',
          'latestDataDate': '2026-12-16',
        },
        'bangumiList': const [],
      });

      expect(board, isNotNull);
      expect(board!.dateFrom, '2026-10-01');
      expect(board.dateTo, '2026-12-31');
    });

    test('周榜区间保持服务端返回值', () {
      final board = TrendingBoard.fromJson({
        'summary': {
          'title': '最近一周热播榜',
          'period': 'week',
          'dateFrom': '2026-12-10',
          'dateTo': '2026-12-16',
        },
        'bangumiList': const [],
      });

      expect(board!.dateFrom, '2026-12-10');
      expect(board.dateTo, '2026-12-16');
    });
  });
}
