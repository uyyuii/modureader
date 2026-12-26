import 'package:anx_reader/dao/search_repository.dart';
import 'package:anx_reader/models/search_note_group.dart';
import 'package:anx_reader/models/search_result_data.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

final searchRepositoryProvider = Provider<SearchRepository>((ref) {
  return const SearchRepository();
});

final searchQueryProvider = StateProvider.autoDispose<String>((ref) => '');

/// Which sources the shelf search queries. Notes include bookmarks by default;
/// the bookmark chip narrows the search to just those rows.
class SearchScope {
  const SearchScope(
      {this.books = true, this.notes = true, this.bookmarksOnly = false});

  final bool books;
  final bool notes;
  final bool bookmarksOnly;

  bool get isEmpty => !books && !notes;

  SearchScope copyWith({bool? books, bool? notes}) => SearchScope(
        books: books ?? this.books,
        notes: notes ?? (this.notes && !bookmarksOnly),
      );
}

final searchScopeProvider =
    StateProvider.autoDispose<SearchScope>((ref) => const SearchScope());

final searchResultProvider = FutureProvider.autoDispose
    .family<SearchResultData, int?>((ref, bookId) async {
  final trimmed = ref.watch(searchQueryProvider).trim();
  if (trimmed.isEmpty) {
    return SearchResultData.empty;
  }
  final (books, notes, bookmarksOnly) = bookId == null
      ? ref.watch(searchScopeProvider
          .select((s) => (s.books, s.notes, s.bookmarksOnly)))
      : (false, true, false);
  if (!books && !notes) return SearchResultData.empty;
  final repository = ref.watch(searchRepositoryProvider);

  final result = await repository.search(
    trimmed,
    bookId: bookId,
    includeBooks: books,
    includeNotes: notes,
    bookmarksOnly: bookmarksOnly,
  );
  final noteGroups = result.noteGroups
      .map(
        (entry) => SearchNoteGroup(
          book: entry.book,
          notes: entry.notes,
        ),
      )
      .toList(growable: false);

  return SearchResultData(
    books: result.books,
    noteGroups: noteGroups,
  );
});
