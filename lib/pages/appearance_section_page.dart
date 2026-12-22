import 'dart:async';
import 'dart:io';
import 'dart:ui';

import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:image_picker/image_picker.dart';
import 'package:m3e_ui/m3e_ui.dart';
import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../providers/theme_provider.dart';
import '../services/data_management/cache_size_service.dart';
import '../services/fonts/font_catalog.dart';
import '../services/fonts/font_download_service.dart';
import '../services/fonts/font_sources.dart';
import '../services/toast_service.dart';
import '../settings/definitions/appearance_defs.dart';
import '../settings/settings_model.dart';
import '../settings/settings_renderer.dart';
import '../theme/app_background.dart';
import '../theme/shape_presets.dart';
import '../utils/dialog_utils.dart';
import '../widgets/common/app_background_layer.dart';
import '../widgets/theme/theme_preview_card.dart';
import '../widgets/theme/topic_card_preview.dart';
import 'theme_gallery_page.dart';

/// 外观设置子板块详情页（5 大板块：主题库 / 配色 / 字体 / 背景与动效 / 界面）。
///
/// 内置顶部实时预览卡、按需字体双槽位下载器与背景图/纸张纹理选择器。
class AppearanceSectionPage extends ConsumerStatefulWidget {
  const AppearanceSectionPage({
    super.key,
    required this.section,
    this.highlightId,
  });

  final AppearanceSection section;
  final String? highlightId;

  @override
  ConsumerState<AppearanceSectionPage> createState() =>
      _AppearanceSectionPageState();
}

class _AppearanceSectionPageState extends ConsumerState<AppearanceSectionPage> {
  final Map<String, GlobalKey> _itemKeys = {};
  String? _highlightedId;
  Timer? _highlightTimer;

  // 背景滑块拖动期间保持内存态实时预览，松手后防抖提交一次持久化与离线烘焙
  Timer? _blurReleaseDebounce;
  Timer? _blurTapCommitDebounce;
  Timer? _scrimLightTapDebounce;
  Timer? _scrimDarkTapDebounce;
  bool _isDraggingBlur = false;
  bool _isDraggingScrimLight = false;
  bool _isDraggingScrimDark = false;
  double? _draggingBlurSigma;
  double? _draggingScrimLight;
  double? _draggingScrimDark;

  @override
  void initState() {
    super.initState();
    if (widget.highlightId != null) {
      _highlightedId = widget.highlightId;
      WidgetsBinding.instance.addPostFrameCallback((_) => _scrollToHighlight());
    }
  }

  @override
  void dispose() {
    _highlightTimer?.cancel();
    _blurReleaseDebounce?.cancel();
    _blurTapCommitDebounce?.cancel();
    _scrimLightTapDebounce?.cancel();
    _scrimDarkTapDebounce?.cancel();
    AppBackgroundLayer.previewBlurSigmaNotifier.value = null;
    AppBackgroundLayer.previewScrimLightNotifier.value = null;
    AppBackgroundLayer.previewScrimDarkNotifier.value = null;
    AppBackgroundLayer.adjustingNotifier.value = false;
    super.dispose();
  }

  void _scrollToHighlight() {
    if (!mounted) return;
    final key = _itemKeys[_highlightedId];
    if (key?.currentContext != null) {
      Scrollable.ensureVisible(
        key!.currentContext!,
        duration: const Duration(milliseconds: 300),
        curve: Curves.easeInOut,
        alignment: 0.3,
      );
    }
    _highlightTimer?.cancel();
    _highlightTimer = Timer(const Duration(seconds: 2), () {
      if (mounted) setState(() => _highlightedId = null);
    });
  }

  String _sectionTitle(AppLocalizations l10n) => switch (widget.section) {
    AppearanceSection.themeGallery => l10n.settingsExportUx_secTheme,
    AppearanceSection.colors => l10n.settingsExportUx_secColors,
    AppearanceSection.fonts => l10n.settingsExportUx_secFonts,
    AppearanceSection.backgroundMotion => l10n.settingsExportUx_secBackground,
    AppearanceSection.interface => l10n.settingsExportUx_secInterface,
  };

  Widget _wrapHighlight(ThemeData theme, String id, Widget child) {
    final key = _itemKeys.putIfAbsent(id, () => GlobalKey());
    final isHighlighted = _highlightedId == id;
    return AnimatedContainer(
      key: ValueKey('appearance_hl_$id'),
      duration: const Duration(milliseconds: 450),
      color: isHighlighted
          ? theme.colorScheme.primaryContainer.withValues(alpha: 0.38)
          : Colors.transparent,
      child: KeyedSubtree(key: key, child: child),
    );
  }

  Widget _buildHeader(ThemeData theme, String title, IconData icon) {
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

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final theme = Theme.of(context);
    final groups = buildAppearanceGroupsForSection(context, widget.section);

    return Scaffold(
      appBar: AppBar(title: Text(_sectionTitle(l10n))),
      body: ListView(
        padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
        scrollCacheExtent: widget.highlightId != null
            ? const ScrollCacheExtent.pixels(double.maxFinite)
            : null,
        children: [
          ...switch (widget.section) {
            AppearanceSection.themeGallery => _buildThemeGalleryExtras(
              context,
              theme,
            ),
            AppearanceSection.colors => _buildColorExtras(context, theme),
            AppearanceSection.fonts => const [_AppearanceFontsSection()],
            AppearanceSection.backgroundMotion => _buildBackgroundExtras(
              context,
              theme,
            ),
            AppearanceSection.interface => _buildInterfaceExtras(
              context,
              theme,
            ),
          },
          for (final group in groups)
            if (group.items.any(
              (item) => item is! PlatformConditionalModel || item.shouldShow,
            )) ...[
              _buildHeader(theme, group.title, group.icon),
              const SizedBox(height: 12),
              if (group.wrapInCard)
                SegmentedCardGroup(
                  gap: 3,
                  children: [
                    for (final item in group.items)
                      if (item is! PlatformConditionalModel || item.shouldShow)
                        _wrapHighlight(
                          theme,
                          item is PlatformConditionalModel
                              ? item.inner.id
                              : item.id,
                          SettingsRenderer(
                            model: item is PlatformConditionalModel
                                ? item.inner
                                : item,
                          ),
                        ),
                  ],
                )
              else
                Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    for (final item in group.items)
                      if (item is! PlatformConditionalModel || item.shouldShow)
                        _wrapHighlight(
                          theme,
                          item is PlatformConditionalModel
                              ? item.inner.id
                              : item.id,
                          SettingsRenderer(
                            model: item is PlatformConditionalModel
                                ? item.inner
                                : item,
                          ),
                        ),
                  ],
                ),
              const SizedBox(height: 24),
            ],
        ],
      ),
    );
  }

  List<Widget> _buildThemeGalleryExtras(
    BuildContext context,
    ThemeData theme,
  ) {
    final l10n = context.l10n;
    final cs = theme.colorScheme;
    final themeState = ref.watch(themeProvider);
    final activeName = ThemePreviewCard.resolveThemeDisplayName(
      context,
      themeState.activeThemeSpec,
    );

    return [
      SegmentedCardGroup(
        children: [
          ListTile(
            key: const ValueKey('appearance_theme_gallery_entry'),
            leading: Container(
              width: 40,
              height: 40,
              decoration: ShapeDecoration(
                shape: RoundedSuperellipseBorder(
                  borderRadius: context.shapes.borderRadius(10),
                ),
                gradient: LinearGradient(
                  colors: [cs.primary, cs.tertiary],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
              ),
              child: Icon(
                Symbols.palette_rounded,
                color: cs.onPrimary,
                size: 20,
              ),
            ),
            title: Text(l10n.themeGallery_entryTitle),
            subtitle: Text('$activeName · ${l10n.themeGallery_entrySubtitle}'),
            trailing: const Icon(Symbols.chevron_right_rounded),
            onTap: () => Navigator.push<void>(
              context,
              InteractionPageRoute(builder: (_) => const ThemeGalleryPage()),
            ),
          ),
        ],
      ),
      const SizedBox(height: 24),
    ];
  }

  List<Widget> _buildColorExtras(BuildContext context, ThemeData theme) {
    final l10n = context.l10n;
    final cs = theme.colorScheme;
    final themeState = ref.watch(themeProvider);
    final notifier = ref.read(themeProvider.notifier);
    final activeSpec = themeState.activeThemeSpec;

    return [
      // 实时配色预览卡
      _buildHeader(
        theme,
        l10n.settingsExportUx_livePreview,
        Symbols.preview_rounded,
      ),
      const SizedBox(height: 10),
      Container(
        padding: const EdgeInsets.all(16),
        decoration: ShapeDecoration(
          color: cs.surfaceContainerLow,
          shape: RoundedSuperellipseBorder(
            borderRadius: context.shapes.borderRadius(20),
            side: BorderSide(color: cs.outlineVariant.withValues(alpha: 0.4)),
          ),
        ),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                CircleAvatar(
                  radius: 16,
                  backgroundColor: cs.primaryContainer,
                  child: Icon(
                    Symbols.palette_rounded,
                    size: 18,
                    color: cs.onPrimaryContainer,
                  ),
                ),
                const SizedBox(width: 10),
                Expanded(
                  child: Text(
                    ThemePreviewCard.resolveThemeDisplayName(context, activeSpec),
                    style: theme.textTheme.titleSmall?.copyWith(
                      fontWeight: FontWeight.w600,
                    ),
                  ),
                ),
                FilledButton.tonal(
                  onPressed: () {},
                  child: const Text('Tonal'),
                ),
              ],
            ),
            const SizedBox(height: 12),
            Wrap(
              spacing: 8,
              runSpacing: 8,
              children: [
                _colorRolePill('Primary', cs.primary, cs.onPrimary),
                _colorRolePill('Secondary', cs.secondary, cs.onSecondary),
                _colorRolePill('Tertiary', cs.tertiary, cs.onTertiary),
              ],
            ),
          ],
        ),
      ),
      const SizedBox(height: 20),

      SegmentedCardGroup(
        children: [
          _wrapHighlight(
            theme,
            'pureBlack',
            M3eSwitchListTile(
              secondary: const Icon(Symbols.contrast_rounded),
              title: Text(l10n.themeGallery_pureBlack),
              subtitle: Text(
                activeSpec.supportsPureBlack
                    ? l10n.themeGallery_pureBlackDesc
                    : l10n.themeGallery_pureBlackUnsupported,
              ),
              value: themeState.pureBlack,
              onChanged: activeSpec.supportsPureBlack
                  ? (v) {
                      HapticFeedback.selectionClick();
                      notifier.setPureBlack(v);
                    }
                  : null,
            ),
          ),
          _wrapHighlight(
            theme,
            'neutralSurface',
            M3eSwitchListTile(
              secondary: const Icon(Symbols.grain_rounded),
              title: Text(l10n.themeGallery_neutralSurface),
              subtitle: Text(l10n.themeGallery_neutralSurfaceDesc),
              value: themeState.neutralSurface,
              onChanged: activeSpec.isGenerated
                  ? (v) {
                      HapticFeedback.selectionClick();
                      notifier.setNeutralSurface(v);
                    }
                  : null,
            ),
          ),
        ],
      ),
      const SizedBox(height: 24),
    ];
  }

  Widget _colorRolePill(String label, Color bg, Color fg) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
      decoration: BoxDecoration(
        color: bg,
        borderRadius: BorderRadius.circular(20),
      ),
      child: Text(
        label,
        style: TextStyle(color: fg, fontSize: 12, fontWeight: FontWeight.w600),
      ),
    );
  }

  List<Widget> _buildBackgroundExtras(BuildContext context, ThemeData theme) {
    final l10n = context.l10n;
    final bg = ref.watch(appBackgroundProvider);
    final bgNotifier = ref.read(appBackgroundProvider.notifier);
    final paperEnabled = ref.watch(paperTextureEnabledProvider);
    final paperNotifier = ref.read(paperTextureEnabledProvider.notifier);
    final m3eEnabled = ref.watch(themeProvider.select((s) => s.m3eEnabled));
    final brightness = theme.brightness;
    final scrimColor = brightness == Brightness.light ? Colors.white : Colors.black;
    final displayScrimLight = _draggingScrimLight ?? bg.scrimLight;
    final displayScrimDark = _draggingScrimDark ?? bg.scrimDark;
    final displayBlurSigma = _draggingBlurSigma ?? bg.blurSigma;
    final scrimOpacity = brightness == Brightness.light
        ? displayScrimLight
        : displayScrimDark;

    final fallbackGradient = Container(
      decoration: BoxDecoration(
        gradient: LinearGradient(
          colors: [
            theme.colorScheme.primaryContainer,
            theme.colorScheme.tertiaryContainer,
          ],
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
        ),
      ),
    );

    Widget previewImage;
    if (bg.hasImage) {
      final rawImage = Image.file(
        File(bg.imagePath!),
        fit: BoxFit.cover,
        gaplessPlayback: true,
        errorBuilder: (_, _, _) => fallbackGradient,
      );
      previewImage = displayBlurSigma > 0.1
          ? ImageFiltered(
              imageFilter: ImageFilter.blur(
                sigmaX: displayBlurSigma,
                sigmaY: displayBlurSigma,
              ),
              child: rawImage,
            )
          : rawImage;
    } else {
      previewImage = fallbackGradient;
    }

    return [
      // 背景实时预览卡
      _buildHeader(
        theme,
        l10n.settingsExportUx_livePreview,
        Symbols.preview_rounded,
      ),
      const SizedBox(height: 10),
      ClipRSuperellipse(
        borderRadius: context.shapes.borderRadius(20),
        child: SizedBox(
          height: 124,
          child: Stack(
            fit: StackFit.expand,
            children: [
              previewImage,
              ColoredBox(color: scrimColor.withValues(alpha: scrimOpacity)),
              if (paperEnabled)
                IgnorePointer(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      color: theme.colorScheme.onSurface.withValues(alpha: 0.04),
                    ),
                  ),
                ),
              Center(
                child: Text(
                  l10n.settingsExportUx_bgPreviewHint,
                  style: theme.textTheme.bodyMedium?.copyWith(
                    fontWeight: FontWeight.w600,
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
      const SizedBox(height: 20),

      SegmentedCardGroup(
        children: [
          _wrapHighlight(
            theme,
            'backgroundImage',
            ListTile(
              leading: const Icon(Symbols.wallpaper_rounded),
              title: Text(l10n.settingsExportUx_bgImage),
              subtitle: Text(
                bg.hasImage
                    ? bg.imagePath!.split(Platform.pathSeparator).last
                    : l10n.settingsExportUx_bgImageNone,
                maxLines: 1,
                overflow: TextOverflow.ellipsis,
              ),
              trailing: Wrap(
                spacing: 4,
                children: [
                  TextButton(
                    onPressed: () async {
                      try {
                        final picked = await ImagePicker().pickImage(
                          source: ImageSource.gallery,
                        );
                        if (picked != null) {
                          AppBackgroundLayer.clearCache();
                          await bgNotifier.setImageFromFile(picked.path);
                        }
                      } catch (e) {
                        ToastService.showError(e.toString());
                      }
                    },
                    child: Text(l10n.settingsExportUx_bgPickImage),
                  ),
                  if (bg.hasImage)
                    IconButton(
                      icon: const Icon(Symbols.close_rounded, size: 18),
                      tooltip: l10n.settingsExportUx_bgClearImage,
                      onPressed: () {
                        AppBackgroundLayer.clearCache();
                        bgNotifier.clearImage();
                      },
                    ),
                ],
              ),
            ),
          ),
          Padding(
            key: const ValueKey('bg_scrim_light'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(l10n.settingsExportUx_bgScrimLight)),
                    Text('${(displayScrimLight * 100).round()}%'),
                  ],
                ),
                Slider(
                  value: displayScrimLight,
                  onChangeStart: (_) {
                    _scrimLightTapDebounce?.cancel();
                    _isDraggingScrimLight = true;
                  },
                  onChanged: (v) {
                    setState(() => _draggingScrimLight = v);
                    AppBackgroundLayer.previewScrimLightNotifier.value = v;
                    if (!_isDraggingScrimLight) {
                      _scrimLightTapDebounce?.cancel();
                      _scrimLightTapDebounce = Timer(
                        const Duration(milliseconds: 160),
                        () {
                          unawaited(bgNotifier.setScrimLight(v));
                          AppBackgroundLayer.previewScrimLightNotifier.value =
                              null;
                          if (mounted) {
                            setState(() => _draggingScrimLight = null);
                          }
                        },
                      );
                    }
                  },
                  onChangeEnd: (v) {
                    _isDraggingScrimLight = false;
                    _scrimLightTapDebounce?.cancel();
                    unawaited(bgNotifier.setScrimLight(v));
                    AppBackgroundLayer.previewScrimLightNotifier.value = null;
                    setState(() => _draggingScrimLight = null);
                  },
                ),
              ],
            ),
          ),
          Padding(
            key: const ValueKey('bg_scrim_dark'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(l10n.settingsExportUx_bgScrimDark)),
                    Text('${(displayScrimDark * 100).round()}%'),
                  ],
                ),
                Slider(
                  value: displayScrimDark,
                  onChangeStart: (_) {
                    _scrimDarkTapDebounce?.cancel();
                    _isDraggingScrimDark = true;
                  },
                  onChanged: (v) {
                    setState(() => _draggingScrimDark = v);
                    AppBackgroundLayer.previewScrimDarkNotifier.value = v;
                    if (!_isDraggingScrimDark) {
                      _scrimDarkTapDebounce?.cancel();
                      _scrimDarkTapDebounce = Timer(
                        const Duration(milliseconds: 160),
                        () {
                          unawaited(bgNotifier.setScrimDark(v));
                          AppBackgroundLayer.previewScrimDarkNotifier.value =
                              null;
                          if (mounted) {
                            setState(() => _draggingScrimDark = null);
                          }
                        },
                      );
                    }
                  },
                  onChangeEnd: (v) {
                    _isDraggingScrimDark = false;
                    _scrimDarkTapDebounce?.cancel();
                    unawaited(bgNotifier.setScrimDark(v));
                    AppBackgroundLayer.previewScrimDarkNotifier.value = null;
                    setState(() => _draggingScrimDark = null);
                  },
                ),
              ],
            ),
          ),
          Padding(
            key: const ValueKey('bg_blur_sigma'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  children: [
                    Expanded(child: Text(l10n.settingsExportUx_bgBlurSigma)),
                    Text(displayBlurSigma.toStringAsFixed(1)),
                  ],
                ),
                Slider(
                  value: displayBlurSigma,
                  max: AppBackground.maxBlurSigma,
                  onChangeStart: (_) {
                    _blurReleaseDebounce?.cancel();
                    _blurTapCommitDebounce?.cancel();
                    _isDraggingBlur = true;
                    AppBackgroundLayer.adjustingNotifier.value = true;
                  },
                  onChanged: (v) {
                    setState(() => _draggingBlurSigma = v);
                    AppBackgroundLayer.previewBlurSigmaNotifier.value = v;
                    if (!_isDraggingBlur) {
                      AppBackgroundLayer.adjustingNotifier.value = true;
                      _blurTapCommitDebounce?.cancel();
                      _blurTapCommitDebounce = Timer(
                        const Duration(milliseconds: 200),
                        () {
                          unawaited(bgNotifier.setBlurSigma(v));
                          AppBackgroundLayer.previewBlurSigmaNotifier.value =
                              null;
                          AppBackgroundLayer.adjustingNotifier.value = false;
                          if (mounted) {
                            setState(() => _draggingBlurSigma = null);
                          }
                        },
                      );
                    }
                  },
                  onChangeEnd: (v) {
                    _isDraggingBlur = false;
                    _blurTapCommitDebounce?.cancel();
                    unawaited(bgNotifier.setBlurSigma(v));
                    AppBackgroundLayer.previewBlurSigmaNotifier.value = null;
                    setState(() => _draggingBlurSigma = null);
                    _blurReleaseDebounce?.cancel();
                    _blurReleaseDebounce = Timer(
                      const Duration(milliseconds: 120),
                      () {
                        if (!_isDraggingBlur) {
                          AppBackgroundLayer.adjustingNotifier.value = false;
                        }
                      },
                    );
                  },
                ),
              ],
            ),
          ),
          _wrapHighlight(
            theme,
            'paperTexture',
            M3eSwitchListTile(
              secondary: const Icon(Symbols.texture_rounded),
              title: Text(l10n.settingsExportUx_paperTexture),
              subtitle: Text(l10n.settingsExportUx_paperTextureDesc),
              value: paperEnabled,
              onChanged: (v) {
                HapticFeedback.selectionClick();
                paperNotifier.setEnabled(v);
              },
            ),
          ),
          _wrapHighlight(
            theme,
            'm3eEnabled',
            M3eSwitchListTile(
              secondary: const Icon(Symbols.animation_rounded),
              title: Text(l10n.themeGallery_m3eEnabled),
              subtitle: Text(l10n.themeGallery_m3eEnabledDesc),
              value: m3eEnabled,
              onChanged: (v) {
                HapticFeedback.selectionClick();
                ref.read(themeProvider.notifier).setM3eEnabled(v);
              },
            ),
          ),
        ],
      ),
      const SizedBox(height: 24),
    ];
  }

  String _avatarLayoutDesc(
    BuildContext context,
    TopicCardAvatarLayout layout,
  ) {
    final key = layout == TopicCardAvatarLayout.inline
        ? 'shell_motion_ux.shell_motion_ux_avatar_inline_desc'
        : 'shell_motion_ux.shell_motion_ux_avatar_column_desc';
    final dynamic resolved = context.l10n[key];
    if (resolved is String && resolved.isNotEmpty) return resolved;
    final isEn = Localizations.localeOf(context).languageCode == 'en';
    if (layout == TopicCardAvatarLayout.inline) {
      return isEn
          ? 'Inline avatar (32px, default) aligned with author and metadata'
          : '行内头像（32px，默认），与作者和元信息同行排列';
    }
    return isEn
        ? 'Dedicated left column (40px) with title and metadata on the right'
        : '左侧独立列（40px），标题与元信息位于右侧';
  }

  List<Widget> _buildInterfaceExtras(BuildContext context, ThemeData theme) {
    final l10n = context.l10n;
    final themeState = ref.watch(themeProvider);
    final notifier = ref.read(themeProvider.notifier);
    final config = themeState.topicCardConfig;

    return [
      _buildHeader(
        theme,
        l10n.themeGallery_topicCardSection,
        Symbols.view_agenda_rounded,
      ),
      const SizedBox(height: 10),
      TopicCardPreview(config: config),
      const SizedBox(height: 12),

      SegmentedCardGroup(
        children: [
          _wrapHighlight(
            theme,
            'shapePreset',
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 12, 16, 12),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    l10n.themeGallery_shapePreset,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                  const SizedBox(height: 8),
                  Wrap(
                    spacing: 8,
                    runSpacing: 8,
                    children: [
                      ChoiceChip(
                        label: Text(l10n.themeGallery_shapeFollowTheme),
                        selected: themeState.shapeOverride == null,
                        onSelected: (_) => notifier.setShapeOverride(null),
                      ),
                      for (final preset in ShapePreset.values)
                        ChoiceChip(
                          label: Text(switch (preset) {
                            ShapePreset.standard =>
                              l10n.themeGallery_shapeStandard,
                            ShapePreset.compact =>
                              l10n.themeGallery_shapeCompact,
                            ShapePreset.sharp => l10n.themeGallery_shapeSharp,
                          }),
                          selected: themeState.shapeOverride == preset,
                          onSelected: (_) => notifier.setShapeOverride(preset),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          ),
          _wrapHighlight(
            theme,
            'topicCard',
            Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                  child: Text(
                    l10n.themeGallery_avatarLayout,
                    style: theme.textTheme.bodyMedium?.copyWith(
                      fontWeight: FontWeight.w500,
                    ),
                  ),
                ),
                RadioGroup<TopicCardAvatarLayout>(
                  groupValue: config.avatarLayout,
                  onChanged: (next) {
                    if (next == null) return;
                    HapticFeedback.selectionClick();
                    notifier.setTopicCardConfig(
                      config.copyWith(avatarLayout: next),
                    );
                  },
                  child: Column(
                    children: [
                      RadioListTile<TopicCardAvatarLayout>(
                        value: TopicCardAvatarLayout.inline,
                        title: Text(l10n.themeGallery_avatarInline),
                        subtitle: Text(
                          _avatarLayoutDesc(
                            context,
                            TopicCardAvatarLayout.inline,
                          ),
                        ),
                      ),
                      RadioListTile<TopicCardAvatarLayout>(
                        value: TopicCardAvatarLayout.column,
                        title: Text(l10n.themeGallery_avatarColumn),
                        subtitle: Text(
                          _avatarLayoutDesc(
                            context,
                            TopicCardAvatarLayout.column,
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            key: const ValueKey('topic_card_title_size'),
            padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
            child: Column(
              children: [
                Row(
                  children: [
                    Expanded(child: Text(l10n.themeGallery_titleFontSize)),
                    Text(
                      config.titleFontSize.toStringAsFixed(1),
                      style: theme.textTheme.labelMedium,
                    ),
                  ],
                ),
                Slider(
                  value: config.titleFontSize,
                  min: TopicCardDisplayConfig.minTitleFontSize,
                  max: TopicCardDisplayConfig.maxTitleFontSize,
                  divisions: 10,
                  onChanged: (v) => notifier.setTopicCardConfig(
                    config.copyWith(titleFontSize: v),
                  ),
                ),
              ],
            ),
          ),
          M3eSwitchListTile(
            key: const ValueKey('tc_author'),
            title: Text(l10n.themeGallery_showAuthor),
            value: config.showAuthor,
            onChanged: (v) =>
                notifier.setTopicCardConfig(config.copyWith(showAuthor: v)),
          ),
          M3eSwitchListTile(
            key: const ValueKey('tc_tags'),
            title: Text(l10n.themeGallery_showTags),
            value: config.showTags,
            onChanged: (v) =>
                notifier.setTopicCardConfig(config.copyWith(showTags: v)),
          ),
          M3eSwitchListTile(
            key: const ValueKey('tc_replies'),
            title: Text(l10n.themeGallery_showReplies),
            value: config.showReplies,
            onChanged: (v) =>
                notifier.setTopicCardConfig(config.copyWith(showReplies: v)),
          ),
          M3eSwitchListTile(
            key: const ValueKey('tc_likes'),
            title: Text(l10n.themeGallery_showLikes),
            value: config.showLikes,
            onChanged: (v) =>
                notifier.setTopicCardConfig(config.copyWith(showLikes: v)),
          ),
          M3eSwitchListTile(
            key: const ValueKey('tc_views'),
            title: Text(l10n.themeGallery_showViews),
            value: config.showViews,
            onChanged: (v) =>
                notifier.setTopicCardConfig(config.copyWith(showViews: v)),
          ),
          M3eSwitchListTile(
            key: const ValueKey('tc_excerpt'),
            title: Text(l10n.themeGallery_showExcerpt),
            value: config.showExcerpt,
            onChanged: (v) =>
                notifier.setTopicCardConfig(config.copyWith(showExcerpt: v)),
          ),
          if (config.showExcerpt)
            Padding(
              key: const ValueKey('tc_excerpt_lines'),
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Row(
                children: [
                  Expanded(child: Text(l10n.themeGallery_excerptLines)),
                  Wrap(
                    spacing: 6,
                    children: [
                      for (final lines in const [1, 2, 3])
                        ChoiceChip(
                          label: Text(l10n.themeGallery_linesCount(lines)),
                          selected: config.maxCollapsedLines == lines,
                          visualDensity: VisualDensity.compact,
                          onSelected: (_) => notifier.setTopicCardConfig(
                            config.copyWith(maxCollapsedLines: lines),
                          ),
                        ),
                    ],
                  ),
                ],
              ),
            ),
          M3eSwitchListTile(
            key: const ValueKey('tc_anim_avatar'),
            title: Text(l10n.themeGallery_animatedAvatar),
            subtitle: Text(l10n.themeGallery_animatedAvatarDesc),
            value: config.animatedAvatar,
            onChanged: (v) =>
                notifier.setTopicCardConfig(config.copyWith(animatedAvatar: v)),
          ),
          ListTile(
            key: const ValueKey('appearance_reset'),
            leading: const Icon(Symbols.restart_alt_rounded),
            title: Text(l10n.themeGallery_resetAppearance),
            subtitle: Text(l10n.themeGallery_resetAppearanceDesc),
            onTap: () => _confirmReset(context),
          ),
        ],
      ),
      const SizedBox(height: 24),
    ];
  }

  Future<void> _confirmReset(BuildContext context) async {
    final l10n = context.l10n;
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (dialogContext) => AlertDialog(
        title: Text(l10n.themeGallery_resetConfirmTitle),
        content: Text(l10n.themeGallery_resetConfirmBody),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(dialogContext, false),
            child: Text(l10n.themeGallery_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(dialogContext, true),
            child: Text(l10n.themeGallery_confirm),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await ref.read(themeProvider.notifier).resetAppearance();
      if (context.mounted) {
        ToastService.showSuccess(l10n.themeGallery_resetDone);
      }
    }
  }
}

/// 按需下载字体双槽位（正文 / 代码等宽）与镜像源配置区。
class _AppearanceFontsSection extends StatefulWidget {
  const _AppearanceFontsSection();

  @override
  State<_AppearanceFontsSection> createState() =>
      _AppearanceFontsSectionState();
}

class _AppearanceFontsSectionState extends State<_AppearanceFontsSection> {
  final _service = FontDownloadService.instance;
  List<FontCatalogEntry> _catalog = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _service.addListener(_onServiceChange);
    _init();
  }

  @override
  void dispose() {
    _service.removeListener(_onServiceChange);
    super.dispose();
  }

  void _onServiceChange() {
    if (mounted) setState(() {});
  }

  Future<void> _init() async {
    await _service.init();
    await _service.refreshInstalled();
    final entries = await FontCatalog.load();
    if (!mounted) return;
    setState(() {
      _catalog = entries;
      _loading = false;
    });
  }

  Future<void> _showMirrorDialog() async {
    var mode = _service.sourceMode;
    final customController = TextEditingController(text: _service.customTemplate);
    String? errorText;
    try {
      await showAppDialog<void>(
        context: context,
        builder: (ctx) => StatefulBuilder(
          builder: (ctx, setDialogState) => AlertDialog(
            title: Text(ctx.l10n.settingsExportUx_fontMirrorSource),
            content: SingleChildScrollView(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  RadioGroup<FontSourceMode>(
                    groupValue: mode,
                    onChanged: (next) {
                      if (next != null) {
                        setDialogState(() {
                          mode = next;
                          errorText = null;
                        });
                      }
                    },
                    child: Column(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        RadioListTile<FontSourceMode>(
                          value: FontSourceMode.auto,
                          title: Text(ctx.l10n.settingsExportUx_fontMirrorAuto),
                          dense: true,
                        ),
                        for (final mirror in FontSources.builtinMirrors)
                          RadioListTile<FontSourceMode>(
                            value: mirror.id,
                            title: Text(mirror.label),
                            subtitle: Text(
                              mirror.maxFileSizeBytes != null
                                  ? '≤50 MB · ${mirror.baseHost}'
                                  : mirror.baseHost,
                              style: Theme.of(ctx).textTheme.bodySmall,
                            ),
                            dense: true,
                          ),
                        RadioListTile<FontSourceMode>(
                          value: FontSourceMode.custom,
                          title: Text(ctx.l10n.settingsExportUx_fontMirrorCustom),
                          dense: true,
                        ),
                      ],
                    ),
                  ),
                  if (mode == FontSourceMode.custom) ...[
                    const SizedBox(height: 8),
                    TextField(
                      controller: customController,
                      decoration: InputDecoration(
                        hintText: 'https://cdn.example.com/{pkg}@{ver}/{file}',
                        helperText: ctx.l10n.settingsExportUx_fontCustomTemplateHint,
                        errorText: errorText,
                        border: const OutlineInputBorder(),
                        isDense: true,
                      ),
                    ),
                  ],
                ],
              ),
            ),
            actions: [
              TextButton(
                onPressed: () => Navigator.pop(ctx),
                child: Text(ctx.l10n.common_cancel),
              ),
              FilledButton(
                onPressed: () async {
                  if (mode == FontSourceMode.custom &&
                      !FontSources.isValidCustomTemplate(customController.text)) {
                    setDialogState(
                      () => errorText =
                          ctx.l10n.settingsExportUx_fontCustomTemplateInvalid,
                    );
                    return;
                  }
                  await _service.setSourceConfig(
                    mode: mode,
                    customTemplate: customController.text,
                  );
                  if (ctx.mounted) Navigator.pop(ctx);
                },
                child: Text(ctx.l10n.common_confirm),
              ),
            ],
          ),
        ),
      );
    } finally {
      Future.delayed(const Duration(milliseconds: 300), customController.dispose);
    }
  }

  Future<void> _download(FontCatalogEntry entry) async {
    final locale = Localizations.localeOf(context);
    final name = entry.displayNameFor(locale);
    try {
      await _service.downloadFont(entry);
      await _service.selectFont(entry.slot, entry.id);
      ToastService.showSuccess(S.current.settingsExportUx_fontDownloadDone(name));
    } catch (e) {
      ToastService.showError(
        S.current.settingsExportUx_fontDownloadFailed(e.toString()),
      );
    }
  }

  Future<void> _confirmDelete(FontCatalogEntry entry) async {
    final locale = Localizations.localeOf(context);
    final name = entry.displayNameFor(locale);
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.settingsExportUx_fontDelete),
        content: Text(ctx.l10n.settingsExportUx_fontDeleteConfirm(name)),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.common_cancel),
          ),
          FilledButton(
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            onPressed: () => Navigator.pop(ctx, true),
            child: Text(ctx.l10n.common_delete),
          ),
        ],
      ),
    );
    if (confirmed == true) {
      await _service.deleteFont(entry);
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final cs = theme.colorScheme;
    final bodyFamily = _service.activeFamilyFor(FontSlot.body, _catalog);
    final monoFamily = _service.activeFamilyFor(FontSlot.mono, _catalog);

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(24),
        child: Center(child: CircularProgressIndicator()),
      );
    }

    final bodyEntries = FontCatalog.entriesForSlot(_catalog, FontSlot.body);
    final monoEntries = FontCatalog.entriesForSlot(_catalog, FontSlot.mono);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        // 实时字体预览卡
        Container(
          padding: const EdgeInsets.all(16),
          decoration: BoxDecoration(
            color: cs.surfaceContainerLow,
            borderRadius: BorderRadius.circular(20),
            border: Border.all(color: cs.outlineVariant.withValues(alpha: 0.4)),
          ),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Text(
                l10n.settingsExportUx_livePreview,
                style: theme.textTheme.labelMedium?.copyWith(color: cs.primary),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.settingsExportUx_fontPreviewBodySample,
                style: theme.textTheme.bodyLarge?.copyWith(
                  fontFamily: bodyFamily,
                  height: 1.5,
                ),
              ),
              const SizedBox(height: 10),
              Container(
                width: double.infinity,
                padding: const EdgeInsets.all(10),
                decoration: BoxDecoration(
                  color: cs.surfaceContainerHighest,
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Text(
                  l10n.settingsExportUx_fontPreviewMonoSample,
                  style: theme.textTheme.bodySmall?.copyWith(
                    fontFamily: monoFamily ?? 'monospace',
                  ),
                ),
              ),
              const SizedBox(height: 8),
              Text(
                l10n.settingsExportUx_fontThemeHint,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: cs.onSurfaceVariant,
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),

        // 镜像源配置
        SegmentedCardGroup(
          children: [
            ListTile(
              key: const ValueKey('font_mirror_source'),
              leading: const Icon(Symbols.dns_rounded),
              title: Text(l10n.settingsExportUx_fontMirrorSource),
              subtitle: Text(
                _service.sourceMode == FontSourceMode.auto
                    ? l10n.settingsExportUx_fontMirrorAuto
                    : (_service.sourceMode == FontSourceMode.custom
                          ? l10n.settingsExportUx_fontMirrorCustom
                          : FontSources.mirrorFor(_service.sourceMode)?.label ??
                                _service.sourceMode.name),
              ),
              trailing: const Icon(Symbols.chevron_right_rounded),
              onTap: _showMirrorDialog,
            ),
          ],
        ),
        const SizedBox(height: 20),

        _buildSlotSection(
          context,
          theme,
          title: l10n.settingsExportUx_fontBodySlot,
          slot: FontSlot.body,
          entries: bodyEntries,
        ),
        const SizedBox(height: 20),

        _buildSlotSection(
          context,
          theme,
          title: l10n.settingsExportUx_fontMonoSlot,
          slot: FontSlot.mono,
          entries: monoEntries,
        ),
        const SizedBox(height: 24),
      ],
    );
  }

  Widget _buildSlotSection(
    BuildContext context,
    ThemeData theme, {
    required String title,
    required FontSlot slot,
    required List<FontCatalogEntry> entries,
  }) {
    final l10n = context.l10n;
    final locale = Localizations.localeOf(context);
    final selectedId = _service.selectedIdFor(slot);

    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Text(
          title,
          style: theme.textTheme.titleSmall?.copyWith(
            fontWeight: FontWeight.w600,
          ),
        ),
        const SizedBox(height: 10),
        SegmentedCardGroup(
          children: [
            ListTile(
              key: ValueKey('font_${slot.name}_system'),
              leading: Icon(
                selectedId == null
                    ? Symbols.radio_button_checked_rounded
                    : Symbols.radio_button_unchecked_rounded,
                color: selectedId == null ? theme.colorScheme.primary : null,
              ),
              title: Text(l10n.settingsExportUx_fontFollowTheme),
              onTap: () {
                HapticFeedback.selectionClick();
                _service.selectFont(slot, null);
              },
            ),
            for (final entry in entries)
              _buildFontTile(context, theme, entry, locale, selectedId),
          ],
        ),
      ],
    );
  }

  Widget _buildFontTile(
    BuildContext context,
    ThemeData theme,
    FontCatalogEntry entry,
    Locale locale,
    String? selectedId,
  ) {
    final l10n = context.l10n;
    final installed = _service.isInstalled(entry.id);
    final progress = _service.progressFor(entry.id);
    final selected = selectedId == entry.id && installed;
    final overJsDelivr = entry.size > kJsDelivrMaxFileSizeBytes;
    final subtitleParts = <String>[
      CacheSizeService.formatSize(entry.size),
      if (entry.license.isNotEmpty) entry.license,
      if (installed) l10n.settingsExportUx_fontInstalled,
      if (overJsDelivr) l10n.settingsExportUx_fontJsDelivrSkipped,
    ];

    return ListTile(
      key: ValueKey('font_entry_${entry.id}'),
      leading: Icon(
        selected
            ? Symbols.radio_button_checked_rounded
            : (installed
                  ? Symbols.radio_button_unchecked_rounded
                  : Symbols.cloud_download_rounded),
        color: selected ? theme.colorScheme.primary : null,
      ),
      title: Text(entry.displayNameFor(locale)),
      subtitle: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Text(subtitleParts.join(' · ')),
          if (progress != null) ...[
            const SizedBox(height: 6),
            LinearProgressIndicator(value: progress.fraction),
            const SizedBox(height: 2),
            Text(
              progress.verifying
                  ? l10n.settingsExportUx_fontVerifying
                  : '${l10n.settingsExportUx_fontDownloading} '
                        '${((progress.fraction ?? 0) * 100).round()}%',
              style: theme.textTheme.labelSmall,
            ),
          ],
        ],
      ),
      trailing: progress != null
          ? IconButton(
              icon: const Icon(Symbols.close_rounded),
              onPressed: () => _service.cancelDownload(entry.id),
            )
          : (installed
                ? IconButton(
                    icon: Icon(
                      Symbols.delete_rounded,
                      color: theme.colorScheme.error,
                    ),
                    onPressed: () => _confirmDelete(entry),
                  )
                : FilledButton.tonal(
                    onPressed: () => _download(entry),
                    child: Text(l10n.settingsExportUx_fontDownload),
                  )),
      onTap: installed
          ? () {
              HapticFeedback.selectionClick();
              _service.selectFont(entry.slot, entry.id);
            }
          : null,
    );
  }
}
