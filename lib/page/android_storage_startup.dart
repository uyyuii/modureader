import 'dart:io';

import 'package:flutter/material.dart';
import 'package:anx_reader/l10n/modu_strings.dart';

/// First frame shown while storage, the database and the audio service finish
/// starting. It replaces the old two-runApp bootstrap: the window now paints a
/// themed surface with the app mark instead of a blank one.
class StartupSplash extends StatelessWidget {
  const StartupSplash({
    super.key,
    required this.running,
    required this.error,
    required this.onRetry,
  });

  final bool running;
  final Object? error;
  final Future<void> Function() onRetry;

  String _message(BuildContext context) {
    if (error == null) {
      return ModuStrings.text(context, '正在启动…', 'Starting…');
    }
    if (error is FileSystemException) {
      return ModuStrings.text(
        context,
        '存储读写或数据迁移未完成。请检查可用空间和存储权限后重试。',
        'Storage access or data migration did not complete. Check free space and storage permissions, then retry.',
      );
    }
    return ModuStrings.text(
      context,
      '应用数据准备失败，请重试；若持续失败，请保留数据并反馈问题。',
      'App data preparation failed. Retry; if the problem persists, keep your data and report the issue.',
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Scaffold(
      body: SafeArea(
        child: Center(
          child: Padding(
            padding: const EdgeInsets.all(24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Image.asset(
                  'assets/icon/launch_logo.webp',
                  width: 88,
                  height: 88,
                  gaplessPlayback: true,
                  filterQuality: FilterQuality.low,
                ),
                const SizedBox(height: 24),
                if (running)
                  const SizedBox(
                    width: 22,
                    height: 22,
                    child: CircularProgressIndicator(strokeWidth: 2.4),
                  ),
                if (running) const SizedBox(height: 16),
                Text(
                  _message(context),
                  textAlign: TextAlign.center,
                  style: theme.textTheme.bodyMedium,
                ),
                if (error != null) ...[
                  const SizedBox(height: 12),
                  Text(
                    ModuStrings.text(context, '启动失败前请勿卸载应用或移动文件。',
                        'Keep the app installed and leave its files in place.'),
                    textAlign: TextAlign.center,
                    style: theme.textTheme.bodySmall,
                  ),
                  const SizedBox(height: 8),
                  TextButton(
                    onPressed: () => onRetry(),
                    child: Text(ModuStrings.text(context, '重试', 'Retry')),
                  ),
                ],
              ],
            ),
          ),
        ),
      ),
    );
  }
}
