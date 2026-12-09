import 'package:anx_reader/l10n/generated/L10n.dart';
import 'package:anx_reader/main.dart';
import 'package:anx_reader/models/font_model.dart';
import 'package:anx_reader/service/installed_fonts.dart';
import 'package:anx_reader/utils/font_parser.dart';
import 'package:anx_reader/utils/get_path/get_base_path.dart';
import 'package:flutter/services.dart';
import 'package:riverpod_annotation/riverpod_annotation.dart';
import 'dart:io';

part 'font_list.g.dart';

@Riverpod(keepAlive: true)
class FontList extends _$FontList {
  @override
  Future<List<FontModel>> build() async {
    return await loadFonts();
  }

  Future<List<FontModel>> loadFonts() async {
    Directory fontDir = getFontDir();
    List<FontModel> fontList = [
      FontModel(
        label: L10n.of(navigatorKey.currentContext!).systemFont,
        name: 'system',
        path: '',
      ),
    ];

    final files = installedFontFiles(fontDir);
    for (int i = 0; i < files.length; i++) {
      File element = files[i];
      fontList.add(FontModel(
        label: getFontNameFromFile(element),
        name: 'customFont$i',
        path: element.path.split(Platform.pathSeparator).last,
      ));
    }
    for (var font in fontList) {
      if (font.path.isEmpty) {
        continue;
      }

      // 注册的 family 名就是文件名（font.path），分享卡片
      // (excerpt_share_card.dart) 用 `fontFamily: font.litePath` 直接引用它；
      // 改成 font.name 会让分享卡片的字体失效。
      // 注意：这里是全量加载，打开分享面板时会把字体目录下所有字体读入引擎，
      // 字体较多时会白占内存，后续可改成按需加载。
      final fontLoader = FontLoader(font.path);
      final fontData =
          await File(getFontDir().path + Platform.pathSeparator + font.path)
              .readAsBytes();

      fontLoader.addFont(Future.value(fontData.buffer.asByteData()));

      await fontLoader.load();
    }
    return fontList;
  }

  Future<void> refresh() async {
    state = AsyncData(await loadFonts());
  }
}
