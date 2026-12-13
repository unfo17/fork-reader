import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

import 'book_search.dart';
import 'catalog.dart';
import 'novalpie_session.dart';
import 'reader_rich_content.dart';
import 'source_driver.dart';
import 'tag_catalogue.dart';
import 'source_community.dart';

class NovalPieRepository {
  NovalPieRepository(
    this.client, {
    required this.configuration,
    this.preferences,
  });
  final SharedPreferences? preferences;

  final SourceDriver? Function() configuration;
  SourceDriver get _driver =>
      configuration() ?? (throw const FormatException('请先安装或更新 NovalPie 书源'));
  String _route(String key, [Map<String, Object> arguments = const {}]) =>
      _driver.route(key, arguments);
  Object? _field(Object? object, String key) => _driver.read(object, key);
  final NovalPieClient client;
  static const _baseId = 0x20000000;
  static const _endId = 0x40000000;

  static const chapterRevision = 'novalpie-reader-v3';
  final _details = <int, Novel>{};
  final _chapterTranslations = <int, Map<int, String>>{};
  final _canExport = <int, bool>{};
  final _favoriteTypes = <int, String>{};

  void clearCatalogueCache() {
    _details.clear();
    _chapterTranslations.clear();
    _canExport.clear();
    _favoriteTypes.clear();
  }

  static bool isBookId(int id) => id > _baseId && id < _endId;
  bool owns(int id) => isBookId(id);
  int _siteId(int id) => id - _baseId;
  Uri sitePage(int id) =>
      _driver.base.resolve(_route('book', {'book': _siteId(id)}));
  Uri siteChapter(int id, int chapter) => _driver.base.resolve(
    _route('chapter', {'book': _siteId(id), 'chapter': chapter}),
  );
  bool canExport(int id) => configuration() != null && _canExport[id] == true;

  static final _oldIllustrationPlaceholder = RegExp(
    r'(^|\n\n)(?:图片加载中|正在加载图片)[ .…．]*(?=\n\n<!--image-->)',
  );

  /// Older bodies may contain the site's loader as a paragraph. Leave its
  /// slot empty so existing bookmarks keep their source paragraph indices.
  static String cleanCachedChapter(String text) =>
      text.replaceAllMapped(_oldIllustrationPlaceholder, (match) => match[1]!);

  Future<NovelPage> browse(
    int page, {
    String query = '',
    BookSearchField field = BookSearchField.all,
    NovelSort sort = NovelSort.lastUpdate,
    bool favorites = false,
    Set<String> blockedTags = const {},
  }) async {
    if (field == BookSearchField.id && query.isNotEmpty) {
      final id = int.tryParse(query);
      if (page != 1 || id == null || id <= 0 || id >= _endId - _baseId) {
        return NovelPage(items: const [], page: page, totalPages: 0);
      }
      final book = await detail(_baseId + id);
      return NovelPage(items: [book], page: 1, totalPages: 1);
    }

    final tagOnly =
        field == BookSearchField.tags ||
        (field == BookSearchField.all &&
            RegExp(r'^[#＃]').hasMatch(query.trimLeft()));
    final tags = tagOnly ? tagSearchTerms(query).join(',') : '';
    final route = favorites ? 'favorites' : 'search';
    final params = _driver.query(route, {
      'page': '$page',
      'page0': '${page - 1}',
      'query': tagOnly && !favorites ? '' : query,
      'field': field.name,
      'sort': sort.name,
      'tags': tags,
      'mode': query.isEmpty ? 'browse' : 'search',
    });
    final pageSize = int.tryParse(params['limit'] ?? '') ?? 20;
    final result = await client.get(_route(route), params);
    final data = _unwrap(result);
    final list = data is List
        ? data
        : data is Map
        ? _field(data, 'results')
        : null;
    if (list is! List) throw const FormatException('NovalPie 书目格式有误');
    final books = <Novel>[];
    for (final row in list.whereType<Map>()) {
      final book = _book(row);
      if (book != null &&
          book.tags.every((tag) => !blockedTags.contains(tag))) {
        books.add(book);
      }
    }
    final total = _integer(_field(data, 'total'));
    final pages = _integer(_field(data, 'pages'));
    final limit = _integer(_field(data, 'limit'));
    return NovelPage(
      items: books,
      page: page,
      totalItems: total,
      totalPages:
          pages ??
          (total == null
              ? (list.length < (limit ?? pageSize) ? page : null)
              : (total / (limit != null && limit > 0 ? limit : pageSize))
                    .ceil()),
    );
  }

  Future<Novel> detail(int id) async {
    final numeric = _siteId(id);
    final metadata = _unwrap(
      await client.get(_route('detail', {'book': numeric})),
    );
    final entries = _unwrap(await client.get(_route('toc', {'book': numeric})));
    final rows = _field(entries, 'chapters');
    if (metadata is! Map || rows is! List) {
      throw const FormatException('NovalPie 图书或目录未返回');
    }
    final book = _book(metadata, expected: numeric);
    if (book == null) throw const FormatException('NovalPie 图书不存在');
    final chapters = <NovelChapter>[];
    final translations = <int, String>{};
    final seen = <int>{};
    for (final entry in rows.whereType<Map>()) {
      final item = _driver.project('chapter', entry);
      final chapterId = _integer(item['id']);
      if (chapterId == null || chapterId <= 0 || !seen.add(chapterId)) continue;
      final translated = _text(item['translation']);
      if (translated.isNotEmpty) translations[chapterId] = translated;
      final title = translated.isEmpty ? _text(item['title']) : translated;
      chapters.add(
        NovelChapter(
          title.isEmpty
              ? '第 ${item['number'] ?? chapters.length + 1} 章'
              : title,
          '',
          id: chapterId,
        ),
      );
    }
    _chapterTranslations[id] = translations;
    _canExport[id] = _field(metadata, 'downloadAllowed') == true;
    final platform = _text(_field(metadata, 'platform'));
    _favoriteTypes[id] = platform.isEmpty ? 'novel' : platform;
    return _details[id] = book.withChapters(chapters);
  }

  Future<List<NovelChapter>> chapters(int id) async =>
      (_details[id] ?? await detail(id)).chapters;

  Future<String> chapterContent(int id, NovelChapter chapter) async {
    final (:heading, :paragraphs) = await client.chapter(
      _siteId(id),
      chapter.id,
    );
    if (paragraphs.isEmpty) throw const FormatException('NovalPie 暂未提供本章正文');
    final body = cleanCachedChapter(paragraphs.join('\n\n')).split('\n\n');
    final translated = _chapterTranslations[id]?[chapter.id];
    final title = translated ?? heading;
    return ReaderRichBody.withHeadings(
      body,
      headings: {if (title != null) title: translated == null ? '' : 'zh'},
      alternateHeading: heading,
      revision: chapterRevision,
    ).encode();
  }

  SourceCommunity? community(int id, Map? schema) {
    final session = client;
    if (session is! NovalPieSession || schema == null) return null;
    return SourceCommunity(
      schema,
      {'book': _siteId(id), 'platform': _favoriteTypes[id] ?? 'novel'},
      () => session.account.value,
      (method, path, query, body) async {
        final result = await session.perform(method, path, query, body);
        if (method != 'GET') return result;
        return _unwrap(result);
      },
      snapshot: preferences == null || session.account.value == null
          ? null
          : FavoriteSnapshot(
              preferences!,
              'novalpie',
              id,
              session.account.value!,
            ),
    );
  }

  Novel? _book(Map entry, {int? expected}) {
    final nested = _field(entry, 'wrappedBook');
    final row = nested is Map ? nested : entry;
    final siteId = _integer(
      _field(row, 'bookId') ??
          _field(entry, 'favoriteId') ??
          _field(row, 'fallbackId'),
    );
    final result = _driver.project('book', row);
    final title = _text(result['title']);
    if (siteId == null ||
        siteId <= 0 ||
        siteId >= _endId - _baseId ||
        (expected != null && siteId != expected) ||
        title.isEmpty) {
      return null;
    }
    return Novel(
      id: _baseId + siteId,
      title: title,
      author: _text(result['author']),
      genre: _text(result['tags']),
      summary: _text(result['summary']),
      colors: const [Color(0xFF5644AC), Color(0xFF34267A)],
      coverUrl: _cover(result['cover']),
      chapterCount: _integer(result['chapterCount']) ?? 0,
      lastUpdate: _text(result['updated']),
      isComplete: result['complete'] == true,
    );
  }

  String? _cover(Object? value) {
    final link = Uri.tryParse(_text(value));
    if (link == null || link.toString().isEmpty) return null;
    final uri = _driver.base.resolveUri(link);
    return uri.scheme == 'https' && uri.host.isNotEmpty && uri.userInfo.isEmpty
        ? uri.toString()
        : null;
  }

  dynamic _unwrap(dynamic value) => _field(value, 'result') ?? value;
  static int? _integer(dynamic value) =>
      value is int ? value : int.tryParse('$value');
  static String _text(dynamic value) => value is String ? value.trim() : '';
}
