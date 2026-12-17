// 一次性的字幕修复自检脚本（开发期用，不参与打包）。
//
// 用法：
//   dart run tool/repair_smoke.dart <某个 .ass/.srt 文件>
//
// 它会就地跑一遍 `SubtitleScript.repairFile`，打印「是否改写过 / 前后
// 字节数」。改完的文件可以直接丢给 ffmpeg 验证能不能被当成 ass 识别：
//   ffmpeg -hide_banner -i <file> -f null -   # 看 "Input #0, ass"
// 这样就不必每次装到设备上试错。
import 'dart:io';

import 'package:anilink_player_demo/player/subtitle_script.dart';

Future<void> main(List<String> args) async {
  if (args.isEmpty) {
    stderr.writeln('usage: dart run tool/repair_smoke.dart <file>');
    exit(64);
  }
  final file = File(args.first);
  final before = await file.length();
  final changed = await SubtitleScript.repairFile(file);
  final after = await file.length();
  stdout.writeln('changed=$changed before=$before after=$after');
  final head = String.fromCharCodes((await file.readAsBytes()).take(48));
  stdout.writeln('head=${head.replaceAll('\n', r'\n')}');
}
