# 本地化、代码生成与测试

## 本地化（slang）

- 配置：`slang.yaml`
- 源 ARB：`lib/l10n/modules/<namespace>/<namespace>_<locale>.arb`（基础语言 `zh`，当前包含 `zh`、`zh_HK`、`zh_TW`、`en`）
- 生成输出：`lib/l10n/slang/strings.g.dart`（不要手写修改）
- 兼容访问器：`lib/l10n/s.dart`
- 生成脚本：`tool/gen_l10n.dart`、`tool/gen_slang_compat.dart`

规则：

- 新增或修改用户可见文案时，同步更新对应 namespace 下全部 locale 的 ARB。
- 有 `BuildContext` 时使用 `context.l10n`；Service、Toast、Interceptor 等无 context 场景使用 `S.current`。
- 修改 ARB 后运行 `just l10n`（或 `just sync`）；提交前运行 `just l10n-check` 确认生成结果最新。

## 其他代码生成与 Workspace 初始化

- 初始化 workspace 依赖：`just bootstrap`（或 `dart run melos bootstrap`）
- 依赖或 l10n 变更后运行 `just sync`。
- 升级 `font_awesome_flutter` 后运行 `dart run tool/gen_fa_name_mapping.dart`：
  - 未设置 `PUB_CACHE` 时需同时支持 Linux/macOS（`$HOME/.pub-cache`）与 Windows（`%LOCALAPPDATA%\Pub\Cache`）布局。
  - `font_awesome_flutter` 11.x 将常量暴露为 `FaIconData`，生成的 CSS 映射应继续返回普通 `IconData` 以兼容 `Icon` 消费者。

## 测试布局与规范

- `test/services/`：service、parser、network、cookie 测试。
- `test/utils/`：纯工具函数测试。
- `test/widgets/`：widget 渲染与交互测试。
- 本地 package 的测试维护在对应 package 的 `test/` 下（如 `packages/enhanced_cookie_jar/test/`）。

规则：

- NodeSeek HTML/SSR 解析必须使用固定 HTML fixture 或 inline HTML 覆盖边界（参考 `test/services/nodeseek/ssr_parser_test.dart`）。
- URL、路由、分页、emoji、cookie 去重等纯逻辑优先写单元测试。
- 网络适配器、Cookie、Cloudflare 相关修复必须补充回归测试。
- UI 测试聚焦稳定行为，不依赖易碎动画细节。
- 禁止在单元测试中发起真实 NodeSeek 网络请求，禁止写入真实 cookie、token、私钥或本地账号数据。
- 排查失败前确保 `just sync` / l10n 生成产物为最新状态。

## 常用检查命令

- 全量测试：`just test`
- 单点测试：`just test -- test/services/nodeseek/ssr_parser_test.dart`
- 静态检查：`just analyze`
- 本地化校验：`just l10n-check`
