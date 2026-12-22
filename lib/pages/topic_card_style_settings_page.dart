import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart'
    show BlurReplaceSwitcher, BlurTransitionPreset, UiEmphasisContext;
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../models/category.dart';
import '../models/topic.dart';
import '../providers/theme_provider.dart';
import '../utils/responsive.dart';
import '../widgets/topic/topic_card.dart';

String _uxText(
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

/// 话题卡片样式设置页（1:1 复刻 FluxDO 布局与实时预览交互）
///
/// 顶部 = 实时预览卡片（稳定假数据 + 真实 [TopicCard] 渲染，所见即所得），
/// 下方 = 标题字号滑块 / 头像布局 / 动态头像 / 可精简字段开关 / 恢复默认。
class TopicCardStyleSettingsPage extends ConsumerStatefulWidget {
  const TopicCardStyleSettingsPage({super.key});

  @override
  ConsumerState<TopicCardStyleSettingsPage> createState() =>
      _TopicCardStyleSettingsPageState();
}

class _TopicCardStyleSettingsPageState
    extends ConsumerState<TopicCardStyleSettingsPage> {
  late final DateTime _anchorTime = DateTime.now().subtract(
    const Duration(minutes: 5),
  );
  Topic? _previewTopic;
  Category? _previewCategory;
  String? _previewSignature;

  void _ensurePreviewData(BuildContext context) {
    final l10n = context.l10n;
    final signature = [
      l10n.themeGallery_previewTitle,
      l10n.themeGallery_previewExcerpt,
      l10n.themeGallery_previewCategory,
      l10n.themeGallery_previewTagA,
      l10n.themeGallery_previewTagB,
    ].join('|');
    if (_previewTopic != null && _previewSignature == signature) return;
    _previewSignature = signature;

    _previewCategory = Category(
      id: 1,
      name: l10n.themeGallery_previewCategory,
      color: '25AAE2',
      textColor: 'FFFFFF',
      slug: 'tech',
    );
    _previewTopic = Topic(
      id: 0,
      title: l10n.themeGallery_previewTitle,
      slug: 'preview',
      postsCount: 25,
      replyCount: 24,
      views: 2048,
      likeCount: 128,
      excerpt: l10n.themeGallery_previewExcerpt,
      createdAt: _anchorTime,
      lastPostedAt: _anchorTime,
      lastPosterUsername: 'FluxSeek',
      categoryId: '1',
      categorySlug: 'tech',
      categoryName: l10n.themeGallery_previewCategory,
      tags: [
        Tag(name: l10n.themeGallery_previewTagA),
        Tag(name: l10n.themeGallery_previewTagB),
      ],
      posters: [
        TopicPoster(
          userId: 0,
          description: 'OP',
          extras: '',
          user: TopicUser(
            id: 0,
            username: 'FluxSeek',
            avatarTemplate: '',
          ),
        ),
      ],
      unseen: true,
    );
  }

  void _update(TopicCardDisplayConfig config) {
    ref.read(themeProvider.notifier).setTopicCardConfig(config);
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final config = ref.watch(themeProvider.select((s) => s.topicCardConfig));
    _ensurePreviewData(context);

    final listView = ListView(
      padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
      children: [
        _buildSectionHeader(
          theme,
          l10n.themeGallery_topicCardPreview,
          Symbols.preview_rounded,
        ),
        const SizedBox(height: 12),
        _buildPreviewCard(context, config),
        const SizedBox(height: 24),

        _buildSectionHeader(
          theme,
          l10n.themeGallery_titleFontSize,
          Symbols.format_size_rounded,
        ),
        const SizedBox(height: 12),
        SegmentedCardGroup(
          children: [_buildTitleFontSizeSlider(theme, l10n, config)],
        ),
        const SizedBox(height: 24),

        _buildSectionHeader(
          theme,
          _uxText(
            context,
            'settings_export_ux_topic_card_style_avatar_group',
            '头像',
            'Avatar',
          ),
          Symbols.account_circle_rounded,
        ),
        const SizedBox(height: 12),
        SegmentedCardGroup(
          children: [
            RadioGroup<TopicCardAvatarLayout>(
              groupValue: config.avatarLayout,
              onChanged: (v) {
                if (v != null) _update(config.copyWith(avatarLayout: v));
              },
              child: Column(
                children: [
                  RadioListTile<TopicCardAvatarLayout>(
                    title: Text(l10n.themeGallery_avatarInline),
                    subtitle: Text(l10n.shellMotionUx_avatarInlineDesc),
                    value: TopicCardAvatarLayout.inline,
                  ),
                  RadioListTile<TopicCardAvatarLayout>(
                    title: Text(l10n.themeGallery_avatarColumn),
                    subtitle: Text(l10n.shellMotionUx_avatarColumnDesc),
                    value: TopicCardAvatarLayout.column,
                  ),
                ],
              ),
            ),
            M3eSwitchListTile(
              title: Text(l10n.themeGallery_animatedAvatar),
              subtitle: Text(l10n.themeGallery_animatedAvatarDesc),
              secondary: Icon(
                Symbols.gif_box_rounded,
                color: config.animatedAvatar
                    ? theme.colorScheme.primary
                    : theme.colorScheme.onSurfaceVariant,
              ),
              value: config.animatedAvatar,
              onChanged: (v) => _update(config.copyWith(animatedAvatar: v)),
            ),
          ],
        ),
        const SizedBox(height: 24),

        _buildSectionHeader(
          theme,
          _uxText(
            context,
            'settings_export_ux_topic_card_style_fields_group',
            '可精简字段',
            'Optional fields',
          ),
          Symbols.checklist_rounded,
        ),
        const SizedBox(height: 4),
        Padding(
          padding: const EdgeInsets.only(left: 26),
          child: Text(
            _uxText(
              context,
              'settings_export_ux_topic_card_style_fields_group_desc',
              '分类、标题、时间、未读状态与头像为固定信息',
              'Category, title, time, unread state and avatar are always shown',
            ),
            style: theme.textTheme.bodySmall?.copyWith(
              color: theme.colorScheme.onSurfaceVariant,
            ),
          ),
        ),
        const SizedBox(height: 12),
        SegmentedCardGroup(
          children: [
            _fieldSwitch(
              theme,
              icon: Symbols.person_rounded,
              title: l10n.themeGallery_showAuthor,
              value: config.showAuthor,
              onChanged: (v) => _update(config.copyWith(showAuthor: v)),
            ),
            _fieldSwitch(
              theme,
              icon: Symbols.tag_rounded,
              title: l10n.themeGallery_showTags,
              value: config.showTags,
              onChanged: (v) => _update(config.copyWith(showTags: v)),
            ),
            _fieldSwitch(
              theme,
              icon: Symbols.chat_bubble_rounded,
              title: l10n.themeGallery_showReplies,
              value: config.showReplies,
              onChanged: (v) => _update(config.copyWith(showReplies: v)),
            ),
            _fieldSwitch(
              theme,
              icon: Symbols.favorite_rounded,
              title: l10n.themeGallery_showLikes,
              value: config.showLikes,
              onChanged: (v) => _update(config.copyWith(showLikes: v)),
            ),
            _fieldSwitch(
              theme,
              icon: Symbols.visibility_rounded,
              title: l10n.themeGallery_showViews,
              subtitle: _uxText(
                context,
                'settings_export_ux_topic_card_style_show_views_desc',
                '窄屏下自动隐藏',
                'Auto-hidden on narrow screens',
              ),
              value: config.showViews,
              onChanged: (v) => _update(config.copyWith(showViews: v)),
            ),
            _fieldSwitch(
              theme,
              icon: Symbols.subject_rounded,
              title: l10n.themeGallery_showExcerpt,
              subtitle: _uxText(
                context,
                'settings_export_ux_topic_card_style_show_excerpt_desc',
                '使用列表自带摘要，可折叠展开',
                'Use list excerpts with collapsible preview',
              ),
              value: config.showExcerpt,
              onChanged: (v) => _update(config.copyWith(showExcerpt: v)),
            ),
            if (config.showExcerpt)
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 8, 16, 14),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      l10n.themeGallery_excerptLines,
                      style: theme.textTheme.bodyMedium,
                    ),
                    const SizedBox(height: 8),
                    M3eButtonGroup<int>(
                      selected: config.maxCollapsedLines,
                      onSelected: (lines) =>
                          _update(config.copyWith(maxCollapsedLines: lines)),
                      items: [
                        for (final lines in const [1, 2, 3])
                          M3eButtonGroupItem(
                            value: lines,
                            label: Text(l10n.themeGallery_linesCount(lines)),
                          ),
                      ],
                    ),
                  ],
                ),
              ),
          ],
        ),
        const SizedBox(height: 24),

        Center(
          child: TextButton.icon(
            onPressed: config == TopicCardDisplayConfig.defaults
                ? null
                : () => _update(TopicCardDisplayConfig.defaults),
            icon: const Icon(Symbols.restart_alt_rounded),
            label: Text(l10n.common_restoreDefault),
          ),
        ),
        const SizedBox(height: 24),
      ],
    );

    return Scaffold(
      appBar: AppBar(
        title: Text(
          _uxText(
            context,
            'settings_export_ux_topic_card_style_title',
            '话题卡片样式',
            'Topic card style',
          ),
        ),
      ),
      body: Align(
        alignment: Alignment.topCenter,
        child: ConstrainedBox(
          constraints: const BoxConstraints(
            maxWidth: Breakpoints.maxContentWidth,
          ),
          child: listView,
        ),
      ),
    );
  }

  /// 实时预览：离散开关与布局模式变化时使用原位柔焦过渡，
  /// 连续字号滑块不纳入切换键以保持实时跟手。
  Widget _buildPreviewCard(
    BuildContext context,
    TopicCardDisplayConfig config,
  ) {
    final cardWidth = (MediaQuery.sizeOf(context).width - 32)
        .clamp(0.0, Breakpoints.maxContentWidth - 32)
        .toDouble();

    final previewChild = IgnorePointer(
      key: ValueKey(config.discreteKey),
      child: SizedBox(
        width: cardWidth,
        child: TopicCard(
          topic: _previewTopic!,
          displayConfig: config,
          categoryMap: {1: _previewCategory!},
          statsAvailableWidth: 9999,
        ),
      ),
    );

    return AnimatedSize(
      duration: const Duration(milliseconds: 260),
      curve: Curves.easeOutCubic,
      alignment: Alignment.topCenter,
      child: BlurReplaceSwitcher(
        preset: BlurTransitionPreset.content,
        alignment: Alignment.topCenter,
        layoutBuilder: BlurReplaceSwitcher.topLayoutBuilder,
        child: previewChild,
      ),
    );
  }

  Widget _buildTitleFontSizeSlider(
    ThemeData theme,
    AppLocalizations l10n,
    TopicCardDisplayConfig config,
  ) {
    final value = config.titleFontSize;
    final defaultLabel = _uxText(
      context,
      'settings_export_ux_topic_card_style_default_label',
      '默认',
      'default',
    );
    return Padding(
      padding: const EdgeInsets.all(16),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                Symbols.format_size_rounded,
                color: context.emphasis.accent,
              ),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(l10n.themeGallery_titleFontSize),
                    Text(
                      value == TopicCardDisplayConfig.defaultTitleFontSize
                          ? '15 ($defaultLabel)'
                          : value.toStringAsFixed(
                              value == value.roundToDouble() ? 0 : 1,
                            ),
                      style: theme.textTheme.bodySmall?.copyWith(
                        color: theme.colorScheme.onSurfaceVariant,
                      ),
                    ),
                  ],
                ),
              ),
              TextButton(
                onPressed: value != TopicCardDisplayConfig.defaultTitleFontSize
                    ? () => _update(
                        config.copyWith(
                          titleFontSize:
                              TopicCardDisplayConfig.defaultTitleFontSize,
                        ),
                      )
                    : null,
                child: Text(l10n.common_reset),
              ),
            ],
          ),
          const SizedBox(height: 8),
          Slider(
            value: value,
            min: TopicCardDisplayConfig.minTitleFontSize,
            max: TopicCardDisplayConfig.maxTitleFontSize,
            divisions: 10,
            label: value.toStringAsFixed(
              value == value.roundToDouble() ? 0 : 1,
            ),
            onChanged: (v) => _update(config.copyWith(titleFontSize: v)),
          ),
        ],
      ),
    );
  }

  Widget _fieldSwitch(
    ThemeData theme, {
    required IconData icon,
    required String title,
    String? subtitle,
    required bool value,
    required ValueChanged<bool> onChanged,
  }) {
    return M3eSwitchListTile(
      title: Text(title),
      subtitle: subtitle != null ? Text(subtitle) : null,
      secondary: Icon(
        icon,
        color: value
            ? context.emphasis.accent
            : theme.colorScheme.onSurfaceVariant,
      ),
      value: value,
      onChanged: onChanged,
    );
  }

  Widget _buildSectionHeader(ThemeData theme, String title, IconData icon) {
    return Row(
      children: [
        Icon(icon, size: 18, color: context.emphasis.accent),
        const SizedBox(width: 8),
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w500,
          ),
        ),
      ],
    );
  }
}
