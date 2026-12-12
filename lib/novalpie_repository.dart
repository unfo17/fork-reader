import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html;

import 'book_search.dart';
import 'catalog.dart';
import 'novalpie_session.dart';
import 'reader_rich_content.dart';
import 'source_driver.dart';
import 'tag_catalogue.dart';
import 'source_community.dart';

class NovalPieRepository {
  NovalPieRepository(this.client, {required this.configuration});

  final SourceDriver? Function() configuration;
  SourceDriver get _driver =>
      configuration() ?? (throw const FormatException('请先安装或更新 NovalPie 书源'));
  String _route(String key, [Map<String, Object> arguments = const {}]) =>
      _driver.route(key, arguments);
  Object? _field(Object? object, String key) => _driver.read(object, key);
  String _textField(Object? object, String key) =>
      _firstText(_driver.readAll(object, key).toList());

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
      final chapterId = _integer(_field(entry, 'chapterId'));
      if (chapterId == null || chapterId <= 0 || !seen.add(chapterId)) continue;
      final translated = _textField(entry, 'translatedTitle');
      if (translated.isNotEmpty) translations[chapterId] = translated;
      final title = translated.isEmpty
          ? _textField(entry, 'chapterTitle')
          : translated;
      chapters.add(
        NovelChapter(
          title.isEmpty
              ? '第 ${_field(entry, 'chapterNumber') ?? chapters.length + 1} 章'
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
    final title = _textField(row, 'title');
    if (siteId == null ||
        siteId <= 0 ||
        siteId >= _endId - _baseId ||
        (expected != null && siteId != expected) ||
        title.isEmpty) {
      return null;
    }
    final tags = _field(row, 'tags');
    final description = _text(_field(row, 'summary'));
    final cover = _cover(row);
    return Novel(
      id: _baseId + siteId,
      title: title,
      author: _text(_field(row, 'author')),
      genre: tags is List
          ? tags.map(_text).where((tag) => tag.isNotEmpty).join(' / ')
          : _text(tags),
      summary: description.isEmpty
          ? ''
          : html.parseFragment(description).text?.trim() ?? '',
      colors: const [Color(0xFF5644AC), Color(0xFF34267A)],
      coverUrl: cover,
      chapterCount: _integer(_field(row, 'chapterCount')) ?? 0,
      lastUpdate: _text(_field(row, 'updated')),
      isComplete:
          _field(row, 'status') == 'completed' ||
          _text(_field(row, 'spans')).contains('完结'),
    );
  }

  String? _cover(Map row) {
    final origin = _driver.base;
    for (final value in _driver.readAll(row, 'cover')) {
      final link = Uri.tryParse(_text(value));
      if (link == null || link.toString().isEmpty) continue;
      final cover = origin.resolveUri(link);
      if (cover.scheme == 'https' && cover.host.isNotEmpty) {
        return cover.toString();
      }
    }
    return null;
  }

  dynamic _unwrap(dynamic value) => _field(value, 'result') ?? value;
  static int? _integer(dynamic value) =>
      value is int ? value : int.tryParse('$value');
  static String _text(dynamic value) => value is String ? value.trim() : '';
  static String _firstText(List<dynamic> values) =>
      values.map(_text).firstWhere((text) => text.isNotEmpty, orElse: () => '');
}
