import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/physics.dart';

/// 动效时长与曲线常量。
///
/// 统一出处，避免各处随手写 200/250/300 导致节奏不一致。
///
/// ## 曲线族沿用 参考设计 的 `NeriMotion`
///
/// M3 的 emphasized 系列本身就是「起步快、尾巴长」，但 Flutter 的
/// `Curves.fastOutSlowIn` 是它的一条**近似**（0.4, 0, 0.2, 1），
/// 尾段比 M3 规范值更早收敛。规范值 `CubicBezier(0.2, 0, 0, 1)`
/// 在 220ms 的短转场里差别明显：`fastOutSlowIn` 会让人感觉
/// 「动到 80% 就停住了」，而规范曲线是一直滑到最后才落位。
///
/// 所以这里把 参考设计 用的五条曲线原样搬过来，全 App 只用这一套。
abstract final class AppMotion {
  // ---- 时长 ----
  /// 小范围状态变化（开关、选中态、图标缩放）。
  static const Duration short = Duration(milliseconds: 180);

  /// 面板/抽屉进出。
  static const Duration medium = Duration(milliseconds: 280);

  /// 整页共享元素转场。
  static const Duration long = Duration(milliseconds: 420);

  /// 页面进入（平台默认转场由 MaterialApp 控制，这里仅作统一时长）。
  static const Duration pageEnter = Duration(milliseconds: 220);

  /// 页面退出。比进入略长，收回去才显得从容。
  static const Duration pageExit = Duration(milliseconds: 240);

  // ---- M3 / 参考设计 曲线 ----

  /// M3 emphasized。大多数「物体从 A 到 B」的默认曲线。
  static const Curve emphasized = Cubic(0.2, 0, 0, 1);

  /// M3 emphasized-decelerate。进入画面、展开面板。
  static const Curve emphasizedDecelerate = Cubic(0.05, 0.7, 0.1, 1);

  /// M3 emphasized-accelerate。离开画面、收起面板。
  static const Curve emphasizedAccelerate = Cubic(0.3, 0, 0.8, 0.15);

  /// 缓入缓出，用于需要「两头都慢」的对称位移（tab 指示器滑动）。
  static const Curve smoothInOut = Cubic(0.45, 0, 0.15, 1);

  /// 弱化的加速曲线：收起时不想太急（sheet 下滑）。
  static const Curve emphasizedAccelerateSoft = Cubic(0.55, 0, 0.3, 1);

  // ---- 兼容旧名 ----
  /// 页面/卡片进场用的曲线：先快后慢，符合「物体减速停下」的直觉。
  static const Curve enter = emphasizedDecelerate;

  /// 离场用反向曲线，避免「飞出去还带着减速」的怪异感。
  static const Curve exit = emphasizedAccelerate;

  /// 弹性回弹（列表项落位、缩略图放大）。
  static const Curve spring = Curves.easeOutBack;

  // ---- Spring 参数（参考设计 的 `NeriMotion` 常量）----
  //
  // ⚠️ 这些是**阻尼比**（damping ratio，ζ），不是阻尼系数：
  // Compose 的 `spring(dampingRatio = 0.88f)` 里 1.0 = 临界阻尼，
  // 0.88 ≈ 几乎无回弹、0.7 = 明显回弹。`SpringCurve` 内部会把
  // ζ 换算成物理阻尼 c = 2ζ√(km)。此前把 0.88 当原始 c 传入，
  // 实际阻尼比只有 0.023 —— 弹簧剧烈振荡，选中角标来回横跳，
  // 就是风格切换「闪烁」的真根因。

  /// 平滑弹簧：几乎无回弹，落位干净。
  static const double smoothDamping = 0.88;
  static const double smoothStiffness = 380;

  /// 轻快弹簧：用于点击反馈。
  static const double snappyDamping = 0.8;
  static const double snappyStiffness = 700;

  /// 有回弹的弹簧：用于「加入」这类需要一点雀跃感的动作。
  static const double bouncyDamping = 0.7;
  static const double bouncyStiffness = 460;

  static Curve smoothSpring() =>
      SpringCurve(damping: smoothDamping, stiffness: smoothStiffness);

  static Curve snappySpring() =>
      SpringCurve(damping: snappyDamping, stiffness: snappyStiffness);

  static Curve bouncySpring() =>
      SpringCurve(damping: bouncyDamping, stiffness: bouncyStiffness);
}

/// 把物理弹簧包成 [Curve]。
///
/// Flutter 自带 `Curves.easeOutBack` 之类的「假弹簧」——它是一条固定
/// 的贝塞尔，回弹幅度和刚度写死。真弹簧的好处是**落位时间与参数相关**：
/// 阻尼比 0.88 / 刚度 380 的那条会在约 320ms 内收敛且几乎不越界，
/// 正好是「按下 → 抬起」该有的手感。
///
/// 用 `SpringSimulation` 采样：`transform(t)` 把归一化时间映射到
/// 归一化位移，超过 1 的部分就是回弹。
///
/// ## 参数语义
///
/// [damping] 是**阻尼比**（ζ，与 Compose `spring(dampingRatio:)` 同义）：
/// 1.0 = 临界阻尼、0.88 ≈ 近临界无回弹、<1 才有回弹。内部按
/// `c = 2ζ√(k·m)` 换算成 `SpringDescription.damping` 需要的原始阻尼
/// 系数。此前误把 ζ 当 c 直接传入（ζ=0.88 → 实际阻尼比 0.023），
/// 弹簧剧烈欠阻尼振荡——选中角标在两张卡之间来回横跳，正是
/// 风格切换「闪烁」的真根因，见 [AppMotion.smoothDamping] 注释。
class SpringCurve extends Curve {
  SpringCurve({
    required double damping,
    required double stiffness,
    double mass = 1,
    double velocity = 0,
  }) : _simulation = SpringSimulation(
         SpringDescription(
           mass: mass,
           stiffness: stiffness,
           // 阻尼比 ζ → 物理阻尼 c = 2ζ√(k·m)。
           damping: 2 * damping * math.sqrt(stiffness * mass),
         ),
         // 从 0 到 1 的位移；初始速度 0 表示「松手瞬间是静止的」。
         0,
         1,
         velocity,
       ) {
    // 采样一遍求出「实际收敛到 1 的时间」，作为归一化基准。
    // 直接用 1 秒会让所有弹簧看起来都慢吞吞的。
    var t = 0.0;
    const step = 1 / 600;
    while (t < 1.2) {
      final value = _simulation.x(t);
      if ((value - 1).abs() < 0.0008 && _simulation.dx(t).abs() < 0.01) {
        break;
      }
      t += step;
    }
    _settleSeconds = math.max(t, 0.12);
  }

  final SpringSimulation _simulation;
  late final double _settleSeconds;

  @override
  double transformInternal(double t) {
    final clamped = t.clamp(0.0, 1.0);
    return _simulation.x(clamped * _settleSeconds);
  }
}

/// 卡片 → 详情页的**共享元素**标签。
///
/// Flutter 的 Hero 转场需要两端用同一个 tag。海报在列表里、详情页头部
/// 也有一张同图，两者用 `heroTagFor(...)` 生成同一字符串即可自动位移+缩放，
/// 这就是业界常说的「共享元素转场 / shared element transition」
/// （Material 的 container transform、iOS 的 Hero Animation 都是这一族）。
///
/// tag 里必须带**画面尺寸**区分：同一部番剧可能同时出现在首页横幅、
/// 继续观看、榜单三处，若 tag 只按 animeId 生成，同一帧里会出现多个
/// 同 tag 的 Hero，Flutter 会抛「multiple heroes share the same tag」。
String heroTagFor(Object id, String surface) => 'hero:$surface:$id';

/// 常用的「点按缩放」包裹层。
///
/// 比 [InkWell] 更适合图片卡：点击时整块轻微缩小再回弹，
/// 观感接近系统相册，且不会在图片上留下水波纹。
///
/// ## 鼠标交互（桌面端）
///
/// 之前是纯 `GestureDetector`——桌面上鼠标悬停没有任何反馈、光标
/// 不变、也不进语义树，一用鼠标就「露馅」。现在补上三样标准件：
///
/// * `MouseRegion` + cursor: click——悬停时光标变成手型；
/// * hover 时轻微放大到 `hoverScale`（1.02），提供悬停反馈；
/// * `InkWell` 包在缩放层内承担语义（tap 语义、focus 遍历），
///   视觉上关闭水波纹，按压仍由 `AnimatedScale` 表达。
class TapScale extends StatefulWidget {
  const TapScale({
    super.key,
    required this.child,
    required this.onTap,
    this.onLongPress,
    this.scale = 0.96,
    this.hoverScale = 1.02,
  });

  final Widget child;
  final VoidCallback onTap;

  /// 长按回调（如「单独缓存这一集」）。
  final VoidCallback? onLongPress;

  final double scale;

  /// 桌面端鼠标悬停的放大幅度。手机上永远不会触发。
  final double hoverScale;

  @override
  State<TapScale> createState() => _TapScaleState();
}

class _TapScaleState extends State<TapScale> {
  bool _pressed = false;
  bool _hovered = false;

  @override
  Widget build(BuildContext context) {
    return MouseRegion(
      cursor: SystemMouseCursors.click,
      onEnter: (_) => setState(() => _hovered = true),
      onExit: (_) => setState(() => _hovered = false),
      child: Material(
        type: MaterialType.transparency,
        child: InkWell(
          onTap: widget.onTap,
          onLongPress: widget.onLongPress,
          onHighlightChanged: (value) {
            if (_pressed != value) setState(() => _pressed = value);
          },
          splashColor: Colors.transparent,
          highlightColor: Colors.transparent,
          hoverColor: Colors.transparent,
          // 键盘焦点必须有可见反馈；之前设为 transparent 会让桌面/
          // TalkBack 用户不知道焦点在哪。
          focusColor: Theme.of(context).colorScheme.primary
              .withValues(alpha: 0.12),
          child: AnimatedScale(
            scale: _pressed
                ? widget.scale
                : _hovered
                ? widget.hoverScale
                : 1.0,
            duration: AppMotion.short,
            curve: AppMotion.enter,
            child: Semantics(button: true, child: widget.child),
          ),
        ),
      ),
    );
  }
}

/// 列表项的错峰淡入上移。
///
/// 首屏一次铺出 9~12 张海报时，逐项延迟 40ms 入场能显著减少
/// 「一坨突然出现」的廉价感，成本只是几个 AnimatedOpacity。
/// [index] 会被钳制，避免第 30 项等 1.2 秒才出现。
class StaggeredFadeIn extends StatelessWidget {
  const StaggeredFadeIn({
    super.key,
    required this.index,
    required this.child,
    this.maxStagger = 8,
  });

  final int index;
  final Widget child;
  final int maxStagger;

  @override
  Widget build(BuildContext context) {
    final step = index.clamp(0, maxStagger);
    return TweenAnimationBuilder<double>(
      tween: Tween(begin: 0, end: 1),
      duration: AppMotion.medium + Duration(milliseconds: 45 * step),
      curve: AppMotion.enter,
      builder: (context, value, child) {
        // 只在入场阶段做位移；value 到 1 之后两者都是 0/1，不影响后续重建。
        return Opacity(
          opacity: value.clamp(0.0, 1.0),
          child: Transform.translate(
            offset: Offset(0, (1 - value) * 14),
            child: child,
          ),
        );
      },
      child: child,
    );
  }
}
