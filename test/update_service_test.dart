import 'dart:convert';

import 'package:anilink_player_demo/data/update_service.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

void main() {
  test('版本解析与比较', () {
    expect(UpdateService.normalizeVersion('v1.5.0'), '1.5.0');
    expect(UpdateService.normalizeVersion('V1.5.0+5033'), '1.5.0');
    expect(UpdateService.compareVersions('1.5.0', '1.4.9'), greaterThan(0));
    expect(UpdateService.compareVersions('1.4.9', '1.5.0'), lessThan(0));
    expect(UpdateService.compareVersions('2.0', '2.0.0'), 0);
  });

  test('读取 GitHub Release 并匹配当前平台安装包', () async {
    final client = MockClient((request) async {
      expect(request.url.path, contains('/releases/latest'));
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
    expect(info!.version, '1.5.0');
    expect(info.asset, isNotNull);
    expect(info.asset!.downloadUrl, contains('v1.5.0/'));
    expect(info.notes, '更新说明');
  });

  test('仓库尚未发布 Release 时给出可读错误', () async {
    final client = MockClient((request) async => http.Response('', 404));
    await expectLater(
      UpdateService.checkForUpdates(
        client: client,
        currentVersion: '1.5.0',
        repository: 'owner/repo',
      ),
      throwsA(
        isA<UpdateException>().having(
          (error) => error.message,
          'message',
          contains('暂无可用 Release'),
        ),
      ),
    );
  });

  test('相同版本不提示更新', () async {
    final client = MockClient((request) async {
      return http.Response(
        jsonEncode({
          'tag_name': 'v1.5.0',
          'html_url': '',
          'body': '',
          'draft': false,
          'prerelease': false,
          'assets': const [],
        }),
        200,
      );
    });
    final info = await UpdateService.checkForUpdates(
      client: client,
      currentVersion: '1.5.0+5033',
      repository: 'owner/repo',
    );
    expect(info, isNull);
  });
}
