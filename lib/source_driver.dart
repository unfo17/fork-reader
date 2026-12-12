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
    queries = Map<String, dynamic>.from(document['queries'] ?? {});
    _routes = _strings(document['routes'], 512);
    _values = _strings(document['values'], 4096);
    _fields = _strings(document['fields'], 512);
    _parameters = _strings(document['parameters'] ?? const {}, 128);
    _scripts = browser ? _strings(document['scripts'], 32768) : const {};
    for (final key in browser ? _browserRoutes : _httpRoutes) {
      _get(_routes, key);
    }
    for (final key in browser ? _browserValues : _httpValues) {
      _get(_values, key);
    }
    for (final key in browser ? _browserFields : _httpFields) {
      _get(_fields, key);
    }
    if (browser) {
      for (final key in _browserScripts) {
        _get(_scripts, key);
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

  static const _httpRoutes = [
    'login',
    'refresh',
    'logout',
    'web',
    'wenku',
    'rank',
    'folders',
    'webFavorites',
    'wenkuFavorites',
    'webFavorite',
    'wenkuFavorite',
    'webBook',
    'wenkuBook',
    'webDetail',
    'wenkuDetail',
    'chapter',
    'webEpub',
    'wenkuEpub',
    'review',
    'replies',
  ];
  static const _browserRoutes = [
    'home',
    'login',
    'profile',
    'refresh',
    'logout',
    'search',
    'favorites',
    'favoriteStatus',
    'book',
    'chapter',
    'detail',
    'toc',
    'comments',
    'replies',
  ];
  static const _httpValues = [
    'app',
    'authorizationPrefix',
    'loginMethod',
    'refreshMethod',
    'logoutMethod',
    'appField',
    'usernameField',
    'passwordField',
    'tokenFormat',
    'catalogueAgeDays',
    'catalogueRoles',
    'providers',
    'translators',
    'downloadMode',
    'downloadTranslations',
    'downloadFilename',
    'downloadType',
    'downloadKind',
    'priorityMode',
    'parallelMode',
    'privateLevel',
    'publicLevel',
    'levelField',
    'translationList',
    'favoredField',
    'translatedParagraphs',
    'languagechinese',
    'languagechineseJapanese',
    'languagejapaneseChinese',
    'languagejapanese',
  ];
  static const _browserValues = ['apiPrefix', 'tokenKey'];
  static const _httpFields = [
    'account',
    'expires',
    'created',
    'role',
    'items',
    'pages',
    'providerId',
    'webId',
    'wenkuId',
    'toc',
    'chapterId',
    'originalTitle',
    'translatedTitle',
    'wenkuTitle',
    'paragraphs',
    'authors',
    'authorName',
    'cover',
    'updated',
    'keywords',
    'warnings',
    'wenkuSummary',
    'originalSummary',
    'translatedSummary',
    'type',
    'total',
    'volumes',
    'volumeId',
    'token',
    'webFolders',
    'wenkuFolders',
  ];
  static const _browserFields = [
    'result',
    'user',
    'accountId',
    'accountName',
    'results',
    'total',
    'pages',
    'limit',
    'chapters',
    'chapterId',
    'translatedTitle',
    'chapterTitle',
    'chapterNumber',
    'downloadAllowed',
    'platform',
    'favorite',
    'wrappedBook',
    'bookId',
    'favoriteId',
    'fallbackId',
    'title',
    'tags',
    'summary',
    'cover',
    'author',
    'chapterCount',
    'updated',
    'status',
    'spans',
  ];
  static const _browserScripts = [
    'request',
    'chapter',
    'prepareExport',
    'quote',
    'submit',
    'fileInfo',
  ];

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
