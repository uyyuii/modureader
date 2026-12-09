import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/providers/heatmap_data.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

/// A month view of daily reading time.
///
/// The heatmap answers "how consistent am I over a year"; this answers "what
/// did this month look like", which is what most readers actually want when
/// they open the statistics tab. Both read the same aggregated seconds, so no
/// extra query or table is involved.
class ReadingFootprintCalendar extends ConsumerStatefulWidget {
  const ReadingFootprintCalendar({super.key});

  @override
  ConsumerState<ReadingFootprintCalendar> createState() =>
      _ReadingFootprintCalendarState();
}

class _ReadingFootprintCalendarState
    extends ConsumerState<ReadingFootprintCalendar> {
  late DateTime _month = DateTime(DateTime.now().year, DateTime.now().month);

  static const _weekdayLabels = ['一', '二', '三', '四', '五', '六', '日'];

  void _shiftMonth(int delta) {
    setState(() => _month = DateTime(_month.year, _month.month + delta));
  }

  String _duration(int seconds) {
    final hours = seconds ~/ 3600;
    final minutes = (seconds % 3600) ~/ 60;
    if (hours > 0) {
      return ModuStrings.text(context, '$hours 小时 $minutes 分', '${hours}h ${minutes}m');
    }
    if (minutes > 0) return ModuStrings.text(context, '$minutes 分钟', '$minutes min');
    if (seconds > 0) return ModuStrings.text(context, '不足 1 分钟', 'under 1 min');
    return ModuStrings.text(context, '未阅读', 'No reading');
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final async = ref.watch(heatmapDataProvider);
    final data = async.valueOrNull ?? const <DateTime, int>{};

    final daysInMonth = DateTime(_month.year, _month.month + 1, 0).day;
    final leadingBlanks = DateTime(_month.year, _month.month, 1).weekday - 1;
    final now = DateTime.now();

    var monthSeconds = 0;
    var readingDays = 0;
    final perDay = <int, int>{};
    for (var day = 1; day <= daysInMonth; day++) {
      final seconds = data[DateTime(_month.year, _month.month, day)] ?? 0;
      perDay[day] = seconds;
      monthSeconds += seconds;
      if (seconds > 0) readingDays++;
    }

    // Fixed thresholds beat a per-month maximum: a light month should not look
    // as intense as a heavy one just because it is the darkest cell present.
    Color cellColor(int seconds) {
      if (seconds <= 0) return scheme.surfaceContainerHighest.withValues(alpha: 0.35);
      if (seconds < 15 * 60) return scheme.primary.withValues(alpha: 0.18);
      if (seconds < 60 * 60) return scheme.primary.withValues(alpha: 0.38);
      if (seconds < 120 * 60) return scheme.primary.withValues(alpha: 0.62);
      return scheme.primary.withValues(alpha: 0.85);
    }

    Color textColor(int seconds) =>
        seconds >= 60 * 60 ? scheme.onPrimary : scheme.onSurface;

    return Card(
      margin: const EdgeInsets.symmetric(horizontal: 9, vertical: 6),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 8, 12, 12),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Row(children: [
              Text(
                ModuStrings.text(context, '阅读足迹', 'Reading footprint'),
                style: theme.textTheme.titleMedium,
              ),
              const Spacer(),
              IconButton(
                onPressed: () => _shiftMonth(-1),
                tooltip: ModuStrings.text(context, '上个月', 'Previous month'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_left),
              ),
              Text('${_month.year}/${_month.month}',
                  style: theme.textTheme.titleSmall),
              IconButton(
                onPressed: () => _shiftMonth(1),
                tooltip: ModuStrings.text(context, '下个月', 'Next month'),
                visualDensity: VisualDensity.compact,
                icon: const Icon(Icons.chevron_right),
              ),
            ]),
            const SizedBox(height: 4),
            Row(
              children: [
                for (final label in _weekdayLabels)
                  Expanded(
                    child: Center(
                      child: Text(label,
                          style: theme.textTheme.labelSmall
                              ?.copyWith(color: scheme.onSurfaceVariant)),
                    ),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            GridView.count(
              crossAxisCount: 7,
              shrinkWrap: true,
              physics: const NeverScrollableScrollPhysics(),
              childAspectRatio: 1.05,
              mainAxisSpacing: 4,
              crossAxisSpacing: 4,
              children: [
                for (var i = 0; i < leadingBlanks; i++) const SizedBox.shrink(),
                for (var day = 1; day <= daysInMonth; day++)
                  _DayCell(
                    day: day,
                    seconds: perDay[day] ?? 0,
                    isToday: _month.year == now.year &&
                        _month.month == now.month &&
                        day == now.day,
                    background: cellColor(perDay[day] ?? 0),
                    foreground: textColor(perDay[day] ?? 0),
                    outline: scheme.outline,
                    tooltip: _duration(perDay[day] ?? 0),
                  ),
              ],
            ),
            const SizedBox(height: 8),
            Text(
              ModuStrings.text(
                  context,
                  '本月阅读 $readingDays 天 · 共 ${_duration(monthSeconds)}',
                  '$readingDays days · ${_duration(monthSeconds)} this month'),
              style: theme.textTheme.bodySmall
                  ?.copyWith(color: scheme.onSurfaceVariant),
            ),
          ],
        ),
      ),
    );
  }
}

class _DayCell extends StatelessWidget {
  const _DayCell({
    required this.day,
    required this.seconds,
    required this.isToday,
    required this.background,
    required this.foreground,
    required this.outline,
    required this.tooltip,
  });

  final int day;
  final int seconds;
  final bool isToday;
  final Color background;
  final Color foreground;
  final Color outline;
  final String tooltip;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: '$day · $tooltip',
      child: DecoratedBox(
        decoration: BoxDecoration(
          color: background,
          borderRadius: BorderRadius.circular(6),
          border: isToday ? Border.all(color: outline, width: 1.2) : null,
        ),
        child: Center(
          child: Text(
            '$day',
            style: Theme.of(context).textTheme.labelMedium?.copyWith(
                  color: foreground,
                  fontWeight: isToday ? FontWeight.w700 : FontWeight.w400,
                ),
          ),
        ),
      ),
    );
  }
}
