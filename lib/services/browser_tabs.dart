import 'package:flutter/foundation.dart';

/// 内置浏览器搜索引擎选项（零联网建议，仅在用户主动提交非 URL 文本时构造查询 URL）。
enum BrowserSearchEngine {
  google('Google', 'https://www.google.com/search?q='),
  bing('Bing', 'https://www.bing.com/search?q='),
  duckDuckGo('DuckDuckGo', 'https://duckduckgo.com/?q=');

  const BrowserSearchEngine(this.label, this.searchPrefix);

  final String label;
  final String searchPrefix;

  String buildSearchUrl(String query) =>
      '$searchPrefix${Uri.encodeQueryComponent(query.trim())}';
}

/// 将地址栏输入解析为目标 URL：
/// - 完整 `http://` 或 `https://` 直接返回
/// - 看似域名（含 `.` 且不含空格）自动补全 `https://`
/// - 其他文本使用当前搜索引擎构造查询地址
String resolveBrowserInput(
  String rawInput, {
  BrowserSearchEngine engine = BrowserSearchEngine.google,
}) {
  final trimmed = rawInput.trim();
  if (trimmed.isEmpty) return '';
  if (trimmed.startsWith('http://') || trimmed.startsWith('https://')) {
    return trimmed;
  }
  final looksLikeDomain =
      !trimmed.contains(RegExp(r'\s')) &&
      (trimmed.contains('.') ||
          trimmed.startsWith('localhost') ||
          trimmed.contains(':'));
  if (looksLikeDomain) {
    final candidate = 'https://$trimmed';
    final uri = Uri.tryParse(candidate);
    if (uri != null && uri.host.isNotEmpty) {
      return candidate;
    }
  }
  return engine.buildSearchUrl(trimmed);
}

/// 内置浏览器标签页数据模型。
@immutable
class BrowserTab {
  const BrowserTab({
    required this.id,
    required this.url,
    this.title = '',
    this.progress = 0,
    this.isLoading = false,
    this.canGoBack = false,
    this.canGoForward = false,
    this.snapshot,
    required this.updatedAt,
  });

  final String id;
  final String url;
  final String title;
  final double progress;
  final bool isLoading;
  final bool canGoBack;
  final bool canGoForward;
  final Uint8List? snapshot;
  final DateTime updatedAt;

  String get displayTitle {
    if (title.trim().isNotEmpty) return title.trim();
    final uri = Uri.tryParse(url);
    if (uri != null && uri.host.isNotEmpty) return uri.host;
    return url.isNotEmpty ? url : 'New Tab';
  }

  String get host {
    final uri = Uri.tryParse(url);
    return uri?.host ?? '';
  }

  BrowserTab copyWith({
    String? url,
    String? title,
    double? progress,
    bool? isLoading,
    bool? canGoBack,
    bool? canGoForward,
    Uint8List? snapshot,
    bool clearSnapshot = false,
    DateTime? updatedAt,
  }) {
    return BrowserTab(
      id: id,
      url: url ?? this.url,
      title: title ?? this.title,
      progress: progress ?? this.progress,
      isLoading: isLoading ?? this.isLoading,
      canGoBack: canGoBack ?? this.canGoBack,
      canGoForward: canGoForward ?? this.canGoForward,
      snapshot: clearSnapshot ? null : (snapshot ?? this.snapshot),
      updatedAt: updatedAt ?? this.updatedAt,
    );
  }
}

/// 内置浏览器多标签页与底部收起栏状态控制器。
class BrowserTabsController extends ChangeNotifier {
  BrowserTabsController({
    this.maxTabs = defaultMaxTabs,
    DateTime Function()? clock,
  }) : _clock = clock ?? DateTime.now;

  static final BrowserTabsController instance = BrowserTabsController();
  static const int defaultMaxTabs = 12;

  final int maxTabs;
  final DateTime Function() _clock;
  final List<BrowserTab> _tabs = [];
  String? _activeTabId;
  bool _isMinimized = false;
  bool _isOverviewOpen = false;
  BrowserSearchEngine _searchEngine = BrowserSearchEngine.google;
  int _seq = 0;

  List<BrowserTab> get tabs => List.unmodifiable(_tabs);
  int get tabCount => _tabs.length;
  bool get hasTabs => _tabs.isNotEmpty;
  String? get activeTabId => _activeTabId;
  bool get isMinimized => _isMinimized && _tabs.isNotEmpty;
  bool get isOverviewOpen => _isOverviewOpen && _tabs.isNotEmpty;
  BrowserSearchEngine get searchEngine => _searchEngine;

  BrowserTab? get activeTab {
    if (_activeTabId == null) return _tabs.isEmpty ? null : _tabs.first;
    for (final tab in _tabs) {
      if (tab.id == _activeTabId) return tab;
    }
    return _tabs.isEmpty ? null : _tabs.first;
  }

  /// 创建或激活一个标签页；超过 [maxTabs] 时淘汰最久未更新的标签。
  BrowserTab openTab(
    String url, {
    String title = '',
    bool activate = true,
    bool minimize = false,
  }) {
    final id = 'tab_${++_seq}_${_clock().microsecondsSinceEpoch}';
    final tab = BrowserTab(
      id: id,
      url: url,
      title: title,
      updatedAt: _clock(),
    );
    _tabs.insert(0, tab);
    if (_tabs.length > maxTabs) {
      // 淘汰最久未更新且非激活的标签
      var evictIndex = _tabs.length - 1;
      for (var i = _tabs.length - 1; i >= 0; i--) {
        if (_tabs[i].id != _activeTabId && _tabs[i].id != id) {
          evictIndex = i;
          break;
        }
      }
      _tabs.removeAt(evictIndex);
    }
    if (activate) {
      _activeTabId = id;
      _isMinimized = minimize;
      _isOverviewOpen = false;
    }
    notifyListeners();
    return tab;
  }

  /// 更新已有标签元信息（若不存在则忽略）。
  void updateTab(
    String id, {
    String? url,
    String? title,
    double? progress,
    bool? isLoading,
    bool? canGoBack,
    bool? canGoForward,
    Uint8List? snapshot,
    bool clearSnapshot = false,
  }) {
    final index = _tabs.indexWhere((t) => t.id == id);
    if (index < 0) return;
    _tabs[index] = _tabs[index].copyWith(
      url: url,
      title: title,
      progress: progress,
      isLoading: isLoading,
      canGoBack: canGoBack,
      canGoForward: canGoForward,
      snapshot: snapshot,
      clearSnapshot: clearSnapshot,
      updatedAt: _clock(),
    );
    notifyListeners();
  }

  /// 最小化当前标签（收起到 `BrowserDockHost` 底栏）。
  void minimize({String? tabId, Uint8List? snapshot}) {
    if (_tabs.isEmpty) return;
    final targetId = tabId ?? _activeTabId ?? _tabs.first.id;
    final index = _tabs.indexWhere((t) => t.id == targetId);
    if (index >= 0) {
      _activeTabId = targetId;
      if (snapshot != null) {
        _tabs[index] = _tabs[index].copyWith(
          snapshot: snapshot,
          updatedAt: _clock(),
        );
      }
    }
    _isMinimized = true;
    _isOverviewOpen = false;
    notifyListeners();
  }

  /// 恢复指定或最近活跃的标签页。
  BrowserTab? restore({String? tabId}) {
    if (_tabs.isEmpty) return null;
    final targetId = tabId ?? _activeTabId ?? _tabs.first.id;
    final index = _tabs.indexWhere((t) => t.id == targetId);
    if (index < 0) return null;
    _activeTabId = targetId;
    _isMinimized = false;
    _isOverviewOpen = false;
    notifyListeners();
    return _tabs[index];
  }

  void setOverviewOpen(bool open) {
    final next = open && _tabs.isNotEmpty;
    if (_isOverviewOpen == next) return;
    _isOverviewOpen = next;
    notifyListeners();
  }

  void setSearchEngine(BrowserSearchEngine engine) {
    if (_searchEngine == engine) return;
    _searchEngine = engine;
    notifyListeners();
  }

  /// 关闭单个标签页。
  void closeTab(String id) {
    final index = _tabs.indexWhere((t) => t.id == id);
    if (index < 0) return;
    _tabs.removeAt(index);
    if (_tabs.isEmpty) {
      _activeTabId = null;
      _isMinimized = false;
      _isOverviewOpen = false;
    } else if (_activeTabId == id) {
      final nextIndex = index < _tabs.length ? index : _tabs.length - 1;
      _activeTabId = _tabs[nextIndex].id;
    }
    notifyListeners();
  }

  /// 关闭全部标签页。
  void closeAll() {
    if (_tabs.isEmpty && !_isMinimized && !_isOverviewOpen) return;
    _tabs.clear();
    _activeTabId = null;
    _isMinimized = false;
    _isOverviewOpen = false;
    notifyListeners();
  }
}
