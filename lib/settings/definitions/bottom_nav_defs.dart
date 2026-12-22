import 'package:flutter_riverpod/flutter_riverpod.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_riverpod/legacy.dart';
import 'package:material_ui/material_ui.dart';
import 'package:shared_preferences/shared_preferences.dart';

import '../../l10n/s.dart';
import '../../navigation/nav_action_bus.dart';
import '../../providers/preferences_provider.dart';
import '../../providers/theme_provider.dart';
import '../../utils/dialog_utils.dart';
import '../settings_model.dart';

const String _bottomNavLabellessPrefKey = 'pref_bottom_nav_labelless';
const String _bottomNavFloatingPrefKey = 'pref_bottom_nav_floating';

/// 持久化布尔偏好 notifier（用于无需改动 `preferences_provider.dart` 的底栏开关）。
class BottomNavBoolPrefNotifier extends StateNotifier<bool> {
  BottomNavBoolPrefNotifier(this._prefs, this._key, {bool defaultValue = false})
    : super(_prefs.getBool(_key) ?? defaultValue);

  final SharedPreferences _prefs;
  final String _key;

  Future<void> setEnabled(bool enabled) async {
    state = enabled;
    await _prefs.setBool(_key, enabled);
  }
}

/// 无文字底栏开关（开启后隐藏标签并收窄至 56dp 高度）。
final bottomNavLabellessProvider =
    StateNotifierProvider<BottomNavBoolPrefNotifier, bool>((ref) {
      final prefs = ref.watch(sharedPreferencesProvider);
      return BottomNavBoolPrefNotifier(prefs, _bottomNavLabellessPrefKey);
    });

/// 悬浮胶囊底栏开关（关闭模糊/玻璃时自动降级为实色胶囊）。
final bottomNavFloatingProvider =
    StateNotifierProvider<BottomNavBoolPrefNotifier, bool>((ref) {
      final prefs = ref.watch(sharedPreferencesProvider);
      return BottomNavBoolPrefNotifier(prefs, _bottomNavFloatingPrefKey);
    });

/// 底栏设置数据声明
///
/// 负责“外观”和“手势”两组开关/动作选择。布局编辑 UI 在
/// [BottomNavSettingsPage] 内手写。
List<SettingsGroup> buildBottomNavGroups(BuildContext context) {
  final l10n = context.l10n;
  return [
    SettingsGroup(
      title: l10n.shellMotionUx_bottomNavAppearanceGroup,
      icon: Icons.palette_outlined,
      items: [
        SwitchModel(
          id: 'bottomNavLabelless',
          title: l10n.shellMotionUx_bottomNavLabelless,
          subtitle: l10n.shellMotionUx_bottomNavLabellessDesc,
          icon: Icons.short_text_rounded,
          getValue: (ref) => ref.watch(bottomNavLabellessProvider),
          onChanged: (ref, value) =>
              ref.read(bottomNavLabellessProvider.notifier).setEnabled(value),
        ),
        SwitchModel(
          id: 'bottomNavFloating',
          title: l10n.shellMotionUx_bottomNavFloating,
          subtitle: l10n.shellMotionUx_bottomNavFloatingDesc,
          icon: Icons.view_day_outlined,
          getValue: (ref) => ref.watch(bottomNavFloatingProvider),
          onChanged: (ref, value) =>
              ref.read(bottomNavFloatingProvider.notifier).setEnabled(value),
        ),
      ],
    ),
    SettingsGroup(
      title: l10n.bottomNav_gesturesGroup,
      icon: Icons.touch_app_rounded,
      items: [
        ActionModel(
          id: 'bottomSingleTapAction',
          title: l10n.bottomNav_singleTapAction,
          subtitle: l10n.bottomNav_singleTapActionDesc,
          icon: Icons.radio_button_checked_rounded,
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
          icon: Icons.double_arrow_rounded,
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
                  ? theme.colorScheme.primary
                  : theme.colorScheme.onSurfaceVariant,
            )
          : Icon(
              Icons.block_rounded,
              color: theme.colorScheme.onSurfaceVariant,
            ),
      title: Text(action.label),
      trailing: selected
          ? Icon(Icons.check_rounded, color: theme.colorScheme.primary)
          : null,
      onTap: onTap,
    );
  }
}
