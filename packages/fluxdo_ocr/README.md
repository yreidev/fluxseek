# `fluxdo_ocr` — 隐私打码本地 OCR 运行库与 C 算子

移植自 [`Lingyan000/fluxdo`](https://github.com/Lingyan000/fluxdo)（Apache-2.0），在 FluxSeek 中**仅用于发图前自动隐私打码**（不携带整图翻译功能）。

## 1. LiteRT 2.4.0 构建期下载与安全降级

`hook/build.dart` 仅在构建目标受支持时，从 Google 官方 LiteRT **2.4.0** 发布物下载对应 CPU 库并校验完整发布包 SHA-256：

| 平台 | 官方发布物 | 支持架构 | 不支持架构（自动警告并跳过） |
| --- | --- | --- | --- |
| Android | Maven `litert-2.4.0.aar` | `arm64-v8a`, `armeabi-v7a`, `x86_64` | `x86` (`ia32`) |
| iOS | GitHub `TensorFlowLiteC.xcframework.zip` | `arm64` 真机与 `arm64` 模拟器 | `x64` 模拟器 |
| macOS | GitHub `CLiteRT_mac.xcframework.zip` | `arm64`, `x86_64` | 其他架构 |
| Linux | PyPI `ai_edge_litert-2.4.0-cp312-manylinux_2_27_{x86_64,aarch64}.whl`（需 glibc >= 2.27） | `x64`, `arm64` | 其他架构 |
| Windows | PyPI `ai_edge_litert-2.4.0-cp312-win_{amd64,arm64}.whl` | `x64`, `arm64` | 其他架构 |

### 构建保护（不会阻断无关构建）

以下任一情况，`hook/build.dart` 都会向 `stderr` 输出清晰警告并**直接返回**（跳过代码资产注册），不中断主工程编译：

1. 设置环境变量 `FLUXSEEK_DISABLE_OCR_NATIVE=1`（支持 `1` / `true` / `yes`）。
2. 目标为不支持的架构（如 Android `x86`、iOS `x64` 模拟器）。
3. 离线环境、网络超时、HTTP 错误、SHA-256 校验失败。
4. 缺少 `lipo` 工具（macOS）或原生 C 编译器工具链（编译 `fluxdo_ocr_ops`）。

跳过构建后：
- iOS / macOS 仍可通过 `MethodChannel('com.fluxseek/vision_ocr')` 使用系统 Apple Vision OCR（免下载模型）；
- Android / Linux / Windows 在运行时捕获原生符号缺失，提示用户或降级为纯二维码检测 + 手动框选打码，**绝不阻塞正常发图**。

### 离线预置缓存

可将官方压缩包提前放入：

```text
packages/fluxdo_ocr/.dart_tool/runtime/<filename>
```

文件名和 SHA-256 须与 `hook/build.dart` 完全一致；若预置文件校验失败会输出警告并跳过构建。

## 2. 平台构建注意事项

### macOS：`lipo -thin`

官方 `CLiteRT_mac.xcframework` 中分发的是 `arm64 + x86_64` **通用二进制（universal dylib）**。Dart Build Hooks 的产物校验要求动态库为单一目标架构 Mach-O，因此 `hook/build.dart` 会调用 `lipo -thin <arm64|x86_64>` 拆出单架构切片后再注册资产，并在完成后清理临时 universal 文件。

### iOS：`-force_load` 与 Xcode 16

iOS 官方发布物为静态框架 `TensorFlowLiteC.framework/TensorFlowLiteC`。`hook/build.dart` 使用 `CBuilder.library` 编译 `src/ios_runtime.c`，并通过 `-Xlinker -force_load -Xlinker <libTensorFlowLiteC.a>` 将静态符号完整导出到随包桥库 `fluxdo_litert`，同时链接 `c++`、`Foundation`、`CoreFoundation`。

- **Xcode 16 重点验证**：真机签名、Archive 与 Bitcode/strip 阶段需在 Apple/Xcode 16 环境实测确认 `-force_load` 未被裁剪或触发链接检查报错。
- 若只需快速验证无 OCR 功能或使用 x64 模拟器，可设置 `FLUXSEEK_DISABLE_OCR_NATIVE=1`。

### Android / Linux / Windows

- 第二产物 `fluxdo_ocr_ops` 编译 `src/ocr_ops.c` 与 `src/line2para.c`（Linux/Android 额外链接 `-lm`），需要目标平台原生 C 编译器（Android NDK / gcc or clang / MSVC）。
- Linux 官方 `libLiteRt.so` 要求 glibc >= 2.27；应用不携带 Python、GPU/NPU 插件或 Python 绑定。
- 推理使用 LiteRT 保留的 **Interpreter C API + XNNPACK**（动态尺寸输出需在每次 `Invoke` 后读取张量指针与 shape）。

## 3. 模型与分发

运行库随包构建，模型**仅在用户首次需要自动识别文字时按需下载**：

- PP-OCRv6 small LiteRT（FP16 权重 / FP32 IO，约 15.1 MiB）：`det.tflite`、`rec.tflite`、`rec.yml`，默认固定提交于 ModelScope `pyteng/fluxdo-ocr`；可通过 `--dart-define=FLUXDO_OCR_MODEL_BASE_URL=<HTTPS URL>` 与 `--dart-define=FLUXDO_OCR_MODEL_ARCHIVE_BASE_URL=<HTTPS URL>` 覆盖。
- 可选 `line2para_1_2-epoch12-signed-1.625.onnx`（约 2.92 MiB，Apache-2.0，来源 `mgchao/SnowShotOCR`）：可通过 `--dart-define=FLUXDO_OCR_LINE2PARA_URL=<HTTPS URL>` 覆盖；不可用时自动回退几何排版。

## 4. 开源来源与许可证

- `src/line2para.c` 与 `OcrParagraphModel`：移植自 [`mg-chao/simd-paddle-ocr-rs`](https://github.com/mg-chao/simd-paddle-ocr-rs)（Apache-2.0）。
- `fluxdo_ocr` 整体封装：移植自 [`Lingyan000/fluxdo`](https://github.com/Lingyan000/fluxdo)（见同目录 `LICENSE`）。
