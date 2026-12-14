import 'package:html/parser.dart' as html;

/// Data-only transformations. Each operation reads the original row, never
/// another computed field. No network, script execution or recursive expansion.
class SourceProjection {
  SourceProjection(Object? rules) {
    if (rules is! Map || rules.length > 48)
      throw const FormatException('返回字段无效');
    for (final entry in rules.entries) {
      final rule = entry.value;
      if (entry.key is! String ||
          rule is! Map ||
          !const {
            'first',
            'join',
            'matches',
            'seconds',
            'html',
          }.contains(rule['op'] ?? 'first') ||
          rule['paths'] is! List ||
          (rule['paths'] as List).isEmpty ||
          (rule['paths'] as List).length > 16 ||
          !(rule['paths'] as List).every(
            (p) => p is String && p.isNotEmpty && p.length <= 256,
          ) ||
          [
            'separator',
            'item',
            'contains',
          ].any((k) => rule[k] != null && rule[k] is! String) ||
          rule['oneOf'] != null && rule['oneOf'] is! List) {
        throw const FormatException('书源返回规则无效');
      }
      _rules[entry.key as String] = rule;
    }
  }
  final _rules = <String, Map>{};
  static Object? _read(Object? row, String path) {
    for (final key in path.split('.')) {
      if (row is! Map) return null;
      row = row[key];
    }
    return row;
  }

  Map<String, dynamic> apply(Map row) => {
    for (final entry in _rules.entries) entry.key: _evaluate(entry.value, row),
  };
  Object? _evaluate(Map rule, Map row) {
    final values = (rule['paths'] as List)
        .cast<String>()
        .map((p) => _read(row, p))
        .where((v) => v != null && (v is! String || v.trim().isNotEmpty));
    final first = values.firstOrNull;
    switch (rule['op']) {
      case 'join':
        return values
            .expand<Object?>((v) => v is List ? v : [v])
            .map(
              (v) =>
                  v is Map && rule['item'] != null ? _read(v, rule['item']) : v,
            )
            .whereType<String>()
            .map((v) => v.trim())
            .where((v) => v.isNotEmpty)
            .join(rule['separator'] ?? ' / ');
      case 'matches':
        return values.any(
          (v) =>
              rule['oneOf']?.contains(v) == true ||
              rule['contains'] != null &&
                  v is String &&
                  v.contains(rule['contains']),
        );
      case 'seconds':
        return first is int && first.abs() <= 8640000000000
            ? DateTime.fromMillisecondsSinceEpoch(
                first * 1000,
              ).toIso8601String()
            : null;
      case 'html':
        return first is String ? html.parseFragment(first).text?.trim() : null;
      default:
        return first;
    }
  }
}
