import 'dart:io';

import 'package:app_icons/app_icons.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/sticker_provider.dart';
import '../../services/sticker_market_service.dart';
import '../../utils/blocked_user_filter.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/platform_utils.dart';
import '../settings_model.dart';
import 'language_setting.dart';

String _prefUxText(
  BuildContext context,
  String snakeKey,
  String zhFallback,
  String enFallback,
) {
  final dynamic value = context.l10n['settings_export_ux.$snakeKey'];
  if (value is String && value.isNotEmpty) return value;
  return Localizations.localeOf(context).languageCode == 'en'
      ? enFallback
      : zhFallback;
}

String _keywordsCountLabel(BuildContext context, int count) {
  return Localizations.localeOf(context).languageCode == 'en'
      ? '$count keywords set'
      : '已设置 $count 个关键词';
}

String _blockedCountLabel(BuildContext context, int count) {
  return Localizations.localeOf(context).languageCode == 'en'
      ? '$count users blocked'
      : '已屏蔽 $count 个用户';
}

/// 功能设置数据声明（纯 NodeSeek 适配，1:1 复刻 FluxDO 分组与交互）
List<SettingsGroup> buildPreferencesGroups(BuildContext context) {
  final l10n = context.l10n;
  return [
    SettingsGroup(
      title: l10n.preferences_basic,
      icon: Symbols.tune_rounded,
      items: [
        buildLanguageSetting(context),
        SwitchModel(
          id: 'anonymousShare',
          title: l10n.preferences_anonymousShare,
          subtitle: l10n.preferences_anonymousShareDesc,
          icon: Symbols.visibility_off_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).anonymousShare,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setAnonymousShare(v),
        ),
        SwitchModel(
          id: 'autoFillLogin',
          title: l10n.preferences_autoFillLogin,
          subtitle: l10n.preferences_autoFillLoginDesc,
          icon: Symbols.password_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).autoFillLogin,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setAutoFillLogin(v),
        ),
        SwitchModel(
          id: 'cfClearanceRefresh',
          title: l10n.preferences_cfClearanceRefresh,
          subtitle: l10n.preferences_cfClearanceRefreshDesc,
          icon: Symbols.security_update_warning_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).cfClearanceRefresh,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setCfClearanceRefresh(v),
        ),
        SwitchModel(
          id: 'homeRefreshButton',
          title: _prefUxText(
            context,
            'settings_export_ux_pref_home_refresh_button',
            '首页悬浮刷新按钮',
            'Floating home refresh button',
          ),
          subtitle: _prefUxText(
            context,
            'settings_export_ux_pref_home_refresh_button_desc',
            '在首页创作按钮上方显示独立刷新入口',
            'Show a separate refresh button above the compose button on the home page',
          ),
          icon: Symbols.refresh_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).homeRefreshButton,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setHomeRefreshButton(v),
        ),
        SwitchModel(
          id: 'clipboardTopicLinkDetection',
          title: _prefUxText(
            context,
            'settings_export_ux_pref_clipboard_topic_link',
            '自动识别剪贴板话题链接',
            'Detect clipboard topic links',
          ),
          subtitle: _prefUxText(
            context,
            'settings_export_ux_pref_clipboard_topic_link_desc',
            '回到应用时检测剪贴板中的 NodeSeek 话题链接，并在底部询问是否打开',
            'Check for NodeSeek topic links in the clipboard when returning to the app and ask before opening',
          ),
          icon: Symbols.content_paste_rounded,
          getValue: (ref) =>
              ref.watch(preferencesProvider).clipboardTopicLinkDetection,
          onChanged: (ref, v) => ref
              .read(preferencesProvider.notifier)
              .setClipboardTopicLinkDetection(v),
        ),
      ],
    ),
    SettingsGroup(
      title: _prefUxText(
        context,
        'settings_export_ux_pref_content_filter',
        '内容过滤',
        'Content Filter',
      ),
      icon: Symbols.filter_alt_rounded,
      items: [
        ActionModel(
          id: 'topicFilterKeywords',
          title: _prefUxText(
            context,
            'settings_export_ux_pref_topic_filter_keywords',
            '标题关键词过滤',
            'Title keyword filter',
          ),
          subtitle: _prefUxText(
            context,
            'settings_export_ux_pref_topic_filter_keywords_desc',
            '过滤标题或摘要包含指定关键词的话题，输入后按回车添加',
            'Filter topics matching configured keywords. Press Enter to add each keyword',
          ),
          icon: Symbols.filter_alt_off_rounded,
          wrapSubtitle: true,
          getDynamicSubtitle: (ref) {
            final count = ref
                .watch(preferencesProvider)
                .topicFilterKeywords
                .length;
            if (count == 0) return null;
            return _keywordsCountLabel(context, count);
          },
          onTap: (context, ref) => showTopicFilterKeywordsDialog(context, ref),
        ),
        ActionModel(
          id: 'blockedUsernames',
          title: _prefUxText(
            context,
            'settings_export_ux_pref_blocked_usernames',
            '本地屏蔽用户',
            'Locally blocked users',
          ),
          subtitle: _prefUxText(
            context,
            'settings_export_ux_pref_blocked_usernames_desc',
            '在本机隐藏这些用户发布的话题和回复；名单仅保存在当前设备，不会同步到 NodeSeek',
            'Hide topics and replies from these users on this device only. Never synced to NodeSeek',
          ),
          icon: Symbols.person_off_rounded,
          wrapSubtitle: true,
          getDynamicSubtitle: (ref) {
            final count = ref
                .watch(preferencesProvider)
                .blockedUsernames
                .length;
            if (count == 0) return null;
            return _blockedCountLabel(context, count);
          },
          onTap: (context, ref) => showBlockedUsernamesDialog(context, ref),
        ),
        SwitchModel(
          id: 'showFilterHint',
          title: _prefUxText(
            context,
            'settings_export_ux_pref_show_filter_hint',
            '显示过滤提示',
            'Show filter hint',
          ),
          subtitle: _prefUxText(
            context,
            'settings_export_ux_pref_show_filter_hint_desc',
            '话题列表顶部显示被关键词或屏蔽名单隐藏的数量',
            'Show how many topics are hidden by keywords or your block list',
          ),
          icon: Symbols.visibility_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).showFilterHint,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setShowFilterHint(v),
        ),
      ],
    ),
    SettingsGroup(
      title: _prefUxText(
        context,
        'settings_export_ux_pref_interaction',
        '交互',
        'Interaction',
      ),
      icon: Symbols.gesture_rounded,
      items: [
        PlatformConditionalModel(
          inner: SwitchModel(
            id: 'portraitLock',
            title: l10n.preferences_portraitLock,
            subtitle: l10n.preferences_portraitLockDesc,
            icon: Symbols.screen_lock_portrait_rounded,
            getValue: (ref) => ref.watch(preferencesProvider).portraitLock,
            onChanged: (ref, v) =>
                ref.read(preferencesProvider.notifier).setPortraitLock(v),
          ),
          condition: () => Platform.isIOS || Platform.isAndroid,
        ),
        PlatformConditionalModel(
          inner: SwitchModel(
            id: 'exitOnSingleBack',
            title: _prefUxText(
              context,
              'settings_export_ux_pref_exit_on_single_back',
              '单次返回退出应用',
              'Exit on one back press',
            ),
            subtitle: _prefUxText(
              context,
              'settings_export_ux_pref_exit_on_single_back_desc',
              '在首页返回时直接退出并使用系统预测退出动画；关闭时需连续返回两次',
              'Exit immediately from the home screen with predictive back animation; when off, press back twice to exit',
            ),
            icon: Symbols.exit_to_app_rounded,
            getValue: (ref) => ref.watch(preferencesProvider).exitOnSingleBack,
            onChanged: (ref, v) =>
                ref.read(preferencesProvider.notifier).setExitOnSingleBack(v),
          ),
          condition: () => Platform.isAndroid,
        ),
        SwitchModel(
          id: 'imageDirectTextSelect',
          title: _prefUxText(
            context,
            'settings_export_ux_pref_image_direct_text_select',
            '看图直接划选文字',
            'Direct text selection in image viewer',
          ),
          subtitle: PlatformUtils.isDesktop
              ? _prefUxText(
                  context,
                  'settings_export_ux_pref_image_direct_text_select_desktop_desc',
                  '打开图片后静默识别文字，直接按住拖动即可划选（需已下载离线识字模型）',
                  'Silently recognize text on open so you can drag-select directly (requires offline OCR models)',
                )
              : _prefUxText(
                  context,
                  'settings_export_ux_pref_image_direct_text_select_mobile_desc',
                  '长按图片中的文字直接划选，长按空白处仍打开菜单（需已下载离线识字模型）',
                  'Long-press text in images to select directly; blank areas still open the menu (requires offline OCR models)',
                ),
          icon: Symbols.document_scanner_rounded,
          getValue: (ref) =>
              ref.watch(preferencesProvider).imageDirectTextSelect,
          onChanged: (ref, v) => ref
              .read(preferencesProvider.notifier)
              .setImageDirectTextSelect(v),
        ),
      ],
    ),
    SettingsGroup(
      title: l10n.preferences_editor,
      icon: Symbols.edit_note_rounded,
      items: [
        SwitchModel(
          id: 'autoPanguSpacing',
          title: l10n.preferences_autoPanguSpacing,
          subtitle: l10n.preferences_autoPanguSpacingDesc,
          icon: Symbols.auto_fix_high_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).autoPanguSpacing,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setAutoPanguSpacing(v),
        ),
        ActionModel(
          id: 'stickerSource',
          title: l10n.preferences_stickerSource,
          icon: Symbols.sticky_note_2_rounded,
          getDynamicSubtitle: (ref) =>
              ref.watch(stickerMarketServiceProvider).baseUrl,
          onTap: (context, ref) => _showStickerBaseUrlDialog(context, ref),
        ),
      ],
    ),
    if (Platform.isAndroid)
      SettingsGroup(
        title: l10n.preferences_advanced,
        icon: Symbols.bug_report_rounded,
        items: [
          SwitchModel(
            id: 'crashlytics',
            title: l10n.preferences_crashlytics,
            subtitle: l10n.preferences_crashlyticsDesc,
            icon: Symbols.bug_report_rounded,
            getValue: (ref) => ref.watch(preferencesProvider).crashlytics,
            onChanged: (ref, v) =>
                ref.read(preferencesProvider.notifier).setCrashlytics(v),
          ),
        ],
      ),
  ];
}

/// 打开「标题关键词过滤」编辑弹窗（公共入口，hint bar 与设置项均复用）。
Future<void> showTopicFilterKeywordsDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final keywords = ref.read(preferencesProvider).topicFilterKeywords;
  final result = await showAppDialog<List<String>>(
    context: context,
    builder: (_) => _TopicFilterKeywordsDialog(initialKeywords: keywords),
  );
  if (result == null || !context.mounted) return;
  await ref.read(preferencesProvider.notifier).setTopicFilterKeywords(result);
}

class _TopicFilterKeywordsDialog extends StatefulWidget {
  final List<String> initialKeywords;

  const _TopicFilterKeywordsDialog({required this.initialKeywords});

  @override
  State<_TopicFilterKeywordsDialog> createState() =>
      _TopicFilterKeywordsDialogState();
}

class _TopicFilterKeywordsDialogState
    extends State<_TopicFilterKeywordsDialog> {
  late final TextEditingController _controller;
  late final List<String> _keywords;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
    _keywords = List<String>.from(widget.initialKeywords);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(
        _prefUxText(
          context,
          'settings_export_ux_pref_topic_filter_keywords',
          '标题关键词过滤',
          'Title keyword filter',
        ),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Symbols.clear_all_rounded, size: 18),
                label: Text(l10n.common_clear),
                onPressed: () => setState(() {
                  _keywords.clear();
                  _controller.clear();
                }),
              ),
            ),
            _EntryChipsEditor(
              controller: _controller,
              entries: _keywords,
              hintText: _prefUxText(
                context,
                'settings_export_ux_pref_topic_filter_keywords_hint',
                '输入关键词后按回车添加',
                'Enter a keyword, then press Enter',
              ),
              helperText: _prefUxText(
                context,
                'settings_export_ux_pref_topic_filter_keywords_helper',
                '不区分大小写，匹配话题标题、摘要与标签；粘贴多行可批量添加',
                'Case-insensitive match against topic titles, excerpts, and tags; paste multiple lines to batch add',
              ),
              normalizeEntry: (value) => value.trim(),
              isDuplicate: (existing, candidate) =>
                  existing.toLowerCase() == candidate.toLowerCase(),
              onEntriesChanged: (entries) {
                setState(() {
                  _keywords
                    ..clear()
                    ..addAll(entries);
                });
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.common_cancel),
        ),
        FilledButton(
          onPressed: () {
            final keywords = _appendTokenEntries(
              _keywords,
              _controller.text,
              normalizeEntry: (value) => value.trim(),
              isDuplicate: (existing, candidate) =>
                  existing.toLowerCase() == candidate.toLowerCase(),
            );
            Navigator.pop(context, keywords);
          },
          child: Text(l10n.common_confirm),
        ),
      ],
    );
  }
}

/// 打开「本地屏蔽用户」编辑弹窗（公共入口，hint bar 与设置项均复用）。
Future<void> showBlockedUsernamesDialog(
  BuildContext context,
  WidgetRef ref,
) async {
  final usernames = ref.read(preferencesProvider).blockedUsernames;
  final result = await showAppDialog<List<String>>(
    context: context,
    builder: (_) => _BlockedUsernamesDialog(initialUsernames: usernames),
  );
  if (result == null || !context.mounted) return;
  await ref.read(preferencesProvider.notifier).setBlockedUsernames(result);
}

class _BlockedUsernamesDialog extends StatefulWidget {
  final List<String> initialUsernames;

  const _BlockedUsernamesDialog({required this.initialUsernames});

  @override
  State<_BlockedUsernamesDialog> createState() =>
      _BlockedUsernamesDialogState();
}

class _BlockedUsernamesDialogState extends State<_BlockedUsernamesDialog> {
  late final TextEditingController _controller;
  late final List<String> _usernames;

  @override
  void initState() {
    super.initState();
    _controller = TextEditingController();
    _usernames = BlockedUserFilter.sanitizeUsernames(widget.initialUsernames);
  }

  @override
  void dispose() {
    _controller.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    return AlertDialog(
      scrollable: true,
      title: Text(
        _prefUxText(
          context,
          'settings_export_ux_pref_blocked_usernames',
          '本地屏蔽用户',
          'Locally blocked users',
        ),
      ),
      content: SizedBox(
        width: 420,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.stretch,
          children: [
            Align(
              alignment: Alignment.centerRight,
              child: TextButton.icon(
                icon: const Icon(Symbols.clear_all_rounded, size: 18),
                label: Text(l10n.common_clear),
                onPressed: () => setState(() {
                  _usernames.clear();
                  _controller.clear();
                }),
              ),
            ),
            _EntryChipsEditor(
              controller: _controller,
              entries: _usernames,
              hintText: _prefUxText(
                context,
                'settings_export_ux_pref_blocked_usernames_hint',
                '输入用户名后按回车添加',
                'Enter a username, then press Enter',
              ),
              helperText: _prefUxText(
                context,
                'settings_export_ux_pref_blocked_usernames_helper',
                '无需输入 @；用户名精确匹配，不区分大小写；仅本地生效',
                'Do not include @. Exact case-insensitive match, stored locally only',
              ),
              normalizeEntry: BlockedUserFilter.stripAtPrefix,
              isDuplicate: (existing, candidate) =>
                  BlockedUserFilter.normalizeUsername(existing) ==
                  BlockedUserFilter.normalizeUsername(candidate),
              onEntriesChanged: (entries) {
                setState(() {
                  _usernames
                    ..clear()
                    ..addAll(entries);
                });
              },
            ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.common_cancel),
        ),
        FilledButton(
          onPressed: () {
            final usernames = _appendTokenEntries(
              _usernames,
              _controller.text,
              normalizeEntry: BlockedUserFilter.stripAtPrefix,
              isDuplicate: (existing, candidate) =>
                  BlockedUserFilter.normalizeUsername(existing) ==
                  BlockedUserFilter.normalizeUsername(candidate),
            );
            Navigator.pop(
              context,
              BlockedUserFilter.sanitizeUsernames(usernames),
            );
          },
          child: Text(l10n.common_confirm),
        ),
      ],
    );
  }
}

typedef _TokenDuplicate = bool Function(String existing, String candidate);

List<String> _appendTokenEntries(
  List<String> existing,
  String rawInput, {
  required String Function(String value) normalizeEntry,
  required _TokenDuplicate isDuplicate,
}) {
  final entries = List<String>.from(existing);
  for (final part in rawInput.split(RegExp(r'[\r\n]+'))) {
    final candidate = normalizeEntry(part);
    if (candidate.isEmpty ||
        entries.any((entry) => isDuplicate(entry, candidate))) {
      continue;
    }
    entries.add(candidate);
  }
  return entries;
}

/// 回车后将本次输入立刻转成可删除的气泡，避免多行文本框在移动端键盘出现时
/// 挤压其余设置项。粘贴多行内容时也会一次识别为多个条目。
class _EntryChipsEditor extends StatefulWidget {
  final TextEditingController controller;
  final List<String> entries;
  final String hintText;
  final String helperText;
  final String Function(String value) normalizeEntry;
  final _TokenDuplicate isDuplicate;
  final ValueChanged<List<String>> onEntriesChanged;

  const _EntryChipsEditor({
    required this.controller,
    required this.entries,
    required this.hintText,
    required this.helperText,
    required this.normalizeEntry,
    required this.isDuplicate,
    required this.onEntriesChanged,
  });

  @override
  State<_EntryChipsEditor> createState() => _EntryChipsEditorState();
}

class _EntryChipsEditorState extends State<_EntryChipsEditor> {
  final FocusNode _focusNode = FocusNode();

  @override
  void dispose() {
    _focusNode.dispose();
    super.dispose();
  }

  void _commitInput([String? submittedValue]) {
    final nextEntries = _appendTokenEntries(
      widget.entries,
      submittedValue ?? widget.controller.text,
      normalizeEntry: widget.normalizeEntry,
      isDuplicate: widget.isDuplicate,
    );
    widget.controller.clear();
    if (nextEntries.length != widget.entries.length) {
      widget.onEntriesChanged(nextEntries);
    }
    WidgetsBinding.instance.addPostFrameCallback((_) {
      if (mounted) _focusNode.requestFocus();
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.entries.isNotEmpty) ...[
          Semantics(
            liveRegion: true,
            child: Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                for (var index = 0; index < widget.entries.length; index++)
                  InputChip(
                    label: Text(widget.entries[index]),
                    onDeleted: () {
                      final nextEntries = List<String>.from(widget.entries)
                        ..removeAt(index);
                      widget.onEntriesChanged(nextEntries);
                    },
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
        ],
        TextField(
          controller: widget.controller,
          focusNode: _focusNode,
          decoration: InputDecoration(
            hintText: widget.hintText,
            helperText: widget.helperText,
            helperMaxLines: 2,
          ),
          keyboardType: TextInputType.text,
          textInputAction: TextInputAction.done,
          autofocus: true,
          onSubmitted: _commitInput,
          onChanged: (value) {
            if (value.contains('\n')) _commitInput(value);
          },
          style: theme.textTheme.bodyLarge,
        ),
      ],
    );
  }
}

void _showStickerBaseUrlDialog(BuildContext context, WidgetRef ref) {
  final service = ref.read(stickerMarketServiceProvider);
  final controller = TextEditingController(text: service.baseUrl);

  showAppDialog(
    context: context,
    builder: (dialogContext) => AlertDialog(
      title: Text(context.l10n.preferences_stickerSource),
      content: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          TextField(
            controller: controller,
            decoration: InputDecoration(
              hintText: context.l10n.preferences_enterUrl,
            ),
            keyboardType: TextInputType.url,
            autofocus: true,
          ),
          const SizedBox(height: 8),
          Align(
            alignment: Alignment.centerRight,
            child: TextButton(
              onPressed: () {
                controller.text = StickerMarketService.defaultBaseUrl;
              },
              child: Text(context.l10n.common_restoreDefault),
            ),
          ),
        ],
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(dialogContext),
          child: Text(context.l10n.common_cancel),
        ),
        FilledButton(
          onPressed: () async {
            final url = controller.text.trim();
            if (url.isNotEmpty) {
              await service.setBaseUrl(url);
              ref.invalidate(stickerGroupsProvider);
            }
            if (dialogContext.mounted) Navigator.pop(dialogContext);
          },
          child: Text(context.l10n.common_confirm),
        ),
      ],
    ),
  ).then((_) => controller.dispose());
}
