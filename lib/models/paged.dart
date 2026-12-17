import 'json_value.dart';

/// 服务端分页响应（后端 `PageVO`）的统一封装。
///
/// 各接口字段基本一致：`content / totalElements / totalPages / currentPage
/// / hasNext`。注意 `totalElements` 有时是字符串（`"643"`），
/// 所以一律走 [asInt] 容错解析。
class Paged<T> {
  const Paged({
    this.items = const [],
    this.total = 0,
    this.page = 1,
    this.pageSize = 20,
    this.totalPages = 1,
    this.hasMore = false,
  });

  final List<T> items;
  final int total;
  final int page;
  final int pageSize;
  final int totalPages;
  final bool hasMore;

  static Paged<T> empty<T>() => Paged<T>();

  bool get isEmpty => items.isEmpty;

  /// 解析 `{content:[...], totalElements:"643", ...}`。
  ///
  /// [parse] 返回 null 的条目会被丢弃（缺关键字段的脏数据不该让整页崩）。
  ///
  /// 注意用法是 `Paged.fromJson<T>(...)` **而不是** `Paged<T>.fromJson(...)`：
  /// Dart 的静态成员不能引用类的类型参数，写了 `Paged<T>.fromJson` 编译器
  /// 会报「没有名为 fromJson 的构造函数」。
  static Paged<T> fromJson<T>(
    Object? raw,
    T? Function(Map<String, dynamic> json) parse, {
    int fallbackPageSize = 20,
  }) {
    final map = asMap(raw);
    if (map == null) return Paged<T>();

    final items = <T>[];
    // 后端分页字段叫 content；个别接口（榜单）叫 list。
    for (final entry in asMapList(map['content'] ?? map['list'])) {
      final parsed = parse(entry);
      if (parsed != null) items.add(parsed);
    }

    final page = asInt(map['currentPage'] ?? map['page']) ?? 1;
    final rawTotalPages = asInt(map['totalPages']);

    // `hasNext` 这个字段**不能信**：后端 PageVO 里它恒为 false
    // （实测 `/api/follows?page=1&pageSize=24` 返回
    //  `totalElements=393, totalPages=17, hasNext=false`，
    //  第 2 页确实有 24 条数据）。之前直接取 `hasNext`，于是：
    // * 追番「全部」393 部只显示第一页 24 部；
    // * 播放历史 50 条只显示 20 条；
    // * 「加载更多」永远不出现。
    //
    // 唯一可靠的推导是 `currentPage < totalPages`。只有 totalPages
    // 缺失/非正时，才回退到 `hasNext`（老接口没有 totalPages 的情况）。
    final hasMore = rawTotalPages != null && rawTotalPages > 0
        ? page < rawTotalPages
        : asBool(map['hasNext']);
    final totalPages = rawTotalPages != null && rawTotalPages > 0
        ? rawTotalPages
        : (hasMore ? page + 1 : page);

    return Paged<T>(
      items: items,
      total: asInt(map['totalElements'] ?? map['total']) ?? items.length,
      page: page,
      pageSize: asInt(map['pageSize']) ?? fallbackPageSize,
      totalPages: totalPages,
      hasMore: hasMore,
    );
  }

  /// 追加下一页，保持页信息一致。
  Paged<T> append(Paged<T> next) {
    return Paged<T>(
      items: [...items, ...next.items],
      total: next.total > 0 ? next.total : total,
      page: next.page,
      pageSize: next.pageSize,
      totalPages: next.totalPages,
      hasMore: next.hasMore,
    );
  }
}
