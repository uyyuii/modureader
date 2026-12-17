import 'package:anx_reader/enums/chart_mode.dart';
import 'package:anx_reader/l10n/generated/L10n.dart';
import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/main.dart' show navigatorKey;
import 'package:anx_reader/models/statistic_data_model.dart';
import 'package:anx_reader/providers/statistic_data.dart';
import 'package:anx_reader/utils/app_motion.dart';
import 'package:anx_reader/utils/date/week_of_year.dart';
import 'package:anx_reader/widgets/common/anx_segmented_button.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_base.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_metadata.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_registry.dart';
import 'package:anx_reader/widgets/statistic/heatmap_chart.dart';
import 'package:anx_reader/widgets/statistic/statistic_chart.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:icons_plus/icons_plus.dart';

/// Reading time chart (week / month / year bars and the all-time heatmap),
/// exposed as a dashboard tile so it can be reordered, removed and re-added
/// like every other history card.
class ReadingChartTile extends StatisticsDashboardTileBase {
  const ReadingChartTile();

  @override
  StatisticsDashboardTileMetadata get metadata {
    final context = navigatorKey.currentContext!;
    return StatisticsDashboardTileMetadata(
      type: StatisticsDashboardTileType.readingChart,
      title: ModuStrings.text(context, '阅读统计', 'Reading chart'),
      description: ModuStrings.text(
        context,
        '按周、月、年查看阅读时长柱状图，或切换到全部查看全年热力图；点击柱子可按该时段筛选下方书籍列表。',
        'Reading time bars by week, month or year, or a full-year heatmap. Tap a bar to filter the book list below.',
      ),
      columnSpan: 4,
      rowSpan: 4,
      icon: Icons.bar_chart_rounded,
    );
  }

  @override
  bool get canFlip => false;

  void _changeDate(
    WidgetRef ref,
    bool isPlus,
    ChartMode currentMode,
    DateTime currentDate,
  ) {
    DateTime newDate = currentDate;
    switch (currentMode) {
      case ChartMode.week:
        newDate = isPlus
            ? currentDate.add(const Duration(days: 7))
            : currentDate.subtract(const Duration(days: 7));
      case ChartMode.month:
        newDate = DateTime(currentDate.year,
            isPlus ? currentDate.month + 1 : currentDate.month - 1);
      case ChartMode.year:
        newDate = DateTime(
            isPlus ? currentDate.year + 1 : currentDate.year - 1,
            currentDate.month);
      case ChartMode.heatmap:
        return;
    }
    if (newDate.isAfter(DateTime.now())) {
      newDate = DateTime.now();
    } else if (newDate.isBefore(DateTime(2024))) {
      return;
    }
    ref.read(statisticDataProvider.notifier).setDate(newDate);
  }

  Widget _barChart(
    BuildContext context,
    WidgetRef ref,
    StatisticDataModel data,
  ) {
    return Column(
      children: [
        Row(
          children: [
            IconButton(
              onPressed: () => _changeDate(ref, false, data.mode, data.date),
              icon: const Icon(EvaIcons.arrow_ios_back_outline),
              visualDensity: VisualDensity.compact,
            ),
            const Spacer(),
            TextButton(
              onPressed: () async {
                final newDate = await showDatePicker(
                  context: context,
                  initialEntryMode: DatePickerEntryMode.calendarOnly,
                  firstDate: DateTime(2024),
                  lastDate: DateTime.now(),
                  initialDate: data.date.isAfter(DateTime.now())
                      ? DateTime.now()
                      : data.date,
                );
                if (newDate != null) {
                  ref.read(statisticDataProvider.notifier).setDate(newDate);
                }
              },
              child: Text(
                data.mode == ChartMode.week
                    ? weekOfYear(data.date)
                    : data.mode == ChartMode.month
                        ? '${data.date.year}.${data.date.month}'
                        : data.date.year.toString(),
              ),
            ),
            const Spacer(),
            IconButton(
              onPressed: () => _changeDate(ref, true, data.mode, data.date),
              icon: const Icon(EvaIcons.arrow_ios_forward_outline),
              visualDensity: VisualDensity.compact,
            ),
          ],
        ),
        const SizedBox(height: 4),
        Expanded(
          child: StatisticChart(
            readingTime: data.readingTime,
            xLabels: data.xLabels,
          ),
        ),
      ],
    );
  }

  @override
  Widget buildContent(BuildContext context, WidgetRef ref) {
    final statisticData = ref.watch(statisticDataProvider);
    final l10n = L10n.of(context);

    final segmentButtonItems = <SegmentButtonItem<ChartMode>>[
      SegmentButtonItem(
        value: ChartMode.week,
        icon: const Icon(Icons.calendar_view_week),
        label: l10n.statisticWeek,
      ),
      SegmentButtonItem(
        value: ChartMode.month,
        icon: const Icon(Icons.calendar_month),
        label: l10n.statisticMonth,
      ),
      SegmentButtonItem(
        value: ChartMode.year,
        icon: const Icon(Icons.calendar_today),
        label: l10n.statisticYear,
      ),
      SegmentButtonItem(
        value: ChartMode.heatmap,
        icon: const Icon(Icons.grid_view_rounded),
        label: l10n.statisticAll,
      ),
    ];

    return statisticData.when(
      data: (data) => Column(
        crossAxisAlignment: CrossAxisAlignment.stretch,
        children: [
          AnxSegmentedButton<ChartMode>(
            segments: segmentButtonItems,
            selected: {data.mode},
            style: const ButtonStyle(
              visualDensity: VisualDensity.compact,
              tapTargetSize: MaterialTapTargetSize.shrinkWrap,
            ),
            onSelectionChanged: (Set<ChartMode> newSelection) {
              if (newSelection.isEmpty) return;
              ref
                  .read(statisticDataProvider.notifier)
                  .setMode(newSelection.first);
            },
          ),
          const SizedBox(height: 6),
          Expanded(
            child: data.mode == ChartMode.heatmap
                ? const SingleChildScrollView(
                    child: Center(child: HeatmapChart()),
                  )
                : _barChart(context, ref, data),
          ),
        ],
      ),
      loading: () => const Center(
        child: EinkStaticIndicator(child: CircularProgressIndicator()),
      ),
      error: (error, stack) => Center(child: Text('Error: $error')),
    );
  }
}
