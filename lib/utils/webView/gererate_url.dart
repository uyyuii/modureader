import 'package:anx_reader/service/book_player/epub_toc_settings.dart';
import 'dart:convert';

import 'package:anx_reader/config/shared_preference_provider.dart';
import 'package:anx_reader/models/book_style.dart';
import 'package:anx_reader/models/read_theme.dart';
import 'package:anx_reader/service/book_player/book_player_server.dart';
import 'package:anx_reader/service/book_player/reading_appearance.dart';
import 'package:anx_reader/utils/js/convert_dart_color_to_js.dart';
import 'package:anx_reader/utils/platform_utils.dart';

String generateUrl(
  String url,
  String cfi, {
  BookStyle? bookStyle,
  int? textIndent,
  String? textColor,
  String? fontName,
  String? fontPath,
  String? backgroundColor,
  bool? importing,
  bool inspectDocumentOnImport = false,
  bool isDarkMode = false,
  Map<String, double>? verticalPageInsets,
  Map<String, double>? selectionSafeInsets,
  Map<String, dynamic>? verticalPageChrome,
  String? cssBookKey,
  String? docFormat,
}) {
  final stylePrefs = Prefs.forReading(cssBookKey);
  String indexHtmlPath =
      "http://127.0.0.1:${Server().port}/foliate-js/index.html";

  ReadTheme readTheme =
      readingThemeForDisplay(stylePrefs, isDarkMode: isDarkMode);
  bookStyle ??= stylePrefs.bookStyle;
  textColor ??= readTheme.textColor;
  fontName ??= stylePrefs.font.name;
  fontPath ??= stylePrefs.font.path;
  backgroundColor ??= readTheme.backgroundColor;
  importing ??= false;

  textColor = convertDartColorToJs(textColor);
  backgroundColor = convertDartColorToJs(backgroundColor);

  // Get effective background image URL using the new method
  String bgimgUrl =
      readingBackgroundForDisplay(stylePrefs, isDarkMode: isDarkMode);
  // const importing = $importing
  // const url = '${replaceSingleQuote(url)}'
  // let initialCfi = '${replaceSingleQuote(cfi)}'
  // let style = {
  //     fontSize: ${bookStyle.fontSize},
  //     fontName: '${replaceSingleQuote(fontName)}',
  //     fontPath: '${replaceSingleQuote(fontPath)}',
  //     fontWeight: ${bookStyle.fontWeight},
  //     letterSpacing: ${bookStyle.letterSpacing},
  //     spacing: ${bookStyle.lineHeight},
  //     paragraphSpacing: ${bookStyle.paragraphSpacing},
  //     textIndent: ${bookStyle.indent},
  //     fontColor: '#$textColor',
  //     backgroundColor: '#$backgroundColor',
  //     topMargin: ${bookStyle.topMargin},
  //     bottomMargin: ${bookStyle.bottomMargin},
  //     sideMargin: ${bookStyle.sideMargin},
  //     justify: true,
  //     hyphenate: true,
  //     pageTurnStyle: '${stylePrefs.pageTurnStyle.name}',
  //     maxColumnCount: ${bookStyle.maxColumnCount},
  // }

  // let readingRules = {
  //   convertChineseMode: '${Prefs().readingRules.convertChineseMode.name}',
  //   bionicReadingMode: ${Prefs().readingRules.bionicReading},
  // }

  Map<String, dynamic> style = {
    // These are needed on first open, not only after changing reader settings.
    // In particular, native WebView focus bypasses Flutter's page shortcuts.
    'desktopPageInput': AnxPlatform.isDesktop,
    'keyboardShortcutTurnPage': Prefs().keyboardShortcutTurnPage,
    'readerShortcuts': Prefs()
        .readerShortcuts
        .actions(ctrlBrackets: Prefs().keyboardShortcutTurnPage),
    'mobileTouchPaging': AnxPlatform.isMobile,
    'mobileImageFit': AnxPlatform.isMobile,
    'readerPlatform': AnxPlatform.type.name,
    'tapOnlyPageTurn': Prefs().tapOnlyPageTurn,
    'longPressSelectParagraph': Prefs().longPressSelectParagraph,
    'selectionLocale': Prefs().effectiveLocale.toLanguageTag(),
    'selectionSafeInsets': selectionSafeInsets,
    'scrollPagePercent': stylePrefs.scrollPagePercent,
    'scrollAutoAlign': stylePrefs.scrollAutoAlign,
    'continuousScroll': stylePrefs.continuousScroll,
    'eInkMode': Prefs().eInkMode,
    'eInkDisableAnimations': Prefs().eInkDisableAnimations,
    'readingNightMode': !Prefs().eInkMode && Prefs().readingNightMode,
    'fontSize': bookStyle.fontSize,
    'fontName': fontName,
    'fontPath': fontPath,
    'englishFontName': stylePrefs.englishFont?.name,
    'englishFontPath': stylePrefs.englishFont?.path,
    'fontWeight': bookStyle.fontWeight,
    'simulateBold': bookStyle.simulateBold,
    'letterSpacing': bookStyle.letterSpacing,
    // wordSpacing used to be stored in BookStyle but never reached the
    // renderer, so the word-spacing slider had no effect.
    'wordSpacing': bookStyle.wordSpacing,
    'spacing': bookStyle.lineHeight,
    'paragraphSpacing': bookStyle.paragraphSpacing,
    'textIndent': bookStyle.indent,
    'fontColor': '#$textColor',
    'backgroundColor': '#$backgroundColor',
    'topMargin': bookStyle.topMargin,
    'bottomMargin': bookStyle.bottomMargin,
    'sideMargin': bookStyle.sideMargin,
    // Alignment "auto" now respects the book's own CSS. The old hardcoded
    // justify flag forced every paragraph to both-end alignment.
    'hyphenate': false,
    'pageTurnStyle': stylePrefs.pageTurnStyle.name,
    'pageCurl': stylePrefs.pageCurl,
    'maxColumnCount': bookStyle.maxColumnCount,
    'columnThreshold': bookStyle.columnThreshold,
    'writingMode': stylePrefs.writingMode.code,
    // Only the visible reader supplies chrome; headless import/search does not.
    'verticalPageInsets': verticalPageInsets,
    'verticalPageChrome': verticalPageChrome,
    'ignoreBlankParagraphs': stylePrefs.ignoreBlankParagraphs,
    'verticalRedFrame': stylePrefs.verticalRedFrame,
    'textAlign': stylePrefs.textAlignment.code,
    'backgroundImage': bgimgUrl,
    'bgimgBlur': stylePrefs.bgimg.blur,
    'bgimgOpacity': stylePrefs.bgimg.opacity,
    'bgimgFit': stylePrefs.bgimgFit.code,
    'allowScript': Prefs().enableJsForEpub,
    // WKWebView and WPE WebKit need iframe script permission for reader-owned
    // DOM events. EPUB sanitization/CSP remains controlled solely by allowScript.
    'readerScriptEvents':
        AnxPlatform.isMacOS || AnxPlatform.isIOS || AnxPlatform.isLinux,
    'customTextFilters':
        Prefs().textFiltersForBook(cssBookKey).map((p) => p.toJson()).toList(),
    'textReplaceRules': Prefs().textReplaceRulesForBook(cssBookKey),
    'customCSS': Prefs().customCssForBook(cssBookKey),
    'customHighlightRules': Prefs().customHighlightRulesForBook(cssBookKey),
    'customCSSEnabled': Prefs().customCssSelection(cssBookKey).enabled,
    'useBookStyles': stylePrefs.useBookStyles,
    'respectDecorations': Prefs().respectAuthoredDecorations,
    'cssOverrides': bookStyle.cssOverrides,
    'textSpacingTrim': bookStyle.textSpacingTrim,
    'headingFontSize': bookStyle.headingFontSize,
    'codeHighlightTheme': stylePrefs.codeHighlightTheme.code,
  };

  final toc =
      cssBookKey == null ? null : EpubTocSettings(Prefs().prefs, cssBookKey);
  Map<String, dynamic> readingRules = {
    if (toc != null) 'epubTocMode': toc.mode,
    if (toc?.detected != null) 'epubTocLanguage': toc!.detected,
    'convertChineseMode': Prefs().readingRules.convertChineseMode.name,
    'bionicReadingMode': Prefs().readingRules.bionicReading,
  };

  Map<String, dynamic> params = {
    'importing': importing,
    if (importing) 'inspectDocumentOnImport': inspectDocumentOnImport,
    // Lets the reader page skip PDF.js entirely for reflowable books.
    if (docFormat != null) 'docFormat': docFormat,
    'url': url,
    'initialCfi': cfi,
    'style': style,
    'readingRules': readingRules,
  };

  String query = '';

  for (var key in params.keys) {
    query += '$key=${Uri.encodeComponent(jsonEncode(params[key]))}&';
  }
  //remove last &
  query = query.substring(0, query.length - 1);

  // query += 'importing=$importing';
  // query += '&url=$url';
  // query += '&initialCfi=$cfi';
  // query += '&style=$style';
  // query += '&readingRules=$readingRules';
  // query += '&style=$style';
  // query += '&readingRules=$readingRules';

  final uri = '$indexHtmlPath?$query';

  return uri;
}
