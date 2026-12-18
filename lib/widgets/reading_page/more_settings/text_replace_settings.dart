import 'package:anx_reader/config/shared_preference_provider.dart';
import 'package:anx_reader/l10n/modu_strings.dart';
import 'package:anx_reader/models/text_replace_rule.dart';
import 'package:anx_reader/page/reading_page.dart';
import 'package:anx_reader/widgets/reading_page/reader_menu_group.dart';
import 'package:anx_reader/widgets/settings/setting_help_title.dart';
import 'package:flutter/material.dart';

/// Reading-settings panel for text replacement ("text purification").
///
/// Rules are grouped into global rules (every book) and this-book rules
/// (stored under [bookKey]). Editing here takes effect immediately in the open
/// reader and only changes rendered text, never the book file.
class TextReplaceSettings extends StatefulWidget {
  const TextReplaceSettings({
    super.key,
    this.bookKey,
    this.documentMode = false,
  });

  final String? bookKey;
  final bool documentMode;

  @override
  State<TextReplaceSettings> createState() => _TextReplaceSettingsState();
}

class _TextReplaceSettingsState extends State<TextReplaceSettings> {
  String _t(String zh, String en) => ModuStrings.text(context, zh, en);

  Prefs get _prefs => Prefs();

  List<TextReplaceRule> get _globalRules => _prefs.textReplaceGlobalRules;

  List<TextReplaceRule> get _bookRules => widget.bookKey == null
      ? const <TextReplaceRule>[]
      : _prefs.textReplaceBookRules(widget.bookKey!);

  void _apply() {
    epubPlayerKey.currentState?.changeStyle(null);
  }

  Future<void> _toggle(TextReplaceRule rule, bool book, bool enabled) async {
    if (book) {
      if (widget.bookKey == null) return;
      final next = _bookRules
          .map((r) => r.id == rule.id ? r.copyWith(enabled: enabled) : r)
          .toList();
      await _prefs.saveTextReplaceBookRules(widget.bookKey!, next);
    } else {
      final next = _globalRules
          .map((r) => r.id == rule.id ? r.copyWith(enabled: enabled) : r)
          .toList();
      await _prefs.saveTextReplaceGlobalRules(next);
    }
    _apply();
    if (mounted) setState(() {});
  }

  Future<void> _openEditor({TextReplaceRule? rule, required bool bookScope}) async {
    final result = await showDialog<_RuleEditResult>(
      context: context,
      builder: (_) => _RuleEditorDialog(
        initial: rule,
        initialBookScope: bookScope,
        bookAvailable: widget.bookKey != null,
      ),
    );
    if (result == null || !mounted) return;
    await _persistEdit(result, originalBook: bookScope, existing: rule);
  }

  Future<void> _confirmDelete(TextReplaceRule rule, bool book) async {
    final confirmed = await showDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(_t('删除规则', 'Delete rule')),
        content: Text(_t('确定删除这条替换规则吗？', 'Delete this replacement rule?')),
        actions: [
          TextButton(
            onPressed: () => Navigator.of(dialogContext).pop(false),
            child: Text(_t('取消', 'Cancel')),
          ),
          FilledButton(
            onPressed: () => Navigator.of(dialogContext).pop(true),
            child: Text(_t('删除', 'Delete')),
          ),
        ],
      ),
    );
    if (confirmed != true || !mounted) return;
    await _persistEdit(
      _RuleEditResult(rule: rule, bookScope: book, deleted: true),
      originalBook: book,
      existing: rule,
    );
  }

  Future<void> _persistEdit(
    _RuleEditResult result, {
    required bool originalBook,
    TextReplaceRule? existing,
  }) async {
    final bookKey = widget.bookKey;
    final targetBook = result.bookScope && bookKey != null;
    if (existing != null && originalBook == targetBook) {
      // Same scope: keep the rule's position in the list.
      if (targetBook) {
        final next = _prefs
            .textReplaceBookRules(bookKey!)
            .map<TextReplaceRule?>((r) {
              if (r.id != existing.id) return r;
              return result.deleted ? null : result.rule;
            })
            .whereType<TextReplaceRule>()
            .toList();
        await _prefs.saveTextReplaceBookRules(bookKey!, next);
      } else {
        final next = _prefs
            .textReplaceGlobalRules
            .map<TextReplaceRule?>((r) {
              if (r.id != existing.id) return r;
              return result.deleted ? null : result.rule;
            })
            .whereType<TextReplaceRule>()
            .toList();
        await _prefs.saveTextReplaceGlobalRules(next);
      }
    } else {
      if (existing != null) {
        if (originalBook && bookKey != null) {
          await _prefs.saveTextReplaceBookRules(
            bookKey,
            _prefs
                .textReplaceBookRules(bookKey)
                .where((r) => r.id != existing.id)
                .toList(),
          );
        } else if (!originalBook) {
          await _prefs.saveTextReplaceGlobalRules(
            _prefs
                .textReplaceGlobalRules
                .where((r) => r.id != existing.id)
                .toList(),
          );
        }
      }
      if (!result.deleted) {
        if (targetBook) {
          await _prefs.saveTextReplaceBookRules(
            bookKey!,
            [..._prefs.textReplaceBookRules(bookKey!), result.rule],
          );
        } else {
          await _prefs.saveTextReplaceGlobalRules(
            [..._prefs.textReplaceGlobalRules, result.rule],
          );
        }
      }
    }
    _apply();
    if (mounted) setState(() {});
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final scheme = theme.colorScheme;
    final globalRules = _globalRules;
    final bookRules = _bookRules;
    final bookAvailable = widget.bookKey != null;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (widget.documentMode)
          Padding(
            padding: const EdgeInsets.only(bottom: 10),
            child: Text(
              _t(
                '当前为 PDF 文档排版模式，文本替换仅对 EPUB、TXT 等文字书籍生效。',
                'This PDF document layout mode does not support text replacement. It applies to reflowable text books such as EPUB and TXT.',
              ),
              style: theme.textTheme.bodySmall?.copyWith(color: scheme.tertiary),
            ),
          ),
        Padding(
          padding: const EdgeInsets.only(bottom: 8),
          child: SettingHelp(
            title: Text(
              _t('文本净化 / 文本替换', 'Text replacement'),
              style: theme.textTheme.titleMedium,
            ),
            description: Text(
              _t(
                '按列表从上到下依次替换书中的文字，只改变显示与朗读内容，不会修改书籍文件。\n\n'
                '• 普通文本：按原文匹配，可开启忽略大小写。\n'
                '• 正则表达式：JavaScript 语法（无需 / /），替换为支持 \$1、\$2 引用分组，留空表示删除匹配文字。\n'
                '• 全局规则对所有书生效；本书规则只对当前这本书生效。\n'
                '• 示例：把「沈清」替换为「她」，或用正则「\\s+」替换为一个空格。',
                'Replaces text in books in list order. Only the shown and spoken text changes; book files are never modified.\n\n'
                '• Literal text matches as typed, with an optional ignore-case switch.\n'
                '• Regular expressions use JavaScript syntax (no / /). The replacement supports \$1, \$2 group references; leave it empty to delete matches.\n'
                '• Global rules apply to every book; this-book rules apply only here.\n'
                '• Example: replace "colour" with "color", or regex "\\s+" with a single space.',
              ),
            ),
          ),
        ),
        _sectionHeader(
          context,
          _t('全局规则 · 所有书生效', 'Global rules · all books'),
          () => _openEditor(bookScope: false),
        ),
        _ruleGroup(
          context,
          rules: globalRules,
          book: false,
          emptyText: _t('还没有全局规则。', 'No global rules yet.'),
        ),
        const SizedBox(height: 16),
        _sectionHeader(
          context,
          bookAvailable
              ? _t('本书规则 · 仅当前书生效', 'This book · only here')
              : _t('本书规则 · 打开书籍后可编辑', 'This book · open a book to edit'),
          bookAvailable ? () => _openEditor(bookScope: true) : null,
        ),
        if (bookAvailable)
          _ruleGroup(
            context,
            rules: bookRules,
            book: true,
            emptyText: _t('这本书还没有专属规则。', 'No rules for this book yet.'),
          )
        else
          Padding(
            padding: const EdgeInsets.symmetric(vertical: 8),
            child: Text(
              _t(
                '在阅读界面打开此面板，即可为当前书籍添加专属规则。',
                'Open this panel while reading to add rules for that book.',
              ),
              style: theme.textTheme.bodySmall,
            ),
          ),
        const SizedBox(height: 12),
        Text(
          _t(
            '如需隐藏文字或整段内容，可在「CSS」标签的「文字过滤」方案中设置。',
            'To hide text or whole paragraphs, use the "Text filter" profile in the CSS tab.',
          ),
          style: theme.textTheme.bodySmall?.copyWith(color: scheme.onSurfaceVariant),
        ),
        const SizedBox(height: 8),
      ],
    );
  }

  Widget _sectionHeader(BuildContext context, String title, VoidCallback? onAdd) {
    final theme = Theme.of(context);
    return Padding(
      padding: const EdgeInsets.only(top: 4, bottom: 6),
      child: Row(
        children: [
          Expanded(
            child: Text(
              title,
              style: theme.textTheme.titleSmall,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
            ),
          ),
          TextButton.icon(
            onPressed: onAdd,
            icon: const Icon(Icons.add, size: 18),
            label: Text(_t('添加', 'Add')),
          ),
        ],
      ),
    );
  }

  Widget _ruleGroup(
    BuildContext context, {
    required List<TextReplaceRule> rules,
    required bool book,
    required String emptyText,
  }) {
    return ReaderMenuGroup(
      padding: const EdgeInsets.symmetric(vertical: 2),
      child: rules.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 14),
              child: Text(
                emptyText,
                style: Theme.of(context).textTheme.bodyMedium?.copyWith(
                      color: Theme.of(context).colorScheme.onSurfaceVariant,
                    ),
              ),
            )
          : Column(
              children: [
                for (var i = 0; i < rules.length; i++) ...[
                  if (i > 0) const Divider(height: 1),
                  _buildRuleTile(context, rules[i], book),
                ],
              ],
            ),
    );
  }

  Widget _buildRuleTile(BuildContext context, TextReplaceRule rule, bool book) {
    final theme = Theme.of(context);
    final flags = <String>[
      if (rule.isRegex) _t('正则', 'Regex'),
      if (rule.ignoreCase) _t('忽略大小写', 'Ignore case'),
    ];
    final replacementText = rule.replacement.isEmpty
        ? _t('（删除）', '(delete)')
        : rule.replacement;
    return ListTile(
      contentPadding: const EdgeInsets.only(left: 12, right: 4),
      dense: true,
      onTap: () => _openEditor(rule: rule, bookScope: book),
      title: Text(
        rule.pattern,
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodyLarge?.copyWith(
          fontFamily: rule.isRegex ? 'monospace' : null,
          fontWeight: FontWeight.w500,
          color: rule.enabled ? null : theme.colorScheme.onSurfaceVariant,
        ),
      ),
      subtitle: Text(
        '→ $replacementText'
        '${flags.isEmpty ? '' : ' · ${flags.join(' · ')}'}',
        maxLines: 1,
        overflow: TextOverflow.ellipsis,
        style: theme.textTheme.bodySmall,
      ),
      trailing: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Switch(
            value: rule.enabled,
            onChanged: (value) => _toggle(rule, book, value),
          ),
          IconButton(
            tooltip: _t('删除', 'Delete'),
            visualDensity: VisualDensity.compact,
            icon: const Icon(Icons.delete_outline, size: 20),
            onPressed: () => _confirmDelete(rule, book),
          ),
        ],
      ),
    );
  }
}

class _RuleEditResult {
  const _RuleEditResult({
    required this.rule,
    required this.bookScope,
    this.deleted = false,
  });

  final TextReplaceRule rule;
  final bool bookScope;
  final bool deleted;
}

class _RuleEditorDialog extends StatefulWidget {
  const _RuleEditorDialog({
    this.initial,
    required this.initialBookScope,
    required this.bookAvailable,
  });

  final TextReplaceRule? initial;
  final bool initialBookScope;
  final bool bookAvailable;

  @override
  State<_RuleEditorDialog> createState() => _RuleEditorDialogState();
}

class _RuleEditorDialogState extends State<_RuleEditorDialog> {
  late final TextEditingController _patternController;
  late final TextEditingController _replacementController;
  late bool _regex;
  late bool _ignoreCase;
  late bool _bookScope;
  String? _error;

  String _t(String zh, String en) => ModuStrings.text(context, zh, en);

  @override
  void initState() {
    super.initState();
    final initial = widget.initial;
    _patternController = TextEditingController(text: initial?.pattern ?? '');
    _replacementController =
        TextEditingController(text: initial?.replacement ?? '');
    _regex = initial?.isRegex ?? false;
    _ignoreCase = initial?.ignoreCase ?? false;
    _bookScope = widget.bookAvailable && widget.initialBookScope;
  }

  @override
  void dispose() {
    _patternController.dispose();
    _replacementController.dispose();
    super.dispose();
  }

  void _submit() {
    final pattern = _patternController.text;
    if (pattern.isEmpty) {
      setState(() => _error = _t('请输入要查找的内容', 'Enter the text to find'));
      return;
    }
    if (pattern.length > 512) {
      setState(() => _error = _t('查找内容最多 512 个字符', 'Find text is limited to 512 characters'));
      return;
    }
    if (_replacementController.text.length > 1024) {
      setState(() => _error =
          _t('替换内容最多 1024 个字符', 'Replacement is limited to 1024 characters'));
      return;
    }
    if (_regex) {
      // JavaScript and Dart regex syntax mostly agree; catch obvious mistakes
      // here instead of letting a broken rule silently do nothing while reading.
      try {
        RegExp(pattern);
      } catch (_) {
        setState(() => _error = _t(
            '正则表达式无效，请检查括号与转义。', 'Invalid regular expression. Check brackets and escapes.'));
        return;
      }
    }
    final initial = widget.initial;
    final rule = TextReplaceRule(
      id: initial?.id ?? newTextReplaceRuleId(),
      pattern: pattern,
      replacement: _replacementController.text,
      isRegex: _regex,
      ignoreCase: _ignoreCase,
      enabled: initial?.enabled ?? true,
    );
    Navigator.of(context).pop(
      _RuleEditResult(rule: rule, bookScope: widget.bookAvailable && _bookScope),
    );
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final editing = widget.initial != null;
    return AlertDialog(
      title: Text(editing
          ? _t('编辑替换规则', 'Edit replacement rule')
          : _t('添加替换规则', 'Add replacement rule')),
      content: SizedBox(
        width: 420,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              TextField(
                key: const ValueKey('text-replace-pattern'),
                controller: _patternController,
                autofocus: !editing,
                minLines: 1,
                maxLines: 3,
                maxLength: 512,
                decoration: InputDecoration(
                  labelText: _t('查找内容', 'Find'),
                  hintText: _regex
                      ? _t('JavaScript 正则，无需 / /', 'JavaScript regex, no / /')
                      : _t('要替换的文字', 'Text to replace'),
                  border: const OutlineInputBorder(),
                ),
                onChanged: (_) {
                  if (_error != null) setState(() => _error = null);
                },
              ),
              const SizedBox(height: 4),
              TextField(
                key: const ValueKey('text-replace-replacement'),
                controller: _replacementController,
                minLines: 1,
                maxLines: 2,
                maxLength: 1024,
                decoration: InputDecoration(
                  labelText: _t('替换为', 'Replace with'),
                  hintText: _t('留空表示删除匹配文字', 'Leave empty to delete matches'),
                  border: const OutlineInputBorder(),
                ),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _regex,
                title: Text(_t('使用正则表达式', 'Regular expression')),
                subtitle: Text(_t(
                  'JavaScript 语法；替换为支持 \$1、\$2 引用分组',
                  'JavaScript syntax; replacement supports \$1, \$2 groups',
                )),
                onChanged: (value) => setState(() {
                  _regex = value;
                  _error = null;
                }),
              ),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                dense: true,
                value: _ignoreCase,
                title: Text(_t('忽略大小写', 'Ignore case')),
                onChanged: (value) => setState(() => _ignoreCase = value),
              ),
              if (widget.bookAvailable) ...[
                const SizedBox(height: 8),
                Text(_t('作用范围', 'Scope'), style: theme.textTheme.labelLarge),
                const SizedBox(height: 6),
                Wrap(
                  spacing: 8,
                  runSpacing: 4,
                  children: [
                    ChoiceChip(
                      label: Text(_t('全局（所有书）', 'Global (all books)')),
                      selected: !_bookScope,
                      onSelected: (_) => setState(() => _bookScope = false),
                    ),
                    ChoiceChip(
                      label: Text(_t('本书（仅当前书）', 'This book only')),
                      selected: _bookScope,
                      onSelected: (_) => setState(() => _bookScope = true),
                    ),
                  ],
                ),
              ],
              if (_error != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Text(
                    _error!,
                    style: TextStyle(color: theme.colorScheme.error),
                  ),
                ),
            ],
          ),
        ),
      ),
      actions: [
        if (editing)
          TextButton(
            onPressed: () => Navigator.of(context).pop(_RuleEditResult(
              rule: widget.initial!,
              bookScope: widget.bookAvailable && _bookScope,
              deleted: true,
            )),
            child: Text(
              _t('删除', 'Delete'),
              style: TextStyle(color: theme.colorScheme.error),
            ),
          ),
        TextButton(
          onPressed: () => Navigator.of(context).pop(),
          child: Text(_t('取消', 'Cancel')),
        ),
        FilledButton(
          onPressed: _submit,
          child: Text(_t('保存', 'Save')),
        ),
      ],
    );
  }
}
