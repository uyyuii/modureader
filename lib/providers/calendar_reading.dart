import 'package:anx_reader/dao/reading_time.dart';
import 'package:anx_reader/models/book.dart';
import 'package:anx_reader/providers/reading_data_revision.dart';
import 'package:anx_reader/providers/sync_database_revision.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class DayBookReading {
  const DayBookReading({required this.book, required this.seconds});

  final Book book;
  final int seconds;
}

/// Every day that has reading records, with that day's books sorted by the
/// reading time (highest first). Shared by the calendar and the summary cards
/// so they never issue separate queries.
final calendarReadingProvider =
    FutureProvider<Map<DateTime, List<DayBookReading>>>((ref) async {
  ref.watch(readingDataRevisionProvider);
  ref.watch(syncDatabaseRevisionProvider);
  final raw = await readingTimeDao.selectDailyBookReadingTimes();
  return {
    for (final entry in raw.entries)
      entry.key: [
        for (final item in entry.value)
          DayBookReading(book: item.keys.first, seconds: item.values.first),
      ],
  };
});

/// One day's books sorted by reading time (highest first).
final dayReadingProvider = FutureProvider.autoDispose
    .family<List<DayBookReading>, DateTime>((ref, day) async {
  ref.watch(readingDataRevisionProvider);
  ref.watch(syncDatabaseRevisionProvider);
  final normalized = DateTime(day.year, day.month, day.day);
  final raw = await readingTimeDao.selectBookReadingTimeOfDay(normalized);
  final list = [
    for (final item in raw)
      DayBookReading(book: item.keys.first, seconds: item.values.first),
  ];
  list.sort((a, b) => b.seconds.compareTo(a.seconds));
  return list;
});
