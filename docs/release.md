# 构建包装与发布规范

## Flutter Wrapper（`tool/flutterw.dart`）

`just run` / `just build` / `just drive` / `just test` 均通过 `tool/flutterw.dart` 预先执行项目准备（依赖/l10n 检查与 Android/Linux 原生产物准备）。正常开发不要绕过该 wrapper。

契约要点：

- 兼容 `just` 传入的可选 `--` 分隔符，且不得将字面量 `--` 透传给 Flutter。
- 准备完成后为支持的命令自动注入 `--no-pub`（除非用户已显式传入 `--pub`、`--no-pub`、`--help` 或 `-h`）。
- 对于 `flutter build <target>`，`--no-pub` 必须插在 `<target>` 之后（`flutter build --no-pub apk` 无效）；对于 `run`、`drive`、`test`，插在子命令后。
- 修改 wrapper 或 `tool/project_prep.dart` 后先运行 smoke check：
  - `dart run tool/flutterw.dart build -- apk --help`
  - `dart run tool/flutterw.dart run -- -d linux --help`
  - `dart run tool/flutterw.dart build -- apk --config-only --release --target-platform android-arm64`

## 常用命令

- Linux 开发运行：`just run -- -d linux`
- Android 开发运行：`just run -- -d android --dart-define=cronetHttpNoPlay=true`
- Android release APK：`just build -- apk --release --target-platform android-arm64 --dart-define=cronetHttpNoPlay=true`
- 静态检查：`just analyze`
- 全量测试：`just test`
- 单点测试：`just test -- <path>`
- 发版前检查：`just release-check`
- 预发布 / 稳定版发布：`just prerelease <target>` / `just release <target>`

## 版本与发布规则

- 发版流程由 `tool/release.dart` 控制，`tool/project_tasks.dart` 编排任务，`tool/project_prep.dart` 检查环境、l10n 与签名状态。
- 普通 feature / fix 提交不要手动修改 `pubspec.yaml` 版本号；版本递增由发版脚本统一写入 `<releaseVersion>+<dateBuildCode>`，创建 `chore: bump version to <releaseVersion>` 提交并打 tag `v<releaseVersion>`。
- 修改 Android Kotlin、Gradle、native adapter 依赖、签名或发布脚本时必须验证 Android APK 构建。
- 未经用户明确要求，不要从 AI 会话推送远端或触发发布。
- 不要提交未跟踪的构建产物。
