import 'dart:math';

/// A single find/replace rule applied to the text of a book while reading.
///
/// Rules live either in the global list (every book) or in a per-book list
/// keyed by [customCssBookKey]. Only rendered text changes; book files are
/// never modified.
class TextReplaceRule {
  const TextReplaceRule({
    required this.id,
    required this.pattern,
    this.replacement = '',
    this.isRegex = false,
    this.ignoreCase = false,
    this.enabled = true,
  });

  final String id;
  final String pattern;
  final String replacement;

  /// JavaScript regular expression (supports `$1` group references in
  /// [replacement]); otherwise [pattern] is matched literally.
  final bool isRegex;
  final bool ignoreCase;
  final bool enabled;

  bool get isEmpty => pattern.isEmpty;

  TextReplaceRule copyWith({
    String? id,
    String? pattern,
    String? replacement,
    bool? isRegex,
    bool? ignoreCase,
    bool? enabled,
  }) {
    return TextReplaceRule(
      id: id ?? this.id,
      pattern: pattern ?? this.pattern,
      replacement: replacement ?? this.replacement,
      isRegex: isRegex ?? this.isRegex,
      ignoreCase: ignoreCase ?? this.ignoreCase,
      enabled: enabled ?? this.enabled,
    );
  }

  Map<String, dynamic> toJson() => {
        'id': id,
        'pattern': pattern,
        'replacement': replacement,
        if (isRegex) 'isRegex': true,
        if (ignoreCase) 'ignoreCase': true,
        if (!enabled) 'enabled': false,
      };

  /// Payload handed to the EPUB reader's text-replace module.
  Map<String, dynamic> toReaderJson() => {
        'pattern': pattern,
        'replacement': replacement,
        if (isRegex) 'regex': true,
        if (ignoreCase) 'ignoreCase': true,
      };

  factory TextReplaceRule.fromJson(Object? value) {
    if (value is! Map) {
      return TextReplaceRule(
        id: newTextReplaceRuleId(),
        pattern: '',
      );
    }
    final pattern = value['pattern'] is String ? value['pattern'] as String : '';
    final id = value['id'] is String && (value['id'] as String).isNotEmpty
        ? value['id'] as String
        : newTextReplaceRuleId();
    return TextReplaceRule(
      id: id,
      pattern: pattern,
      replacement:
          value['replacement'] is String ? value['replacement'] as String : '',
      isRegex: value['isRegex'] == true || value['isRegex'] == 'true',
      ignoreCase:
          value['ignoreCase'] == true || value['ignoreCase'] == 'true',
      enabled: value['enabled'] != false && value['enabled'] != 'false',
    );
  }

  @override
  bool operator ==(Object other) =>
      other is TextReplaceRule &&
      other.id == id &&
      other.pattern == pattern &&
      other.replacement == replacement &&
      other.isRegex == isRegex &&
      other.ignoreCase == ignoreCase &&
      other.enabled == enabled;

  @override
  int get hashCode =>
      Object.hash(id, pattern, replacement, isRegex, ignoreCase, enabled);
}

final Random _ruleIdRandom = Random();

String newTextReplaceRuleId() {
  final random = _ruleIdRandom.nextInt(1 << 30).toRadixString(36);
  return '${DateTime.now().microsecondsSinceEpoch.toRadixString(36)}-$random';
}
