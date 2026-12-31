# LunaBox Flutter 应用

这是 LunaBox 的 Flutter 客户端，当前只针对 Android 和 Windows 构建，不包含 iOS、macOS、Linux 的目标。

## 中文说明

- 应用不使用 Flutter 插件；Rust 核心通过 `dart:ffi` 调用，Android 平台能力放在 `MainActivity.kt`，Windows 文件对话框由 Rust `rfd` 提供。
- 本地当前密码库、本地导出和 WebDAV 备份都使用 `.pwb` 文件。
- 欢迎页以“从云端恢复已有密码库”作为新设备主要入口，恢复同一份密码库后自动同步；解锁页也支持直接读取备份恢复。恢复另一个密码库前会先检查文件头并明确警告，数据是替换而不是合并。
- 分类最多三级，旧分类自动视为顶级分类；外观设置支持主题模式和十二种配色方案，切换立即生效。
- Windows 侧边栏宝盒树支持折叠/展开：点击宝盒或格整行即折叠并选中，带下级的节点左侧有旋转箭头，折叠父级隐藏整棵子树；计数仍为整个子树。标题栏提供「折叠全部宝盒/展开全部宝盒」，折叠状态会持久化到下次启动。
- Android 使用「宝盒 / 格 / 签」分级界面：搜索框位于 Tab 条上方，顶部 Tab 切换「宝盒」，内容区左右滑动时页面跟随手指平滑过渡到相邻 Tab；宝盒页用卡片展示「格」，点击格进入「签」列表；Tab 条右侧三横线按钮从底部滑出面板列出全部 Tab，底部为管理入口。Windows 使用同样的「宝盒 / 格 / 签」称呼，但保持侧边栏布局。
- 默认「月光宝盒」品牌主题使用深空蓝、月白、流光金、幽灵紫、绯红；Logo 和图标已换成盒子、月牙与星点图形。
- 深色界面增加星空背景，启动页使用月相加载动画，卡片采用半透明玻璃质感。
- Windows 原生标题栏和 LunaBox 窗口/任务栏图标跟随主题与主色调更新。
- 自动锁定支持便捷、平衡、严格三档，默认平衡 30 分钟；策略保存在本机 `lock_settings.json`。
- Android 支持指纹快捷解锁，启用后锁定页会自动弹出系统指纹验证；Windows 支持 Windows Hello PIN 快捷解锁，并在解锁页与主密码二选一。
- 数据目录：
  - Windows：`%APPDATA%\LunaBox\`
  - Android：应用私有 `files/LunaBox/`

> 产品名为 LunaBox；Flutter 包名和工程目录已改为 `lunabox`，数据目录为 `LunaBox`。Android applicationId、Rust/FFI 标识和 `.pwb` 扩展名继续保留 PWB 命名以兼容旧数据。
- 主要入口：
  - `lib/main.dart`
  - `lib/src/core/`：模型、FFI 封装、控制器、路径
  - `lib/src/backup/`：WebDAV 客户端和配置
  - `lib/src/biometric/`：Android 指纹通道和 Windows Hello 本机绑定封套
  - `lib/src/ui/`：页面和主题
- 完整说明请看：
  - [使用文档](../docs/usage.md)
  - [设计文档](../docs/design.md)
  - [项目 README](../README.md)

## 构建

在项目根目录运行：

```powershell
powershell -ExecutionPolicy Bypass -File .\scripts\build-windows.ps1
powershell -ExecutionPolicy Bypass -File .\scripts\build-android.ps1
```

`scripts/build-native.ps1` 会先构建 Rust Windows DLL 和 Android 各 ABI 的 `.so`，然后 Flutter 构建会调用 CMake/Gradle 打包。

## 测试

```powershell
flutter analyze
flutter test test\model_test.dart
flutter test test\appearance_test.dart
flutter test test\brand_theme_test.dart
flutter test test\app_paths_migration_test.dart
flutter test test\theme_switch_test.dart
flutter test test\window_theme_test.dart
flutter test test\category_hierarchy_test.dart
flutter test test\category_collapse_test.dart
flutter test test\category_manager_test.dart
flutter test test\webdav_client_test.dart
flutter test test\format_test.dart
flutter test test\secret_store_test.dart
flutter test test\windows_hello_unlock_ui_test.dart
flutter test test\android_biometric_auto_prompt_test.dart
flutter test test\webdav_help_dialog_test.dart
flutter test test\input_formatter_test.dart
```

FFI 相关测试需要先构建 `native\windows\pwb_ffi.dll`，并设置 `LUNABOX_FFI_PATH`。控制器测试建议使用隔离的 `LUNABOX_APPDATA` 目录。

## Current status

The Flutter client contains local vault UI, local backup/restore UI, WebDAV
settings/backup/restore, configurable auto-lock policies, Android fingerprint
controls, and Windows Hello PIN quick unlock. The native Rust core and
platform-specific Android/Windows code are required for a working application
and are included through the repository build scripts.
