import 'dart:collection';

import 'package:anx_reader/config/shared_preference_provider.dart';
import 'package:anx_reader/dao/book.dart';
import 'package:anx_reader/dao/tag.dart';
import 'package:anx_reader/enums/sort_field.dart';
import 'package:anx_reader/enums/sort_order.dart';
import 'package:anx_reader/models/book.dart';
import 'package:anx_reader/providers/tb_groups.dart';
import 'package:anx_reader/providers/sync_database_revision.dart';
import 'package:anx_reader/providers/book_filters.dart';
import 'package:anx_reader/providers/bookshelf_pins.dart';
import 'package:anx_reader/utils/log/common.dart';
import 'package:anx_reader/providers/tags.dart'
    show kNoTagFilterId, tagSelectionProvider;
import 'package:anx_reader/service/linked_books.dart';
import 'package:lpinyin/lpinyin.dart';
import 'package:path/path.dart' as p;
import 'package:riverpod_annotation/riverpod_annotation.dart';

part 'book_list.g.dart';

@riverpod
class BookList extends _$BookList {
  String? _query;

  /// Pinyin conversion is comparatively expensive; the old comparator ran it
  /// O(n log n) times for every refresh. Cache per title/author/file name.
  static final Map<String, String> _pinyinCache = <String, String>{};

  String _pinyin(String value) {
    final cached = _pinyinCache[value];
    if (cached != null) return cached;
    final converted = (() {
      try {
        return PinyinHelper.getPinyin(value,
            format: PinyinFormat.WITHOUT_TONE);
      } catch (_) {
        return value;
      }
    })();
    if (_pinyinCache.length > 4000) _pinyinCache.clear();
    return _pinyinCache[value] = converted;
  }

  List<List<Book>> groupBooks(List<Book> books) {
    // The old firstWhere over a growing list was O(n * groups). A map makes
    // group lookup O(1) while the result list keeps first-appearance order.
    final byGroupId = <int, List<Book>>{};
    final result = <List<Book>>[];
    for (final book in books) {
      final id = book.groupId;
      if (id == 0) {
        result.add([book]);
        continue;
      }
      final existing = byGroupId[id];
      if (existing == null) {
        final created = <Book>[book];
        byGroupId[id] = created;
        result.add(created);
      } else {
        existing.add(book);
      }
    }
    return result;
  }

  int getChineseCompareResult(String a, String b) =>
      _pinyin(a).compareTo(_pinyin(b));

  /// Linked books keep an opaque key in `filePath`; resolve it so directory
  /// libraries are sorted by the real on-disk name instead of a UUID.
  String _fileNameOf(Book book) {
    final path = LinkedBooks.resolve(book.filePath) ?? book.filePath;
    return p.basename(path);
  }

  bool _isRecentlyRead(Book book, DateTime now, Duration window) {
    final hasReadingHistory = book.readingPositionClock != null ||
        book.readingPercentage > 0.02 ||
        book.lastReadPosition.isNotEmpty;
    if (!hasReadingHistory) return false;
    // `lastReadTime` falls back to `updateTime` when no position record
    // exists, so require an actual reading trace before applying the window.
    return now.difference(book.lastReadTime).inSeconds.abs() <=
        window.inSeconds;
  }

  List<Book> sortBooks(List<Book> books) {
    final field = Prefs().sortField;
    final ascending = Prefs().sortOrder == SortOrderEnum.ascending;
    // Recently read books stay on top when sorting by name. Manual pins are
    // applied afterwards by applyBookshelfPins and therefore still win.
    final recentFirst = field != SortFieldEnum.lastReadTime &&
        Prefs().recentReadFirstWhenFileNameSort;
    final now = DateTime.now();
    final window = Duration(days: Prefs().recentReadWindowDays);

    // Precompute every expensive comparator input once. Pinyin conversion and
    // linked-path resolution used to run O(n log n) times per refresh.
    final keys = IdentityHashMap<
        Book, ({bool recent, String key, String fileName})>();
    for (final book in books) {
      final name = field == SortFieldEnum.fileName ? _fileNameOf(book) : '';
      keys[book] = (
        recent: _isRecentlyRead(book, now, window),
        key: switch (field) {
          SortFieldEnum.title => _pinyin(book.title),
          SortFieldEnum.author => _pinyin(book.author),
          SortFieldEnum.fileName => _pinyin(name),
          _ => '',
        },
        fileName: name,
      );
    }

    books.sort((a, b) {
      final left = keys[a]!;
      final right = keys[b]!;
      if (recentFirst && left.recent != right.recent) {
        return left.recent ? -1 : 1;
      }
      int compareResult;
      switch (field) {
        case SortFieldEnum.title:
          compareResult = left.key.compareTo(right.key);
          break;
        case SortFieldEnum.author:
          compareResult = left.key.compareTo(right.key);
          break;
        case SortFieldEnum.lastReadTime:
          compareResult = a.lastReadTime.compareTo(b.lastReadTime);
          if (compareResult == 0) {
            // Local IDs and query order differ between synchronized devices.
            compareResult =
                (a.md5 ?? a.filePath).compareTo(b.md5 ?? b.filePath);
          }
          break;
        case SortFieldEnum.progress:
          compareResult = a.readingPercentage.compareTo(b.readingPercentage);
          break;
        case SortFieldEnum.importTime:
          compareResult = a.createTime.compareTo(b.createTime);
          break;
        case SortFieldEnum.fileName:
          compareResult = left.key.compareTo(right.key);
          if (compareResult == 0) {
            compareResult = left.fileName.compareTo(right.fileName);
          }
          if (compareResult == 0) {
            compareResult =
                (a.md5 ?? a.filePath).compareTo(b.md5 ?? b.filePath);
          }
          break;
      }
      return ascending ? compareResult : -compareResult;
    });
    return books;
  }

  bool _matchesStatus(Book book, ReadingStatusFilter status) {
    const notStartThreshold = 0.02;
    const finishedThreshold = 0.98;
    switch (status) {
      case ReadingStatusFilter.none:
        return true;
      case ReadingStatusFilter.finished:
        return book.readingPercentage >= finishedThreshold;
      case ReadingStatusFilter.reading:
        return book.readingPercentage > notStartThreshold &&
            book.readingPercentage < finishedThreshold;
      case ReadingStatusFilter.notStarted:
        return book.readingPercentage <= notStartThreshold;
    }
  }

  Future<List<List<Book>>> _buildWithFilters({String? query}) async {
    ref.watch(syncDatabaseRevisionProvider);
    ref.watch(bookshelfPinsProvider);
    final status = ref.watch(readingStatusFilterNotifierProvider);
    final selectedTags = ref.watch(tagSelectionProvider);

    final books = await bookDao.selectNotDeleteBooks();
    final filteredByQuery = query == null || query.isEmpty
        ? books
        : books
            .where(
              (book) =>
                  book.title.contains(query) || book.author.contains(query),
            )
            .toList();

    final filteredByStatus =
        filteredByQuery.where((book) => _matchesStatus(book, status)).toList();

    List<Book> filteredByTags = filteredByStatus;
    if (selectedTags.isNotEmpty) {
      final tagMap = await bookTagDao.bookIdToTagIds(
          bookIds: filteredByStatus.map((b) => b.id).toList());
      if (selectedTags.contains(kNoTagFilterId)) {
        // Filter books without any tags
        filteredByTags = filteredByStatus.where((book) {
          final tags = tagMap[book.id];
          return tags == null || tags.isEmpty;
        }).toList();
      } else {
        // Filter books that contain all selected tags
        filteredByTags = filteredByStatus.where((book) {
          final tags = tagMap[book.id];
          if (tags == null || tags.isEmpty) return false;
          return selectedTags.every((id) => tags.contains(id));
        }).toList();
      }
    }

    final sortedBooks = sortBooks(filteredByTags);
    return applyBookshelfPins(
        groupBooks(sortedBooks), ref.read(bookshelfPinsProvider));
  }

  @override
  Future<List<List<Book>>> build() async {
    return _buildWithFilters(query: _query);
  }

  Future<void> refresh() async {
    state = AsyncData(await _buildWithFilters(query: _query));
  }

  Future<void> moveBooksToFolder(Iterable<int> bookIds,
      {int? groupId, String? newFolderName}) async {
    await bookDao.moveBooksToFolder(bookIds,
        groupId: groupId, newFolderName: newFolderName);
    ref.invalidate(groupDaoProvider);
    // The transaction has committed. A separate refresh failure must not offer
    // to create the same folder again as though the move itself had failed.
    ref.invalidateSelf();
  }

  void moveBook(Book data, int groupId) {
    updateBook(data.copyWith(groupId: groupId));
    // insert a new group if not exists
    ref.read(groupDaoProvider.notifier).insertGroup(groupId);
    refresh();
  }

  void updateBook(Book book) {
    bookDao.updateBook(book);
    refresh();
  }

  void dissolveGroup(List<Book> books) {
    ref
        .read(bookshelfPinsProvider.notifier)
        .setPinned(folderPinKey(books.first.groupId), false)
        .catchError((Object error) {
      // Pin cleanup must not prevent the existing folder dissolve operation.
      AnxLog.log.warning('Could not clear dissolved folder pin: $error');
    });
    for (var book in books) {
      updateBook(book.copyWith(groupId: 0));
    }
    // delete the group
    ref.read(groupDaoProvider.notifier).hardDeleteGroup(books.first.groupId);
    refresh();
  }

  void removeFromGroup(Book book) {
    updateBook(book.copyWith(groupId: 0));
    refresh();
  }

  void reorder(List<List<Book>> books) {
    state =
        AsyncData(applyBookshelfPins(books, ref.read(bookshelfPinsProvider)));
  }

  void moveBookToTop(int bookId) {
    var groups = state.value!.map((group) {
      if (group.any((book) => book.id == bookId)) {
        return [
          group.firstWhere((book) => book.id == bookId),
          ...group.where((b) => b.id != bookId)
        ];
      }
      return group;
    }).toList();

    state = AsyncData(applyBookshelfPins([
      groups.firstWhere((group) => group.any((book) => book.id == bookId)),
      ...groups.where((group) => group.every((book) => book.id != bookId))
    ], ref.read(bookshelfPinsProvider)));
  }

  Future<void> search(String? value) async {
    _query = value;
    state = AsyncData(await _buildWithFilters(query: value));
  }
}
