import 'dart:ui' as ui;

import 'package:flutter/material.dart';

import 'remote_image.dart';

/// 高斯模糊封面背景。
///
/// ## 上一版为什么会「一片漆黑 + 拖动时出亮色渐变」
///
/// 原因有三个，叠在一起：
///
/// 1. **`sigma` 太大**（28~30）。`ImageFilter.blur` 的 sigma 是标准差，
///    50dp 边长以下的内容被 sigma=28 模糊后基本被抹成平均值；
///    海报是 2:3 竖构图，铺到 16:9 的横条上要放大 2~3 倍，
///    剩下的就是一块低饱和的灰褐 —— 再叠一层压暗，就变成纯黑了。
/// 2. **放大倍数不足以盖住模糊的边缘衰减**。模糊会把边缘往外晕成透明，
///    如果 `scale` 只有 1.25 而图片本身没有 `BoxFit.cover` 撑满，
///    四周就会露出一圈更暗的底（看起来像「脏边」）。
/// 3. **拖动时的亮色渐变**：`ImageFiltered` 包着 `Transform.scale`，
///    模糊层的绘制边界是**变换前的矩形**；滚动时 GPU 重新光栅化这一层，
///    边缘采样到透明像素后与深色底混合，就出现一条随滚动位置移动的
///    亮色条纹。修法是把模糊与缩放拆开：先按目标尺寸解码（cover），
///    再对**已铺满的**图做模糊，并把模糊层裁到父级范围内。
///
/// ## 现在的做法
///
/// * `sigma` 与容器尺寸挂钩（`blur` 是「相对强度」，实际 sigma 由
///   `LayoutBuilder` 按短边算），保证大小屏观感一致；
/// * 图片用 `BoxFit.cover` + `Transform.scale(scale)` 双保险铺满；
/// * 整层套 `ClipRect`，杜绝模糊晕出的边界被采样；
/// * 压暗不再是「左黑右黑」的死黑渐变，而是**随主题走**的柔和暗化，
///   浅色主题下压的是提亮而不是压暗，否则浅色模式的详情页会变成黑板。
class BlurredBackdrop extends StatelessWidget {
  const BlurredBackdrop({
    super.key,
    required this.imageUrl,
    this.blur = 1.0,
    this.opacity = 1.0,
    this.scale = 1.12,
    this.tint,
    this.fadeBottom = true,
    this.forceDarkScrim = false,
  });

  final String? imageUrl;

  /// 模糊强度倍数。1.0 约等于「30dp 短边 → sigma 14」，细节全糊但不发黑。
  /// 需要更糊就调 1.4，需要还能认出画面内容就 0.7。
  final double blur;

  /// 整层不透明度。压暗靠遮罩控制，这里一般保持 1。
  final double opacity;

  /// 放大倍数。1.12 足够盖住模糊边缘，又不至于让构图完全跑偏。
  final double scale;

  /// 额外的色调遮罩（如详情页按封面取色）。
  final Color? tint;

  /// 底部是否渐隐到页面背景色（详情页头部用；首页横幅用 false
  /// 是因为它下面是继续观看卡片，渐隐会显得脏）。
  final bool fadeBottom;

  /// **强制使用暗色遮罩**，忽略当前主题。
  ///
  /// 用于「图上压白字」的场景（首页横幅、榜单页头）：浅色主题下如果
  /// 按主题压白色蒙版，白字会直接糊在白底上完全看不见。这类区域的
  /// 可读性靠的是**图本身够暗**，与 App 是浅色还是深色无关。
  final bool forceDarkScrim;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final surface = theme.colorScheme.surface;
    // 注意遮罩的取向**不影响底部渐隐的落点**：渐隐永远落到页面背景色。
    // 详情页头部是「暗遮罩 + 白字」，但它下面紧接着浅色主题的正文区，
    // 渐隐必须淡到浅色背景，否则会留一条黑边。

    return LayoutBuilder(
      builder: (context, constraints) {
        // 短边决定 sigma：手机上短边约 160~200dp，平板/横屏更大，
        // 固定 sigma 会让大屏看起来「不够糊」、小屏「糊成一片」。
        final shortSide = constraints.biggest.shortestSide;
        final sigma = (shortSide / 26) * blur;

        return ClipRect(
          child: Stack(
            fit: StackFit.expand,
            children: [
              // 兜底色：图还没到时是主题的面板色，不是死黑。
              ColoredBox(color: theme.colorScheme.surfaceContainerHighest),

              if (imageUrl != null && imageUrl!.isNotEmpty)
                ImageFiltered(
                  // 关键：先把图铺满，再做模糊。顺序反过来（先模糊后缩放）
                  // 会让模糊后的透明边缘被放大成可见的亮边。
                  imageFilter: ui.ImageFilter.blur(
                    sigmaX: sigma,
                    sigmaY: sigma,
                    tileMode: TileMode.decal,
                  ),
                  child: Transform.scale(
                    scale: scale,
                    child: Opacity(
                      opacity: opacity,
                      child: RemoteImage(
                        url: imageUrl,
                        fit: BoxFit.cover,
                        // 背景层只需要「大概的色块」，按一半分辨率解码即可：
                        // 反正要糊掉，原图解码白白吃掉几十 MB 内存。
                        cacheWidth: (shortSide * 1.2).clamp(200, 720),
                      ),
                    ),
                  ),
                ),

              if (tint != null) ColoredBox(color: tint!),

              // 统一的压暗/提亮层。
              //
              // 三档强度：
              // * 强制暗遮罩（图上压白字，如详情页头部/左栏）→ 更重。
              //   封面本身可能非常亮（白底海报、晴天场景），0.52/0.28
              //   压不住，白字会糊在浅色上；这里给 0.70/0.55。
              // * 深色主题 → 0.52/0.28，够暗又不至于把封面完全吃掉。
              // * 浅色主题 → 压白，让深色文字能站住。
              DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: forceDarkScrim
                        ? [
                            Colors.black.withValues(alpha: 0.70),
                            Colors.black.withValues(alpha: 0.55),
                          ]
                        : theme.brightness == Brightness.dark
                        ? [
                            Colors.black.withValues(alpha: 0.52),
                            Colors.black.withValues(alpha: 0.28),
                          ]
                        : [
                            Colors.white.withValues(alpha: 0.55),
                            Colors.white.withValues(alpha: 0.72),
                          ],
                  ),
                ),
              ),

              if (fadeBottom)
                // 底部的渐隐。
                //
                // 之前 `stops: [0.55, 0.86, 1.0]` —— 最后 14% 的高度里
                // 不透明度从 65% 冲到 100%，在明亮的封面色上就形成了一条
                // 明显的横向分界（看着像画了根 Divider，实际只是渐变收太急）。
                //
                // 现在把斜坡拉长到 90% 高度、分 6 档过渡，末尾留一段
                // 已是纯背景色的"平尾"。平尾的作用是让最后一个像素与
                // 页面的 scaffold 背景**完全同色**，边界处没有任何色差，
                // 视觉上就是封面越往下越淡、最后融进页面。
                DecoratedBox(
                  decoration: BoxDecoration(
                    gradient: LinearGradient(
                      begin: Alignment.topCenter,
                      end: Alignment.bottomCenter,
                      colors: [
                        surface.withValues(alpha: 0),
                        surface.withValues(alpha: 0.05),
                        surface.withValues(alpha: 0.14),
                        surface.withValues(alpha: 0.30),
                        surface.withValues(alpha: 0.55),
                        surface.withValues(alpha: 0.82),
                        surface,
                      ],
                      stops: const [0.0, 0.32, 0.50, 0.66, 0.80, 0.91, 1.0],
                    ),
                  ),
                ),
            ],
          ),
        );
      },
    );
  }
}
