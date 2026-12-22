import 'package:common_ui/common_ui.dart' show InteractionPageRoute;
import 'package:app_icons/app_icons.dart';
import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../../../l10n/s.dart';
import '../../network_adapter_settings_page.dart';

/// 高级设置卡片（仅保留网络适配器入口）
class AdvancedSettingsCard extends StatelessWidget {
  const AdvancedSettingsCard({super.key});

  @override
  Widget build(BuildContext context) {
    if (Platform.isWindows) return const SizedBox.shrink();

    return Card(
      clipBehavior: Clip.antiAlias,
      shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
      child: ListTile(
        leading: const Icon(Symbols.settings_ethernet_rounded),
        title: Text(context.l10n.networkAdapter_title),
        subtitle: Text(context.l10n.networkAdapter_controlOptions),
        trailing: const Icon(Symbols.chevron_right_rounded, size: 20),
        onTap: () {
          Navigator.push(
            context,
            InteractionPageRoute(
              builder: (_) => const NetworkAdapterSettingsPage(),
            ),
          );
        },
      ),
    );
  }
}
