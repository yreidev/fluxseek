import 'dart:io';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../providers/preferences_provider.dart';
import '../settings_model.dart';

String _readingUxText(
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

/// 阅读设置数据声明（纯 NodeSeek 适配，1:1 复刻 FluxDO 分组与交互）
List<SettingsGroup> buildReadingGroups(BuildContext context) {
  final l10n = context.l10n;
  final readLaterEntryTitle = _readingUxText(
    context,
    'settings_export_ux_read_later_entry',
    '稍后阅读入口',
    'Read later entry',
  );
  final readLaterFloating = _readingUxText(
    context,
    'settings_export_ux_read_later_floating_button',
    '悬浮球',
    'Floating button',
  );
  final readLaterHomeFeed = _readingUxText(
    context,
    'settings_export_ux_read_later_home_feed',
    '首页内嵌',
    'Home feed',
  );
  final bookmarksModeTitle = _readingUxText(
    context,
    'settings_export_ux_reading_bookmarks_open_mode',
    '默认打开书签方式',
    'Default bookmark open mode',
  );

  return [
    SettingsGroup(
      title: l10n.appearance_reading,
      icon: Symbols.chrome_reader_mode_rounded,
      items: [
        DoubleSliderModel(
          id: 'contentFontScale',
          title: l10n.appearance_contentFontSize,
          icon: Symbols.format_size_rounded,
          min: 0.8,
          max: 1.4,
          divisions: 12,
          labelBuilder: (v) => '${(v * 100).round()}%',
          getValue: (ref) => ref.watch(preferencesProvider).contentFontScale,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setContentFontScale(v),
          onReset: (ref) =>
              ref.read(preferencesProvider.notifier).setContentFontScale(1.0),
        ),
        SwitchModel(
          id: 'displayPanguSpacing',
          title: l10n.appearance_panguSpacing,
          subtitle: l10n.appearance_panguSpacingDesc,
          icon: Symbols.auto_fix_high_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).displayPanguSpacing,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setDisplayPanguSpacing(v),
        ),
      ],
    ),
    SettingsGroup(
      title: l10n.preferences_basic,
      icon: Symbols.touch_app_rounded,
      items: [
        SwitchModel(
          id: 'longPressPreview',
          title: l10n.preferences_longPressPreview,
          subtitle: l10n.preferences_longPressPreviewDesc,
          icon: Symbols.touch_app_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).longPressPreview,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setLongPressPreview(v),
        ),
        CustomModel(
          id: 'readLaterInFeed',
          title: readLaterEntryTitle,
          subtitle: '$readLaterFloating $readLaterHomeFeed',
          builder: (context, ref) => ListTile(
            leading: Icon(
              Symbols.book_ribbon_rounded,
              color: context.emphasis.accent,
            ),
            title: Text(readLaterEntryTitle),
            subtitle: Padding(
              padding: const EdgeInsets.only(top: 8),
              child: M3eButtonGroup<bool>(
                scrollable: true,
                selected: ref.watch(
                  preferencesProvider.select((p) => p.readLaterInFeed),
                ),
                onSelected: ref
                    .read(preferencesProvider.notifier)
                    .setReadLaterInFeed,
                items: [
                  M3eButtonGroupItem(
                    value: false,
                    label: Text(readLaterFloating),
                  ),
                  M3eButtonGroupItem(
                    value: true,
                    label: Text(readLaterHomeFeed),
                  ),
                ],
              ),
            ),
          ),
        ),
        SwitchModel(
          id: 'hideBarOnScroll',
          title: l10n.preferences_hideBarOnScroll,
          subtitle: l10n.preferences_hideBarOnScrollDesc,
          icon: Symbols.swap_vert_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).hideBarOnScroll,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setHideBarOnScroll(v),
        ),
        SwitchModel(
          id: 'openExternalLinksInAppBrowser',
          title: l10n.preferences_openLinksInApp,
          subtitle: l10n.preferences_openLinksInAppDesc,
          icon: Symbols.open_in_browser_rounded,
          getValue: (ref) =>
              ref.watch(preferencesProvider).openExternalLinksInAppBrowser,
          onChanged: (ref, v) => ref
              .read(preferencesProvider.notifier)
              .setOpenExternalLinksInAppBrowser(v),
        ),
        SwitchModel(
          id: 'expandRelatedLinks',
          title: l10n.reading_expandRelatedLinks,
          subtitle: l10n.reading_expandRelatedLinksDesc,
          icon: Symbols.link_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).expandRelatedLinks,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setExpandRelatedLinks(v),
        ),
        SwitchModel(
          id: 'showSignatures',
          title: l10n.reading_showSignatures,
          subtitle: l10n.reading_showSignaturesDesc,
          icon: Symbols.draw_rounded,
          getValue: (ref) => ref.watch(preferencesProvider).showSignatures,
          onChanged: (ref, v) =>
              ref.read(preferencesProvider.notifier).setShowSignatures(v),
        ),
        CustomModel(
          id: 'bookmarksOpenMode',
          title: bookmarksModeTitle,
          builder: (context, ref) {
            final currentMode = ref.watch(
              preferencesProvider.select((p) => p.bookmarksOpenMode),
            );
            return ListTile(
              leading: Icon(
                Symbols.tab_rounded,
                color: context.emphasis.accent,
              ),
              title: Text(bookmarksModeTitle),
              subtitle: Text(_bookmarksOpenModeLabel(context, currentMode)),
              trailing: const Icon(Symbols.chevron_right_rounded),
              onTap: () =>
                  _showBookmarksOpenModePicker(context, ref, currentMode),
            );
          },
        ),
        PlatformConditionalModel(
          inner: SwitchModel(
            id: 'aiSwipeEntry',
            title: l10n.reading_aiSwipeEntry,
            subtitle: l10n.reading_aiSwipeEntryDesc,
            icon: Symbols.swipe_left_rounded,
            getValue: (ref) => ref.watch(preferencesProvider).aiSwipeEntry,
            onChanged: (ref, v) =>
                ref.read(preferencesProvider.notifier).setAiSwipeEntry(v),
          ),
          condition: () => Platform.isIOS || Platform.isAndroid,
        ),
      ],
    ),
    SettingsGroup(
      title: _readingUxText(
        context,
        'settings_export_ux_progress_gesture_title',
        '底栏手势',
        'Bottom bar gestures',
      ),
      icon: Symbols.gesture_rounded,
      items: [
        SwitchModel(
          id: 'progressGesturesEnabled',
          title: _readingUxText(
            context,
            'settings_export_ux_progress_gesture_enable',
            '启用手势',
            'Enable gestures',
          ),
          subtitle: _readingUxText(
            context,
            'settings_export_ux_progress_gesture_enable_desc',
            '在话题底栏上启用拖动定位与快捷手势',
            'Enable drag-to-locate and quick gestures on the topic bottom bar',
          ),
          icon: Symbols.swipe_rounded,
          getValue: (ref) =>
              ref.watch(preferencesProvider).progressGesturesEnabled,
          onChanged: (ref, v) => ref
              .read(preferencesProvider.notifier)
              .setProgressGesturesEnabled(v),
        ),
      ],
    ),
  ];
}

String _bookmarksOpenModeLabel(BuildContext context, BookmarksOpenMode mode) {
  return switch (mode) {
    BookmarksOpenMode.defaultRoute => _readingUxText(
      context,
      'settings_export_ux_reading_bookmarks_open_mode_default',
      '默认',
      'Default',
    ),
    BookmarksOpenMode.tabbedWorkspace => _readingUxText(
      context,
      'settings_export_ux_reading_bookmarks_open_mode_tabbed_workspace',
      '标签页模式',
      'Tabbed workspace',
    ),
  };
}

void _showBookmarksOpenModePicker(
  BuildContext context,
  WidgetRef ref,
  BookmarksOpenMode current,
) {
  final options = [
    (
      BookmarksOpenMode.defaultRoute,
      _bookmarksOpenModeLabel(context, BookmarksOpenMode.defaultRoute),
    ),
    (
      BookmarksOpenMode.tabbedWorkspace,
      _bookmarksOpenModeLabel(context, BookmarksOpenMode.tabbedWorkspace),
    ),
  ];

  showInteractionDialog<BookmarksOpenMode>(
    context: context,
    builder: (dialogContext) => SimpleDialog(
      title: Text(
        _readingUxText(
          dialogContext,
          'settings_export_ux_reading_bookmarks_open_mode',
          '默认打开书签方式',
          'Default bookmark open mode',
        ),
      ),
      children: [
        for (final (mode, label) in options)
          SimpleDialogOption(
            onPressed: () => Navigator.pop(dialogContext, mode),
            child: Row(
              children: [
                Icon(
                  mode == current
                      ? Symbols.radio_button_checked_rounded
                      : Symbols.radio_button_unchecked_rounded,
                  color: mode == current
                      ? Theme.of(dialogContext).colorScheme.primary
                      : null,
                  size: 20,
                ),
                const SizedBox(width: 12),
                Text(label),
              ],
            ),
          ),
      ],
    ),
  ).then((selected) {
    if (selected != null) {
      ref.read(preferencesProvider.notifier).setBookmarksOpenMode(selected);
    }
  });
}
