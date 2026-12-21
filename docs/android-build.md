# Android 构建与 Native Bridge

## 构建配置

`android/app/build.gradle.kts` 负责 Android 构建行为：

- namespace / applicationId：`com.akuma.fluxseek`
- Java / Kotlin target：17
- Firebase 插件已接入，但 Crashlytics 根据用户偏好延迟初始化（`FluxseekApplication` 较早禁用 WebView debugging，仅在启用时初始化 Firebase）。
- 签名读取 `android/key.properties`；配置不完整时，debug/profile/release 回退到 debug signing。
- ABI 过滤跟随 Gradle `target-platform`，避免打包未使用的原生库。
- release 构建启用 R8 混淆与资源裁剪（`isMinifyEnabled = true`、`isShrinkResources = true`）；keep rules 位于 `android/app/proguard-rules.pro`。
- release / profile 构建在资源合并后、压缩前裁剪 Android 不使用的 Flutter Web 资产。

## Flutter / AGP / Gradle / Kotlin 兼容性

- Flutter `3.50.3` 当前采用 AGP `9.3.1` + Gradle `9.5.0` + Kotlin `2.4.20`。
- 第三方插件尚未全部迁移至 AGP 9 built-in Kotlin，因此在 `android/gradle.properties` 中保留：
  - `android.builtInKotlin=false`
  - `android.newDsl=false`
- 不要直接修改 `~/.pub-cache` 内的插件文件；插件兼容性问题统一在根 `android/build.gradle.kts` 与 `android/cargokit-gradle9-compat.gradle` 中治理：
  - `cargokit`（来自 `super_clipboard` 传递依赖）在 Gradle 9 下通过 `ExecOperations` 桥接已移除的 `project.exec`；在 `compileSdk 37`（AGP 9.3+ 返回 `android-37.0`）下通过临时 Groovy `metaClass` 将其映射为 `android-37`，并在 `projectsEvaluated` 后恢复。
  - 当 `android.builtInKotlin=false` 且 `com.android.library` 子库包含 `src/**/*.kt` 时，根 Gradle 自动补齐 `org.jetbrains.kotlin.android` 插件（按源码判断，不维护包名列表）。
  - `flutter_avif_android 3.1.0` 同时包含同包同名的 `FlutterAvifPlugin.java` 与未使用的 `FlutterAvifPlugin.kt`，需禁用其 Kotlin 编译任务避免重复声明。
  - `com.android.library` 子项目若 `compileSdk` 低于 `:app`（当前 `:app` 为 `maxOf(flutter.compileSdkVersion, 37)`），在根 Gradle 脚本中抬升至 `:app` 的 `compileSdk`，避免 `checkReleaseAarMetadata` 失败（不要强行降级已高于下限的插件）。
  - 为 `com.android.library` 子项目的 `KotlinJvmCompile` 对齐 `compileOptions.targetCompatibility`。
- 16 GiB 内存开发机必须保留 `android/gradle.properties` 中的内存与并发上限：
  - `org.gradle.jvmargs=-Xmx3G -XX:MaxMetaspaceSize=1G -XX:ReservedCodeCacheSize=256m`
  - `kotlin.daemon.jvmargs=-Xmx1536m`
  - `org.gradle.workers.max=4`
- 本地执行 Gradle / Android 构建时建议使用 `nice -n 10` 并在退出时执行 `cd android && ./gradlew --stop`，避免并行 Daemon 驻留耗尽内存。

## 依赖与资源裁剪规则

- 当只需要 Android / Linux 实现，且 umbrella 包会把 Web 资产打入 APK 时，不要依赖 umbrella Flutter 插件（例如 `flutter_avif`：直接依赖 `flutter_avif_platform_interface` + `flutter_avif_android` / `flutter_avif_linux`）。
- 不要用 Gradle `packaging.resources.excludes` 试图移除 `assets/flutter_assets/**`（不会生效）；应在 `copyFlutterAssets*` 的 `doLast` 中通用清理 `flutter_assets/packages/**/web` 目录（同时覆盖 `pro_image_editor`、`flutter_inappwebview_web`、`flutter_local_notifications_web` 等 Web 专用资源）。
- `android/app/build.gradle.kts` 已启用 `packaging { jniLibs { useLegacyPackaging = true } }`，将原生库压缩进 APK 以显著减小下载体积（安装时解压到磁盘）。
- 后续接入其他平台 runner 时需对称清理 Web 专用资产：
  - iOS / macOS：在 Xcode Run Script Build Phase 中（或 `scripts/strip_web_assets.sh`）删除 `App.framework/flutter_assets/packages/**/web`（或 macOS `.app/Contents/Frameworks/App.framework/Resources/flutter_assets/packages/**/web`）。
  - Windows / Linux：在各自 `CMakeLists.txt` 的 install 步骤之后删除 `<bundle>/data/flutter_assets/packages/**/web`。
- R8 缺少可选类时检查 `build/app/outputs/mapping/release/missing_rules.txt`，添加最窄 keep 规则；Play Core deferred components 可使用 `-dontwarn com.google.android.play.core...`。
- 不要提交签名密钥、keystore、生成 APK、mapping 文件或 split debug info。

## 构建与校验命令

- 静态检查：`just analyze`
- Android arm64 release APK：`just build -- apk --release --target-platform android-arm64 --dart-define=cronetHttpNoPlay=true`
- 包体分析：`just build -- apk --release --target-platform android-arm64 --analyze-size`
- 检查打包后的 native 库：
  ```bash
  unzip -l build/app/outputs/flutter-apk/app-release.apk | rg "lib/.+\\.so"
  ```
- 检查 Web 资产是否已剔除：
  ```bash
  unzip -l build/app/outputs/flutter-apk/app-release.apk | rg "flutter_avif_web|web_worker|/web/"
  ```

## Native Bridge（MethodChannel）

现有稳定 channel 名称契约：

- `com.akuma.fluxseek/browser`
- `com.akuma.fluxseek/crashlytics`
- `com.akuma.fluxseek/app_icon`
- `com.akuma.fluxseek/raw_cookie`
- `com.akuma.fluxseek/android_cdp`
- `com.akuma.fluxseek/webauthn`

规则：

- 保持 Android method 名称与 Dart 调用侧同步。
- 对可恢复错误使用 `result.error(...)` 返回结构化信息。
- 阻塞 IO 或 socket 操作必须移出 UI 线程（如 CDP 使用 `ioExecutor`）。
- 禁止在日志或错误载荷中输出 cookie / token 值。
- `AndroidCdpBridge`（`android/app/src/main/kotlin/com/akuma/fluxseek/AndroidCdpBridge.kt`）与 `MainActivity.kt`：保持 target 选择保守（`getCookies` 匹配请求 URL；写/删要求 page target），保留 retry 上限与超时策略，只记录元信息与数量。
