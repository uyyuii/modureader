import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/main.dart' show navigatorKey;
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_base.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_metadata.dart';
import 'package:anx_reader/widgets/statistic/dashboard_tiles/dashboard_tile_registry.dart';
import 'package:anx_reader/widgets/statistic/reading_footprint_calendar.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ReadingFootprintTile extends StatisticsDashboardTileBase {
  const ReadingFootprintTile();

  @override
  StatisticsDashboardTileMetadata get metadata {
    final context = navigatorKey.currentContext!;
    return StatisticsDashboardTileMetadata(
      type: StatisticsDashboardTileType.readingFootprint,
      title: ModuStrings.text(context, '阅读足迹', 'Reading footprint'),
      description: ModuStrings.text(
        context,
        '按月、周或年查看每天的阅读时长与书籍封面缩略图，点击任意一天查看当日阅读明细。',
        "Browse daily reading time and book cover thumbnails by month, week or year. Tap any day to see that day's reading details.",
      ),
      columnSpan: 4,
      rowSpan: 5,
      icon: Icons.calendar_month_outlined,
    );
  }

  @override
  bool get canFlip => false;

  @override
  Widget buildContent(BuildContext context, WidgetRef ref) {
    return const ReadingFootprintCalendar();
  }
}
