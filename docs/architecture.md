# 架构与状态管理

## 项目形态

fluxseek 是 Flutter workspace 单仓：

- 根应用：`lib/`、`android/`、`linux/`
- 本地 workspace packages：
  - `packages/ai_model_manager`
  - `packages/enhanced_cookie_jar`
  - `packages/extended_image_lite`
  - `packages/pangutext`
  - `packages/paper_shaders`
- 开发脚本：`tool/`
- CI 辅助脚本：`scripts/ci/linux/`

`pubspec.yaml` 是依赖、workspace、asset 与字体的唯一来源；`.fvmrc` 锁定 Flutter `3.50.3`。

## 目录放置规则

- `lib/pages/`：屏幕级页面；复杂页面拆分为同名子目录下的 `widgets/`、`controllers/`、`actions/`（例如 `lib/pages/topic_detail_page/`）。
- `lib/widgets/`：跨页面复用组件，按领域分组（如 `widgets/topic/`、`widgets/post/`、`widgets/content/html_content/`、`widgets/layout/`、`widgets/common/`）。
- `lib/providers/`：Riverpod 状态与聚合导出；领域子目录包括 `topic_list/`、`topic_detail/`、`message_bus/`。
- `lib/services/`：业务服务、网络层、平台能力与持久化服务。
- `lib/models/`：纯数据模型与 JSON 映射。
- `lib/utils/`：无状态工具（URL、时间、分页、平台判断、响应式断点等）。
- `lib/modules/<feature>/`：边界清晰的功能模块（如 `lib/modules/ldc_reward/`）。

## 关键入口

- 应用启动、初始化顺序与 `ProviderScope`：`lib/main.dart`
- NodeSeek provider 聚合导出：`lib/providers/nodeseek_providers.dart`
- 网络统一导出：`lib/services/network/network.dart`
- NodeSeek 服务入口：`lib/services/nodeseek/node_seek_client.dart`、`lib/services/nodeseek/node_seek_service.dart`

## Riverpod 与 UI 约定

- 服务 provider：`lib/providers/core_providers.dart`（如 `nodeSeekClientProvider`）。
- 异步状态：`AsyncNotifier` / `AsyncNotifierProvider`（如 `CurrentUserNotifier`、`TopicListNotifier`）。
- 参数化列表状态：`topicListProvider(categoryId)` 等 provider family 位于 `lib/providers/topic_list/`。
- 聚合导出文件（如 `nodeseek_providers.dart`）仅做 `export`，不放业务逻辑。
- `build()` 内需要建立依赖时使用 `ref.watch`；仅读取配置或手动刷新参数时使用 `ref.read`。
- 刷新失败时优先保留旧数据并暴露错误状态（参考 `CurrentUserNotifier.refreshSilently()`）。
- 桌面/移动自适应优先复用 `lib/widgets/layout/` 与 `lib/utils/responsive.dart`。
- 用户可见提示优先通过 `ToastService`、现有 dialog helper 或本地化文案输出。

## 禁止事项

- 不要新建 `frontend/`、`backend/`、`api/` 等 web 风格目录。
- 不要手写修改生成文件（如 `lib/l10n/slang/strings.g.dart`）。
- 不要绕过服务层在 widget 中直接拼 NodeSeek 请求或持久化 cookie / CSRF / Cloudflare 状态。
- 不要在 UI 中伪造源响应缺失的作者、头像、权限或统计信息。
- 不要将页面私有状态提升为全局 provider，除非确有跨页面消费者。
