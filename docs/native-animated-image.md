# `native_animated_image` 接入说明

## 版本与来源

- 主包：`native_animated_image: ^0.3.4`（仓库：`https://github.com/Lingyan000/native_animated_image`）
- 联合子包（`0.3.2`）：`native_animated_image_{android,ios,macos,windows,linux}`
- 底层 Rust crate：`native_animated_image_codec`（`0.3.2`，edition 2021）
- 支持格式：**GIF** (`gif 0.13`)、**APNG** (`png 0.18`)、**动画 WebP** (`image-webp 0.2`)，用于绕开 Flutter Skia `multi_frame_codec` 在 disposal=2 等场景的 `#85831` / `#94205` 问题。

> 如未来需从源码重编 Rust crate，release profile 必须保持 `panic = "unwind"`（不可改为 `abort`），FFI 入口依赖 `catch_unwind` 将畸形图片触发的 panic 收敛为错误码。

## 5 端预编译二进制核验

`native_animated_image` **不使用 Dart Build Hooks (`hook/build.dart` / `code_assets`)**，预编译二进制随各平台子包分发，主工程无需 Rust 工具链。

> 核验说明：已于 2026-12-22 在本地只读 `~/.pub-cache/hosted/pub.dev/native_animated_image_*-0.3.2/` 中确认 5 端预编译二进制均随包存在（见下表字节数），无任何 `hook/build.dart` / `code_assets` 文件。

| 平台 | 集成方式 | 预编译产物（pub cache 实测大小） | 系统 AVIF 桥 | 构建与备注 |
| --- | --- | --- | --- | --- |
| Android | `ffiPlugin: true` + Kotlin plugin (`compileSdk 34`) | `jniLibs/arm64-v8a/libnative_animated_image_codec.so` (567,416 B)<br>`jniLibs/armeabi-v7a/libnative_animated_image_codec.so` (406,888 B)<br>`jniLibs/x86/libnative_animated_image_codec.so` (638,252 B)<br>`jniLibs/x86_64/libnative_animated_image_codec.so` (628,464 B) | `ImageDecoder` (API 31+) | 根 `android/build.gradle.kts` 会自动将 `compileSdk` 抬升至 `:app` 的 `37` |
| iOS | `ffiPlugin: true` + Swift plugin | `ios/Libs/native_animated_image_codec.xcframework` 动态 framework：`ios-arm64` (514,776 B) + `ios-arm64-simulator` (502,280 B) | ImageIO (iOS 16.4+) | 采用动态 xcframework 规避 Xcode 16 `-force_load` 检查 |
| macOS | `ffiPlugin: true` + Swift plugin | `macos/Libs/libnative_animated_image_codec.dylib` (1,042,968 B) | ImageIO (macOS 13.4+) | CocoaPods `vendored_libraries` |
| Linux | `ffiPlugin: true` + CMake | `linux/libnative_animated_image_codec.so` (608,720 B) | 无（走 `flutter_avif`） | `bundled_libraries` |
| Windows | `ffiPlugin: true` + CMake | `windows/native_animated_image_codec.dll` (412,672 B) | 无（走 `flutter_avif`） | `bundled_libraries` |

## 与 `flutter_avif 3.1.0` 共存策略

- `native_animated_image` 自 `v0.3.0` 起已移除内置 AVIF 解码（上游注释：`zenavif` / `rav1d-safe` 在 ARM SIMD 路径存在 `usize underflow` panic）。
- `fluxseek` 继续保留 `flutter_avif_android: ^3.1.0`、`flutter_avif_linux: ^3.1.0`、`flutter_avif_platform_interface: ^3.1.0`（继续不依赖顶层 `flutter_avif` 以避免引入 Web 资产）。
- `lib/services/animated_image_service.dart` 统一按 **magic bytes > Content-Type > URL** 路由：
  - GIF / APNG / 动画 WebP → `NativeAnimatedImageProvider`
  - AVIF → 现有 `AvifImageProvider`
  - 静态图 → `CachedNetworkImageProvider` / `MemoryImage`
- `lib/widgets/common/smart_animated_image.dart` 在原生动图解码失败时自动单次降级至 Flutter 标准图片 Provider。

## 为何必须保留 `enable-swift-package-manager: false`

`pubspec.yaml` 中已配置：

```yaml
flutter:
  config:
    enable-swift-package-manager: false
```

原因：`flutter_avif` 与 `super_native_extensions`（`super_clipboard` 传递依赖）尚不支持 Swift Package Manager；后续接入 iOS / macOS runner 时必须保持 CocoaPods 模式，防止插件解析与链接失败。`native_animated_image` 自身亦通过 CocoaPods 分发 `xcframework` / `dylib`，与此配置完全兼容。

## 上游 `fitStaticImage` 补丁状态

- 上游补丁位置：`Lingyan000/fluxdo` 的 `tool/package_patches/native_animated_image.patch`（`base-version: 0.3.4`）。
- 补丁内容：仅修改 `lib/src/native_animated_image_provider.dart`（新增 `staticBounds` 与 `fitStaticImage({required int width, required int height})`），仅对已确认的静态图片（如静态 WebP）在 Flutter 内置 codec 路径按目标尺寸等比缩小，不影响动图解码。
- **当前状态**：`fluxseek` **暂未应用**该补丁，直接消费 pub.dev 原始 `native_animated_image: ^0.3.4`；且 `AnimatedImageService` 在字节已确认静态时直接走 `CachedNetworkImageProvider` / `MemoryImage`（配合 `ResizeImage`），因此无需引入额外补丁覆盖。若后续有将静态 WebP 也交由 `NativeAnimatedImageProvider` 处理并降采样的需求，再单独引入该补丁。

## 后续接线说明（本轮未修改）

`lib/services/sticker_handler.dart` 与 `lib/pages/image_viewer_page.dart` 本轮按文件所有权约束保持未动，后续可由 `integrator` 按需接入 `AnimatedImageService.createProvider` / `SmartAnimatedImage`。
