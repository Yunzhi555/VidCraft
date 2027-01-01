# VidCraft（简视工坊）

一款基于 Flutter + FFmpegKit 的 Android 视频压缩与格式转换工具：支持单视频 / 批量压缩、专家级参数、硬件加速、提取音频、提取视频，无广告、无内购、零遥测。

> 本项目基于 GPL-3.0 许可的上游项目二次开发，已全面更换独立的应用名、包名、图标与签名，详见 [docs/二次开发说明.md](docs/二次开发说明.md)。

## 下载安装

- **GitHub Releases（推荐）**：[v2.5.3 发布页](https://github.com/Yunzhi555/VidCraft/releases/tag/v2.5.3)（含 APK 附件）
- **仓库内直接下载**：[`apk/VidCraft-v2.5.3-arm64-v8a.apk`](apk/VidCraft-v2.5.3-arm64-v8a.apk)（约 33 MB，已签名 Release 包）
- 适用绝大多数 2016 年后的安卓手机（Android 7.0 / API 24 及以上，ARM64 设备）。
- 当前版本：`2.5.3+107`（arm64 versionCode `2107`），包名 `com.vidcraft.studio`。
- 后续版本请查看仓库的 **Releases** 页面或 `apk/` 目录。

> 安装提示：不同签名无法覆盖安装；如手机上装过其他来源的同包名版本，请先卸载旧版。签名密钥与配置已随仓库提供（公开仓库，详见 [说明文档](docs/二次开发说明.md)）。

## 功能亮点

- **批量压缩**：一次选择多个视频，配置一次后自动排队；队列是全局单例，切到后台刷其他应用也能继续压缩，通知栏实时显示进度。
- **单视频与批量统一进度界面**：显示视频名、源/目标分辨率、编码器、MediaCodec 硬件加速徽标、实时倍速、剩余时间、输出大小和输出目录。
- **硬件加速**：设置页只有一个总开关（默认开启），H.264 / H.265 优先走 MediaCodec，失败自动回退极速软件编码。
- **两种模式**：普通模式（分辨率预设 + 4 档画质 + 音频复制流）与专家模式（编码器、CRF/码率、容器、音轨、字幕、裁剪、元数据等）。
- **压缩结果校验**：压缩完成后自动保存到设定目录；若输出文件反而比原文件大，任务会以醒目红叉标注，并显示原文件与输出大小对比。
- **提取音频 / 提取视频**：内置无损直拷与重编码两种方式，支持音轨选择、字幕处理、裁剪与批量提取。
- **界面与体验**：54+ 语言、深浅主题、Dynamic Color、运行日志（可复制/导出 TXT）、自定义输出目录与命名后缀、完成震动/提示音。
- **自动清理缓存**：整批压缩结束后自动清理临时输出与源视频缓存副本。

## 项目结构

```
lib/
  screens/      页面（转换、批量配置、压缩队列、设置、日志等）
  services/     转换任务构建、压缩队列、FFmpeg 选项、日志、偏好设置
  widgets/      专家模式控件、分辨率选择、提取面板等
  models/       元数据、专家设置等模型
  l10n/         多语言 ARB 与生成代码
android/        Android 原生（Kotlin 通道、前台服务、MediaStore 保存）
third_party/    本地适配的 Flutter 插件（ffmpeg_kit_flutter_new 等）
test/           480+ 项单元与组件测试
docs/           二次开发说明与版本历史
apk/            arm64-v8a 预编译安装包
```

## 构建

环境要求（实测通过）：

- Flutter 3.50.4（Dart 3.14.4）、JDK 17
- Android SDK Platform 36、Build-Tools 36.0.0、NDK 28.2.13676358、CMake 3.22.1
- Gradle 9.5.0 / AGP 9.3.1 / Kotlin 2.4.20

```bash
flutter pub get
flutter analyze
flutter test
flutter build apk --release --split-per-abi   # 输出 build/app/outputs/flutter-apk/app-arm64-v8a-release.apk
```

本地补丁插件位于 `third_party/`，已在 `pubspec.yaml` 的 `dependency_overrides` 中配置，开箱即用。Android SDK 路径请通过 `ANDROID_HOME` 或 `android/local.properties` 提供（后者不入库）。

### Release 签名

`android/app/vidcraft-release.keystore` 与 `android/app/key.properties` 已随仓库提交，克隆源码后执行 `flutter build apk --release` 即自动使用同一签名，后续版本可直接覆盖升级，无需额外配置。签名指纹、验证命令与维护说明见 [docs/二次开发说明.md](docs/二次开发说明.md)。

> 注意：本仓库为公开仓库，签名密钥与密码可被任何人读取；如需保护请将仓库改为 Private，或轮换密钥（更换后旧版本无法覆盖升级）。

## 版本历史

- **v2.5.3**：压缩后反而变大时显示醒目红叉与大小对比；单视频统一使用批量队列进度界面；批量结束彻底清理缓存；唯一硬件加速开关；压缩完成自动落盘。
- 更早版本（r1–r6）与实现细节见 [docs/二次开发说明.md](docs/二次开发说明.md)。

## 许可证

GPL-3.0-or-later，详见 [LICENSE](LICENSE)。本项目使用 FFmpegKit（含 x264，GPL），因此同样以 GPL-3.0 发布；对外分发须遵守 GPL-3.0 并随附对应源代码。
