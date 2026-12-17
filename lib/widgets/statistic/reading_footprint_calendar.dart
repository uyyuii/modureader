import 'dart:math' as math;

import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/page/day_reading_page.dart';
import 'package:anx_reader/providers/calendar_reading.dart';
import 'package:anx_reader/providers/dashboard_tiles_provider.dart';
import 'package:anx_reader/utils/app_motion.dart';
import 'package:anx_reader/utils/date/reading_duration_label.dart';
import 'package:anx_reader/widgets/bookshelf/book_cover.dart';
import 'package:anx_reader/widgets/common/anx_segmented_button.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

enum FootprintCalendarView { week, month, year }

/// Daily reading footprint calendar.
///
/// Shows the books read on each day as tiny cover thumbnails whose size follows
/// the day cell: month cells are small, week cells are large and year cells are
/// miniature. Tapping a day opens [DayReadingPage] with that day's books sorted
/// by reading time.
class ReadingFootprintCalendar extends ConsumerStatefulWidget {
  const ReadingFootprintCalendar({
    super.key,
    this.initialView = FootprintCalendarView.month,
  });

  final FootprintCalendarView initialView;

  @override
  ConsumerState<ReadingFootprintCalendar> createState() =>
      _ReadingFootprintCalendarState();
}

class _ReadingFootprintCalendarState
    extends ConsumerState<ReadingFootprintCalendar> {
  late FootprintCalendarView _view = widget.initialView;
  late DateTime _anchor = _today();

  static DateTime _today() {
    final now = DateTime.now();
    return DateTime(now.year, now.month, now.day);
  }

  static const _zhWeekdayLong = ['周一', '周二', '周三', '周四', '周五', '周六', '周日'];
  static const _enWeekdayLong = ['Mon', 'Tue', 'Wed', 'Thu', 'Fri', 'Sat', 'Sun'];
  static const _zhWeekdayShort = ['一', '二', '三', '四', '五', '六', '日'];
  static const _enWeekdayShort = ['M', 'T', 'W', 'T', 'F', 'S', 'S'];
  static const _enMonths = [
    'Jan', 'Feb', 'Mar', 'Apr', 'May', 'Jun',
    'Jul', 'Aug', 'Sep', 'Oct', 'Nov', 'Dec',
  ];

  String _weekdayLong(int weekday) {
    final index = (weekday - 1).clamp(0, 6);
    return ModuStrings.text(
        context, _zhWeekdayLong[index], _enWeekdayLong[index]);
  }

  String _weekdayShort(int weekday) {
    final index = (weekday - 1).clamp(0, 6);
    return ModuStrings.text(
        context, _zhWeekdayShort[index], _enWeekdayShort[index]);
  }

  String _monthLabel(int year, int month) {
    return ModuStrings.text(context, '$year年$month月', '$year-${month.toString().padLeft(2, '0')}');
  }

  String _yearLabel(int year) {
    return ModuStrings.text(context, '$year年', '$year');
  }

  String _weekLabel(DateTime monday) {
    final sunday = DateTime(monday.year, monday.month, monday.day + 6);
    if (monday.month == sunday.month && monday.year == sunday.year) {
      return ModuStrings.text(
        context,
        '${monday.month}月${monday.day}日 – ${sunday.day}日',
        '${monday.month}/${monday.day} – ${sunday.day}',
      );
    }
    return ModuStrings.text(
      context,
      '${monday.month}月${monday.day}日 – ${sunday.month}月${sunday.day}日',
      '${monday.month}/${monday.day} – ${sunday.month}/${sunday.day}',
    );
  }

  String _periodLabel() {
    return switch (_view) {
      FootprintCalendarView.month => _monthLabel(_anchor.year, _anchor.month),
      FootprintCalendarView.week => _weekLabel(_weekStart(_anchor)),
      FootprintCalendarView.year => _yearLabel(_anchor.year),
    };
  }

  DateTime _weekStart(DateTime day) =>
      DateTime(day.year, day.month, day.day - (day.weekday - 1));

  void _shift(int delta) {
    setState(() {
      switch (_view) {
        case FootprintCalendarView.month:
          _anchor = DateTime(_anchor.year, _anchor.month + delta, 1);
        case FootprintCalendarView.week:
          _anchor =
              DateTime(_anchor.year, _anchor.month, _anchor.day + 7 * delta);
        case FootprintCalendarView.year:
          _anchor = DateTime(_anchor.year + delta, _anchor.month, 1);
      }
    });
  }

  void _openDay(DateTime day) {
    if (ref.read(dashboardTilesProvider).isEditing) return;
    Navigator.of(context).push(MotionCupertinoPageRoute<void>(
      builder: (_) => DayReadingPage(day: day),
    ));
  }

  Color _cellColor(ColorScheme scheme, int seconds) {
    if (seconds <= 0) {
      return scheme.surfaceContainerHighest.withValues(alpha: 0.35);
    }
    if (seconds < 15 * 60) return scheme.primary.withValues(alpha: 0.18);
    if (seconds < 60 * 60) return scheme.primary.withValues(alpha: 0.38);
    if (seconds < 120 * 60) return scheme.primary.withValues(alpha: 0.62);
    return scheme.primary.withValues(alpha: 0.85);
  }

  Color _foreground(ColorScheme scheme, int seconds) =>
      seconds >= 60 * 60 ? scheme.onPrimary : scheme.onSurface;

  int _secondsOf(Map<DateTime, List<DayBookReading>> data, DateTime day) {
    final books = data[day];
    if (books == null) return 0;
    return books.fold<int>(0, (sum, entry) => sum + entry.seconds);
  }

  String _tooltip(DateTime day, int seconds, int bookCount) {
    final duration = readingDurationText(context, seconds, short: true);
    if (seconds <= 0) return '${day.month}/${day.day} · $duration';
    return ModuStrings.format(
      context,
      '{month}/{day} · {duration} · {count} 本',
      '{month}/{day} · {duration} · {count} books',
      values: {
        'month': day.month,
        'day': day.day,
        'duration': duration,
        'count': bookCount,
      },
    );
  }

  ({int days, int seconds}) _rangeSummary(
    Map<DateTime, List<DayBookReading>> data,
    DateTime start,
    DateTime end,
  ) {
    var days = 0;
    var seconds = 0;
    for (final entry in data.entries) {
      if (entry.key.isBefore(start) || entry.key.isAfter(end)) continue;
      final daySeconds =
          entry.value.fold<int>(0, (sum, item) => sum + item.seconds);
      if (daySeconds > 0) {
        days++;
        seconds += daySeconds;
      }
    }
    return (days: days, seconds: seconds);
  }

  @override
  Widget build(BuildContext context) {
    final async = ref.watch(calendarReadingProvider);
    final data = async.valueOrNull;
    final range = _visibleRange();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        _buildHeader(context, data, range),
        const SizedBox(height: 4),
        Expanded(
          child: data != null
              ? _buildBody(context, data)
              : Center(
                  child: async.hasError
                      ? Padding(
                          padding: const EdgeInsets.all(12),
                          child: Text(
                            '${ModuStrings.text(context, '读取阅读记录失败', 'Failed to load reading records')}: ${async.error}',
                            maxLines: 3,
                            overflow: TextOverflow.ellipsis,
                            style: Theme.of(context).textTheme.bodySmall,
                          ),
                        )
                      : const EinkStaticIndicator(
                          child: SizedBox(
                            width: 24,
                            height: 24,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          ),
                        ),
                ),
        ),
      ],
    );
  }

  ({DateTime start, DateTime end}) _weekRange(DateTime monday) => (
        start: monday,
        end: DateTime(monday.year, monday.month, monday.day + 6),
      );

  ({DateTime start, DateTime end}) _visibleRange() {
    return switch (_view) {
      FootprintCalendarView.month => (
          start: DateTime(_anchor.year, _anchor.month, 1),
          end: DateTime(_anchor.year, _anchor.month + 1, 0),
        ),
      FootprintCalendarView.week => _weekRange(_weekStart(_anchor)),
      FootprintCalendarView.year => (
          start: DateTime(_anchor.year, 1, 1),
          end: DateTime(_anchor.year, 12, 31),
        ),
    };
  }

  Widget _buildHeader(
    BuildContext context,
    Map<DateTime, List<DayBookReading>>? data,
    ({DateTime start, DateTime end}) range,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final summary = data == null
        ? null
        : _rangeSummary(data, range.start, range.end);
    final summaryText = summary == null
        ? ''
        : ModuStrings.format(
            context,
            '阅读 {days} 天 · {duration}',
            '{days} days · {duration}',
            values: {
              'days': summary.days,
              'duration':
                  readingDurationText(context, summary.seconds, short: true),
            },
          );

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(
              child: Text(
                ModuStrings.text(context, '阅读足迹', 'Reading footprint'),
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.titleSmall,
              ),
            ),
            AnxSegmentedButton<FootprintCalendarView>(
              segments: [
                SegmentButtonItem(
                  value: FootprintCalendarView.week,
                  label: ModuStrings.text(context, '周', 'Week'),
                  labelStyle: theme.textTheme.labelSmall,
                ),
                SegmentButtonItem(
                  value: FootprintCalendarView.month,
                  label: ModuStrings.text(context, '月', 'Month'),
                  labelStyle: theme.textTheme.labelSmall,
                ),
                SegmentButtonItem(
                  value: FootprintCalendarView.year,
                  label: ModuStrings.text(context, '年', 'Year'),
                  labelStyle: theme.textTheme.labelSmall,
                ),
              ],
              selected: {_view},
              showSelectedIcon: false,
              style: const ButtonStyle(
                visualDensity: VisualDensity.compact,
                tapTargetSize: MaterialTapTargetSize.shrinkWrap,
                padding: WidgetStatePropertyAll(
                    EdgeInsets.symmetric(horizontal: 8)),
                minimumSize: WidgetStatePropertyAll(Size(0, 28)),
              ),
              onSelectionChanged: (selection) {
                if (selection.isEmpty) return;
                setState(() => _view = selection.first);
              },
            ),
          ],
        ),
        const SizedBox(height: 2),
        Row(
          children: [
            _NavButton(
              icon: Icons.chevron_left,
              tooltip: ModuStrings.text(context, '上一页', 'Previous'),
              onPressed: () => _shift(-1),
            ),
            Text(_periodLabel(), style: theme.textTheme.titleSmall),
            _NavButton(
              icon: Icons.chevron_right,
              tooltip: ModuStrings.text(context, '下一页', 'Next'),
              onPressed: () => _shift(1),
            ),
            const SizedBox(width: 4),
            Expanded(
              child: Text(
                summaryText,
                textAlign: TextAlign.end,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall
                    ?.copyWith(color: scheme.onSurfaceVariant),
              ),
            ),
          ],
        ),
      ],
    );
  }

  Widget _buildBody(
    BuildContext context,
    Map<DateTime, List<DayBookReading>> data,
  ) {
    return switch (_view) {
      FootprintCalendarView.month => _buildMonthView(context, data),
      FootprintCalendarView.week => _buildWeekView(context, data),
      FootprintCalendarView.year => _buildYearView(context, data),
    };
  }

  Widget _buildMonthView(
    BuildContext context,
    Map<DateTime, List<DayBookReading>> data,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final year = _anchor.year;
    final month = _anchor.month;
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final leading = DateTime(year, month, 1).weekday - 1;
    final rows = ((leading + daysInMonth) / 7).ceil();
    final today = _today();

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        Row(
          children: [
            for (var i = 0; i < 7; i++)
              Expanded(
                child: Center(
                  child: Text(
                    _weekdayShort(i + 1),
                    style: theme.textTheme.labelSmall?.copyWith(
                      color: scheme.onSurfaceVariant,
                      fontSize: 10,
                    ),
                  ),
                ),
              ),
          ],
        ),
        const SizedBox(height: 2),
        Expanded(
          child: LayoutBuilder(
            builder: (context, constraints) {
              const gap = 3.0;
              final cellW = (constraints.maxWidth - gap * 6) / 7;
              final availableH = constraints.maxHeight;
              final cellH = math.min(
                (availableH - gap * (rows - 1)) / rows,
                cellW * 1.5,
              );
              if (cellW <= 0 || cellH <= 0) return const SizedBox.shrink();
              final gridH = cellH * rows + gap * (rows - 1);
              return Center(
                child: SizedBox(
                  height: gridH,
                  child: Column(
                    children: [
                      for (var row = 0; row < rows; row++)
                        Padding(
                          padding: EdgeInsets.only(
                              bottom: row == rows - 1 ? 0 : gap),
                          child: SizedBox(
                            height: cellH,
                            child: Row(
                              children: [
                                for (var col = 0; col < 7; col++) ...[
                                  if (col > 0) const SizedBox(width: gap),
                                  SizedBox(
                                    width: cellW,
                                    child: _buildMonthCell(
                                      context,
                                      data,
                                      row * 7 + col - leading,
                                      daysInMonth,
                                      year,
                                      month,
                                      today,
                                      cellW,
                                      cellH,
                                    ),
                                  ),
                                ],
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              );
            },
          ),
        ),
      ],
    );
  }

  Widget _buildMonthCell(
    BuildContext context,
    Map<DateTime, List<DayBookReading>> data,
    int index,
    int daysInMonth,
    int year,
    int month,
    DateTime today,
    double cellW,
    double cellH,
  ) {
    if (index < 0 || index >= daysInMonth) return const SizedBox.shrink();
    final day = DateTime(year, month, index + 1);
    final books = data[day] ?? const <DayBookReading>[];
    final seconds = _secondsOf(data, day);
    final scheme = Theme.of(context).colorScheme;
    final isToday = day == today;
    final background = _cellColor(scheme, seconds);
    final foreground = _foreground(scheme, seconds);
    final showCovers = cellW >= 24 && cellH >= 26;
    final dayFontSize = (cellW * 0.27).clamp(8.0, 12.0).toDouble();

    return Tooltip(
      message: _tooltip(day, seconds, books.length),
      waitDuration: const Duration(milliseconds: 400),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openDay(day),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(math.min(6.0, cellW * 0.16)),
            border: isToday ? Border.all(color: scheme.primary, width: 1.2) : null,
          ),
          child: Padding(
            padding: EdgeInsets.all(cellW * 0.07),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  '${index + 1}',
                  style: TextStyle(
                    fontSize: dayFontSize,
                    height: 1.05,
                    fontWeight: isToday ? FontWeight.w700 : FontWeight.w500,
                    color: foreground,
                  ),
                ),
                if (showCovers && books.isNotEmpty)
                  Expanded(
                    child: Padding(
                      padding: const EdgeInsets.only(top: 2),
                      child: LayoutBuilder(
                        builder: (context, c) {
                          final thumbH = math.min(
                            c.maxHeight,
                            math.max(8.0, cellW * 0.34 * 1.38),
                          );
                          final thumbW = thumbH / 1.38;
                          final perRow = math.max(
                            1,
                            ((c.maxWidth + 1) / (thumbW + 1)).floor(),
                          );
                          final shown =
                              books.take(math.min(perRow, 4)).toList();
                          return Align(
                            alignment: Alignment.topLeft,
                            child: Row(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                for (final entry in shown)
                                  Padding(
                                    padding: const EdgeInsets.only(right: 1),
                                    child: BookCover(
                                      book: entry.book,
                                      width: thumbW,
                                      height: thumbH,
                                      radius: 1.5,
                                    ),
                                  ),
                              ],
                            ),
                          );
                        },
                      ),
                    ),
                  )
                else
                  const Spacer(),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildWeekView(
    BuildContext context,
    Map<DateTime, List<DayBookReading>> data,
  ) {
    final monday = _weekStart(_anchor);
    final today = _today();
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 6.0;
        final cardW =
            math.max(96.0, (constraints.maxWidth - gap * 6) / 7);
        final cardH = constraints.maxHeight;
        return SingleChildScrollView(
          scrollDirection: Axis.horizontal,
          child: SizedBox(
            height: cardH,
            child: Row(
              children: [
                for (var i = 0; i < 7; i++) ...[
                  if (i > 0) const SizedBox(width: gap),
                  SizedBox(
                    width: cardW,
                    child: _buildWeekCard(
                      context,
                      data,
                      DateTime(monday.year, monday.month, monday.day + i),
                      today,
                      cardW,
                    ),
                  ),
                ],
              ],
            ),
          ),
        );
      },
    );
  }

  Widget _buildWeekCard(
    BuildContext context,
    Map<DateTime, List<DayBookReading>> data,
    DateTime day,
    DateTime today,
    double cardW,
  ) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final books = data[day] ?? const <DayBookReading>[];
    final seconds = _secondsOf(data, day);
    final isToday = day == today;
    final background = _cellColor(scheme, seconds);
    final foreground = _foreground(scheme, seconds);
    final coverW = ((cardW - 16 - 8) / 3).clamp(18.0, 48.0).toDouble();
    final coverH = coverW * 1.38;

    return Tooltip(
      message: _tooltip(day, seconds, books.length),
      waitDuration: const Duration(milliseconds: 400),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openDay(day),
        child: DecoratedBox(
          decoration: BoxDecoration(
            color: background,
            borderRadius: BorderRadius.circular(10),
            border: isToday
                ? Border.all(color: scheme.primary, width: 1.5)
                : null,
          ),
          child: Padding(
            padding: const EdgeInsets.all(8),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(
                      child: Text(
                        _weekdayLong(day.weekday),
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: theme.textTheme.labelSmall?.copyWith(
                          color: foreground.withValues(alpha: 0.8),
                        ),
                      ),
                    ),
                    Text(
                      '${day.day}',
                      style: theme.textTheme.titleSmall?.copyWith(
                        fontWeight: FontWeight.bold,
                        color: foreground,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 2),
                Text(
                  seconds > 0
                      ? readingDurationText(context, seconds, short: true)
                      : ModuStrings.text(context, '未阅读', 'No reading'),
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: theme.textTheme.labelSmall?.copyWith(
                    color: foreground,
                    fontWeight: FontWeight.w600,
                  ),
                ),
                const SizedBox(height: 6),
                Expanded(
                  child: books.isEmpty
                      ? const SizedBox.shrink()
                      : SingleChildScrollView(
                          child: Wrap(
                            spacing: 4,
                            runSpacing: 4,
                            children: [
                              for (final entry in books)
                                BookCover(
                                  book: entry.book,
                                  width: coverW,
                                  height: coverH,
                                  radius: 3,
                                ),
                            ],
                          ),
                        ),
                ),
              ],
            ),
          ),
        ),
      ),
    );
  }

  Widget _buildYearView(
    BuildContext context,
    Map<DateTime, List<DayBookReading>> data,
  ) {
    final year = _anchor.year;
    final today = _today();
    return LayoutBuilder(
      builder: (context, constraints) {
        const gap = 8.0;
        final cols = constraints.maxWidth >= 420 ? 4 : 3;
        final rows = (12 / cols).ceil();
        final monthW = (constraints.maxWidth - gap * (cols - 1)) / cols;
        final monthH = (constraints.maxHeight - gap * (rows - 1)) / rows;
        if (monthW <= 0 || monthH <= 0) return const SizedBox.shrink();
        return Column(
          children: [
            for (var r = 0; r < rows; r++) ...[
              if (r > 0) const SizedBox(height: gap),
              SizedBox(
                height: monthH,
                child: Row(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (var c = 0; c < cols; c++) ...[
                      if (c > 0) const SizedBox(width: gap),
                      SizedBox(
                        width: monthW,
                        child: _buildMiniMonth(
                          context,
                          data,
                          year,
                          r * cols + c + 1,
                          today,
                          monthW,
                          monthH,
                        ),
                      ),
                    ],
                  ],
                ),
              ),
            ],
          ],
        );
      },
    );
  }

  Widget _buildMiniMonth(
    BuildContext context,
    Map<DateTime, List<DayBookReading>> data,
    int year,
    int month,
    DateTime today,
    double monthW,
    double monthH,
  ) {
    if (month < 1 || month > 12) return const SizedBox.shrink();
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final daysInMonth = DateTime(year, month + 1, 0).day;
    final leading = DateTime(year, month, 1).weekday - 1;
    final rows = ((leading + daysInMonth) / 7).ceil();
    const labelH = 12.0;
    const gap = 1.5;
    final cellSize = math.min(
      (monthW - gap * 6) / 7,
      (monthH - labelH - 2 - gap * 5) / 6,
    );
    final label = ModuStrings.text(
      context,
      '$month月',
      _enMonths[month - 1],
    );
    if (cellSize < 3) {
      return Align(
        alignment: Alignment.topLeft,
        child: Text(
          label,
          style: theme.textTheme.labelSmall
              ?.copyWith(fontSize: 9, color: scheme.onSurfaceVariant),
        ),
      );
    }
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          label,
          style: theme.textTheme.labelSmall?.copyWith(
            fontSize: 9,
            height: 1.0,
            color: scheme.onSurfaceVariant,
          ),
        ),
        const SizedBox(height: 2),
        for (var r = 0; r < rows; r++)
          Padding(
            padding: EdgeInsets.only(bottom: r == rows - 1 ? 0 : gap),
            child: Row(
              children: [
                for (var c = 0; c < 7; c++) ...[
                  if (c > 0) const SizedBox(width: gap),
                  SizedBox(
                    width: cellSize,
                    height: cellSize,
                    child: _buildYearCell(
                      context,
                      data,
                      r * 7 + c - leading,
                      daysInMonth,
                      year,
                      month,
                      today,
                      cellSize,
                    ),
                  ),
                ],
              ],
            ),
          ),
      ],
    );
  }

  Widget _buildYearCell(
    BuildContext context,
    Map<DateTime, List<DayBookReading>> data,
    int index,
    int daysInMonth,
    int year,
    int month,
    DateTime today,
    double size,
  ) {
    if (index < 0 || index >= daysInMonth) return const SizedBox.shrink();
    final day = DateTime(year, month, index + 1);
    final books = data[day] ?? const <DayBookReading>[];
    final seconds = _secondsOf(data, day);
    final scheme = Theme.of(context).colorScheme;
    final isToday = day == today;
    final Widget content;
    if (books.isNotEmpty) {
      content = BookCover(
        book: books.first.book,
        width: size * 0.74,
        height: size,
        radius: 1,
      );
    } else {
      content = DecoratedBox(
        decoration: BoxDecoration(
          color: scheme.surfaceContainerHighest.withValues(alpha: 0.4),
          borderRadius: BorderRadius.circular(1.5),
        ),
      );
    }
    return Tooltip(
      message: _tooltip(day, seconds, books.length),
      waitDuration: const Duration(milliseconds: 500),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => _openDay(day),
        child: Container(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(2),
            border: isToday ? Border.all(color: scheme.primary, width: 1) : null,
          ),
          alignment: Alignment.center,
          child: content,
        ),
      ),
    );
  }
}

class _NavButton extends StatelessWidget {
  const _NavButton({
    required this.icon,
    required this.tooltip,
    required this.onPressed,
  });

  final IconData icon;
  final String tooltip;
  final VoidCallback onPressed;

  @override
  Widget build(BuildContext context) {
    return IconButton(
      onPressed: onPressed,
      tooltip: tooltip,
      icon: Icon(icon, size: 18),
      padding: EdgeInsets.zero,
      constraints: const BoxConstraints(minWidth: 26, minHeight: 26),
      visualDensity: VisualDensity.compact,
      style: IconButton.styleFrom(
        tapTargetSize: MaterialTapTargetSize.shrinkWrap,
      ),
    );
  }
}
