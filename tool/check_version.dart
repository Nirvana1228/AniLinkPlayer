import 'dart:io';

/// 校验发布版本一致性：
/// - pubspec.yaml 的版本必须与 tag（去掉前缀 v）一致；
/// - CHANGELOG.md 必须包含对应版本的章节；
/// 用法：dart run tool/check_version.dart [v1.4.9]
void main(List<String> args) {
  final pubspec = File('pubspec.yaml').readAsStringSync();
  final match = RegExp(
    r'^version:\s*(\d+\.\d+\.\d+)\+(\d+)\s*$',
    multiLine: true,
  ).firstMatch(pubspec);
  if (match == null) {
    stderr.writeln('pubspec.yaml 缺少 "version: X.Y.Z+N" 格式的版本号');
    exit(2);
  }
  final version = match.group(1)!;
  final build = match.group(2)!;
  final tag = args.isEmpty ? 'v$version' : args.first.trim();
  final normalizedTag = tag.startsWith('v') || tag.startsWith('V')
      ? tag.substring(1)
      : tag;
  if (normalizedTag != version) {
    stderr.writeln('版本不一致：tag=$tag，pubspec=$version+$build');
    exit(1);
  }
  final changelog = File('CHANGELOG.md').readAsStringSync();
  if (!RegExp(
    '^##\\s+${RegExp.escape(version)}\\s*\$',
    multiLine: true,
  ).hasMatch(changelog)) {
    stderr.writeln('CHANGELOG.md 缺少 "## $version" 的发布说明');
    exit(1);
  }
  stdout.writeln('版本校验通过：$tag (build $build)');
}
