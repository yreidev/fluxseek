import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
// ignore: depend_on_referenced_packages
import 'package:flutter_riverpod/legacy.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../models/category.dart';
import '../models/topic.dart';
import '../services/home_feed_cache.dart';
import '../services/nodeseek/node_seek_service.dart';
import '../services/preloaded_data_service.dart';
import 'core_providers.dart';
import 'theme_provider.dart' show sharedPreferencesProvider;

class ActiveCategorySlugsNotifier extends Notifier<Set<String>> {
  @override
  Set<String> build() => <String>{};

  void add(String slug) {
    if (slug.isEmpty) return;
    if (state.contains(slug)) return;
    state = {...state, slug};
  }

  void reset() {
    state = <String>{};
  }
}

final activeCategorySlugsProvider =
    NotifierProvider<ActiveCategorySlugsNotifier, Set<String>>(
      () => ActiveCategorySlugsNotifier(),
    );

/// 分类列表 Notifier（已过滤系统默认的"未分类"）。
///
/// 冷启第 1 帧优先同步返回内存预加载 / 本地缓存 / 静态分类兜底，
/// 避免分类 chips、抽屉与帖子卡片分类徽章干等网络；随后在后台静默同步最新服务端分类。
class CategoriesNotifier extends AsyncNotifier<List<Category>> {
  SharedPreferences? _tryReadPrefs() {
    try {
      return ref.read(sharedPreferencesProvider);
    } catch (_) {
      return null;
    }
  }

  @override
  FutureOr<List<Category>> build() {
    final preloaded = PreloadedDataService();
    final preloadedSync = preloaded.categoriesSync;
    if (preloadedSync != null && preloadedSync.isNotEmpty) {
      final filtered = preloadedSync.where((c) => c.id != 1).toList();
      final prefs = _tryReadPrefs();
      if (prefs != null) {
        unawaited(HomeFeedCache.writeCategories(prefs, filtered));
      }
      return filtered;
    }

    final prefs = _tryReadPrefs();
    final cached = prefs == null ? null : HomeFeedCache.readCategories(prefs);
    final initial = (cached != null && cached.isNotEmpty)
        ? cached.where((c) => c.id != 1).toList()
        : NodeSeekService.staticCategories().where((c) => c.id != 1).toList();

    Future.microtask(() => _refreshSilently(initial, prefs));
    return initial;
  }

  Future<void> _refreshSilently(
    List<Category> current,
    SharedPreferences? prefs,
  ) async {
    if (!ref.mounted) return;
    try {
      final service = ref.read(nodeSeekClientProvider);
      final fresh = (await service.getCategories())
          .where((c) => c.id != 1)
          .toList();
      if (!ref.mounted || fresh.isEmpty) return;
      if (prefs != null) {
        unawaited(HomeFeedCache.writeCategories(prefs, fresh));
      }
      if (!_sameCategoryList(current, fresh)) {
        state = AsyncValue.data(fresh);
      }
    } catch (_) {
      // 网络失败保持本地缓存/静态兜底，不破坏首屏展示
    }
  }

  static bool _sameCategoryList(List<Category> a, List<Category> b) {
    if (a.length != b.length) return false;
    for (var i = 0; i < a.length; i++) {
      if (a[i].id != b[i].id ||
          a[i].slug != b[i].slug ||
          a[i].name != b[i].name ||
          a[i].readRestricted != b[i].readRestricted) {
        return false;
      }
    }
    return true;
  }
}

/// 分类列表 Provider（已过滤系统默认的"未分类"）
final categoriesProvider =
    AsyncNotifierProvider<CategoriesNotifier, List<Category>>(
      CategoriesNotifier.new,
    );

/// 分类 Map Provider (ID -> Category)
/// 用于快速查找
final categoryMapProvider = Provider<AsyncValue<Map<int, Category>>>((ref) {
  final categoriesAsync = ref.watch(categoriesProvider);
  return categoriesAsync.whenData((categories) {
    return {for (var c in categories) c.id: c};
  });
});

/// 可见分类 ID 集合（同步，用于 Tab 过滤）
/// 优先从已加载的 categoriesProvider 获取，加载中时从预加载数据同步提取
final visibleCategoryIdsProvider = Provider<Set<int>?>((ref) {
  final categoriesAsync = ref.watch(categoriesProvider);
  final fromProvider = categoriesAsync.whenOrNull(
    data: (categories) => {for (var c in categories) c.id},
  );
  if (fromProvider != null) return fromProvider;
  // 加载中时从预加载数据同步获取
  return PreloadedDataService().categoryIdsSync;
});

/// 侧边栏当前激活的分类 ID（仅用于桌面/平板导航高亮）
final activeSidebarCategoryIdProvider = StateProvider<int?>((ref) => null);

/// 热门标签列表 Provider
final tagsProvider = FutureProvider<List<String>>((ref) async {
  final service = ref.watch(nodeSeekClientProvider);
  return service.getTags();
});

/// 站点是否支持标签功能
final canTagTopicsProvider = FutureProvider<bool>((ref) async {
  final service = ref.watch(nodeSeekClientProvider);
  return service.canTagTopics();
});

/// 话题标题最小长度
final minTopicTitleLengthProvider = FutureProvider<int>((ref) async {
  final service = ref.watch(nodeSeekClientProvider);
  return service.getMinTopicTitleLength();
});

/// 私信标题最小长度
final minPmTitleLengthProvider = FutureProvider<int>((ref) async {
  final service = ref.watch(nodeSeekClientProvider);
  return service.getMinPmTitleLength();
});

/// 回复内容最小长度
final minPostLengthProvider = FutureProvider<int>((ref) async {
  final service = ref.watch(nodeSeekClientProvider);
  return service.getMinPostLength();
});

/// 首贴内容最小长度
final minFirstPostLengthProvider = FutureProvider<int>((ref) async {
  final service = ref.watch(nodeSeekClientProvider);
  return service.getMinFirstPostLength();
});

/// 私信内容最小长度
final minPmPostLengthProvider = FutureProvider<int>((ref) async {
  final service = ref.watch(nodeSeekClientProvider);
  return service.getMinPmPostLength();
});

/// 分类下的话题列表 Provider
final categoryTopicsProvider = FutureProvider.family<TopicListResponse, String>(
  (ref, slug) async {
    final service = ref.watch(nodeSeekClientProvider);
    return service.getCategoryTopics(slug);
  },
);
