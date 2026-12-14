import 'dart:convert';
import 'package:crypto/crypto.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'wenku_reviews.dart';

/// Empty string means confirmed absence. A missing entry means unknown.
class FavoriteSnapshot {
  FavoriteSnapshot(this.prefs, String source, int book, String user)
    : key = sha256
          .convert(utf8.encode(jsonEncode([source, book, user])))
          .toString();
  final SharedPreferences prefs;
  final String key;
  static const _store = 'sourceFavoriteSnapshots.v1';

  Map<String, dynamic> _read() {
    try {
      return jsonDecode(prefs.getString(_store) ?? '{}')
          as Map<String, dynamic>;
    } catch (_) {
      return {};
    }
  }

  String? get value {
    final raw = _read()[key];
    return raw is String
        ? raw
        : raw is Map
        ? raw['value'] as String?
        : null;
  }

  int get updatedAt {
    final raw = _read()[key];
    return raw is Map && raw['at'] is int ? raw['at'] : 0;
  }

  Future<void> save(String? folder, {int? timestamp}) async {
    try {
      final items = _read();
      items.remove(key);
      items[key] = {
        'value': folder ?? '',
        'at': timestamp ?? DateTime.now().millisecondsSinceEpoch,
      };
      while (items.length > 512) {
        items.remove(items.keys.first);
      }
      await prefs.setString(_store, jsonEncode(items));
    } catch (_) {
      // Storage failure must not turn a successful website change into a retry.
    }
  }
}

typedef SourceCall =
    Future<Object?> Function(
      String method,
      String path,
      Map<String, String> query,
      Map<String, Object>? body,
    );
typedef SourceFolder = ({String id, String title});

/// Data-only endpoint templates. A source never receives the host's credentials.
class SourceCommunity {
  SourceCommunity(
    this.schema,
    this.values,
    this.account,
    this.call, {
    this.snapshot,
    this.reviewCall,
    this.htmlRead,
    this.htmlPublish,
    this.htmlPage,
    this.prepare,
    this.onFavorite,
  });
  final Future<WenkuReviewPage> Function(int? chapter, int page)? htmlRead;
  final Future<Uri> Function(int? chapter)? htmlPage;
  final Future<void> Function(int? chapter, int? reply, String content)?
  htmlPublish;
  final Future<Map<String, Object>> Function(int? chapter)? prepare;
  final FavoriteSnapshot? snapshot;
  final SourceCall? reviewCall;
  final void Function(String?)? onFavorite;
  final Map schema;
  final Map<String, Object> values;
  final String? Function() account;
  final SourceCall call;

  static void validate(Object? raw) {
    if (raw == null) return;
    if (raw is! Map) throw const FormatException('互动规则需要 JSON 对象');
    for (final key in ['reviews', 'chapterReviews', 'favorite']) {
      final group = raw[key];
      if (group == null) continue;
      if (group is! Map) throw FormatException('$key 配置无效');
      for (final key in ['where', 'fields']) {
        if (group[key] != null && group[key] is! Map)
          throw const FormatException('评论字段映射无效');
      }
      for (final op in [
        'list',
        'replies',
        'publish',
        'reply',
        'status',
        'add',
        'remove',
        'folders',
      ]) {
        final spec = group[op];
        if (spec == null) continue;
        if (spec is! Map ||
            spec['path'] is! String ||
            !RegExp(r'^/[^/\\?#]').hasMatch(spec['path']) ||
            (spec['path'] as String).contains('..') ||
            (spec['path'] as String).contains('\\') ||
            (spec['query'] != null && spec['query'] is! Map) ||
            (spec['body'] != null && spec['body'] is! Map))
          throw FormatException('$key.$op 请求配置无效');
        for (final key in ['body', 'query']) {
          final params = spec[key] as Map?;
          if (params != null &&
              (params.length > 64 ||
                  params.values.any(
                    (v) => v is! String && v is! num && v is! bool,
                  )))
            throw const FormatException('书源互动请求参数无效');
        }
        final write = const {'publish', 'reply', 'add', 'remove'}.contains(op);
        final method = spec['method'] ?? 'GET';
        if (write
            ? !const {'POST', 'PUT', 'DELETE', 'PATCH'}.contains(method)
            : method != 'GET')
          throw FormatException('$key.$op 请求方法无效');
      }
      if (key == 'favorite'
          ? (group['add'] == null ||
                group['remove'] == null ||
                (group['status'] == null && group['current'] == null))
          : group['list'] == null)
        throw FormatException('$key 缺少必要操作');
    }
  }

  static Object? field(Object? data, Object? path) {
    if (path == '@') return data;
    if (path is! String) return null;
    for (final candidate in path.split('|')) {
      Object? value = data;
      for (final key in candidate.split('.')) {
        value = value is Map ? value[key] : null;
      }
      if (value != null) return value;
    }
    return null;
  }

  static int? number(Object? v) => int.tryParse('$v');
  static String text(Object? v) => v?.toString().trim() ?? '';
  static final _token = RegExp(r'\{([a-zA-Z]+)\}');
  Future<Object?> _run(Map op, Map<String, Object> vars) async {
    final resolved = await prepare?.call(
      vars['chapter'] is int ? vars['chapter'] as int : null,
    );
    final args = {...values, ...vars, ...?resolved};
    final method = op['method'] as String? ?? 'GET';
    if (method != 'GET' && account() == null)
      throw const FormatException('请先登录书源');
    String expand(String s, {bool encode = false}) =>
        s.replaceAllMapped(_token, (m) {
          final v = args[m[1]];
          if (v == null || (encode && (v == '.' || v == '..' || v == '')))
            throw const FormatException('书源操作参数不完整');
          return encode ? Uri.encodeComponent('$v') : '$v';
        });
    Map<String, Object> render(Map raw) => {
      for (final item in raw.entries)
        if (item.value is String &&
            _token.firstMatch(item.value)?.group(0) == item.value)
          item.key:
              args[_token.firstMatch(item.value)![1]] ??
              (throw const FormatException('缺少书源参数'))
        else
          item.key: item.value is String
              ? expand(item.value)
              : item.value as Object,
    };
    final path = expand(op['path'], encode: true);
    final query = render(op['query'] ?? {}).map((k, v) => MapEntry(k, '$v'));
    final review = const ['reviews', 'chapterReviews'].any(
      (k) =>
          schema[k] is Map &&
          (schema[k] as Map).values.any((v) => identical(v, op)),
    );
    final response = await (review ? (reviewCall ?? call) : call)(
      method,
      path,
      query,
      op['body'] == null ? null : render(op['body']),
    );
    if (method != 'GET' && response is Map && response['success'] == false)
      throw const FormatException('官网未接受操作');
    return response;
  }

  bool get hasReviews => schema['reviews'] != null;
  bool get hasChapterReviews => schema['chapterReviews'] != null;
  bool get hasFavorite => schema['favorite'] != null && account() != null;
  bool get grouped => schema['favorite']?['folders'] != null;
  Future<String?> favorite() async {
    final group = schema['favorite'] as Map;
    if (group['status'] == null) {
      final data = await prepare?.call(null);
      final current = text(data?['current'] ?? values['current']);
      return current.isEmpty ? null : current;
    }
    final data = await _run(group['status'], {});
    final result = field(data, group['field'] ?? '@');
    if (result is! bool && result != 0 && result != 1)
      throw const FormatException('书源未返回收藏状态');
    return result == true || result == 1 ? '1' : null;
  }

  Future<List<SourceFolder>> folders() async {
    final spec = schema['favorite']['folders'];
    final rows = field(await _run(spec, {}), spec['items'] ?? '@');
    if (rows is! List) throw const FormatException('未能读取收藏夹');
    return [
      for (final row in rows.whereType<Map>())
        if (text(field(row, spec['id'] ?? 'id')).isNotEmpty)
          (
            id: text(field(row, spec['id'] ?? 'id')),
            title: text(field(row, spec['title'] ?? 'title')),
          ),
    ];
  }

  Future<void> setFavorite(String? previous, String? next) async {
    if (previous == next) return;
    await _run(schema['favorite'][next == null ? 'remove' : 'add'], {
      'folder': next ?? previous!,
    });
    onFavorite?.call(next);
    await snapshot?.save(next);
    if (grouped) values['current'] = next ?? '';
  }

  OnlineReviewSource reviews({int? chapterId, Object? chapter}) {
    final rule =
        schema[chapterId == null ? 'reviews' : 'chapterReviews'] as Map;
    if (rule['html'] == true && htmlRead != null) {
      var loaded = <WenkuReview>[];
      final compose = rule['composeAnchor'] as String?;
      final prefix = rule['replyPrefix'] as String?;
      final forms = rule['nativeForm'] as Map?;
      final target = forms == null ? htmlPage : null;
      final send = htmlPublish;
      var sending = false;
      return OnlineReviewSource(
        chapterId: chapterId,
        accountName: account,
        flat: true,
        canPublish: forms == null
            ? target != null && compose != null
            : send != null && forms.containsKey('publish'),
        canReply: forms == null
            ? target != null && prefix != null
            : send != null && forms.containsKey('reply') && prefix != null,
        webComposer: target == null || (compose == null && prefix == null)
            ? null
            : (reply) async {
                if (reply == null
                    ? compose == null
                    : prefix == null ||
                          reply <= 0 ||
                          !loaded.any((item) => item.id == reply)) {
                  throw const FormatException('未找到对应的官网评论，请刷新后重试');
                }
                final uri = await target(chapterId);
                return uri.replace(
                  fragment: reply == null ? compose : '$prefix$reply',
                );
              },
        read: (id, page, replies) async {
          if (replies)
            return WenkuReviewPage(
              loaded.where((item) => item.id == id).toList(),
              1,
            );
          final result = await htmlRead!(chapterId, page);
          loaded = result.items;
          return result;
        },
        publish: (text, reply) async {
          if (forms == null ||
              send == null ||
              !forms.containsKey(reply == null ? 'publish' : 'reply')) {
            throw FormatException(
              target != null && (compose != null || prefix != null)
                  ? '请在官网编辑器中确认发送'
                  : '此评论区不支持该操作',
            );
          }
          if (reply != null &&
              (prefix == null ||
                  reply <= 0 ||
                  !loaded.any((item) => item.id == reply))) {
            throw const FormatException('未找到对应的官网评论，请刷新后重试');
          }
          if (sending) throw const FormatException('正在发送，请勿重复提交');
          if (account()?.trim().isNotEmpty != true)
            throw const FormatException('请先登录书源');
          if (text.trim().isEmpty) throw const FormatException('请输入评论内容');
          sending = true;
          try {
            await send(chapterId, reply, text.trim());
          } finally {
            sending = false;
          }
        },
      );
    }
    final vars = <String, Object>{
      if (chapterId != null)
        'chapter': prepare != null ? chapterId : chapter ?? chapterId,
    };
    final roots = <int, WenkuReview>{};
    final children = <int, List<WenkuReview>>{};
    final fields = rule['fields'] as Map? ?? {};
    List<WenkuReview> parse(List rows, {bool nested = false}) {
      final result = <WenkuReview>[];
      for (final row in rows.whereType<Map>()) {
        Object? value(String key) => field(row, fields[key] ?? key);
        final id = number(value('id'));
        if (id == null || id <= 0) continue;
        final filter = rule['where'] as Map?;
        if (filter != null &&
            filter.entries.any((e) => field(row, e.key) != e.value))
          continue;
        if (rule['blocked'] != null && field(row, rule['blocked']) == true)
          continue;
        if (!nested && rule['children'] != null) {
          final nestedRows = field(row, rule['children']);
          children[id] = nestedRows is List
              ? parse(nestedRows, nested: true)
              : [];
        }
        result.add(
          WenkuReview(
            id: id,
            userId: number(value('userId')) ?? 0,
            user: text(value('user')),
            title: text(value('title')),
            content: text(value('content')),
            timestamp: text(value('timestamp')),
            replies: number(value('replies')) ?? children[id]?.length ?? 0,
          ),
        );
      }
      return result;
    }

    return OnlineReviewSource(
      chapterId: chapterId,
      accountName: account,
      canPublish: rule['publish'] != null,
      canReply: rule['reply'] != null,
      read: (id, page, replies) async {
        if (replies && rule['replies'] == null) {
          return WenkuReviewPage([
            if (roots[id] case final root?) root,
            ...?children[id],
          ], 1);
        }
        final op = rule[replies ? 'replies' : 'list'] as Map;
        final data = await _run(op, {...vars, 'page': page, 'reply': id});
        final rows = field(data, op['items'] ?? 'items');
        if (rows is! List) throw const FormatException('书源未返回评论');
        final items = parse(rows, nested: replies);
        if (!replies) {
          for (final item in items) {
            roots[item.id] = item;
          }
        } else if (page == 1 && roots[id] != null) {
          items.insert(0, roots[id]!);
        }
        final total = number(field(data, op['total']));
        final size = number(op['size']) ?? 0;
        final pages =
            number(field(data, op['pages'])) ??
            (total != null && size > 0 ? (total / size).ceil() : page);
        return WenkuReviewPage(items, pages);
      },
      publish: (content, reply) async {
        final op = rule[reply == null ? 'publish' : 'reply'];
        if (op == null) throw const FormatException('此书源不支持发表');
        await _run(op, {
          ...vars,
          'content': content,
          if (reply != null) 'reply': reply,
        });
      },
    );
  }
}
