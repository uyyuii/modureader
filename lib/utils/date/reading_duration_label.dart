import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:flutter/widgets.dart';

/// Formats a reading duration (seconds) for the history tab cards.
///
/// [short] keeps labels compact enough for small calendar cells.
String readingDurationText(
  BuildContext context,
  int seconds, {
  bool short = false,
}) {
  if (seconds <= 0) {
    return ModuStrings.text(context, '未阅读', 'No reading');
  }
  final hours = seconds ~/ 3600;
  final minutes = (seconds % 3600) ~/ 60;
  if (short) {
    if (hours > 0) {
      return ModuStrings.text(
          context, '$hours小时$minutes分', '${hours}h ${minutes}m');
    }
    if (minutes > 0) {
      return ModuStrings.text(context, '$minutes分', '$minutes min');
    }
    return ModuStrings.text(context, '<1分', '<1 min');
  }
  if (hours > 0) {
    return ModuStrings.text(
        context, '$hours 小时 $minutes 分', '${hours}h ${minutes}m');
  }
  if (minutes > 0) {
    return ModuStrings.text(context, '$minutes 分钟', '$minutes min');
  }
  return ModuStrings.text(context, '不足 1 分钟', 'under 1 min');
}
