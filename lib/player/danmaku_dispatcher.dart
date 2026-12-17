import '../models/danmaku.dart';

/// 弹幕调度器：把「按时间排序的弹幕列表」翻译成「此刻该上屏的弹幕」。
///
/// 设计要点：
/// * 单向游标（[_cursor]）使正常播放时为 O(1) 摊销，不做全表扫描；
/// * [seekTo] 用二分查找重置游标，跳转后不会把前面几百条弹幕一次性喷到屏幕上；
/// * 与 UI/渲染完全解耦，纯计算，可直接单元测试。
class DanmakuDispatcher {
  DanmakuDispatcher({List<Danmaku> items = const []})
    : _items = List<Danmaku>.unmodifiable(items);

  /// 提前量：视频时钟到达弹幕时间点前 [lookaheadMs] 就上屏，
  /// 掩盖 mpv 位置回调的抖动，避免弹幕「迟到」。
  static const int lookaheadMs = 120;

  /// 跳转回溯：跳转后会补发 [seekBacktrackMs] 内的弹幕，
  /// 使跳转点附近的弹幕不会因为游标跨过而整体丢失。
  static const int seekBacktrackMs = 400;

  List<Danmaku> _items;
  int _cursor = 0;
  int _lastPositionMs = 0;

  List<Danmaku> get items => _items;

  int get count => _items.length;

  int get cursor => _cursor;

  /// 替换弹幕数据并重置游标。
  void replace(List<Danmaku> items) {
    _items = List<Danmaku>.unmodifiable(items);
    reset();
  }

  void reset() {
    _cursor = 0;
    _lastPositionMs = 0;
  }

  /// 跳转到 [positionMs]：游标定位到「第一个值得上屏」的弹幕。
  void seekTo(int positionMs) {
    _lastPositionMs = positionMs;
    final target = positionMs - seekBacktrackMs;
    if (_items.isEmpty || target <= 0) {
      _cursor = 0;
      return;
    }
    _cursor = _lowerBound(target);
  }

  /// 推进到 [positionMs]，返回本次应从游标处上屏的弹幕。
  ///
  /// 正常播放时通常返回 0~2 条；只有异常大的时间跳变（未走 [seekTo]）
  /// 才会一次返回较多，此时用 [maxEmitPerTick] 限流，防止单帧卡顿。
  List<Danmaku> advance(int positionMs) {
    if (_items.isEmpty) return const [];

    // 时间倒退（seek 未告知或播放器回退）：重新定位，不喷弹幕。
    if (positionMs < _lastPositionMs - 1000) {
      seekTo(positionMs);
      return const [];
    }
    _lastPositionMs = positionMs;

    final deadline = positionMs + lookaheadMs;
    if (_cursor >= _items.length || _items[_cursor].timeMs > deadline) {
      return const [];
    }

    final start = _cursor;
    var end = start;
    const int maxEmitPerTick = 60;
    while (end < _items.length &&
        _items[end].timeMs <= deadline &&
        end - start < maxEmitPerTick) {
      end++;
    }
    _cursor = end;
    return _items.sublist(start, end);
  }

  int _lowerBound(int timeMs) {
    var low = 0;
    var high = _items.length;
    while (low < high) {
      final mid = (low + high) >> 1;
      if (_items[mid].timeMs < timeMs) {
        low = mid + 1;
      } else {
        high = mid;
      }
    }
    return low;
  }
}
