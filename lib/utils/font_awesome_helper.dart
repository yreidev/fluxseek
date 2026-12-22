import 'package:app_icons/app_icons.dart';
import 'package:material_ui/material_ui.dart';
import 'font_awesome_name_mapping.dart';

class FontAwesomeHelper {
  static const Map<String, IconData> _nodeSeekIconAliases = {
    'tea': Symbols.local_cafe_rounded,
    'formula': Symbols.functions_rounded,
    'receiver': Symbols.settings_input_antenna_rounded,
    'dashboard-one': Symbols.dashboard_rounded,
    'dollar': Symbols.attach_money_rounded,
    'car': Symbols.directions_car_rounded,
    'hold-interface': Symbols.campaign_rounded,
    'oval-love-two': Symbols.favorite_rounded,
    'terminal': Symbols.terminal_rounded,
    'pic-one': Symbols.image_rounded,
    'face-recognition': Symbols.center_focus_weak_rounded,
    'open-one': Symbols.lock_open_rounded,
    'texture': Symbols.texture_rounded,
    'experiment': Symbols.science_rounded,
  };

  static IconData? getIcon(String? name) {
    if (name == null) return null;
    final raw = name.trim().toLowerCase();
    if (raw.isEmpty) return null;

    // Try parse css-like class names first (fa-*, fas fa-*, far fa-*, fab fa-*)
    IconData? icon;
    if (raw.contains('fa-') || raw.contains('fa ')) {
      final normalized = raw
          .replaceAll('fa-solid', 'fas')
          .replaceAll('fa-regular', 'far')
          .replaceAll('fa-brands', 'fab')
          .replaceAll('fa-light', 'fal')
          .replaceAll('fa-thin', 'fat')
          .replaceAll('fa-duotone', 'fad');
      try {
        icon = getIconFromCss(normalized);
      } catch (_) {
        icon = null;
      }
      if (icon != null) return icon;
    }

    // Fallback to direct name mapping.
    final clean = raw
        .replaceAll('fa-', '')
        .replaceAll('fas-', '')
        .replaceAll('far-', '')
        .replaceAll('fab-', '')
        .replaceAll('fas ', '')
        .replaceAll('far ', '')
        .replaceAll('fab ', '')
        .replaceAll('fa ', '');

    final aliasIcon = _nodeSeekIconAliases[clean] ?? _nodeSeekIconAliases[raw];
    if (aliasIcon != null) return aliasIcon;

    for (final style in const ['solid', 'regular', 'brands']) {
      icon = faIconNameMapping['$style $clean'];
      if (icon != null) return icon;
    }

    return null;
  }
}
