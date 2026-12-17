import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/main.dart' show navigatorKey;
import 'package:anx_reader/models/book.dart';
import 'package:anx_reader/providers/calendar_reading.dart';
import 'package:anx_reader/utils/date/reading_duration_label.dart';
import 'package:anx_reader/widgets/common/async_skeleton_wrapper.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_base.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_metadata.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_registry.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// This month's reading overview and how it compares with last month.
class MonthlySummaryTile extends StatisticsDashboardTileBase {
  const MonthlySummaryTile();

  @override
  StatisticsDashboardTileMetadata get metadata {
    final context = navigatorKey.currentContext!;
    return StatisticsDashboardTileMetadata(
      type: StatisticsDashboardTileType.monthlySummary,
      title: ModuStrings.text(context, '本月阅读', 'This month'),
      description: ModuStrings.text(
        context,
        '本月累计阅读时长、阅读天数、读过的书和日均时长，并与上月对比。',
        'Reading time, active days, books and daily average for this month compared with last month.',
      ),
      columnSpan: 2,
      rowSpan: 2,
      icon: Icons.calendar_month_outlined,
    );
  }

  Map<DateTime, List<DayBookReading>> _mockData() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    return {
      today: [DayBookReading(book: Book.mock(), seconds: 1800)],
      DateTime(now.year, now.month, now.day - 1): [
        DayBookReading(book: Book.mock(), seconds: 1200),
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
        final scheme = theme.colorScheme;
        final now = DateTime.now();
        final monthStart = DateTime(now.year, now.month, 1);
        final nextMonthStart = DateTime(now.year, now.month + 1, 1);
        final prevMonthStart = DateTime(now.year, now.month - 1, 1);

        var monthTotal = 0;
        var prevTotal = 0;
        var bestDay = 0;
        var activeDays = 0;
        final bookIds = <int>{};
        for (final entry in data.entries) {
          final day = entry.key;
          final seconds =
              entry.value.fold<int>(0, (sum, item) => sum + item.seconds);
          if (!day.isBefore(monthStart) && day.isBefore(nextMonthStart)) {
            monthTotal += seconds;
            if (seconds > 0) {
              activeDays++;
              for (final item in entry.value) {
                bookIds.add(item.book.id);
              }
            }
            if (seconds > bestDay) bestDay = seconds;
          } else if (!day.isBefore(prevMonthStart) &&
              day.isBefore(monthStart)) {
            prevTotal += seconds;
          }
        }
        final avgSeconds =
            activeDays == 0 ? 0 : (monthTotal / activeDays).round();
        final bookCount = bookIds.length;

        final IconData trendIcon;
        final Color trendColor;
        final String trendText;
        if (prevTotal <= 0) {
          trendIcon = Icons.trending_flat;
          trendColor = scheme.onSurfaceVariant;
          trendText = monthTotal > 0
              ? ModuStrings.text(context, '上月无记录', 'No reading last month')
              : ModuStrings.text(
                  context, '本月还没有阅读', 'No reading this month yet');
        } else {
          final pct = ((monthTotal - prevTotal) * 100 / prevTotal).round();
          if (pct > 0) {
            trendIcon = Icons.trending_up;
            trendColor = scheme.primary;
            trendText = ModuStrings.text(
                context, '较上月 +$pct%', '+$pct% vs last month');
          } else if (pct < 0) {
            trendIcon = Icons.trending_down;
            trendColor = scheme.onSurfaceVariant;
            trendText = ModuStrings.text(
                context, '较上月 $pct%', '$pct% vs last month');
          } else {
            trendIcon = Icons.trending_flat;
            trendColor = scheme.onSurfaceVariant;
            trendText = ModuStrings.text(
                context, '与上月持平', 'Same as last month');
          }
        }

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Expanded(
                  child: Text(
                    ModuStrings.text(context, '本月阅读', 'This month'),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.titleSmall,
                  ),
                ),
                Icon(Icons.calendar_month_outlined,
                    size: 16, color: scheme.onSurfaceVariant),
              ],
            ),
            const SizedBox(height: 6),
            FittedBox(
              fit: BoxFit.scaleDown,
              alignment: Alignment.centerLeft,
              child: Text(
                readingDurationText(context, monthTotal),
                style: theme.textTheme.headlineSmall
                    ?.copyWith(fontWeight: FontWeight.bold),
              ),
            ),
            const SizedBox(height: 4),
            Text(
              ModuStrings.text(context, '阅读 $activeDays 天 · $bookCount 本',
                  '$activeDays days · $bookCount books'),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
            const SizedBox(height: 2),
            Text(
              ModuStrings.text(
                context,
                '日均 ${readingDurationText(context, avgSeconds, short: true)}',
                'Daily avg ${readingDurationText(context, avgSeconds, short: true)}',
              ),
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: theme.textTheme.bodySmall,
            ),
            const Spacer(),
            const SizedBox(height: 4),
            Row(
              children: [
                Icon(trendIcon, size: 14, color: trendColor),
                const SizedBox(width: 3),
                Expanded(
                  child: Text(
                    trendText,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: trendColor,
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
              ],
            ),
            if (bestDay > 0)
              Padding(
                padding: const EdgeInsets.only(top: 2),
                child: Text(
                  ModuStrings.text(
                    context,
                    '最佳一天 ${readingDurationText(context, bestDay, short: true)}',
                    'Best day ${readingDurationText(context, bestDay, short: true)}',
                  ),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall
                      ?.copyWith(color: scheme.onSurfaceVariant),
                ),
              ),
          ],
        );
      },
    );
  }
}
