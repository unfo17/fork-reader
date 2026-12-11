import 'package:flutter/material.dart';
import 'package:html/parser.dart' as html;

import 'book_search.dart';
import 'catalog.dart';
import 'novalpie_session.dart';
import 'reader_rich_content.dart';
import 'tag_catalogue.dart';
import 'wenku_reviews.dart';

class NovalPieRepository {
  NovalPieRepository(this.client);

  final NovalPieClient client;
  static const _baseId = 0x20000000;
  static const _endId = 0x40000000;
  static const _searchPageSize = 60;
  static const _favoritesPageSize = 20;
  static const chapterRevision = 'novalpie-reader-v3';
  final _details = <int, Novel>{};
  final _chapterTranslations = <int, Map<int, String>>{};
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
    final pageSize = favorites ? _favoritesPageSize : _searchPageSize;
    final tagOnly =
        field == BookSearchField.tags ||
        (field == BookSearchField.all &&
            RegExp(r'^[#＃]').hasMatch(query.trimLeft()));
    final tags = tagOnly ? tagSearchTerms(query).join(',') : '';
    final result = await client.get(favorites ? '/favorites' : '/search', {
      'page': '$page',
      'limit': '$pageSize',
      if (favorites) ...{
        'type': 'novel',
        'sort_field': 'created_at',
        'sort_order': 'desc',
        if (query.isNotEmpty) 'search': query,
      } else ...{
        if (tags.isNotEmpty) 'tags': tags,
        if (!tagOnly && query.isNotEmpty) 'q': query,
        'scope': switch (field) {
          BookSearchField.title => 'title',
          BookSearchField.author => 'author',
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
    final pagination = data is Map && data['pagination'] is Map
        ? data['pagination'] as Map
        : const {};
    final total = data is Map
        ? _integer(
            data['total'] ??
                data['total_count'] ??
                data['totalCount'] ??
                pagination['total'],
          )
        : null;
    final pages = _integer(pagination['pages'] ?? pagination['total_pages']);
    final limit = _integer(pagination['limit']);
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
    final metadata = _unwrap(await client.get('/novels/$numeric/detail'));
    final entries = _unwrap(await client.get('/v2/novels/$numeric/chapters'));
    if (metadata is! Map || entries is! Map || entries['chapters'] is! List) {
      throw const FormatException('NovalPie 图书或目录未返回');
    }
    final book = _book(metadata, expected: numeric);
    if (book == null) throw const FormatException('NovalPie 图书不存在');
    final chapters = <NovelChapter>[];
    final translations = <int, String>{};
    final seen = <int>{};
    for (final entry in (entries['chapters'] as List).whereType<Map>()) {
      final chapterId = _integer(entry['id'] ?? entry['chapter_id']);
      if (chapterId == null || chapterId <= 0 || !seen.add(chapterId)) continue;
      final translated = _firstText([
        entry['titleZh'],
        entry['title_zh'],
        entry['translatedTitle'],
        entry['translated_title'],
      ]);
      if (translated.isNotEmpty) translations[chapterId] = translated;
      final title = _firstText([
        translated,
        entry['title'],
        entry['chapter_title'],
        entry['titleJp'],
        entry['title_jp'],
      ]);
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
    _chapterTranslations[id] = translations;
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
    final translated = _chapterTranslations[id]?[chapter.id];
    final title = translated ?? heading;
    return ReaderRichBody.withHeadings(
      body,
      headings: {if (title != null) title: translated == null ? '' : 'zh'},
      alternateHeading: heading,
      revision: chapterRevision,
    ).encode();
  }

  OnlineReviewSource reviews(int id, {int? chapterId}) {
    final book = _siteId(id);
    final session = client is NovalPieSession
        ? client as NovalPieSession
        : null;
    final rootPages = <int, int>{};
    return OnlineReviewSource(
      chapterId: chapterId,
      accountName: () => session?.account.value,
      read: (rootId, page, replies) async {
        final rootPage = replies ? rootPages[rootId] ?? 1 : page;
        final result = _unwrap(
          await client.get('/comments', {
            'type': chapterId == null ? 'book' : 'chapter',
            'book_id': '$book',
            if (chapterId != null) 'chapter_id': '$chapterId',
            'page': '$rootPage',
            'limit': '10',
          }),
        );
        if (result is! Map || result['comments'] is! List) {
          throw const FormatException('NovalPie 未返回评论列表');
        }
        final rows = (result['comments'] as List).whereType<Map>();
        if (replies) {
          final root = rows
              .where((row) => _integer(row['id']) == rootId)
              .firstOrNull;
          if (root == null) throw const FormatException('评论列表已更新，请返回刷新');
          return WenkuReviewPage([
            _review(root, rootId),
            if (root['replies'] case final List children)
              for (final row in children.whereType<Map>())
                if (_integer(row['id']) case final int id) _review(row, id),
          ], 1);
        }
        final items = [
          for (final row in rows)
            if (_integer(row['id']) case final int id) _review(row, id),
        ];
        for (final item in items) {
          rootPages[item.id] = page;
        }
        final pagination = result['pagination'];
        final pages = pagination is Map ? _integer(pagination['pages']) : null;
        return WenkuReviewPage(items, pages ?? page);
      },
      publish: (content, replyTo) {
        if (session == null) throw const FormatException('请先登录 NovalPie');
        return session.postComment(
          book: book,
          chapter: chapterId,
          content: content,
          replyTo: replyTo,
        );
      },
    );
  }

  static WenkuReview _review(Map row, int id) => WenkuReview(
    id: id,
    userId: _integer(row['authorId']) ?? 0,
    user: _text(row['authorName']),
    title: '',
    content: _text(row['content']),
    timestamp: _text(row['createdAt']),
    replies: _integer(row['replyCount']) ?? 0,
  );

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
