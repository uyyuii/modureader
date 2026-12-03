import 'dart:math' as math;

import 'package:anx_reader/dao/base_dao.dart';
import 'package:anx_reader/models/book.dart';
import 'package:anx_reader/models/narration_position.dart';
import 'package:anx_reader/models/reading_position_snapshot.dart';
import 'package:sqflite/sqflite.dart';
import 'package:anx_reader/service/sync/row_sync_store.dart';
import 'package:anx_reader/service/sync/replaced_book_files.dart';
import 'package:anx_reader/service/sync/converted_book_checksum.dart';
import 'package:anx_reader/utils/reading_progress.dart';

class BookDao extends BaseDao {
  BookDao();

  static const String table = 'tb_books';

  /// Create a folder and move its books atomically, or move into a live folder.
  /// Only membership changes: never write a stale Book snapshot over sync data.
  /// A groupId of zero moves the books back to the shelf root.
  Future<int> moveBooksToFolder(
    Iterable<int> bookIds, {
    int? groupId,
    String? newFolderName,
  }) async {
    final ids = bookIds.toSet();
    final name = newFolderName?.trim();
    if (ids.isEmpty || ids.any((id) => id <= 0)) {
      throw ArgumentError('Select at least one book');
    }
    if ((groupId == null) == (newFolderName == null) ||
        (groupId != null && groupId < 0) ||
        (name != null && (name.isEmpty || name.length > 100))) {
      throw ArgumentError('Invalid folder destination');
    }
    return transaction((txn) async {
      // Per-ID checks avoid SQLite parameter limits on large selections.
      final sourceGroups = <int>{};
      for (final id in ids) {
        final rows = await txn.query(
          table,
          columns: ['id', 'group_id'],
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [id],
        );
        if (rows.isEmpty) throw StateError('Selected book no longer exists');
        final previous = rows.first['group_id'] as int?;
        if (previous != null && previous > 0) sourceGroups.add(previous);
      }
      final now = DateTime.now().toIso8601String();
      final int target;
      if (groupId == 0) {
        target = 0;
      } else if (groupId != null) {
        final groups = await txn.query(
          'tb_groups',
          columns: ['id'],
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [groupId],
        );
        if (groups.isEmpty) throw StateError('Folder no longer exists');
        target = groupId;
      } else {
        target = await txn.insert('tb_groups', {
          'name': name,
          'parent_id': 0,
          'is_deleted': 0,
          'create_time': now,
          'update_time': now,
        });
      }
      for (final id in ids) {
        await txn.update(
          table,
          {'group_id': target, 'update_time': now},
          where: 'id = ? AND (group_id IS NULL OR group_id != ?)',
          whereArgs: [id, target],
        );
      }
      // A folder with no books left is no longer a useful destination. Soft
      // delete it inside the same transaction so the row-sync engine can
      // propagate the removal instead of leaving an empty tombstone-less gap.
      // Folders that still hold child folders are kept: they remain containers
      // even when they hold no books directly.
      for (final source in sourceGroups) {
        if (source == target) continue;
        final remainingBooks = await txn.query(
          table,
          columns: ['id'],
          where: 'group_id = ? AND is_deleted = 0',
          whereArgs: [source],
          limit: 1,
        );
        if (remainingBooks.isNotEmpty) continue;
        final children = await txn.query(
          'tb_groups',
          columns: ['id'],
          where: 'parent_id = ? AND is_deleted = 0 AND id != ?',
          whereArgs: [source, source],
          limit: 1,
        );
        if (children.isNotEmpty) continue;
        await txn.update(
          'tb_groups',
          {'is_deleted': 1, 'update_time': now},
          where: 'id = ? AND is_deleted = 0',
          whereArgs: [source],
        );
      }
      return target;
    });
  }

  Future<int> save(Book book) async {
    if (book.id != -1) {
      await updateBook(book);
      await setDeleted(book.id, book.isDeleted);
      return book.id;
    }
    return insert(table, book.toMap());
  }

  Future<int> insertBook(Book book, {String? sourceMd5}) {
    if (book.id != -1 || sourceMd5 == null) return save(book);
    return transaction(
      (txn) =>
          ConvertedBookChecksum.insert(txn, book.toMap(), sourceMd5: sourceMd5),
    );
  }

  Future<void> updateBook(Book book) async {
    book.updateTime = DateTime.now();
    final values = book.toMap()
      ..remove('last_read_position')
      ..remove('reading_percentage')
      ..remove('is_deleted');
    await transaction((txn) async {
      final previous = await txn.query(
        table,
        where: 'id = ?',
        whereArgs: [book.id],
      );
      if (previous.length == 1) {
        await ReplacedBookFiles.record(txn, previous.single, book.filePath);
      }
      await txn.update(table, values, where: 'id = ?', whereArgs: [book.id]);
    });
  }

  /// Explicit external metadata adoption must never rewrite ratings, reviews,
  /// rounds or progress from an older detail-page snapshot.
  Future<void> updateExternalMetadata(
    int bookId, {
    String? coverPath,
    String? description,
  }) async {
    if (coverPath == null && description == null) return;
    final changed = await update(
      table,
      {
        if (coverPath != null) 'cover_path': coverPath,
        if (description != null) 'description': description,
        'update_time': DateTime.now().toIso8601String(),
      },
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [bookId],
    );
    if (changed != 1) throw StateError('Book no longer available');
  }

  /// Backfill title/author for a linked EPUB without rewriting the rest of the
  /// row. Background cover/metadata workers run while an import is still
  /// assigning `group_id` and while progress sync writes other columns; a
  /// whole-row `updateBook` from a stale snapshot would clobber those values
  /// (e.g. leave one book outside its folder).
  Future<void> updateBackfilledMetadata(
    int bookId, {
    required String title,
    required String author,
  }) async {
    final changed = await update(
      table,
      {
        'title': title,
        'author': author,
        'update_time': DateTime.now().toIso8601String(),
      },
      where: 'id = ? AND is_deleted = 0',
      whereArgs: [bookId],
    );
    if (changed != 1) throw StateError('Book no longer available');
  }

  Future<ReadingPositionSnapshot> readReadingPosition(int bookId) =>
      transaction((txn) => _readPosition(txn, bookId));

  Future<ReadingPositionSnapshot> _readPosition(
    Transaction txn,
    int bookId,
  ) async {
    final rows = await txn.rawQuery(
      '''SELECT b.last_read_position,
      b.reading_percentage, b.is_deleted, r.clock, r.revision, r.narration
      FROM tb_books b JOIN $syncRecordsTable r
      ON r.kind='position' AND r.local_id=b.id WHERE b.id=?''',
      [bookId],
    );
    if (rows.length != 1) throw StateError('Reading position unavailable');
    final row = rows.single;
    return ReadingPositionSnapshot(
      row['last_read_position'] as String? ?? '',
      normalizeReadingProgress(row['reading_percentage'] as num?),
      '${row['clock']}:${row['revision']}',
      deleted: row['is_deleted'] == 1,
      narration: NarrationPosition.decode(row['narration']),
    );
  }

  /// Only explicit reading actions call this. A stale page cannot overwrite a
  /// position imported by sync, even if the old page is saved later in time.
  Future<ReadingPositionSnapshot?> updateReadingPosition(
    int bookId,
    String position,
    double percentage, {
    required String expectedRevision,
    NarrationPosition? narration,
  }) async {
    return transaction((txn) async {
      final current = await _readPosition(txn, bookId);
      if (current.deleted || current.revision != expectedRevision) return null;
      final normalized = normalizeReadingProgress(percentage);
      if (narration != null) NarrationPosition.decode(narration.encode());
      final narrationChanged =
          narration != null &&
          narration.encode() != current.narration?.encode();
      if (current.position == position && current.percentage == normalized) {
        if (!narrationChanged) return current;
        await RowSyncStore.touchPosition(txn, bookId);
      }
      await txn.update(
        table,
        {
          'last_read_position': position,
          'reading_percentage': normalized,
          'update_time': DateTime.now().toIso8601String(),
        },
        where: 'id = ?',
        whereArgs: [bookId],
      );
      // The position trigger already records the actual change, exactly once.
      if (narrationChanged) {
        await txn.update(
          syncRecordsTable,
          {'narration': narration.encode()},
          where: "kind='position' AND local_id=?",
          whereArgs: [bookId],
        );
      }
      return _readPosition(txn, bookId);
    });
  }

  /// 多刷功能专用：重置阅读进度与位置（完成一轮后从开头开始下一刷）。
  ///
  /// 只写 tb_books 的 position 字段；position 同步触发器会把这次变化
  /// 记成一次同步事件，因此不需要额外触碰 modu_sync_records。
  Future<void> resetReadingPosition(int bookId, {double percentage = 0}) {
    return update(
      table,
      {
        'last_read_position': '',
        'reading_percentage': normalizeReadingProgress(percentage),
        'update_time': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  Future<void> setDeleted(int bookId, bool deleted) async {
    await update(
      table,
      {
        'is_deleted': deleted ? 1 : 0,
        'update_time': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  Future<List<Book>> selectBooks({bool includeDeleted = true}) {
    return queryList(
      table,
      mapper: Book.fromDb,
      where: includeDeleted ? null : 'is_deleted = 0',
      orderBy: 'update_time DESC',
    );
  }

  Future<List<Book>> selectNotDeleteBooks() {
    return rawQueryList('''SELECT b.*, p.clock AS reading_position_clock
      FROM tb_books b LEFT JOIN $syncRecordsTable p
      ON p.kind='position' AND p.local_id=b.id AND p.deleted=0
      WHERE b.is_deleted=0 ORDER BY b.update_time DESC''', mapper: Book.fromDb);
  }

  Future<Book> selectBookById(int id) async {
    final book = await querySingle(
      table,
      mapper: Book.fromDb,
      where: 'id = ?',
      whereArgs: [id],
    );

    if (book == null) {
      throw StateError('Book with id $id not found');
    }
    return book;
  }

  Future<Book?> selectBookByFilePath(String filePath) {
    return querySingle(
      table,
      mapper: Book.fromDb,
      where: 'file_path = ? AND is_deleted = 0',
      whereArgs: [filePath],
    );
  }

  Future<List<String>> getCurrentBooks() async {
    final books = await selectNotDeleteBooks();
    return books.map((book) => book.filePath).toList(growable: false);
  }

  Future<List<String>> getCurrentCover() async {
    final books = await selectNotDeleteBooks();
    return books.map((book) => book.coverPath).toList(growable: false);
  }

  Future<List<Book>> selectAllBooks() {
    return selectBooks();
  }

  Future<Book?> getBookByMd5(String md5) {
    // Converted books retain their source identity while file_md5 checks the
    // actual EPUB. The same import must still find the original shelf entry.
    return rawQuerySingle(
      '''SELECT b.* FROM tb_books b
      LEFT JOIN $syncRecordsTable r ON r.kind='book' AND r.local_id=b.id
      WHERE lower(b.file_md5)=? OR r.sync_id=?
      ORDER BY b.is_deleted ASC, b.id ASC LIMIT 1''',
      arguments: [md5.toLowerCase(), 'md5:${md5.toLowerCase()}'],
      mapper: Book.fromDb,
    );
  }

  Future<List<Book>> searchBooks(String keyword) async {
    final query = keyword.trim();
    if (query.isEmpty) {
      return const [];
    }

    return queryList(
      table,
      mapper: Book.fromDb,
      where: 'is_deleted = 0 AND (title LIKE ? OR author LIKE ?)',
      whereArgs: ['%$query%', '%$query%'],
      orderBy: 'update_time DESC',
    );
  }

  Future<List<Book>> selectBooksByIds(
    List<int> ids, {
    bool includeDeleted = false,
  }) async {
    if (ids.isEmpty) {
      return const [];
    }

    // SQLite caps host parameters at 999 by default. A 1000+ book shelf with
    // tag/reading-time filters would otherwise throw "too many SQL variables".
    const chunkSize = 500;
    final result = <Book>[];
    final where = includeDeleted ? '' : 'is_deleted = 0 AND ';
    for (var start = 0; start < ids.length; start += chunkSize) {
      final chunk = ids.sublist(
          start, math.min(start + chunkSize, ids.length));
      final placeholders = List.filled(chunk.length, '?').join(',');
      result.addAll(await rawQueryList(
        'SELECT * FROM $table WHERE $where id IN ($placeholders)',
        arguments: chunk,
        mapper: Book.fromDb,
      ));
    }
    return result;
  }

  Future<void> updateBookMd5(int bookId, String md5) {
    return update(
      table,
      {'file_md5': md5, 'update_time': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  Future<List<Book>> getBooksWithoutMd5() {
    return queryList(
      table,
      mapper: Book.fromDb,
      where: "is_deleted = 0 AND (file_md5 IS NULL OR file_md5 = '')",
      orderBy: 'update_time DESC',
    );
  }

  /// 仅更新轮次号（多刷功能专用）。
  /// 单独维护可避免其他代码路径用较早加载的 Book 实例整行覆盖，
  /// 导致轮次号被回退。
  Future<void> updateCurrentRound(int bookId, int round) {
    return update(
      table,
      {'current_round': round, 'update_time': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  /// 仅更新书籍备注/书评（支持 Markdown；传入空字符串即清空）。
  /// 同样单独维护，避免被较早加载的 Book 实例整行覆盖。
  Future<void> updateReview(int bookId, String? review) {
    return update(
      table,
      {'review': review ?? '', 'update_time': DateTime.now().toIso8601String()},
      where: 'id = ?',
      whereArgs: [bookId],
    );
  }

  /// 读取书籍备注/书评（未填写或字段为空时返回空字符串）
  Future<String> selectReview(int bookId) async {
    final value = await rawQuerySingle<String>(
      'SELECT review FROM $table WHERE id = ?',
      arguments: [bookId],
      mapper: (row) => row['review'] as String? ?? '',
    );
    return value ?? '';
  }
}

final bookDao = BookDao();
