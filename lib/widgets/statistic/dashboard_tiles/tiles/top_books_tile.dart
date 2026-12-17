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

class _BookTotal {
  _BookTotal(this.book, this.seconds);

  final Book book;
  int seconds;
}

/// All-time reading time ranking (top three books).
class TopBooksTile extends StatisticsDashboardTileBase {
  const TopBooksTile();

  @override
  StatisticsDashboardTileMetadata get metadata {
    final context = navigatorKey.currentContext!;
    return StatisticsDashboardTileMetadata(
      type: StatisticsDashboardTileType.topBooksAllTime,
      title: ModuStrings.text(context, '阅读时长排行', 'Most read books'),
      description: ModuStrings.text(
        context,
        '按累计阅读时长排列的前三本书，点击可打开书籍。',
        'Your top three books by all-time reading time. Tap a book to open it.',
      ),
      columnSpan: 4,
      rowSpan: 2,
      icon: Icons.leaderboard_outlined,
    );
  }

  Map<DateTime, List<DayBookReading>> _mockData() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final mock = Book.mock();
    return {
      today: [
        DayBookReading(book: mock.copyWith(id: 1, title: 'Book A'), seconds: 3600),
        DayBookReading(book: mock.copyWith(id: 2, title: 'Book B'), seconds: 1800),
        DayBookReading(book: mock.copyWith(id: 3, title: 'Book C'), seconds: 600),
      ],
    };
  }

  @override
  Widget buildContent(BuildContext context, WidgetRef ref) {
    final asyncValue = ref.watch(calendarReadingProvider);
    return AsyncSkeletonWrapper<Map<DateTime, List<DayBookReading>>>(
      asyncValue: asyncValue,
      mock: _mockData(),
      builder: (data, ready) {
        final theme = Theme.of(context);
        final totals = <int, _BookTotal>{};
        for (final list in data.values) {
          for (final entry in list) {
            final existing = totals[entry.book.id];
            if (existing == null) {
              totals[entry.book.id] = _BookTotal(entry.book, entry.seconds);
            } else {
              existing.seconds += entry.seconds;
            }
          }
        }
        final ranked = totals.values.toList()
          ..sort((a, b) => b.seconds.compareTo(a.seconds));
        final top = ranked.take(3).toList();
        final maxSeconds = top.isEmpty ? 0 : top.first.seconds;

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    ModuStrings.text(context, '阅读时长排行', 'Most read books'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                Text(
                  ModuStrings.text(context, '累计', 'All time'),
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: theme.colorScheme.onSurfaceVariant),
                ),
              ],
            ),
            const SizedBox(height: 4),
            Expanded(
              child: top.isEmpty
                  ? Center(
                      child: Text(
                        ModuStrings.text(
                            context, '还没有阅读记录', 'No reading history yet'),
                        style: theme.textTheme.bodySmall,
                      ),
                    )
                  : Column(
                      children: [
                        for (var i = 0; i < top.length; i++)
                          Expanded(
                            child: Padding(
                              padding: const EdgeInsets.symmetric(vertical: 2),
                              child: _TopBookRow(
                                rank: i + 1,
                                entry: top[i],
                                maxSeconds: maxSeconds,
                              ),
                            ),
                          ),
                      ],
                    ),
            ),
          ],
        );
      },
    );
  }
}

class _TopBookRow extends StatelessWidget {
  const _TopBookRow({
    required this.rank,
    required this.entry,
    required this.maxSeconds,
  });

  final int rank;
  final _BookTotal entry;
  final int maxSeconds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final book = entry.book;
    final heroTag = 'top_books_all_time_${book.id}';
    final share = maxSeconds <= 0
        ? 0.0
        : (entry.seconds / maxSeconds).clamp(0.0, 1.0).toDouble();
    return ReadingHistoryBookLink(
      book: book,
      heroTag: heroTag,
      child: Row(
        children: [
          SizedBox(
            width: 16,
            child: Text(
              '$rank',
              style: theme.textTheme.labelMedium?.copyWith(
                fontWeight: FontWeight.bold,
                color: rank == 1 ? scheme.primary : scheme.onSurfaceVariant,
              ),
            ),
          ),
          Hero(
            tag: heroTag,
            transitionOnUserGestures: true,
            createRectTween: readerCoverRectTween,
            child: BookCover(book: book, width: 24, height: 33, radius: 4),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              mainAxisAlignment: MainAxisAlignment.center,
              children: [
                Text(
                  book.title,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.bodyMedium,
                ),
                const SizedBox(height: 3),
                ClipRRect(
                  borderRadius: BorderRadius.circular(3),
                  child: LinearProgressIndicator(
                    value: share,
                    minHeight: 3,
                    backgroundColor: scheme.surfaceContainerHighest,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          Text(
            readingDurationText(context, entry.seconds, short: true),
            style: theme.textTheme.labelMedium
                ?.copyWith(fontWeight: FontWeight.w600),
          ),
        ],
      ),
    );
  }
}
