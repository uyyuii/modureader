import 'package:anx_reader/config/shared_preference_provider.dart';
import 'package:anx_reader/l10n/generated/L10n.dart';
import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/page/settings_page/css_settings.dart';
import 'package:anx_reader/page/settings_page/text_replace_settings_page.dart';
import 'package:anx_reader/page/settings_page/settings_page.dart';
import 'package:anx_reader/widgets/settings/settings_tile.dart';
import 'package:anx_reader/widgets/reading_page/more_settings/other_settings.dart';
import 'package:anx_reader/widgets/reading_page/more_settings/reading_settings.dart';
import 'package:anx_reader/widgets/reading_page/more_settings/style_settings.dart';
import 'package:anx_reader/widgets/settings/settings_section.dart';
import 'package:anx_reader/widgets/settings/settings_title.dart';
import 'package:flutter/material.dart';
import 'package:anx_reader/widgets/settings/reader_popup_height_tile.dart';
import 'package:anx_reader/widgets/settings/popup_output_tile.dart';
import 'package:anx_reader/widgets/settings/reader_menu_opacity_tile.dart';
import 'package:anx_reader/widgets/reading_page/reader_top_actions.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

class ReadingSettings extends ConsumerStatefulWidget {
  const ReadingSettings({super.key});

  @override
  ConsumerState<ReadingSettings> createState() => _ReadingSettingsState();
}

class _ReadingSettingsState extends ConsumerState<ReadingSettings> {
  @override
  Widget build(BuildContext context) {
    CustomSettingsSection section(String title, Widget child) =>
        CustomSettingsSection(
          child:
              Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
            SettingsSectionTitle(child: Text(title)),
            child,
          ]),
        );
    return settingsSections(sections: [
      SettingsSection.content(
        title: Text(ModuStrings.text(context, '阅读弹出菜单', 'Reader popups')),
        child: const Column(children: [
          ReaderPopupHeightTile(),
          ReaderMenuOpacityTile(),
          PopupOutputTile()
        ]),
      ),
      SettingsSection.content(
        title: Text(ModuStrings.text(context, '阅读顶部菜单', 'Reader top toolbar')),
        child: const ReaderTopActionsSettings(),
      ),
      SettingsSection(
        title: Text(ModuStrings.text(context, 'TXT 导入', 'TXT import')),
        tiles: [
          SettingsTile.switchTile(
            key: const ValueKey('reading-txt-smart-paragraphs'),
            leading: const Icon(Icons.notes),
            title: Text(ModuStrings.text(
                context, '智能整理段落', 'Rebuild paragraphs')),
            description: Text(ModuStrings.text(
                context,
                '合并 TXT 的硬换行，按空行划分段落；仅影响导入时的排版，不改动原文件。',
                'Join hard-wrapped TXT lines and split on blank lines. Import-time only.')),
            initialValue: Prefs().txtSmartParagraphs,
            onToggle: (value) {
              Prefs().txtSmartParagraphs = value;
              setState(() {});
            },
          ),
        ],
      ),
      SettingsSection(
        title: Text(ModuStrings.text(context, 'CSS 设置', 'CSS settings')),
        tiles: [
          SettingsTile.navigation(
            key: const ValueKey('reading-css-settings'),
            leading: const Icon(Icons.tune),
            title: Text(ModuStrings.text(context, 'CSS 设置', 'CSS settings')),
            description: Text(ModuStrings.text(context, '预设模板 · 图形调节 · 自定义代码',
                'Templates · Visual controls · Custom code')),
            onPressed: (context) =>
                Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => SettingsPageBody(
                title: ModuStrings.text(context, 'CSS 设置', 'CSS settings'),
                isMobile: true,
                sections: const CssSettings(),
              ),
            )),
          ),
        ],
      ),
      SettingsSection(
        title: Text(ModuStrings.text(context, '文本替换', 'Text replacement')),
        tiles: [
          SettingsTile.navigation(
            key: const ValueKey('reading-text-replace-settings'),
            leading: const Icon(Icons.find_replace),
            title: Text(ModuStrings.text(context, '文本替换', 'Text replacement')),
            description: Text(ModuStrings.text(
                context, '全局规则 · 正则 · 逐条启用', 'Global rules · regex · per-rule toggles')),
            onPressed: (context) => Navigator.of(context).push(MaterialPageRoute(
              builder: (_) => SettingsPageBody(
                title: ModuStrings.text(context, '文本替换', 'Text replacement'),
                isMobile: true,
                sections: const TextReplaceSettingsPage(),
              ),
            )),
          ),
        ],
      ),
      section(L10n.of(context).readingPageReading,
          const ReadingMoreSettings(readerMenu: true)),
      section(L10n.of(context).readingPageStyle,
          const StyleSettings(readerMenu: true)),
      section(L10n.of(context).readingPageOther,
          const OtherSettings(readerMenu: true, showKeyboardShortcuts: true)),
    ]);
  }
}
