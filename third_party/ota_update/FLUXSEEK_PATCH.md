# `third_party/ota_update` 补丁说明

基线版本：pub.dev `ota_update 7.1.0`（原始文件校验和见 `UPSTREAM_SHA256.json`）。本目录只读复制自 `~/.pub-cache/hosted/pub.dev/ota_update-7.1.0` 后应用以下补丁，未修改全局 pub cache。

参考上游：`Lingyan000/fluxdo` `third_party/ota_update/FLUXDO_PATCH.md`。

## 主要改动

1. **修正 Java 与 Dart 枚举顺序错位**：上游 `ota_update 7.1.0` 的 Java `OtaStatus` 将 `INSTALLATION_ERROR` 放在 `ALREADY_RUNNING_ERROR` 之前，与 Dart 侧顺序相反；补丁已统一。
2. **缓存复用与原子落盘**：下载目录对齐 `context.getFilesDir()/ota_update`；先写 `.part` 临时文件，校验 SHA-256 与自身包名后原子重命名落盘。传入有效 SHA-256 且本地已有校验通过的 APK 时直接复用并跳过网络下载。插件初始化时后台清理过期 `.part` 与旧版本包。
3. **Android 12+ 免确认自更新（官方 API）**：具备未知来源安装许可且包名与自身一致时，对 `PackageInstaller.SessionParams` 设置 `USER_ACTION_NOT_REQUIRED`；使用可变、显式且按会话区分的 `PendingIntent`。
4. **前台确认、后台通知与安装器自动回退**：通过 `ActivityLifecycleCallbacks` 跟踪前台状态；当 `PackageInstaller` 提交异常、确认页拉起失败、`STATUS_FAILURE_BLOCKED` 或拉起瞬间被系统中止时，自动回退至标准系统安装器（`Intent.ACTION_VIEW` + `FileProvider`）。
5. **并发安全与权限精简**：
   - 下载进度按百分比变化节流上报，使用操作序号（`operationId`）隔离重试与取消。
   - 线程名改为 `fluxseek-ota-io`。
   - 移除插件清单多余的 `INSTALL_PACKAGES` 与 `WRITE_EXTERNAL_STORAGE`，移除无调用方的 `RequestPermissionsResultListener`。
   - `lib/ota_update.dart` 新增可选参数 `confirmationNotificationText`，并修复错误流与取消传播。

## AGP 9 / Gradle 9 / compileSdk 37 兼容性

- 插件为纯 Java（无 Kotlin 源码），无需应用 `org.jetbrains.kotlin.android` 插件。
- `sourceCompatibility` / `targetCompatibility` 均为 Java 17，未使用 Gradle 9 已移除的 API。
- `android/build.gradle` 保持 `compileSdk 36`，由根 `android/build.gradle.kts` 自动抬升至 `:app` 的 `compileSdk 37`。
- 不含 `org.robolectric` 测试依赖，避免引入额外 Gradle 依赖解析负担。

## 宿主接入要求（由 `integrator` 合入）

1. `pubspec.yaml` 的 `dependency_overrides`：
   ```yaml
   ota_update:
     path: third_party/ota_update
   ```
2. `android/app/src/main/AndroidManifest.xml`：
   - 新增 `<uses-permission android:name="android.permission.UPDATE_PACKAGES_WITHOUT_USER_ACTION"/>`
   - 在 `<application>` 内注册非导出接收器：
     ```xml
     <receiver
         android:name="sk.fourq.otaupdate.InstallResultReceiver"
         android:exported="false" />
     ```
3. （可选）`android/app/src/main/kotlin/com/akuma/fluxseek/MainActivity.kt` 的 `onPostResume()` 中调用 `sk.fourq.otaupdate.InstallResultReceiver.resumePendingConfirmation(this)`，用于在后台通知被禁用时回到 App 自动恢复安装确认页。
