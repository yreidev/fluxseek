# 网络层与 NodeSeek 适配

> 具体接口字段与签名协议以 [nodeseek-api.md](nodeseek-api.md) 为准；Cookie 同步架构详述见 [cookie-sync-status.md](cookie-sync-status.md)。

## Dio 构造点与拦截器顺序

`NodeSeekDio.create()` 是统一的 Dio 构造入口，按顺序装配：

1. platform adapter
2. session guard
3. request scheduler
4. cookie manager
5. Cronet fallback
6. retry interceptor
7. request headers / CSRF
8. redirect handling
9. error handling
10. Cloudflare challenge
11. network logging

除非有意复制完整拦截器契约，否则不要为 NodeSeek 创建独立的 Dio 实例。

## Adapter 规则

- 平台选择位于 `lib/services/network/adapters/platform_adapter.dart`。
- Android 默认优先 native / Cronet 路径；WebView 仅作为需要浏览器 TLS / Cookie 行为的定向 fallback。
- Gateway URL 重写在 `_GatewayAdapterWrapper` 传输层完成，拦截器始终看到原始 NodeSeek URL。
- `forceWebViewAdapter`、`skipWebViewAdapter`、`skipCfChallenge`、`skipCsrf`、`isSilent` 等请求级 flags 属于网络契约，改动前先全局搜索现有用法。

## Cookie、CSRF 与 Cloudflare

- `CookieJar` / `EnhancedPersistCookieJar` 是唯一的持久化 cookie store；`BoundarySyncService` 仅在登录或 Cloudflare 验证成功等边界同步一次，禁止恢复后台持续同步。
- `RawSetCookieQueue` 保留原始 `Set-Cookie` headers 供后续 WebView flush。
- `AppCookieManager` 负责加载请求 cookies 并保存响应 `Set-Cookie`；保留 host-only cookie 优先级，默认不将重定向响应 cookies 写入目标域。
- Cloudflare 检测必须结合响应头与 body，禁止仅靠宽松关键词匹配。
- 手动 Cloudflare 验证完成后同步一次 `cf_clearance`，并用更新后的 `CookieJar` 状态重试原请求。
- 禁止在日志中输出 cookie 值、token 或原始密钥（仅允许记录名称、长度、布尔存在性）。
- NodeSeek 写入请求 CSRF / 动态签名（`x-csrf-challenge`、`csrf-token`、`x-csrf-token`、`x-dynamic-sign`）行为以 `docs/nodeseek-api.md` 与 `lib/services/network/interceptors/request_header_interceptor.dart` 实现为准；遇 403 `BAD CSRF` / `csrf check error` 时仅清理旧头并最多重试一次，禁止无限循环。

## NodeSeek 服务与能力边界

- `NodeSeekClient` 是面向 app 的统一入口，接口按领域拆分在 `lib/services/nodeseek/client_parts/`。
- `NodeSeekService` 负责 SSR / API 调用及模型映射，`ssr_parser.dart` 负责 HTML / 内嵌 JSON 解析；不要向 UI 暴露原始响应 map。
- 官方站点的 SSR 可能需要 WebView（`NodeSeekService.getSsrResponse()` 在官方域名或 native SSR 返回 Cloudflare 403 时切换 WebView）。
- 列表能力必须保守：只暴露已有真实响应解析与测试支撑的筛选项与排序项（源头：`lib/providers/topic_list/filter_provider.dart` 中的 `supportedTopicListFilters` 与 `sort_provider.dart` 中的 `supportedTopicSortOrders`）。未实现的模式不得暴露在 UI 中；持久化了不支持的旧值时应回退到 `latest` / `defaultOrder`。
- 静态分类兜底位于 `NodeSeekService.staticCategoryData`；首屏预加载逻辑见 `PreloadedDataService`。
- 头像与媒体 URL 规范化统一使用 `UrlHelper.resolveUrlWithCdn()` 等工具函数。

## 验证

- 改动 adapter / cookie / interceptor 后运行 `test/services/network/` 下对应测试及 `just analyze`。
- 改动 SSR 解析后在 `test/services/nodeseek/ssr_parser_test.dart` 补充或更新测试。
