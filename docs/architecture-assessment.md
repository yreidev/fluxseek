# 架构与五端差距评估

> 基线：`fluxseek` `HEAD = c45e450`（Flutter `3.50.3` / Dart `^3.14.3` / GPL-3.0）。  
> 上游对照：`Lingyan000/fluxdo` `main` 及子模块 `Lingyan000/fluxdo_render`（commit `520fac5e6bd544892627b36e9bca7f2111b16fe8`）。  
> 相关规范：[architecture.md](architecture.md)、[android-build.md](android-build.md)、[android-performance.md](android-performance.md)、[network-and-nodeseek.md](network-and-nodeseek.md)、[release.md](release.md)。

## 决策总览

| 评估对象 | 当前结论 | `fluxseek` 现状 | 关键阻塞 / 风险 |
| --- | --- | --- | --- |
| `core/` Rust Workspace（`fluxdo_core`） | **暂不引入** | `native_dio_adapter 1.8.0` + `WebViewHttpAdapter` + `re_highlight 0.0.3` + `jovial_svg 1.1.32` | Rust `1.96` / edition 2024 + BoringSSL + 4 个 vendored `rama-*` crate + 五端原生构建分发 |
| `packages/fluxdo_render` | **暂不引入** | `flutter_widget_from_html 0.18.0` + 45 个定制渲染文件 | `discourse-GPL-2.0.txt` 许可证兼容性未核实 + 14 类 Discourse 宿主回调耦合 |
| Linux.do / Discourse 专属模块 | **不移植，清理存量残留** | 无 QuickJS/`rfw`/Chat/User API Key；残留 `metaverse_page.dart`、`cdk_*`、`ldc_*` 等空壳 | NodeSeek 无对应接口；存量代码误将 `baseUrl` 替换为 `nodeseek.com` |
| 五端 Runner 与 CI 差距 | **当前仅支持 Android CI** | 仓库仅含 `android/`、`linux/`；缺 `ios/`、`macos/`、`windows/` | `flutter_inappwebview_windows` UAF、CocoaPods、LiteRT、`libmpv`/`mimalloc`、Web 资产清理与签名 |
| 延后/排除项（见 §5） | **按触发条件复评** | 未启用 Crashlytics 符号上传、未 patch `dio 5.11.1`、排除节日主题与 `mise.toml` | 避免为未复现问题提前背负长期维护成本 |

> 注：Wave 2 并行改造中引入的 `packages/fluxdo_ocr` 属于独立按需 OCR 能力，与本评估中暂不引入的 `core/`（`fluxdo_core`）无捆绑关系。

---

## 1. `core/` Rust Workspace（统一原生核心 `fluxdo_core`）

### 1.1 上游结构与工程复杂度

上游 `core/Cargo.toml` 使用 `resolver = "3"`、`default-members = ["fluxdo_core"]`，将 3 个子 crate 聚合打包为单一五端产物（`cdylib` + `staticlib`），Release Profile 为 `lto = true`、`codegen-units = 1`、`opt-level = 2`、`strip = true`、`panic = "unwind"`（FFI 边界依赖 `catch_unwind`），且必须设置 `[profile.release.build-override] strip = false`（避免剥坏过程宏 dylib）。

| Crate | 产物类型 | 关键重依赖与平台耦合 |
| --- | --- | --- |
| `fluxdo_core` | `cdylib` + `staticlib` | 统一导出壳，迫使五端同步承担全量依赖与构建成本 |
| `fluxdo_net`（`net_core/`） | `rlib`（含 `gen_ca` bin） | `tokio`、`rama`（git 固定 rev `23d59722` + BoringSSL + QUIC/H3）、`shadowsocks 1.24`、`hickory-proto 0.24`；Linux 运行期 `libloading` 探测 GnuTLS；Android 用 `ndk-context` + `jni-sys` 回调 Java `TrustManager` |
| `fluxdo_highlight`（`highlight_core/`） | `rlib` | `syntect 5.3` + `two-face 0.5`（纯 Rust `regex-fancy` 高亮） |
| `fluxdo_svg`（`svg_core/`） | `rlib` | `resvg 0.51.0`（复杂静态 SVG 后台光栅化，运行期加载系统字体） |

具体构建与维护代价（`core/.cargo/config.toml`、`mise.toml`、`docs/development.md`）：

1. **4 个完整 vendored `rama` crate**：`[patch."https://github.com/plabayo/rama"]` 维护 `rama-crypto`、`rama-quic`、`rama-http-types`、`rama-http-core`（位于 `net_core/vendor/`），上游升级与安全补丁需手工 rebase。
2. **工具链跃迁**：要求 Rust `1.96.0`（`edition = "2024"`、`rust-version = "1.96"`）；上游 `mise.toml` 另锁定 Temurin JDK `21`（而 `fluxseek` 当前 `.github/workflows/build.yaml` 使用 Temurin JDK `17`）。
3. **Android `c++_static` 强约束**：4 个 ABI（`aarch64`、`armv7`、`x86_64`、`i686`）均强制 `BORING_BSSL_RUST_CPPLIB_<target> = "c++_static"`。核查 `c45e450` 产出的 arm64 release APK（13 个 `.so`，总包 `27,340,546 bytes` / `26.07 MiB`），**当前未附带 `libc++_shared.so`**；一旦引入 BoringSSL 且未静态链接 C++ 运行库，将直接导致加载崩溃。
4. **Apple 最低部署目标强绑定**：必须同步锁定 `IPHONEOS_DEPLOYMENT_TARGET = "15.0"`、`MACOSX_DEPLOYMENT_TARGET = "12.0"` 与 Podfile 对齐，防止 `aws-lc`/BoringSSL 等 C 依赖编出 `___chkstk_darwin` 等未定义符号。
5. **五端构建与分发重构**：上游已在 Windows/iOS 移除工程内自动 cargo/shell build hook，改为先通过仓库脚本预编译落盘至 `<platform>/runner/native/` 再打包（macOS 仅保留 copy/sign）。引入 `fluxdo_core` 等同于接管一套完整的五端原生编译、缓存、签名与产物分发流水线。

### 1.2 与 `fluxseek` 现有方案对比

| 能力 | `fluxseek` 现状（`c45e450`） | 主要特征 |
| --- | --- | --- |
| 网络传输与指纹 | `native_dio_adapter 1.8.0`（Android `cronet_http 1.10.3`，Apple `URLSession` 并禁用自动 Cookie，Windows/Linux/Apple debug `IOHttpClientAdapter`）+ `WebViewHttpAdapter`（`lib/services/network/` 共 40 文件） | `libcronet.143.0.7445.0.so` 未压缩 `6.50 MB`；`NetworkSettingsService` 中 DoH/Gateway/MITM 已永久禁用，仅保留接口占位 |
| 代码高亮 | `re_highlight 0.0.3`（`lib/services/highlighter_service.dart` 白名单引入 28 个语言文件，支持 `Isolate`） | 剔除 `languages/all.dart` 后包体由约 `2 MB` 降至约 `635 KB`（见 [android-performance.md](android-performance.md)） |
| SVG 渲染 | `jovial_svg 1.1.32` + `SvgUtils.sanitize`（`lib/utils/svg_utils.dart` 剥离 `<filter>`、SMIL 动画、嵌套 `<svg>`） | 纯 Dart，零额外原生库；`HtmlWidgetFactory` 已缓存 SVG 加载 `Future` |

### 1.3 单 crate 重评触发条件

**核心原则：绝不应为了高亮或 SVG 等单一轻量能力整体迁入 `fluxdo_core` / `net_core` / `rama`。** 若未来出现需求，应按单个能力独立拆出轻量 crate 评估：

- **`net_core` / `rama`**：仅当以下条件之一持续出现且 `native_dio_adapter + WebViewHttpAdapter` 无法解决时重评：
  1. NodeSeek 风控升级导致 `Cronet` / `URLSession` + `WebViewHttpAdapter` 无法稳定通过 TLS/JA3/JA4 或 HTTP/3 指纹校验，且无更轻量的原生替代方案；
  2. 产品明确要求进程内代理引擎（如内置 Shadowsocks / DoH / QUIC-H3 穿透）——目前 `NetworkSettingsService` 已永久禁用本地代理与 DoH；
  3. WebView 进程内存/初始化开销在桌面端或低端 Android 上成为已量化的 P0 稳定性瓶颈，且 `aliveGuard` 等补丁仍无法根治。
- **`highlight_core`（`syntect` + `two-face`）**：仅当 `re_highlight` 出现已证实的大代码块性能瓶颈（如 `Isolate` 内解析仍阻塞）、高频语言语法严重失真、或需扩展至 100+ 语言且 Dart AOT 增量不可接受时，**单独评估轻量 Rust crate**，不绑定 `rama`。
- **`svg_core`（`resvg`）**：仅当 NodeSeek 帖子/徽章/头像高频出现 `jovial_svg` + `SvgUtils.sanitize` 无法正确渲染的 `<filter>` / 复杂渐变 / `<text>` / 嵌套 SVG，且成为真实用户反馈缺陷时，**单独评估轻量 `resvg` crate 或平台光栅化兜底**。

---

## 2. `packages/fluxdo_render`

### 2.1 上游形态与耦合面

- **挂载方式**：独立 git 子模块 `https://github.com/Lingyan000/fluxdo_render.git` @ `520fac5e6bd544892627b36e9bca7f2111b16fe8`（1006 文件）。虽 README 仍标注“底盘建设中”，实际已包含完整 HTML 渲染器、自研逻辑选区引擎（`lib/src/selection/`，21 文件，用于规避 Flutter `SelectionArea` 在虚拟化 Sliver 内的 `#124078` 崩溃）及语义编辑器，并附带 `shaders/spoiler.frag`。
- **依赖较干净**：仅依赖 `flutter`、`material_ui`、`cupertino_ui`、`html: ^0.15.5`、`characters: ^1.4.1`。
- **但业务耦合极深**：`lib/src/render/` 中至少 14 类处理器强绑定 Discourse cooked HTML 结构与宿主回调：
  - `onebox_handler.dart`、`poll_handler.dart`、`policy_handler.dart`、`chat_transcript_handler.dart`
  - `local_date_handler.dart`、`quote_avatar_handler.dart`、`quote_card.dart`、`mention_handler.dart`
  - `emoji_handler.dart`、`hashtag_icons.dart`、`lazy_video_handler.dart`、`ai_content_badge.dart`
  - `footnote_handler.dart`、`image_grid_layout.dart`
- **跨包外泄**：上游 `lib/theme/shape_presets.dart` 与 `lib/theme/app_colors.dart` 直接导入 `fluxdo_render` 的 `FluxdoRenderShapes` 与 `FluxdoRenderPalette`（Wave 2 移植主题系统时已明确要求剥离）。

### 2.2 许可证风险（GPL-2.0 vs GPL-3.0）

- `fluxseek` 根目录 [LICENSE](../LICENSE) 为 **GNU GPL-3.0**。
- 上游 `fluxdo_render` 仓库内存在 `lib/src/editor/port_probe/licenses/discourse-GPL-2.0.txt`。
- **合规结论**：GPL-2.0-only 与 GPL-3.0 **不兼容**，仅当源代码授权声明允许 “GPL-2.0 or later” 时才可并入 GPL-3.0 工程。在逐文件审计 `fluxdo_render` 的 `NOTICE.md`、`discourse-GPL-2.0.txt` 及相关源码头（尤其是 `lib/editor.dart`、`semantic_editor.dart`、`port_probe/`）确认许可证兼容性之前，**严禁直接引入 `fluxdo_render`（哪怕仅使用部分文件）**。

### 2.3 NodeSeek 适配成本 vs 维持 `flutter_widget_from_html`

- **`fluxseek` 现状**：依赖 `flutter_widget_from_html 0.18.0`，`lib/widgets/content/html_content/` 共 45 个文件，已完成 NodeSeek 专属适配：
  - `builders/node_seek_tabs_builder.dart`（解析 `.nsk-magic-tab-title` / `.nsk-magic-tab-body`）
  - `builders/quote_card_builder.dart`、`onebox_card_builder.dart`、`spoiler_builder.dart`、`code_block_builder.dart`、`math_builder.dart`、`table_builder.dart`、`details_builder.dart`、`footnote_builder.dart`、`image_grid_builder.dart`、`lazy_video_builder.dart`、`mention_builder.dart` 等
  - `chunked/`（长帖分块渲染缓存）
  - `lib/services/sticker_handler.dart`（硬编码 NodeSeek 5 组贴图：`ac` 149 / `yct` 22 / `xhj` 32 / `emoji` 49 / `app` 2，其中 `emoji` 分组由视频映射为 `.png` 静态封面）
- **迁入成本**：即便排除 Discourse 专属处理器（`poll`、`policy`、`chat_transcript`、`local_date`、`hashtag_icons`），仍需重写 NodeSeek `nsk-magic-tab`、贴图短码、SSR 引用/折叠/剧透规则及画廊回调，并承担子模块同步与升级风险，收益与当前投入不成比例。

### 2.4 重评触发条件

仅在同时满足第 1 条与第 2/3 条之一时重评：

1. **合规前提**：完成 `NOTICE.md` 与 `discourse-GPL-2.0.txt` 法律核查，确认目标子集可合规并入 GPL-3.0（或仅单独借鉴无 GPL-2.0 污染的逻辑选区模块）；
2. Flutter `SelectionArea` 在虚拟化 Sliver 下的 `#124078` 崩溃在 `fluxseek` 真实长帖中高频复现，且上游 Flutter 未修复、`chunked/` 也无法规避；
3. `flutter_widget_from_html` 停止维护，或在 Flutter 升级/长帖性能基线（Profile 模式帧耗时）中出现无法通过定制 builder/分块缓解的结构性瓶颈。

---

## 3. Linux.do / Discourse 专属模块评估

| 模块 | 上游定位 | `fluxseek` 现状（`c45e450`） | 建议 | 重评触发条件 |
| --- | --- | --- | --- | --- |
| `metaverse` QuickJS / `rfw` 与 mini-apps | Linux.do 生态小应用运行时；Linux 依赖 `quickjs_engine_plugin`（需 `FLUTTER_PLUGIN_EXPORT` 宏补丁） | **未接入** QuickJS/`rfw`；但存量保留未被引用的 `lib/pages/metaverse_page.dart`、`lib/l10n/modules/metaverse/*`（`profile_page.dart` / `settings_page.dart` 均无入口） | **不移植**；后续单独 PR 清理空壳页面与 l10n | NodeSeek 推出官方小程序/插件平台且有明确安全沙箱需求 |
| Discourse Chat（`chat_transcript` / 频道聊天） | Discourse 实时聊天与引用转录 | **未接入**（`lib/pages/topic_detail_page/widgets/ai_chat_*` 为本地 AI 对话，非论坛聊天） | **不移植** | NodeSeek 上线官方实时聊天 API |
| CDK / Connect（OAuth / 积分打赏生态） | Linux.do Connect、CDK、LDC 打赏 | 存量保留 `lib/services/{cdk,ldc}_oauth_service.dart`、`lib/modules/ldc_reward/`、`lib/models/{cdk,ldc}_user_info.dart`、`lib/providers/{cdk,ldc}_providers.dart`、`lib/widgets/{cdk,ldc}_balance_card.dart`，其中 `baseUrl` 被机械替换为 `https://www.nodeseek.com`（指向不存在的 `/api/v1/oauth/login`、`/epay/pay/distribute`）。**注**：`lib/models/connect_stats.dart` 仍被 `profile_stats_edit_page.dart`、`directory_providers.dart`、`profile_stats_card.dart` 引用，属独立资料统计模型，勿与 OAuth 混淆 | **不移植**；排期清理 `cdk_*` / `ldc_*` / `metaverse_*` 死代码（清理前先核对 `connect_stats` 归属） | NodeSeek 官方开放对应 OAuth / 积分或打赏 API |
| User API Key | Discourse 客户端 RSA 加密授权协议 | **未接入**（NodeSeek 使用 Cookie + CSRF + 动态签名，见 [network-and-nodeseek.md](network-and-nodeseek.md)） | **不移植** | NodeSeek 支持官方用户 API Key 授权，或 `fluxseek` 转型为多论坛/兼容 Discourse 客户端 |

---

## 4. 五端 Runner 与 CI 差距清单

### 4.1 现状盘点（`c45e450`）

- **存在 Runner**：`android/`、`linux/`。
- **缺失 Runner**：`ios/`、`macos/`、`windows/` 目录均不存在。
- **CI 覆盖**：[`.github/workflows/build.yaml`](../.github/workflows/build.yaml) **仅包含 `build_android`（`arm64-v8a`、`armeabi-v7a`、`x86_64`）与 `release`**，尚未接入 Linux、iOS、macOS、Windows 任一构建任务。
- **已知脚本漂移**：[`scripts/ci/linux/build_bundle.sh`](../scripts/ci/linux/build_bundle.sh) 默认 `FLUTTER_VERSION="${FLUTTER_VERSION:-3.41.5}"`，与 [`.fvmrc`](../.fvmrc) 及 `build.yaml` 中的 `3.50.3` 不一致。
- **插件平台实现缺口**：[`pubspec.yaml`](../pubspec.yaml) 当前仅声明 `flutter_avif_android`、`flutter_avif_linux` 与 `flutter_avif_platform_interface`（`3.1.0`），缺失 Apple 与 Windows 端 AVIF 实现包（若接入对应 runner 需补齐或提供降级）。

### 4.2 逐平台准入前置项

#### Windows（缺 `windows/`）

- [ ] **补丁 `flutter_inappwebview_windows`（`pubspec.lock` 当前已锁 `0.7.0-beta.3`）**：
  - 合入上游 `5e0a5646` 的 `aliveGuard` UAF 修复：在 `in_app_webview.h` 新增 `std::shared_ptr<bool> aliveGuard = std::make_shared<bool>(true)`，析构置 `false`，并在全部异步 COM 回调（至少 8 处：`frameTree`、`webMessage`、`frameMessage`、`PermissionResponse`、`CustomSchemeResponse`、`WebResourceResponse`、`DownloadStartResponse`、`createContentWorld`）按值捕获并判活，防止 CF 验证销毁 WebView 时闪退。
  - 同步合入上游 `6dcc75ef`（原生层资源/纹理/桥接泄漏修复）与 `b4d94a37`（非 Secure Cookie 同步修复）。
- [ ] **`windows/CMakeLists.txt` 基线配置**：`cmake >= 3.14`、`cxx_std_17`、`/utf-8`（防中文 936 代码页乱码）、`/W4 /WX /wd4100`、`_HAS_EXCEPTIONS=0`、`InstallRequiredSystemLibraries`（随包分发 VC++ 运行库），并在 install 期拷贝 `runner/native/` 与 `native_assets/windows/`。
- [ ] **视频与音频后端（若后续接入 `media_kit`）**：随包分发 `libmpv-2.dll`（`media_kit_libs_windows_video ^1.0.11` + `video_player_media_kit ^2.0.0`，可与 `just_audio_media_kit` 共用）；上游可选构建期下载约 `81 MB` `ffmpeg.exe`（失败需降级系统 PATH）。
- [ ] **深链注册**：通过 `win32_registry` 注册 `fluxseek://`（勿沿用上游 `discourse://` / `fluxdo://`）。
- [ ] **对称 Web 资产清理**：在 CMake install 步骤后删除 `<bundle>/data/flutter_assets/packages/**/web`（见 [android-build.md](android-build.md)）。
- [ ] **OCR 原生构建（若启用 `fluxdo_ocr`）**：确认构建机具备 C 编译工具链，可拉取 PyPI `ai_edge_litert-2.4.0-cp312-win_{amd64,arm64}.whl`（提取 `libLiteRt.dll`），或离线预置 runtime / 设 `FLUXSEEK_DISABLE_OCR_NATIVE=1`。
- [ ] **文件保存**：接入 `file_selector`（桌面端不走 `gal`）。
- [ ] **CI 与签名**：`windows-latest` runner、Authenticode 代码签名证书（或先发未签名 ZIP 并注明 SmartScreen 提示）、MSIX/安装包打包策略。

#### iOS（缺 `ios/`）

- [ ] **锁定 CocoaPods**：保持 `pubspec.yaml` 中 `flutter.config.enable-swift-package-manager: false`（`flutter_avif` 与 `super_native_extensions` 均未支持 SwiftPM）。
- [ ] **`ios/Podfile`**：`platform :ios, '15.0'`、`use_frameworks!`；若原生插件需要 ObjC 异常捕获，留意上游依赖的 `SwiftTryCatch` git fork（`williamFalcon/SwiftTryCatch.git @ 6effaa3`，原仓已删）。
- [ ] **AVIF 实现**：补齐或评估 `flutter_avif_ios`（同时保持 `flutter_avif` 与 `native_animated_image` 并存，后者在 iOS 使用动态 xcframework 以避开 Xcode 16 `-force_load` 冲突）。
- [ ] **OCR 原生构建（若启用 `fluxdo_ocr`）**：LiteRT `TensorFlowLiteC.xcframework.zip` 仅含 `arm64` 真机与 `arm64` 模拟器（**不支持 x64 模拟器**）；`src/ios_runtime.c` 经 `CBuilder.library` + `-Xlinker -force_load` 静态链接 `c++`/`Foundation`/`CoreFoundation`，**必须在 Xcode 16 真机/CI 实测验证**。注：iOS 优先走 Apple Vision `MethodChannel`，无需下载 OCR 模型。
- [ ] **对称 Web 资产清理**：新增 Xcode Run Script Build Phase（或复用 `scripts/strip_web_assets.sh`），删除 `App.framework/flutter_assets/packages/**/web`。
- [ ] **无工程内 Rust hook**：若未来引入原生 Rust 库，沿用预编译落盘 `ios/runner/native/` 策略。
- [ ] **CI 与签名**：`macos-latest` runner、Apple Developer 账号、Distribution Certificate、Provisioning Profile、App Store Connect API Key（或先提供未签名 IPA/TestFlight 策略）。

#### macOS（缺 `macos/`）

- [ ] **锁定 CocoaPods**：保持 `enable-swift-package-manager: false`。
- [ ] **`macos/Podfile`**：`platform :osx, '12.0'`、`use_frameworks!`；保留轻量 native dylib copy/sign Build Phase。
- [ ] **AVIF 与网络兼容**：补齐/评估 `flutter_avif_macos`；`lib/services/network/adapters/platform_adapter.dart` 已内置 macOS `< 14` 回退 `IOHttpClientAdapter`（规避 `dart-lang/native#3011` SIGBUS）。
- [ ] **OCR 原生构建（若启用 `fluxdo_ocr`）**：`CLiteRT_mac.xcframework.zip` 为通用二进制（universal binary），Dart Build Hooks 拒绝 universal dylib，**必须执行 `lipo -thin` 拆为单架构 Mach-O**。
- [ ] **对称 Web 资产清理**：删除 `.app/Contents/Frameworks/App.framework/Resources/flutter_assets/packages/**/web`。
- [ ] **文件保存**：接入 `file_selector`（桌面端不走 `gal`）。
- [ ] **CI、权限与公证**：`macos-latest` runner、Entitlements（网络、Keychain、文件读写）、Hardened Runtime、Developer ID Application 证书、`notarytool` 公证及 DMG 打包。

#### Linux（已有 `linux/`，缺 CI 与多项收敛）

- [x] 基础骨架已有：`linux/CMakeLists.txt`（`cmake >= 3.13`、`cxx_std_14`、`-Wall`、`RPATH "$ORIGIN/lib"`、`gtk+-3.0`、`native_assets/linux/`、离线 `third_party/nlohmann_json`、`fluxseek.desktop`）与 vendored `packages/flutter_inappwebview_linux`。
- [ ] **补齐对称 Web 资产清理**：`linux/CMakeLists.txt` 当前**未**在 install 后删除 `<bundle>/data/flutter_assets/packages/**/web`。
- [ ] **对齐 Flutter 版本与 CI runner**：将 `scripts/ci/linux/build_bundle.sh` 默认 `FLUTTER_VERSION` 从 `3.41.5` 升至 `3.50.3`；在 `.github/workflows/build.yaml` 增加 Linux job（现有脚本基于 Arch `pacman`，`ubuntu-latest` 需改写 `apt` 依赖或使用 Arch 容器）。
- [ ] **核查 `runner/native/` 安装路径**：当前 `linux/CMakeLists.txt` 安装至 `${CMAKE_INSTALL_PREFIX}/native`，而 `RPATH` 指向 `$ORIGIN/lib`；若未来放入 `.so`，需确认加载路径或改放 `lib/`。
- [ ] **视频/音频后端（若后续接入 `media_kit`）**：
  - 视频：`video_player_media_kit ^2.0.0` + `media_kit_libs_linux ^1.2.1`（运行期 `dlopen` 系统 `libmpv.so.2`，需在系统依赖与 CI 中补 `mpv`）。
  - **离线 `mimalloc` 坑点**：`media_kit_libs_linux` 的 CMake configure 阶段会联网下载 `mimalloc`，在禁网/Flatpak 构建环境下必须在 `scripts/ci/linux/patch_plugins.sh` 中 patch 指向 vendored 副本。
  - 音频：若引入 `just_audio_gst`，需补 `audioplayers_linux`（GStreamer）与系统 GStreamer 依赖。
  - 上游可选构建期从 `npmmirror` 下载约 `78 MB` 静态 `ffmpeg`（失败回落系统 PATH）。
- [ ] **文件保存**：`gal` 无 Linux 实现，桌面端必须走 `file_selector`。
- [ ] **OCR 原生构建（若启用 `fluxdo_ocr`）**：PyPI `ai_edge_litert-2.4.0-cp312-manylinux_2_27_{x86_64,aarch64}.whl` 要求 `glibc >= 2.27`，需 C 工具链与 `-lm`。
- [ ] **离线 `sqlite3`（若未来引入 `sqlite3`）**：配置 `hooks.user_defines.sqlite3` 指向 `third_party/sqlite3/sqlite3.c`，规避 Flatpak 沙箱联网下载预编译库。
- [ ] **无需处理项**：只要不引入 QuickJS，就不需要上游 `quickjs_engine_plugin` 的 `FLUTTER_PLUGIN_EXPORT` 宏 workaround；上游 `CMakeLists.txt` 开启了 `-Werror`，本仓当前为 `-Wall`（引入第三方旧插件时更稳妥）。

#### Android（已有 `android/` 与 CI）

- [x] 基线完备：Flutter `3.50.3`、AGP `9.3.1`、Gradle `9.5.0`、Kotlin `2.4.20`、`compileSdk = maxOf(flutter.compileSdkVersion, 37)`、`kotlin_compat`、`cargokit-gradle9-compat.gradle`、`useLegacyPackaging = true`、`copyFlutterAssets*` `doLast` 通用 Web 资产清理、3-ABI CI（`arm64-v8a` / `armeabi-v7a` / `x86_64`）。
- [ ] **OCR ABI 边界**：LiteRT 2.4.0 不支持 32 位 `x86`（与当前 CI 仅构建 3 个 ABI 一致，无需额外放开 `x86`）。
- [ ] **Fork PR 与 `google-services.json`**：无 secret 时 `build.gradle.kts` 仍强依赖 `com.google.gms.google-services` 插件；需评估是否改为条件应用或提供占位配置说明。
- [ ] **JDK 版本观察**：当前 CI 为 Temurin `17`（上游 `mise.toml` 为 Temurin `21`）；后续 AGP/Gradle 升级要求 JDK 21 时需同步切换。
- [ ] **符号表上传**：见 §5（Crashlytics NDK）。

### 4.3 五端 CI 矩阵与签名要素汇总

| 平台 | GitHub Runner | 产物形态 | 签名 / 机密依赖 | Web 资产清理落点 |
| --- | --- | --- | --- | --- |
| Android | `ubuntu-latest`（已接入） | `.apk` × 3 ABI | `ANDROID_KEYSTORE_BASE64`、`ANDROID_KEY_PROPERTIES`、`GOOGLE_SERVICES_JSON` | `copyFlutterAssets*` `doLast`（已落地） |
| Linux | `ubuntu-latest`（或 Arch 容器，待建） | `.tar.gz` bundle（可扩展 AppImage/Flatpak） | 可选 GPG/仓库签名 | `linux/CMakeLists.txt` install 后（待补） |
| Windows | `windows-latest`（待建） | `.zip` / `.msix` / 安装器 | Authenticode PFX 证书与密码 | `windows/CMakeLists.txt` install 后（待补） |
| iOS | `macos-latest`（待建） | `.ipa` | Apple Cert、Provisioning Profile、ASC API Key | Xcode Run Script Phase（待补） |
| macOS | `macos-latest`（待建） | `.dmg` | Developer ID Cert、`notarytool` 凭据 | Xcode Run Script Phase（待补） |

---

## 5. 延后 / 排除项与重评条件

| 项目 | 当前状态 | 暂不处理的原因 | 明确重评触发条件 |
| --- | --- | --- | --- |
| **Crashlytics NDK 符号上传** | `android/app/build.gradle.kts` 已引入 `com.google.firebase.crashlytics` 与 `firebase-crashlytics-ndk`（arm64 APK 内含 4 个 `libcrashlytics*.so`，未压缩 `1,324,248 bytes` ≈ `1.26 MiB`），但 `AndroidManifest.xml` 默认 `firebase_crashlytics_collection_enabled=false`，CI 无 `--split-debug-info` 与符号上传步骤 | 用户偏好默认关闭上报，且 CI 尚未启用混淆发布；提前接入会增加密钥/构建时长与 Firebase 耦合 | 1. 公开渠道正式开启 Crashlytics 可选上报并积累真实用户；<br>2. 出现 `libflutter_avif.so` / `libsuper_native_extensions.so` / `libLiteRt.so` / `libcronet*.so` 等原生崩溃需符号化定位；<br>3. 反之若长期不使用 Crashlytics，应评估移除 `firebase-crashlytics-ndk` 以减少约 `1.26 MiB` 未压缩 `.so` 并解除 `google-services.json` CI 依赖 |
| **`dio 5.11.1` response stream 补丁** | `pubspec.lock` 锁定 `dio: 5.11.1`，未 vendor 任何补丁（本仓亦未拉取上游补丁 diff） | 当前未观测到 NodeSeek 场景下的 `dio 5.11.1` 流式响应回归；流式请求与代理/WebView 路径由项目现有适配器层控制 | 1. 复现 `ResponseType.stream` 在取消、超时、断流或重听时的泄漏/截断/未捕获异常（如 AI SSE 对话、大文件下载或 Cronet fallback）；<br>2. `dio` 升级跨版本后引入已知 stream 缺陷且官方未及时发版（届时先审阅上游补丁最小 diff 再决定 vendor 或提 PR） |
| **节日主题（`festival_calendar.dart`）** | 已从 Wave 2 主题移植中明确排除：不复制 `festival_calendar.dart` 与 `assets/festivals/`，不引入 `lunar: ^1.7.9`，移除 `ThemeGroup.festival`（导入含 `"group": "festival"` 的 JSON 时由 `CustomThemes._complete` 丢弃 `group` 字段，不崩） | 属品牌装饰特性，对 NodeSeek 阅读核心体验无刚需，且会引入农历依赖与额外静态资源维护 | 出现明确的产品节庆主题需求，并配套用户可关闭的全局开关（不强制侵入默认外观） |
| **`mise.toml` 工具链编排** | 当前依赖 `.fvmrc`（`3.50.3`）+ `justfile` + `tool/flutterw.dart` + CI `FLUTTER_VERSION` | 现阶段主栈仅 Flutter/Dart + Android Gradle（无 Rust），再加一层 `mise.toml` 只会引入与 `.fvmrc`/`build.yaml` 的多处版本同步负担 | 1. 引入 Rust crate（`fluxdo_core` 或独立单 crate）；<br>2. 需在本地与五端 CI 统一锁定 Flutter + Rust + JDK 21 + 辅助 CLI 多工具版本，以替代分散在 `.fvmrc` / `build.yaml` / `build_bundle.sh` 中的硬编码版本 |
