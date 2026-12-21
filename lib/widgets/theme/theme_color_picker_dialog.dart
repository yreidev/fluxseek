import 'package:material_ui/material_ui.dart';

import '../../l10n/s.dart';
import '../../theme/theme_spec.dart';
import '../../utils/dialog_utils.dart';

/// 轻量级跨平台颜色选择对话框（预设色板 + RGB 滑块 + 十六进制输入）。
class ThemeColorPickerDialog extends StatefulWidget {
  final Color initialColor;
  final String? title;

  const ThemeColorPickerDialog({
    super.key,
    required this.initialColor,
    this.title,
  });

  static Future<Color?> show(
    BuildContext context, {
    required Color initialColor,
    String? title,
  }) {
    return showAppDialog<Color>(
      context: context,
      builder: (_) =>
          ThemeColorPickerDialog(initialColor: initialColor, title: title),
    );
  }

  @override
  State<ThemeColorPickerDialog> createState() => _ThemeColorPickerDialogState();
}

class _ThemeColorPickerDialogState extends State<ThemeColorPickerDialog> {
  static const List<Color> _swatches = [
    Color(0xFF1E1E2E),
    Color(0xFFF5F5F7),
    Color(0xFF282A36),
    Color(0xFF2E3440),
    Color(0xFF3F51B5),
    Color(0xFF2563EB),
    Color(0xFF0891B2),
    Color(0xFF059669),
    Color(0xFFD97706),
    Color(0xFFDC2626),
    Color(0xFFE11D48),
    Color(0xFF9333EA),
  ];

  late Color _color;
  late final TextEditingController _hexController;
  String? _hexError;

  @override
  void initState() {
    super.initState();
    _color = widget.initialColor;
    _hexController = TextEditingController(text: ThemeSpecColor.format(_color));
  }

  @override
  void dispose() {
    _hexController.dispose();
    super.dispose();
  }

  void _setColor(Color color, {bool updateText = true}) {
    setState(() {
      _color = color;
      _hexError = null;
      if (updateText) {
        final formatted = ThemeSpecColor.format(color);
        _hexController.value = TextEditingValue(
          text: formatted,
          selection: TextSelection.collapsed(offset: formatted.length),
        );
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final r = (_color.r * 255).round();
    final g = (_color.g * 255).round();
    final b = (_color.b * 255).round();

    return AlertDialog(
      title: Text(widget.title ?? l10n.themeGallery_pickColor),
      content: SizedBox(
        width: 320,
        child: SingleChildScrollView(
          child: Column(
            mainAxisSize: MainAxisSize.min,
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Container(
                height: 48,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: _color,
                  borderRadius: BorderRadius.circular(12),
                  border: Border.all(color: cs.outlineVariant),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _hexController,
                decoration: InputDecoration(
                  labelText: l10n.themeGallery_hexColor,
                  errorText: _hexError,
                  isDense: true,
                ),
                onChanged: (raw) {
                  final parsed = ThemeSpecColor.tryParse(raw.trim());
                  if (parsed != null) {
                    _setColor(parsed, updateText: false);
                  } else {
                    setState(() => _hexError = l10n.themeGallery_hexInvalid);
                  }
                },
              ),
              const SizedBox(height: 12),
              _channelSlider(
                label: 'R',
                value: r,
                activeColor: Colors.red,
                onChanged: (v) => _setColor(Color.fromARGB(255, v, g, b)),
              ),
              _channelSlider(
                label: 'G',
                value: g,
                activeColor: Colors.green,
                onChanged: (v) => _setColor(Color.fromARGB(255, r, v, b)),
              ),
              _channelSlider(
                label: 'B',
                value: b,
                activeColor: Colors.blue,
                onChanged: (v) => _setColor(Color.fromARGB(255, r, g, v)),
              ),
              const SizedBox(height: 8),
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: [
                  for (final swatch in _swatches)
                    InkWell(
                      onTap: () => _setColor(swatch),
                      borderRadius: BorderRadius.circular(16),
                      child: Container(
                        width: 28,
                        height: 28,
                        decoration: BoxDecoration(
                          color: swatch,
                          shape: BoxShape.circle,
                          border: Border.all(
                            color: swatch.toARGB32() == _color.toARGB32()
                                ? cs.primary
                                : cs.outlineVariant,
                            width: swatch.toARGB32() == _color.toARGB32()
                                ? 2.5
                                : 1,
                          ),
                        ),
                      ),
                    ),
                ],
              ),
            ],
          ),
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: Text(l10n.themeGallery_cancel),
        ),
        FilledButton(
          onPressed: () => Navigator.pop(context, _color),
          child: Text(l10n.themeGallery_confirm),
        ),
      ],
    );
  }

  Widget _channelSlider({
    required String label,
    required int value,
    required Color activeColor,
    required ValueChanged<int> onChanged,
  }) {
    return Row(
      children: [
        SizedBox(width: 18, child: Text(label)),
        Expanded(
          child: Slider(
            value: value.toDouble(),
            min: 0,
            max: 255,
            activeColor: activeColor,
            onChanged: (v) => onChanged(v.round()),
          ),
        ),
        SizedBox(
          width: 32,
          child: Text('$value', textAlign: TextAlign.end),
        ),
      ],
    );
  }
}
