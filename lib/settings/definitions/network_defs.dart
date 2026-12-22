import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../pages/network_settings_page/widgets/advanced_settings_card.dart';
import '../../pages/network_settings_page/widgets/cf_verify_card.dart';
import '../../pages/network_settings_page/widgets/debug_tools_card.dart';
import '../../pages/network_settings_page/widgets/http_proxy_card.dart';
import '../../pages/network_settings_page/widgets/rate_limit_card.dart';
import '../../pages/network_settings_page/widgets/webview_adapter_card.dart';
import '../settings_model.dart';

/// 网络设置数据声明
List<SettingsGroup> buildNetworkGroups(BuildContext context) {
  final l10n = context.l10n;
  return [
    // 网络引擎
    SettingsGroup(
      title: l10n.networkSettings_engine,
      icon: Symbols.speed_rounded,
      wrapInCard: false,
      items: [
        CustomModel(
          id: 'webviewAdapter',
          title: l10n.webviewAdapter_title,
          subtitle: l10n.networkSettings_engine,
          builder: (context, ref) => const WebViewAdapterCard(),
        ),
      ],
    ),

    // 网络代理
    SettingsGroup(
      title: l10n.networkSettings_proxy,
      icon: Symbols.dns_rounded,
      wrapInCard: false,
      items: [
        CustomModel(
          id: 'httpProxy',
          title: l10n.httpProxy_title,
          subtitle: l10n.networkSettings_proxy,
          builder: (context, ref) => const HttpProxyCard(),
        ),
      ],
    ),

    // 辅助功能
    SettingsGroup(
      title: l10n.networkSettings_auxiliary,
      icon: Symbols.tune_rounded,
      wrapInCard: false,
      items: [
        CustomModel(
          id: 'cfVerify',
          title: l10n.cf_securityVerifyTitle,
          subtitle: l10n.networkSettings_auxiliary,
          builder: (context, ref) => const CfVerifyCard(),
        ),
      ],
    ),

    // 高级
    SettingsGroup(
      title: l10n.networkSettings_advanced,
      icon: Symbols.settings_rounded,
      wrapInCard: false,
      items: [
        CustomModel(
          id: 'advancedSettings',
          title: l10n.networkAdapter_title,
          subtitle: l10n.networkSettings_advanced,
          builder: (context, ref) => const AdvancedSettingsCard(),
        ),
        CustomModel(
          id: 'rateLimit',
          title: l10n.networkSettings_maxConcurrent,
          subtitle: l10n.networkSettings_advanced,
          builder: (context, ref) => const RateLimitCard(),
        ),
      ],
    ),

    // 调试
    SettingsGroup(
      title: l10n.networkSettings_debug,
      icon: Symbols.bug_report_rounded,
      wrapInCard: false,
      items: [
        CustomModel(
          id: 'debugTools',
          title: l10n.appLogs_title,
          subtitle: l10n.networkSettings_debug,
          builder: (context, ref) => const DebugToolsCard(),
        ),
      ],
    ),
  ];
}
