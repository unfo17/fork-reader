import 'library_state.dart';
import 'book_identity.dart';
import 'offline_repository.dart';
import 'local_library_preferences.dart';
import 'catalog.dart';

bool unimportedBook(
  int id,
  LibraryState state,
  OfflineNovelRepository? offline,
) =>
    isLocalBook(id) &&
    state.cloudBooks.containsKey(id) &&
    offline?.local?.contains(id) != true;

bool hasUnimportedBooks(LibraryState state, OfflineNovelRepository? offline) =>
    state.cloudBooks.keys.any(
      (id) => state.localBookVisible(id) && unimportedBook(id, state, offline),
    );

String effectiveShelfSource(String source, bool hasUnimported) =>
    source == 'unimported' && !hasUnimported ? 'all' : source;

/// The shelf contains saved books and, when merged, imported originals.
/// Cached trial chapters provide offline availability, never membership.
Set<int> bookshelfIds(
  LibraryState state,
  OfflineNovelRepository? offline, {
  bool readableOnly = false,
  bool filterSource = true,
  bool filterCategory = true,
}) {
  final source = effectiveShelfSource(
    state.shelfSourceFilter,
    hasUnimportedBooks(state, offline),
  );
  return {
        for (final id in state.shelf)
          if (!readableOnly ||
              offline?.availableOffline(id) == true ||
              state.cloudBooks.containsKey(id))
            id,
        for (final id in state.cloudBooks.keys)
          if (isLocalBook(id) && offline?.local?.contains(id) != true) id,
        if (state.combinedShelf)
          ...?offline?.local?.books.map((book) => book.id),
      }
      .where(
        (id) =>
            state.localBookVisible(id) &&
            (!filterSource ||
                bookshelfMatchesSource(id, state, offline, source: source)) &&
            (!filterCategory ||
                bookshelfMatchesCategory(
                  id,
                  state,
                  book:
                      offline?.local?.book(id) ??
                      offline?.cache.book(id)?.novel,
                )),
      )
      .toSet();
}

bool bookshelfMatchesCategory(
  int id,
  LibraryState state, {
  Novel? book,
  String? category,
}) {
  final selected = category ?? state.organization.shelfSelected;
  if (LocalLibraryPreferences.categoryAuthor(selected) case final author?) {
    return LocalLibraryPreferences.authorName(
          (book ?? state.cachedNovel(id))?.author ?? '',
        ) ==
        author;
  }
  return selected == LocalLibraryPreferences.all ||
      state.organization.groupOf(id) == selected;
}

bool bookshelfMatchesSource(
  int id,
  LibraryState state,
  OfflineNovelRepository? offline, {
  String? source,
}) {
  final selected =
      source ??
      effectiveShelfSource(
        state.shelfSourceFilter,
        hasUnimportedBooks(state, offline),
      );
  if (selected == 'unimported') return unimportedBook(id, state, offline);
  if (!state.combinedShelf) return true;
  final local = isLocalBook(id);
  return switch (selected) {
    'local' => local && offline?.local?.contains(id) == true,
    'cached' => !local && offline?.availableOffline(id) == true,
    'online' => !local && state.contains(id),
    _ => true,
  };
}

String bookshelfSourceLabel(String source) => switch (source) {
  'local' => '本地导入',
  'unimported' => '未导入',
  'cached' => '已缓存',
  'online' => '在线收藏',
  _ => '全部来源',
};

String bookshelfSource(int id, OfflineNovelRepository? offline) {
  if (isLocalBook(id)) return offline?.local?.book(id) == null ? '未导入' : '本地';
  return offline?.availableOffline(id) == true ? '缓存' : '在线';
}
