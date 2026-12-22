part of 'appearance_defs.dart';

// ══════════════════════════════════════════════════════════════════
// 字体：正文 / 等宽两个槽位 + 下载源（接入 FontDownloadService.instance & FontCatalog）
// ══════════════════════════════════════════════════════════════════

String _fontEntryName(BuildContext context, FontCatalogEntry entry) =>
    entry.displayNameFor(Localizations.localeOf(context));

String _fontStatusText(
  BuildContext context,
  FontCatalogEntry entry,
  FontDownloadService service,
) {
  final l10n = context.l10n;
  final size = CacheSizeService.formatSize(entry.size);
  final progress = service.progressFor(entry.id);
  if (progress != null) {
    if (progress.verifying) return l10n.settingsExportUx_fontVerifying;
    final percent = ((progress.fraction ?? 0) * 100).floor();
    return '${l10n.settingsExportUx_fontDownloading} $percent%';
  }
  if (service.isInstalled(entry.id)) {
    final ready = _uxText(
      context,
      'settings_export_ux_appearance_font_ready',
      '已就绪',
      'Ready',
    );
    return '$ready · $size';
  }
  final notDownloaded = _uxText(
    context,
    'settings_export_ux_appearance_font_not_downloaded',
    '未下载',
    'Not downloaded',
  );
  return '$notDownloaded · $size';
}

/// 一个字体槽位的选项列表。
class _FontSlotSection extends ConsumerStatefulWidget {
  const _FontSlotSection(this.slot);

  final FontSlot slot;

  @override
  ConsumerState<_FontSlotSection> createState() => _FontSlotSectionState();
}

class _FontSlotSectionState extends ConsumerState<_FontSlotSection> {
  final _service = FontDownloadService.instance;
  List<FontCatalogEntry> _catalog = const [];
  bool _loading = true;

  @override
  void initState() {
    super.initState();
    _init();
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

  Future<void> _downloadAndSelect(FontCatalogEntry entry) async {
    final name = _fontEntryName(context, entry);
    try {
      await _service.downloadFont(entry);
      await _service.selectFont(entry.slot, entry.id);
      ToastService.showSuccess(S.current.settingsExportUx_fontDownloadDone(name));
    } on DioException catch (e) {
      if (CancelToken.isCancel(e)) return;
      ToastService.showError(
        S.current.settingsExportUx_fontDownloadFailed(e.message ?? e.toString()),
      );
    } catch (e) {
      ToastService.showError(
        S.current.settingsExportUx_fontDownloadFailed(e.toString()),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final themeState = ref.watch(themeProvider);
    final isBody = widget.slot == FontSlot.body;

    if (_loading) {
      return const Padding(
        padding: EdgeInsets.all(20),
        child: Center(child: LoadingSpinner(size: 20)),
      );
    }

    final slotEntries = FontCatalog.entriesForSlot(_catalog, widget.slot);
    final suggestedId = isBody
        ? themeState.activeThemeSpec.fontBody
        : themeState.activeThemeSpec.fontMono;
    final suggestion = FontCatalog.byId(_catalog, suggestedId);

    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) {
        final choice = _service.selectedIdFor(widget.slot) ?? '';
        return RadioGroup<String>(
          groupValue: choice,
          onChanged: (value) async {
            if (value == null) return;
            if (value.isEmpty) {
              await _service.selectFont(widget.slot, null);
              return;
            }
            final entry = FontCatalog.byId(_catalog, value);
            if (entry == null) return;
            if (_service.isInstalled(entry.id)) {
              await _service.selectFont(widget.slot, entry.id);
            } else if (!_service.isDownloading(entry.id)) {
              unawaited(_downloadAndSelect(entry));
            }
          },
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 12, 16, 4),
                child: Text(
                  isBody
                      ? l10n.settingsExportUx_fontBodySlot
                      : l10n.settingsExportUx_fontMonoSlot,
                  style: Theme.of(context).textTheme.titleSmall?.copyWith(
                    color: cs.onSurfaceVariant,
                  ),
                ),
              ),
              RadioListTile<String>(
                value: '',
                title: Text(l10n.settingsExportUx_fontFollowTheme),
                subtitle: Text(
                  suggestion == null
                      ? _uxText(
                          context,
                          'settings_export_ux_appearance_font_theme_none',
                          '主题未指定，使用系统字体',
                          'No theme suggestion; using the system font',
                        )
                      : '${_uxText(context, 'settings_export_ux_appearance_font_theme_suggests_prefix', '主题推荐：', 'Theme suggests: ')}'
                            '${_fontEntryName(context, suggestion)}',
                ),
              ),
              for (final entry in slotEntries)
                _FontEntryTile(
                  entry: entry,
                  service: _service,
                  onDownload: () => _downloadAndSelect(entry),
                ),
            ],
          ),
        );
      },
    );
  }
}

class _FontEntryTile extends StatelessWidget {
  const _FontEntryTile({
    required this.entry,
    required this.service,
    required this.onDownload,
  });

  final FontCatalogEntry entry;
  final FontDownloadService service;
  final VoidCallback onDownload;

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final installed = service.isInstalled(entry.id);
    final progress = service.progressFor(entry.id);

    final Widget action;
    if (progress != null) {
      action = IconButton(
        tooltip: _uxText(
          context,
          'settings_export_ux_appearance_font_cancel',
          '取消下载',
          'Cancel download',
        ),
        onPressed: progress.verifying
            ? null
            : () => service.cancelDownload(entry.id),
        icon: SizedBox(
          width: 22,
          height: 22,
          child: CircularProgressIndicator(
            strokeWidth: 2.5,
            value: progress.verifying ? null : progress.fraction,
          ),
        ),
      );
    } else if (installed) {
      action = SwipeDismissiblePopupMenuButton<void>(
        icon: const Icon(Symbols.more_vert_rounded),
        itemBuilder: (_) => [
          PopupMenuItem(
            onTap: () => service.deleteFont(entry),
            child: Text(l10n.settingsExportUx_fontDelete),
          ),
        ],
      );
    } else {
      action = IconButton(
        tooltip: l10n.settingsExportUx_fontDownload,
        onPressed: onDownload,
        icon: Icon(
          Symbols.download_rounded,
          color: context.emphasis.accent,
        ),
      );
    }

    return RadioListTile<String>(
      value: entry.id,
      title: Text(
        _fontEntryName(context, entry),
        style: installed ? TextStyle(fontFamily: entry.family) : null,
      ),
      subtitle: Text(_fontStatusText(context, entry, service)),
      secondary: action,
      controlAffinity: ListTileControlAffinity.leading,
    );
  }
}

String _fontSourceLabel(BuildContext context, FontSourceMode mode) {
  final l10n = context.l10n;
  return switch (mode) {
    FontSourceMode.auto => l10n.settingsExportUx_fontMirrorAuto,
    FontSourceMode.custom => l10n.settingsExportUx_fontMirrorCustom,
    _ => FontSources.mirrorFor(mode)?.label ?? mode.name,
  };
}

class _FontSourceTile extends StatelessWidget {
  const _FontSourceTile();

  @override
  Widget build(BuildContext context) {
    final service = FontDownloadService.instance;
    return ListenableBuilder(
      listenable: service,
      builder: (context, _) => ListTile(
        leading: Icon(
          Symbols.cloud_download_rounded,
          color: context.emphasis.accent,
        ),
        title: Text(context.l10n.settingsExportUx_fontMirrorSource),
        subtitle: Text(_fontSourceLabel(context, service.sourceMode)),
        trailing: const Icon(Symbols.chevron_right_rounded),
        onTap: () => showAppBottomSheet<void>(
          context: context,
          showDragHandle: true,
          isScrollControlled: true,
          builder: (_) => const _FontSourceSheet(),
        ),
      ),
    );
  }
}

class _FontSourceSheet extends StatefulWidget {
  const _FontSourceSheet();

  @override
  State<_FontSourceSheet> createState() => _FontSourceSheetState();
}

class _FontSourceSheetState extends State<_FontSourceSheet> {
  final _service = FontDownloadService.instance;
  late final TextEditingController _template = TextEditingController(
    text: _service.customTemplate,
  );
  final Map<FontSourceMode, Duration?> _latencies = {};
  bool _testing = false;

  static const _templateExample =
      'https://mirror.example.com/npm/{pkg}@{ver}/{file}';

  @override
  void dispose() {
    _template.dispose();
    super.dispose();
  }

  Future<void> _test() async {
    setState(() {
      _testing = true;
      _latencies.clear();
    });
    const timeout = Duration(seconds: 4);
    final dio = Dio(
      BaseOptions(connectTimeout: timeout, receiveTimeout: timeout),
    );
    try {
      await Future.wait(
        FontSources.builtinMirrors.map((mirror) async {
          final url = mirror.probeUrl;
          if (url == null) {
            _latencies[mirror.id] = null;
            return;
          }
          final sw = Stopwatch()..start();
          try {
            final res = await dio.head<void>(
              url,
              options: Options(
                sendTimeout: timeout,
                receiveTimeout: timeout,
                followRedirects: true,
                validateStatus: (status) => status != null && status < 400,
              ),
            );
            sw.stop();
            _latencies[mirror.id] =
                (res.statusCode != null && res.statusCode! < 400)
                ? sw.elapsed
                : null;
          } catch (_) {
            _latencies[mirror.id] = null;
          }
        }),
      );
    } finally {
      dio.close();
      if (mounted) setState(() => _testing = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final l10n = context.l10n;
    final cs = Theme.of(context).colorScheme;
    final textTheme = Theme.of(context).textTheme;

    String? latencyText(FontSourceMode mode) {
      if (!_latencies.containsKey(mode)) return null;
      final latency = _latencies[mode];
      return latency == null
          ? _uxText(
              context,
              'settings_export_ux_appearance_font_source_unreachable',
              '不可达',
              'Unreachable',
            )
          : '${latency.inMilliseconds} ms';
    }

    return ListenableBuilder(
      listenable: _service,
      builder: (context, _) => SafeArea(
        child: Padding(
          padding: EdgeInsets.only(
            bottom: MediaQuery.viewInsetsOf(context).bottom,
          ),
          child: SingleChildScrollView(
            child: Column(
              mainAxisSize: MainAxisSize.min,
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(24, 0, 12, 8),
                  child: Row(
                    children: [
                      Expanded(
                        child: Text(
                          l10n.settingsExportUx_fontMirrorSource,
                          style: textTheme.titleLarge,
                        ),
                      ),
                      TextButton.icon(
                        onPressed: _testing ? null : _test,
                        icon: _testing
                            ? const SizedBox(
                                width: 16,
                                height: 16,
                                child: CircularProgressIndicator(
                                  strokeWidth: 2,
                                ),
                              )
                            : const Icon(Symbols.speed_rounded),
                        label: Text(
                          _uxText(
                            context,
                            'settings_export_ux_appearance_font_source_test',
                            '测速',
                            'Test speed',
                          ),
                        ),
                      ),
                    ],
                  ),
                ),
                RadioGroup<FontSourceMode>(
                  groupValue: _service.sourceMode,
                  onChanged: (mode) {
                    if (mode != null) {
                      _service.setSourceConfig(mode: mode);
                    }
                  },
                  child: Column(
                    children: [
                      for (final mode in FontSourceMode.values)
                        RadioListTile<FontSourceMode>(
                          value: mode,
                          title: Text(_fontSourceLabel(context, mode)),
                          secondary: switch (latencyText(mode)) {
                            final text? => Text(
                              text,
                              style: textTheme.labelMedium?.copyWith(
                                color: _latencies[mode] == null
                                    ? cs.error
                                    : cs.onSurfaceVariant,
                              ),
                            ),
                            null => null,
                          },
                        ),
                    ],
                  ),
                ),
                if (_service.sourceMode == FontSourceMode.custom)
                  Padding(
                    padding: const EdgeInsets.fromLTRB(24, 4, 24, 16),
                    child: TextField(
                      controller: _template,
                      keyboardType: TextInputType.url,
                      autocorrect: false,
                      decoration: InputDecoration(
                        labelText: l10n.settingsExportUx_fontMirrorCustom,
                        helperText: l10n.settingsExportUx_fontCustomTemplateHint,
                        helperMaxLines: 2,
                        hintText: _templateExample,
                        errorText:
                            _template.text.isEmpty ||
                                FontSources.isValidCustomTemplate(
                                  _template.text,
                                )
                            ? null
                            : l10n.settingsExportUx_fontCustomTemplateInvalid,
                      ),
                      onChanged: (value) {
                        setState(() {});
                        if (FontSources.isValidCustomTemplate(value)) {
                          _service.setSourceConfig(
                            mode: FontSourceMode.custom,
                            customTemplate: value,
                          );
                        }
                      },
                    ),
                  ),
                const SizedBox(height: 8),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
