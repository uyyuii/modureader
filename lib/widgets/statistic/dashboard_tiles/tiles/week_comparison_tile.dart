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

/// This week's reading with a day-by-day bar strip and a comparison against
/// the same point of last week.
class WeekComparisonTile extends StatisticsDashboardTileBase {
  const WeekComparisonTile();

  @override
  StatisticsDashboardTileMetadata get metadata {
    final context = navigatorKey.currentContext!;
    return StatisticsDashboardTileMetadata(
      type: StatisticsDashboardTileType.weekComparison,
      title: ModuStrings.text(context, '本周阅读', 'This week'),
      description: ModuStrings.text(
        context,
        '本周累计阅读时长、每天的阅读柱状图，以及和上周同期的对比。',
        'Reading time this week with daily bars and a comparison against the same point last week.',
      ),
      columnSpan: 2,
      rowSpan: 2,
      icon: Icons.date_range_outlined,
    );
  }

  Map<DateTime, List<DayBookReading>> _mockData() {
    final now = DateTime.now();
    final today = DateTime(now.year, now.month, now.day);
    final monday = DateTime(today.year, today.month, today.day - (today.weekday - 1));
    return {
      monday: [DayBookReading(book: Book.mock(), seconds: 1500)],
      DateTime(monday.year, monday.month, monday.day + 2): [
        DayBookReading(book: Book.mock(), seconds: 2100),
      ],
    };
  }

  int _secondsFor(Map<DateTime, List<DayBookReading>> data, DateTime day) {
    final books = data[day];
    if (books == null) return 0;
    return books.fold<int>(0, (sum, entry) => sum + entry.seconds);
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
        final today = DateTime(now.year, now.month, now.day);
        final monday = DateTime(
            today.year, today.month, today.day - (today.weekday - 1));
        final lastMonday = DateTime(monday.year, monday.month, monday.day - 7);

        final daySeconds = <int>[];
        for (var i = 0; i < 7; i++) {
          final day = DateTime(monday.year, monday.month, monday.day + i);
          daySeconds.add(_secondsFor(data, day));
        }
        var thisWeek = 0;
        var activeDays = 0;
        for (final seconds in daySeconds) {
          thisWeek += seconds;
          if (seconds > 0) activeDays++;
        }
        var lastPrefix = 0;
        for (var i = 0; i < today.weekday; i++) {
          final day = DateTime(
              lastMonday.year, lastMonday.month, lastMonday.day + i);
          lastPrefix += _secondsFor(data, day);
        }
        final maxDay =
            daySeconds.fold<int>(0, (best, value) => value > best ? value : best);

        final IconData trendIcon;
        final Color trendColor;
        final String trendText;
        if (lastPrefix <= 0) {
          trendIcon = Icons.trending_flat;
          trendColor = scheme.onSurfaceVariant;
          trendText = thisWeek > 0
              ? ModuStrings.text(
                  context, '上周同期无记录', 'No reading at this point last week')
              : ModuStrings.text(context, '本周还没有阅读', 'No reading this week yet');
        } else {
          final pct = ((thisWeek - lastPrefix) * 100 / lastPrefix).round();
          if (pct > 0) {
            trendIcon = Icons.trending_up;
            trendColor = scheme.primary;
            trendText = ModuStrings.text(
                context, '较上周同期 +$pct%', '+$pct% vs last week');
          } else if (pct < 0) {
            trendIcon = Icons.trending_down;
            trendColor = scheme.onSurfaceVariant;
            trendText = ModuStrings.text(
                context, '较上周同期 $pct%', '$pct% vs last week');
          } else {
            trendIcon = Icons.trending_flat;
            trendColor = scheme.onSurfaceVariant;
            trendText =
                ModuStrings.text(context, '与上周同期持平', 'Same as last week');
          }
        }

        const zhWeek = ['一', '二', '三', '四', '五', '六', '日'];
        const enWeek = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];

        return Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
                    Row(
                      children: [
                        Expanded(
                          child: Text(
                            ModuStrings.text(context, '本周阅读', 'This week'),
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: theme.textTheme.titleSmall,
                          ),
                        ),
                        Icon(Icons.date_range_outlined,
                            size: 16, color: scheme.onSurfaceVariant),
                      ],
                    ),
                    const SizedBox(height: 6),
                    FittedBox(
                      fit: BoxFit.scaleDown,
                      alignment: Alignment.centerLeft,
                      child: Text(
                        readingDurationText(context, thisWeek),
                        style: theme.textTheme.headlineSmall
                            ?.copyWith(fontWeight: FontWeight.bold),
                      ),
                    ),
                    const SizedBox(height: 2),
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
                    const SizedBox(height: 2),
                    Text(
                      ModuStrings.text(context, '已阅读 $activeDays 天', '$activeDays active days'),
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: theme.textTheme.bodySmall,
                    ),
                    const SizedBox(height: 4),
                    Expanded(
                      child: Row(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          for (var i = 0; i < 7; i++)
                            Expanded(
                              child: Padding(
                                padding: const EdgeInsets.symmetric(horizontal: 1.5),
                                child: Column(
                                  mainAxisAlignment: MainAxisAlignment.end,
                                  children: [
                                    Expanded(
                                      child: Align(
                                        alignment: Alignment.bottomCenter,
                                        child: FractionallySizedBox(
                                          heightFactor: maxDay <= 0
                                              ? 0.02
                                              : (daySeconds[i] / maxDay)
                                                  .clamp(0.03, 1.0)
                                                  .toDouble(),
                                          widthFactor: 1.0,
                                          alignment: Alignment.bottomCenter,
                                          child: DecoratedBox(
                                            decoration: BoxDecoration(
                                              color: daySeconds[i] > 0
                                                  ? (i == today.weekday - 1
                                                      ? scheme.primary
                                                      : scheme.primary.withValues(
                                                          alpha: 0.45))
                                                  : scheme.surfaceContainerHighest,
                                              borderRadius:
                                                  BorderRadius.circular(2),
                                            ),
                                          ),
                                        ),
                                      ),
                                    ),
                                    const SizedBox(height: 2),
                                    Text(
                                      ModuStrings.text(
                                          context, zhWeek[i], enWeek[i]),
                                      style: theme.textTheme.labelSmall?.copyWith(
                                        fontSize: 9,
                                        height: 1.0,
                                        color: i == today.weekday - 1
                                            ? scheme.primary
                                            : scheme.onSurfaceVariant,
                                        fontWeight: i == today.weekday - 1
                                            ? FontWeight.bold
                                            : FontWeight.w400,
                                      ),
                                    ),
                                  ],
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
