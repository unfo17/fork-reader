import 'source_projection.dart';

/// Versioned protocol data for the two account-bearing Reading extensions.
/// Credentials and HTTP/WebView ownership stay with the host app.
class SourceDriver {
  SourceDriver(
    Object? document, {
    required bool browser,
    required this.base,
    required this.auth,
    required this.reviews,
  }) {
    if (document is! Map || document['api'] != 1) {
      throw const FormatException('书源规则版本不兼容');
    }
    for (final e in (document['returns'] as Map? ?? {}).entries) {
      returns[e.key] = SourceProjection(e.value);
    }
    queries = Map<String, dynamic>.from(document['queries'] ?? {});
    _routes = _strings(document['routes'], 512);
    _values = _strings(document['values'], 4096);
    _fields = _strings(document['fields'], 512);
    _parameters = _strings(document['parameters'] ?? const {}, 128);
    _scripts = browser ? _strings(document['scripts'], 32768) : const {};
    final required = document['required'] ?? const {};
    if (required is! Map) throw const FormatException('扩展依赖格式错误');
    for (final entry in {
      'routes': _routes,
      'fields': _fields,
      'values': _values,
      'scripts': _scripts,
    }.entries) {
      final keys = required[entry.key] ?? const [];
      if (keys is! List) throw const FormatException('扩展依赖需要列表');
      for (final key in keys) {
        if (key is! String) throw const FormatException('扩展依赖需要字段名');
        _get(entry.value, key);
      }
    }
    for (final template in _routes.values) {
      if (!RegExp(
            r'^/(?:[A-Za-z0-9_.~/-]|\{[A-Za-z]+\})*$',
          ).hasMatch(template) ||
          template.contains('//') ||
          template.split('/').any((part) => part == '.' || part == '..')) {
        throw const FormatException('书源请求路径无效');
      }
    }
  }

  final returns = <String, SourceProjection>{};
  Map<String, dynamic> project(String type, Map data) =>
      (returns[type] ?? (throw const FormatException('请更新书源扩展'))).apply(data);
  late final Map<String, dynamic> queries;
  Map<String, String> query(String key, Map<String, String> args) {
    final rules = queries[key];
    if (rules is! Map) throw const FormatException('请在书源仓库更新扩展');
    return sourceQuery(rules, args);
  }

  final Uri base, auth, reviews;
  late final Map<String, String> _routes,
      _values,
      _fields,
      _scripts,
      _parameters;

  String value(String key) => _get(_values, key);

  String method(String operation) {
    final method = value('${operation}Method');
    if (!const {'GET', 'POST', 'PUT', 'DELETE', 'PATCH'}.contains(method)) {
      throw const FormatException('书源请求方式无效');
    }
    return method;
  }

  Map<String, T> parameters<T>(String operation, Map<String, T> input) => {
    for (final entry in input.entries)
      (_parameters['$operation.${entry.key}'] ?? entry.key): entry.value,
  };

  Iterable<Object?> readAll(Object? object, String key) sync* {
    for (final path in _get(_fields, key).split('|')) {
      var value = object;
      for (final component in path.split('.')) {
        value = value is Map ? value[component] : null;
      }
      if (value != null) yield value;
    }
  }

  Object? read(Object? object, String key) => readAll(object, key).firstOrNull;

  String route(String key, [Map<String, Object> arguments = const {}]) {
    return _get(_routes, key).replaceAllMapped(RegExp(r'\{([A-Za-z]+)\}'), (
      match,
    ) {
      final value = arguments[match[1]]?.toString();
      if (value == null || value.isEmpty || value == '.' || value == '..') {
        throw const FormatException('书源请求参数无效');
      }
      return Uri.encodeComponent(value);
    });
  }

  bool matchesNumericRoute(String key, String path) {
    final template = _get(_routes, key);
    final parts = template
        .split('/')
        .map(
          (part) => RegExp(r'^\{[A-Za-z]+\}$').hasMatch(part)
              ? r'[0-9]+'
              : RegExp.escape(part),
        );
    return RegExp('^${parts.join('/')}\$').hasMatch(path);
  }

  String script(String key, Map<String, Object?> arguments) =>
      _get(_scripts, key).replaceAllMapped(RegExp(r'\{\{([A-Za-z]+)\}\}'), (m) {
        if (!arguments.containsKey(m[1])) {
          throw const FormatException('书源脚本参数不兼容');
        }
        return '${arguments[m[1]]}';
      });

  static Map<String, String> _strings(Object? value, int maxLength) {
    if (value is! Map || value.length > 96) {
      throw const FormatException('书源规则格式无效');
    }
    return Map.unmodifiable(
      value.map((key, text) {
        if (key is! String ||
            text is! String ||
            text.isEmpty ||
            text.length > maxLength) {
          throw const FormatException('书源规则字段无效');
        }
        return MapEntry(key, text);
      }),
    );
  }

  static String _get(Map<String, String> map, String key) =>
      map[key] ?? (throw FormatException('书源规则缺少 $key'));
}

/// Expand a bounded set of query parameters without evaluating source code.
Map<String, String> sourceQuery(Map rules, Map<String, String> values) {
  final result = <String, String>{};
  if (rules.length > 64) throw const FormatException('书源请求参数过多');
  for (final entry in rules.entries) {
    dynamic value = entry.value;
    for (var n = 0; n < 4 && value is Map; n++) {
      value = value[values[value['by']]] ?? value['default'];
    }
    if (value is! String || entry.key is! String)
      throw const FormatException('书源请求参数无效');
    final match = RegExp(r'^\{([A-Za-z0-9]+)(\?)?\}$').firstMatch(value);
    if (match != null) {
      value = values[match[1]];
      if (match[2] != null && (value == null || value == '')) continue;
      if (value == null) throw const FormatException('缺少书源请求参数');
    }
    result[entry.key] = value;
  }
  return result;
}
