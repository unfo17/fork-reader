import 'package:flutter/foundation.dart' show compute, listEquals;
import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html;

import 'book_search.dart';
import 'catalog.dart';
import 'novalpie_session.dart';
import 'reader_coordinate_map.dart';
import 'reader_rich_content.dart';

class NovalPieRepository {
  NovalPieRepository(this.client);

  final NovalPieClient client;
  static const _baseId = 0x20000000;
  static const _endId = 0x40000000;
  static const _pageSize = 20;
  static const _chapterRevision = 'novalpie-reader-v2';
  final _details = <int, Novel>{};
  final _canExport = <int, bool>{};
  final _favoriteTypes = <int, String>{};

  static bool isBookId(int id) => id > _baseId && id < _endId;
  bool owns(int id) => isBookId(id);
  int _siteId(int id) => id - _baseId;
  Uri sitePage(int id) => NovalPieSession.page('/book/${_siteId(id)}');
  Uri siteChapter(int id, int chapter) =>
      NovalPieSession.page('/book/${_siteId(id)}/$chapter');
  bool canExport(int id) => _canExport[id] == true;

  static final _oldIllustrationPlaceholder = RegExp(
    r'(^|\n\n)(?:图片加载中|正在加载图片)[ .…．]*(?=\n\n<!--image-->)',
  );

  /// Older bodies may contain the site's loader as a paragraph. Leave its
  /// slot empty so existing bookmarks keep their source paragraph indices.
  static String cleanCachedChapter(String text) =>
      text.replaceAllMapped(_oldIllustrationPlaceholder, (match) => match[1]!);

  static bool legacyChapter(String text) =>
      !text.contains(ReaderRichBody.prefix) ||
      ReaderRichBody.decode(text).revision != _chapterRevision;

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
    final result = await client.get(favorites ? '/favorites' : '/search', {
      'page': '$page',
      'limit': '$_pageSize',
      if (favorites) ...{
        'type': 'novel',
        'sort_field': 'created_at',
        'sort_order': 'desc',
        if (query.isNotEmpty) 'search': query,
      } else ...{
        if (query.isNotEmpty) 'q': query,
        'scope': switch (field) {
          BookSearchField.title => 'title',
          BookSearchField.author => 'author',
          BookSearchField.tags => 'tags',
          _ => 'all',
        },
        'match_type': 'fuzzy_strict',
        'sort_by': switch (sort) {
          NovelSort.postDate => 'created_at',
          NovelSort.goodNum => 'favorite_count',
          NovelSort.allVisit => 'site_read_count',
          _ => query.isEmpty ? 'updated_at' : 'relevance',
        },
        'sort_order': 'desc',
      },
    });
    final data = _unwrap(result);
    final list = data is List
        ? data
        : data is Map
        ? data['results'] ?? data['favorites'] ?? data['items'] ?? data['list']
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
    final total = data is Map
        ? _integer(data['total'] ?? data['total_count'] ?? data['totalCount'])
        : null;
    return NovelPage(
      items: books,
      page: page,
      totalItems: total,
      totalPages: total == null
          ? (list.length < _pageSize ? page : null)
          : (total / _pageSize).ceil(),
    );
  }

  Future<Novel> detail(int id) async {
    final numeric = _siteId(id);
    final metadata = _unwrap(await client.get('/novels/$numeric/detail'));
    final entries = _unwrap(await client.get('/v2/novels/$numeric/chapters'));
    if (metadata is! Map || entries is! Map || entries['chapters'] is! List) {
      throw const FormatException('NovalPie 图书或目录未返回');
    }
    final book = _book(metadata, expected: numeric);
    if (book == null) throw const FormatException('NovalPie 图书不存在');
    final chapters = <NovelChapter>[];
    final seen = <int>{};
    for (final entry in (entries['chapters'] as List).whereType<Map>()) {
      final chapterId = _integer(entry['id'] ?? entry['chapter_id']);
      if (chapterId == null || chapterId <= 0 || !seen.add(chapterId)) continue;
      final title = _firstText([entry['title'], entry['chapter_title']]);
      chapters.add(
        NovelChapter(
          title.isEmpty
              ? '第 ${entry['chapter_number'] ?? chapters.length + 1} 章'
              : title,
          '',
          id: chapterId,
        ),
      );
    }
    _canExport[id] = metadata['allowDownload'] == true;
    final platform = _text(metadata['platform']);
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
    if (heading != null && body.first != heading) body.insert(0, heading);
    return ReaderRichBody(
      body,
      revision: _chapterRevision,
      formats: {
        if (heading != null)
          0: ReaderRichParagraph(
            alignment: 'center',
            emphasis: [ReaderEmphasis(0, heading.length, 1)],
          ),
      },
    ).encode();
  }

  /// Keep paragraph offsets from the previously cached body when an update
  /// restores its heading or drops a stale image placeholder.
  static Future<String> preserveCachedPositions(
    String previous,
    String fresh,
  ) => compute(_withCachedPositions, (previous, fresh));

  static String _withCachedPositions((String, String) source) {
    final before = ReaderRichBody.decode(source.$1);
    final after = ReaderRichBody.decode(source.$2);
    final headingPrefix = '${after.paragraphs.first}\n\n';
    final ReaderCoordinateMap? coordinates;
    if (before.revision == after.revision) {
      coordinates = listEquals(before.paragraphs, after.paragraphs)
          ? before.coordinateMap
          : null;
    } else if (source.$2.startsWith('$headingPrefix${source.$1}\n\n')) {
      coordinates = ReaderCoordinateMap(
        [for (final paragraph in before.paragraphs) paragraph.length],
        [
          [1, headingPrefix.length],
          [0, source.$1.length],
        ],
        sourceRevision: before.revision,
      );
    } else {
      coordinates = ReaderCoordinateMap.between(
        before.paragraphs,
        after.paragraphs,
        sourceRevision: before.revision,
      );
    }
    if (coordinates == null) return source.$2;
    return ReaderRichBody(
      after.paragraphs,
      formats: after.formats,
      revision: after.revision,
      coordinateMap: coordinates,
    ).encode();
  }

  Future<bool> favoriteStatus(int id) async {
    final data = _unwrap(
      await client.get('/favorites/status', {
        'object_id': '${_siteId(id)}',
        'type': _favoriteTypes[id] ?? 'novel',
      }),
    );
    if (data is bool) return data;
    if (data is! Map) return false;
    return data['is_favorite'] == true ||
        data['isFavorite'] == true ||
        data['favorited'] == true ||
        data['is_favorited'] == true ||
        data['isFavorited'] == true;
  }

  Future<void> setFavorite(int id, bool selected) =>
      client.favorite(_siteId(id), _favoriteTypes[id] ?? 'novel', selected);

  Novel? _book(Map entry, {int? expected}) {
    final nested = entry['novel'] ?? entry['object'] ?? entry['favorite_novel'];
    final row = nested is Map ? nested : entry;
    final siteId = _integer(
      row['novel_id'] ?? row['novelId'] ?? entry['object_id'] ?? row['id'],
    );
    final title = _firstText([
      row['title'],
      row['novel_title'],
      row['raw_title'],
    ]);
    if (siteId == null ||
        siteId <= 0 ||
        siteId >= _endId - _baseId ||
        (expected != null && siteId != expected) ||
        title.isEmpty) {
      return null;
    }
    final tags = row['tags'];
    final description = _text(row['description'] ?? row['summary']);
    final cover = _cover(row);
    return Novel(
      id: _baseId + siteId,
      title: title,
      author: _text(row['authorName'] ?? row['author_name'] ?? row['author']),
      genre: tags is List
          ? tags.map(_text).where((tag) => tag.isNotEmpty).join(' / ')
          : _text(tags),
      summary: description.isEmpty
          ? ''
          : html.parseFragment(description).text?.trim() ?? '',
      colors: const [Color(0xFF5644AC), Color(0xFF34267A)],
      coverUrl: cover,
      chapterCount: _integer(row['chapterNum'] ?? row['chapter_count']) ?? 0,
      lastUpdate: _text(row['updatedAt'] ?? row['updated_at']),
      isComplete:
          row['status'] == 'completed' || _text(row['spans']).contains('完结'),
    );
  }

  static String? _cover(Map row) {
    final origin = Uri.parse(NovalPieSession.origin);
    for (final value in [
      row['photoTrueUrl'],
      row['photo_true_url'],
      row['photoUrl'],
      row['photo_url'],
      row['cover_url'],
      row['cover'],
    ]) {
      final link = Uri.tryParse(_text(value));
      if (link == null || link.toString().isEmpty) continue;
      final cover = origin.resolveUri(link);
      if (cover.scheme == 'https' && cover.host.isNotEmpty) {
        return cover.toString();
      }
    }
    return null;
  }

  static dynamic _unwrap(dynamic value) =>
      value is Map && value['data'] != null ? value['data'] : value;
  static int? _integer(dynamic value) =>
      value is int ? value : int.tryParse('$value');
  static String _text(dynamic value) => value is String ? value.trim() : '';
  static String _firstText(List<dynamic> values) =>
      values.map(_text).firstWhere((text) => text.isNotEmpty, orElse: () => '');
}
