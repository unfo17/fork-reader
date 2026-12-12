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
import 'source_extension_http.dart';
import 'source_web_account.dart';

export 'source_extension_http.dart' show readingSourcesIndex;

const _indexLimit = 256 * 1024;
const _contentLimit = 2 * 1024 * 1024;
const _maxReferences = 4000;

enum ReadingSourceConnector {
  novelia('cc.novelia.reading', 'n.novelia.cc', {
    'web',
    'wenku',
    'syosetuRank',
    'kakuyomuRank',
    'webFavorites',
    'wenkuFavorites',
  }, 'web'),
  novalPie('cc.novalpie.reading', 'novalpie.cc', {
    'novalPie',
    'novalPieFavorites',
  }, 'novalPie');

  const ReadingSourceConnector(
    this.id,
    this.host,
    this.catalogues,
    this.defaultCatalogue,
  );
  final String id, host, defaultCatalogue;
  final Set<String> catalogues;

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
    if (connector case final managed?) {
      if (index.toString() != readingSourcesIndex ||
          manifest.origin != index.origin ||
          id != managed.id ||
          base != Uri.https(managed.host) ||
          !catalogues.contains(managed.defaultCatalogue) ||
          !managed.catalogues.containsAll(catalogues) ||
          value['search'] != null ||
          value['selectors'] != null) {
        throw const FormatException('账号书源必须来自 Reading 书源仓库');
      }
      if (version > 1 || value.containsKey('driver')) {
        driver = SourceDriver(
          value['driver'],
          browser: managed == ReadingSourceConnector.novalPie,
        );
      }
      return;
    }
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
      for (final field in ['title', 'author', 'cover', 'summary']) {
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
      if (value['webAccount'] != null) {
        if (index.toString() != readingSourcesIndex) {
          throw const FormatException('网页登录扩展请从 Reading 书源仓库安装');
        }
        webAccount = SourceWebAccountSpec(base, _object(value['webAccount']));
      }
    }
    if (value['search'] case final String path) {
      if (format != 'html' || !path.contains('{query}')) {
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
  SourceDriver? driver;
  SourceWebAccountSpec? webAccount;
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
    return _webAccounts.putIfAbsent(
      id,
      () => SourceWebAccount(spec, _preferences, id),
    );
  }

  Future<void> restoreWebAccounts() => Future.wait([
    for (final source in installed)
      if (webAccountFor(source.id) case final account?) account.restore(),
  ]);
  InstalledSourceExtension? managed(ReadingSourceConnector connector) {
    final source = _installed[connector.id];
    return source?.connector == connector && source?.driver != null
        ? source
        : null;
  }

  /// Preview 36 persisted catalogues without the connection rules. Upgrade
  /// those installs once without changing which accounts were enabled.
  Future<void> upgradeLegacyConnectors() async {
    final legacy = installed
        .where((source) => source.connector != null && source.driver == null)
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
    final official =
        const {
          '/unfo17/reading-sources',
          '/unfo17/reading-sources/',
          '/unfo17/reading-sources/blob/main/index.json',
        }.contains(url.path) &&
        url.host == 'github.com' &&
        !url.hasQuery;
    final index = await loadIndex(
      official ? Uri.parse(readingSourcesIndex) : url,
    );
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

  Future<void> uninstall(String id) => _write(() async {
    final next = {..._installed}..remove(id);
    await _store(
      'readingSourceExtensions',
      next.values.map((item) => item.toJson()).toList(),
    );
    _installed.remove(id);
    _sources.remove(id);
    _webAccounts.remove(id);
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

class ExtensionNovelRepository extends NovelRepository {
  ExtensionNovelRepository._(this._owner, this.id);
  final SourceExtensions _owner;
  final String id;
  final _chapters = <int, Map<int, Uri>>{};

  InstalledSourceExtension get _manifest =>
      _owner.installedById(id) ?? (throw const FormatException('请重新安装此书源'));
  Future<String> _load(Uri uri) async {
    final account = _owner.webAccountFor(id);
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
      genre: _optional(data['genre'], 256) ?? manifest.name,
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

  Future<List<Novel>> _catalog(String query) async {
    final manifest = _manifest;
    final search = manifest.document['search'] as String?;
    final useSearch = search != null && query.isNotEmpty;
    final address = sourceRelative(
      useSearch
          ? search.replaceAll('{query}', Uri.encodeComponent(query))
          : manifest.catalog,
      manifest.base,
    );
    final content = await _load(address);
    final rows = manifest.format == 'json'
        ? _items(_object(jsonDecode(content))['books'], 1000).map(_object)
        : _htmlBooks(content, manifest.selectors);
    final pattern = BookSearch(query);
    final books = <int, Novel>{};
    for (final row in rows) {
      final bookAddress = _asset(_text(row['url']), address);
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
    return books.values.toList(growable: false);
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
        'author': _value(item, selectors['author']),
        'cover': _cover(item, selectors['cover']),
        'summary': _value(item, selectors['summary']),
      };
    }
  }

  @override
  Future<List<Novel>> list() => _catalog('');
  @override
  Future<List<Novel>> search(String query) => _catalog(query.trim());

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
    final raw = await _load(address);
    final Map<String, dynamic> data;
    final Iterable<Map<String, dynamic>> rows;
    if (manifest.format == 'json') {
      data = _object(jsonDecode(raw));
      rows = _items(data['chapters'], 5000).map(_object);
    } else {
      final document = html.parse(raw);
      final root = document.body!;
      final selectors = manifest.selectors;
      final title = _value(root, selectors['title']) ?? _value(root, 'h1');
      data = {
        'title':
            title ??
            (novel.title.isNotEmpty
                ? novel.title
                : document.querySelector('title')?.text),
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
            return {'title': link?.text, 'url': link?.attributes['href']};
          })
          .where(
            (row) =>
                row['url'] != null &&
                (row['title'] as String).trim().isNotEmpty,
          );
    }
    final chapters = <NovelChapter>[];
    final links = <int, Uri>{};
    final seen = <Uri>{};
    for (final row in rows) {
      final rawUrl = _asset(_text(row['url']), address);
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
    final raw = await _load(sourceRelative(address.toString(), manifest.base));
    final List<String> paragraphs;
    if (manifest.format == 'json') {
      paragraphs = [
        for (final paragraph in _items(
          _object(jsonDecode(raw))['paragraphs'],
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
