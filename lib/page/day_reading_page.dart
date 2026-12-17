import 'package:anx_reader/l10n/generated/L10n.dart';
import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/providers/calendar_reading.dart';
import 'package:anx_reader/utils/app_motion.dart';
import 'package:anx_reader/utils/date/reading_duration_label.dart';
import 'package:anx_reader/widgets/bookshelf/book_cover.dart';
import 'package:anx_reader/widgets/common/container/filled_container.dart';
import 'package:anx_reader/widgets/page_router/reader_cover_hero.dart';
import 'package:anx_reader/widgets/statistic/reading_history_book_link.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

String _weekdayLabel(BuildContext context, int weekday) {
  const zh = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  const en = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  final index = (weekday - 1).clamp(0, 6);
  return ModuStrings.text(context, zh[index], en[index]);
}

String _dayTitle(BuildContext context, DateTime day) {
  final date = ModuStrings.format(
    context,
    '{year}年{month}月{day}日',
    '{year}-{month}-{day}',
    values: {'year': day.year, 'month': day.month, 'day': day.day},
  );
  return '$date · ${_weekdayLabel(context, day.weekday)}';
}

/// Reading details for a single day, sorted by reading time (highest first).
class DayReadingPage extends ConsumerWidget {
  const DayReadingPage({super.key, required this.day});

  final DateTime day;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final normalized = DateTime(day.year, day.month, day.day);
    final async = ref.watch(dayReadingProvider(normalized));
    return Scaffold(
      appBar: AppBar(
        title: Text(_dayTitle(context, normalized)),
        centerTitle: false,
      ),
      body: SafeArea(
        child: async.when(
          data: (books) => _DayReadingBody(books: books),
          loading: () => const Center(
            child: EinkStaticIndicator(child: CircularProgressIndicator()),
          ),
          error: (error, stack) => Center(
            child: Padding(
              padding: const EdgeInsets.all(24),
              child: Text('${L10n.of(context).commonError}: $error'),
            ),
          ),
        ),
      ),
    );
  }
}

class _DayReadingBody extends StatelessWidget {
  const _DayReadingBody({required this.books});

  final List<DayBookReading> books;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final totalSeconds =
        books.fold<int>(0, (sum, entry) => sum + entry.seconds);
    return ListView(
      padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
      children: [
        FilledContainer(
          fill: true,
          radius: 16,
          padding: const EdgeInsets.all(16),
          margin: const EdgeInsets.only(bottom: 12),
          child: Row(
            children: [
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      ModuStrings.text(context, '当日阅读时长', 'Reading time'),
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        readingDurationText(context, totalSeconds),
                        style: theme.textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 12),
              Column(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Text(
                    ModuStrings.text(
                        context, '${books.length} 本', '${books.length} books'),
                    style: theme.textTheme.titleMedium,
                  ),
                  const SizedBox(height: 2),
                  Text(
                    ModuStrings.text(context, '按时长排序', 'Sorted by time'),
                    style: theme.textTheme.labelSmall
                        ?.copyWith(color: scheme.onSurfaceVariant),
                  ),
                ],
              ),
            ],
          ),
        ),
        if (books.isEmpty)
          Padding(
            padding: const EdgeInsets.only(top: 80),
            child: Column(
              children: [
                Icon(Icons.menu_book_outlined, size: 48, color: scheme.outline),
                const SizedBox(height: 12),
                Text(
                  ModuStrings.text(context, '这一天没有阅读记录',
                      'No reading records on this day'),
                  style: theme.textTheme.bodyMedium,
                ),
              ],
            ),
          )
        else
          for (final entry in books)
            _DayBookItem(entry: entry, totalSeconds: totalSeconds),
      ],
    );
  }
}

class _DayBookItem extends StatelessWidget {
  const _DayBookItem({required this.entry, required this.totalSeconds});

  final DayBookReading entry;
  final int totalSeconds;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final book = entry.book;
    final heroTag = 'day_reading_${book.id}';
    final share = totalSeconds <= 0
        ? 0.0
        : (entry.seconds / totalSeconds).clamp(0.0, 1.0).toDouble();
    return ReadingHistoryBookLink(
      book: book,
      heroTag: heroTag,
      child: FilledContainer(
        margin: const EdgeInsets.only(bottom: 10),
        padding: const EdgeInsets.all(10),
        radius: 14,
        child: Row(
          children: [
            Hero(
              tag: heroTag,
              transitionOnUserGestures: true,
              createRectTween: readerCoverRectTween,
              child: BookCover(book: book, width: 64, height: 92, radius: 10),
            ),
            const SizedBox(width: 12),
            Expanded(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    book.title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleMedium
                        ?.copyWith(fontWeight: FontWeight.bold),
                  ),
                  if (book.isDeleted)
                    Text(L10n.of(context).bookDeleted,
                        style: theme.textTheme.labelSmall),
                  const SizedBox(height: 4),
                  Text(
                    book.author,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.bodySmall
                        ?.copyWith(color: Colors.grey),
                  ),
                  const SizedBox(height: 8),
                  Row(
                    children: [
                      Expanded(
                        child: ClipRRect(
                          borderRadius: BorderRadius.circular(4),
                          child: LinearProgressIndicator(
                            value: share,
                            minHeight: 6,
                            backgroundColor:
                                theme.colorScheme.surfaceContainerHighest,
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Text(
                        readingDurationText(context, entry.seconds),
                        style: theme.textTheme.titleSmall
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
