import 'dart:io';

import 'package:material_ui/material_ui.dart';

import '../l10n/s.dart';
import '../services/migration_service.dart';
import '../services/preloaded_data_service.dart';
import '../utils/dialog_utils.dart';

/// 启动预热门控（纯 NodeSeek 零延迟直通模式）。
///
/// 正常启动直接在第 1 帧渲染 [child]；仅在版本迁移需要重新登录提示时，
/// 弹出一次性确认对话框后再进入首页。
class PreheatGate extends StatefulWidget {
  final Widget child;

  const PreheatGate({super.key, required this.child});

  @override
  State<PreheatGate> createState() => _PreheatGateState();
}

class _PreheatGateState extends State<PreheatGate> {
  late bool _ready;

  @override
  void initState() {
    super.initState();
    if (!MigrationService.requiresRelogin) {
      _ready = true;
      return;
    }

    _ready = false;
    WidgetsBinding.instance.addPostFrameCallback((_) {
      _handleReloginNotice();
    });
  }

  Future<void> _handleReloginNotice() async {
    if (!mounted) return;
    MigrationService.requiresRelogin = false;
    try {
      await showAppDialog(
        context: context,
        barrierDismissible: false,
        builder: (ctx) => AlertDialog(
          title: Text(S.current.migration_title),
          content: Text(S.current.migration_reloginRequired),
          actions: [
            FilledButton(
              onPressed: () => Navigator.of(ctx).pop(),
              child: Text(S.current.common_confirm),
            ),
          ],
        ),
      );
    } finally {
      if (mounted) {
        setState(() => _ready = true);
      }
    }
  }

  @override
  Widget build(BuildContext context) {
    // 无论加载状态如何，都设置 context，避免 CF 验证等待 context 造成死锁。
    PreloadedDataService().setNavigatorContext(context);

    if (_ready) {
      return widget.child;
    }

    final hasAcrylic = Platform.isMacOS || Platform.isWindows;
    return Scaffold(
      backgroundColor: hasAcrylic
          ? Colors.transparent
          : Theme.of(context).colorScheme.surface,
    );
  }
}
