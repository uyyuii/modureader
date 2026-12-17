import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/main.dart' show navigatorKey;
import 'package:anx_reader/models/book.dart';
import 'package:anx_reader/providers/calendar_reading.dart';
import 'package:anx_reader/utils/date/reading_duration_label.dart';
import 'package:anx_reader/widgets/bookshelf/book_cover.dart';
import 'package:anx_reader/widgets/common/async_skeleton_wrapper.dart';
import 'package:anx_reader/widgets/page_router/reader_cover_hero.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_base.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_metadata.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_registry.dart';
import 'package:anx_reader/widgets/statistic/reading_history_book_link.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// Today's reading: total time plus every book read today sorted by time.
class TodayReadingTile extends StatisticsDashboardTileBase {
  const TodayReadingTile();

  @override
  StatisticsDashboardTileMetadata get metadata {
    final context = navigatorKey.currentContext!;
    return StatisticsDashboardTileMetadata(
      type: StatisticsDashboardTileType.todayReading,
      title: ModuStrings.text(context, '今日阅读', 'Today'),
      description: ModuStrings.text(
        context,
        '显示今天的阅读总时长和每本书的阅读时长，按阅读时长从高到低排列。',
        "Today's total reading time and the time spent on each book, sorted by duration.",
      ),
      columnSpan: 4,
      rowSpan: 3,
      icon: Icons.today_outlined,
    );
  }

  @override
  bool get canFlip => false;

  @override
  Widget buildContent(BuildContext context, WidgetRef ref) {
    final asyncValue = ref.watch(calendarReadingProvider);
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final mock = <DateTime, List<DayBookReading>>{
      today: [
        DayBookReading(book: Book.mock(), seconds: 2400),
        DayBookReading(book: Book.mock(), seconds: 900),
      ],
    };

    return AsyncSkeletonWrapper<Map<DateTime, List<DayBookReading>>>(
      asyncValue: asyncValue,
      mock: mock,
      builder: (data, ready) {
        final books = data[today] ?? const <DayBookReading>[];
        final totalSeconds =
            books.fold<int>(0, (sum, entry) => sum + entry.seconds);
        final theme = Theme.of(context);
        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Text(
                  ModuStrings.text(context, '今日阅读', 'Today'),
                  style: theme.textTheme.titleSmall,
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: Text(
                    _dateLabel(context, now),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                  ),
                ),
                Text(
                  ModuStrings.text(
                      context, '共 ${books.length} 本', '${books.length} books'),
                  style: theme.textTheme.bodySmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 2),
            Row(
              crossAxisAlignment: CrossAxisAlignment.end,
              children: [
                Text(
                  readingDurationText(context, totalSeconds),
                  style: theme.textTheme.headlineSmall
                      ?.copyWith(fontWeight: FontWeight.bold),
                ),
                if (books.isNotEmpty) ...[
                  const SizedBox(width: 10),
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        ModuStrings.text(
                          context,
                          '读得最多：${books.first.book.title}',
                          'Most read: ${books.first.book.title}',
                        ),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodySmall,
                      ),
                    ),
                  ),
                ],
              ],
            ),
            const SizedBox(height: 6),
            Expanded(
              child: books.isEmpty
                  ? Center(
                      child: Text(
                        ModuStrings.text(context, '今天还没有阅读记录，打开一本书开始吧',
                            'No reading today yet. Open a book to get started.'),
                        textAlign: TextAlign.center,
                        style: theme.textTheme.bodySmall,
                      ),
                    )
                  : ListView.separated(
                      padding: EdgeInsets.zero,
                      itemCount: books.length,
                      separatorBuilder: (context, index) =>
                          const SizedBox(height: 5),
                      itemBuilder: (context, index) => _TodayBookRow(
                        entry: books[index],
                        totalSeconds: totalSeconds,
                      ),
                    ),
            ),
          ],
        );
      },
    );
  }

  String _dateLabel(BuildContext context, DateTime now) {
    const zh = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
    const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
    final index = (now.weekday - 1).clamp(0, 6);
    final weekday = ModuStrings.text(context, zh[index], en[index]);
    return ModuStrings.format(
      context,
      '{month}月{day}日 · {weekday}',
      '{month}/{day} · {weekday}',
      values: {'month': now.month, 'day': now.day, 'weekday': weekday},
    );
  }
}

class _TodayBookRow extends StatelessWidget {
  const _TodayBookRow({required this.entry, required this.totalSeconds});

  final DayBookReading entry;
  final int totalSeconds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final book = entry.book;
    final heroTag = 'today_reading_${book.id}';
    final share = totalSeconds <= 0
        ? 0.0
        : (entry.seconds / totalSeconds).clamp(0.0, 1.0).toDouble();
    return ReadingHistoryBookLink(
      book: book,
      heroTag: heroTag,
      child: Row(
        children: [
          Hero(
            tag: heroTag,
            transitionOnUserGestures: true,
            createRectTween: readerCoverRectTween,
            child: BookCover(book: book, width: 26, height: 36, radius: 4),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisSize: MainAxisSize.min,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        book.title,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.bodyMedium,
                      ),
                    ),
                    const SizedBox(width: 6),
                    Text(
                      readingDurationText(context, entry.seconds, short: true),
                      style: theme.textTheme.labelMedium
                          ?.copyWith(fontWeight: FontWeight.w600),
                    ),
                  ],
                ),
                const SizedBox(height: 3),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: share,
                    minHeight: 3,
                    backgroundColor: theme.colorScheme.surfaceContainerHighest,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
