import 'package:flutter/material.dart';

/// 封面内底部的标题覆盖层：黑色渐变打底 + 白色标题。
///
/// ## 为什么标题要压在封面里
///
/// 封面下方的独立标题有二个问题：
///
/// 1. **版面被切成两截**。海报是 2:3 的完整构图，标题另起一行后，卡片
///    变成「一张图 + 一行字」，视觉上不再是 MD3 那种浑然一体的卡片；
/// 2. **浅色海报边缘会漏**。封面底色千差万别（白底海报、亮天空、纯色
///    背景），独立标题行永远只能压在页面背景上，而页面背景是跟随主题
///    变化的——深色主题下白字没问题，浅色主题下就得换成黑字，
///    于是同一个列表里不同卡片的标题颜色得各看着办。
///
/// 压进封面之后，标题背后恒为「图片 + 固定的黑色渐变」，所以
/// **永远是白字**，与主题无关，也不需要为浅色封面单独调色。
class PosterTitleOverlay extends StatelessWidget {
  const PosterTitleOverlay({
    super.key,
    required this.title,
    this.subtitle,
    this.trailing,
    this.maxLines = 2,
    this.fontSize = 12,
    this.padding = const EdgeInsets.fromLTRB(9, 26, 9, 8),
  });

  final String title;
  final String? subtitle;

  /// 右上角或右下角的附加信息（评分、集数徽标等）。
  final Widget? trailing;

  final int maxLines;
  final double fontSize;
  final EdgeInsets padding;

  @override
  Widget build(BuildContext context) {
    return IgnorePointer(
      child: Align(
        alignment: Alignment.bottomCenter,
        child: Container(
          width: double.infinity,
          padding: padding,
          decoration: const BoxDecoration(
            // 三段式渐变：最下面是接近不透明的黑，往上快速衰减。
            // 单段线性渐变会在封面中部留下一条硬边。
            gradient: LinearGradient(
              begin: Alignment.bottomCenter,
              end: Alignment.topCenter,
              stops: [0.0, 0.55, 1.0],
              colors: [Color(0xE6000000), Color(0x8A000000), Color(0x00000000)],
            ),
          ),
          child: Row(
            crossAxisAlignment: CrossAxisAlignment.end,
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    Text(
                      title,
                      maxLines: maxLines,
                      overflow: TextOverflow.ellipsis,
                      style: TextStyle(
                        fontSize: fontSize,
                        height: 1.25,
                        fontWeight: FontWeight.w600,
                        color: Colors.white,
                        shadows: const [
                          // 亮封面（白底海报）上，纯白字在渐变最上沿
                          // 仍可能糊掉，加一层极轻的投影兜底。
                          Shadow(
                            color: Color(0x66000000),
                            blurRadius: 3,
                            offset: Offset(0, 1),
                          ),
                        ],
                      ),
                    ),
                    if (subtitle != null) ...[
                      const SizedBox(height: 2),
                      Text(
                        subtitle!,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: TextStyle(
                          fontSize: fontSize - 1.5,
                          color: Colors.white.withValues(alpha: 0.78),
                        ),
                      ),
                    ],
                  ],
                ),
              ),
              if (trailing != null) ...[const SizedBox(width: 6), trailing!],
            ],
          ),
        ),
      ),
    );
  }
}
