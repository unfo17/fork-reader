import 'dart:convert';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:flutter/material.dart';
import 'package:html/dom.dart' as dom;
import 'package:html/parser.dart' as html;
import 'package:shared_preferences/shared_preferences.dart';

import 'book_search.dart';
import 'catalog.dart';
import 'reader_rich_content.dart';
import 'source_driver.dart';
import 'source_projection.dart';
import 'source_community.dart';
import 'wenku_reviews.dart';
import 'source_extension_http.dart';
import 'source_web_account.dart';

export 'source_extension_http.dart' show readingSourcesIndex;

const _indexLimit = 256 * 1024;
const _contentLimit = 2 * 1024 * 1024;
const _maxReferences = 4000;

enum ReadingSourceConnector {
  // Origin pins protect credentials already stored by older releases.
  novelia('cc.novelia.reading', 'n.novelia.cc'),
  novalPie('cc.novalpie.reading', 'novalpie.cc');

  const ReadingSourceConnector(this.id, this.host);
  final String id, host;

  static ReadingSourceConnector parse(Object? value) =>
      values.where((connector) => connector.name == value).firstOrNull ??
      (throw const FormatException('此扩展需要更新 Reading'));
}

Map<String, dynamic> _object(Object? value) {
  if (value is Map<String, dynamic>) return value;
  throw const FormatException('需要 JSON 对象');
}

List<dynamic> _items(Object? value, int limit) {
  if (value is List && value.length <= limit) return value;
  throw const FormatException('书源列表格式或数量无效');
}

String _text(Object? value, [int limit = 4096]) {
  if (value is String && value.trim().isNotEmpty && value.length <= limit) {
    return value.trim();
  }
  throw const FormatException('书源文字字段缺失或超长');
}

String _identifier(Object? value) {
  final id = _text(value, 96);
  if (!RegExp(r'^[a-z0-9]+(?:[.-][a-z0-9]+)+$').hasMatch(id)) {
    throw const FormatException('书源 ID 应使用反向域名格式');
  }
  return id;
}

int _version(Object? value) {
  if (value is int && value > 0 && value <= 2147483647) return value;
  throw const FormatException('书源版本必须是正整数');
}

class SourceExtensionEntry {
  SourceExtensionEntry(Map<String, dynamic> value, Uri index)
    : id = _identifier(value['id']),
      name = _text(value['name'], 100),
      version = _version(value['version']),
      manifest = sourceRelative(_text(value['manifest']), index),
      digest = _text(value['sha256'], 64) {
    if (!RegExp(r'^[a-f0-9]{64}$').hasMatch(digest)) {
      throw const FormatException('书源缺少有效的 SHA-256');
    }
  }

  final String id, name, digest;
  final int version;
  final Uri manifest;
}

class SourceExtensionIndex {
  SourceExtensionIndex(this.url, Map<String, dynamic> value)
    : name = _text(value['name'], 100),
      entries = [
        for (final entry in _items(value['extensions'], 256))
          SourceExtensionEntry(_object(entry), url),
      ] {
    if (value['schema'] != 1 ||
        entries.map((entry) => entry.id).toSet().length != entries.length) {
      throw const FormatException('书源仓库格式不兼容或 ID 重复');
    }
  }

  final Uri url;
  final String name;
  final List<SourceExtensionEntry> entries;
}

class SourceFilter {
  SourceFilter(Map<String, dynamic> raw)
    : name = _text(raw['name'], 48),
      parameter = _text(raw['parameter'], 64) {
    if (!RegExp(r'^[A-Za-z][A-Za-z0-9_.-]*$').hasMatch(parameter))
      throw const FormatException('筛选参数无效');
    for (final option in _object(raw['options']).entries) {
      options[_text(option.key, 128)] = _text(option.value, 64);
    }
    if (options.isEmpty || options.length > 64)
      throw const FormatException('筛选选项数量无效');
    selected = options.keys.first;
  }
  final String name, parameter;
  final options = <String, String>{};
  late String selected;
}

class InstalledSourceExtension {
  InstalledSourceExtension(
    this.index,
    this.manifest,
    Map<String, dynamic> value,
  ) : document = Map.unmodifiable(value),
      id = _identifier(value['id']),
      name = _text(value['name'], 100),
      version = _version(value['version']),
      connector = value['format'] == 'connector'
          ? ReadingSourceConnector.parse(value['connector'])
          : null,
      base = value['baseUrl'] == null
          ? manifest
          : sourceHttps(_text(value['baseUrl'])),
      format = _text(value['format'], 12),
      catalog = value['format'] == 'connector' ? '' : _text(value['catalog']) {
    if (value['schema'] != 1 ||
        !const {'json', 'html', 'connector'}.contains(format)) {
      throw const FormatException('书源描述格式不兼容');
    }
    if (value['catalogLabel'] != null) _text(value['catalogLabel'], 48);
    if (value['searchModes'] != null) {
      for (final raw in _items(value['searchModes'], 24)) {
        final mode = _object(raw);
        final id = _text(mode['id'], 48);
        if (!RegExp(r'^[a-zA-Z][a-zA-Z0-9_-]*$').hasMatch(id) ||
            searchModes.any((f) => f.name == id))
          throw const FormatException('搜索方式编号无效或重复');
        final label = _text(mode['name'], 24);
        searchModes.add(
          BookSearchField(id, label, _text(mode['hint'] ?? '搜索$label', 100)),
        );
        if (mode['path'] != null) {
          final path = _text(mode['path']);
          if (!path.contains('{query}'))
            throw const FormatException('搜索路径缺少关键词');
          sourceRelative(path.replaceAll('{query}', 'test'), base);
          searchPaths[id] = path;
        }
      }
      if (searchModes.isEmpty) throw const FormatException('请至少声明一种搜索方式');
    }
    if (value['htmlReviews'] != null) {
      if (format != 'html') throw const FormatException('网页评论需要 HTML 书源');
      for (final entry in _object(value['htmlReviews']).entries) {
        if (!const {'reviews', 'chapterReviews'}.contains(entry.key) ||
            value['community']?[entry.key] != null)
          throw const FormatException('评论配置重复或无效');
        final rule = _object(entry.value);
        if (rule.containsKey('nativeForm')) {
          final forms = _object(rule['nativeForm']);
          if (forms.isEmpty ||
              value['webAccount'] == null ||
              value['webAccount']['format'] == 'json' ||
              rule['user'] == null) {
            throw const FormatException('原生评论需要网页账户和作者选择器');
          }
          for (final action in forms.entries) {
            final reply = action.key == 'reply';
            if (reply ? rule['replyPrefix'] == null : action.key != 'publish')
              throw const FormatException('评论操作或回复编号配置无效');
            final config = _object(action.value);
            final requiredKeys = {
              'form',
              'editor',
              'submit',
              if (reply) ...{'trigger', 'target', 'attribute'},
            };
            if (!config.keys.toSet().containsAll(requiredKeys))
              throw const FormatException('评论表单配置不完整');
            for (final field in config.entries) {
              final selector = _text(field.value, 256);
              if (field.key == 'attribute' && reply) {
                if (!RegExp(r'^data-[a-zA-Z0-9_-]+$').hasMatch(selector))
                  throw const FormatException('回复目标属性无效');
              } else if (requiredKeys.contains(field.key) ||
                  field.key == 'mirror') {
                html.parse('').querySelector(selector);
              } else {
                throw const FormatException('未知评论表单字段');
              }
            }
          }
        }
        for (final key in ['composeAnchor', 'replyPrefix']) {
          if (rule[key] != null &&
              (value['webAccount'] == null ||
                  !RegExp(
                    r'^[a-zA-Z][a-zA-Z0-9_-]{0,63}$',
                  ).hasMatch(_text(rule[key], 64)))) {
            throw const FormatException('网页评论需要登录配置和有效锚点');
          }
        }
        for (final key in [
          'items',
          'content',
          'user',
          'timestamp',
          'quote',
          'ready',
        ]) {
          if (key == 'items' || key == 'content' || rule[key] != null)
            html.parse('').querySelector(_text(rule[key], 256));
        }
      }
    }
    SourceCommunity.validate(value['community']);
    SourceCommunity.validate(value['volumeCommunity']);
    if (connector case final managed?) {
      if (index.toString() != readingSourcesIndex ||
          manifest.origin != index.origin ||
          id != managed.id ||
          base != Uri.https(managed.host) ||
          catalogues.isEmpty ||
          value['search'] != null ||
          value['selectors'] != null) {
        throw const FormatException('账号书源必须来自 Reading 书源仓库');
      }
      if (version >= 4) {
        for (final key in catalogues) {
          final menu = _object(_object(value['menus'])[key]);
          _text(menu['label'], 100);
          if (menu['provider'] != null) {
            _text(menu['provider'], 64);
            for (final item in _items(menu['periods'], 32)) {
              _text(item, 48);
            }
          }
        }
        final types = _object(_object(value['driver'])['returns']);
        for (final key in [
          'book',
          'chapter',
          if (managed == ReadingSourceConnector.novelia) 'volume',
        ]) {
          _object(types[key]);
        }
      }
      if (version > 1 || value.containsKey('driver')) {
        Uri endpoint(String key, String legacyPrefix) {
          if (managed != ReadingSourceConnector.novelia) return base;
          final expected = Uri.https(
            '$legacyPrefix.${base.host.split('.').skip(1).join('.')}',
          );
          if (value[key] != null &&
              sourceHttps(_text(value[key])).origin != expected.origin)
            throw const FormatException('受保护账户服务域名不匹配');
          return expected;
        }

        driver = SourceDriver(
          value['driver'],
          base: base,
          auth: endpoint('authOrigin', 'auth'),
          reviews: endpoint('reviewOrigin', 'forum'),
          browser: managed == ReadingSourceConnector.novalPie,
        );
      }
      return;
    }
    void parseFilters(String? section, Object? rules) {
      if (rules == null) return;
      final list = filters[section] = <SourceFilter>[];
      for (final raw in _items(rules, 12)) {
        final filter = SourceFilter(_object(raw));
        if (list.any((existing) => existing.parameter == filter.parameter))
          throw const FormatException('筛选参数重复');
        list.add(filter);
      }
    }

    parseFilters(null, value['filters']);
    sourceRelative(catalog, base);
    if (format == 'html') {
      for (final field in [
        'books',
        'bookLink',
        'chapters',
        'chapterLink',
        'content',
      ]) {
        _text(selectors[field], 256);
      }
      for (final field in [
        'title',
        'author',
        'cover',
        'summary',
        'tags',
        'bookId',
        'chapterId',
      ]) {
        if (selectors[field] != null) _text(selectors[field], 256);
      }
      for (final field in [
        'preserveLineBreaks',
        'includeImages',
        'allowExternalCovers',
      ]) {
        if (value[field] != null && value[field] is! bool) {
          throw FormatException('书源的 $field 设置无效');
        }
      }
    }
    if (value['webAccount'] != null) {
      webAccount = SourceWebAccountSpec(base, _object(value['webAccount']));
    }
    if (value['requiresLogin'] != null &&
        (value['requiresLogin'] is! bool ||
            (requiresLogin && webAccount == null))) {
      throw const FormatException('要求登录的书源必须声明账户');
    }
    if (value['sections'] != null) {
      for (final raw in _items(value['sections'], 24)) {
        final section = _object(raw);
        final title = _text(section['name'], 48);
        final path = _text(section['path']);
        sourceRelative(path.replaceAll('{page}', '1'), base);
        if (sections.containsKey(title) || title == catalogLabel)
          throw const FormatException('书源栏目重名');
        if (section['requiresLogin'] != null &&
            section['requiresLogin'] is! bool)
          throw const FormatException('栏目登录设置无效');
        if (section['requiresLogin'] == true && webAccount == null)
          throw const FormatException('登录栏目需要声明账户');
        parseFilters(title, section['filters']);
        sections[title] = (
          path: path,
          requiresLogin: section['requiresLogin'] == true,
        );
      }
    }
    if (value['actions'] != null) {
      for (final action in _items(value['actions'], 8)) {
        final item = _object(action);
        final label = _text(item['name'], 32);
        final type = _text(item['type']);
        if (!const {'link', 'epub'}.contains(type) ||
            actions.containsKey(label))
          throw const FormatException('书籍操作类型或名称无效');
        final field = _text(item['field'], 256);
        if (format == 'html' && field != '@book')
          html.parse('').querySelector(field);
        if (field == '@book' && type != 'link')
          throw const FormatException('详情链接仅支持打开网页');
        actions[label] = (field: field, epub: type == 'epub');
      }
    }
    if (value['fields'] != null) {
      if (format != 'json') throw const FormatException('字段映射仅支持 JSON');
      for (final entry in _object(value['fields']).entries) {
        fields[entry.key] = _text(entry.value, 256);
      }
    }
    if (value['returns'] != null) {
      if (format != 'json') throw const FormatException('返回规则需要 JSON 书源');
      for (final entry in _object(value['returns']).entries) {
        if (!const {'book', 'detail', 'chapter'}.contains(entry.key))
          throw const FormatException('未知返回类型');
        projections[entry.key] = SourceProjection(entry.value);
      }
    }
    if (value['methods'] != null) {
      if (format != 'json') throw const FormatException('请求方法需要 JSON 书源');
      for (final entry in _object(value['methods']).entries) {
        final path = _text(entry.value);
        final key = switch (entry.key) {
          'detail' || 'chapters' => '{book}',
          'chapter' => '{chapter}',
          _ => throw const FormatException('无法识别的书源方法'),
        };
        final test = path.replaceAll(key, '1');
        if (!path.startsWith('/') ||
            !path.contains(key) ||
            test.contains(RegExp(r'[{}]'))) {
          throw FormatException('请求路径需要 $key');
        }
        sourceRelative(test, base);
      }
    }
    if (value['queries'] != null) {
      for (final params in _object(value['queries']).values) {
        sourceQuery(_object(params), {
          'page': '1',
          'page0': '0',
          'query': 'example',
          'field': 'all',
          'mode': 'search',
        });
      }
    }
    if (value['search'] case final String path) {
      if (!path.contains('{query}') && value['queries']?['search'] is! Map) {
        throw const FormatException('搜索地址需要 {query}');
      }
      sourceRelative(path.replaceAll('{query}', 'example'), base);
    } else if (value['search'] != null) {
      throw const FormatException('搜索地址格式无效');
    }
  }

  final Uri index, manifest, base;
  final String id, name, format, catalog;
  final int version;
  final ReadingSourceConnector? connector;
  final filters = <String?, List<SourceFilter>>{};
  final searchModes = <BookSearchField>[];
  final searchPaths = <String, String>{};
  String get catalogLabel => document['catalogLabel'] ?? name;
  final sections = <String, ({String path, bool requiresLogin})>{};
  final actions = <String, ({String field, bool epub})>{};
  final projections = <String, SourceProjection>{};
  final fields = <String, String>{};
  SourceDriver? driver;
  SourceWebAccountSpec? webAccount;
  bool get requiresLogin => document['requiresLogin'] == true;
  final Map<String, dynamic> document;
  Set<String> get catalogues => _items(
    document['catalogues'],
    16,
  ).map((value) => _text(value, 64)).toSet();
  Map<String, dynamic> get selectors => _object(document['selectors']);

  Map<String, Object> toJson() => {
    'index': index.toString(),
    'manifest': manifest.toString(),
    'source': document,
  };
}

typedef SourceBytes = Future<Uint8List> Function(Uri url, int byteLimit);

class SourceExtensions extends ChangeNotifier {
  SourceExtensions(this._preferences, {SourceBytes? fetch})
    : _fetch = fetch ?? fetchSourceBytes {
    for (final raw in _savedList('readingSourceIndexes')) {
      try {
        _indexes.add(sourceHttps(_text(raw)));
      } on FormatException {
        continue;
      }
    }
    for (final raw in _savedList('readingSourceExtensions')) {
      try {
        final item = _object(raw);
        final index = sourceHttps(_text(item['index']));
        final source = InstalledSourceExtension(
          index,
          sourceRelative(_text(item['manifest']), index),
          _object(item['source']),
        );
        _installed[source.id] = source;
      } on FormatException {
        continue;
      }
    }
    for (final raw in _savedList('readingSourceHints')) {
      if (raw is! List || raw.length != 3) continue;
      try {
        final index = sourceHttps(_text(raw[2]));
        if (!index.hasQuery) {
          _hints[_identifier(raw[0])] = (name: _text(raw[1], 100), index: index);
        }
      } on FormatException {
        continue;
      }
    }
    for (final raw in _savedList('readingSourceBooks')) {
      if (raw is! List ||
          raw.length != 3 ||
          raw[0] is! int ||
          !owns(raw[0] as int) ||
          raw[1] is! String ||
          raw[2] is! String) {
        continue;
      }
      _references[raw[0] as int] = (raw[1] as String, raw[2] as String);
    }
  }

  static bool owns(int id) => id >= 0x10000000 && id < 0x20000000;
  final SharedPreferences _preferences;
  final SourceBytes _fetch;
  final _indexes = <Uri>{};
  final _loadedIndexes = <Uri, SourceExtensionIndex>{};
  final _indexRequests = <Uri, Future<SourceExtensionIndex>>{};
  final _installed = <String, InstalledSourceExtension>{};
  final _references = <int, (String, String)>{};
  final _sources = <String, ExtensionNovelRepository>{};
  final _webAccounts = <String, SourceWebAccount>{};
  Future<void> _writes = Future.value();
  Future<void>? _checkingUpdates;

  List<Uri> get indexes => List.unmodifiable(_indexes);
  List<InstalledSourceExtension> get installed =>
      List.unmodifiable(_installed.values);

  SourceExtensionIndex? cachedIndex(Uri url) => _loadedIndexes[url];
  bool get checkingForUpdates => _checkingUpdates != null;
  int updatesFor(Uri url) =>
      _loadedIndexes[url]?.entries.where((entry) {
        final current = _installed[entry.id];
        return current != null &&
            current.index == url &&
            entry.version > current.version;
      }).length ??
      0;
  int get updateCount =>
      _indexes.fold(0, (count, url) => count + updatesFor(url));

  Future<void> checkForUpdates() {
    if (_checkingUpdates case final pending?) return pending;
    final urls = indexes;
    if (urls.isEmpty) return Future.value();
    final pending = _checkIndexes(urls).whenComplete(() {
      _checkingUpdates = null;
      notifyListeners();
    });
    _checkingUpdates = pending;
    notifyListeners();
    return pending;
  }

  Future<void> _checkIndexes(List<Uri> urls) async {
    const parallelism = 4;
    for (var offset = 0; offset < urls.length; offset += parallelism) {
      await Future.wait(
        urls.skip(offset).take(parallelism).map((url) async {
          if (!_indexes.contains(url)) return;
          try {
            await loadIndex(url);
          } on Exception {
            // An unavailable repository must not delay or clear other results.
          }
        }),
      );
    }
  }

  InstalledSourceExtension? installedById(String id) => _installed[id];

  SourceWebAccount? webAccountFor(String id) {
    final spec = _installed[id]?.webAccount;
    if (!SourceWebAccount.supported || spec == null) return null;
    return _webAccounts.putIfAbsent(id, () {
      final session = SourceWebAccount(
        spec,
        _preferences,
        '${_installed[id]!.index}|$id',
        legacyId: _installed[id]!.index.toString() == readingSourcesIndex
            ? id
            : null,
      );
      session.account.addListener(() {
        if (identical(_webAccounts[id], session)) notifyListeners();
      });
      return session;
    });
  }

  Future<void> restoreWebAccounts() => Future.wait([
    for (final source in installed)
      if (webAccountFor(source.id) case final account?) account.restore(),
  ]);
  InstalledSourceExtension? managed(ReadingSourceConnector connector) {
    final source = _installed[connector.id];
    return source?.connector == connector &&
            source?.driver != null &&
            source!.version >= 4 &&
            source.driver!.returns.isNotEmpty
        ? source
        : null;
  }

  /// Preview 36 persisted catalogues without the connection rules. Upgrade
  /// those installs once without changing which accounts were enabled.
  Future<void> upgradeLegacyConnectors() async {
    final legacy = installed
        .where((source) => source.connector != null && source.version < 5)
        .toList();
    final url = Uri.parse(readingSourcesIndex);
    if (legacy.isEmpty || !_indexes.contains(url)) return;
    try {
      final index = await loadIndex(url);
      for (final source in legacy) {
        final entry = index.entries
            .where(
              (item) => item.id == source.id && item.version > source.version,
            )
            .firstOrNull;
        if (entry == null) continue;
        final updated = await inspect(index, entry);
        if (identical(_installed[source.id], source)) await install(updated);
      }
    } on Exception {
      // Keep the old entry and offer a manual update when the network returns.
    }
  }

  List<dynamic> _savedList(String key) {
    try {
      return jsonDecode(_preferences.getString(key) ?? '[]') as List;
    } catch (_) {
      return const [];
    }
  }

  Future<void> _store(String key, Object value) async {
    if (!await _preferences.setString(key, jsonEncode(value))) {
      throw const FormatException('书源设置保存失败');
    }
  }

  Future<void> _write(Future<void> Function() operation) {
    return _writes = _writes.catchError((Object _) {}).then((_) => operation());
  }

  Future<SourceExtensionIndex> loadIndex(Uri url) => _indexRequests.putIfAbsent(
    url,
    () => _readIndex(url)
        .then((index) {
          if (_indexes.contains(url)) {
            _loadedIndexes[url] = index;
            notifyListeners();
          }
          return index;
        })
        .whenComplete(() {
          _indexRequests.remove(url);
        }),
  );

  Future<SourceExtensionIndex> _readIndex(Uri url) async =>
      SourceExtensionIndex(
        url,
        _object(jsonDecode(utf8.decode(await _fetch(url, _indexLimit)))),
      );

  Future<SourceExtensionIndex> addIndex(String address) async {
    final url = sourceHttps(address.trim());
    var target = url;
    if (url.host == 'github.com') {
      final parts = url.pathSegments.toList();
      if (parts.isNotEmpty && parts.last.isEmpty) parts.removeLast();
      if (parts.length < 2 ||
          parts.any((p) => !RegExp(r'^[a-zA-Z0-9_.-]+$').hasMatch(p)) ||
          !(parts.length == 2 ||
              (parts.length == 4 && parts[2] == 'tree') ||
              (parts.length >= 5 &&
                  parts[2] == 'blob' &&
                  parts.last == 'index.json'))) {
        throw const FormatException('请粘贴 GitHub 仓库主页或 index.json 地址');
      }
      target = Uri.https(
        'raw.githubusercontent.com',
        [
          parts.first,
          parts[1].replaceFirst(RegExp(r'\.git$'), ''),
          parts.length == 2 ? 'main' : parts[3],
          if (parts.length > 4) ...parts.skip(4) else 'index.json',
        ].join('/'),
      );
    }
    final index = await loadIndex(target);
    await _write(() async {
      if (_indexes.contains(index.url)) return;
      if (_indexes.length >= 32) throw const FormatException('最多添加 32 个书源仓库');
      await _store(
        'readingSourceIndexes',
        [..._indexes, index.url].map((url) => url.toString()).toList(),
      );
      _indexes.add(index.url);
      _loadedIndexes[index.url] = index;
      notifyListeners();
    });
    return index;
  }

  Future<void> removeIndex(Uri index) => _write(() async {
    final next = _indexes.where((url) => url != index);
    await _store(
      'readingSourceIndexes',
      next.map((url) => url.toString()).toList(),
    );
    _indexes.remove(index);
    _loadedIndexes.remove(index);
    notifyListeners();
  });

  Future<InstalledSourceExtension> inspect(
    SourceExtensionIndex index,
    SourceExtensionEntry entry,
  ) async {
    final bytes = await _fetch(entry.manifest, _indexLimit);
    if (sha256.convert(bytes).toString() != entry.digest) {
      throw const FormatException('书源描述文件校验失败');
    }
    final source = InstalledSourceExtension(
      index.url,
      entry.manifest,
      _object(jsonDecode(utf8.decode(bytes))),
    );
    if (source.id != entry.id || source.version != entry.version) {
      throw const FormatException('仓库与书源的 ID 或版本不一致');
    }
    return source;
  }

  Future<void> install(InstalledSourceExtension source) => _write(() async {
    if (!_indexes.contains(source.index)) {
      throw const FormatException('请先添加此书源仓库');
    }
    final current = _installed[source.id];
    if (current != null &&
        (current.index != source.index || source.version <= current.version)) {
      throw const FormatException('已安装同名书源或更高版本');
    }
    if (current == null && _installed.length >= 128) {
      throw const FormatException('最多安装 128 个书源');
    }
    if (current != null && current.base.origin != source.base.origin)
      throw const FormatException('书源域名已更改，请确认后卸载再安装');
    final next = {..._installed, source.id: source};
    await _store(
      'readingSourceExtensions',
      next.values.map((item) => item.toJson()).toList(),
    );
    _installed[source.id] = source;
    _sources.remove(source.id);
    _webAccounts.remove(source.id);
    notifyListeners();
  });

  // An uninstalled extension is never executable. Only keep its public
  // catalogue address to allow another device to offer reinstallation.
  final _hints = <String, ({String name, Uri index})>{};

  ({String name, Uri index})? installationHint(String id) {
    final source = _installed[id];
    if (source == null) return _hints[id];
    if (source.index.hasQuery) return null;
    return (name: source.name, index: source.index);
  }

  Future<void> uninstall(String id) => _write(() async {
    final hint = installationHint(id);
    _hints.remove(id);
    if (hint != null) _hints[id] = hint;
    while (_hints.length > 128) {
      _hints.remove(_hints.keys.first);
    }
    await _store('readingSourceHints', [
      for (final entry in _hints.entries)
        [entry.key, entry.value.name, entry.value.index.toString()],
    ]);
    final next = {..._installed}..remove(id);
    await _store(
      'readingSourceExtensions',
      next.values.map((item) => item.toJson()).toList(),
    );
    _installed.remove(id);
    _sources.remove(id);
    await _webAccounts.remove(id)?.forget();
    notifyListeners();
  });

  ExtensionNovelRepository source(String id) {
    if (_installed[id]?.connector != null) {
      throw const FormatException('请通过账号书源入口打开');
    }
    return _sources.putIfAbsent(id, () => ExtensionNovelRepository._(this, id));
  }

  ExtensionNovelRepository? sourceForBook(int id) {
    final reference = _references[id];
    return reference == null || !_installed.containsKey(reference.$1)
        ? null
        : source(reference.$1);
  }

  (String, String)? bookReference(int id) => _references[id];

  Future<void> restoreReference(int id, String source, String address) async {
    final uri = sourceHttps(address);
    final old = _references[id];
    if (!owns(id) || old != null && old != (source, address))
      throw const FormatException('书源图书编号冲突');
    if (old != null) return;
    final bytes = sha256.convert(utf8.encode('$source\n$uri')).bytes;
    final expected =
        0x10000000 |
        ((bytes[0] & 15) << 24) |
        (bytes[1] << 16) |
        (bytes[2] << 8) |
        bytes[3];
    if (id != expected) throw const FormatException('书源链接与编号不匹配');
    _references[id] = (source, address);
    await _saveReferences();
  }

  int _remember(String source, Uri book) {
    final ref = (source, book.toString());
    final bytes = sha256.convert(utf8.encode('$source\n$book')).bytes;
    var id =
        0x10000000 |
        ((bytes[0] & 15) << 24) |
        (bytes[1] << 16) |
        (bytes[2] << 8) |
        bytes[3];
    while (_references[id] != null && _references[id] != ref) {
      id = 0x10000000 | ((id + 1) & 0x0fffffff);
    }
    _references.remove(id);
    _references[id] = ref;
    return id;
  }

  Future<void> _saveReferences() => _write(() async {
    while (_references.length > _maxReferences) {
      _references.remove(_references.keys.first);
    }
    await _store('readingSourceBooks', [
      for (final entry in _references.entries)
        [entry.key, entry.value.$1, entry.value.$2],
    ]);
  });
}

typedef SourceBookAction = ({String label, Uri url, bool epub});

class ExtensionNovelRepository extends NovelRepository {
  ExtensionNovelRepository._(this._owner, this.id);
  final SourceExtensions _owner;
  final String id;
  final _chapters = <int, Map<int, Uri>>{};
  final _detailOwner = <int, String?>{};
  final _variables = <int, Map<String, Object>>{};
  // Reuse the page already fetched for reading. Explicit refresh goes online.
  final _reviewPages = <(Uri, String?), String>{};
  Future<String> _readDocument(Uri address, String kind) async {
    final key = (address, _owner.webAccountFor(id)?.account.value);
    final raw = await _load(address);
    if (_manifest.document['htmlReviews']?[kind] != null &&
        raw.length <= 512 * 1024) {
      _reviewPages.remove(key);
      _reviewPages[key] = raw;
      while (_reviewPages.length > 6) {
        _reviewPages.remove(_reviewPages.keys.first);
      }
    }
    return raw;
  }

  final _remoteChapters = <int, Map<int, Object>>{};
  Object? chapterKey(int book, int id) => _remoteChapters[book]?[id];
  SourceCommunity? community(int book) {
    final manifest = _manifest;
    final rules = manifest.document['htmlReviews'] as Map?;
    final schema = <String, dynamic>{
      ...?manifest.document['community'] as Map<String, dynamic>?,
      if (rules != null)
        for (final key in rules.keys) key: {...rules[key] as Map, 'html': true},
    };
    if (schema.isEmpty) return null;
    final session = _owner.webAccountFor(id);
    Future<Uri> reviewPage(int? chapter) async {
      if (!identical(_owner.installedById(id), manifest))
        throw const FormatException('请重新打开图书');
      if (chapter != null && _chapters[book]?[chapter] == null)
        await chapters(book);
      final uri = chapter == null
          ? _bookAddress(book, manifest)
          : _chapters[book]?[chapter];
      if (uri == null || !identical(_owner.installedById(id), manifest))
        throw const FormatException('请重新打开章节');
      return sourceRelative(uri.toString(), manifest.base);
    }

    return SourceCommunity(
      schema,
      _variables[book] ?? {},
      () => session?.account.value,
      (method, path, query, body) async {
        if (!identical(_owner.installedById(id), manifest))
          throw const FormatException('请重新打开图书');
        final uri = sourceRelative(
          path,
          manifest.base,
        ).replace(queryParameters: query.isEmpty ? null : query);
        final raw = method == 'GET'
            ? await _load(uri)
            : await (session ?? (throw const FormatException('请先登录书源'))).submit(
                uri,
                method,
                body,
              );
        return raw.trim().isEmpty ? null : jsonDecode(raw);
      },
      prepare: (chapter) async {
        if (!identical(_owner.installedById(id), manifest))
          throw const FormatException('请重新打开图书');
        if (_detailOwner[book] != session?.account.value ||
            !_variables.containsKey(book) ||
            chapter != null && !_remoteChapters.containsKey(book))
          await find(book);
        final data = _variables[book];
        if (data == null || !identical(_owner.installedById(id), manifest))
          throw const FormatException('请重新打开图书');
        final key = chapter == null ? null : chapterKey(book, chapter);
        if (chapter != null && key == null)
          throw const FormatException('官网目录已变化，请重新打开章节');
        return {...data, if (key != null) 'chapter': key};
      },
      onFavorite: (current) {
        _variables[book]?['current'] = current ?? '';
      },
      snapshot: session?.account.value == null
          ? null
          : FavoriteSnapshot(
              _owner._preferences,
              '${manifest.id}@${manifest.base.origin}',
              book,
              session!.account.value!,
            ),
      htmlPage: rules == null ? null : reviewPage,
      htmlPublish: rules == null
          ? null
          : (chapter, reply, content) async {
              final name = session?.account.value;
              if (session == null || name == null)
                throw const FormatException('请先登录书源');
              final uri = await reviewPage(chapter);
              final rule =
                  rules[chapter == null ? 'reviews' : 'chapterReviews'] as Map;
              try {
                await session.submitReview(
                  uri,
                  rule,
                  content,
                  reply,
                  name,
                  () => identical(_owner.installedById(id), manifest),
                );
              } finally {
                _reviewPages.remove((uri, name));
              }
            },
      htmlRead: rules == null
          ? null
          : (chapter, page) async {
              if (!identical(_owner.installedById(id), manifest))
                throw const FormatException('请重新打开图书');
              final rule =
                  rules[chapter == null ? 'reviews' : 'chapterReviews'] as Map;
              final uri = await reviewPage(chapter);
              final document = html.parse(
                _reviewPages.remove((uri, session?.account.value)) ??
                    await _load(sourceRelative(uri.toString(), manifest.base)),
              );
              if (!identical(_owner.installedById(id), manifest))
                throw const FormatException('请重新打开图书');
              if (rule['ready'] != null &&
                  document.querySelector(rule['ready']) == null)
                throw const FormatException('官网未返回评论区，请检查登录状态或更新书源');
              final items = <WenkuReview>[];
              final prefix = rule['replyPrefix'] as String?;
              final seen = <int>{};
              for (final row
                  in document.querySelectorAll(rule['items']).take(5000)) {
                String text(String key) {
                  if (rule[key] == null) return '';
                  final node = row.querySelector(rule[key]);
                  if (node == null) return '';
                  for (final br in node.querySelectorAll('br')) {
                    br.replaceWith(dom.Text('\n'));
                  }
                  return node.text.trim();
                }

                final content = text('content');
                if (content.isEmpty) continue;
                final quote = text('quote');
                final remote = prefix != null && row.id.startsWith(prefix)
                    ? int.tryParse(row.id.substring(prefix.length))
                    : null;
                final canReply =
                    remote != null && remote > 0 && seen.add(remote);
                items.add(
                  WenkuReview(
                    id: prefix == null
                        ? items.length + 1
                        : canReply
                        ? remote
                        : -(items.length + 1),
                    user: text('user'),
                    userId: 0,
                    title: '',
                    content: quote.isEmpty ? content : '「$quote」\n$content',
                    timestamp: text('timestamp'),
                    replies: 0,
                  ),
                );
              }
              return WenkuReviewPage(items, 1);
            },
    );
  }

  final _actions = <int, List<SourceBookAction>>{};
  List<SourceBookAction> actionsFor(int book) {
    final manifest = _manifest;
    final saved = _actions[book];
    if (saved != null) return saved;
    return [
      for (final entry in manifest.actions.entries)
        if (entry.value.field == '@book')
          (label: entry.key, url: _bookAddress(book, manifest), epub: false),
    ];
  }

  Future<Uint8List> download(SourceBookAction action) async {
    if (!action.epub) throw const FormatException('不是 EPUB 下载操作');
    final uri = sourceRelative(action.url.toString(), _manifest.base);
    final data = await _owner._fetch(uri, 64 * 1024 * 1024);
    if (data.length < 4 ||
        data[0] != 80 ||
        data[1] != 75 ||
        data[2] != 3 ||
        data[3] != 4)
      throw const FormatException('书源未返回 EPUB 文件');
    return data;
  }

  InstalledSourceExtension get _manifest =>
      _owner.installedById(id) ?? (throw const FormatException('请重新安装此书源'));
  Future<String> _load(Uri uri) async {
    final account = _owner.webAccountFor(id);
    if (_manifest.requiresLogin && account?.account.value == null)
      throw const FormatException('请先登录此书源');
    return account?.account.value == null
        ? utf8.decode(await _owner._fetch(uri, _contentLimit))
        : account!.load(uri, _contentLimit);
  }

  String? _optional(Object? value, [int limit = 4096]) =>
      value == null || value == '' ? null : _text(value, limit);

  Novel _book(
    Uri address,
    Map<String, dynamic> data,
    InstalledSourceExtension manifest,
  ) {
    final id = _owner._remember(this.id, address);
    final cover = _optional(data['cover']);
    return Novel(
      id: id,
      title: _text(data['title'], 256),
      author: _optional(data['author'], 256) ?? '',
      genre: data['tags'] is List
          ? (data['tags'] as List).whereType<String>().take(80).join(' / ')
          : _optional(data['tags'] ?? data['genre'], 2048) ?? '',
      summary: _optional(data['summary']) ?? '',
      isComplete: data['complete'] == true,
      coverUrl: cover == null
          ? null
          : _asset(
              cover,
              address,
              allowExternal: manifest.document['allowExternalCovers'] == true,
            ),
      colors: const [Color(0xff4d6457), Color(0xff252d30)],
    );
  }

  String? _asset(String address, Uri base, {bool allowExternal = false}) {
    try {
      return (allowExternal
              ? sourceHttps(address, relativeTo: base)
              : sourceRelative(address, base))
          .toString();
    } on FormatException {
      return null;
    }
  }

  Uri _bookAddress(int novel, InstalledSourceExtension manifest) {
    final value = _owner._references[novel];
    if (value?.$1 != id) throw const FormatException('书源缺少此书记录');
    return sourceRelative(value!.$2, manifest.base);
  }

  dom.Element? _select(dom.Element element, Object? selector) =>
      selector == null ? null : element.querySelector(_text(selector, 256));
  String? _value(dom.Element element, Object? selector) {
    final text = _select(element, selector)?.text.trim();
    return text == null || text.isEmpty ? null : text;
  }

  String? _cover(dom.Element root, Object? selector) {
    final image = _select(root, selector);
    return image?.attributes['src'] ?? image?.attributes['data-src'];
  }

  static final _htmlWhitespace = RegExp(r'[\t\r\n\f ]+');

  List<String> _htmlLines(
    dom.Element element,
    Uri address, {
    required bool keepBreaks,
    required bool images,
  }) {
    final text = StringBuffer();
    void append(dom.Node node) {
      if (node is dom.Text) {
        text.write(node.data.replaceAll(_htmlWhitespace, ' '));
      } else if (keepBreaks && node is dom.Element && node.localName == 'br') {
        text.writeln();
      } else if (images && node is dom.Element && node.localName == 'img') {
        final raw = node.attributes['data-src'] ?? node.attributes['src'];
        final image = raw == null
            ? null
            : _asset(raw, address, allowExternal: true);
        if (image != null) text.writeln('\n<!--image-->$image<!--image-->');
      } else {
        final block =
            node is dom.Element &&
            const {
              'p',
              'div',
              'section',
              'li',
              'blockquote',
              'h2',
              'h3',
            }.contains(node.localName);
        if (block) text.writeln();
        for (final child in node.nodes) {
          append(child);
        }
        if (block) text.writeln();
      }
    }

    append(element);
    return text.toString().split('\n');
  }

  Object? _read(Object? data, String path) {
    if (path == '@') return data;
    for (final key in path.split('.')) {
      if (data is! Map) return null;
      data = data[key];
    }
    return data;
  }

  Uri _method(String method, Object? id) {
    if (id is! int && id is! String) throw const FormatException('缺少远端编号');
    final value = _text('$id', 512);
    if (value == '.' || value == '..') throw const FormatException('远端编号无效');
    final path = _manifest.document['methods'][method] as String;
    return sourceRelative(
      path.replaceAll(
        method == 'chapter' ? '{chapter}' : '{book}',
        Uri.encodeComponent(value),
      ),
      _manifest.base,
    );
  }

  Map<String, dynamic> _mapRow(Object? item, String kind) {
    final data = _object(item);
    final fields = _manifest.fields;
    return {
      ...data,
      ...?_manifest.projections[kind]?.apply(data),
      for (final entry in fields.entries)
        if (entry.key.startsWith('$kind.'))
          entry.key.substring(kind.length + 1): _read(data, entry.value),
    };
  }

  Future<NovelPage> readPage(
    String query, {
    int page = 1,
    String? section,
    BookSearchField field = BookSearchField.all,
    bool discovery = false,
  }) async {
    final manifest = _manifest;
    final selected =
        manifest.searchModes.where((m) => m == field).firstOrNull ??
        manifest.searchModes.firstOrNull ??
        field;
    final search =
        manifest.searchPaths[selected.name] ??
        manifest.document['search'] as String?;
    final useSearch = search != null && query.isNotEmpty;
    final group = section == null ? null : manifest.sections[section];
    if (section != null && group == null)
      throw const FormatException('书源栏目已变更');
    if (group?.requiresLogin == true &&
        _owner.webAccountFor(id)?.account.value == null)
      throw const FormatException('请先登录此书源');
    final template = useSearch ? search : group?.path ?? manifest.catalog;
    final params = manifest
        .document['queries']?[useSearch ? 'search' : section ?? 'catalog'];
    final paged =
        (template.contains('{page}') ||
            (params is Map &&
                params.values.any((v) => v == '{page}' || v == '{page0}'))) &&
        (query.isEmpty || useSearch);
    if (page < 1 || (!paged && page > 1))
      return NovelPage(items: const [], page: page, totalPages: 1);
    final address = sourceRelative(
      template
          .replaceAll('{page}', '$page')
          .replaceAll('{field}', selected.name)
          .replaceAll('{query}', Uri.encodeComponent(query)),
      manifest.base,
    );
    final args = params;
    final request = args is Map
        ? address.replace(
            queryParameters: {
              ...address.queryParameters,
              ...sourceQuery(args, {
                'page': '$page',
                'page0': '${page - 1}',
                'query': query,
                'mode': useSearch ? 'search' : 'browse',
                'field': selected.name,
              }),
            },
          )
        : address;
    final filters = discovery ? manifest.filters[section] : null;
    final target = filters == null || filters.isEmpty
        ? request
        : request.replace(
            queryParameters: {
              ...request.queryParametersAll,
              for (final filter in filters) filter.parameter: filter.selected,
            },
          );
    final content = await _load(target);
    final rows = manifest.format == 'json'
        ? _items(
            _read(jsonDecode(content), manifest.fields['books'] ?? 'books'),
            1000,
          ).map((item) => _mapRow(item, 'book'))
        : _htmlBooks(content, manifest.selectors);
    final pattern = BookSearch(query, field: selected);
    final books = <int, Novel>{};
    for (final row in rows) {
      final bookAddress = manifest.document['methods']?['detail'] != null
          ? _method('detail', row['id']).toString()
          : _asset(_text(row['url']), address);
      if (bookAddress == null) continue;
      final book = _book(Uri.parse(bookAddress), row, manifest);
      if (useSearch ||
          query.isEmpty ||
          pattern.matches(
            title: book.title,
            author: book.author,
            tags: book.genre,
            summary: book.summary,
            id: '${book.id}',
          )) {
        books[book.id] = book;
      }
    }
    await _owner._saveReferences();
    return NovelPage(
      items: books.values.toList(growable: false),
      page: page,
      totalPages: paged ? null : 1,
    );
  }

  Iterable<Map<String, dynamic>> _htmlBooks(
    String content,
    Map<String, dynamic> selectors,
  ) sync* {
    for (final item
        in html
            .parse(content)
            .querySelectorAll(selectors['books'] as String)
            .take(1000)) {
      final link = _select(item, selectors['bookLink']);
      if (link == null ||
          link.text.trim().isEmpty ||
          link.attributes['href'] == null)
        continue;
      yield {
        'url': link.attributes['href'],
        'title': link.text.trim(),
        if (selectors['tags'] case final String tags)
          'tags': item
              .querySelectorAll(tags)
              .map((e) => e.text.trim())
              .toList(),
        'author': _value(item, selectors['author']),
        'cover': _cover(item, selectors['cover']),
        'summary': _value(item, selectors['summary']),
      };
    }
  }

  @override
  Future<NovelPage> browse({
    int page = 1,
    bool refresh = false,
    NovelSort sort = NovelSort.lastUpdate,
  }) => readPage('', page: page);
  @override
  Future<NovelPage> searchPage(
    String query, {
    int page = 1,
    bool refresh = false,
  }) => readPage(query.trim(), page: page);

  @override
  Future<List<Novel>> list() async => (await readPage('')).items;
  @override
  Future<List<Novel>> search(String query) async =>
      (await readPage(query.trim())).items;

  @override
  Future<Novel?> find(int id) async => detail(
    Novel(
      id: id,
      title: '',
      author: '',
      genre: '',
      summary: '',
      colors: const [],
    ),
  );

  @override
  Future<Novel> detail(Novel novel) async {
    final manifest = _manifest;
    final address = _bookAddress(novel.id, manifest);
    final owner = _owner.webAccountFor(id)?.account.value;
    final raw = await _readDocument(address, 'reviews');
    final Map<String, dynamic> data;
    dom.Element? detailRoot;
    final Iterable<Map<String, dynamic>> rows;
    if (manifest.format == 'json') {
      data = _mapRow(
        _read(jsonDecode(raw), manifest.fields['detail'] ?? '@'),
        'detail',
      );
      Object? toc = data['chapters'];
      if (manifest.document['methods']?['chapters'] != null) {
        final uri = _method('chapters', data['id']);
        toc = _read(
          jsonDecode(await _load(uri)),
          manifest.fields['chapters'] ?? '@',
        );
      }
      rows = _items(toc, 5000).map((item) => _mapRow(item, 'chapter'));
    } else {
      final document = html.parse(raw);
      final root = document.body!;
      detailRoot = root;
      final selectors = manifest.selectors;
      final title = _value(root, selectors['title']) ?? _value(root, 'h1');
      data = {
        'title':
            title ??
            (novel.title.isNotEmpty
                ? novel.title
                : document.querySelector('title')?.text),
        if (selectors['tags'] case final String tags)
          'tags': root
              .querySelectorAll(tags)
              .map((e) => e.text.trim())
              .toList(),
        'genre': novel.genre,
        'id': _value(root, selectors['bookId']),
        'author': _value(root, selectors['author']) ?? novel.author,
        'summary': _value(root, selectors['summary']) ?? novel.summary,
        'cover': _cover(root, selectors['cover']) ?? novel.coverUrl,
      };
      rows = document
          .querySelectorAll(selectors['chapters'] as String)
          .take(5000)
          .map((item) {
            final link = item.localName == 'a'
                ? item
                : _select(item, selectors['chapterLink']);
            return {
              'title': link?.text,
              'url': link?.attributes['href'],
              'id': _value(item, selectors['chapterId']),
            };
          })
          .where(
            (row) =>
                row['url'] != null &&
                (row['title'] as String).trim().isNotEmpty,
          );
    }
    final actions = <SourceBookAction>[];
    for (final entry in manifest.actions.entries) {
      final field = entry.value.field;
      final url = field == '@book'
          ? address.toString()
          : detailRoot != null
          ? detailRoot.querySelector(field)?.attributes['href']
          : _read(data, field);
      if (url is! String || url.trim().isEmpty) continue;
      final target = _asset(url, address);
      if (target != null)
        actions.add((
          label: entry.key,
          url: Uri.parse(target),
          epub: entry.value.epub,
        ));
    }
    final current = SourceCommunity.field(
      data,
      manifest.document['community']?['favorite']?['current'],
    );
    if (owner != _owner.webAccountFor(id)?.account.value)
      throw const FormatException('账号已切换，请重新打开图书');
    _detailOwner[novel.id] = owner;
    _variables[novel.id] = {
      'book': data['id'] ?? address.pathSegments.last,
      'current': current ?? '',
    };
    final remote = _remoteChapters[novel.id] = <int, Object>{};
    _actions[novel.id] = actions;
    final chapters = <NovelChapter>[];
    final links = <int, Uri>{};
    final seen = <Uri>{};
    for (final row in rows) {
      final rawUrl = manifest.document['methods']?['chapter'] != null
          ? _method('chapter', row['id']).toString()
          : _asset(_text(row['url']), address);
      if (rawUrl == null) continue;
      final url = Uri.parse(rawUrl);
      if (!seen.add(url)) continue;
      final digest = sha256.convert(utf8.encode(rawUrl)).bytes;
      var key =
          1 +
          ((digest[0] & 31) << 24 |
              digest[1] << 16 |
              digest[2] << 8 |
              digest[3]);
      while (links.containsKey(key)) {
        key++;
      }
      remote[key] = row['id'] ?? url.pathSegments.last;
      links[key] = url;
      chapters.add(NovelChapter(_text(row['title'], 256), '', id: key));
    }
    _chapters[novel.id] = links;
    final metadata = _book(address, data, manifest);
    return Novel(
      id: metadata.id,
      title: metadata.title,
      author: metadata.author,
      genre: metadata.genre,
      summary: metadata.summary,
      chapters: chapters,
      chapterCount: chapters.length,
      coverUrl: metadata.coverUrl,
      isComplete: metadata.isComplete,
      colors: metadata.colors,
    );
  }

  @override
  Future<List<NovelChapter>> chapters(int id) async =>
      (await find(id))!.chapters;

  @override
  Future<String> chapterContent(int novelId, NovelChapter chapter) async {
    final manifest = _manifest;
    var address = _chapters[novelId]?[chapter.id];
    if (address == null) {
      await chapters(novelId);
      address = _chapters[novelId]?[chapter.id];
    }
    if (address == null) throw const FormatException('书源未找到此章节');
    final raw = await _readDocument(
      sourceRelative(address.toString(), manifest.base),
      'chapterReviews',
    );
    final List<String> paragraphs;
    if (manifest.format == 'json') {
      paragraphs = [
        for (final paragraph in _items(
          _read(jsonDecode(raw), manifest.fields['paragraphs'] ?? 'paragraphs'),
          10000,
        ))
          _text(paragraph, 65536),
      ];
    } else {
      final document = html.parse(raw);
      final content = document.querySelector(
        manifest.selectors['content'] as String,
      );
      if (content == null) throw const FormatException('正文选择器未匹配');
      for (final item in content.querySelectorAll(
        'script, style, iframe, noscript, nav',
      )) {
        item.remove();
      }
      final keepBreaks = manifest.document['preserveLineBreaks'] == true;
      final images = manifest.document['includeImages'] == true;
      final blocks = content.querySelectorAll('p, h2, h3, blockquote');
      final lines = keepBreaks || images
          ? _htmlLines(content, address, keepBreaks: keepBreaks, images: images)
          : (blocks.isEmpty ? [content] : blocks).map(
              (element) => element.text,
            );
      paragraphs = lines
          .map((text) => text.trim())
          .where((text) => text.isNotEmpty)
          .toList();
    }
    if (paragraphs.isEmpty) throw const FormatException('书源未返回正文');
    return ReaderRichBody.withHeadings(
      paragraphs,
      headings: {chapter.title: 'und'},
      revision: 'source-extension-v1',
    ).encode();
  }
}
