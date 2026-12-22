import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:fluxseek/services/browser_tabs.dart';

void main() {
  group('resolveBrowserInput', () {
    test('keeps explicit http/https URLs', () {
      expect(
        resolveBrowserInput('https://www.nodeseek.com/post-1-1'),
        'https://www.nodeseek.com/post-1-1',
      );
      expect(resolveBrowserInput('http://localhost:8080'), 'http://localhost:8080');
    });

    test('prepends https for bare domains', () {
      expect(resolveBrowserInput('nodeseek.com'), 'https://nodeseek.com');
    });

    test('builds search URL using selected engine', () {
      expect(
        resolveBrowserInput('flutter m3e', engine: BrowserSearchEngine.google),
        'https://www.google.com/search?q=flutter+m3e',
      );
      expect(
        resolveBrowserInput('flutter m3e', engine: BrowserSearchEngine.bing),
        'https://www.bing.com/search?q=flutter+m3e',
      );
      expect(
        resolveBrowserInput(
          'flutter m3e',
          engine: BrowserSearchEngine.duckDuckGo,
        ),
        'https://duckduckgo.com/?q=flutter+m3e',
      );
    });
  });

  group('BrowserTabsController', () {
    test('opens, minimizes, restores, and closes tabs cleanly', () {
      var ticks = 0;
      final ctrl = BrowserTabsController(
        maxTabs: 3,
        clock: () => DateTime.utc(2026, 1, 1, 0, 0, ticks++),
      );

      final t1 = ctrl.openTab('https://example.com/1', title: 'One');
      final t2 = ctrl.openTab('https://example.com/2', title: 'Two');
      expect(ctrl.tabCount, 2);
      expect(ctrl.activeTabId, t2.id);

      ctrl.minimize(tabId: t2.id, snapshot: Uint8List.fromList([1, 2, 3]));
      expect(ctrl.isMinimized, isTrue);
      expect(ctrl.activeTab?.snapshot, isNotNull);

      ctrl.setOverviewOpen(true);
      expect(ctrl.isOverviewOpen, isTrue);

      final restored = ctrl.restore(tabId: t1.id);
      expect(restored?.id, t1.id);
      expect(ctrl.isMinimized, isFalse);
      expect(ctrl.isOverviewOpen, isFalse);

      ctrl.closeTab(t1.id);
      expect(ctrl.tabCount, 1);
      expect(ctrl.activeTabId, t2.id);

      ctrl.closeAll();
      expect(ctrl.hasTabs, isFalse);
      expect(ctrl.isMinimized, isFalse);
      expect(ctrl.isOverviewOpen, isFalse);
    });

    test('evicts oldest inactive tab when maxTabs exceeded', () {
      var ticks = 0;
      final ctrl = BrowserTabsController(
        maxTabs: 2,
        clock: () => DateTime.utc(2026, 1, 1, 0, 0, ticks++),
      );

      final t1 = ctrl.openTab('https://example.com/1');
      final t2 = ctrl.openTab('https://example.com/2');
      final t3 = ctrl.openTab('https://example.com/3');

      expect(ctrl.tabCount, 2);
      final ids = ctrl.tabs.map((t) => t.id).toSet();
      expect(ids, contains(t3.id));
      expect(ids, contains(t2.id));
      expect(ids, isNot(contains(t1.id)));
    });
  });
}
