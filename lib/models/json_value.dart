/// JSON 取值工具。
///
/// 服务端（AniLinkService）的字段类型并不统一：同一个 `totalElements`
/// 在 `/api/animes` 里是字符串 `"643"`，在别的接口里可能是数字。
/// 直接用 `as int` 会在运行时炸掉，所以所有解析都走这几个容错函数。
library;

int? asInt(Object? value) {
  if (value == null) return null;
  if (value is int) return value;
  if (value is num) return value.toInt();
  return int.tryParse(value.toString().trim());
}

double? asDouble(Object? value) {
  if (value == null) return null;
  if (value is num) return value.toDouble();
  return double.tryParse(value.toString().trim());
}

String? asString(Object? value) {
  final text = value?.toString().trim();
  if (text == null || text.isEmpty || text == 'null') return null;
  return text;
}

bool asBool(Object? value, {bool fallback = false}) {
  if (value == null) return fallback;
  if (value is bool) return value;
  if (value is num) return value != 0;
  final text = value.toString().trim().toLowerCase();
  if (text == 'true' || text == '1' || text == 'yes') return true;
  if (text == 'false' || text == '0' || text == 'no') return false;
  return fallback;
}

Map<String, dynamic>? asMap(Object? value) {
  if (value is! Map) return null;
  return value.map((key, item) => MapEntry(key.toString(), item));
}

/// 把「Map 列表」安全转成强类型列表。
List<Map<String, dynamic>> asMapList(Object? value) {
  if (value is! List) return const [];
  final result = <Map<String, dynamic>>[];
  for (final entry in value) {
    final map = asMap(entry);
    if (map != null) result.add(map);
  }
  return result;
}

/// 把 ISO-8601 时间串转成本地时间；解析失败返回 null。
DateTime? asDateTime(Object? value) {
  final text = asString(value);
  if (text == null) return null;
  return DateTime.tryParse(text)?.toLocal();
}
