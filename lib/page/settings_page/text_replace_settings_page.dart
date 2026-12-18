import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/widgets/reading_page/more_settings/text_replace_settings.dart';
import 'package:anx_reader/widgets/settings/settings_section.dart';
import 'package:flutter/material.dart';

class TextReplaceSettingsPage extends StatelessWidget {
  const TextReplaceSettingsPage({super.key});

  @override
  Widget build(BuildContext context) => Material(
        type: MaterialType.transparency,
        child: SingleChildScrollView(
          padding: const EdgeInsets.only(bottom: 120),
          child: SettingsSection.content(
            title: Text(ModuStrings.text(context, '全局文本替换规则', 'Global text replacement rules')),
            child: const Padding(
              padding: EdgeInsets.symmetric(horizontal: 4),
              child: TextReplaceSettings(),
            ),
          ),
        ),
      );
}
