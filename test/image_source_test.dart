import 'package:flutter/painting.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:anilink_player_demo/utils/image_source.dart';

void main() {
  group('resolveImageUrl', () {
    setUp(() => imageBaseUrl = 'http://192.168.1.10:8081');

    test('prefixes relative API image URLs with server base', () {
      expect(
        resolveImageUrl(
          '/api/images/bgm?u=https%3A%2F%2Flain.bgm.tv%2Fpic.jpg',
        ),
        'http://192.168.1.10:8081/api/images/bgm?u=https%3A%2F%2Flain.bgm.tv%2Fpic.jpg',
      );
    });

    test('keeps local file paths untouched', () {
      const local =
          '/data/user/0/xyz.ezsky.anilink/files/anilink_downloads/9/cover.jpg';
      expect(resolveImageUrl(local), local);
      expect(isLocalImageSource(resolveImageUrl(local)), isTrue);
    });

    test('keeps absolute URLs untouched', () {
      const url = 'https://lain.bgm.tv/pic/cover/l/1.jpg';
      expect(resolveImageUrl(url), url);
    });

    test('imageProviderFor treats relative API URL as network image', () {
      final provider = imageProviderFor(
        '/api/images/bgm?u=https%3A%2F%2Flain.bgm.tv%2Fpic.jpg',
      );
      expect(provider, isA<NetworkImage>());
    });

    test('imageProviderFor still treats local path as file image', () {
      final provider = imageProviderFor(
        '/data/user/0/xyz.ezsky.anilink/files/cover.jpg',
      );
      expect(provider, isA<FileImage>());
    });
  });
}
