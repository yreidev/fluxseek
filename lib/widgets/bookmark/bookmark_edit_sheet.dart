import 'package:app_icons/app_icons.dart';
import 'package:common_ui/common_ui.dart'
    show GlassRecipe, GlassSurfaceFrame;
import 'package:material_ui/material_ui.dart';
import '../../models/bookmark.dart';
import '../../services/nodeseek/node_seek_client.dart';
import '../../services/toast_service.dart';
import '../../services/app_error_handler.dart';
import '../../utils/dialog_utils.dart';
import '../../utils/time_utils.dart';
import 'package:dio/dio.dart';
import '../../../../../l10n/s.dart';

/// 书签编辑结果
class BookmarkEditResult {
  final String? name;
  final DateTime? reminderAt;
  final bool deleted;

  const BookmarkEditResult({this.name, this.reminderAt, this.deleted = false});
}

/// 书签编辑 BottomSheet
class BookmarkEditSheet extends StatefulWidget {
  final int bookmarkId;
  final String? initialName;
  final DateTime? initialReminderAt;

  const BookmarkEditSheet({
    super.key,
    required this.bookmarkId,
    this.initialName,
    this.initialReminderAt,
  });

  /// 显示书签编辑 BottomSheet
  static Future<BookmarkEditResult?> show(
    BuildContext context, {
    required int bookmarkId,
    String? initialName,
    DateTime? initialReminderAt,
  }) {
    return showAppBottomSheet<BookmarkEditResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (context) => BookmarkEditSheet(
        bookmarkId: bookmarkId,
        initialName: initialName,
        initialReminderAt: initialReminderAt,
      ),
    );
  }

  @override
  State<BookmarkEditSheet> createState() => _BookmarkEditSheetState();
}

class _BookmarkEditSheetState extends State<BookmarkEditSheet> {
  late final TextEditingController _nameController;
  BookmarkReminderOption? _selectedReminder;
  DateTime? _customReminderAt;
  DateTime? _currentReminderAt;
  bool _isSaving = false;
  bool _isDeleting = false;
  final NodeSeekClient _service = NodeSeekClient();

  @override
  void initState() {
    super.initState();
    _nameController = TextEditingController(text: widget.initialName ?? '');
    _currentReminderAt = widget.initialReminderAt;
  }

  @override
  void dispose() {
    _nameController.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (_isSaving) return;
    setState(() => _isSaving = true);

    try {
      // 计算提醒时间
      DateTime? reminderAt = _currentReminderAt;
      if (_selectedReminder != null &&
          _selectedReminder != BookmarkReminderOption.custom) {
        reminderAt = _selectedReminder!.toReminderAt();
      } else if (_selectedReminder == BookmarkReminderOption.custom &&
          _customReminderAt != null) {
        reminderAt = _customReminderAt;
      }

      final name = _nameController.text.trim();

      await _service.updateBookmark(
        widget.bookmarkId,
        name: name,
        reminderAt: reminderAt,
      );

      if (mounted) {
        Navigator.pop(
          context,
          BookmarkEditResult(
            name: name.isNotEmpty ? name : null,
            reminderAt: reminderAt,
          ),
        );
        ToastService.showSuccess(S.current.common_bookmarkUpdated);
      }
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    } finally {
      if (mounted) setState(() => _isSaving = false);
    }
  }

  Future<void> _delete() async {
    if (_isDeleting) return;

    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(S.current.common_deleteBookmark),
        content: Text(S.current.bookmark_deleteConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(S.current.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: Text(S.current.common_delete),
          ),
        ],
      ),
    );

    if (confirmed != true) return;

    setState(() => _isDeleting = true);
    try {
      await _service.deleteBookmark(widget.bookmarkId);
      if (mounted) {
        Navigator.pop(context, const BookmarkEditResult(deleted: true));
        ToastService.showSuccess(S.current.bookmark_removed);
      }
    } on DioException catch (_) {
      // 网络错误已由 ErrorInterceptor 处理
    } catch (e, s) {
      AppErrorHandler.handleUnexpected(e, s);
    } finally {
      if (mounted) setState(() => _isDeleting = false);
    }
  }

  Future<void> _pickCustomDateTime() async {
    final now = DateTime.now();
    final initialDate = _customReminderAt ?? now.add(const Duration(hours: 1));

    final date = await showDatePicker(
      context: context,
      initialDate: initialDate,
      firstDate: now,
      lastDate: now.add(const Duration(days: 365)),
    );
    if (date == null || !mounted) return;

    final time = await showTimePicker(
      context: context,
      initialTime: TimeOfDay.fromDateTime(initialDate),
    );
    if (time == null || !mounted) return;

    setState(() {
      _customReminderAt = DateTime(
        date.year,
        date.month,
        date.day,
        time.hour,
        time.minute,
      );
      _currentReminderAt = _customReminderAt;
    });
  }

  void _selectReminder(BookmarkReminderOption option) {
    setState(() {
      if (_selectedReminder == option) {
        // 取消选择
        _selectedReminder = null;
        _currentReminderAt = widget.initialReminderAt;
        return;
      }
      _selectedReminder = option;
      if (option == BookmarkReminderOption.custom) {
        _pickCustomDateTime();
      } else {
        _currentReminderAt = option.toReminderAt();
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: 16 + bottomInset,
      ),
      child: GlassSurfaceFrame(
        radius: 16,
        recipe: GlassRecipe.sheet,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: Padding(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  // 标题栏
                  Row(
                    children: [
                      Icon(
                        Symbols.bookmark_rounded,
                        fill: 1,
                        color: theme.colorScheme.primary,
                      ),
                  const SizedBox(width: 8),
                  Text(
                    S.current.bookmark_editBookmark,
                    style: theme.textTheme.titleMedium?.copyWith(
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                  const Spacer(),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Symbols.close_rounded, size: 20),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 16),

              // 书签名称
              TextField(
                controller: _nameController,
                maxLength: 100,
                decoration: InputDecoration(
                  labelText: S.current.bookmark_nameLabel,
                  hintText: S.current.bookmark_nameHint,
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                  counterText: '',
                  prefixIcon: const Icon(Symbols.label_rounded, size: 20),
                ),
              ),
              const SizedBox(height: 16),

              // 提醒时间
              Text(
                S.current.bookmark_setReminder,
                style: theme.textTheme.titleSmall?.copyWith(
                  fontWeight: FontWeight.w600,
                ),
              ),
              const SizedBox(height: 8),

              // 当前提醒时间显示
              if (_currentReminderAt != null && _selectedReminder == null)
                Container(
                  padding: const EdgeInsets.symmetric(
                    horizontal: 12,
                    vertical: 8,
                  ),
                  margin: const EdgeInsets.only(bottom: 8),
                  decoration: BoxDecoration(
                    color: _currentReminderAt!.isAfter(DateTime.now())
                        ? theme.colorScheme.primaryContainer
                        : theme.colorScheme.errorContainer,
                    borderRadius: BorderRadius.circular(8),
                  ),
                  child: Row(
                    children: [
                      Icon(
                        Symbols.alarm_rounded,
                        size: 16,
                        color: _currentReminderAt!.isAfter(DateTime.now())
                            ? theme.colorScheme.onPrimaryContainer
                            : theme.colorScheme.onErrorContainer,
                      ),
                      const SizedBox(width: 8),
                      Text(
                        _currentReminderAt!.isAfter(DateTime.now())
                            ? S.current.bookmark_reminderTime(
                                TimeUtils.formatDetailTime(_currentReminderAt!),
                              )
                            : S.current.bookmark_reminderExpired,
                        style: TextStyle(
                          fontSize: 13,
                          color: _currentReminderAt!.isAfter(DateTime.now())
                              ? theme.colorScheme.onPrimaryContainer
                              : theme.colorScheme.onErrorContainer,
                        ),
                      ),
                      const Spacer(),
                      GestureDetector(
                        onTap: () {
                          setState(() {
                            _currentReminderAt = null;
                          });
                        },
                        child: Icon(
                          Symbols.close_rounded,
                          size: 16,
                          color: _currentReminderAt!.isAfter(DateTime.now())
                              ? theme.colorScheme.onPrimaryContainer
                              : theme.colorScheme.onErrorContainer,
                        ),
                      ),
                    ],
                  ),
                ),

              // 快捷提醒选项
              Wrap(
                spacing: 8,
                runSpacing: 8,
                children: BookmarkReminderOption.values.map((option) {
                  final isSelected = _selectedReminder == option;
                  return ChoiceChip(
                    label: Text(option.label),
                    selected: isSelected,
                    onSelected: (_) => _selectReminder(option),
                  );
                }).toList(),
              ),

              // 自定义时间显示
              if (_selectedReminder == BookmarkReminderOption.custom &&
                  _customReminderAt != null)
                Padding(
                  padding: const EdgeInsets.only(top: 8),
                  child: Container(
                    padding: const EdgeInsets.symmetric(
                      horizontal: 12,
                      vertical: 8,
                    ),
                    decoration: BoxDecoration(
                      color: theme.colorScheme.primaryContainer,
                      borderRadius: BorderRadius.circular(8),
                    ),
                    child: Row(
                      children: [
                        Icon(
                          Symbols.alarm_rounded,
                          size: 16,
                          color: theme.colorScheme.onPrimaryContainer,
                        ),
                        const SizedBox(width: 8),
                        Text(
                          TimeUtils.formatFullDate(_customReminderAt!),
                          style: TextStyle(
                            fontSize: 13,
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                        const Spacer(),
                        GestureDetector(
                          onTap: _pickCustomDateTime,
                          child: Icon(
                            Symbols.edit_rounded,
                            size: 16,
                            color: theme.colorScheme.onPrimaryContainer,
                          ),
                        ),
                      ],
                    ),
                  ),
                ),

              const SizedBox(height: 20),

              // 按钮区域
              Row(
                children: [
                  // 删除按钮
                  TextButton.icon(
                    onPressed: _isDeleting ? null : _delete,
                    icon: _isDeleting
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(strokeWidth: 2),
                          )
                        : Icon(
                            Symbols.delete_rounded,
                            color: theme.colorScheme.error,
                          ),
                    label: Text(
                      S.current.common_delete,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                  const Spacer(),
                  // 取消按钮
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(S.current.common_cancel),
                  ),
                  const SizedBox(width: 8),
                  // 保存按钮
                  FilledButton(
                    onPressed: _isSaving ? null : _save,
                    child: _isSaving
                        ? const SizedBox(
                            width: 16,
                            height: 16,
                            child: CircularProgressIndicator(
                              strokeWidth: 2,
                              color: Colors.white,
                            ),
                          )
                        : Text(S.current.common_save),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }
}

/// 编辑本地收藏的返回结果
class LocalBookmarkEditResult {
  final String? category;
  final List<String> tags;
  final String? note;
  final bool pinned;
  final bool deleted;

  const LocalBookmarkEditResult({
    this.category,
    this.tags = const [],
    this.note,
    this.pinned = false,
    this.deleted = false,
  });
}

/// 本地收藏元数据编辑 BottomSheet（分类 / 标签 / 备注 / 置顶 / 删除）
class LocalBookmarkEditSheet extends StatefulWidget {
  final String title;
  final String? initialCategory;
  final List<String> initialTags;
  final String? initialNote;
  final bool initialPinned;

  const LocalBookmarkEditSheet({
    super.key,
    required this.title,
    this.initialCategory,
    this.initialTags = const [],
    this.initialNote,
    this.initialPinned = false,
  });

  static Future<LocalBookmarkEditResult?> show(
    BuildContext context, {
    required String title,
    String? initialCategory,
    List<String> initialTags = const [],
    String? initialNote,
    bool initialPinned = false,
  }) {
    return showAppBottomSheet<LocalBookmarkEditResult>(
      context: context,
      isScrollControlled: true,
      backgroundColor: Colors.transparent,
      builder: (_) => LocalBookmarkEditSheet(
        title: title,
        initialCategory: initialCategory,
        initialTags: initialTags,
        initialNote: initialNote,
        initialPinned: initialPinned,
      ),
    );
  }

  @override
  State<LocalBookmarkEditSheet> createState() => _LocalBookmarkEditSheetState();
}

class _LocalBookmarkEditSheetState extends State<LocalBookmarkEditSheet> {
  late final TextEditingController _categoryController;
  late final TextEditingController _tagsController;
  late final TextEditingController _noteController;
  late bool _pinned;

  @override
  void initState() {
    super.initState();
    _categoryController = TextEditingController(
      text: widget.initialCategory ?? '',
    );
    _tagsController = TextEditingController(
      text: widget.initialTags.join(', '),
    );
    _noteController = TextEditingController(text: widget.initialNote ?? '');
    _pinned = widget.initialPinned;
  }

  @override
  void dispose() {
    _categoryController.dispose();
    _tagsController.dispose();
    _noteController.dispose();
    super.dispose();
  }

  void _save() {
    final category = _categoryController.text.trim();
    final tags = _tagsController.text
        .split(RegExp(r'[,，]'))
        .map((e) => e.trim())
        .where((e) => e.isNotEmpty)
        .toSet()
        .toList();
    final note = _noteController.text.trim();
    Navigator.pop(
      context,
      LocalBookmarkEditResult(
        category: category.isNotEmpty ? category : null,
        tags: tags,
        note: note.isNotEmpty ? note : null,
        pinned: _pinned,
      ),
    );
  }

  Future<void> _confirmDelete() async {
    final confirmed = await showAppDialog<bool>(
      context: context,
      builder: (ctx) => AlertDialog(
        title: Text(ctx.l10n.common_deleteBookmark),
        content: Text(ctx.l10n.bookmark_deleteConfirm),
        actions: [
          TextButton(
            onPressed: () => Navigator.pop(ctx, false),
            child: Text(ctx.l10n.common_cancel),
          ),
          FilledButton(
            onPressed: () => Navigator.pop(ctx, true),
            style: FilledButton.styleFrom(
              backgroundColor: Theme.of(ctx).colorScheme.error,
            ),
            child: Text(ctx.l10n.common_delete),
          ),
        ],
      ),
    );
    if (confirmed == true && mounted) {
      Navigator.pop(
        context,
        const LocalBookmarkEditResult(deleted: true),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final theme = Theme.of(context);
    final l10n = context.l10n;
    final bottomInset = MediaQuery.of(context).viewInsets.bottom;

    return Padding(
      padding: EdgeInsets.only(
        left: 16,
        right: 16,
        top: 16,
        bottom: 16 + bottomInset,
      ),
      child: GlassSurfaceFrame(
        radius: 16,
        recipe: GlassRecipe.sheet,
        child: Material(
          type: MaterialType.transparency,
          child: SafeArea(
            child: SingleChildScrollView(
              padding: const EdgeInsets.all(20),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    children: [
                      Icon(
                        Symbols.bookmarks_rounded,
                        color: theme.colorScheme.primary,
                      ),
                  const SizedBox(width: 8),
                  Expanded(
                    child: Text(
                      l10n.localBookmark_editTitle,
                      style: theme.textTheme.titleMedium?.copyWith(
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ),
                  IconButton(
                    onPressed: () => Navigator.pop(context),
                    icon: const Icon(Symbols.close_rounded, size: 20),
                    padding: EdgeInsets.zero,
                    constraints: const BoxConstraints(),
                  ),
                ],
              ),
              const SizedBox(height: 6),
              Text(
                widget.title,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
                style: theme.textTheme.bodySmall?.copyWith(
                  color: theme.colorScheme.onSurfaceVariant,
                ),
              ),
              const SizedBox(height: 16),
              TextField(
                controller: _categoryController,
                decoration: InputDecoration(
                  labelText: l10n.localBookmark_categoryLabel,
                  hintText: l10n.localBookmark_categoryHint,
                  prefixIcon: const Icon(Symbols.folder_rounded, size: 20),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _tagsController,
                decoration: InputDecoration(
                  labelText: l10n.localBookmark_tagsLabel,
                  hintText: l10n.localBookmark_tagsHint,
                  prefixIcon: const Icon(Symbols.tag_rounded, size: 20),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 12),
              TextField(
                controller: _noteController,
                maxLines: 3,
                minLines: 2,
                decoration: InputDecoration(
                  labelText: l10n.localBookmark_noteLabel,
                  hintText: l10n.localBookmark_noteHint,
                  prefixIcon: const Icon(Symbols.notes_rounded, size: 20),
                  border: OutlineInputBorder(
                    borderRadius: BorderRadius.circular(12),
                  ),
                ),
              ),
              const SizedBox(height: 8),
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(l10n.localBookmark_pin),
                secondary: Icon(
                  Symbols.push_pin_rounded,
                  fill: _pinned ? 1 : 0,
                ),
                value: _pinned,
                onChanged: (v) => setState(() => _pinned = v),
              ),
              const SizedBox(height: 12),
              Row(
                children: [
                  TextButton.icon(
                    onPressed: _confirmDelete,
                    icon: Icon(
                      Symbols.delete_rounded,
                      color: theme.colorScheme.error,
                    ),
                    label: Text(
                      l10n.common_delete,
                      style: TextStyle(color: theme.colorScheme.error),
                    ),
                  ),
                  const Spacer(),
                  TextButton(
                    onPressed: () => Navigator.pop(context),
                    child: Text(l10n.common_cancel),
                  ),
                  const SizedBox(width: 8),
                  FilledButton(
                    onPressed: _save,
                    child: Text(l10n.common_save),
                  ),
                ],
              ),
            ],
          ),
        ),
      ),
      ),
      ),
    );
  }
}
