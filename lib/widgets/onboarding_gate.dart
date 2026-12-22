import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import '../pages/onboarding_page.dart';
import '../providers/category_provider.dart';
import '../providers/core_providers.dart';
import '../providers/message_bus/notification_providers.dart';
import '../providers/message_bus/topic_tracking_providers.dart';
import '../providers/notification_list_provider.dart';
import '../providers/pinned_categories_provider.dart';
import '../providers/theme_provider.dart';
import '../providers/topic_list/tab_state_provider.dart';
import '../providers/topic_list/topic_list_provider.dart';
import '../providers/user_content_providers.dart';

class OnboardingGate extends ConsumerStatefulWidget {
  final Widget child;

  const OnboardingGate({super.key, required this.child});

  @override
  ConsumerState<OnboardingGate> createState() => _OnboardingGateState();
}

class _OnboardingGateState extends ConsumerState<OnboardingGate> {
  bool _hasCompletedOnboarding = false;

  @override
  void initState() {
    super.initState();
    final prefs = ref.read(sharedPreferencesProvider);
    _hasCompletedOnboarding = prefs.getBool('onboarding_completed') ?? false;
  }

  Future<void> _completeOnboarding() async {
    // 在 await 前预取 ProviderContainer 与 SharedPreferences，避免组件销毁后读取 ref 崩溃。
    final container = ProviderScope.containerOf(context, listen: false);
    final prefs = container.read(sharedPreferencesProvider);
    await prefs.setBool('onboarding_completed', true);

    _refreshAfterOnboarding(container);
    if (!mounted) return;
    setState(() => _hasCompletedOnboarding = true);
  }

  void _refreshAfterOnboarding(ProviderContainer container) {
    container.invalidate(currentUserProvider);
    container.invalidate(categoriesProvider);
    container.invalidate(topicTrackingStateMetaProvider);
    container.invalidate(topicTrackingStateProvider);

    final currentCategoryId = container.read(currentTabCategoryIdProvider);
    container.invalidate(topicListProvider(currentCategoryId));

    final pinnedIds = container.read(pinnedCategoriesProvider);
    final staleTabs = <int?>{};
    for (final categoryId in [null, ...pinnedIds]) {
      if (categoryId == currentCategoryId) continue;
      staleTabs.add(categoryId);
    }
    container.read(staleTabsProvider.notifier).state = staleTabs;

    Future.delayed(const Duration(seconds: 1), () {
      container.invalidate(userSummaryProvider);
      container.invalidate(notificationListProvider);
      container.invalidate(tagsProvider);
      container.invalidate(canTagTopicsProvider);
      final activeSlugs = container.read(activeCategorySlugsProvider);
      for (final slug in activeSlugs) {
        container.invalidate(categoryTopicsProvider(slug));
      }
      container.invalidate(browsingHistoryProvider);
      container.invalidate(bookmarksProvider);
      container.invalidate(myTopicsProvider);
      container.invalidate(notificationCountStateProvider);
      container.invalidate(notificationChannelProvider);
      container.invalidate(notificationAlertChannelProvider);
      container.invalidate(latestChannelProvider);
      container.invalidate(messageBusInitProvider);
    });
  }

  @override
  Widget build(BuildContext context) {
    if (!_hasCompletedOnboarding) {
      return OnboardingPage(onComplete: _completeOnboarding);
    }

    return widget.child;
  }
}
