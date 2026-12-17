import 'dart:async';

import 'package:flutter/material.dart';

import '../data/player_settings.dart';

/// 播放器手势判定结果。
///
/// 参考 参考播放器 的触摸约定（`GestureFamily.TOUCH`）与 参考播放器 的可配置手势：
/// * 单击 → 显示/隐藏控制栏
/// * 双击 → 按**所在区域**执行配置的动作（默认暂停/继续）
/// * 长按 → 临时加速（可关）
/// * 横向拖动 → 调进度（可关）
/// * 左/右侧纵向拖动 → 亮度 / 音量（各自可关）
///
/// 与上一版的差别：双击不再写死成「任意位置暂停」，而是按
/// [PlayerSettings.doubleTapAt] 取该区域的配置——参考播放器 允许三区各配，
/// 用户可以把右侧双击设成快进，同时保留中间双击暂停。
enum PlayerGesture { none, singleTap, doubleTap, longPressStart, longPressEnd }

/// 手势附加信息：双击发生在哪个横向位置（0..1），供区域判定使用。
class PlayerGestureEvent {
  const PlayerGestureEvent(this.gesture, {this.xFraction = 0.5});

  final PlayerGesture gesture;

  /// 相对屏幕宽度的横向位置。
  final double xFraction;
}

/// 播放器手势层。
///
/// 实现要点：
/// * 长按要求「按住即生效、松手即恢复」，用 [onLongPressStart] /
///   [onLongPressEnd] 而不是 `onLongPress`（后者只在触发瞬间回调一次）；
/// * 单击延迟一个双击窗口再派发，否则双击会先闪一次控制栏；
/// * 长按触发的瞬间要取消待派的单击，避免「长按完又弹控制栏」；
/// * 横向拖动用 [onHorizontalDragUpdate] 累积位移再换算成秒，
///   不在每次 update 都 seek（那会把播放器打成请求风暴）。
class PlayerGestureLayer extends StatefulWidget {
  const PlayerGestureLayer({
    super.key,
    required this.child,
    required this.onGesture,
    this.onSeekPreview,
    this.onSeekCommit,
    this.onVerticalStart,
    this.onVerticalUpdate,
    this.onVerticalEnd,
    this.onSpeedAdjust,
    this.position = Duration.zero,
    this.duration = Duration.zero,
    this.settings = const PlayerSettings(),
    this.enabled = true,
  });

  final Widget child;
  final ValueChanged<PlayerGestureEvent> onGesture;

  /// 横向拖动中回调（用于显示「快进到 12:34」预览）。
  final ValueChanged<Duration>? onSeekPreview;

  /// 松手时回调最终目标位置（真正执行 seek）。
  final ValueChanged<Duration>? onSeekCommit;

  /// 纵向拖动开始。[bool] 表示是否在**左半屏**（左=亮度，右=音量）。
  final ValueChanged<bool>? onVerticalStart;

  /// 纵向拖动中的**归一化增量**（正值增大，约 -1..1，整屏 = 1.0）。
  final void Function(bool isLeft, double deltaFraction)? onVerticalUpdate;

  /// 纵向拖动结束（上层据此收 HUD / 持久化）。
  final VoidCallback? onVerticalEnd;

  /// 长按后上下滑动调整倍速（[PlayerSettings.longPressSwipeToAdjustSpeed]）。
  ///
  /// 参数是**归一化位移**：正值（向上滑）应当加速，整屏高度 ≈ 1.0。
  ///
  /// 为什么用 `onLongPressMoveUpdate` 而不是再挂一个 `onVerticalDrag*`：
  /// 长按识别器一旦赢下手势竞技场，同一个指针的后续移动只会喂给它，
  /// 纵向拖动的识别器根本收不到回调。`offsetFromOrigin` 是**累计**位移，
  /// 上层因此可以直接算出「相对起点的倍率」，不会像逐帧累加那样漂移。
  final ValueChanged<double>? onSpeedAdjust;

  /// 当前播放位置与总时长：把拖动位移换算成时间需要它们。
  final Duration position;
  final Duration duration;

  /// 手势可配置项。
  final PlayerSettings settings;

  final bool enabled;

  @override
  State<PlayerGestureLayer> createState() => _PlayerGestureLayerState();
}

class _PlayerGestureLayerState extends State<PlayerGestureLayer> {
  static const Duration _doubleTapWindow = Duration(milliseconds: 280);

  /// 横向拖动多长像素换算成整屏时长。
  ///
  /// 用「整屏宽度 ≈ 视频总时长」的手感：拖过屏幕一半就是跳一半，
  /// 与进度条的心理模型一致，比「每秒多少像素」更好预判。
  static const double _seekSensitivity = 1.0;

  Offset? _lastTapPosition;
  DateTime? _lastTapTime;
  Timer? _pendingSingleTap;

  bool _longPressActive = false;

  /// 横向拖动的累积位移（像素）与起始位置，非 null 表示正在拖动。
  double? _dragDx;
  Duration? _dragStart;
  Duration _dragDuration = Duration.zero;

  /// 纵向拖动：是否在左半屏（左=亮度 / 右=音量）。
  bool? _verticalIsLeft;

  /// 纵向拖动的「整屏 = 满量程」映射：拖满一屏高度 = 从 0 到 1。
  ///
  /// 与横向的「整屏 = 全片时长」保持同一套心理模型。乘 1.6 让手感更跟手：
  /// 只拖三分之一屏就能调完一档，不必把手指从屏幕这头拉到那头。
  static const double _verticalSensitivity = 1.6;

  @override
  void dispose() {
    // 挂着的单击定时器必须取消，否则页面销毁后还会回调一次。
    _pendingSingleTap?.cancel();
    _pendingSingleTap = null;
    super.dispose();
  }

  void _handleTapUp(TapUpDetails details) {
    if (!widget.enabled || _longPressActive) return;

    final now = DateTime.now();
    final position = details.localPosition;
    final box = context.findRenderObject();
    final width = box is RenderBox && box.hasSize ? box.size.width : 1.0;
    final xFraction = width <= 0 ? 0.5 : (position.dx / width).clamp(0.0, 1.0);

    final lastTime = _lastTapTime;
    final lastPosition = _lastTapPosition;
    final isDoubleTap =
        lastTime != null &&
        now.difference(lastTime) < _doubleTapWindow &&
        lastPosition != null &&
        (position - lastPosition).distance < 100;

    if (isDoubleTap) {
      // 双击成立：撤销待派的单击，避免控制栏闪一下。
      _pendingSingleTap?.cancel();
      _pendingSingleTap = null;
      _lastTapTime = null;
      _lastTapPosition = null;
      widget.onGesture(
        PlayerGestureEvent(PlayerGesture.doubleTap, xFraction: xFraction),
      );
      return;
    }

    _lastTapTime = now;
    _lastTapPosition = position;

    _pendingSingleTap?.cancel();
    _pendingSingleTap = Timer(_doubleTapWindow, () {
      _pendingSingleTap = null;
      _lastTapTime = null;
      _lastTapPosition = null;
      if (!mounted || _longPressActive) return;
      widget.onGesture(const PlayerGestureEvent(PlayerGesture.singleTap));
    });
  }

  void _handleLongPressStart(LongPressStartDetails details) {
    // 用户关掉了长按加速：不进入长按态，让后续的单击判定正常工作。
    if (!widget.enabled || !widget.settings.longPressFastForward) return;
    _pendingSingleTap?.cancel();
    _pendingSingleTap = null;
    _lastTapTime = null;
    _lastTapPosition = null;
    _longPressActive = true;
    widget.onGesture(const PlayerGestureEvent(PlayerGesture.longPressStart));
  }

  void _handleLongPressEnd(LongPressEndDetails details) {
    if (!_longPressActive) return;
    _longPressActive = false;
    widget.onGesture(const PlayerGestureEvent(PlayerGesture.longPressEnd));
  }

  /// 长按中上下滑动：把**累计**位移换算成归一化倍率增量。
  void _handleLongPressMove(LongPressMoveUpdateDetails details) {
    if (!_longPressActive) return;
    final box = context.findRenderObject();
    final height = box is RenderBox && box.hasSize ? box.size.height : 0.0;
    if (height <= 0) return;
    // 屏幕坐标向下为正，而「上滑 = 加速」，所以取反。
    widget.onSpeedAdjust?.call(-details.offsetFromOrigin.dy / height);
  }

  void _handleHorizontalDragStart(DragStartDetails details) {
    if (!widget.enabled || !widget.settings.horizontalSwipeSeek) return;
    if (_longPressActive) return;
    _dragDx = 0;
    // 起点在开始拖动的那一刻锁定：拖动过程中播放位置仍在前进，
    // 若每帧都用最新位置当基准，手指会「追不上」预览值。
    _dragStart = widget.position;
    _dragDuration = widget.duration;
  }

  void _handleHorizontalDragUpdate(DragUpdateDetails details) {
    final dx = _dragDx;
    if (dx == null) return;
    _dragDx = dx + details.delta.dx;

    final target = _targetFromDrag(_dragDx!, _dragStart, _dragDuration);
    if (target != null) widget.onSeekPreview?.call(target);
  }

  void _handleHorizontalDragEnd(DragEndDetails details) {
    final dx = _dragDx;
    final start = _dragStart;
    final duration = _dragDuration;
    _dragDx = null;
    _dragStart = null;

    if (dx == null || start == null) return;
    // 一次轻触拖动（含手势识别容差）不该触发跳转。
    if (dx.abs() < 12) return;

    final target = _targetFromDrag(dx, start, duration);
    if (target != null) widget.onSeekCommit?.call(target);
  }

  /// 把横向累积位移换算成目标播放位置。
  ///
  /// 用「整屏宽度 = 全片时长」的映射，与进度条的心理模型一致：
  /// 拖过一半屏就是跳到片中，比「每秒多少像素」更好预判。
  Duration? _targetFromDrag(double dx, Duration? start, Duration total) {
    if (start == null || total <= Duration.zero) return null;

    final box = context.findRenderObject();
    final width = box is RenderBox && box.hasSize ? box.size.width : 0.0;
    if (width <= 0) return null;

    final seconds = (dx / width) * total.inSeconds * _seekSensitivity;
    var target = start + Duration(seconds: seconds.round());
    if (target < Duration.zero) target = Duration.zero;
    if (target > total) target = total;
    return target;
  }

  /// 纵向拖动是否该接管：左侧看亮度开关，右侧看音量开关。
  bool _verticalAllowed(DragStartDetails details) {
    if (!widget.enabled || _longPressActive) return false;
    final box = context.findRenderObject();
    final width = box is RenderBox && box.hasSize ? box.size.width : 1.0;
    final isLeft = details.localPosition.dx < width / 2;
    return isLeft
        ? widget.settings.leftSwipeBrightness
        : widget.settings.rightSwipeVolume;
  }

  void _handleVerticalDragStart(DragStartDetails details) {
    final box = context.findRenderObject();
    final width = box is RenderBox && box.hasSize ? box.size.width : 1.0;
    final isLeft = details.localPosition.dx < width / 2;
    _verticalIsLeft = isLeft;
    widget.onVerticalStart?.call(isLeft);
  }

  void _handleVerticalDragUpdate(DragUpdateDetails details) {
    final isLeft = _verticalIsLeft;
    if (isLeft == null) return;

    final box = context.findRenderObject();
    final height = box is RenderBox && box.hasSize ? box.size.height : 0.0;
    // 上滑（dy 为负）应该增大：所以取反。
    final deltaFraction = height <= 0
        ? 0.0
        : (-details.delta.dy / height) * _verticalSensitivity;
    widget.onVerticalUpdate?.call(isLeft, deltaFraction);
  }

  void _handleVerticalDragEnd(DragEndDetails details) {
    if (_verticalIsLeft == null) return;
    _verticalIsLeft = null;
    widget.onVerticalEnd?.call();
  }

  @override
  Widget build(BuildContext context) {
    final seekEnabled = widget.enabled && widget.settings.horizontalSwipeSeek;
    final verticalEnabled =
        widget.enabled &&
        (widget.settings.leftSwipeBrightness ||
            widget.settings.rightSwipeVolume);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: _handleTapUp,
      onLongPressStart: _handleLongPressStart,
      onLongPressEnd: _handleLongPressEnd,
      onLongPressMoveUpdate: widget.settings.longPressSwipeToAdjustSpeed
          ? _handleLongPressMove
          : null,
      // 长按被系统手势（如返回手势）打断时，也要恢复倍速。
      onLongPressCancel: () {
        if (!_longPressActive) return;
        _longPressActive = false;
        widget.onGesture(const PlayerGestureEvent(PlayerGesture.longPressEnd));
      },
      onHorizontalDragStart: seekEnabled ? _handleHorizontalDragStart : null,
      onHorizontalDragUpdate: seekEnabled ? _handleHorizontalDragUpdate : null,
      onHorizontalDragEnd: seekEnabled ? _handleHorizontalDragEnd : null,
      // 纵向：左半屏调亮度、右半屏调音量（各自有开关）。
      //
      // 之前这一路**根本没接**——文档写了「左/右侧纵向拖动 → 亮度/音量」，
      // 但 GestureDetector 上只有 onHorizontalDrag*，所以开关打开也没有
      // 任何反应（用户实测「开启的前提下也无法调整」）。
      // 这里补上 start/update/end 三件套，并由 [_verticalAllowed] 按
      // 起点所在半屏与对应开关决定是否接管。
      onVerticalDragStart: verticalEnabled
          ? (details) {
              if (_verticalAllowed(details)) _handleVerticalDragStart(details);
            }
          : null,
      onVerticalDragUpdate: verticalEnabled ? _handleVerticalDragUpdate : null,
      onVerticalDragEnd: verticalEnabled ? _handleVerticalDragEnd : null,
      onVerticalDragCancel: verticalEnabled
          ? () {
              if (_verticalIsLeft == null) return;
              _verticalIsLeft = null;
              widget.onVerticalEnd?.call();
            }
          : null,
      child: widget.child,
    );
  }
}

/// 播放器轻提示（手势反馈）。
///
/// 关键修复：提示出现后必须**自动消失**。
/// 旧实现只做了淡入，`AnimationController` 停在 1.0 就再也不回去了，
/// 于是「前进 10 秒」会永久挂在屏幕上。
/// 现在改为 `forward()` 后监听状态并 `reverse()`，且用序号保证
/// 连续触发时以最后一次为准（不会出现旧的定时器提前把新提示关掉）。
class PlayerHud extends StatefulWidget {
  const PlayerHud({super.key, required this.child});

  final Widget child;

  @override
  State<PlayerHud> createState() => PlayerHudState();
}

class PlayerHudState extends State<PlayerHud>
    with SingleTickerProviderStateMixin {
  late final AnimationController _controller = AnimationController(
    vsync: this,
    duration: const Duration(milliseconds: 160),
    reverseDuration: const Duration(milliseconds: 260),
  );

  String _text = '';
  IconData _icon = Icons.play_arrow_rounded;
  int _ticket = 0;
  Timer? _hideTimer;

  /// 当前是否处于「点亮」状态。供测试断言用，也方便调试时观察。
  @visibleForTesting
  bool get isShowing => _controller.value > 0.5;

  /// 显示一条提示，[duration] 后自动淡出。
  void show(
    String text, {
    IconData icon = Icons.play_arrow_rounded,
    Duration duration = const Duration(milliseconds: 900),
  }) {
    if (!mounted) return;
    final ticket = ++_ticket;

    setState(() {
      _text = text;
      _icon = icon;
    });

    unawaited(_controller.forward(from: 0));

    // 用可取消的 Timer 而不是裸 Future.delayed：
    // 后者在 widget 销毁后仍会触发，既浪费一次回调，
    // 也让「页面已退出但定时器还活着」成为潜在泄漏点。
    _hideTimer?.cancel();
    _hideTimer = Timer(duration, () {
      // 期间又弹了新提示：让新提示自己管自己的生命周期。
      if (!mounted || ticket != _ticket) return;
      unawaited(_controller.reverse());
    });
  }

  /// 长按加速这类「按住持续显示」的提示。
  void showPersistent(
    String text, {
    IconData icon = Icons.fast_forward_rounded,
  }) {
    if (!mounted) return;
    ++_ticket;
    _hideTimer?.cancel();
    _hideTimer = null;
    setState(() {
      _text = text;
      _icon = icon;
    });
    unawaited(_controller.forward());
  }

  void hide() {
    if (!mounted) return;
    ++_ticket;
    _hideTimer?.cancel();
    _hideTimer = null;
    unawaited(_controller.reverse());
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _hideTimer = null;
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    return Stack(
      children: [
        widget.child,
        Positioned.fill(
          child: IgnorePointer(
            child: Center(
              child: FadeTransition(
                opacity: _controller,
                child: ScaleTransition(
                  scale: _controller.drive(
                    Tween<double>(
                      begin: 0.94,
                      end: 1.0,
                    ).chain(CurveTween(curve: Curves.easeOutCubic)),
                  ),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 20,
                      vertical: 12,
                    ),
                    decoration: BoxDecoration(
                      color: Colors.black.withValues(alpha: 0.66),
                      borderRadius: BorderRadius.circular(16),
                    ),
                    child: Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(_icon, color: Colors.white, size: 20),
                        const SizedBox(width: 9),
                        Text(
                          _text,
                          style: const TextStyle(
                            color: Colors.white,
                            fontSize: 15,
                            fontWeight: FontWeight.w600,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

/// 生成柔和的占位渐变，避免封面缺失时界面出现刺眼空洞。
BoxDecoration placeholderDecoration(int seed) {
  const palettes = [
    [Color(0xFF2B3A67), Color(0xFF496A81)],
    [Color(0xFF3A2B5C), Color(0xFF6B4A82)],
    [Color(0xFF1F3B4D), Color(0xFF3D6B7A)],
    [Color(0xFF4A2C2A), Color(0xFF7A4E42)],
  ];
  final colors = palettes[seed.abs() % palettes.length];
  return BoxDecoration(
    gradient: LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: colors,
    ),
  );
}
