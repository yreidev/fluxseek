import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../navigation/nav_action_bus.dart';
import '../../pages/appearance_page.dart';
import '../../providers/preferences_provider.dart';
import '../../utils/dialog_utils.dart';
import '../settings_model.dart';

/// 兼容旧 provider 接口，直接同步读写 [preferencesProvider]。
class BottomNavBoolPrefNotifier extends StateNotifier<bool> {
  BottomNavBoolPrefNotifier(super.initial, this._setter);

  final Future<void> Function(bool enabled) _setter;

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    await _setter(enabled);
  }
}

/// 无文字底栏开关（开启后隐藏标签并收窄至 56dp 高度，与 [preferencesProvider] 统一）。
final bottomNavLabellessProvider =
    StateNotifierProvider<BottomNavBoolPrefNotifier, bool>((ref) {
      final value = ref.watch(
        preferencesProvider.select((p) => p.bottomNavLabelless),
      );
      return BottomNavBoolPrefNotifier(
        value,
        ref.read(preferencesProvider.notifier).setBottomNavLabelless,
      );
    });

/// 悬浮胶囊底栏开关（关闭柔光玻璃时自动降级为实色胶囊，与 [preferencesProvider] 统一）。
final bottomNavFloatingProvider =
    StateNotifierProvider<BottomNavBoolPrefNotifier, bool>((ref) {
      final value = ref.watch(
        preferencesProvider.select((p) => p.bottomNavFloating),
      );
      return BottomNavBoolPrefNotifier(
        value,
        ref.read(preferencesProvider.notifier).setBottomNavFloating,
      );
    });

String _shellMotionLookup(
  BuildContext context,
  String snakeKey,
  String zhFallback,
  String enFallback,
) {
  final dynamic value = context.l10n['shell_motion_ux.$snakeKey'];
  if (value is String && value.isNotEmpty) return value;
  return Localizations.localeOf(context).languageCode == 'en'
      ? enFallback
      : zhFallback;
}

/// 底栏设置数据声明
///
/// 负责“外观”和“手势”两组开关/动作选择。布局编辑 UI 在
/// [BottomNavSettingsPage] 内手写。
List<SettingsGroup> buildBottomNavGroups(BuildContext context) {
  final l10n = context.l10n;
  return [
    SettingsGroup(
      title: l10n.shellMotionUx_bottomNavAppearanceGroup,
      icon: Symbols.palette_rounded,
      items: [
        SwitchModel(
          id: 'bottomNavLabelless',
          title: l10n.shellMotionUx_bottomNavLabelless,
          subtitle: l10n.shellMotionUx_bottomNavLabellessDesc,
          icon: Symbols.label_off_rounded,
          getValue: (ref) =>
              ref.watch(preferencesProvider.select((p) => p.bottomNavLabelless)),
          onChanged: (ref, value) => ref
              .read(preferencesProvider.notifier)
              .setBottomNavLabelless(value),
        ),
        SwitchModel(
          id: 'bottomNavFloating',
          title: l10n.shellMotionUx_bottomNavFloating,
          subtitle: l10n.shellMotionUx_bottomNavFloatingDesc,
          icon: Symbols.dock_to_bottom_rounded,
          getValue: (ref) =>
              ref.watch(preferencesProvider.select((p) => p.bottomNavFloating)),
          onChanged: (ref, value) => ref
              .read(preferencesProvider.notifier)
              .setBottomNavFloating(value),
        ),
        ActionModel(
          id: 'glassSettings',
          title: _shellMotionLookup(
            context,
            'shell_motion_ux_glass',
            '柔光玻璃',
            'Glass effects',
          ),
          subtitle: _shellMotionLookup(
            context,
            'shell_motion_ux_glass_settings_entry',
            '前往外观设置，统一调整底栏与浮层的柔光玻璃效果。',
            'Open Appearance to adjust glass effects for the bottom navigation bar and floating surfaces together.',
          ),
          icon: Symbols.blur_on_rounded,
          onTap: (ctx, ref) => Navigator.push(
            ctx,
            InteractionPageRoute(
              builder: (_) => const AppearancePage(highlightId: 'glassEnabled'),
            ),
          ),
        ),
      ],
    ),
    SettingsGroup(
      title: l10n.bottomNav_gesturesGroup,
      icon: Symbols.touch_app_rounded,
      items: [
        ActionModel(
          id: 'bottomSingleTapAction',
          title: l10n.bottomNav_singleTapAction,
          subtitle: l10n.bottomNav_singleTapActionDesc,
          icon: Symbols.radio_button_checked_rounded,
          getDynamicSubtitle: (ref) =>
              ref.watch(preferencesProvider).bottomSingleTapAction.label,
          onTap: (ctx, ref) => _pickAction(
            ctx,
            ref,
            isDouble: false,
            current: ref.read(preferencesProvider).bottomSingleTapAction,
          ),
        ),
        ActionModel(
          id: 'bottomDoubleTapAction',
          title: l10n.bottomNav_doubleTapAction,
          subtitle: l10n.bottomNav_doubleTapActionDesc,
          icon: Symbols.double_arrow_rounded,
          getDynamicSubtitle: (ref) =>
              ref.watch(preferencesProvider).bottomDoubleTapAction.label,
          onTap: (ctx, ref) => _pickAction(
            ctx,
            ref,
            isDouble: true,
            current: ref.read(preferencesProvider).bottomDoubleTapAction,
          ),
        ),
      ],
    ),
  ];
}

Future<void> _pickAction(
  BuildContext context,
  WidgetRef ref, {
  required bool isDouble,
  required NavTapAction current,
}) async {
  final chosen = await showAppDialog<NavTapAction>(
    context: context,
    builder: (dialogContext) => SimpleDialog(
      title: Text(dialogContext.l10n.bottomNav_actionPickerTitle),
      children: [
        for (final action in NavTapAction.values)
          _ActionOptionTile(
            action: action,
            selected: action == current,
            onTap: () => Navigator.pop(dialogContext, action),
          ),
      ],
    ),
  );
  if (chosen == null) return;
  final notifier = ref.read(preferencesProvider.notifier);
  if (isDouble) {
    await notifier.setBottomDoubleTapAction(chosen);
  } else {
    await notifier.setBottomSingleTapAction(chosen);
  }
}

class _ActionOptionTile extends StatelessWidget {
  const _ActionOptionTile({
    required this.action,
    required this.selected,
    required this.onTap,
  });

  final NavTapAction action;
  final bool selected;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final icon = action.icon;
    return ListTile(
      leading: icon != null
          ? Icon(
              icon,
              color: selected
                  ? context.emphasis.selected
                  : theme.colorScheme.onSurfaceVariant,
            )
          : Icon(
              Symbols.block_rounded,
              color: theme.colorScheme.onSurfaceVariant,
            ),
      title: Text(action.label),
      trailing: selected
          ? Icon(Symbols.check_rounded, color: context.emphasis.selected)
          : null,
      onTap: onTap,
    );
  }
}
